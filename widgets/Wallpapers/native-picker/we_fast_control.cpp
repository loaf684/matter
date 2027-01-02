#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#include <dwmapi.h>
#include <oleauto.h>
#include <tlhelp32.h>
#include <wincodec.h>
#include <wrl/client.h>

#include "we_fast_control.h"
#include "model.h"

#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <mutex>
#include <string>
#include <vector>

using Microsoft::WRL::ComPtr;

namespace we_fast {
namespace {

constexpr int kGridW = 16;
constexpr int kGridH = 9;
constexpr size_t kGridBytes = kGridW * kGridH * 3;
using RgbGrid = std::array<uint8_t, kGridBytes>;

struct FrameMetrics {
    bool ok = false;
    bool hasGrid = false;
    RgbGrid grid{};
    double meanLuma = 0.0;
    double stdLuma = 0.0;
    double meanEdge = 0.0;
    int width = 0;
    int height = 0;
};

struct CachedBaseline {
    std::mutex mtx;
    // Cached live desktop frame from recent /capture-desktop (avoids redundant PrintWindow before openWallpaper!)
    bool hasRecentLive = false;
    double recentLiveSec = 0.0;
    RgbGrid recentLiveGrid{};
    // Cached Windows static desktop wallpaper fingerprint (decoded once per path+mtime+aspect+style!)
    bool hasStatic = false;
    std::wstring staticPath;
    uint64_t staticMtime = 0;
    int staticSw = 0;
    int staticSh = 0;
    std::wstring staticStyle;
    RgbGrid staticGrid{};
};

CachedBaseline& cache() {
    static CachedBaseline g;
    return g;
}

double steadySec() {
    using namespace std::chrono;
    return duration<double>(steady_clock::now().time_since_epoch()).count();
}

std::string toLowerAscii(std::string s) {
    for (char& c : s) {
        if (c >= 'A' && c <= 'Z') c = static_cast<char>(c + ('a' - 'A'));
    }
    return s;
}

std::string normalizeDirLower(const std::string& path) {
    std::string s = path;
    for (char& c : s) if (c == '/') c = '\\';
    while (!s.empty() && s.back() == '\\') s.pop_back();
    return toLowerAscii(s);
}

std::string parentDirOf(const std::string& filePath) {
    std::string s = filePath;
    for (char& c : s) if (c == '/') c = '\\';
    auto pos = s.find_last_of('\\');
    if (pos == std::string::npos) return {};
    return s.substr(0, pos);
}

bool isGenSuperseded(const std::string& genFile, int64_t expectedGen) {
    if (genFile.empty() || expectedGen <= 0) return false;
    std::ifstream ifs(std::filesystem::path(utf8ToWide(genFile)), std::ios::binary);
    if (!ifs) return false;
    std::string txt;
    std::getline(ifs, txt);
    if (txt.empty()) return false;
    long long cur = std::strtoll(txt.c_str(), nullptr, 10);
    return cur > expectedGen;
}

bool sleepInterruptible(int ms, const std::string& genFile, int64_t expectedGen) {
    int rem = ms;
    while (rem > 0) {
        int step = std::min(rem, 15);
        ::Sleep(static_cast<DWORD>(step));
        rem -= step;
        if (isGenSuperseded(genFile, expectedGen)) return true;
    }
    return isGenSuperseded(genFile, expectedGen);
}

bool startsWithI(const std::wstring& s, const wchar_t* prefix) {
    size_t plen = std::wcslen(prefix);
    return s.size() >= plen && _wcsnicmp(s.c_str(), prefix, plen) == 0;
}

std::wstring getWindowClassStr(HWND hw) {
    if (!hw || !::IsWindow(hw)) return {};
    wchar_t cls[128]{};
    int n = ::GetClassNameW(hw, cls, 128);
    return (n > 0) ? std::wstring(cls, static_cast<size_t>(n)) : std::wstring{};
}

HWND findIntermediateD3dChild(HWND hw) {
    if (!hw || !::IsWindow(hw)) return nullptr;
    HWND d3dChild = nullptr;
    ::EnumChildWindows(hw, [](HWND ch, LPARAM lp) -> BOOL {
        if (!::IsWindowVisible(ch)) return TRUE;
        wchar_t cc[64]{};
        if (::GetClassNameW(ch, cc, 64) > 0 && std::wcscmp(cc, L"Intermediate D3D Window") == 0) {
            *reinterpret_cast<HWND*>(lp) = ch;
            return FALSE;
        }
        return TRUE;
    }, reinterpret_cast<LPARAM>(&d3dChild));
    return d3dChild;
}

bool findParentWorkerW(HWND hw, HWND& outPar, bool& outHasCrop, RECT& outCrop) {
    outPar = nullptr;
    outHasCrop = false;
    outCrop = {};
    if (!hw || !::IsWindow(hw)) return false;
    HWND par = ::GetParent(hw);
    if (!par || !::IsWindow(par)) return false;
    wchar_t pCls[64]{};
    if (::GetClassNameW(par, pCls, 64) <= 0 || std::wcscmp(pCls, L"WorkerW") != 0) return false;
    if (::FindWindowExW(par, nullptr, L"SHELLDLL_DefView", nullptr) != nullptr) return false;

    RECT pr{}, wr{};
    if (::GetWindowRect(par, &pr) && ::GetWindowRect(hw, &wr)) {
        int parW = pr.right - pr.left, parH = pr.bottom - pr.top;
        int relX = wr.left - pr.left, relY = wr.top - pr.top;
        int relW = wr.right - wr.left, relH = wr.bottom - wr.top;
        if (relW >= 16 && relH >= 16 && (relX > 0 || relY > 0 || relW < parW || relH < parH)) {
            int cx = std::max(0, relX), cy = std::max(0, relY);
            int cw = std::min(parW - cx, relW - std::max(0, -relX));
            int ch = std::min(parH - cy, relH - std::max(0, -relY));
            if (cw >= 16 && ch >= 16) {
                outHasCrop = true;
                outCrop = {cx, cy, cx + cw, cy + ch};
            }
        }
    }
    outPar = par;
    return true;
}

bool isWpeLiveChild(const std::wstring& cls, const std::wstring& title) {
    if (cls == L"WPEUIFadeWindow" || cls == L"WPETrayWindow" || cls == L"WPEEventWindow") return false;
    return title == L"WPELiveWallpaper" || title == L"WPEVideoWallpaper"
        || startsWithI(cls, L"WPEDesktop")
        || startsWithI(cls, L"WPEVideo")
        || startsWithI(cls, L"WPEApp")
        || cls == L"WPELiveWallpaper" || cls == L"WPEVideoWallpaper";
}

struct FindWpeCtx {
    HWND best = nullptr;
    int64_t bestArea = 0;
};

void considerWpeWindow(HWND hw, FindWpeCtx& ctx) {
    if (!hw || !::IsWindowVisible(hw)) return;
    wchar_t clsBuf[128]{};
    wchar_t titleBuf[128]{};
    int nc = ::GetClassNameW(hw, clsBuf, 128);
    int nt = ::GetWindowTextW(hw, titleBuf, 128);
    std::wstring cls(clsBuf, nc > 0 ? static_cast<size_t>(nc) : 0);
    std::wstring title(titleBuf, nt > 0 ? static_cast<size_t>(nt) : 0);
    if (!isWpeLiveChild(cls, title)) return;
    RECT rc{};
    if (!::GetWindowRect(hw, &rc)) return;
    int64_t w = static_cast<int64_t>(rc.right - rc.left);
    int64_t h = static_cast<int64_t>(rc.bottom - rc.top);
    if (w < 200 || h < 150) return;
    int64_t area = w * h;
    if (area > ctx.bestArea) {
        ctx.bestArea = area;
        ctx.best = hw;
    }
}

HWND getActiveWpeHwnd() {
    FindWpeCtx ctx{};
    auto enumChild = [](HWND hw, LPARAM lp) -> BOOL {
        auto* c = reinterpret_cast<FindWpeCtx*>(lp);
        considerWpeWindow(hw, *c);
        return TRUE;
    };

    // Check children of Progman & every WorkerW first (fast path)
    if (HWND prog = ::FindWindowW(L"Progman", nullptr)) {
        ::EnumChildWindows(prog, enumChild, reinterpret_cast<LPARAM>(&ctx));
    }
    HWND worker = nullptr;
    while ((worker = ::FindWindowExW(nullptr, worker, L"WorkerW", nullptr)) != nullptr) {
        ::EnumChildWindows(worker, enumChild, reinterpret_cast<LPARAM>(&ctx));
    }
    if (ctx.best) return ctx.best;

    // Fallback: top-level windows
    ::EnumWindows([](HWND hw, LPARAM lp) -> BOOL {
        auto* c = reinterpret_cast<FindWpeCtx*>(lp);
        considerWpeWindow(hw, *c);
        return TRUE;
    }, reinterpret_cast<LPARAM>(&ctx));
    return ctx.best;
}

bool isWpeFadeWindowVisible() {
    bool found = false;
    auto checkChild = [](HWND hw, LPARAM lp) -> BOOL {
        if (!::IsWindowVisible(hw)) return TRUE;
        wchar_t cls[64]{};
        if (::GetClassNameW(hw, cls, 64) > 0 && std::wcscmp(cls, L"WPEUIFadeWindow") == 0) {
            *reinterpret_cast<bool*>(lp) = true;
            return FALSE;
        }
        return TRUE;
    };
    if (HWND prog = ::FindWindowW(L"Progman", nullptr)) {
        ::EnumChildWindows(prog, checkChild, reinterpret_cast<LPARAM>(&found));
        if (found) return true;
    }
    HWND worker = nullptr;
    while ((worker = ::FindWindowExW(nullptr, worker, L"WorkerW", nullptr)) != nullptr) {
        ::EnumChildWindows(worker, checkChild, reinterpret_cast<LPARAM>(&found));
        if (found) return true;
    }
    ::EnumWindows([](HWND hw, LPARAM lp) -> BOOL {
        if (!::IsWindowVisible(hw)) return TRUE;
        wchar_t cls[64]{};
        if (::GetClassNameW(hw, cls, 64) > 0 && std::wcscmp(cls, L"WPEUIFadeWindow") == 0) {
            *reinterpret_cast<bool*>(lp) = true;
            return FALSE;
        }
        return TRUE;
    }, reinterpret_cast<LPARAM>(&found));
    return found;
}

std::wstring resolveRunningWeExe(const std::string& hint) {
    if (!hint.empty()) {
        std::wstring wh = utf8ToWide(hint);
        if (::GetFileAttributesW(wh.c_str()) != INVALID_FILE_ATTRIBUTES) return wh;
    }
    HANDLE snap = ::CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (snap == INVALID_HANDLE_VALUE) return {};
    PROCESSENTRY32W pe{};
    pe.dwSize = sizeof(pe);
    std::wstring found;
    if (::Process32FirstW(snap, &pe)) {
        do {
            if (_wcsicmp(pe.szExeFile, L"wallpaper64.exe") == 0 || _wcsicmp(pe.szExeFile, L"wallpaper32.exe") == 0) {
                HANDLE hp = ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pe.th32ProcessID);
                if (hp) {
                    wchar_t pathBuf[4096]{};
                    DWORD sz = 4096;
                    if (::QueryFullProcessImageNameW(hp, 0, pathBuf, &sz) && sz > 0) {
                        found.assign(pathBuf, sz);
                    }
                    ::CloseHandle(hp);
                }
                if (!found.empty()) break;
            }
        } while (::Process32NextW(snap, &pe));
    }
    ::CloseHandle(snap);
    return found;
}

double computeRgbMad(const RgbGrid& a, const RgbGrid& b) {
    double sum = 0.0;
    for (size_t i = 0; i < kGridBytes; ++i) {
        sum += std::abs(static_cast<int>(a[i]) - static_cast<int>(b[i]));
    }
    return sum / static_cast<double>(kGridBytes);
}

void analyzeBgraBuffer(const uint8_t* bgra, int w, int h, int stride, FrameMetrics& out) {
    if (!bgra || w < 16 || h < 16) return;
    out.width = w;
    out.height = h;

    // Sample 16x9 RGB grid + luma mean/std/edge gradient
    double lumas[kGridW * kGridH]{};
    double sumL = 0.0;
    for (int gy = 0; gy < kGridH; ++gy) {
        int py = std::clamp(((gy * 2 + 1) * h) / (kGridH * 2), 0, h - 1);
        const uint8_t* row = bgra + static_cast<size_t>(py) * static_cast<size_t>(stride);
        for (int gx = 0; gx < kGridW; ++gx) {
            int px = std::clamp(((gx * 2 + 1) * w) / (kGridW * 2), 0, w - 1);
            const uint8_t* pxp = row + static_cast<size_t>(px) * 4;
            uint8_t b = pxp[0], g = pxp[1], r = pxp[2];
            size_t gi = static_cast<size_t>(gy * kGridW + gx);
            out.grid[gi * 3 + 0] = r;
            out.grid[gi * 3 + 1] = g;
            out.grid[gi * 3 + 2] = b;
            double l = 0.2126 * r + 0.7152 * g + 0.0722 * b;
            lumas[gi] = l;
            sumL += l;
        }
    }
    constexpr double kN = static_cast<double>(kGridW * kGridH);
    double mean = sumL / kN;
    double varSum = 0.0;
    for (int i = 0; i < kGridW * kGridH; ++i) {
        double d = lumas[i] - mean;
        varSum += d * d;
    }
    double edgeSum = 0.0;
    int edgeCnt = 0;
    for (int gy = 0; gy < kGridH; ++gy) {
        for (int gx = 0; gx < kGridW; ++gx) {
            int idx = gy * kGridW + gx;
            if (gx + 1 < kGridW) { edgeSum += std::abs(lumas[idx] - lumas[idx + 1]); ++edgeCnt; }
            if (gy + 1 < kGridH) { edgeSum += std::abs(lumas[idx] - lumas[idx + kGridW]); ++edgeCnt; }
        }
    }
    out.meanLuma = mean;
    out.stdLuma = std::sqrt(varSum / kN);
    out.meanEdge = (edgeCnt > 0) ? (edgeSum / static_cast<double>(edgeCnt)) : 0.0;
    out.hasGrid = true;
    out.ok = true;
}

bool saveBgraToJpegWic(const uint8_t* bgra, int srcW, int srcH, int stride, int maxDim, const std::wstring& outPath) {
    if (!bgra || srcW <= 0 || srcH <= 0 || outPath.empty()) return false;
    ComPtr<IWICImagingFactory> wic;
    if (FAILED(CoCreateInstance(CLSID_WICImagingFactory2, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&wic)))) {
        if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&wic)))) {
            return false;
        }
    }

    ComPtr<IWICBitmap> bmp;
    if (FAILED(wic->CreateBitmapFromMemory(
        static_cast<UINT>(srcW), static_cast<UINT>(srcH),
        GUID_WICPixelFormat32bppBGRA,
        static_cast<UINT>(stride),
        static_cast<UINT>(stride * srcH),
        const_cast<BYTE*>(bgra), &bmp))) {
        return false;
    }

    ComPtr<IWICBitmapSource> source = bmp;
    int dstW = srcW, dstH = srcH;
    if (maxDim > 0 && (srcW > maxDim || srcH > maxDim)) {
        double sc = static_cast<double>(maxDim) / static_cast<double>(std::max(srcW, srcH));
        dstW = std::max(1, static_cast<int>(std::lround(srcW * sc)));
        dstH = std::max(1, static_cast<int>(std::lround(srcH * sc)));
        ComPtr<IWICBitmapScaler> scaler;
        if (SUCCEEDED(wic->CreateBitmapScaler(&scaler)) &&
            SUCCEEDED(scaler->Initialize(bmp.Get(), static_cast<UINT>(dstW), static_cast<UINT>(dstH), WICBitmapInterpolationModeFant))) {
            source = scaler;
        }
    }

    // Write atomically via temp file
    std::wstring tmpPath = outPath + L"." + std::to_wstring(::GetCurrentThreadId()) + L".tmp";
    ComPtr<IWICStream> stream;
    if (FAILED(wic->CreateStream(&stream))) return false;
    if (FAILED(stream->InitializeFromFilename(tmpPath.c_str(), GENERIC_WRITE))) return false;

    ComPtr<IWICBitmapEncoder> enc;
    if (FAILED(wic->CreateEncoder(GUID_ContainerFormatJpeg, nullptr, &enc))) return false;
    if (FAILED(enc->Initialize(stream.Get(), WICBitmapEncoderNoCache))) return false;

    ComPtr<IWICBitmapFrameEncode> frame;
    ComPtr<IPropertyBag2> props;
    if (FAILED(enc->CreateNewFrame(&frame, &props))) return false;
    if (props) {
        PROPBAG2 opt{};
        opt.pstrName = const_cast<LPOLESTR>(L"ImageQuality");
        VARIANT var{};
        VariantInit(&var);
        var.vt = VT_R4;
        var.fltVal = 0.88f;
        props->Write(1, &opt, &var);
    }
    if (FAILED(frame->Initialize(props.Get()))) return false;
    if (FAILED(frame->SetSize(static_cast<UINT>(dstW), static_cast<UINT>(dstH)))) return false;
    ComPtr<IWICFormatConverter> conv;
    if (SUCCEEDED(wic->CreateFormatConverter(&conv)) &&
        SUCCEEDED(conv->Initialize(source.Get(), GUID_WICPixelFormat24bppBGR, WICBitmapDitherTypeNone, nullptr, 0.0, WICBitmapPaletteTypeCustom))) {
        source = conv;
    }
    WICPixelFormatGUID fmt = GUID_WICPixelFormat24bppBGR;
    frame->SetPixelFormat(&fmt);
    if (FAILED(frame->WriteSource(source.Get(), nullptr))) return false;
    if (FAILED(frame->Commit())) return false;
    if (FAILED(enc->Commit())) return false;
    // Release ALL WIC references before MoveFileExW so the file handle on tmpPath is closed!
    frame.Reset();
    props.Reset();
    enc.Reset();
    stream.Reset();

    if (!::MoveFileExW(tmpPath.c_str(), outPath.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
        ::DeleteFileW(tmpPath.c_str());
        return false;
    }
    return true;
}

