#include "image_cache.h"

#include <wincodec.h>
#include <winhttp.h>
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>

using Microsoft::WRL::ComPtr;

namespace {

double steadyNowSec() {
    using namespace std::chrono;
    return duration<double>(steady_clock::now().time_since_epoch()).count();
}

uint64_t fnv1a64(const std::string& s) {
    uint64_t h = 14695981039346656037ULL;
    for (unsigned char c : s) {
        h ^= static_cast<uint64_t>(c);
        h *= 1099511628211ULL;
    }
    return h;
}

bool isHttpUrl(const std::string& s) {
    return s.rfind("http://", 0) == 0 || s.rfind("https://", 0) == 0;
}

std::string stripFileUrl(const std::string& s) {
    if (s.rfind("file:///", 0) == 0) {
        std::string r = s.substr(8);
        auto q = r.find('?');
        if (q != std::string::npos) r.resize(q);
        for (char& c : r) if (c == '/') c = '\\';
        return r;
    }
    return s;
}

} // namespace

ImageCache::~ImageCache() {
    shutdown();
}

bool ImageCache::init(ID3D11Device* device, const std::string& netCacheDir) {
    shutdown();
    device_ = device;
    netCacheDirW_ = utf8ToWide(netCacheDir);
    if (!netCacheDirW_.empty()) {
        CreateDirectoryW(netCacheDirW_.c_str(), nullptr);
    }

    std::lock_guard<std::mutex> lk(mtx_);
    running_ = true;
    constexpr int kWorkers = 4;
    workers_.reserve(kWorkers);
    for (int i = 0; i < kWorkers; ++i) {
        workers_.emplace_back(&ImageCache::workerLoop, this);
    }
    return true;
}

void ImageCache::shutdown() {
    {
        std::lock_guard<std::mutex> lk(mtx_);
        running_ = false;
        queue_.clear();
    }
    cv_.notify_all();
    for (auto& t : workers_) {
        if (t.joinable()) t.join();
    }
    workers_.clear();
    clearTextures();
    device_ = nullptr;
}

void ImageCache::clearTextures() {
    std::lock_guard<std::mutex> lk(mtx_);
    entries_.clear();
    lru_.clear();
    inFlight_.clear();
    queue_.clear();
}

bool ImageCache::hasPending() const {
    std::lock_guard<std::mutex> lk(mtx_);
    return !inFlight_.empty() || !queue_.empty();
}

StillTextureView ImageCache::lookupOrRequest(const std::string& source, int maxDim, double nowSec, bool highPriority) {
    StillTextureView view{};
    if (source.empty() || !device_) return view;

    std::string key = source + "#" + std::to_string(maxDim);
    std::lock_guard<std::mutex> lk(mtx_);
    auto it = entries_.find(key);
    if (it != entries_.end()) {
        lru_.splice(lru_.begin(), lru_, it->second.lruIt);
        if (!it->second.failed && it->second.srv) {
            view.srv = it->second.srv.Get();
            view.width = it->second.width;
            view.height = it->second.height;
            float fadeDur = (maxDim > 1100) ? 0.14f : 0.075f;
            view.alpha = clamp01(static_cast<float>(nowSec - it->second.readySec) / fadeDur);
        }
        return view;
    }

    if (inFlight_.find(key) == inFlight_.end()) {
        inFlight_.insert(key);
        Job j{key, source, maxDim};
        if (highPriority) queue_.push_front(std::move(j));
        else queue_.push_back(std::move(j));
        cv_.notify_one();
    }
    return view;
}

