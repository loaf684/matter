#pragma once

#include <windows.h>
#include <d3d11_4.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <wrl/client.h>

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <deque>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "gpu_renderer.h"

struct VideoProbeResult {
    bool ok = false;
    bool usedHardware = false;
    bool isNv12 = false;
    int codedW = 0;
    int codedH = 0;
    int displayW = 0;
    int displayH = 0;
    double fps = 0.0;
    double durationSec = 0.0;
    double firstFrameMs = 0.0;
    std::string error;
};

class VideoPlayer {
public:
    VideoPlayer(
        ID3D11Device* device,
        ID3D11DeviceContext* context,
        IMFDXGIDeviceManager* dxgiManager,
        bool allowHardware,
        std::string path);
    ~VideoPlayer();

    void start(bool pauseAfterFirstFrame = false);
    void pause();
    void resume(bool seekZero = false);
    void stop();
    bool isPaused() const { return pausedAtomic_.load(std::memory_order_acquire); }
    void setPlaybackScale(float scale) {
        playbackScale_.store(clampf(scale, 0.5f, 1.25f), std::memory_order_relaxed);
    }

    // Thread-safe snapshot of the current GPU textures + fade/seam parameters for rendering
    VideoFrameView acquireFrameView(double nowSec);
    bool hasFrame() const { return hasFrame_.load(std::memory_order_acquire); }
    bool failed() const { return failed_.load(std::memory_order_acquire); }
    bool usedHardware() const { return usedHardware_.load(std::memory_order_acquire); }
    const std::string& path() const { return path_; }
    double lastUsedSec() const { return lastUsedSec_; }
    void touch(double nowSec) { lastUsedSec_ = nowSec; }

    // Synchronous single-shot verification helper (used by --probe-video)
    static VideoProbeResult probeFile(
        ID3D11Device* device,
        ID3D11DeviceContext* context,
        IMFDXGIDeviceManager* dxgiManager,
        bool allowHardware,
        const std::string& path);

private:
    struct FrameSlot {
        Microsoft::WRL::ComPtr<ID3D11Texture2D> tex;      // NV12 (DXGI_FORMAT_NV12) or BGRA
        Microsoft::WRL::ComPtr<ID3D11Texture2D> texUV;    // Only used on CPU-upload NV12 when single NV12 tex unsupported
        Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> ySrv;
        Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> uvSrv;
        int w = 0;
        int h = 0;
        bool isNv12 = true;
        bool separatePlanes = false;
    };

    void workerLoop();
    bool openReader(bool tryHw, Microsoft::WRL::ComPtr<IMFSourceReader>& outReader, bool& outIsNv12);
    void readMediaFormat(IMFSourceReader* reader, bool isNv12);
    bool ensureSlot(FrameSlot& slot, int w, int h, bool isNv12, bool separatePlanes);
    bool uploadSampleToSlot(IMFSample* sample, FrameSlot& slot, bool isNv12);
    void copySlotToLoopStart(const FrameSlot& src);

    ID3D11Device* device_ = nullptr;
    ID3D11DeviceContext* context_ = nullptr;
    IMFDXGIDeviceManager* dxgiManager_ = nullptr;
    bool allowHardware_ = true;
    std::string path_;

    std::thread worker_;
    std::mutex ctrlMtx_;
    std::condition_variable ctrlCv_;
    bool running_ = false;
    bool paused_ = false;
    bool pauseAfterFirstFrame_ = false;
    bool wantSeekZero_ = false;

    std::mutex frameMtx_;
    FrameSlot slots_[2];
    FrameSlot loopStart_;
    int frontIdx_ = 0;
    bool hasLoopStart_ = false;

    int codedW_ = 0;
    int codedH_ = 0;
    int dispW_ = 0;
    int dispH_ = 0;
    float uvMinX_ = 0.0f;
    float uvMinY_ = 0.0f;
    float uvMaxX_ = 1.0f;
    float uvMaxY_ = 1.0f;
    bool bt709_ = true;
    bool fullRange_ = false;
    bool isNv12_ = true;
    double fps_ = 30.0;
    double durationSec_ = 0.0;
    double currentPtsSec_ = 0.0;
    double firstFrameSec_ = 0.0;
    int defaultStride_ = 0;

    std::atomic<bool> hasFrame_{false};
    std::atomic<bool> failed_{false};
    std::atomic<bool> usedHardware_{false};
    std::atomic<bool> pausedAtomic_{false};
    std::atomic<float> playbackScale_{1.0f};
    double lastUsedSec_ = 0.0;
};

struct VideoSlotRequest {
    std::string path;
    bool isPrimary = false;
    bool isHovered = false;
};

class VideoPool {
public:
    VideoPool() = default;
    ~VideoPool();

    bool init(ID3D11Device* device, ID3D11DeviceContext* context, bool hwVideoSupported);
    void shutdown();

    // Single-slot legacy helper (delegates to syncDesired)
    void setActive(const std::string& path, double nowSec);

    // Multi-tile settle-gated, staggered hardware decoder scheduler:
    // - Primary (focused) plays immediately; secondary tiles pause-in-place while scrolling
    //   (keeping their last NV12 GPU frame frozen with zero flash!) and stagger-open after settle.
    // - Automatically caps to 1 active player when hardware D3D11VA is unavailable.
    void syncDesired(
        const std::vector<VideoSlotRequest>& desired,
        double nowSec,
        bool isScrolling,
        bool allowSecondaryColdOpen,
        double staggerSec = 0.045,
        const std::vector<std::string>& prewarmPaths = {});

    void pauseAll(double nowSec);
    void evictExpired(double nowSec);

    VideoFrameView frameViewFor(const std::string& path, double nowSec);
    VideoFrameView activeFrameView(const std::string& path, double nowSec) { return frameViewFor(path, nowSec); }
    bool hasPlayingVideo() const;
    bool hasPendingStagger() const { return pendingStagger_; }
    size_t activeCount() const { return active_.size(); }
    size_t parkedCount() const { return parked_.size(); }
    IMFDXGIDeviceManager* dxgiManager() const { return dxgiManager_.Get(); }

private:
    // Hardware D3D11VA pool sized for instant-play switching across large collections
    // (parked decoders sleep on frame 0 with 0% CPU/NVDEC load and resume in <1ms)
    static constexpr size_t kMaxActiveHw = 8;
    static constexpr size_t kMaxParked = 14;
    static constexpr double kParkedTtlSec = 180.0;

    ID3D11Device* device_ = nullptr;
    ID3D11DeviceContext* context_ = nullptr;
    bool hwVideoSupported_ = false;
    UINT resetToken_ = 0;
    Microsoft::WRL::ComPtr<IMFDXGIDeviceManager> dxgiManager_;

    std::vector<std::unique_ptr<VideoPlayer>> active_;
    std::deque<std::unique_ptr<VideoPlayer>> parked_;
    double lastSecondaryColdOpenSec_ = 0.0;
    double lastPrewarmOpenSec_ = 0.0;
    bool pendingStagger_ = false;
};
