#include "we_recorder.h"
#include "json_mini.h"
#include "model.h"

#include <windows.h>
#include <d3d11_4.h>
#include <dxgi1_6.h>
#include <dwmapi.h>
#include <shobjidl.h>
#include <wincodec.h>
#include <bcrypt.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <mferror.h>
#include <codecapi.h>
#include <icodecapi.h>
#include <roapi.h>
#include <winstring.h>
#include <wrl/client.h>
#include <wrl/event.h>
#include <wrl/implements.h>
#include <wrl/wrappers/corewrappers.h>
#include <windows.graphics.capture.h>
#include <windows.graphics.capture.interop.h>
#include <windows.graphics.directx.direct3d11.interop.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <mutex>
#include <thread>
#include <vector>

using Microsoft::WRL::ComPtr;
using Microsoft::WRL::Wrappers::HStringReference;

namespace WGC = ABI::Windows::Graphics::Capture;
namespace WGD = ABI::Windows::Graphics::DirectX;
namespace WGD3D = ABI::Windows::Graphics::DirectX::Direct3D11;

namespace {

constexpr wchar_t kRecWinName[] = L"MatterClipRec";
constexpr DWORD kWsBorderMask = 0x00CF0000u;

double steadyNowSec() {
    using namespace std::chrono;
    return duration<double>(steady_clock::now().time_since_epoch()).count();
}

std::string normalizeDirForKey(const std::string& dir) {
    std::wstring w = utf8ToWide(dir);
    if (w.empty()) return {};
    wchar_t full[4096];
    DWORD n = ::GetFullPathNameW(w.c_str(), 4096, full, nullptr);
    std::wstring norm = (n > 0 && n < 4096) ? std::wstring(full, n) : w;
    while (!norm.empty() && (norm.back() == L'\\' || norm.back() == L'/')) {
        norm.pop_back();
    }
    std::string utf8 = wideToUtf8(norm);
    for (char& c : utf8) {
        if (c == '/') c = '\\';
        else if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
    }
    return utf8;
}

std::string md5Hex16(const std::string& input) {
    BCRYPT_ALG_HANDLE hAlg = nullptr;
    BCRYPT_HASH_HANDLE hHash = nullptr;
    DWORD objLen = 0, cbData = 0;
    uint8_t digest[16]{};

    if (BCryptOpenAlgorithmProvider(&hAlg, BCRYPT_MD5_ALGORITHM, nullptr, 0) != 0) return {};
    if (BCryptGetProperty(hAlg, BCRYPT_OBJECT_LENGTH, reinterpret_cast<PUCHAR>(&objLen), sizeof(objLen), &cbData, 0) == 0) {
        std::vector<uint8_t> hashObj(objLen);
        if (BCryptCreateHash(hAlg, &hHash, hashObj.data(), objLen, nullptr, 0, 0) == 0) {
            BCryptHashData(hHash, reinterpret_cast<PUCHAR>(const_cast<char*>(input.data())), static_cast<ULONG>(input.size()), 0);
            BCryptFinishHash(hHash, digest, sizeof(digest), 0);
            BCryptDestroyHash(hHash);
        }
    }
    BCryptCloseAlgorithmProvider(hAlg, 0);

    static const char kHex[] = "0123456789abcdef";
    std::string out;
    out.reserve(16);
    for (int i = 0; i < 8; ++i) {
        out.push_back(kHex[(digest[i] >> 4) & 0xF]);
        out.push_back(kHex[digest[i] & 0xF]);
    }
    return out;
}

bool fileExistsAndBiggerThan(const std::wstring& path, uint64_t minBytes) {
    WIN32_FILE_ATTRIBUTE_DATA fad{};
    if (!::GetFileAttributesExW(path.c_str(), GetFileExInfoStandard, &fad)) return false;
    if (fad.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) return false;
    uint64_t sz = (static_cast<uint64_t>(fad.nFileSizeHigh) << 32) | static_cast<uint64_t>(fad.nFileSizeLow);
    return sz >= minBytes;
}

bool isHwndResponsive(HWND hwnd, UINT timeoutMs = 450) {
    if (!hwnd || !::IsWindow(hwnd)) return false;
    if (::IsHungAppWindow(hwnd)) return false;
    DWORD_PTR res = 0;
    return ::SendMessageTimeoutW(hwnd, WM_NULL, 0, 0, SMTO_ABORTIFHUNG | SMTO_BLOCK, timeoutMs, &res) != 0;
}

// Position with a 2px corner overlap on the virtual desktop (at HWND_BOTTOM + alpha=1/255)
// so DWM actively composites the full 1920x1080 surface for WGC while staying 100% invisible!
POINT getWgcAnchorPoint() {
    int right = 1920;
    int bottom = 1080;
    int vx = ::GetSystemMetrics(SM_XVIRTUALSCREEN);
    int vy = ::GetSystemMetrics(SM_YVIRTUALSCREEN);
    int vw = ::GetSystemMetrics(SM_CXVIRTUALSCREEN);
    int vh = ::GetSystemMetrics(SM_CYVIRTUALSCREEN);
    if (vw > 0) right = vx + vw;
    if (vh > 0) bottom = vy + vh;
    POINT pt;
    pt.x = std::max(0, right - 2);
    pt.y = std::max(0, bottom - 2);
    return pt;
}

void removeFromTaskbarAndPeek(HWND hwnd) {
    if (!hwnd || !::IsWindow(hwnd)) return;
    ComPtr<ITaskbarList> tb;
    if (SUCCEEDED(::CoCreateInstance(CLSID_TaskbarList, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&tb)))) {
        if (SUCCEEDED(tb->HrInit())) {
            tb->DeleteTab(hwnd);
        }
    }
    BOOL one = TRUE;
    ::DwmSetWindowAttribute(hwnd, DWMWA_EXCLUDED_FROM_PEEK, &one, sizeof(one));
    ::DwmSetWindowAttribute(hwnd, DWMWA_DISALLOW_PEEK, &one, sizeof(one));
}

// Anchor at bottom-right 2px corner behind all windows (HWND_BOTTOM) with alpha=1/255:
// completely invisible to the user, click-through, hidden from taskbar/Alt-Tab/Peek, yet
// DWM actively composites the full 1080p surface at full RGB brightness for WGC CreateForWindow!
void cloakForWgcCapture(HWND hwnd, bool stripBorders, int targetW, int targetH) {
    if (!hwnd || !isHwndResponsive(hwnd, 400)) return;
    bool changed = false;
    if (stripBorders) {
        LONG st = ::GetWindowLongW(hwnd, GWL_STYLE);
        if ((static_cast<DWORD>(st) & kWsBorderMask) != 0) {
            LONG nst = static_cast<LONG>((static_cast<DWORD>(st) & ~kWsBorderMask) | WS_POPUP | WS_CLIPSIBLINGS | WS_CLIPCHILDREN);
            if (nst != st) {
                ::SetWindowLongW(hwnd, GWL_STYLE, nst);
                changed = true;
            }
        }
    }
    LONG ex = ::GetWindowLongW(hwnd, GWL_EXSTYLE);
    LONG nex = static_cast<LONG>((static_cast<DWORD>(ex) & ~WS_EX_APPWINDOW) | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TRANSPARENT | WS_EX_LAYERED);
    if (nex != ex) {
        ::SetWindowLongW(hwnd, GWL_EXSTYLE, nex);
        changed = true;
    }
    ::SetLayeredWindowAttributes(hwnd, 0, 1, LWA_ALPHA);
    POINT anchor = getWgcAnchorPoint();
    UINT flags = SWP_NOACTIVATE | (changed ? SWP_FRAMECHANGED : 0u);
    if (targetW > 0 && targetH > 0) {
        ::SetWindowPos(hwnd, HWND_BOTTOM, anchor.x, anchor.y, targetW, targetH, flags);
    } else {
        ::SetWindowPos(hwnd, HWND_BOTTOM, anchor.x, anchor.y, 0, 0, flags | SWP_NOSIZE);
    }
    removeFromTaskbarAndPeek(hwnd);
}

bool runProcessSerializedWeControl(const std::wstring& exePath, const std::wstring& args, bool waitExit, DWORD waitMs = 4500) {
    HANDLE ctlMutex = ::CreateMutexW(nullptr, FALSE, L"Local\\MatterWeControlMutex");
    bool locked = false;
    if (ctlMutex) {
        DWORD rc = ::WaitForSingleObject(ctlMutex, 4000);
        locked = (rc == WAIT_OBJECT_0 || rc == WAIT_ABANDONED);
        if (!locked) {
            ::CloseHandle(ctlMutex);
            return false;
        }
    }

    bool ok = false;
    HWND tray = ::FindWindowW(L"WPETrayWindow", nullptr);
    if (isHwndResponsive(tray, 450)) {
        std::wstring cmdLine = L"\"" + exePath + L"\" " + args;
        std::vector<wchar_t> cmdBuf(cmdLine.begin(), cmdLine.end());
        cmdBuf.push_back(L'\0');
        STARTUPINFOW si{};
        si.cb = sizeof(si);
        si.dwFlags = STARTF_USESHOWWINDOW;
        si.wShowWindow = SW_HIDE;
        PROCESS_INFORMATION pi{};
        if (::CreateProcessW(exePath.c_str(), cmdBuf.data(), nullptr, nullptr, FALSE, CREATE_NO_WINDOW, nullptr, nullptr, &si, &pi)) {
            if (waitExit) {
                ::WaitForSingleObject(pi.hProcess, waitMs);
            }
            ::CloseHandle(pi.hThread);
            ::CloseHandle(pi.hProcess);
            ok = true;
            ::Sleep(120);
        }
    }

    if (ctlMutex) {
        if (locked) ::ReleaseMutex(ctlMutex);
        ::CloseHandle(ctlMutex);
    }
    return ok;
}