FrameMetrics captureSingleHwnd(HWND targetHwnd, const RECT* cropRel, const std::wstring& outJpegPath, int maxDim) {
    FrameMetrics res{};
    if (!targetHwnd || !::IsWindow(targetHwnd)) return res;

    RECT rc{};
    if (!::GetWindowRect(targetHwnd, &rc)) return res;
    int w = rc.right - rc.left;
    int h = rc.bottom - rc.top;
    if (w < 64 || h < 64) return res;

    bool probeOnly = outJpegPath.empty();
    HDC hdcScreen = ::GetDC(nullptr);
    if (!hdcScreen) return res;
    HDC hdcMem = ::CreateCompatibleDC(hdcScreen);
    if (!hdcMem) {
        ::ReleaseDC(nullptr, hdcScreen);
        return res;
    }

    BITMAPINFO bmi{};
    bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bmi.bmiHeader.biWidth = w;
    bmi.bmiHeader.biHeight = -h; // top-down BGRA
    bmi.bmiHeader.biPlanes = 1;
    bmi.bmiHeader.biBitCount = 32;
    bmi.bmiHeader.biCompression = BI_RGB;

    void* bits = nullptr;
    HBITMAP hbmp = ::CreateDIBSection(hdcMem, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
    if (!hbmp || !bits) {
        ::DeleteDC(hdcMem);
        ::ReleaseDC(nullptr, hdcScreen);
        return res;
    }

    HGDIOBJ oldObj = ::SelectObject(hdcMem, hbmp);
    constexpr UINT kPwRenderFullContent = 0x00000002u;
    BOOL okPw = ::PrintWindow(targetHwnd, hdcMem, kPwRenderFullContent);
    if (!okPw) {
        okPw = ::PrintWindow(targetHwnd, hdcMem, 0);
    }

    if (okPw) {
        const auto* px = static_cast<const uint8_t*>(bits);
        int stride = w * 4;
        int rx = 0, ry = 0, rw = w, rh = h;
        if (cropRel) {
            rx = std::clamp(static_cast<int>(cropRel->left), 0, w - 16);
            ry = std::clamp(static_cast<int>(cropRel->top), 0, h - 16);
            rw = std::clamp(static_cast<int>(cropRel->right - cropRel->left), 16, w - rx);
            rh = std::clamp(static_cast<int>(cropRel->bottom - cropRel->top), 16, h - ry);
        }
        const uint8_t* subPx = px + static_cast<size_t>(ry) * static_cast<size_t>(stride) + static_cast<size_t>(rx) * 4;
        analyzeBgraBuffer(subPx, rw, rh, stride, res);
        bool isBlank = (!res.ok || (res.meanLuma < 4.0 && res.stdLuma < 3.0));
        if (!probeOnly && res.ok && !isBlank) {
            if (rx == 0 && ry == 0 && rw == w && rh == h) {
                if (!saveBgraToJpegWic(px, w, h, stride, maxDim, outJpegPath)) res.ok = false;
            } else {
                std::vector<uint8_t> cropped(static_cast<size_t>(rw) * 4 * static_cast<size_t>(rh));
                for (int y = 0; y < rh; ++y) {
                    std::memcpy(
                        cropped.data() + static_cast<size_t>(y) * static_cast<size_t>(rw) * 4,
                        subPx + static_cast<size_t>(y) * static_cast<size_t>(stride),
                        static_cast<size_t>(rw) * 4);
                }
                if (!saveBgraToJpegWic(cropped.data(), rw, rh, rw * 4, maxDim, outJpegPath)) res.ok = false;
            }
        }
    }

    ::SelectObject(hdcMem, oldObj);
    ::DeleteObject(hbmp);
    ::DeleteDC(hdcMem);
    ::ReleaseDC(nullptr, hdcScreen);
    return res;
}

// Fast native PrintWindow capture of Wallpaper Engine desktop:
// 1) Parent WorkerW (no SHELLDLL_DefView -> zero icons; captures Scene, Web & Video!)
// 2) CEF/Web GPU swapchain child (`Intermediate D3D Window`)
// 3) Direct WPE child HWND fallback
FrameMetrics captureWpeWindow(HWND hw, const std::wstring& outJpegPath, int maxDim) {
    FrameMetrics best{};
    if (!hw || !::IsWindow(hw)) return best;

    struct Cand { HWND h; bool hasCrop; RECT crop; };
    std::vector<Cand> cands;

    // 1) Parent WorkerW (no SHELLDLL_DefView)
    HWND par = nullptr;
    bool hasParCrop = false;
    RECT parCrop{};
    if (findParentWorkerW(hw, par, hasParCrop, parCrop)) {
        cands.push_back({par, hasParCrop, parCrop});
    }

    // 2) Visible CEF/Web GPU swapchain child (`Intermediate D3D Window`)
    if (HWND d3dChild = findIntermediateD3dChild(hw)) {
        cands.push_back({d3dChild, false, {}});
    }

    // 3) Direct WPE child HWND fallback
    cands.push_back({hw, false, {}});

    for (const auto& c : cands) {
        FrameMetrics fm = captureSingleHwnd(c.h, c.hasCrop ? &c.crop : nullptr, outJpegPath, maxDim);
        if (fm.ok && !(fm.meanLuma < 4.0 && fm.stdLuma < 3.0)) {
            return fm;
        }
        if (fm.ok && !best.ok) {
            best = fm;
        }
    }
    return best;
}

bool sampleImageGrid16x9(const std::wstring& path, int screenW, int screenH, bool aspectFillCrop, RgbGrid& outGrid) {
    if (path.empty()) return false;
    ComPtr<IWICImagingFactory> wic;
    if (FAILED(CoCreateInstance(CLSID_WICImagingFactory2, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&wic)))) {
        if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&wic)))) {
            return false;
        }
    }
    ComPtr<IWICBitmapDecoder> dec;
    if (FAILED(wic->CreateDecoderFromFilename(path.c_str(), nullptr, GENERIC_READ, WICDecodeMetadataCacheOnDemand, &dec))) {
        return false;
    }
    ComPtr<IWICBitmapFrameDecode> frame;
    if (FAILED(dec->GetFrame(0, &frame))) return false;

    ComPtr<IWICBitmapSource> src = frame;
    UINT iw = 0, ih = 0;
    if (aspectFillCrop && SUCCEEDED(frame->GetSize(&iw, &ih)) && iw >= 16 && ih >= 16 && screenW > 0 && screenH > 0) {
        double srcAsp = static_cast<double>(iw) / static_cast<double>(ih);
        double dstAsp = static_cast<double>(screenW) / static_cast<double>(screenH);
        WICRect clip{0, 0, static_cast<INT>(iw), static_cast<INT>(ih)};
        if (srcAsp > dstAsp * 1.01) {
            INT cw = std::max(1, static_cast<INT>(std::lround(static_cast<double>(ih) * dstAsp)));
            clip.X = std::max(0, (static_cast<INT>(iw) - cw) / 2);
            clip.Width = std::min(cw, static_cast<INT>(iw) - clip.X);
        } else if (srcAsp * 1.01 < dstAsp) {
            INT ch = std::max(1, static_cast<INT>(std::lround(static_cast<double>(iw) / dstAsp)));
            clip.Y = std::max(0, (static_cast<INT>(ih) - ch) / 2);
            clip.Height = std::min(ch, static_cast<INT>(ih) - clip.Y);
        }
        if (clip.Width != static_cast<INT>(iw) || clip.Height != static_cast<INT>(ih)) {
            ComPtr<IWICBitmapClipper> clipper;
            if (SUCCEEDED(wic->CreateBitmapClipper(&clipper)) && SUCCEEDED(clipper->Initialize(frame.Get(), &clip))) {
                src = clipper;
            }
        }
    }

    ComPtr<IWICBitmapScaler> scaler;
    if (FAILED(wic->CreateBitmapScaler(&scaler))) return false;
    if (FAILED(scaler->Initialize(src.Get(), kGridW, kGridH, WICBitmapInterpolationModeLinear))) return false;
    ComPtr<IWICFormatConverter> conv;
    if (FAILED(wic->CreateFormatConverter(&conv))) return false;
    if (FAILED(conv->Initialize(scaler.Get(), GUID_WICPixelFormat32bppBGRA, WICBitmapDitherTypeNone, nullptr, 0.0, WICBitmapPaletteTypeCustom))) {
        return false;
    }
    uint8_t buf[kGridW * kGridH * 4]{};
    if (FAILED(conv->CopyPixels(nullptr, kGridW * 4, sizeof(buf), buf))) return false;

    for (int i = 0; i < kGridW * kGridH; ++i) {
        outGrid[static_cast<size_t>(i * 3 + 0)] = buf[i * 4 + 2];
        outGrid[static_cast<size_t>(i * 3 + 1)] = buf[i * 4 + 1];
        outGrid[static_cast<size_t>(i * 3 + 2)] = buf[i * 4 + 0];
    }
    return true;
}

