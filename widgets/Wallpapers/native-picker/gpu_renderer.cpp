#include "gpu_renderer.h"

#include <d3dcompiler.h>
#include <cmath>
#include <cstring>

using Microsoft::WRL::ComPtr;

namespace {

constexpr float kPi = 3.14159265358979323846f;

struct alignas(16) CardVSConst {
    float mvp[16];      // row-major clip matrix from local quad [0..w, 0..h] -> NDC
    float cardSize[2];  // w, h in logical px
    float pad[2];
};

struct alignas(16) CardPSConst {
    float cardSize[2];      // logical w, h
    float shapeParams[2];   // cornerRadius, skewPx
    int   shapeKind;        // 0=roundedRect, 1=parallelogram, 2=hex, 3=convexPoly
    int   polyCount;
    float opacity;
    float dimOpacity;

    float borderWidth;
    float parallaxX;
    float fastAspect;       // imgW / imgH (0 if unavailable)
    float fastAlpha;

    float hiAspect;
    float hiAlpha;
    float vidAspect;
    float vidAlpha;

    float vidUvMin[2];
    float vidUvMax[2];

    float vidFlags[4];      // x=isNv12, y=bt709, z=fullRange, w=seamBlend
    float borderColor[4];   // rgba
    float radialRect[4];    // x=cardX, y=cardY, z=winW, w=winH (when z>0, sample full-window cover UV)
    float shadowParams[4];  // x=isShadowPass, y=shadowAlpha, z=0, w=0

    // Up to 12 convex polygon vertices in local card pixels (xyzw packs 2 verts per float4 -> 6 float4s)
    float polyVerts[6][4];
};

static const char* kCardVSCode = R"(
cbuffer VSConst : register(b0) {
    row_major float4x4 uMvp;
    float2 uCardSize;
    float2 _pad;
};

struct VSOut {
    float4 pos : SV_POSITION;
    float2 localPx : TEXCOORD0;
};

VSOut main(uint vid : SV_VertexID) {
    // 2 triangles covering [-2..w+2, -2..h+2] so AA fringe never clips at quad border
    float2 c[6] = {
        float2(0.0, 0.0), float2(1.0, 0.0), float2(0.0, 1.0),
        float2(1.0, 0.0), float2(1.0, 1.0), float2(0.0, 1.0)
    };
    float2 uv = c[vid];
    float margin = 3.0;
    float2 lp = float2(
        lerp(-margin, uCardSize.x + margin, uv.x),
        lerp(-margin, uCardSize.y + margin, uv.y)
    );
    VSOut o;
    o.pos = mul(float4(lp.x, lp.y, 0.0, 1.0), uMvp);
    o.localPx = lp;
    return o;
}
)";

static const char* kCardPSCode = R"(
cbuffer PSConst : register(b0) {
    float2 uCardSize;
    float2 uShapeParams; // radius, skewPx
    int    uShapeKind;
    int    uPolyCount;
    float  uOpacity;
    float  uDimOpacity;

    float  uBorderWidth;
    float  uParallaxX;
    float  uFastAspect;
    float  uFastAlpha;

    float  uHiAspect;
    float  uHiAlpha;
    float  uVidAspect;
    float  uVidAlpha;

    float2 uVidUvMin;
    float2 uVidUvMax;

    float4 uVidFlags;     // x=isNv12, y=bt709, z=fullRange, w=seamBlend
    float4 uBorderColor;
    float4 uRadialRect;   // x=cardX, y=cardY, z=winW, w=winH
    float4 uShadowParams; // x=isShadowPass, y=shadowAlpha

    float4 uPolyVerts[6]; // 12 vertices packed as (x0,y0,x1,y1)
};

Texture2D uFastTex   : register(t0);
Texture2D uHiTex     : register(t1);
Texture2D uVidYTex   : register(t2);
Texture2D uVidUVTex  : register(t3);
Texture2D uLoopYTex  : register(t4);
Texture2D uLoopUVTex : register(t5);
SamplerState uSamp   : register(s0);

float2 getPolyVert(int idx) {
    float4 v = uPolyVerts[idx >> 1];
    return ((idx & 1) == 0) ? v.xy : v.zw;
}

float sdRoundedBox(float2 p, float2 b, float r) {
    float rr = min(r, min(b.x, b.y));
    float2 q = abs(p) - b + rr;
    return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - rr;
}