void closeNamedWeWindow(const std::wstring& exePath, const std::wstring& winName) {
    if (winName.empty()) return;
    if (!::FindWindowW(nullptr, winName.c_str())) return;

    // WE `-control closeWallpaper` MUST use `-location <name>` (never `-playInWindow`!)
    for (int attempt = 0; attempt < 2; ++attempt) {
        if (attempt > 0) ::Sleep(200);
        if (!::FindWindowW(nullptr, winName.c_str())) return;
        runProcessSerializedWeControl(exePath, L"-control closeWallpaper -location \"" + winName + L"\"", true, 4000);
        double t0 = steadyNowSec();
        while (steadyNowSec() - t0 < 0.8) {
            if (!::FindWindowW(nullptr, winName.c_str())) return;
            ::Sleep(30);
        }
    }
    HWND rem = ::FindWindowW(nullptr, winName.c_str());
    if (rem && ::IsWindow(rem)) {
        ::PostMessageW(rem, WM_CLOSE, 0, 0);
        double t0 = steadyNowSec();
        while (steadyNowSec() - t0 < 0.5) {
            if (!::FindWindowW(nullptr, winName.c_str())) break;
            ::Sleep(30);
        }
    }
}

struct FrameStats {
    double meanL = 0.0;
    double stdL = 0.0;
    double edgeL = 0.0;
    std::vector<float> thumb64x36; // RGB 64*36*3
};

FrameStats computeBgraFrameStats(const uint8_t* bgra, int stride, int w, int h) {
    FrameStats fs;
    if (!bgra || w < 32 || h < 32) return fs;
    // Sample 160x90 interior grid (5% inset)
    int x0 = std::max(0, w / 20);
    int y0 = std::max(0, h / 20);
    int iw = std::max(1, w - 2 * x0);
    int ih = std::max(1, h - 2 * y0);
    constexpr int gw = 160;
    constexpr int gh = 90;
    std::vector<float> gray(gw * gh);
    double sum = 0.0;
    double sumSq = 0.0;
    for (int gy = 0; gy < gh; ++gy) {
        int sy = y0 + (gy * ih) / gh;
        const uint8_t* row = bgra + static_cast<size_t>(sy) * stride;
        for (int gx = 0; gx < gw; ++gx) {
            int sx = x0 + (gx * iw) / gw;
            const uint8_t* px = row + sx * 4;
            float l = 0.114f * px[0] + 0.587f * px[1] + 0.299f * px[2];
            gray[gy * gw + gx] = l;
            sum += l;
            sumSq += static_cast<double>(l) * l;
        }
    }
    double n = static_cast<double>(gw * gh);
    fs.meanL = sum / n;
    double var = std::max(0.0, (sumSq / n) - fs.meanL * fs.meanL);
    fs.stdL = std::sqrt(var);

    double dxSum = 0.0, dySum = 0.0;
    for (int gy = 0; gy < gh; ++gy) {
        for (int gx = 0; gx < gw - 1; ++gx) {
            dxSum += std::fabs(gray[gy * gw + gx + 1] - gray[gy * gw + gx]);
        }
    }
    for (int gy = 0; gy < gh - 1; ++gy) {
        for (int gx = 0; gx < gw; ++gx) {
            dySum += std::fabs(gray[(gy + 1) * gw + gx] - gray[gy * gw + gx]);
        }
    }
    fs.edgeL = 0.5 * (dxSum / (gh * (gw - 1)) + dySum / ((gh - 1) * gw));

    // Also build 64x36 RGB thumb for swap detection
    fs.thumb64x36.resize(64 * 36 * 3);
    for (int ty = 0; ty < 36; ++ty) {
        int sy = (ty * h) / 36;
        const uint8_t* row = bgra + static_cast<size_t>(sy) * stride;
        for (int tx = 0; tx < 64; ++tx) {
            int sx = (tx * w) / 64;
            const uint8_t* px = row + sx * 4;
            size_t idx = static_cast<size_t>((ty * 64 + tx) * 3);
            fs.thumb64x36[idx + 0] = static_cast<float>(px[2]);
            fs.thumb64x36[idx + 1] = static_cast<float>(px[1]);
            fs.thumb64x36[idx + 2] = static_cast<float>(px[0]);
        }
    }
    return fs;
}

double thumbMad(const std::vector<float>& a, const std::vector<float>& b) {
    if (a.size() != b.size() || a.empty()) return 999.0;
    double sum = 0.0;
    for (size_t i = 0; i < a.size(); ++i) sum += std::fabs(a[i] - b[i]);
    return sum / static_cast<double>(a.size());
}

bool saveBgraToJpegAtomic(const uint8_t* bgra, int stride, int w, int h, const std::wstring& outPath) {
    if (!bgra || w < 32 || h < 32 || outPath.empty()) return false;
    std::wstring tmpPath = outPath + L"." + std::to_wstring(::GetCurrentProcessId()) + L".tmp.jpg";

    ComPtr<IWICImagingFactory> wic;
    if (FAILED(::CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&wic)))) {
        return false;
    }
    ComPtr<IWICStream> stream;
    if (FAILED(wic->CreateStream(&stream))) return false;
    if (FAILED(stream->InitializeFromFilename(tmpPath.c_str(), GENERIC_WRITE))) return false;

    ComPtr<IWICBitmapEncoder> encoder;
    if (FAILED(wic->CreateEncoder(GUID_ContainerFormatJpeg, nullptr, &encoder))) return false;
    if (FAILED(encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache))) return false;

    ComPtr<IWICBitmapFrameEncode> frame;
    ComPtr<IPropertyBag2> props;
    if (FAILED(encoder->CreateNewFrame(&frame, &props))) return false;
    if (props) {
        PROPBAG2 opt{};
        opt.pstrName = const_cast<LPOLESTR>(L"ImageQuality");
        VARIANT val{};
        val.vt = VT_R4;
        val.fltVal = 0.92f;
        props->Write(1, &opt, &val);
    }
    if (FAILED(frame->Initialize(props.Get()))) return false;
    if (FAILED(frame->SetSize(static_cast<UINT>(w), static_cast<UINT>(h)))) return false;

    WICPixelFormatGUID pf = GUID_WICPixelFormat24bppBGR;
    frame->SetPixelFormat(&pf);

    // Pack BGRA -> 24bpp BGR (guaranteed alpha-free opaque JPEG)
    std::vector<uint8_t> bgr(static_cast<size_t>(w) * h * 3);
    for (int y = 0; y < h; ++y) {
        const uint8_t* s = bgra + static_cast<size_t>(y) * stride;
        uint8_t* d = bgr.data() + static_cast<size_t>(y) * w * 3;
        for (int x = 0; x < w; ++x) {
            d[x * 3 + 0] = s[x * 4 + 0];
            d[x * 3 + 1] = s[x * 4 + 1];
            d[x * 3 + 2] = s[x * 4 + 2];
        }
    }
    if (FAILED(frame->WritePixels(static_cast<UINT>(h), static_cast<UINT>(w * 3), static_cast<UINT>(bgr.size()), bgr.data()))) {
        ::DeleteFileW(tmpPath.c_str());
        return false;
    }
    if (FAILED(frame->Commit()) || FAILED(encoder->Commit())) {
        ::DeleteFileW(tmpPath.c_str());
        return false;
    }
    frame.Reset();
    encoder.Reset();
    stream.Reset();

    if (!fileExistsAndBiggerThan(tmpPath, 4096)) {
        ::DeleteFileW(tmpPath.c_str());
        return false;
    }
    if (!::MoveFileExW(tmpPath.c_str(), outPath.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
        ::DeleteFileW(tmpPath.c_str());
        return false;
    }
    return true;
}

