#include "video_player.h"

#include <mferror.h>
#include <propvarutil.h>
#include <algorithm>
#include <cmath>
#include <cstring>

using Microsoft::WRL::ComPtr;

namespace {

double steadyNowSec() {
    using namespace std::chrono;
    return duration<double>(steady_clock::now().time_since_epoch()).count();
}

} // namespace

VideoPlayer::VideoPlayer(
    ID3D11Device* device,
    ID3D11DeviceContext* context,
    IMFDXGIDeviceManager* dxgiManager,
    bool allowHardware,
    std::string path)
    : device_(device)
    , context_(context)
    , dxgiManager_(dxgiManager)
    , allowHardware_(allowHardware)
    , path_(std::move(path)) {}

VideoPlayer::~VideoPlayer() {
    stop();
}

void VideoPlayer::start(bool pauseAfterFirstFrame) {
    std::lock_guard<std::mutex> lk(ctrlMtx_);
    if (running_) return;
    running_ = true;
    paused_ = false;
    pauseAfterFirstFrame_ = pauseAfterFirstFrame;
    pausedAtomic_.store(pauseAfterFirstFrame, std::memory_order_release);
    worker_ = std::thread(&VideoPlayer::workerLoop, this);
}

void VideoPlayer::pause() {
    {
        std::lock_guard<std::mutex> lk(ctrlMtx_);
        paused_ = true;
        pauseAfterFirstFrame_ = false;
        pausedAtomic_.store(true, std::memory_order_release);
    }
    ctrlCv_.notify_all();
}

void VideoPlayer::resume(bool seekZero) {
    {
        std::lock_guard<std::mutex> lk(ctrlMtx_);
        paused_ = false;
        pauseAfterFirstFrame_ = false;
        pausedAtomic_.store(false, std::memory_order_release);
        if (seekZero) wantSeekZero_ = true;
    }
    ctrlCv_.notify_all();
}

void VideoPlayer::stop() {
    {
        std::lock_guard<std::mutex> lk(ctrlMtx_);
        if (!running_) return;
        running_ = false;
        paused_ = false;
    }
    ctrlCv_.notify_all();
    if (worker_.joinable()) {
        worker_.join();
    }
}

bool VideoPlayer::openReader(bool tryHw, ComPtr<IMFSourceReader>& outReader, bool& outIsNv12) {
    ComPtr<IMFAttributes> attrs;
    if (FAILED(MFCreateAttributes(&attrs, 6))) return false;
    attrs->SetUINT32(MF_LOW_LATENCY, TRUE);
    if (tryHw && dxgiManager_) {
        attrs->SetUnknown(MF_SOURCE_READER_D3D_MANAGER, dxgiManager_);
        attrs->SetUINT32(MF_READWRITE_ENABLE_HARDWARE_TRANSFORMS, TRUE);
        attrs->SetUINT32(MF_SOURCE_READER_DISABLE_DXVA, FALSE);
    } else {
        attrs->SetUINT32(MF_READWRITE_ENABLE_HARDWARE_TRANSFORMS, FALSE);
        attrs->SetUINT32(MF_SOURCE_READER_DISABLE_DXVA, TRUE);
        attrs->SetUINT32(MF_SOURCE_READER_ENABLE_VIDEO_PROCESSING, TRUE);
    }

    std::wstring wpath = utf8ToWide(path_);
    if (wpath.empty()) return false;

    ComPtr<IMFSourceReader> reader;
    if (FAILED(MFCreateSourceReaderFromURL(wpath.c_str(), attrs.Get(), &reader))) {
        return false;
    }

    reader->SetStreamSelection(static_cast<DWORD>(MF_SOURCE_READER_ALL_STREAMS), FALSE);
    if (FAILED(reader->SetStreamSelection(static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM), TRUE))) {
        return false;
    }

    // Request NV12 first (zero-copy D3D11VA native format)
    ComPtr<IMFMediaType> outType;
    if (FAILED(MFCreateMediaType(&outType))) return false;
    outType->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
    outType->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_NV12);

    HRESULT hr = reader->SetCurrentMediaType(static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM), nullptr, outType.Get());
    if (SUCCEEDED(hr)) {
        outIsNv12 = true;
        outReader = reader;
        return true;
    }

    // Fallback to RGB32 if NV12 is rejected by decoder
    outType->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_RGB32);
    hr = reader->SetCurrentMediaType(static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM), nullptr, outType.Get());
    if (SUCCEEDED(hr)) {
        outIsNv12 = false;
        outReader = reader;
        return true;
    }
    return false;
}