float sdConvexPoly(float2 p, int n) {
    // Signed distance to convex polygon (negative inside)
    // Determine winding via signed area of first triangle
    float2 v0 = getPolyVert(0);
    float2 v1 = getPolyVert(1);
    float2 v2 = getPolyVert(2);
    float crossSign = ((v1.x - v0.x) * (v2.y - v0.y) - (v1.y - v0.y) * (v2.x - v0.x)) >= 0.0 ? 1.0 : -1.0;

    float d2 = 1e20;
    float s = -1e20;
    [unroll(12)]
    for (int i = 0; i < 12; ++i) {
        if (i >= n) break;
        int j = (i + 1 < n) ? (i + 1) : 0;
        float2 a = getPolyVert(i);
        float2 b = getPolyVert(j);
        float2 e = b - a;
        float2 w = p - a;
        float ee = max(dot(e, e), 1e-6);
        float t = clamp(dot(w, e) / ee, 0.0, 1.0);
        float2 diff = w - e * t;
        d2 = min(d2, dot(diff, diff));
        // Outward normal for clockwise screen-space (Y down) has crossSign > 0:
        // e = (ex, ey), inward normal is (-ey, ex) when crossSign > 0, outward is (ey, -ex)
        float2 outN = crossSign * float2(e.y, -e.x) * rsqrt(ee);
        s = max(s, dot(w, outN));
    }
    return (s <= 0.0) ? -sqrt(d2) : sqrt(d2);
}

float sdShape(float2 lp) {
    float2 halfSz = uCardSize * 0.5;
    float2 p = lp - halfSz;
    if (uShapeKind == 0) {
        return sdRoundedBox(p, halfSz - 1.0, uShapeParams.x);
    } else if (uShapeKind == 1) {
        // Skewed parallelogram: top-left=(sk+1, 1), top-right=(w-1, 1), bot-right=(w-sk-1, h-1), bot-left=(1, h-1)
        float sk = uShapeParams.y;
        float w = uCardSize.x;
        float h = uCardSize.y;
        float2 verts[4] = {
            float2(sk + 1.0, 1.0),
            float2(w - 1.0, 1.0),
            float2(w - sk - 1.0, h - 1.0),
            float2(1.0, h - 1.0)
        };
        float d2 = 1e20;
        float s = -1e20;
        [unroll]
        for (int i = 0; i < 4; ++i) {
            float2 a = verts[i];
            float2 b = verts[(i + 1) & 3];
            float2 e = b - a;
            float2 wv = lp - a;
            float ee = max(dot(e, e), 1e-6);
            float t = clamp(dot(wv, e) / ee, 0.0, 1.0);
            float2 diff = wv - e * t;
            d2 = min(d2, dot(diff, diff));
            float2 outN = float2(e.y, -e.x) * rsqrt(ee);
            s = max(s, dot(wv, outN));
        }
        return (s <= 0.0) ? -sqrt(d2) : sqrt(d2);
    } else if (uShapeKind == 2) {
        // Pointy-top hexagon matching WallpaperViews.qml
        float w = uCardSize.x;
        float h = uCardSize.y;
        float2 verts[6] = {
            float2(w * 0.5, 1.0),
            float2(w - 1.0, h * 0.25),
            float2(w - 1.0, h * 0.75),
            float2(w * 0.5, h - 1.0),
            float2(1.0, h * 0.75),
            float2(1.0, h * 0.25)
        };
        float d2 = 1e20;
        float s = -1e20;
        [unroll]
        for (int i = 0; i < 6; ++i) {
            float2 a = verts[i];
            float2 b = verts[(i + 1) % 6];
            float2 e = b - a;
            float2 wv = lp - a;
            float ee = max(dot(e, e), 1e-6);
            float t = clamp(dot(wv, e) / ee, 0.0, 1.0);
            float2 diff = wv - e * t;
            d2 = min(d2, dot(diff, diff));
            float2 outN = float2(e.y, -e.x) * rsqrt(ee);
            s = max(s, dot(wv, outN));
        }
        return (s <= 0.0) ? -sqrt(d2) : sqrt(d2);
    } else {
        return sdConvexPoly(lp, max(3, min(12, uPolyCount)));
    }
}

float2 coverUv(float2 lp, float mediaAspect) {
    float tw = (uRadialRect.z > 1.0) ? uRadialRect.z : uCardSize.x;
    float th = (uRadialRect.w > 1.0) ? uRadialRect.w : uCardSize.y;
    float2 pos = (uRadialRect.z > 1.0) ? (lp + uRadialRect.xy) : lp;
    float boxAspect = tw / max(th, 1.0);
    float ma = max(mediaAspect, 0.05);
    float2 uv = pos / float2(max(tw, 1.0), max(th, 1.0));
    if (ma > boxAspect) {
        // Media wider than card -> crop horizontally (with optional parallaxX)
        float scale = boxAspect / ma;
        float extra = (1.0 - scale) * 0.5;
        float shift = clamp(uParallaxX, -1.0, 1.0) * extra * 0.85;
        uv.x = (uv.x - 0.5) * scale + 0.5 - shift;
    } else {
        // Media taller than card -> crop vertically
        float scale = ma / boxAspect;
        uv.y = (uv.y - 0.5) * scale + 0.5;
    }
    return saturate(uv);
}

float3 nv12ToRgb(float yVal, float2 uvVal, bool bt709, bool fullRange) {
    float y = fullRange ? yVal : ((yVal - 16.0 / 255.0) * (255.0 / 219.0));
    float cb = (uvVal.x - 0.5) * (fullRange ? 1.0 : (255.0 / 224.0));
    float cr = (uvVal.y - 0.5) * (fullRange ? 1.0 : (255.0 / 224.0));
    float3 rgb;
    if (bt709) {
        rgb.r = y + 1.5748 * cr;
        rgb.g = y - 0.187324 * cb - 0.468124 * cr;
        rgb.b = y + 1.8556 * cb;
    } else {
        rgb.r = y + 1.402 * cr;
        rgb.g = y - 0.344136 * cb - 0.714136 * cr;
        rgb.b = y + 1.772 * cb;
    }
    return saturate(rgb);
}