bool getCachedStaticBaseline(RgbGrid& outGrid) {
    int sw = ::GetSystemMetrics(SM_CXSCREEN);
    int sh = ::GetSystemMetrics(SM_CYSCREEN);
    if (sw <= 0 || sh <= 0) { sw = 1920; sh = 1080; }

    wchar_t styleBuf[32]{};
    DWORD scb = sizeof(styleBuf);
    std::wstring styleStr = L"10";
    if (::RegGetValueW(HKEY_CURRENT_USER, L"Control Panel\\Desktop", L"WallpaperStyle",
                       RRF_RT_REG_SZ, nullptr, styleBuf, &scb) == ERROR_SUCCESS && styleBuf[0] != L'\0') {
        styleStr = styleBuf;
    }
    // Fill (10) and Span (22) center-crop to desktop aspect ratio
    bool aspectCrop = (styleStr == L"10" || styleStr == L"22");

    // Prefer %APPDATA%\Microsoft\Windows\Themes\TranscodedWallpaper (always present even when temp source was deleted!)
    std::wstring wpPath;
    WIN32_FILE_ATTRIBUTE_DATA fad{};
    wchar_t appDataBuf[MAX_PATH * 2]{};
    DWORD adLen = ::GetEnvironmentVariableW(L"APPDATA", appDataBuf, MAX_PATH * 2);
    if (adLen > 0 && adLen < MAX_PATH * 2) {
        std::wstring trans = std::wstring(appDataBuf, adLen) + L"\\Microsoft\\Windows\\Themes\\TranscodedWallpaper";
        if (::GetFileAttributesExW(trans.c_str(), GetFileExInfoStandard, &fad)) {
            wpPath = trans;
        }
    }
    if (wpPath.empty()) {
        wchar_t wpBuf[MAX_PATH * 2]{};
        DWORD cb = sizeof(wpBuf);
        if (::RegGetValueW(HKEY_CURRENT_USER, L"Control Panel\\Desktop", L"WallPaper",
                           RRF_RT_REG_SZ, nullptr, wpBuf, &cb) == ERROR_SUCCESS && wpBuf[0] != L'\0') {
            if (::GetFileAttributesExW(wpBuf, GetFileExInfoStandard, &fad)) {
                wpPath = wpBuf;
            }
        }
    }
    if (wpPath.empty()) return false;

    uint64_t mtime = (static_cast<uint64_t>(fad.ftLastWriteTime.dwHighDateTime) << 32) | fad.ftLastWriteTime.dwLowDateTime;

    {
        std::lock_guard<std::mutex> lk(cache().mtx);
        if (cache().hasStatic && cache().staticPath == wpPath && cache().staticMtime == mtime
            && cache().staticSw == sw && cache().staticSh == sh && cache().staticStyle == styleStr) {
            outGrid = cache().staticGrid;
            return true;
        }
    }

    RgbGrid grid{};
    if (!sampleImageGrid16x9(wpPath, sw, sh, aspectCrop, grid)) return false;

    {
        std::lock_guard<std::mutex> lk(cache().mtx);
        cache().hasStatic = true;
        cache().staticPath = wpPath;
        cache().staticMtime = mtime;
        cache().staticSw = sw;
        cache().staticSh = sh;
        cache().staticStyle = styleStr;
        cache().staticGrid = grid;
    }
    outGrid = grid;
    return true;
}

