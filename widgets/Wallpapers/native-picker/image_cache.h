#pragma once

#include <windows.h>
#include <d3d11_4.h>
#include <wrl/client.h>

#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <deque>
#include <list>
#include <mutex>
#include <string>
#include <thread>
#include <unordered_map>
#include <unordered_set>
#include <vector>

#include "gpu_renderer.h"

class ImageCache {
public:
    ImageCache() = default;
    ~ImageCache();

    bool init(ID3D11Device* device, const std::string& netCacheDir);
    void shutdown();

    // Non-blocking lookup; queues background WIC/WinHTTP decode if not yet cached
    StillTextureView lookupOrRequest(const std::string& source, int maxDim, double nowSec, bool highPriority = false);
    bool hasPending() const;
    void clearTextures();

private:
    struct TexEntry {
        Microsoft::WRL::ComPtr<ID3D11Texture2D> tex;
        Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> srv;
        int width = 0;
        int height = 0;
        double readySec = 0.0;
        bool failed = false;
        std::list<std::string>::iterator lruIt;
    };

    struct Job {
        std::string key;
        std::string source;
        int maxDim = 960;
    };

    void workerLoop();
    bool decodeToBgra(const std::string& source, int maxDim, std::vector<uint8_t>& outPixels, int& outW, int& outH);
    bool downloadToCacheFile(const std::string& url, std::wstring& outPath);

    static constexpr size_t kMaxTextures = 110;

    ID3D11Device* device_ = nullptr;
    std::wstring netCacheDirW_;

    mutable std::mutex mtx_;
    std::condition_variable cv_;
    bool running_ = false;
    std::vector<std::thread> workers_;

    std::unordered_map<std::string, TexEntry> entries_;
    std::list<std::string> lru_;
    std::unordered_set<std::string> inFlight_;
    std::deque<Job> queue_;
};