void VideoPlayer::readMediaFormat(IMFSourceReader* reader, bool isNv12) {
    ComPtr<IMFMediaType> cur;
    if (FAILED(reader->GetCurrentMediaType(static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM), &cur))) return;

    UINT32 w = 0, h = 0;
    MFGetAttributeSize(cur.Get(), MF_MT_FRAME_SIZE, &w, &h);
    if (w == 0 || h == 0) return;

    UINT32 fpsNum = 30, fpsDen = 1;
    if (SUCCEEDED(MFGetAttributeRatio(cur.Get(), MF_MT_FRAME_RATE, &fpsNum, &fpsDen)) && fpsDen > 0 && fpsNum > 0) {
        double f = static_cast<double>(fpsNum) / static_cast<double>(fpsDen);
        if (f >= 5.0 && f <= 240.0) fps_ = f;
    }

    // Minimum display aperture clamps out 16px hardware macroblock padding!
    MFVideoArea area{};
    UINT32 areaBytes = 0;
    int cropX = 0, cropY = 0;
    int cropW = static_cast<int>(w);
    int cropH = static_cast<int>(h);
    if (SUCCEEDED(cur->GetBlob(MF_MT_MINIMUM_DISPLAY_APERTURE, reinterpret_cast<UINT8*>(&area), sizeof(area), &areaBytes))
        && areaBytes == sizeof(area) && area.Area.cx > 0 && area.Area.cy > 0) {
        cropX = area.OffsetX.value;
        cropY = area.OffsetY.value;
        cropW = area.Area.cx;
        cropH = area.Area.cy;
    } else if (SUCCEEDED(cur->GetBlob(MF_MT_GEOMETRIC_APERTURE, reinterpret_cast<UINT8*>(&area), sizeof(area), &areaBytes))
        && areaBytes == sizeof(area) && area.Area.cx > 0 && area.Area.cy > 0) {
        cropX = area.OffsetX.value;
        cropY = area.OffsetY.value;
        cropW = area.Area.cx;
        cropH = area.Area.cy;
    }

    UINT32 matrix = 0;
    bool bt709 = (cropH >= 720 || cropW >= 1280);
    if (SUCCEEDED(cur->GetUINT32(MF_MT_YUV_MATRIX, &matrix))) {
        if (matrix == MFVideoTransferMatrix_BT601) bt709 = false;
        else if (matrix == MFVideoTransferMatrix_BT709) bt709 = true;
    }

    UINT32 range = 0;
    bool fullRange = false;
    if (SUCCEEDED(cur->GetUINT32(MF_MT_VIDEO_NOMINAL_RANGE, &range))) {
        fullRange = (range == MFNominalRange_0_255);
    }

    UINT32 strideU = 0;
    int stride = static_cast<int>(w);
    if (SUCCEEDED(cur->GetUINT32(MF_MT_DEFAULT_STRIDE, &strideU))) {
        stride = static_cast<int>(static_cast<INT32>(strideU));
    } else {
        LONG lStride = 0;
        if (SUCCEEDED(MFGetStrideForBitmapInfoHeader(isNv12 ? MAKEFOURCC('N', 'V', '1', '2') : BI_RGB, w, &lStride))) {
            stride = static_cast<int>(lStride);
        }
    }

    double durSec = 0.0;
    PROPVARIANT var{};
    PropVariantInit(&var);
    if (SUCCEEDED(reader->GetPresentationAttribute(static_cast<DWORD>(MF_SOURCE_READER_MEDIASOURCE), MF_PD_DURATION, &var))) {
        if (var.vt == VT_UI8) durSec = static_cast<double>(var.uhVal.QuadPart) * 1e-7;
        else if (var.vt == VT_I8) durSec = static_cast<double>(var.hVal.QuadPart) * 1e-7;
    }
    PropVariantClear(&var);

    std::lock_guard<std::mutex> lk(frameMtx_);
    codedW_ = static_cast<int>(w);
    codedH_ = static_cast<int>(h);
    dispW_ = std::max(1, cropW);
    dispH_ = std::max(1, cropH);
    // Inset by 0.5 texel at aperture boundary so bilinear filtering never bleeds padding pixels
    float invW = 1.0f / static_cast<float>(std::max<UINT32>(1, w));
    float invH = 1.0f / static_cast<float>(std::max<UINT32>(1, h));
    uvMinX_ = clamp01((static_cast<float>(cropX) + 0.5f) * invW);
    uvMinY_ = clamp01((static_cast<float>(cropY) + 0.5f) * invH);
    uvMaxX_ = clamp01((static_cast<float>(cropX + cropW) - 0.5f) * invW);
    uvMaxY_ = clamp01((static_cast<float>(cropY + cropH) - 0.5f) * invH);
    bt709_ = bt709;
    fullRange_ = fullRange;
    isNv12_ = isNv12;
    defaultStride_ = stride;
    if (durSec > 0.05) durationSec_ = durSec;
}