// Convert BGRA (srcW x srcH) to BT.709 limited-range NV12 (dstW x dstH) for CPU encoder fallback
void convertBgraToNv12Cpu(
    const uint8_t* bgra, int srcStride, int srcW, int srcH,
    uint8_t* dstNv12, int dstW, int dstH) {
    uint8_t* yPlane = dstNv12;
    uint8_t* uvPlane = dstNv12 + static_cast<size_t>(dstW) * dstH;

    auto clampByte = [](int v) -> uint8_t {
        return static_cast<uint8_t>(v < 0 ? 0 : (v > 255 ? 255 : v));
    };

    for (int y = 0; y < dstH; ++y) {
        int sy = (y * srcH) / dstH;
        const uint8_t* row = bgra + static_cast<size_t>(sy) * srcStride;
        uint8_t* yRow = yPlane + static_cast<size_t>(y) * dstW;
        for (int x = 0; x < dstW; ++x) {
            int sx = (x * srcW) / dstW;
            const uint8_t* p = row + sx * 4;
            int b = p[0], g = p[1], r = p[2];
            // BT.709 studio swing Y: 16 + (0.1826*R + 0.6142*G + 0.0620*B)
            int yv = ((47 * r + 157 * g + 16 * b + 128) >> 8) + 16;
            yRow[x] = clampByte(yv);
        }
    }
    for (int cy = 0; cy < dstH / 2; ++cy) {
        int sy0 = ((cy * 2) * srcH) / dstH;
        int sy1 = std::min(srcH - 1, ((cy * 2 + 1) * srcH) / dstH);
        const uint8_t* row0 = bgra + static_cast<size_t>(sy0) * srcStride;
        const uint8_t* row1 = bgra + static_cast<size_t>(sy1) * srcStride;
        uint8_t* uvRow = uvPlane + static_cast<size_t>(cy) * dstW;
        for (int cx = 0; cx < dstW / 2; ++cx) {
            int sx0 = ((cx * 2) * srcW) / dstW;
            int sx1 = std::min(srcW - 1, ((cx * 2 + 1) * srcW) / dstW);
            const uint8_t* p00 = row0 + sx0 * 4;
            const uint8_t* p01 = row0 + sx1 * 4;
            const uint8_t* p10 = row1 + sx0 * 4;
            const uint8_t* p11 = row1 + sx1 * 4;
            int b = (p00[0] + p01[0] + p10[0] + p11[0] + 2) >> 2;
            int g = (p00[1] + p01[1] + p10[1] + p11[1] + 2) >> 2;
            int r = (p00[2] + p01[2] + p10[2] + p11[2] + 2) >> 2;
            // BT.709 studio swing Cb/Cr
            int cb = ((-26 * r - 86 * g + 112 * b + 128) >> 8) + 128;
            int cr = ((112 * r - 102 * g - 10 * b + 128) >> 8) + 128;
            uvRow[cx * 2 + 0] = clampByte(cb);
            uvRow[cx * 2 + 1] = clampByte(cr);
        }
    }
}

void applyLowLatencyBf0Refs1CodecApi(IMFSinkWriter* writer, DWORD streamIdx, UINT32 fps) {
    if (!writer) return;
    ComPtr<ICodecAPI> api;
    if (FAILED(writer->GetServiceForStream(streamIdx, GUID_NULL, IID_PPV_ARGS(&api))) || !api) {
        return;
    }
    auto setU32 = [&](const GUID& g, UINT32 v) {
        VARIANT var{};
        var.vt = VT_UI4;
        var.ulVal = v;
        api->SetValue(&g, &var);
    };
    auto setBool = [&](const GUID& g, bool v) {
        VARIANT var{};
        var.vt = VT_BOOL;
        var.boolVal = v ? VARIANT_TRUE : VARIANT_FALSE;
        api->SetValue(&g, &var);
    };
    // Exact skwd/zero-delay decode recipe: bf=0 (no B-frames), refs=1 (single ref), 1s GOP, low latency
    setU32(CODECAPI_AVEncMPVDefaultBPictureCount, 0u);
    setU32(CODECAPI_AVEncVideoMaxNumRefFrame, 1u);
    setU32(CODECAPI_AVEncMPVGOPSize, std::max<UINT32>(1u, fps));
    setBool(CODECAPI_AVLowLatencyMode, true);
    setBool(CODECAPI_AVEncH264CABACEnable, true);
}

class H264SinkEncoder {
public:
    bool open(
        ID3D11Device* device,
        ID3D11DeviceContext* context,
        IMFDXGIDeviceManager* dxgiMgr,
        const std::wstring& tmpMp4Path,
        int outW,
        int outH,
        int fps,
        int bitrate) {
        device_ = device;
        context_ = context;
        outW_ = (outW + 1) & ~1;
        outH_ = (outH + 1) & ~1;
        fps_ = std::max(1, fps);
        bitrate_ = std::max(1000000, bitrate);

        // Try GPU-accelerated D3D11 VideoProcessor BGRA->NV12 + Hardware H.264 MFT first
        if (dxgiMgr && initWriter(tmpMp4Path, dxgiMgr, true) && initVideoProcessor()) {
            useGpuPath_ = true;
            return true;
        }
        close(false);

        // Clean fallback: CPU NV12 + Software MS H.264 MFT (still bf=0, refs=1, GOP=fps!)
        if (initWriter(tmpMp4Path, nullptr, false)) {
            useGpuPath_ = false;
            return true;
        }
        close(false);
        return false;
    }

    bool writeBgraTexture(ID3D11Texture2D* srcBgra, int64_t hnsTime, int64_t hnsDuration) {
        if (!writer_ || !srcBgra) return false;

        D3D11_TEXTURE2D_DESC sdesc{};
        srcBgra->GetDesc(&sdesc);

        if (useGpuPath_) {
            HRESULT hr = S_OK;
            if (!ensureVpSourceSize(static_cast<int>(sdesc.Width), static_cast<int>(sdesc.Height))) {
                setFail("ensureVpSourceSize", E_FAIL);
                return false;
            }
            int idx = ringIdx_++ % kNv12RingSize;
            D3D11_VIDEO_PROCESSOR_INPUT_VIEW_DESC ivd{};
            ivd.ViewDimension = D3D11_VPIV_DIMENSION_TEXTURE2D;
            ivd.Texture2D.MipSlice = 0;
            ComPtr<ID3D11VideoProcessorInputView> inView;
            hr = videoDevice_->CreateVideoProcessorInputView(srcBgra, vpEnum_.Get(), &ivd, &inView);
            if (FAILED(hr)) {
                setFail("CreateVideoProcessorInputView", hr);
                return false;
            }

            D3D11_VIDEO_PROCESSOR_STREAM stream{};
            stream.Enable = TRUE;
            stream.pInputSurface = inView.Get();

            RECT srcRc{0, 0, static_cast<LONG>(sdesc.Width), static_cast<LONG>(sdesc.Height)};
            RECT dstRc{0, 0, outW_, outH_};
            videoContext_->VideoProcessorSetStreamSourceRect(vp_.Get(), 0, TRUE, &srcRc);
            videoContext_->VideoProcessorSetStreamDestRect(vp_.Get(), 0, TRUE, &dstRc);
            videoContext_->VideoProcessorSetOutputTargetRect(vp_.Get(), TRUE, &dstRc);

            hr = videoContext_->VideoProcessorBlt(vp_.Get(), nv12OutViews_[idx].Get(), 0, 1, &stream);
            if (FAILED(hr)) {
                setFail("VideoProcessorBlt", hr);
                return false;
            }

            ComPtr<IMFMediaBuffer> buf;
            hr = MFCreateDXGISurfaceBuffer(__uuidof(ID3D11Texture2D), nv12Ring_[idx].Get(), 0, FALSE, &buf);
            if (FAILED(hr)) {
                setFail("MFCreateDXGISurfaceBuffer", hr);
                return false;
            }
            ComPtr<IMF2DBuffer> buf2d;
            if (SUCCEEDED(buf.As(&buf2d))) {
                DWORD len = 0;
                if (SUCCEEDED(buf2d->GetContiguousLength(&len)) && len > 0) {
                    buf->SetCurrentLength(len);
                }
            }
            ComPtr<IMFSample> sample;
            hr = MFCreateSample(&sample);
            if (FAILED(hr)) {
                setFail("MFCreateSample", hr);
                return false;
            }
            sample->AddBuffer(buf.Get());
            sample->SetSampleTime(hnsTime);
            sample->SetSampleDuration(hnsDuration);
            hr = writer_->WriteSample(streamIdx_, sample.Get());
            if (FAILED(hr)) {
                setFail("WriteSample(GPU)", hr);
                return false;
            }
            return true;
        }

        // CPU path: stage BGRA -> convert to BT.709 NV12 -> IMFMediaBuffer
        if (!ensureStaging(static_cast<int>(sdesc.Width), static_cast<int>(sdesc.Height))) {
            return false;
        }
        context_->CopyResource(staging_.Get(), srcBgra);
        D3D11_MAPPED_SUBRESOURCE mapped{};
        if (FAILED(context_->Map(staging_.Get(), 0, D3D11_MAP_READ, 0, &mapped))) {
            return false;
        }

        DWORD nv12Bytes = static_cast<DWORD>(outW_ * outH_ * 3 / 2);
        ComPtr<IMFMediaBuffer> buf;
        HRESULT hr = MFCreateMemoryBuffer(nv12Bytes, &buf);
        if (FAILED(hr)) {
            context_->Unmap(staging_.Get(), 0);
            return false;
        }
        BYTE* dstPtr = nullptr;
        if (SUCCEEDED(buf->Lock(&dstPtr, nullptr, nullptr))) {
            convertBgraToNv12Cpu(
                static_cast<const uint8_t*>(mapped.pData),
                static_cast<int>(mapped.RowPitch),
                static_cast<int>(sdesc.Width),
                static_cast<int>(sdesc.Height),
                dstPtr, outW_, outH_);
            buf->Unlock();
            buf->SetCurrentLength(nv12Bytes);
        }
        context_->Unmap(staging_.Get(), 0);

        ComPtr<IMFSample> sample;
        if (FAILED(MFCreateSample(&sample))) return false;
        sample->AddBuffer(buf.Get());
        sample->SetSampleTime(hnsTime);
        sample->SetSampleDuration(hnsDuration);
        HRESULT hrW = writer_->WriteSample(streamIdx_, sample.Get());
        if (FAILED(hrW)) {
            setFail("WriteSample(CPU)", hrW);
            return false;
        }
        return true;
    }