bool spawnWeControl(const std::wstring& weExe, const std::wstring& args) {
    HANDLE mux = ::CreateMutexW(nullptr, FALSE, L"Local\\MatterWeControlMutex");
    bool locked = false;
    if (mux) {
        DWORD wr = ::WaitForSingleObject(mux, 2200);
        locked = (wr == WAIT_OBJECT_0 || wr == WAIT_ABANDONED);
    }

    std::wstring cmd = L"\"" + weExe + L"\" " + args;
    std::vector<wchar_t> cmdBuf(cmd.begin(), cmd.end());
    cmdBuf.push_back(L'\0');

    STARTUPINFOW si{};
    si.cb = sizeof(si);
    si.dwFlags = STARTF_USESHOWWINDOW;
    si.wShowWindow = SW_HIDE;
    PROCESS_INFORMATION pi{};
    BOOL ok = ::CreateProcessW(weExe.c_str(), cmdBuf.data(), nullptr, nullptr, FALSE,
                               CREATE_NO_WINDOW, nullptr, nullptr, &si, &pi);
    if (ok) {
        ::CloseHandle(pi.hThread);
        ::CloseHandle(pi.hProcess);
    }

    if (locked && mux) ::ReleaseMutex(mux);
    if (mux) ::CloseHandle(mux);
    return ok != FALSE;
}