bool ImageCache::downloadToCacheFile(const std::string& url, std::wstring& outPath) {
    if (netCacheDirW_.empty()) return false;
    wchar_t hexBuf[32];
    std::swprintf(hexBuf, 32, L"%016llx.img", static_cast<unsigned long long>(fnv1a64(url)));
    std::wstring finalPath = netCacheDirW_ + L"\\" + hexBuf;

    WIN32_FILE_ATTRIBUTE_DATA fad{};
    if (GetFileAttributesExW(finalPath.c_str(), GetFileExInfoStandard, &fad) && fad.nFileSizeLow > 256) {
        outPath = finalPath;
        return true;
    }

    std::wstring wurl = utf8ToWide(url);
    URL_COMPONENTSW uc{};
    uc.dwStructSize = sizeof(uc);
    wchar_t host[256] = {};
    wchar_t path[2048] = {};
    uc.lpszHostName = host;
    uc.dwHostNameLength = ARRAYSIZE(host);
    uc.lpszUrlPath = path;
    uc.dwUrlPathLength = ARRAYSIZE(path);
    if (!WinHttpCrackUrl(wurl.c_str(), 0, 0, &uc)) return false;

    HINTERNET hSession = WinHttpOpen(L"MatterPicker/1.0", WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0);
    if (!hSession) return false;
    WinHttpSetTimeouts(hSession, 4000, 4000, 5000, 8000);

    HINTERNET hConnect = WinHttpConnect(hSession, host, uc.nPort, 0);
    if (!hConnect) { WinHttpCloseHandle(hSession); return false; }

    DWORD reqFlags = (uc.nScheme == INTERNET_SCHEME_HTTPS) ? WINHTTP_FLAG_SECURE : 0;
    HINTERNET hReq = WinHttpOpenRequest(hConnect, L"GET", path, nullptr, WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES, reqFlags);
    if (!hReq) { WinHttpCloseHandle(hConnect); WinHttpCloseHandle(hSession); return false; }

    bool ok = false;
    if (WinHttpSendRequest(hReq, WINHTTP_NO_ADDITIONAL_HEADERS, 0, WINHTTP_NO_REQUEST_DATA, 0, 0, 0)
        && WinHttpReceiveResponse(hReq, nullptr)) {
        DWORD status = 0, sz = sizeof(status);
        WinHttpQueryHeaders(hReq, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER, WINHTTP_HEADER_NAME_BY_INDEX, &status, &sz, WINHTTP_NO_HEADER_INDEX);
        if (status >= 200 && status < 300) {
            std::wstring tmpPath = finalPath + L"." + std::to_wstring(GetCurrentThreadId()) + L".tmp";
            HANDLE hf = CreateFileW(tmpPath.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
            if (hf != INVALID_HANDLE_VALUE) {
                BYTE buf[32768];
                DWORD total = 0;
                bool writeOk = true;
                while (true) {
                    DWORD avail = 0;
                    if (!WinHttpQueryDataAvailable(hReq, &avail) || avail == 0) break;
                    DWORD toRead = std::min<DWORD>(avail, sizeof(buf));
                    DWORD got = 0;
                    if (!WinHttpReadData(hReq, buf, toRead, &got) || got == 0) break;
                    DWORD written = 0;
                    if (!WriteFile(hf, buf, got, &written, nullptr) || written != got) { writeOk = false; break; }
                    total += written;
                    if (total > 24 * 1024 * 1024) { writeOk = false; break; }
                }
                CloseHandle(hf);
                if (writeOk && total > 256) {
                    MoveFileExW(tmpPath.c_str(), finalPath.c_str(), MOVEFILE_REPLACE_EXISTING);
                    outPath = finalPath;
                    ok = true;
                } else {
                    DeleteFileW(tmpPath.c_str());
                }
            }
        }
    }

    WinHttpCloseHandle(hReq);
    WinHttpCloseHandle(hConnect);
    WinHttpCloseHandle(hSession);
    return ok;
}

bool ImageCache::decodeToBgra(const std::string& source, int maxDim, std::vector<uint8_t>& outPixels, int& outW, int& outH) {
    std::wstring filePath;
    if (isHttpUrl(source)) {
        if (!downloadToCacheFile(source, filePath)) return false;
    } else {
        filePath = utf8ToWide(stripFileUrl(source));
    }
    if (filePath.empty()) return false;

    ComPtr<IWICImagingFactory> wic;
    if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&wic)))) {
        return false;
    }

    ComPtr<IWICBitmapDecoder> decoder;
    if (FAILED(wic->CreateDecoderFromFilename(filePath.c_str(), nullptr, GENERIC_READ, WICDecodeMetadataCacheOnDemand, &decoder))) {
        return false;
    }

    ComPtr<IWICBitmapFrameDecode> frame;
    if (FAILED(decoder->GetFrame(0, &frame))) return false;

    UINT w = 0, h = 0;
    if (FAILED(frame->GetSize(&w, &h)) || w == 0 || h == 0) return false;

    ComPtr<IWICBitmapSource> src = frame;
    if (maxDim > 0 && static_cast<int>(std::max(w, h)) > maxDim) {
        double sc = static_cast<double>(maxDim) / static_cast<double>(std::max(w, h));
        UINT nw = std::max<UINT>(1, static_cast<UINT>(std::lround(w * sc)));
        UINT nh = std::max<UINT>(1, static_cast<UINT>(std::lround(h * sc)));
        ComPtr<IWICBitmapScaler> scaler;
        if (SUCCEEDED(wic->CreateBitmapScaler(&scaler))
            && SUCCEEDED(scaler->Initialize(src.Get(), nw, nh, WICBitmapInterpolationModeFant))) {
            src = scaler;
            w = nw;
            h = nh;
        }
    }

    ComPtr<IWICFormatConverter> conv;
    if (FAILED(wic->CreateFormatConverter(&conv))) return false;
    if (FAILED(conv->Initialize(src.Get(), GUID_WICPixelFormat32bppBGRA, WICBitmapDitherTypeNone, nullptr, 0.0, WICBitmapPaletteTypeCustom))) {
        return false;
    }

    UINT stride = w * 4;
    outPixels.resize(static_cast<size_t>(stride) * static_cast<size_t>(h));
    if (FAILED(conv->CopyPixels(nullptr, stride, static_cast<UINT>(outPixels.size()), outPixels.data()))) {
        return false;
    }
    outW = static_cast<int>(w);
    outH = static_cast<int>(h);
    return true;
}