float3 sampleVideo(float2 lp) {
    float2 uv = coverUv(lp, uVidAspect);
    float2 sampleUv = lerp(uVidUvMin, uVidUvMax, uv);
    bool isNv12 = (uVidFlags.x > 0.5);
    bool bt709 = (uVidFlags.y > 0.5);
    bool fullRange = (uVidFlags.z > 0.5);
    float seam = uVidFlags.w;

    float3 curRgb;
    if (isNv12) {
        float y = uVidYTex.Sample(uSamp, sampleUv).r;
        float2 c = uVidUVTex.Sample(uSamp, sampleUv).rg;
        curRgb = nv12ToRgb(y, c, bt709, fullRange);
        if (seam > 0.001) {
            float ly = uLoopYTex.Sample(uSamp, sampleUv).r;
            float2 lc = uLoopUVTex.Sample(uSamp, sampleUv).rg;
            float3 loopRgb = nv12ToRgb(ly, lc, bt709, fullRange);
            curRgb = lerp(curRgb, loopRgb, saturate(seam));
        }
    } else {
        curRgb = uVidYTex.Sample(uSamp, sampleUv).rgb;
        if (seam > 0.001) {
            float3 loopRgb = uLoopYTex.Sample(uSamp, sampleUv).rgb;
            curRgb = lerp(curRgb, loopRgb, saturate(seam));
        }
    }
    return curRgb;
}

float4 main(float4 svPos : SV_POSITION, float2 lp : TEXCOORD0) : SV_TARGET {
    float d = sdShape(lp);
    float aa = max(0.75, fwidth(d));

    if (uShadowParams.x > 0.5) {
        // Soft drop shadow pass
        float shAlpha = (1.0 - smoothstep(-2.0, 14.0, d)) * uShadowParams.y * uOpacity;
        if (shAlpha <= 0.002) discard;
        return float4(0.0, 0.0, 0.0, shAlpha);
    }

    float fillMask = 1.0 - smoothstep(-aa * 0.65, aa * 0.65, d);
    if (fillMask <= 0.002) discard;

    // Base dark card placeholder (#0C101A)
    float3 rgb = float3(12.0 / 255.0, 16.0 / 255.0, 26.0 / 255.0);

    if (uFastAlpha > 0.002 && uFastAspect > 0.01) {
        float2 fuv = coverUv(lp, uFastAspect);
        float3 fcol = uFastTex.Sample(uSamp, fuv).rgb;
        rgb = lerp(rgb, fcol, saturate(uFastAlpha));
    }

    if (uHiAlpha > 0.002 && uHiAspect > 0.01) {
        float2 huv = coverUv(lp, uHiAspect);
        float3 hcol = uHiTex.Sample(uSamp, huv).rgb;
        rgb = lerp(rgb, hcol, saturate(uHiAlpha));
    }

    if (uVidAlpha > 0.002 && uVidAspect > 0.01) {
        float3 vcol = sampleVideo(lp);
        rgb = lerp(rgb, vcol, saturate(uVidAlpha));
    }

    // Peripheral dim overlay
    if (uDimOpacity > 0.001) {
        rgb = lerp(rgb, float3(0.02, 0.03, 0.06), saturate(uDimOpacity));
    }

    // Crisp anti-aliased inner border stroke
    if (uBorderWidth > 0.05 && uBorderColor.a > 0.002) {
        float innerEdge = -uBorderWidth;
        float bMask = smoothstep(innerEdge - aa * 0.75, innerEdge + aa * 0.35, d) * fillMask;
        rgb = lerp(rgb, uBorderColor.rgb, saturate(bMask * uBorderColor.a));
    }

    float outA = saturate(fillMask * uOpacity);
    return float4(rgb * outA, outA);
}
)";

// Row-major 4x4 matrix multiply: out = a * b
void mat4Mul(float out[16], const float a[16], const float b[16]) {
    float r[16];
    for (int row = 0; row < 4; ++row) {
        for (int col = 0; col < 4; ++col) {
            r[row * 4 + col] =
                a[row * 4 + 0] * b[0 * 4 + col] +
                a[row * 4 + 1] * b[1 * 4 + col] +
                a[row * 4 + 2] * b[2 * 4 + col] +
                a[row * 4 + 3] * b[3 * 4 + col];
        }
    }
    std::memcpy(out, r, sizeof(r));
}

void mat4Identity(float m[16]) {
    std::memset(m, 0, sizeof(float) * 16);
    m[0] = m[5] = m[10] = m[15] = 1.0f;
}