bool configContainsTargetDir(const std::wstring& cfgPath, const std::string& targetDirLower, uint64_t& lastWriteOut, uint64_t& lastLenOut, bool forceRead) {
    if (cfgPath.empty() || targetDirLower.empty()) return false;
    WIN32_FILE_ATTRIBUTE_DATA fad{};
    if (!::GetFileAttributesExW(cfgPath.c_str(), GetFileExInfoStandard, &fad)) return false;
    uint64_t wt = (static_cast<uint64_t>(fad.ftLastWriteTime.dwHighDateTime) << 32) | fad.ftLastWriteTime.dwLowDateTime;
    uint64_t sz = (static_cast<uint64_t>(fad.nFileSizeHigh) << 32) | fad.nFileSizeLow;
    if (!forceRead && wt == lastWriteOut && sz == lastLenOut) return false;
    lastWriteOut = wt;
    lastLenOut = sz;

    std::ifstream ifs(std::filesystem::path(cfgPath), std::ios::binary);
    if (!ifs) return false;
    std::string raw((std::istreambuf_iterator<char>(ifs)), std::istreambuf_iterator<char>());
    if (raw.empty()) return false;

    // Fast targeted search inside selectedwallpapers blocks (handles JSON escaped \\ or /)
    size_t pos = raw.find("\"selectedwallpapers\"");
    while (pos != std::string::npos) {
        size_t endPos = std::min(raw.size(), pos + 4096);
        std::string slice = raw.substr(pos, endPos - pos);
        // Unescape double backslashes and normalize slashes to match targetDirLower
        std::string norm;
        norm.reserve(slice.size());
        for (size_t i = 0; i < slice.size(); ++i) {
            char c = slice[i];
            if (c == '\\' && i + 1 < slice.size() && slice[i + 1] == '\\') {
                norm.push_back('\\');
                ++i;
            } else if (c == '/') {
                norm.push_back('\\');
            } else if (c >= 'A' && c <= 'Z') {
                norm.push_back(static_cast<char>(c + ('a' - 'A')));
            } else {
                norm.push_back(c);
            }
        }
        if (norm.find(targetDirLower + "\\") != std::string::npos || norm.find(targetDirLower + "\"") != std::string::npos) {
            return true;
        }
        pos = raw.find("\"selectedwallpapers\"", pos + 20);
    }
    return false;
}

} // namespace