    bool switchToCpuFallback(const std::wstring& tmpMp4Path) {
        close(false);
        ::DeleteFileW(tmpMp4Path.c_str());
        if (initWriter(tmpMp4Path, nullptr, false)) {
            useGpuPath_ = false;
            return true;
        }
        return false;
    }

    const std::string& lastError() const { return lastErr_; }

    bool close(bool finalize) {
        bool ok = true;
        if (writer_) {
            if (finalize) {
                ok = SUCCEEDED(writer_->Finalize());
            }
            writer_.Reset();
        }
        for (int i = 0; i < kNv12RingSize; ++i) {
            nv12OutViews_[i].Reset();
            nv12Ring_[i].Reset();
        }
        vp_.Reset();
        vpEnum_.Reset();
        videoContext_.Reset();
        videoDevice_.Reset();
        staging_.Reset();
        stagingW_ = 0;
        stagingH_ = 0;
        vpSrcW_ = 0;
        vpSrcH_ = 0;
        return ok;
    }

    bool usedHardware() const { return useGpuPath_; }

private:
    static constexpr int kNv12RingSize = 4;

    bool initWriter(const std::wstring& path, IMFDXGIDeviceManager* dxgiMgr, bool tryHw) {
        ComPtr<IMFAttributes> attr;
        if (FAILED(MFCreateAttributes(&attr, 6))) return false;
        attr->SetGUID(MF_TRANSCODE_CONTAINERTYPE, MFTranscodeContainerType_MPEG4);
        attr->SetUINT32(MF_SINK_WRITER_DISABLE_THROTTLING, TRUE);
        attr->SetUINT32(MF_READWRITE_ENABLE_HARDWARE_TRANSFORMS, tryHw ? TRUE : FALSE);
        attr->SetUINT32(MF_LOW_LATENCY, TRUE);
        if (tryHw && dxgiMgr) {
            attr->SetUnknown(MF_SINK_WRITER_D3D_MANAGER, dxgiMgr);
        }

        if (FAILED(MFCreateSinkWriterFromURL(path.c_str(), nullptr, attr.Get(), &writer_))) {
            return false;
        }

        ComPtr<IMFMediaType> outType;
        if (FAILED(MFCreateMediaType(&outType))) return false;
        outType->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
        outType->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_H264);
        outType->SetUINT32(MF_MT_AVG_BITRATE, static_cast<UINT32>(bitrate_));
        outType->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
        outType->SetUINT32(MF_MT_MPEG2_PROFILE, eAVEncH264VProfile_High);
        outType->SetUINT32(MF_MT_YUV_MATRIX, MFVideoTransferMatrix_BT709);
        outType->SetUINT32(MF_MT_VIDEO_PRIMARIES, MFVideoPrimaries_BT709);
        outType->SetUINT32(MF_MT_TRANSFER_FUNCTION, MFVideoTransFunc_709);
        outType->SetUINT32(MF_MT_VIDEO_NOMINAL_RANGE, MFNominalRange_16_235);
        MFSetAttributeSize(outType.Get(), MF_MT_FRAME_SIZE, static_cast<UINT32>(outW_), static_cast<UINT32>(outH_));
        MFSetAttributeRatio(outType.Get(), MF_MT_FRAME_RATE, static_cast<UINT32>(fps_), 1);
        MFSetAttributeRatio(outType.Get(), MF_MT_PIXEL_ASPECT_RATIO, 1, 1);

        if (FAILED(writer_->AddStream(outType.Get(), &streamIdx_))) {
            // Retry with Main profile if High is unsupported by driver
            outType->SetUINT32(MF_MT_MPEG2_PROFILE, eAVEncH264VProfile_Main);
            if (FAILED(writer_->AddStream(outType.Get(), &streamIdx_))) {
                return false;
            }
        }

        ComPtr<IMFMediaType> inType;
        if (FAILED(MFCreateMediaType(&inType))) return false;
        inType->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
        inType->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_NV12);
        inType->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
        inType->SetUINT32(MF_MT_YUV_MATRIX, MFVideoTransferMatrix_BT709);
        inType->SetUINT32(MF_MT_VIDEO_PRIMARIES, MFVideoPrimaries_BT709);
        inType->SetUINT32(MF_MT_TRANSFER_FUNCTION, MFVideoTransFunc_709);
        inType->SetUINT32(MF_MT_VIDEO_NOMINAL_RANGE, MFNominalRange_16_235);
        MFSetAttributeSize(inType.Get(), MF_MT_FRAME_SIZE, static_cast<UINT32>(outW_), static_cast<UINT32>(outH_));
        MFSetAttributeRatio(inType.Get(), MF_MT_FRAME_RATE, static_cast<UINT32>(fps_), 1);
        MFSetAttributeRatio(inType.Get(), MF_MT_PIXEL_ASPECT_RATIO, 1, 1);

        ComPtr<IMFAttributes> encParams;
        if (SUCCEEDED(MFCreateAttributes(&encParams, 5))) {
            encParams->SetUINT32(CODECAPI_AVEncMPVDefaultBPictureCount, 0u);
            encParams->SetUINT32(CODECAPI_AVEncVideoMaxNumRefFrame, 1u);
            encParams->SetUINT32(CODECAPI_AVEncMPVGOPSize, static_cast<UINT32>(fps_));
            encParams->SetUINT32(CODECAPI_AVLowLatencyMode, TRUE);
            encParams->SetUINT32(CODECAPI_AVEncH264CABACEnable, TRUE);
        }

        HRESULT hrIn = writer_->SetInputMediaType(streamIdx_, inType.Get(), encParams.Get());
        if (FAILED(hrIn)) {
            hrIn = writer_->SetInputMediaType(streamIdx_, inType.Get(), nullptr);
        }
        if (FAILED(hrIn)) return false;

        applyLowLatencyBf0Refs1CodecApi(writer_.Get(), streamIdx_, static_cast<UINT32>(fps_));
        return SUCCEEDED(writer_->BeginWriting());
    }

    bool initVideoProcessor() {
        if (!device_ || !context_) return false;
        if (FAILED(device_->QueryInterface(IID_PPV_ARGS(&videoDevice_)))) return false;
        if (FAILED(context_->QueryInterface(IID_PPV_ARGS(&videoContext_)))) return false;

        // Allocate NV12 output texture ring
        D3D11_TEXTURE2D_DESC td{};
        td.Width = static_cast<UINT>(outW_);
        td.Height = static_cast<UINT>(outH_);
        td.MipLevels = 1;
        td.ArraySize = 1;
        td.Format = DXGI_FORMAT_NV12;
        td.SampleDesc.Count = 1;
        td.Usage = D3D11_USAGE_DEFAULT;
        td.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;

        for (int i = 0; i < kNv12RingSize; ++i) {
            if (FAILED(device_->CreateTexture2D(&td, nullptr, &nv12Ring_[i]))) {
                return false;
            }
        }
        return ensureVpSourceSize(outW_, outH_);
    }

    bool ensureVpSourceSize(int srcW, int srcH) {
        if (vp_ && vpSrcW_ == srcW && vpSrcH_ == srcH) return true;
        vp_.Reset();
        vpEnum_.Reset();
        for (int i = 0; i < kNv12RingSize; ++i) nv12OutViews_[i].Reset();

        D3D11_VIDEO_PROCESSOR_CONTENT_DESC cdesc{};
        cdesc.InputFrameFormat = D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE;
        cdesc.InputFrameRate.Numerator = static_cast<UINT>(fps_);
        cdesc.InputFrameRate.Denominator = 1;
        cdesc.InputWidth = static_cast<UINT>(srcW);
        cdesc.InputHeight = static_cast<UINT>(srcH);
        cdesc.OutputFrameRate.Numerator = static_cast<UINT>(fps_);
        cdesc.OutputFrameRate.Denominator = 1;
        cdesc.OutputWidth = static_cast<UINT>(outW_);
        cdesc.OutputHeight = static_cast<UINT>(outH_);
        cdesc.Usage = D3D11_VIDEO_USAGE_PLAYBACK_NORMAL;

        if (FAILED(videoDevice_->CreateVideoProcessorEnumerator(&cdesc, &vpEnum_))) return false;
        if (FAILED(videoDevice_->CreateVideoProcessor(vpEnum_.Get(), 0, &vp_))) return false;

        // Explicit BT.709 RGB full -> YCbCr studio color conversion
        D3D11_VIDEO_PROCESSOR_COLOR_SPACE inCs{};
        inCs.Usage = 0;
        inCs.RGB_Range = 0; // full 0-255
        inCs.YCbCr_Matrix = 1; // BT.709
        inCs.Nominal_Range = D3D11_VIDEO_PROCESSOR_NOMINAL_RANGE_0_255;
        videoContext_->VideoProcessorSetStreamColorSpace(vp_.Get(), 0, &inCs);

        D3D11_VIDEO_PROCESSOR_COLOR_SPACE outCs{};
        outCs.Usage = 0;
        outCs.RGB_Range = 0;
        outCs.YCbCr_Matrix = 1; // BT.709
        outCs.Nominal_Range = D3D11_VIDEO_PROCESSOR_NOMINAL_RANGE_16_235;
        videoContext_->VideoProcessorSetOutputColorSpace(vp_.Get(), &outCs);

        D3D11_VIDEO_PROCESSOR_OUTPUT_VIEW_DESC ovd{};
        ovd.ViewDimension = D3D11_VPOV_DIMENSION_TEXTURE2D;
        ovd.Texture2D.MipSlice = 0;
        for (int i = 0; i < kNv12RingSize; ++i) {
            if (FAILED(videoDevice_->CreateVideoProcessorOutputView(nv12Ring_[i].Get(), vpEnum_.Get(), &ovd, &nv12OutViews_[i]))) {
                return false;
            }
        }
        vpSrcW_ = srcW;
        vpSrcH_ = srcH;
        return true;
    }

    bool ensureStaging(int w, int h) {
        if (staging_ && stagingW_ == w && stagingH_ == h) return true;
        staging_.Reset();
        D3D11_TEXTURE2D_DESC td{};
        td.Width = static_cast<UINT>(w);
        td.Height = static_cast<UINT>(h);
        td.MipLevels = 1;
        td.ArraySize = 1;
        td.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
        td.SampleDesc.Count = 1;
        td.Usage = D3D11_USAGE_STAGING;
        td.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
        if (FAILED(device_->CreateTexture2D(&td, nullptr, &staging_))) return false;
        stagingW_ = w;
        stagingH_ = h;
        return true;
    }

    ID3D11Device* device_ = nullptr;
    ID3D11DeviceContext* context_ = nullptr;
    ComPtr<IMFSinkWriter> writer_;
    DWORD streamIdx_ = 0;
    int outW_ = 1920;
    int outH_ = 1080;
    int fps_ = 30;
    int bitrate_ = 8000000;
    bool useGpuPath_ = false;

    ComPtr<ID3D11VideoDevice> videoDevice_;
    ComPtr<ID3D11VideoContext> videoContext_;
    ComPtr<ID3D11VideoProcessorEnumerator> vpEnum_;
    ComPtr<ID3D11VideoProcessor> vp_;
    ComPtr<ID3D11Texture2D> nv12Ring_[kNv12RingSize];
    ComPtr<ID3D11VideoProcessorOutputView> nv12OutViews_[kNv12RingSize];
    int ringIdx_ = 0;
    int vpSrcW_ = 0;
    int vpSrcH_ = 0;

    void setFail(const char* stage, HRESULT hr) {
        char buf[160];
        std::snprintf(buf, sizeof(buf), "%s hr=0x%08lx", stage, static_cast<unsigned long>(hr));
        lastErr_ = buf;
    }

    ComPtr<ID3D11Texture2D> staging_;
    int stagingW_ = 0;
    int stagingH_ = 0;
    std::string lastErr_;
};