void buildCardMvp(float out[16], const CardDrawCmd& cmd, float winW, float winH) {
    // Transform local px [0..w, 0..h] -> centered -> scale -> 3D rotate (Y then X then Z) -> perspective -> screen -> NDC
    float hw = cmd.w * 0.5f;
    float hh = cmd.h * 0.5f;
    float cx = cmd.x + hw;
    float cy = cmd.y + hh;

    float toCenter[16];
    mat4Identity(toCenter);
    toCenter[12] = -hw;
    toCenter[13] = -hh;

    float sc[16];
    mat4Identity(sc);
    sc[0] = cmd.scale;
    sc[5] = cmd.scale;
    sc[10] = 1.0f;

    // Rotation Y (yaw, matching QtQuick Rotation axis(0,1,0))
    float ry[16];
    mat4Identity(ry);
    if (std::fabs(cmd.rotYDeg) > 0.001f) {
        float rad = cmd.rotYDeg * (kPi / 180.0f);
        float c = std::cos(rad);
        float s = std::sin(rad);
        ry[0] = c;  ry[2] = -s;
        ry[8] = s;  ry[10] = c;
    }

    // Rotation X (pitch, matching QtQuick Rotation axis(1,0,0))
    float rx[16];
    mat4Identity(rx);
    if (std::fabs(cmd.rotXDeg) > 0.001f) {
        float rad = cmd.rotXDeg * (kPi / 180.0f);
        float c = std::cos(rad);
        float s = std::sin(rad);
        rx[5] = c;  rx[6] = s;
        rx[9] = -s; rx[10] = c;
    }

    // Rotation Z (roll)
    float rz[16];
    mat4Identity(rz);
    if (std::fabs(cmd.rotZDeg) > 0.001f) {
        float rad = cmd.rotZDeg * (kPi / 180.0f);
        float c = std::cos(rad);
        float s = std::sin(rad);
        rz[0] = c;  rz[1] = s;
        rz[4] = -s; rz[5] = c;
    }

    // Perspective projection matching QtQuick's ~1024px camera focal distance around card center
    float persp[16];
    mat4Identity(persp);
    bool has3d = (std::fabs(cmd.rotXDeg) > 0.001f || std::fabs(cmd.rotYDeg) > 0.001f);
    if (has3d) {
        float focal = 1100.0f;
        // Row-vector mul: w' = 1 + z / focal (z > 0 moves farther away)
        persp[11] = 1.0f / focal;
        persp[10] = 0.0f;
    }

    // Back to screen pixels + convert to NDC [-1..1, 1..-1]
    // After perspective divide, x_ndc = (x_cam + cx) * (2/winW) - 1
    // Note: doing translation to (cx, cy) via homogeneous W preserves local-center perspective!
    float toScreenAndNdc[16];
    mat4Identity(toScreenAndNdc);
    float sx = 2.0f / std::max(1.0f, winW);
    float sy = -2.0f / std::max(1.0f, winH);
    float tx = cx * sx - 1.0f;
    float ty = cy * sy + 1.0f;
    // Multiply (x, y, z, w) where x_s = x + cx*w, y_s = y + cy*w:
    // x_ndc = x*sx + w*(cx*sx - 1)
    // y_ndc = y*sy + w*(cy*sy + 1)
    toScreenAndNdc[0]  = sx;
    toScreenAndNdc[5]  = sy;
    toScreenAndNdc[10] = 0.0f;
    toScreenAndNdc[12] = tx;
    toScreenAndNdc[13] = ty;
    toScreenAndNdc[14] = 0.5f;
    toScreenAndNdc[15] = 1.0f;
    // Also couple persp w contribution into x,y via z row:
    if (has3d) {
        float invF = 1.0f / 1100.0f;
        toScreenAndNdc[8]  = tx * invF;
        toScreenAndNdc[9]  = ty * invF;
        toScreenAndNdc[10] = 0.5f * invF;
        toScreenAndNdc[11] = invF;
    }

    float t1[16], t2[16], t3[16], t4[16];
    mat4Mul(t1, toCenter, sc);
    mat4Mul(t2, t1, ry);
    mat4Mul(t3, t2, rx);
    mat4Mul(t4, t3, rz);
    mat4Mul(out, t4, toScreenAndNdc);
}

} // namespace

GpuRenderer::~GpuRenderer() {
    shutdown();
}

bool GpuRenderer::init(HWND hwnd, int width, int height, float dpr) {
    hwnd_ = hwnd;
    width_ = std::max(1, width);
    height_ = std::max(1, height);
    dpr_ = clampf(dpr, 1.0f, 4.0f);
    deviceLost_ = false;

    if (!createDevice()) return false;
    if (!createSwapChainAndDComp(hwnd)) return false;
    if (!createRenderTargets()) return false;
    if (!compileShaders()) return false;
    return true;
}

void GpuRenderer::shutdown() {
    releaseRenderTargets();
    noDepthState_.Reset();
    noCullRaster_.Reset();
    premulBlendState_.Reset();
    linearClampSampler_.Reset();
    psConstBuf_.Reset();
    vsConstBuf_.Reset();
    cardPS_.Reset();
    cardVS_.Reset();
    dwriteFactory_.Reset();
    d2dContext_.Reset();
    d2dDevice_.Reset();
    d2dFactory_.Reset();
    dcompVisual_.Reset();
    dcompTarget_.Reset();
    dcompDevice_.Reset();
    swapChain_.Reset();
    dxgiFactory_.Reset();
    dxgiDevice_.Reset();
    context_.Reset();
    device_.Reset();
}