bool VideoPlayer::ensureSlot(FrameSlot& slot, int w, int h, bool isNv12, bool separatePlanes) {
    if (w <= 0 || h <= 0) return false;
    if (slot.tex && slot.w == w && slot.h == h && slot.isNv12 == isNv12 && slot.separatePlanes == separatePlanes) {
        return true;
    }
    slot.tex.Reset();
    slot.texUV.Reset();
    slot.ySrv.Reset();
    slot.uvSrv.Reset();
    slot.w = w;
    slot.h = h;
    slot.isNv12 = isNv12;
    slot.separatePlanes = separatePlanes;

    if (isNv12 && !separatePlanes) {
        // Single DXGI_FORMAT_NV12 GPU texture with Y (R8_UNORM) + UV (R8G8_UNORM) shader resource views
        D3D11_TEXTURE2D_DESC td{};
        td.Width = static_cast<UINT>(w);
        td.Height = static_cast<UINT>(h);
        td.MipLevels = 1;
        td.ArraySize = 1;
        td.Format = DXGI_FORMAT_NV12;
        td.SampleDesc.Count = 1;
        td.Usage = D3D11_USAGE_DEFAULT;
        td.BindFlags = D3D11_BIND_SHADER_RESOURCE;
        if (FAILED(device_->CreateTexture2D(&td, nullptr, &slot.tex))) return false;

        D3D11_SHADER_RESOURCE_VIEW_DESC yDesc{};
        yDesc.Format = DXGI_FORMAT_R8_UNORM;
        yDesc.ViewDimension = D3D11_SRV_DIMENSION_TEXTURE2D;
        yDesc.Texture2D.MipLevels = 1;
        if (FAILED(device_->CreateShaderResourceView(slot.tex.Get(), &yDesc, &slot.ySrv))) return false;

        D3D11_SHADER_RESOURCE_VIEW_DESC uvDesc{};
        uvDesc.Format = DXGI_FORMAT_R8G8_UNORM;
        uvDesc.ViewDimension = D3D11_SRV_DIMENSION_TEXTURE2D;
        uvDesc.Texture2D.MipLevels = 1;
        if (FAILED(device_->CreateShaderResourceView(slot.tex.Get(), &uvDesc, &slot.uvSrv))) return false;
        return true;
    }

    if (isNv12 && separatePlanes) {
        // Separate R8_UNORM (Y) and R8G8_UNORM (UV) textures for CPU UpdateSubresource uploads
        D3D11_TEXTURE2D_DESC tdY{};
        tdY.Width = static_cast<UINT>(w);
        tdY.Height = static_cast<UINT>(h);
        tdY.MipLevels = 1;
        tdY.ArraySize = 1;
        tdY.Format = DXGI_FORMAT_R8_UNORM;
        tdY.SampleDesc.Count = 1;
        tdY.Usage = D3D11_USAGE_DEFAULT;
        tdY.BindFlags = D3D11_BIND_SHADER_RESOURCE;
        if (FAILED(device_->CreateTexture2D(&tdY, nullptr, &slot.tex))) return false;
        if (FAILED(device_->CreateShaderResourceView(slot.tex.Get(), nullptr, &slot.ySrv))) return false;

        D3D11_TEXTURE2D_DESC tdUV = tdY;
        tdUV.Width = static_cast<UINT>(std::max(1, w / 2));
        tdUV.Height = static_cast<UINT>(std::max(1, h / 2));
        tdUV.Format = DXGI_FORMAT_R8G8_UNORM;
        if (FAILED(device_->CreateTexture2D(&tdUV, nullptr, &slot.texUV))) return false;
        if (FAILED(device_->CreateShaderResourceView(slot.texUV.Get(), nullptr, &slot.uvSrv))) return false;
        return true;
    }

    // BGRA fallback
    D3D11_TEXTURE2D_DESC td{};
    td.Width = static_cast<UINT>(w);
    td.Height = static_cast<UINT>(h);
    td.MipLevels = 1;
    td.ArraySize = 1;
    td.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
    td.SampleDesc.Count = 1;
    td.Usage = D3D11_USAGE_DEFAULT;
    td.BindFlags = D3D11_BIND_SHADER_RESOURCE;
    if (FAILED(device_->CreateTexture2D(&td, nullptr, &slot.tex))) return false;
    if (FAILED(device_->CreateShaderResourceView(slot.tex.Get(), nullptr, &slot.ySrv))) return false;
    return true;
}