struct WgcCaptureSession {
    ComPtr<ID3D11Device> device;
    ComPtr<ID3D11DeviceContext> context;
    ComPtr<IMFDXGIDeviceManager> dxgiMgr;
    UINT resetToken = 0;
    ComPtr<WGD3D::IDirect3DDevice> winrtDevice;
    ComPtr<WGC::IGraphicsCaptureItem> item;
    ComPtr<WGC::IDirect3D11CaptureFramePool> framePool;
    ComPtr<WGC::IGraphicsCaptureSession> session;
    ABI::Windows::Graphics::SizeInt32 poolSize{};
    EventRegistrationToken arrivedToken{};
    HANDLE frameEvent = nullptr;

    ComPtr<ID3D11Texture2D> heldTex;
    int heldW = 0;
    int heldH = 0;
    ComPtr<ID3D11Texture2D> readbackTex;
    int readbackW = 0;
    int readbackH = 0;
    std::atomic<int> arrivedCount{0};
    int drainedCount = 0;
    HRESULT lastDrainHr = S_OK;

    ~WgcCaptureSession() { stop(); }

    bool start(HWND hwnd, std::string& errOut) {
        D3D_FEATURE_LEVEL fls[] = {D3D_FEATURE_LEVEL_11_1, D3D_FEATURE_LEVEL_11_0};
        D3D_FEATURE_LEVEL fl{};
        HRESULT hr = D3D11CreateDevice(
            nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr,
            D3D11_CREATE_DEVICE_BGRA_SUPPORT | D3D11_CREATE_DEVICE_VIDEO_SUPPORT,
            fls, ARRAYSIZE(fls), D3D11_SDK_VERSION,
            &device, &fl, &context);
        if (FAILED(hr)) {
            hr = D3D11CreateDevice(
                nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr,
                D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                fls, ARRAYSIZE(fls), D3D11_SDK_VERSION,
                &device, &fl, &context);
        }
        if (FAILED(hr) || !device) {
            errOut = "D3D11CreateDevice failed";
            return false;
        }
        ComPtr<ID3D10Multithread> mt;
        if (SUCCEEDED(device.As(&mt)) && mt) mt->SetMultithreadProtected(TRUE);

        if (SUCCEEDED(MFCreateDXGIDeviceManager(&resetToken, &dxgiMgr)) && dxgiMgr) {
            dxgiMgr->ResetDevice(device.Get(), resetToken);
        }

        ComPtr<IDXGIDevice> dxgiDev;
        if (FAILED(device.As(&dxgiDev))) {
            errOut = "QI IDXGIDevice failed";
            return false;
        }
        ComPtr<IInspectable> inspDev;
        hr = CreateDirect3D11DeviceFromDXGIDevice(dxgiDev.Get(), &inspDev);
        if (FAILED(hr) || FAILED(inspDev.As(&winrtDevice))) {
            errOut = "CreateDirect3D11DeviceFromDXGIDevice failed";
            return false;
        }

        ComPtr<IGraphicsCaptureItemInterop> interop;
        hr = RoGetActivationFactory(
            HStringReference(RuntimeClass_Windows_Graphics_Capture_GraphicsCaptureItem).Get(),
            IID_PPV_ARGS(&interop));
        if (FAILED(hr) || !interop) {
            errOut = "RoGetActivationFactory(GraphicsCaptureItem) failed";
            return false;
        }
        hr = interop->CreateForWindow(hwnd, IID_PPV_ARGS(&item));
        if (FAILED(hr) || !item) {
            errOut = "IGraphicsCaptureItemInterop::CreateForWindow failed";
            return false;
        }
        item->get_Size(&poolSize);
        if (poolSize.Width <= 0 || poolSize.Height <= 0) {
            errOut = "WGC item size is zero";
            return false;
        }

        ComPtr<WGC::IDirect3D11CaptureFramePoolStatics2> poolStatics2;
        hr = RoGetActivationFactory(
            HStringReference(RuntimeClass_Windows_Graphics_Capture_Direct3D11CaptureFramePool).Get(),
            IID_PPV_ARGS(&poolStatics2));
        if (SUCCEEDED(hr) && poolStatics2) {
            hr = poolStatics2->CreateFreeThreaded(
                winrtDevice.Get(),
                WGD::DirectXPixelFormat_B8G8R8A8UIntNormalized,
                2,
                poolSize,
                &framePool);
        } else {
            ComPtr<WGC::IDirect3D11CaptureFramePoolStatics> poolStatics;
            hr = RoGetActivationFactory(
                HStringReference(RuntimeClass_Windows_Graphics_Capture_Direct3D11CaptureFramePool).Get(),
                IID_PPV_ARGS(&poolStatics));
            if (SUCCEEDED(hr) && poolStatics) {
                hr = poolStatics->Create(
                    winrtDevice.Get(),
                    WGD::DirectXPixelFormat_B8G8R8A8UIntNormalized,
                    2,
                    poolSize,
                    &framePool);
            }
        }
        if (FAILED(hr) || !framePool) {
            errOut = "CreateFreeThreaded frame pool failed";
            return false;
        }

        frameEvent = ::CreateEventW(nullptr, FALSE, FALSE, nullptr);
        using ArrivedHandler = ABI::Windows::Foundation::ITypedEventHandler<WGC::Direct3D11CaptureFramePool*, IInspectable*>;
        auto cb = Microsoft::WRL::Callback<
            Microsoft::WRL::Implements<Microsoft::WRL::RuntimeClassFlags<Microsoft::WRL::ClassicCom>, ArrivedHandler, Microsoft::WRL::FtmBase>>(
            [ev = frameEvent, cnt = &arrivedCount](WGC::IDirect3D11CaptureFramePool*, IInspectable*) -> HRESULT {
                cnt->fetch_add(1, std::memory_order_relaxed);
                if (ev) ::SetEvent(ev);
                return S_OK;
            });
        framePool->add_FrameArrived(cb.Get(), &arrivedToken);

        hr = framePool->CreateCaptureSession(item.Get(), &session);
        if (FAILED(hr) || !session) {
            errOut = "CreateCaptureSession failed";
            return false;
        }
        ComPtr<WGC::IGraphicsCaptureSession2> sess2;
        if (SUCCEEDED(session.As(&sess2)) && sess2) {
            sess2->put_IsCursorCaptureEnabled(FALSE);
        }
        ComPtr<WGC::IGraphicsCaptureSession3> sess3;
        if (SUCCEEDED(session.As(&sess3)) && sess3) {
            sess3->put_IsBorderRequired(FALSE);
        }

        hr = session->StartCapture();
        if (FAILED(hr)) {
            errOut = "StartCapture failed";
            return false;
        }
        return true;
    }