void ImageCache::workerLoop() {
    CoInitializeEx(nullptr, COINIT_MULTITHREADED);

    while (true) {
        Job job;
        {
            std::unique_lock<std::mutex> lk(mtx_);
            cv_.wait(lk, [&]() { return !running_ || !queue_.empty(); });
            if (!running_) break;
            job = std::move(queue_.front());
            queue_.pop_front();
        }

        std::vector<uint8_t> pixels;
        int w = 0, h = 0;
        bool ok = decodeToBgra(job.source, job.maxDim, pixels, w, h);

        ComPtr<ID3D11Texture2D> tex;
        ComPtr<ID3D11ShaderResourceView> srv;
        if (ok && device_ && w > 0 && h > 0) {
            D3D11_TEXTURE2D_DESC td{};
            td.Width = static_cast<UINT>(w);
            td.Height = static_cast<UINT>(h);
            td.MipLevels = 1;
            td.ArraySize = 1;
            td.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
            td.SampleDesc.Count = 1;
            td.Usage = D3D11_USAGE_IMMUTABLE;
            td.BindFlags = D3D11_BIND_SHADER_RESOURCE;

            D3D11_SUBRESOURCE_DATA init{};
            init.pSysMem = pixels.data();
            init.SysMemPitch = static_cast<UINT>(w * 4);
            if (SUCCEEDED(device_->CreateTexture2D(&td, &init, &tex))) {
                if (FAILED(device_->CreateShaderResourceView(tex.Get(), nullptr, &srv))) {
                    tex.Reset();
                    ok = false;
                }
            } else {
                ok = false;
            }
        }

        std::lock_guard<std::mutex> lk(mtx_);
        inFlight_.erase(job.key);
        if (!running_) break;

        if (entries_.find(job.key) == entries_.end()) {
            while (entries_.size() >= kMaxTextures && !lru_.empty()) {
                std::string victim = lru_.back();
                lru_.pop_back();
                entries_.erase(victim);
            }
            lru_.push_front(job.key);
            TexEntry e;
            e.tex = std::move(tex);
            e.srv = std::move(srv);
            e.width = w;
            e.height = h;
            e.readySec = steadyNowSec();
            e.failed = !ok;
            e.lruIt = lru_.begin();
            entries_.emplace(job.key, std::move(e));
        }
    }

    CoUninitialize();
}