bool VideoPlayer::uploadSampleToSlot(IMFSample* sample, FrameSlot& slot, bool isNv12) {
    if (!sample || !device_ || !context_) return false;
    ComPtr<IMFMediaBuffer> buf;
    DWORD bufCount = 0;
    if (FAILED(sample->GetBufferCount(&bufCount)) || bufCount == 0) return false;
    if (bufCount == 1) {
        if (FAILED(sample->GetBufferByIndex(0, &buf))) return false;
    } else {
        if (FAILED(sample->ConvertToContiguousBuffer(&buf))) return false;
    }

    // 1. Zero-copy D3D11VA GPU path: IMFDXGIBuffer -> CopySubresourceRegion directly on GPU VRAM!
    ComPtr<IMFDXGIBuffer> dxgiBuf;
    if (SUCCEEDED(buf.As(&dxgiBuf)) && dxgiBuf) {
        ComPtr<ID3D11Texture2D> srcTex;
        UINT subIdx = 0;
        if (SUCCEEDED(dxgiBuf->GetResource(IID_PPV_ARGS(&srcTex))) && srcTex && SUCCEEDED(dxgiBuf->GetSubresourceIndex(&subIdx))) {
            D3D11_TEXTURE2D_DESC sdesc{};
            srcTex->GetDesc(&sdesc);
            bool srcIsNv12 = (sdesc.Format == DXGI_FORMAT_NV12);
            if (ensureSlot(slot, static_cast<int>(sdesc.Width), static_cast<int>(sdesc.Height), srcIsNv12, false)) {
                context_->CopySubresourceRegion(slot.tex.Get(), 0, 0, 0, 0, srcTex.Get(), subIdx, nullptr);
                // Re-sync coded dimensions if decoder padded surface larger than reported MF_MT_FRAME_SIZE
                if (static_cast<int>(sdesc.Width) != codedW_ || static_cast<int>(sdesc.Height) != codedH_) {
                    std::lock_guard<std::mutex> lk(frameMtx_);
                    codedW_ = static_cast<int>(sdesc.Width);
                    codedH_ = static_cast<int>(sdesc.Height);
                    int dw = (dispW_ > 0 && dispW_ <= codedW_) ? dispW_ : codedW_;
                    int dh = (dispH_ > 0 && dispH_ <= codedH_) ? dispH_ : codedH_;
                    uvMinX_ = 0.5f / static_cast<float>(codedW_);
                    uvMinY_ = 0.5f / static_cast<float>(codedH_);
                    uvMaxX_ = clamp01((static_cast<float>(dw) - 0.5f) / static_cast<float>(codedW_));
                    uvMaxY_ = clamp01((static_cast<float>(dh) - 0.5f) / static_cast<float>(codedH_));
                }
                usedHardware_.store(true, std::memory_order_release);
                return true;
            }
        }
    }

    // 2. CPU fallback path: lock IMF2DBuffer or IMFMediaBuffer and upload via UpdateSubresource
    int w = codedW_;
    int h = codedH_;
    if (w <= 0 || h <= 0) return false;

    const BYTE* data = nullptr;
    LONG pitch = defaultStride_;
    DWORD maxLen = 0, curLen = 0;
    ComPtr<IMF2DBuffer> buf2d;
    bool locked2d = false;
    if (SUCCEEDED(buf.As(&buf2d)) && buf2d) {
        BYTE* pScan = nullptr;
        if (SUCCEEDED(buf2d->Lock2D(&pScan, &pitch))) {
            data = pScan;
            locked2d = true;
        }
    }
    if (!locked2d) {
        BYTE* pRaw = nullptr;
        if (FAILED(buf->Lock(&pRaw, &maxLen, &curLen))) return false;
        data = pRaw;
        if (pitch == 0) pitch = isNv12 ? w : (w * 4);
    }

    bool ok = false;
    if (data) {
        if (isNv12) {
            int absPitch = std::abs(static_cast<int>(pitch));
            if (ensureSlot(slot, w, h, true, true)) {
                context_->UpdateSubresource(slot.tex.Get(), 0, nullptr, data, static_cast<UINT>(absPitch), 0);
                const BYTE* uvData = data + static_cast<size_t>(absPitch) * static_cast<size_t>(h);
                context_->UpdateSubresource(slot.texUV.Get(), 0, nullptr, uvData, static_cast<UINT>(absPitch), 0);
                ok = true;
            }
        } else {
            // RGB32 (may have negative pitch = bottom-up DIB)
            if (ensureSlot(slot, w, h, false, false)) {
                if (pitch >= 0) {
                    context_->UpdateSubresource(slot.tex.Get(), 0, nullptr, data, static_cast<UINT>(pitch), 0);
                } else {
                    std::vector<BYTE> flipped(static_cast<size_t>(w) * 4 * static_cast<size_t>(h));
                    // Lock2D returns pointer to top scanline; standard negative stride walks upward
                    for (int row = 0; row < h; ++row) {
                        const BYTE* srcRow = data + static_cast<ptrdiff_t>(row) * pitch;
                        std::memcpy(flipped.data() + static_cast<size_t>(row) * static_cast<size_t>(w) * 4, srcRow, static_cast<size_t>(w) * 4);
                    }
                    context_->UpdateSubresource(slot.tex.Get(), 0, nullptr, flipped.data(), static_cast<UINT>(w * 4), 0);
                }
                ok = true;
            }
        }
    }

    if (locked2d) buf2d->Unlock2D();
    else buf->Unlock();
    return ok;
}