    // Drain all pending WGC frames, copying the newest into heldTex so WGC buffers are freed immediately
    bool drainLatestFrame() {
        if (!framePool) return false;
        bool gotAny = false;
        for (int tries = 0; tries < 8; ++tries) {
            ComPtr<WGC::IDirect3D11CaptureFrame> frame;
            if (FAILED(framePool->TryGetNextFrame(&frame)) || !frame) break;

            ABI::Windows::Graphics::SizeInt32 sz{};
            frame->get_ContentSize(&sz);
            ComPtr<WGD3D::IDirect3DSurface> surf;
            if (SUCCEEDED(frame->get_Surface(&surf)) && surf) {
                ComPtr<Windows::Graphics::DirectX::Direct3D11::IDirect3DDxgiInterfaceAccess> access;
                if (SUCCEEDED(surf.As(&access)) && access) {
                    ComPtr<ID3D11Texture2D> srcTex;
                    if (SUCCEEDED(access->GetInterface(IID_PPV_ARGS(&srcTex))) && srcTex) {
                        D3D11_TEXTURE2D_DESC sd{};
                        srcTex->GetDesc(&sd);
                        int cw = (sz.Width > 0) ? std::min<int>(sz.Width, static_cast<int>(sd.Width)) : static_cast<int>(sd.Width);
                        int ch = (sz.Height > 0) ? std::min<int>(sz.Height, static_cast<int>(sd.Height)) : static_cast<int>(sd.Height);
                        if (cw >= 32 && ch >= 32) {
                            if (!heldTex || heldW != cw || heldH != ch) {
                                heldTex.Reset();
                                D3D11_TEXTURE2D_DESC hd{};
                                hd.Width = static_cast<UINT>(cw);
                                hd.Height = static_cast<UINT>(ch);
                                hd.MipLevels = 1;
                                hd.ArraySize = 1;
                                hd.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
                                hd.SampleDesc.Count = 1;
                                hd.Usage = D3D11_USAGE_DEFAULT;
                                hd.BindFlags = D3D11_BIND_SHADER_RESOURCE | D3D11_BIND_RENDER_TARGET;
                                if (SUCCEEDED(device->CreateTexture2D(&hd, nullptr, &heldTex))) {
                                    heldW = cw;
                                    heldH = ch;
                                }
                            }
                            if (heldTex) {
                                D3D11_BOX box{0, 0, 0, static_cast<UINT>(cw), static_cast<UINT>(ch), 1};
                                context->CopySubresourceRegion(heldTex.Get(), 0, 0, 0, 0, srcTex.Get(), 0, &box);
                                ++drainedCount;
                                gotAny = true;
                            }
                        }
                    } else {
                        lastDrainHr = E_NOINTERFACE;
                    }
                }
            }

            // Close WGC frame immediately to release buffer back to pool
            ComPtr<ABI::Windows::Foundation::IClosable> closable;
            if (SUCCEEDED(frame.As(&closable)) && closable) closable->Close();

            if (sz.Width > 0 && sz.Height > 0 && (sz.Width != poolSize.Width || sz.Height != poolSize.Height)) {
                poolSize = sz;
                framePool->Recreate(winrtDevice.Get(), WGD::DirectXPixelFormat_B8G8R8A8UIntNormalized, 2, poolSize);
            }
        }
        return gotAny;
    }

    bool readHeldStats(FrameStats& outStats, bool alsoSaveJpg, const std::wstring& jpgPath, bool& jpgSaved) {
        if (!heldTex || heldW < 32 || heldH < 32) return false;
        if (!readbackTex || readbackW != heldW || readbackH != heldH) {
            readbackTex.Reset();
            D3D11_TEXTURE2D_DESC td{};
            td.Width = static_cast<UINT>(heldW);
            td.Height = static_cast<UINT>(heldH);
            td.MipLevels = 1;
            td.ArraySize = 1;
            td.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
            td.SampleDesc.Count = 1;
            td.Usage = D3D11_USAGE_STAGING;
            td.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
            if (FAILED(device->CreateTexture2D(&td, nullptr, &readbackTex))) return false;
            readbackW = heldW;
            readbackH = heldH;
        }
        context->CopyResource(readbackTex.Get(), heldTex.Get());
        D3D11_MAPPED_SUBRESOURCE mapped{};
        if (FAILED(context->Map(readbackTex.Get(), 0, D3D11_MAP_READ, 0, &mapped))) return false;
        outStats = computeBgraFrameStats(static_cast<const uint8_t*>(mapped.pData), static_cast<int>(mapped.RowPitch), heldW, heldH);
        if (alsoSaveJpg && !jpgPath.empty()) {
            jpgSaved = saveBgraToJpegAtomic(static_cast<const uint8_t*>(mapped.pData), static_cast<int>(mapped.RowPitch), heldW, heldH, jpgPath);
        }
        context->Unmap(readbackTex.Get(), 0);
        return true;
    }

    void stop() {
        if (framePool && arrivedToken.value != 0) {
            framePool->remove_FrameArrived(arrivedToken);
            arrivedToken.value = 0;
        }
        if (session) {
            ComPtr<ABI::Windows::Foundation::IClosable> c;
            if (SUCCEEDED(session.As(&c)) && c) c->Close();
            session.Reset();
        }
        if (framePool) {
            ComPtr<ABI::Windows::Foundation::IClosable> c;
            if (SUCCEEDED(framePool.As(&c)) && c) c->Close();
            framePool.Reset();
        }
        item.Reset();
        winrtDevice.Reset();
        if (frameEvent) {
            ::CloseHandle(frameEvent);
            frameEvent = nullptr;
        }
        readbackTex.Reset();
        heldTex.Reset();
        dxgiMgr.Reset();
        context.Reset();
        device.Reset();
    }
};