bool GpuRenderer::createDevice() {
    UINT flags = D3D11_CREATE_DEVICE_BGRA_SUPPORT | D3D11_CREATE_DEVICE_VIDEO_SUPPORT;
    D3D_FEATURE_LEVEL levels[] = { D3D_FEATURE_LEVEL_11_1, D3D_FEATURE_LEVEL_11_0 };
    D3D_FEATURE_LEVEL actual = D3D_FEATURE_LEVEL_11_0;

    HRESULT hr = D3D11CreateDevice(
        nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, flags,
        levels, ARRAYSIZE(levels), D3D11_SDK_VERSION,
        &device_, &actual, &context_);
    if (SUCCEEDED(hr)) {
        hwVideoSupported_ = true;
    } else {
        flags = D3D11_CREATE_DEVICE_BGRA_SUPPORT;
        hr = D3D11CreateDevice(
            nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, flags,
            levels, ARRAYSIZE(levels), D3D11_SDK_VERSION,
            &device_, &actual, &context_);
        hwVideoSupported_ = false;
    }
    if (FAILED(hr)) {
        // WARP software fallback so picker never fails to launch even in VM/headless RDP
        hr = D3D11CreateDevice(
            nullptr, D3D_DRIVER_TYPE_WARP, nullptr, D3D11_CREATE_DEVICE_BGRA_SUPPORT,
            levels, ARRAYSIZE(levels), D3D11_SDK_VERSION,
            &device_, &actual, &context_);
        hwVideoSupported_ = false;
        if (FAILED(hr)) return false;
    }

    // Mandatory multithread protection because Media Foundation & WIC upload threads touch device/context
    ComPtr<ID3D10Multithread> mt;
    if (SUCCEEDED(device_.As(&mt)) && mt) {
        mt->SetMultithreadProtected(TRUE);
    }

    if (FAILED(device_.As(&dxgiDevice_))) return false;
    ComPtr<IDXGIAdapter> adapter;
    if (FAILED(dxgiDevice_->GetAdapter(&adapter))) return false;
    if (FAILED(adapter->GetParent(IID_PPV_ARGS(&dxgiFactory_)))) return false;

    D2D1_FACTORY_OPTIONS d2dOpts{};
    if (FAILED(D2D1CreateFactory(D2D1_FACTORY_TYPE_MULTI_THREADED, __uuidof(ID2D1Factory1), &d2dOpts, reinterpret_cast<void**>(d2dFactory_.GetAddressOf())))) {
        return false;
    }
    if (FAILED(d2dFactory_->CreateDevice(dxgiDevice_.Get(), &d2dDevice_))) return false;
    if (FAILED(d2dDevice_->CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE, &d2dContext_))) return false;
    d2dContext_->SetUnitMode(D2D1_UNIT_MODE_DIPS);
    d2dContext_->SetDpi(96.0f * dpr_, 96.0f * dpr_);
    d2dContext_->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);

    if (FAILED(DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory), reinterpret_cast<IUnknown**>(dwriteFactory_.GetAddressOf())))) {
        return false;
    }
    return true;
}

bool GpuRenderer::createSwapChainAndDComp(HWND hwnd) {
    DXGI_SWAP_CHAIN_DESC1 scd{};
    scd.Width = static_cast<UINT>(std::max(1, static_cast<int>(std::lround(width_ * dpr_))));
    scd.Height = static_cast<UINT>(std::max(1, static_cast<int>(std::lround(height_ * dpr_))));
    scd.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
    scd.Stereo = FALSE;
    scd.SampleDesc.Count = 1;
    scd.SampleDesc.Quality = 0;
    scd.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
    scd.BufferCount = 2;
    scd.Scaling = DXGI_SCALING_STRETCH;
    scd.SwapEffect = DXGI_SWAP_EFFECT_FLIP_DISCARD;
    scd.AlphaMode = DXGI_ALPHA_MODE_PREMULTIPLIED;
    scd.Flags = 0;

    if (FAILED(dxgiFactory_->CreateSwapChainForComposition(device_.Get(), &scd, nullptr, &swapChain_))) {
        return false;
    }
    if (FAILED(DCompositionCreateDevice(dxgiDevice_.Get(), IID_PPV_ARGS(&dcompDevice_)))) {
        return false;
    }
    if (FAILED(dcompDevice_->CreateTargetForHwnd(hwnd, TRUE, &dcompTarget_))) {
        return false;
    }
    if (FAILED(dcompDevice_->CreateVisual(&dcompVisual_))) {
        return false;
    }
    if (FAILED(dcompVisual_->SetContent(swapChain_.Get()))) return false;
    if (FAILED(dcompTarget_->SetRoot(dcompVisual_.Get()))) return false;
    if (FAILED(dcompDevice_->Commit())) return false;
    return true;
}