void VideoPlayer::copySlotToLoopStart(const FrameSlot& src) {
    if (!src.tex || !context_) return;
    if (!ensureSlot(loopStart_, src.w, src.h, src.isNv12, src.separatePlanes)) return;
    context_->CopyResource(loopStart_.tex.Get(), src.tex.Get());
    if (src.separatePlanes && src.texUV && loopStart_.texUV) {
        context_->CopyResource(loopStart_.texUV.Get(), src.texUV.Get());
    }
    hasLoopStart_ = true;
}

void VideoPlayer::workerLoop() {
    CoInitializeEx(nullptr, COINIT_MULTITHREADED);

    ComPtr<IMFSourceReader> reader;
    bool isNv12 = true;
    bool triedHw = allowHardware_ && (dxgiManager_ != nullptr);
    bool opened = false;
    if (triedHw) {
        opened = openReader(true, reader, isNv12);
    }
    if (!opened) {
        triedHw = false;
        opened = openReader(false, reader, isNv12);
    }
    if (!opened) {
        failed_.store(true, std::memory_order_release);
        CoUninitialize();
        return;
    }

    readMediaFormat(reader.Get(), isNv12);

    bool firstDelivered = false;
    double wallOrigin = steadyNowSec();
    double ptsOrigin = 0.0;
    bool originSynced = false;

    while (true) {
        {
            std::unique_lock<std::mutex> lk(ctrlMtx_);
            ctrlCv_.wait(lk, [&]() { return !running_ || !paused_; });
            if (!running_) break;
            if (wantSeekZero_) {
                wantSeekZero_ = false;
                PROPVARIANT zero{};
                PropVariantInit(&zero);
                zero.vt = VT_I8;
                zero.hVal.QuadPart = 0;
                reader->SetCurrentPosition(GUID_NULL, zero);
                PropVariantClear(&zero);
                originSynced = false;
            }
        }

        DWORD flags = 0;
        LONGLONG tsHns = 0;
        ComPtr<IMFSample> sample;
        HRESULT hr = reader->ReadSample(
            static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM),
            0, nullptr, &flags, &tsHns, &sample);

        // Automatic hardware -> software fallback if first ReadSample fails on a quirky GPU driver
        if ((FAILED(hr) || (flags & MF_SOURCE_READERF_ERROR)) && triedHw && !firstDelivered) {
            reader.Reset();
            triedHw = false;
            if (openReader(false, reader, isNv12)) {
                readMediaFormat(reader.Get(), isNv12);
                continue;
            }
            failed_.store(true, std::memory_order_release);
            break;
        }

        if (FAILED(hr)) {
            failed_.store(true, std::memory_order_release);
            break;
        }

        if (flags & MF_SOURCE_READERF_CURRENTMEDIATYPECHANGED) {
            readMediaFormat(reader.Get(), isNv12);
        }

        if (flags & MF_SOURCE_READERF_ENDOFSTREAM) {
            PROPVARIANT zero{};
            PropVariantInit(&zero);
            zero.vt = VT_I8;
            zero.hVal.QuadPart = 0;
            if (FAILED(reader->SetCurrentPosition(GUID_NULL, zero))) {
                PropVariantClear(&zero);
                break;
            }
            PropVariantClear(&zero);
            originSynced = false;
            continue;
        }

        if (!sample) {
            continue;
        }

        double ptsSec = static_cast<double>(tsHns) * 1e-7;
        if (!originSynced) {
            wallOrigin = steadyNowSec();
            ptsOrigin = ptsSec;
            originSynced = true;
        }

        // Decode-ahead: we already decoded the frame BEFORE sleeping for its PTS!
        int backIdx = 1 - frontIdx_;
        bool uploaded = uploadSampleToSlot(sample.Get(), slots_[backIdx], isNv12);
        sample.Reset(); // Release MF decoder buffer back to pool IMMEDIATELY!

        if (!uploaded) {
            if (triedHw && !firstDelivered) {
                reader.Reset();
                triedHw = false;
                if (openReader(false, reader, isNv12)) {
                    readMediaFormat(reader.Get(), isNv12);
                    continue;
                }
            }
            continue;
        }

        // Pace presentation to wall-clock PTS scaled by playbackScale_ (frame 0 publishes immediately!)
        if (firstDelivered) {
            double rate = static_cast<double>(playbackScale_.load(std::memory_order_relaxed));
            if (rate < 0.5) rate = 0.5;
            double targetWall = wallOrigin + (ptsSec - ptsOrigin) / rate;
            double now = steadyNowSec();
            double waitSec = targetWall - now;
            if (waitSec > 0.001 && waitSec < 0.65) {
                std::unique_lock<std::mutex> lk(ctrlMtx_);
                ctrlCv_.wait_for(lk, std::chrono::microseconds(static_cast<int64_t>(waitSec * 1e6)), [&]() {
                    return !running_ || paused_ || wantSeekZero_;
                });
                if (!running_) break;
                if (paused_) {
                    originSynced = false;
                    continue;
                }
            } else if (waitSec < -0.25 || waitSec >= 0.65) {
                // Re-anchor if app was paused/stalled or rate shifted
                wallOrigin = now;
                ptsOrigin = ptsSec;
            }
        }

        bool justDeliveredFirst = false;
        {
            std::lock_guard<std::mutex> lk(frameMtx_);
            frontIdx_ = backIdx;
            currentPtsSec_ = ptsSec;
            if (!firstDelivered) {
                firstFrameSec_ = steadyNowSec();
                copySlotToLoopStart(slots_[frontIdx_]);
                firstDelivered = true;
                justDeliveredFirst = true;
            }
        }
        hasFrame_.store(true, std::memory_order_release);

        // Pre-warm mode: frame 0 is now live in GPU NV12 VRAM — immediately park & sleep (0% GPU/CPU)
        // until resume() promotes this decoder in <1ms!
        if (justDeliveredFirst) {
            std::lock_guard<std::mutex> lk(ctrlMtx_);
            if (pauseAfterFirstFrame_) {
                pauseAfterFirstFrame_ = false;
                paused_ = true;
                pausedAtomic_.store(true, std::memory_order_release);
                originSynced = false;
            }
        }
    }

    reader.Reset();
    CoUninitialize();
}