json::Value handleCaptureDesktop(const json::Value& req) {
    CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    json::Value out = json::Value::makeObject();

    std::string outPath = req.str("outPath", "");
    int maxDim = std::clamp(req.i32("maxDim", 2560), 640, 3840);
    if (outPath.empty()) {
        out.o["ok"] = json::Value::makeBool(false);
        out.o["error"] = json::Value::makeString("missing outPath");
        CoUninitialize();
        return out;
    }

    double t0 = steadySec();
    HWND hw = getActiveWpeHwnd();
    if (!hw) {
        out.o["ok"] = json::Value::makeBool(false);
        out.o["error"] = json::Value::makeString("no active WPELiveWallpaper window");
        CoUninitialize();
        return out;
    }

    FrameMetrics fm = captureWpeWindow(hw, utf8ToWide(outPath), maxDim);
    bool isBlank = (!fm.ok || fm.stdLuma < 4.5 || (fm.meanLuma < 5.0 && fm.stdLuma < 7.0));
    if (fm.ok && !isBlank && fm.hasGrid) {
        std::lock_guard<std::mutex> lk(cache().mtx);
        cache().hasRecentLive = true;
        cache().recentLiveSec = steadySec();
        cache().recentLiveGrid = fm.grid;
    }

    out.o["ok"] = json::Value::makeBool(fm.ok && !isBlank);
    out.o["width"] = json::Value::makeNumber(static_cast<double>(fm.width));
    out.o["height"] = json::Value::makeNumber(static_cast<double>(fm.height));
    out.o["mean"] = json::Value::makeNumber(fm.meanLuma);
    out.o["std"] = json::Value::makeNumber(fm.stdLuma);
    out.o["elapsedMs"] = json::Value::makeNumber((steadySec() - t0) * 1000.0);
    CoUninitialize();
    return out;
}