bool GpuRenderer::createRenderTargets() {
    ComPtr<ID3D11Texture2D> backBuf;
    if (FAILED(swapChain_->GetBuffer(0, IID_PPV_ARGS(&backBuf)))) return false;
    if (FAILED(device_->CreateRenderTargetView(backBuf.Get(), nullptr, &rtv_))) return false;

    ComPtr<IDXGISurface> surface;
    if (FAILED(backBuf.As(&surface))) return false;

    D2D1_BITMAP_PROPERTIES1 props = D2D1::BitmapProperties1(
        D2D1_BITMAP_OPTIONS_TARGET | D2D1_BITMAP_OPTIONS_CANNOT_DRAW,
        D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED),
        96.0f * dpr_, 96.0f * dpr_);
    if (FAILED(d2dContext_->CreateBitmapFromDxgiSurface(surface.Get(), &props, &d2dTargetBitmap_))) {
        return false;
    }
    d2dContext_->SetDpi(96.0f * dpr_, 96.0f * dpr_);
    d2dContext_->SetTarget(d2dTargetBitmap_.Get());
    return true;
}

void GpuRenderer::releaseRenderTargets() {
    if (d2dContext_) d2dContext_->SetTarget(nullptr);
    d2dTargetBitmap_.Reset();
    if (context_) {
        context_->OMSetRenderTargets(0, nullptr, nullptr);
        context_->Flush();
    }
    rtv_.Reset();
}

bool GpuRenderer::compileShaders() {
    ComPtr<ID3DBlob> vsBlob, psBlob, errBlob;
    UINT cflags = D3DCOMPILE_OPTIMIZATION_LEVEL3;
    if (FAILED(D3DCompile(kCardVSCode, std::strlen(kCardVSCode), "card.vs", nullptr, nullptr, "main", "vs_5_0", cflags, 0, &vsBlob, &errBlob))) {
        return false;
    }
    if (FAILED(D3DCompile(kCardPSCode, std::strlen(kCardPSCode), "card.ps", nullptr, nullptr, "main", "ps_5_0", cflags, 0, &psBlob, &errBlob))) {
        return false;
    }
    if (FAILED(device_->CreateVertexShader(vsBlob->GetBufferPointer(), vsBlob->GetBufferSize(), nullptr, &cardVS_))) return false;
    if (FAILED(device_->CreatePixelShader(psBlob->GetBufferPointer(), psBlob->GetBufferSize(), nullptr, &cardPS_))) return false;

    D3D11_BUFFER_DESC bd{};
    bd.Usage = D3D11_USAGE_DYNAMIC;
    bd.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
    bd.CPUAccessFlags = D3D11_CPU_ACCESS_WRITE;
    bd.ByteWidth = (sizeof(CardVSConst) + 15) & ~15u;
    if (FAILED(device_->CreateBuffer(&bd, nullptr, &vsConstBuf_))) return false;

    bd.ByteWidth = (sizeof(CardPSConst) + 15) & ~15u;
    if (FAILED(device_->CreateBuffer(&bd, nullptr, &psConstBuf_))) return false;

    D3D11_SAMPLER_DESC sd{};
    sd.Filter = D3D11_FILTER_MIN_MAG_MIP_LINEAR;
    sd.AddressU = D3D11_TEXTURE_ADDRESS_CLAMP;
    sd.AddressV = D3D11_TEXTURE_ADDRESS_CLAMP;
    sd.AddressW = D3D11_TEXTURE_ADDRESS_CLAMP;
    sd.MaxLOD = D3D11_FLOAT32_MAX;
    if (FAILED(device_->CreateSamplerState(&sd, &linearClampSampler_))) return false;

    D3D11_BLEND_DESC blend{};
    blend.RenderTarget[0].BlendEnable = TRUE;
    blend.RenderTarget[0].SrcBlend = D3D11_BLEND_ONE;
    blend.RenderTarget[0].DestBlend = D3D11_BLEND_INV_SRC_ALPHA;
    blend.RenderTarget[0].BlendOp = D3D11_BLEND_OP_ADD;
    blend.RenderTarget[0].SrcBlendAlpha = D3D11_BLEND_ONE;
    blend.RenderTarget[0].DestBlendAlpha = D3D11_BLEND_INV_SRC_ALPHA;
    blend.RenderTarget[0].BlendOpAlpha = D3D11_BLEND_OP_ADD;
    blend.RenderTarget[0].RenderTargetWriteMask = D3D11_COLOR_WRITE_ENABLE_ALL;
    if (FAILED(device_->CreateBlendState(&blend, &premulBlendState_))) return false;

    D3D11_RASTERIZER_DESC rd{};
    rd.FillMode = D3D11_FILL_SOLID;
    rd.CullMode = D3D11_CULL_NONE;
    rd.DepthClipEnable = FALSE;
    rd.MultisampleEnable = FALSE;
    if (FAILED(device_->CreateRasterizerState(&rd, &noCullRaster_))) return false;

    D3D11_DEPTH_STENCIL_DESC dsd{};
    dsd.DepthEnable = FALSE;
    dsd.StencilEnable = FALSE;
    if (FAILED(device_->CreateDepthStencilState(&dsd, &noDepthState_))) return false;
    return true;
}