VideoFrameView VideoPlayer::acquireFrameView(double nowSec) {
    VideoFrameView out{};
    if (!hasFrame_.load(std::memory_order_acquire)) return out;

    std::lock_guard<std::mutex> lk(frameMtx_);
    const FrameSlot& slot = slots_[frontIdx_];
    if (!slot.ySrv) return out;

    out.ySrv = slot.ySrv.Get();
    out.uvSrv = slot.uvSrv.Get();
    out.isNv12 = slot.isNv12;
    out.bt709 = bt709_;
    out.fullRange = fullRange_;
    out.codedW = slot.w;
    out.codedH = slot.h;
    out.uvMinX = uvMinX_;
    out.uvMinY = uvMinY_;
    out.uvMaxX = uvMaxX_;
    out.uvMaxY = uvMaxY_;
    out.aspect = (dispH_ > 0) ? (static_cast<float>(dispW_) / static_cast<float>(dispH_)) : (16.0f / 9.0f);

    // Snappy 45ms crossfade on cold open; pre-warmed/parked decoders already have age >= 0.045s -> instant 1.0!
    float age = static_cast<float>(nowSec - firstFrameSec_);
    out.liveAlpha = clamp01(age / 0.045f);

    // GPU 8-frame (~0.27s) seamless loop crossfade toward frame-0 snapshot near clip end
    if (hasLoopStart_ && loopStart_.ySrv && durationSec_ >= 1.4) {
        double seamDur = std::min(0.32, std::max(0.18, 8.0 / std::max(15.0, fps_)));
        double remain = durationSec_ - currentPtsSec_;
        if (remain >= 0.0 && remain < seamDur) {
            float t = clamp01(static_cast<float>(1.0 - remain / seamDur));
            out.seamBlend = t * t * (3.0f - 2.0f * t);
            out.loopYSrv = loopStart_.ySrv.Get();
            out.loopUvSrv = loopStart_.uvSrv.Get();
        }
    }
    return out;
}

VideoProbeResult VideoPlayer::probeFile(
    ID3D11Device* device,
    ID3D11DeviceContext* context,
    IMFDXGIDeviceManager* dxgiManager,
    bool allowHardware,
    const std::string& path) {
    VideoProbeResult res{};
    double t0 = steadyNowSec();
    VideoPlayer vp(device, context, dxgiManager, allowHardware, path);
    vp.start();

    double deadline = t0 + 4.0;
    while (steadyNowSec() < deadline) {
        if (vp.hasFrame()) {
            res.ok = true;
            res.firstFrameMs = (steadyNowSec() - t0) * 1000.0;
            res.usedHardware = vp.usedHardware();
            {
                std::lock_guard<std::mutex> lk(vp.frameMtx_);
                res.isNv12 = vp.isNv12_;
                res.codedW = vp.codedW_;
                res.codedH = vp.codedH_;
                res.displayW = vp.dispW_;
                res.displayH = vp.dispH_;
                res.fps = vp.fps_;
                res.durationSec = vp.durationSec_;
            }
            break;
        }
        if (vp.failed()) {
            res.error = "Media Foundation failed to decode video";
            break;
        }
        Sleep(4);
    }
    if (!res.ok && res.error.empty()) {
        res.error = "Timed out waiting for first decoded frame";
    }
    vp.stop();
    return res;
}