WeRecordResult recordSingleHwnd(
    HWND hwnd,
    const std::string& projectDir,
    const std::wstring& outMp4W,
    const std::wstring& outJpgW,
    const WeRecordOptions& opts,
    bool isWeb,
    bool reusingWin,
    const std::vector<float>& prevThumb,
    std::vector<float>& outLastThumb) {
    WeRecordResult res;
    res.projectDir = projectDir;
    res.mp4Path = wideToUtf8(outMp4W);
    res.jpgPath = wideToUtf8(outJpgW);
    double tStart = steadyNowSec();

    WgcCaptureSession cap;
    std::string capErr;
    if (!cap.start(hwnd, capErr)) {
        res.error = capErr;
        return res;
    }

    double minWait = isWeb ? 1.1 : 0.25;
    double maxWait = isWeb ? 9.0 : 4.0;
    double reqStd = isWeb ? 22.0 : 9.0;
    double reqMean = isWeb ? 11.0 : 5.0;
    double reqEdge = isWeb ? 4.5 : 2.2;
    bool sawSwap = !reusingWin;
    bool ready = false;
    double t0 = steadyNowSec();

    FrameStats lastStats;
    while (steadyNowSec() - t0 < maxWait) {
        if (!::IsWindow(hwnd)) {
            res.error = "capture target window closed";
            return res;
        }
        if (cap.frameEvent) ::WaitForSingleObject(cap.frameEvent, 80);
        cap.drainLatestFrame();
        double elapsed = steadyNowSec() - t0;
        if (elapsed >= minWait && cap.heldTex) {
            bool dummyJpg = false;
            if (cap.readHeldStats(lastStats, false, L"", dummyJpg)) {
                if (!sawSwap) {
                    bool looksBlank = (lastStats.stdL < 2.5 && lastStats.meanL < 5.0);
                    bool looksChanged = !prevThumb.empty() && thumbMad(lastStats.thumb64x36, prevThumb) > 14.0;
                    if (looksBlank || looksChanged || elapsed >= 2.2) {
                        sawSwap = true;
                    }
                }
                if (sawSwap && lastStats.stdL >= reqStd && lastStats.meanL >= reqMean && lastStats.edgeL >= reqEdge) {
                    ready = true;
                    break;
                }
            }
        }
    }

    if (!ready && cap.heldTex) {
        bool dummyJpg = false;
        if (cap.readHeldStats(lastStats, false, L"", dummyJpg)) {
            if (sawSwap && (lastStats.stdL >= 5.0 || lastStats.meanL >= 7.0)) {
                ready = true;
            }
        }
    }
    if (!ready || !cap.heldTex) {
        char diag[256];
        std::snprintf(diag, sizeof(diag),
            "capture target produced no valid non-blank frames (arrived=%d drained=%d held=%dx%d mean=%.1f std=%.1f edge=%.1f)",
            cap.arrivedCount.load(), cap.drainedCount, cap.heldW, cap.heldH,
            lastStats.meanL, lastStats.stdL, lastStats.edgeL);
        res.error = diag;
        return res;
    }

    // Brief post-ready settle (lets Scene shader passes & CEF intro animations finish cleanly)
    double settleSec = isWeb ? 1.15 : 0.35;
    double tSettle = steadyNowSec();
    while (steadyNowSec() - tSettle < settleSec) {
        if (cap.frameEvent) ::WaitForSingleObject(cap.frameEvent, 35);
        cap.drainLatestFrame();
    }

    // Grab initial baseline thumb + initial still backup before encoding starts
    bool jpgSaved = false;
    if (opts.saveStill && !outJpgW.empty()) {
        cap.readHeldStats(lastStats, true, outJpgW, jpgSaved);
    } else {
        cap.readHeldStats(lastStats, false, L"", jpgSaved);
    }
    outLastThumb = lastStats.thumb64x36;

    // Open Media Foundation H.264 bf=0, refs=1 SinkWriter to atomic temp path
    std::wstring tmpMp4W = outMp4W + L"." + std::to_wstring(::GetCurrentProcessId()) + L".tmp.mp4";
    ::DeleteFileW(tmpMp4W.c_str());

    H264SinkEncoder enc;
    if (!enc.open(cap.device.Get(), cap.context.Get(), cap.dxgiMgr.Get(), tmpMp4W, opts.width, opts.height, opts.fps, opts.bitrate)) {
        ::DeleteFileW(tmpMp4W.c_str());
        res.error = "failed to open Media Foundation H.264 SinkWriter";
        return res;
    }

    int totalFrames = std::max(15, static_cast<int>(std::llround(opts.durationSec * opts.fps)));
    int stillFrameIdx = std::min(totalFrames - 1, std::max(1, opts.fps / 2));
    int64_t frameDurHns = 10000000LL / std::max(1, opts.fps);
    double recStart = steadyNowSec();
    int written = 0;

    for (int f = 0; f < totalFrames; ++f) {
        double targetTime = recStart + static_cast<double>(f) / static_cast<double>(opts.fps);
        for (;;) {
            cap.drainLatestFrame();
            double rem = targetTime - steadyNowSec();
            if (rem <= 0.001) break;
            DWORD waitMs = static_cast<DWORD>(std::min(25.0, rem * 1000.0));
            if (cap.frameEvent && waitMs > 0) {
                ::WaitForSingleObject(cap.frameEvent, waitMs);
            } else {
                ::Sleep(1);
            }
        }
        cap.drainLatestFrame();
        if (!cap.heldTex) continue;
        // Overwrite _ext.jpg from a mid-stream settled WGC frame so still & clip are 100% pixel-identical
        if (f == stillFrameIdx && opts.saveStill && !outJpgW.empty()) {
            FrameStats midStats{};
            bool midSaved = false;
            if (cap.readHeldStats(midStats, true, outJpgW, midSaved) && midSaved) {
                jpgSaved = true;
                outLastThumb = midStats.thumb64x36;
            }
        }
        int64_t ptsHns = static_cast<int64_t>(f) * frameDurHns;
        if (enc.writeBgraTexture(cap.heldTex.Get(), ptsHns, frameDurHns)) {
            ++written;
        } else if (f == 0 && enc.usedHardware()) {
            // Runtime fallback if driver rejects GPU DXGI surface input on frame 0
            if (enc.switchToCpuFallback(tmpMp4W) && enc.writeBgraTexture(cap.heldTex.Get(), ptsHns, frameDurHns)) {
                ++written;
            }
        }
    }

    bool finOk = enc.close(true);
    res.usedHardwareEncoder = enc.usedHardware();
    res.framesEncoded = written;
    res.elapsedSec = steadyNowSec() - tStart;
    cap.stop();

    if (!finOk || written < 10 || !fileExistsAndBiggerThan(tmpMp4W, 12288)) {
        ::DeleteFileW(tmpMp4W.c_str());
        res.error = "H.264 MP4 finalization failed or output too small (" + enc.lastError() + ")";
        return res;
    }
    if (!::MoveFileExW(tmpMp4W.c_str(), outMp4W.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
        ::DeleteFileW(tmpMp4W.c_str());
        res.error = "failed to move MP4 into cache path";
        return res;
    }

    res.ok = true;
    if (!jpgSaved && !fileExistsAndBiggerThan(outJpgW, 4096)) {
        res.jpgPath.clear();
    }
    return res;
}

} // namespace

std::string WeRecorder::weCacheDir() {
    wchar_t buf[MAX_PATH]{};
    DWORD n = ::GetEnvironmentVariableW(L"LOCALAPPDATA", buf, MAX_PATH);
    std::wstring base = (n > 0 && n < MAX_PATH) ? std::wstring(buf, n) : L".";
    std::wstring dir = base + L"\\YASB\\data\\Wallpapers\\we_hd_previews";
    std::error_code ec;
    std::filesystem::create_directories(dir, ec);
    return wideToUtf8(dir);
}

std::string WeRecorder::weCacheKey(const std::string& projectDir) {
    std::string norm = normalizeDirForKey(projectDir);
    if (norm.empty()) return {};
    return md5Hex16(norm);
}

std::string WeRecorder::resolveWeExe(const std::string& hint) {
    auto exists = [](const std::string& p) {
        if (p.empty()) return false;
        std::wstring w = utf8ToWide(p);
        DWORD a = ::GetFileAttributesW(w.c_str());
        return a != INVALID_FILE_ATTRIBUTES && !(a & FILE_ATTRIBUTE_DIRECTORY);
    };
    if (exists(hint)) return hint;
    const char* cands[] = {
        "C:\\Program Files (x86)\\Steam\\steamapps\\common\\wallpaper_engine\\wallpaper64.exe",
        "C:\\Program Files (x86)\\Steam\\steamapps\\common\\wallpaper_engine\\wallpaper32.exe",
        "C:\\Program Files\\Steam\\steamapps\\common\\wallpaper_engine\\wallpaper64.exe",
        "C:\\Program Files\\Steam\\steamapps\\common\\wallpaper_engine\\wallpaper32.exe",
        "D:\\SteamLibrary\\steamapps\\common\\wallpaper_engine\\wallpaper64.exe",
        "E:\\SteamLibrary\\steamapps\\common\\wallpaper_engine\\wallpaper64.exe",
    };
    for (const char* c : cands) {
        if (exists(c)) return c;
    }
    return {};
}