bool GpuRenderer::resize(int width, int height, float dpr) {
    width = std::max(1, width);
    height = std::max(1, height);
    dpr = clampf(dpr, 1.0f, 4.0f);
    int physW = std::max(1, static_cast<int>(std::lround(width * dpr)));
    int physH = std::max(1, static_cast<int>(std::lround(height * dpr)));
    int curPhysW = std::max(1, static_cast<int>(std::lround(width_ * dpr_)));
    int curPhysH = std::max(1, static_cast<int>(std::lround(height_ * dpr_)));
    if (physW == curPhysW && physH == curPhysH && width == width_ && height == height_ && std::fabs(dpr - dpr_) < 0.001f) {
        return true;
    }
    width_ = width;
    height_ = height;
    dpr_ = dpr;
    if (!swapChain_) return false;
    releaseRenderTargets();
    HRESULT hr = swapChain_->ResizeBuffers(2, static_cast<UINT>(physW), static_cast<UINT>(physH), DXGI_FORMAT_B8G8R8A8_UNORM, 0);
    if (hr == DXGI_ERROR_DEVICE_REMOVED || hr == DXGI_ERROR_DEVICE_RESET) {
        deviceLost_ = true;
        return false;
    }
    if (FAILED(hr)) return false;
    if (!createRenderTargets()) return false;
    if (dcompDevice_) dcompDevice_->Commit();
    return true;
}

bool GpuRenderer::handleDeviceLost(HWND hwnd) {
    shutdown();
    return init(hwnd, width_, height_, dpr_);
}

bool GpuRenderer::beginFrame(ColorRGBA clearColor) {
    if (deviceLost_ || !rtv_ || !context_) return false;
    float clear[4] = {
        clearColor.r * clearColor.a,
        clearColor.g * clearColor.a,
        clearColor.b * clearColor.a,
        clearColor.a
    };
    ID3D11RenderTargetView* rtvs[] = { rtv_.Get() };
    context_->OMSetRenderTargets(1, rtvs, nullptr);
    context_->ClearRenderTargetView(rtv_.Get(), clear);

    D3D11_VIEWPORT vp{};
    vp.TopLeftX = 0.0f;
    vp.TopLeftY = 0.0f;
    vp.Width = static_cast<float>(std::max(1, static_cast<int>(std::lround(width_ * dpr_))));
    vp.Height = static_cast<float>(std::max(1, static_cast<int>(std::lround(height_ * dpr_))));
    vp.MinDepth = 0.0f;
    vp.MaxDepth = 1.0f;
    context_->RSSetViewports(1, &vp);
    context_->RSSetState(noCullRaster_.Get());
    context_->OMSetDepthStencilState(noDepthState_.Get(), 0);
    float bf[4] = {0, 0, 0, 0};
    context_->OMSetBlendState(premulBlendState_.Get(), bf, 0xFFFFFFFF);
    context_->IASetInputLayout(nullptr);
    context_->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    context_->VSSetShader(cardVS_.Get(), nullptr, 0);
    context_->PSSetShader(cardPS_.Get(), nullptr, 0);
    ID3D11SamplerState* samps[] = { linearClampSampler_.Get() };
    context_->PSSetSamplers(0, 1, samps);
    return true;
}

