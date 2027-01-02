#pragma once

#include <windows.h>
#include <d3d11_4.h>
#include <dxgi1_6.h>
#include <dcomp.h>
#include <d2d1_3.h>
#include <dwrite_3.h>
#include <wrl/client.h>

#include <cstdint>
#include <string>

#include "model.h"

struct VideoFrameView {
    ID3D11ShaderResourceView* ySrv = nullptr;      // NV12 Y plane (R8_UNORM) or RGBA (B8G8R8A8_UNORM)
    ID3D11ShaderResourceView* uvSrv = nullptr;     // NV12 UV plane (R8G8_UNORM) when isNv12 == true
    ID3D11ShaderResourceView* loopYSrv = nullptr;  // Optional frame-0 Y plane for GPU loop seam blend
    ID3D11ShaderResourceView* loopUvSrv = nullptr; // Optional frame-0 UV plane for GPU loop seam blend
    bool isNv12 = true;
    bool bt709 = true;
    bool fullRange = false;
    int codedW = 0;
    int codedH = 0;
    float uvMinX = 0.0f;
    float uvMinY = 0.0f;
    float uvMaxX = 1.0f;
    float uvMaxY = 1.0f;
    float aspect = 16.0f / 9.0f;
    float liveAlpha = 0.0f;  // smooth 0->1 fade over still on first frame
    float seamBlend = 0.0f;  // 0->1 crossfade toward loop-start frame near clip end
};

struct StillTextureView {
    ID3D11ShaderResourceView* srv = nullptr;
    int width = 0;
    int height = 0;
    float alpha = 1.0f;
};

class GpuRenderer {
public:
    GpuRenderer() = default;
    ~GpuRenderer();

    bool init(HWND hwnd, int width, int height, float dpr);
    void shutdown();
    bool resize(int width, int height, float dpr);
    bool handleDeviceLost(HWND hwnd);

    bool beginFrame(ColorRGBA clearColor);
    void drawCard(const CardDrawCmd& cmd, const StillTextureView& fastStill, const StillTextureView& hiStill, const VideoFrameView& video);
    ID2D1DeviceContext* begin2D();
    void end2D();
    bool endFrame(bool vsync = true);

    ID3D11Device* d3dDevice() const { return device_.Get(); }
    ID3D11DeviceContext* d3dContext() const { return context_.Get(); }
    ID2D1DeviceContext* d2dContext() const { return d2dContext_.Get(); }
    IDWriteFactory* dwriteFactory() const { return dwriteFactory_.Get(); }
    bool hwVideoSupported() const { return hwVideoSupported_; }
    bool deviceLost() const { return deviceLost_; }
    int width() const { return width_; }
    int height() const { return height_; }
    float dpr() const { return dpr_; }

private:
    bool createDevice();
    bool createSwapChainAndDComp(HWND hwnd);
    bool createRenderTargets();
    void releaseRenderTargets();
    bool compileShaders();

    Microsoft::WRL::ComPtr<ID3D11Device> device_;
    Microsoft::WRL::ComPtr<ID3D11DeviceContext> context_;
    Microsoft::WRL::ComPtr<IDXGIDevice> dxgiDevice_;
    Microsoft::WRL::ComPtr<IDXGIFactory2> dxgiFactory_;
    Microsoft::WRL::ComPtr<IDXGISwapChain1> swapChain_;
    Microsoft::WRL::ComPtr<ID3D11RenderTargetView> rtv_;

    Microsoft::WRL::ComPtr<IDCompositionDevice> dcompDevice_;
    Microsoft::WRL::ComPtr<IDCompositionTarget> dcompTarget_;
    Microsoft::WRL::ComPtr<IDCompositionVisual> dcompVisual_;

    Microsoft::WRL::ComPtr<ID2D1Factory1> d2dFactory_;
    Microsoft::WRL::ComPtr<ID2D1Device> d2dDevice_;
    Microsoft::WRL::ComPtr<ID2D1DeviceContext> d2dContext_;
    Microsoft::WRL::ComPtr<ID2D1Bitmap1> d2dTargetBitmap_;
    Microsoft::WRL::ComPtr<IDWriteFactory> dwriteFactory_;

    Microsoft::WRL::ComPtr<ID3D11VertexShader> cardVS_;
    Microsoft::WRL::ComPtr<ID3D11PixelShader> cardPS_;
    Microsoft::WRL::ComPtr<ID3D11Buffer> vsConstBuf_;
    Microsoft::WRL::ComPtr<ID3D11Buffer> psConstBuf_;
    Microsoft::WRL::ComPtr<ID3D11SamplerState> linearClampSampler_;
    Microsoft::WRL::ComPtr<ID3D11BlendState> premulBlendState_;
    Microsoft::WRL::ComPtr<ID3D11RasterizerState> noCullRaster_;
    Microsoft::WRL::ComPtr<ID3D11DepthStencilState> noDepthState_;

    HWND hwnd_ = nullptr;
    int width_ = 1920;
    int height_ = 1080;
    float dpr_ = 1.0f;
    bool hwVideoSupported_ = false;
    bool deviceLost_ = false;
    bool d2dDrawing_ = false;
};