// ── VideoPool (Active + PARKED=2 warm decoder pool matching skwd-wall) ──

VideoPool::~VideoPool() {
    shutdown();
}

bool VideoPool::init(ID3D11Device* device, ID3D11DeviceContext* context, bool hwVideoSupported) {
    shutdown();
    device_ = device;
    context_ = context;
    hwVideoSupported_ = hwVideoSupported;

    if (hwVideoSupported_ && device_) {
        if (SUCCEEDED(MFCreateDXGIDeviceManager(&resetToken_, &dxgiManager_)) && dxgiManager_) {
            if (FAILED(dxgiManager_->ResetDevice(device_, resetToken_))) {
                dxgiManager_.Reset();
                hwVideoSupported_ = false;
            }
        } else {
            hwVideoSupported_ = false;
        }
    }
    return true;
}

void VideoPool::shutdown() {
    active_.clear();
    parked_.clear();
    dxgiManager_.Reset();
    device_ = nullptr;
    context_ = nullptr;
    pendingStagger_ = false;
}

void VideoPool::setActive(const std::string& path, double nowSec) {
    std::vector<VideoSlotRequest> reqs;
    if (!path.empty()) {
        reqs.push_back({path, true, false});
    }
    syncDesired(reqs, nowSec, false, false, 0.0);
}