json::Value handleApplyWe(const json::Value& req) {
    CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    json::Value out = json::Value::makeObject();

    double tStart = steadySec();
    std::string projPath = req.str("projectPath", "");
    std::string weExeHint = req.str("weExe", "");
    std::string weDirHint = req.str("weDir", "");
    std::string previewHint = req.str("previewPath", "");
    std::string targetPreviewHint = req.str("targetPreviewPath", "");
    std::string genFile = req.str("genFile", "");
    int64_t expectedGen = static_cast<int64_t>(req.num("gen", 0));
    int monitor = req.i32("monitor", -1);
    int screenCount = std::max(1, req.i32("screenCount", 1));
    bool muted = req.boolean("muted", false);
    bool paused = req.boolean("paused", false);
    bool skipSettle = req.boolean("skipSettle", false);

    if (isGenSuperseded(genFile, expectedGen)) {
        out.o["ok"] = json::Value::makeBool(false);
        out.o["superseded"] = json::Value::makeBool(true);
        CoUninitialize();
        return out;
    }

    if (projPath.empty() || ::GetFileAttributesW(utf8ToWide(projPath).c_str()) == INVALID_FILE_ATTRIBUTES) {
        out.o["ok"] = json::Value::makeBool(false);
        out.o["error"] = json::Value::makeString("wallpaper project not found");
        CoUninitialize();
        return out;
    }

    std::wstring weExeW = resolveRunningWeExe(weExeHint);
    bool hasTray = (::FindWindowW(L"WPETrayWindow", nullptr) != nullptr);
    if (weExeW.empty() || !hasTray) {
        out.o["ok"] = json::Value::makeBool(false);
        out.o["fallback"] = json::Value::makeBool(true);
        out.o["reason"] = json::Value::makeString(weExeW.empty() ? "exe_missing" : "not_ready");
        CoUninitialize();
        return out;
    }

    std::wstring cfgPathW;
    if (!weDirHint.empty()) {
        cfgPathW = utf8ToWide(weDirHint) + L"\\config.json";
    } else {
        auto slash = weExeW.find_last_of(L"\\/");
        if (slash != std::wstring::npos) {
            cfgPathW = weExeW.substr(0, slash) + L"\\config.json";
        }
    }

    std::string targetDir = parentDirOf(projPath);
    std::string targetDirLow = normalizeDirLower(targetDir);
    HWND beforeHwnd = getActiveWpeHwnd();
    bool wasActive = (beforeHwnd != nullptr);
    bool beforeWasCef = (beforeHwnd != nullptr && startsWithI(getWindowClassStr(beforeHwnd), L"WPEDesktopCEF"));

    // Reuse cached live fingerprint if /capture-desktop ran within the last 1.5s -> ZERO pre-open PrintWindow stall!
    bool hasBaseline = false;
    RgbGrid baselineGrid{};
    {
        std::lock_guard<std::mutex> lk(cache().mtx);
        if (cache().hasRecentLive && (tStart - cache().recentLiveSec) <= 1.5) {
            hasBaseline = true;
            baselineGrid = cache().recentLiveGrid;
        }
    }
    if (!hasBaseline && wasActive && !skipSettle) {
        FrameMetrics bm = captureWpeWindow(beforeHwnd, L"", 0);
        if (bm.ok && bm.hasGrid) {
            hasBaseline = true;
            baselineGrid = bm.grid;
        }
    }

    uint64_t cfgWt = 0, cfgLen = 0;
    bool sameTarget = configContainsTargetDir(cfgPathW, targetDirLow, cfgWt, cfgLen, true);

    // Read lightweight project.json metadata (type)
    std::string metaType;
    {
        std::ifstream ifs(std::filesystem::path(utf8ToWide(projPath)), std::ios::binary);
        if (ifs) {
            std::string pj((std::istreambuf_iterator<char>(ifs)), std::istreambuf_iterator<char>());
            json::Value pv;
            if (json::parse(pj, pv) && pv.isObject()) {
                metaType = toLowerAscii(pv.str("type", ""));
            }
        }
    }
    bool isWeb = (metaType == "web" || metaType == "application");
    bool isVideo = (metaType == "video");

    // FIRE wallpaper64.exe -control openWallpaper IMMEDIATELY (millisecond 1, zero artificial Sleep)!
    std::wstring targetW = utf8ToWide(projPath);
    auto sendOpen = [&]() {
        if (monitor >= 0) {
            spawnWeControl(weExeW, L"-control openWallpaper -file \"" + targetW + L"\" -monitor " + std::to_wstring(monitor));
        } else if (screenCount > 1) {
            for (int m = 0; m < screenCount; ++m) {
                spawnWeControl(weExeW, L"-control openWallpaper -file \"" + targetW + L"\" -monitor " + std::to_wstring(m));
            }
        } else {
            spawnWeControl(weExeW, L"-control openWallpaper -file \"" + targetW + L"\"");
        }
    };
    sendOpen();

    // Compute/retrieve static Windows wallpaper baseline + target preview reference IN PARALLEL while WE loads!
    RgbGrid staticGrid{};
    bool hasStaticGrid = (!skipSettle) ? getCachedStaticBaseline(staticGrid) : false;
    if (!hasBaseline && hasStaticGrid) {
        baselineGrid = staticGrid;
        hasBaseline = true;
    }
    RgbGrid targetGrid{};
    bool hasTargetGrid = false;
    if (!skipSettle && !targetPreviewHint.empty()) {
        int sw = ::GetSystemMetrics(SM_CXSCREEN);
        int sh = ::GetSystemMetrics(SM_CYSCREEN);
        hasTargetGrid = sampleImageGrid16x9(utf8ToWide(targetPreviewHint), sw > 0 ? sw : 1920, sh > 0 ? sh : 1080, true, targetGrid);
    }

    bool accepted = sameTarget;
    bool superseded = false;
    bool sawFade = false;
    bool played = false;
    bool sentMute = false;
    bool frameReady = false;
    int retries = 0;
    double fadeGoneAt = -1.0;
    double lastCfgPoll = tStart;
    HWND settledHwnd = beforeHwnd;

    double maxAcceptSec = skipSettle ? 0.55 : 4.2;
    while ((steadySec() - tStart) < maxAcceptSec) {
        if (isGenSuperseded(genFile, expectedGen)) {
            superseded = true;
            break;
        }
        double now = steadySec();
        double elapsedMs = (now - tStart) * 1000.0;

        if (!accepted) {
            bool periodic = ((now - lastCfgPoll) >= 0.14);
            if (configContainsTargetDir(cfgPathW, targetDirLow, cfgWt, cfgLen, periodic)) {
                accepted = true;
            }
            if (periodic) lastCfgPoll = now;
        }

        bool fadeVis = isWpeFadeWindowVisible();
        HWND curHwnd = getActiveWpeHwnd();
        if (curHwnd) settledHwnd = curHwnd;

        if (fadeVis) {
            sawFade = true;
            fadeGoneAt = -1.0;
        } else if (sawFade && fadeGoneAt < 0.0) {
            fadeGoneAt = now;
        }

        if (accepted && !sentMute && muted) {
            sentMute = true;
            spawnWeControl(weExeW, L"-control mute");
        }

        if (!accepted && !skipSettle) {
            if (!played && elapsedMs >= 850.0 && !curHwnd) {
                played = true;
                spawnWeControl(weExeW, L"-control play");
                if (sleepInterruptible(380, genFile, expectedGen)) { superseded = true; break; }
                sendOpen();
            } else if ((retries == 0 && elapsedMs >= 700.0) || (retries == 1 && elapsedMs >= 1600.0)) {
                ++retries;
                sendOpen();
            }
        }

        if (accepted && curHwnd != nullptr && !fadeVis) {
            if (skipSettle) {
                frameReady = true;
                break;
            }
            if (sawFade) {
                if (fadeGoneAt >= 0.0 && (now - fadeGoneAt) >= 0.025) break;
            } else if (elapsedMs >= 35.0) {
                break;
            }
        }

        ::Sleep(12);
    }

    // Tight 20ms live pixel settle check (only when an overlay is waiting for live frame 1)
    if (!superseded && !skipSettle) {
        double frameStart = steadySec();
        double maxFrameSec = isWeb ? 5.2 : (isVideo ? 3.2 : 2.4);
        bool requireDiff = !(sameTarget && wasActive);
        double firstRichAt = -1.0;
        double stableLowStart = -1.0;
        bool hasPrev = false;
        RgbGrid prevGrid{};

        while ((steadySec() - frameStart) < maxFrameSec) {
            if (isGenSuperseded(genFile, expectedGen)) {
                superseded = true;
                break;
            }
            double now = steadySec();
            double waitSec = now - frameStart;

            HWND cur = getActiveWpeHwnd();
            settledHwnd = cur;
            if (!settledHwnd || isWpeFadeWindowVisible()) {
                firstRichAt = -1.0;
                if (sleepInterruptible(20, genFile, expectedGen)) { superseded = true; break; }
                continue;
            }

            std::wstring curCls = getWindowClassStr(settledHwnd);
            // Wait for window class swap when switching Scene <-> Web so we never settle on the tearing-down window!
            if (isWeb && !sameTarget && startsWithI(curCls, L"WPEDesktopDX11") && waitSec < 2.2) {
                firstRichAt = -1.0;
                if (sleepInterruptible(20, genFile, expectedGen)) { superseded = true; break; }
                continue;
            }
            if (!isWeb && !sameTarget && beforeWasCef && startsWithI(curCls, L"WPEDesktopCEF") && waitSec < 1.8) {
                firstRichAt = -1.0;
                if (sleepInterruptible(20, genFile, expectedGen)) { superseded = true; break; }
                continue;
            }

            FrameMetrics fm{};
            if (isWeb) {
                // CEF/Web wallpapers expose Windows's static desktop wallpaper on WorkerW while Chromium boots
                // (d3d=0 for ~1.0s), then show solid black on Intermediate D3D Window (~0.6s), then paint frame 1
                // on d3d ~150ms before WorkerW finishes DWM compositing. Require BOTH d3d AND WorkerW ready!
                HWND d3d = findIntermediateD3dChild(settledHwnd);
                if (d3d != nullptr) {
                    FrameMetrics fmD3d = captureSingleHwnd(d3d, nullptr, L"", 0);
                    bool d3dBlank = (!fmD3d.ok || !fmD3d.hasGrid || fmD3d.stdLuma < 4.5 || (fmD3d.meanLuma < 5.0 && fmD3d.stdLuma < 7.0));
                    if (d3dBlank) {
                        firstRichAt = -1.0;
                        if (sleepInterruptible(20, genFile, expectedGen)) { superseded = true; break; }
                        continue;
                    }
                    // d3d has painted real pixels — now verify parent WorkerW has composited the same frame (no black/partial flash!)
                    HWND par = nullptr;
                    bool hasParCrop = false;
                    RECT parCrop{};
                    if (findParentWorkerW(settledHwnd, par, hasParCrop, parCrop)) {
                        FrameMetrics fmPar = captureSingleHwnd(par, hasParCrop ? &parCrop : nullptr, L"", 0);
                        bool parBlank = (!fmPar.ok || !fmPar.hasGrid || fmPar.stdLuma < 4.5 || (fmPar.meanLuma < 5.0 && fmPar.stdLuma < 7.0));
                        if (parBlank || computeRgbMad(fmPar.grid, fmD3d.grid) >= 26.0) {
                            firstRichAt = -1.0;
                            if (sleepInterruptible(18, genFile, expectedGen)) { superseded = true; break; }
                            continue;
                        }
                        fm = fmPar;
                    } else {
                        fm = fmD3d;
                    }
                } else {
                    // Wait for CEF GPU child before ever falling back to WorkerW (avoids static wallpaper false positive!)
                    if (waitSec < 2.6) {
                        firstRichAt = -1.0;
                        if (sleepInterruptible(22, genFile, expectedGen)) { superseded = true; break; }
                        continue;
                    }
                    fm = captureWpeWindow(settledHwnd, L"", 0);
                }
            } else {
                fm = captureWpeWindow(settledHwnd, L"", 0);
            }

            if (!fm.ok || !fm.hasGrid) {
                if (sleepInterruptible(22, genFile, expectedGen)) { superseded = true; break; }
                continue;
            }

            double madBase = hasBaseline ? computeRgbMad(fm.grid, baselineGrid) : 99.0;
            double madStatic = hasStaticGrid ? computeRgbMad(fm.grid, staticGrid) : 99.0;
            double madTarget = hasTargetGrid ? computeRgbMad(fm.grid, targetGrid) : 99.0;
            double madPrev = hasPrev ? computeRgbMad(fm.grid, prevGrid) : 99.0;

            bool matchesOld = requireDiff && (madBase < 7.0);
            // Reject exposed Windows static TranscodedWallpaper unless the target wallpaper itself matches it closely
            bool matchesStatic = hasStaticGrid && (madStatic < 11.0) && (!hasTargetGrid || madTarget > madStatic + 8.0);
            bool isBlank = (fm.stdLuma < 4.5 || (fm.meanLuma < 5.0 && fm.stdLuma < 7.0));
            bool isRich = !isBlank && fm.stdLuma >= 12.0 && fm.meanEdge >= 2.0;

            if (!matchesOld && !matchesStatic && !isBlank) {
                if (isRich) {
                    if (!isWeb) {
                        frameReady = true;
                        break;
                    }
                    // For WEB, d3d + WorkerW agreement already proves DWM composited frame 1;
                    // finish immediately if frame matches target _ext.jpg, else 1 quick 25ms confirmation poll!
                    if (hasTargetGrid && madTarget < 30.0) {
                        frameReady = true;
                        break;
                    }
                    if (firstRichAt < 0.0) firstRichAt = now;
                    else if ((madPrev < 12.0 && (now - firstRichAt) >= 0.025) || (now - firstRichAt) >= 0.16) {
                        frameReady = true;
                        break;
                    }
                } else {
                    if (stableLowStart < 0.0 || madPrev >= 5.0) stableLowStart = now;
                    else if ((now - stableLowStart) >= 0.55) {
                        frameReady = true;
                        break;
                    }
                }
            } else {
                firstRichAt = -1.0;
                stableLowStart = -1.0;
            }

            prevGrid = fm.grid;
            hasPrev = true;
            if (sleepInterruptible(20, genFile, expectedGen)) { superseded = true; break; }
        }
    }

    if (!superseded) {
        if (!sentMute && muted) spawnWeControl(weExeW, L"-control mute");
        if (paused) spawnWeControl(weExeW, L"-control pause");
        if (!skipSettle) {
            ::DwmFlush();
        }
    }

    double waitedMs = (steadySec() - tStart) * 1000.0;
    bool ok = !superseded && (accepted || (sameTarget && getActiveWpeHwnd() != nullptr) || skipSettle);
    out.o["ok"] = json::Value::makeBool(ok);
    out.o["superseded"] = json::Value::makeBool(superseded);
    out.o["accepted"] = json::Value::makeBool(accepted);
    out.o["frameReady"] = json::Value::makeBool(frameReady);
    out.o["sameTarget"] = json::Value::makeBool(sameTarget);
    out.o["sawFade"] = json::Value::makeBool(sawFade);
    out.o["waitedMs"] = json::Value::makeNumber(waitedMs);
    out.o["activeProjectPath"] = json::Value::makeString(projPath);
    out.o["previewPath"] = json::Value::makeString(previewHint);
    out.o["liveSnapPath"] = json::Value::makeString("");
    CoUninitialize();
    return out;
}

} // namespace we_fast