void GpuRenderer::drawCard(const CardDrawCmd& cmd, const StillTextureView& fastStill, const StillTextureView& hiStill, const VideoFrameView& video) {
    if (!context_ || cmd.w < 1.0f || cmd.h < 1.0f || cmd.opacity <= 0.002f) return;

    auto issuePass = [&](bool shadowPass) {
        CardDrawCmd passCmd = cmd;
        if (shadowPass) {
            passCmd.y += cmd.shadowOffsetY;
            passCmd.x -= 6.0f;
            passCmd.y -= 6.0f;
            passCmd.w += 12.0f;
            passCmd.h += 12.0f;
            passCmd.cornerRadius += 6.0f;
        }

        D3D11_MAPPED_SUBRESOURCE mapped{};
        if (SUCCEEDED(context_->Map(vsConstBuf_.Get(), 0, D3D11_MAP_WRITE_DISCARD, 0, &mapped))) {
            CardVSConst vc{};
            buildCardMvp(vc.mvp, passCmd, static_cast<float>(width_), static_cast<float>(height_));
            vc.cardSize[0] = passCmd.w;
            vc.cardSize[1] = passCmd.h;
            std::memcpy(mapped.pData, &vc, sizeof(vc));
            context_->Unmap(vsConstBuf_.Get(), 0);
        }

        if (SUCCEEDED(context_->Map(psConstBuf_.Get(), 0, D3D11_MAP_WRITE_DISCARD, 0, &mapped))) {
            CardPSConst pc{};
            pc.cardSize[0] = passCmd.w;
            pc.cardSize[1] = passCmd.h;
            pc.shapeParams[0] = passCmd.cornerRadius;
            pc.shapeParams[1] = passCmd.skewPx;
            pc.shapeKind = static_cast<int>(passCmd.shape);
            pc.polyCount = std::min(12, std::max(0, passCmd.polyCount));
            pc.opacity = passCmd.opacity;
            pc.dimOpacity = passCmd.dimOpacity;
            pc.borderWidth = passCmd.borderWidth;
            pc.parallaxX = passCmd.parallaxX;

            pc.fastAspect = (fastStill.srv && fastStill.height > 0) ? (static_cast<float>(fastStill.width) / static_cast<float>(fastStill.height)) : 0.0f;
            pc.fastAlpha = fastStill.srv ? fastStill.alpha : 0.0f;
            pc.hiAspect = (hiStill.srv && hiStill.height > 0) ? (static_cast<float>(hiStill.width) / static_cast<float>(hiStill.height)) : 0.0f;
            pc.hiAlpha = hiStill.srv ? hiStill.alpha : 0.0f;
            pc.vidAspect = video.ySrv ? video.aspect : 0.0f;
            pc.vidAlpha = video.ySrv ? video.liveAlpha : 0.0f;

            pc.vidUvMin[0] = video.uvMinX;
            pc.vidUvMin[1] = video.uvMinY;
            pc.vidUvMax[0] = video.uvMaxX;
            pc.vidUvMax[1] = video.uvMaxY;
            pc.vidFlags[0] = video.isNv12 ? 1.0f : 0.0f;
            pc.vidFlags[1] = video.bt709 ? 1.0f : 0.0f;
            pc.vidFlags[2] = video.fullRange ? 1.0f : 0.0f;
            pc.vidFlags[3] = (video.loopYSrv != nullptr) ? video.seamBlend : 0.0f;

            pc.borderColor[0] = passCmd.borderColor.r;
            pc.borderColor[1] = passCmd.borderColor.g;
            pc.borderColor[2] = passCmd.borderColor.b;
            pc.borderColor[3] = passCmd.borderColor.a;

            if (passCmd.isRadialFullScreenUv) {
                pc.radialRect[0] = passCmd.x;
                pc.radialRect[1] = passCmd.y;
                pc.radialRect[2] = passCmd.radialWinW;
                pc.radialRect[3] = passCmd.radialWinH;
            }
            pc.shadowParams[0] = shadowPass ? 1.0f : 0.0f;
            pc.shadowParams[1] = passCmd.shadowAlpha;

            for (int i = 0; i < pc.polyCount; ++i) {
                int slot = i >> 1;
                int base = (i & 1) * 2;
                pc.polyVerts[slot][base + 0] = passCmd.polyXY[i * 2 + 0];
                pc.polyVerts[slot][base + 1] = passCmd.polyXY[i * 2 + 1];
            }

            std::memcpy(mapped.pData, &pc, sizeof(pc));
            context_->Unmap(psConstBuf_.Get(), 0);
        }

        ID3D11Buffer* vsbs[] = { vsConstBuf_.Get() };
        ID3D11Buffer* psbs[] = { psConstBuf_.Get() };
        context_->VSSetConstantBuffers(0, 1, vsbs);
        context_->PSSetConstantBuffers(0, 1, psbs);

        ID3D11ShaderResourceView* srvs[6] = {
            shadowPass ? nullptr : fastStill.srv,
            shadowPass ? nullptr : hiStill.srv,
            shadowPass ? nullptr : video.ySrv,
            shadowPass ? nullptr : video.uvSrv,
            shadowPass ? nullptr : video.loopYSrv,
            shadowPass ? nullptr : video.loopUvSrv
        };
        context_->PSSetShaderResources(0, 6, srvs);
        context_->Draw(6, 0);
    };

    if (cmd.hasShadow) {
        issuePass(true);
    }
    issuePass(false);

    // Unbind SRVs so video worker never contends on bound resources
    ID3D11ShaderResourceView* nulls[6] = {};
    context_->PSSetShaderResources(0, 6, nulls);
}

ID2D1DeviceContext* GpuRenderer::begin2D() {
    if (!d2dContext_ || !d2dTargetBitmap_) return nullptr;
    d2dContext_->BeginDraw();
    d2dContext_->SetTransform(D2D1::Matrix3x2F::Identity());
    d2dDrawing_ = true;
    return d2dContext_.Get();
}

void GpuRenderer::end2D() {
    if (!d2dDrawing_ || !d2dContext_) return;
    d2dDrawing_ = false;
    HRESULT hr = d2dContext_->EndDraw();
    if (hr == D2DERR_RECREATE_TARGET) {
        deviceLost_ = true;
    }
}

bool GpuRenderer::endFrame(bool vsync) {
    if (d2dDrawing_) end2D();
    if (!swapChain_) return false;
    HRESULT hr = swapChain_->Present(vsync ? 1 : 0, 0);
    if (hr == DXGI_ERROR_DEVICE_REMOVED || hr == DXGI_ERROR_DEVICE_RESET) {
        deviceLost_ = true;
        return false;
    }
    return SUCCEEDED(hr);
}