void VideoPool::syncDesired(
    const std::vector<VideoSlotRequest>& desired,
    double nowSec,
    bool isScrolling,
    bool allowSecondaryColdOpen,
    double staggerSec,
    const std::vector<std::string>& prewarmPaths) {
    pendingStagger_ = false;
    if (!device_) return;

    // Software fallback caps strictly to 1 active decoder so CPU-only machines never lag
    size_t maxSlots = hwVideoSupported_ ? kMaxActiveHw : 1u;

    // Deduplicate desired list in priority order
    std::vector<VideoSlotRequest> uniq;
    uniq.reserve(std::min(desired.size(), maxSlots));
    for (const auto& r : desired) {
        if (r.path.empty()) continue;
        bool dup = false;
        for (const auto& u : uniq) {
            if (u.path == r.path) { dup = true; break; }
        }
        if (dup) continue;
        uniq.push_back(r);
        if (uniq.size() >= maxSlots) break;
    }

    auto parkPlayer = [&](std::unique_ptr<VideoPlayer> p) {
        if (!p) return;
        if (!p->failed()) {
            p->pause();
            p->touch(nowSec);
            parked_.push_front(std::move(p));
            while (parked_.size() > kMaxParked) {
                parked_.pop_back();
            }
        }
    };

    // Purge any failed entries from parked pool
    for (auto it = parked_.begin(); it != parked_.end();) {
        if (!(*it) || (*it)->failed()) it = parked_.erase(it);
        else ++it;
    }

    // 1. Move any currently active player NOT in uniq into parked pool (or discard if failed)
    for (auto it = active_.begin(); it != active_.end();) {
        const std::string& pth = (*it)->path();
        bool keep = !(*it)->failed();
        if (keep) {
            keep = false;
            for (const auto& r : uniq) {
                if (r.path == pth) { keep = true; break; }
            }
        }
        if (!keep) {
            parkPlayer(std::move(*it));
            it = active_.erase(it);
        } else {
            ++it;
        }
    }

    // 2. Activate / resume each desired slot in priority order
    //    Active & parked decoders ALWAYS stay live during scroll -> smooth skwdwall-grade fluid motion!
    bool openedColdThisTick = false;
    for (const auto& req : uniq) {
        // Already active? Keep playing smoothly even while scrolling!
        VideoPlayer* existing = nullptr;
        for (auto& a : active_) {
            if (a && a->path() == req.path) { existing = a.get(); break; }
        }
        if (existing) {
            existing->touch(nowSec);
            existing->setPlaybackScale(1.0f);
            existing->resume(false);
            continue;
        }

        // Check parked/pre-warmed pool first -> <1ms instant live motion on switch!
        auto pIt = parked_.end();
        for (auto it = parked_.begin(); it != parked_.end(); ++it) {
            if (*it && (*it)->path() == req.path && !(*it)->failed()) {
                pIt = it;
                break;
            }
        }
        if (pIt != parked_.end()) {
            auto player = std::move(*pIt);
            parked_.erase(pIt);
            player->touch(nowSec);
            player->setPlaybackScale(1.0f);
            player->resume(false);
            active_.push_back(std::move(player));
            continue;
        }

        // Cold-open brand-new decoder
        if (req.isPrimary) {
            auto player = std::make_unique<VideoPlayer>(device_, context_, dxgiManager_.Get(), hwVideoSupported_, req.path);
            player->setPlaybackScale(1.0f);
            player->touch(nowSec);
            player->start(false);
            active_.push_back(std::move(player));
            openedColdThisTick = true;
        } else {
            if (isScrolling || !allowSecondaryColdOpen) {
                pendingStagger_ = true;
                continue;
            }
            if (openedColdThisTick || (nowSec - lastSecondaryColdOpenSec_) < staggerSec) {
                pendingStagger_ = true;
                continue;
            }
            auto player = std::make_unique<VideoPlayer>(device_, context_, dxgiManager_.Get(), hwVideoSupported_, req.path);
            player->setPlaybackScale(1.0f);
            player->touch(nowSec);
            player->start(false);
            active_.push_back(std::move(player));
            lastSecondaryColdOpenSec_ = nowSec;
            openedColdThisTick = true;
        }
    }

    // 3. Proactive background frame-0 pre-warm for upcoming neighbors (hardware D3D11VA only):
    //    Opens 1 neighbor decoder every ~55ms, decodes frame 0 straight to VRAM, then sleeps at 0% GPU/CPU
    //    so switching to ANY neighbor plays live in <1ms with zero static-image fallback!
    if (hwVideoSupported_ && !prewarmPaths.empty() && allowSecondaryColdOpen && !isScrolling) {
        size_t totalOpen = active_.size() + parked_.size();
        const size_t maxTotal = kMaxActiveHw + kMaxParked;
        int uncachedCount = 0;
        for (const auto& pp : prewarmPaths) {
            if (pp.empty()) continue;
            bool already = false;
            for (const auto& a : active_) {
                if (a && a->path() == pp) { already = true; break; }
            }
            if (!already) {
                for (const auto& p : parked_) {
                    if (p && p->path() == pp) { already = true; break; }
                }
            }
            if (already) continue;
            if (totalOpen >= maxTotal) break;

            if (openedColdThisTick || (nowSec - lastPrewarmOpenSec_) < 0.055) {
                ++uncachedCount;
                continue;
            }
            auto player = std::make_unique<VideoPlayer>(device_, context_, dxgiManager_.Get(), true, pp);
            player->setPlaybackScale(1.0f);
            player->touch(nowSec);
            player->start(true); // decode frame 0 into VRAM, then pause!
            parked_.push_front(std::move(player));
            while (parked_.size() > kMaxParked) {
                parked_.pop_back();
            }
            lastPrewarmOpenSec_ = nowSec;
            openedColdThisTick = true;
            ++totalOpen;
        }
        if (uncachedCount > 0) {
            pendingStagger_ = true;
        }
    }
}

void VideoPool::pauseAll(double nowSec) {
    for (auto& p : parked_) {
        if (p) {
            p->pause();
            p->touch(nowSec);
        }
    }
    // Move active players into the parked pool so they stay warm for instant <1ms re-open
    // while still being cleanly evicted after kParkedTtlSec of idle hidden time.
    for (auto it = active_.rbegin(); it != active_.rend(); ++it) {
        if (*it && !(*it)->failed()) {
            (*it)->pause();
            (*it)->touch(nowSec);
            parked_.push_front(std::move(*it));
        }
    }
    active_.clear();
    while (parked_.size() > kMaxParked) {
        parked_.pop_back();
    }
    pendingStagger_ = false;
}

void VideoPool::evictExpired(double nowSec) {
    while (!parked_.empty()) {
        if (nowSec - parked_.back()->lastUsedSec() > kParkedTtlSec) {
            parked_.pop_back();
        } else {
            break;
        }
    }
}

bool VideoPool::hasPlayingVideo() const {
    for (const auto& a : active_) {
        if (a && !a->failed() && !a->isPaused()) return true;
    }
    return false;
}

VideoFrameView VideoPool::frameViewFor(const std::string& path, double nowSec) {
    if (path.empty()) return {};
    for (auto& a : active_) {
        if (a && a->path() == path) {
            a->touch(nowSec);
            return a->acquireFrameView(nowSec);
        }
    }
    // Also check parked pool if a tile still has a warm decoded frame during brief transitions -> zero flash!
    for (auto& p : parked_) {
        if (p && p->path() == path && p->hasFrame()) {
            return p->acquireFrameView(nowSec);
        }
    }
    return {};
}