std::vector<WeRecordResult> WeRecorder::recordBatch(
    const std::vector<std::string>& projectDirs,
    const WeRecordOptions& opts,
    const std::string& explicitOutMp4,
    const std::string& explicitOutJpg) {
    std::vector<WeRecordResult> out;
    if (projectDirs.empty()) return out;

    RoInitialize(RO_INIT_MULTITHREADED);
    MFStartup(MF_VERSION, MFSTARTUP_NOSOCKET);

    std::string exeUtf8 = resolveWeExe(opts.weExePath);
    if (exeUtf8.empty()) {
        for (const auto& d : projectDirs) {
            WeRecordResult r;
            r.projectDir = d;
            r.error = "wallpaper_engine executable not found";
            out.push_back(std::move(r));
        }
        MFShutdown();
        RoUninitialize();
        return out;
    }
    std::wstring exeW = utf8ToWide(exeUtf8);

    HWND tray = ::FindWindowW(L"WPETrayWindow", nullptr);
    if (!isHwndResponsive(tray, 500)) {
        for (const auto& d : projectDirs) {
            WeRecordResult r;
            r.projectDir = d;
            r.error = "Wallpaper Engine tray window not responsive";
            out.push_back(std::move(r));
        }
        MFShutdown();
        RoUninitialize();
        return out;
    }

    // Serialize across processes using the exact same mutex as we-hd-preview.py
    HANDLE capMutex = ::CreateMutexW(nullptr, FALSE, L"Local\\MatterWeAnimCapMutex");
    bool locked = false;
    if (capMutex) {
        DWORD rc = ::WaitForSingleObject(capMutex, 120000);
        locked = (rc == WAIT_OBJECT_0 || rc == WAIT_ABANDONED);
        if (!locked) {
            ::CloseHandle(capMutex);
            MFShutdown();
            RoUninitialize();
            return out;
        }
    }

    std::string cdir = weCacheDir();
    HWND prevFg = ::GetForegroundWindow();
    bool openedAny = false;
    std::vector<float> prevThumb;

    for (size_t idx = 0; idx < projectDirs.size(); ++idx) {
        const std::string& dir = projectDirs[idx];
        std::wstring pjW = utf8ToWide(dir) + L"\\project.json";
        if (!fileExistsAndBiggerThan(pjW, 10)) {
            WeRecordResult r;
            r.projectDir = dir;
            r.error = "project.json missing";
            out.push_back(std::move(r));
            continue;
        }

        // Read project.json to determine type
        std::string rawMeta;
        {
            std::ifstream ifs(std::filesystem::path(pjW), std::ios::binary);
            if (ifs) rawMeta.assign((std::istreambuf_iterator<char>(ifs)), std::istreambuf_iterator<char>());
        }
        json::Value meta;
        json::parse(rawMeta, meta);
        std::string wt = meta.str("type", "scene");
        for (char& c : wt) c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
        std::string fileRel = meta.str("file", "");
        std::string fileLow = fileRel;
        for (char& c : fileLow) c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
        bool isWeb = (wt == "web" || wt == "application" ||
                      (fileLow.size() >= 5 && fileLow.substr(fileLow.size() - 5) == ".html") ||
                      (fileLow.size() >= 4 && fileLow.substr(fileLow.size() - 4) == ".htm"));

        std::string key = weCacheKey(dir);
        std::wstring outMp4W = (!explicitOutMp4.empty() && projectDirs.size() == 1)
            ? utf8ToWide(explicitOutMp4)
            : utf8ToWide(cdir + "\\" + key + "_clip.mp4");
        std::wstring outJpgW = (!explicitOutJpg.empty() && projectDirs.size() == 1)
            ? utf8ToWide(explicitOutJpg)
            : utf8ToWide(cdir + "\\" + key + "_ext.jpg");

        if (!opts.force && fileExistsAndBiggerThan(outMp4W, 16384)) {
            WeRecordResult r;
            r.ok = true;
            r.cached = true;
            r.projectDir = dir;
            r.mp4Path = wideToUtf8(outMp4W);
            r.jpgPath = fileExistsAndBiggerThan(outJpgW, 4096) ? wideToUtf8(outJpgW) : "";
            out.push_back(std::move(r));
            continue;
        }

        HWND existing = ::FindWindowW(nullptr, kRecWinName);
        bool reusing = (existing && ::IsWindow(existing));
        if (reusing && isWeb) {
            closeNamedWeWindow(exeW, kRecWinName);
            ::Sleep(220);
            existing = ::FindWindowW(nullptr, kRecWinName);
            reusing = (existing && ::IsWindow(existing));
            prevThumb.clear();
        }

        POINT anchor = getWgcAnchorPoint();
        std::wstring openArgs =
            L"-control openWallpaper -file \"" + pjW + L"\" "
            L"-playInWindow \"" + std::wstring(kRecWinName) + L"\" "
            L"-x " + std::to_wstring(anchor.x) + L" -y " + std::to_wstring(anchor.y) + L" "
            L"-width " + std::to_wstring(opts.width) + L" -height " + std::to_wstring(opts.height) + L" "
            L"-borderless -activate 0";

        if (!runProcessSerializedWeControl(exeW, openArgs, false)) {
            WeRecordResult r;
            r.projectDir = dir;
            r.error = "failed to invoke WE openWallpaper";
            out.push_back(std::move(r));
            break;
        }
        openedAny = true;

        HWND hwnd = nullptr;
        double tFind = steadyNowSec();
        while (steadyNowSec() - tFind < 4.5) {
            hwnd = ::FindWindowW(nullptr, kRecWinName);
            if (hwnd && ::IsWindow(hwnd)) {
                cloakForWgcCapture(hwnd, true, opts.width, opts.height);
                if (prevFg && ::GetForegroundWindow() == hwnd) {
                    ::SetForegroundWindow(prevFg);
                }
                break;
            }
            ::Sleep(8);
        }
        if (!hwnd || !::IsWindow(hwnd)) {
            WeRecordResult r;
            r.projectDir = dir;
            r.error = "WE capture window did not appear";
            out.push_back(std::move(r));
            continue;
        }

        // Always overwrite _ext.jpg with the authoritative WGC frame when recording a fresh clip
        // (prevents stale/broken PrintWindow or partial scene.pkg stills from lingering!)
        WeRecordOptions itemOpts = opts;

        std::vector<float> newThumb;
        WeRecordResult r = recordSingleHwnd(hwnd, dir, outMp4W, outJpgW, itemOpts, isWeb, reusing, prevThumb, newThumb);
        if (!newThumb.empty()) prevThumb = std::move(newThumb);
        out.push_back(std::move(r));
    }

    if (openedAny) {
        closeNamedWeWindow(exeW, kRecWinName);
    }
    if (prevFg && ::IsWindow(prevFg)) {
        ::SetForegroundWindow(prevFg);
    }

    if (capMutex) {
        if (locked) ::ReleaseMutex(capMutex);
        ::CloseHandle(capMutex);
    }
    MFShutdown();
    RoUninitialize();
    return out;
}

WeRecordResult WeRecorder::recordSelfTest(
    const std::string& outMp4Path,
    int width,
    int height,
    int fps,
    double durationSec) {
    WeRecordResult res;
    res.mp4Path = outMp4Path;

    RoInitialize(RO_INIT_MULTITHREADED);
    MFStartup(MF_VERSION, MFSTARTUP_NOSOCKET);

    // Spawn a tiny offscreen animated test window on a worker thread so WGC has a real DWM window to capture
    std::atomic<bool> stopWin{false};
    std::atomic<HWND> testHwnd{nullptr};
    HANDLE readyEv = ::CreateEventW(nullptr, TRUE, FALSE, nullptr);

    std::thread winThread([&]() {
        static std::atomic<int> sTick{0};
        sTick.store(0, std::memory_order_relaxed);

        WNDCLASSEXW wc{};
        wc.cbSize = sizeof(wc);
        wc.lpfnWndProc = [](HWND h, UINT m, WPARAM w, LPARAM l) -> LRESULT {
            if (m == WM_ERASEBKGND) return 1;
            if (m == WM_PAINT) {
                PAINTSTRUCT ps{};
                HDC hdc = ::BeginPaint(h, &ps);
                RECT rc{};
                ::GetClientRect(h, &rc);
                int cw = std::max(1, static_cast<int>(rc.right - rc.left));
                int ch = std::max(1, static_cast<int>(rc.bottom - rc.top));
                int t = sTick.load(std::memory_order_relaxed);
                int stripes = 12;
                int sw = std::max(1, cw / stripes);
                for (int s = 0; s < stripes; ++s) {
                    int x0 = (s * sw + t * 8) % cw;
                    int x1 = std::min(cw, x0 + sw);
                    COLORREF col = ((s & 1) == 0)
                        ? RGB(35 + (t * 3 + s * 17) % 180, 90 + (s * 13) % 140, 210)
                        : RGB(240, 195 - (s * 9) % 120, 50 + (t * 4) % 160);
                    RECT sr{x0, 0, x1, ch};
                    HBRUSH br = ::CreateSolidBrush(col);
                    ::FillRect(hdc, &sr, br);
                    ::DeleteObject(br);
                }
                ::EndPaint(h, &ps);
                return 0;
            }
            return ::DefWindowProcW(h, m, w, l);
        };
        wc.hInstance = ::GetModuleHandleW(nullptr);
        wc.lpszClassName = L"MatterWgcSelfTestWin";
        ::RegisterClassExW(&wc);

        POINT anchor = getWgcAnchorPoint();
        HWND hw = ::CreateWindowExW(
            WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TRANSPARENT | WS_EX_LAYERED,
            wc.lpszClassName, L"MatterWgcSelfTest",
            WS_POPUP | WS_VISIBLE,
            anchor.x, anchor.y, width, height,
            nullptr, nullptr, wc.hInstance, nullptr);
        if (hw) {
            ::SetLayeredWindowAttributes(hw, 0, 1, LWA_ALPHA);
            ::SetWindowPos(hw, HWND_BOTTOM, anchor.x, anchor.y, width, height, SWP_NOACTIVATE);
            removeFromTaskbarAndPeek(hw);
            testHwnd.store(hw, std::memory_order_release);
        }
        ::SetEvent(readyEv);

        while (hw && !stopWin.load(std::memory_order_acquire)) {
            sTick.fetch_add(1, std::memory_order_relaxed);
            ::InvalidateRect(hw, nullptr, FALSE);
            ::UpdateWindow(hw);
            MSG msg{};
            while (::PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
                ::TranslateMessage(&msg);
                ::DispatchMessageW(&msg);
            }
            ::Sleep(16);
        }
        if (hw) ::DestroyWindow(hw);
        ::UnregisterClassW(wc.lpszClassName, wc.hInstance);
    });

    ::WaitForSingleObject(readyEv, 3000);
    ::CloseHandle(readyEv);

    HWND hw = testHwnd.load(std::memory_order_acquire);
    if (hw && ::IsWindow(hw)) {
        WeRecordOptions opts;
        opts.width = width;
        opts.height = height;
        opts.fps = fps;
        opts.durationSec = durationSec;
        opts.bitrate = 5000000;
        opts.saveStill = false;
        std::vector<float> dummyPrev, dummyOut;
        res = recordSingleHwnd(hw, "self-test", utf8ToWide(outMp4Path), L"", opts, false, false, dummyPrev, dummyOut);
    } else {
        res.error = "failed to create self-test window";
    }

    stopWin.store(true, std::memory_order_release);
    if (winThread.joinable()) winThread.join();

    MFShutdown();
    RoUninitialize();
    return res;
}
