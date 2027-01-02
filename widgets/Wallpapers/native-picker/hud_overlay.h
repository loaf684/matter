#pragma once

#include <d2d1_3.h>
#include <dwrite_3.h>
#include <wrl/client.h>

#include <string>
#include <vector>

#include "layouts.h"
#include "model.h"

struct HudAction {
    enum class Type {
        None,
        Consumed,
        ToggleFavorite,
        CycleMonitor,
        ToggleMonitorLock,
        ToggleDrawer,
        CloseDrawer,
        SetMonitor,
        ApplyPreset,
        DeletePreset,
        SavePreset,
        SetViewMode,
        SetSlicePreset,
        SetSliceSkew,
        SetHexRadius,
        ToggleHexArc,
        ToggleRoundCorners,
        ToggleSource,
        CtxApply,
        CtxToggleFavorite,
        CtxOpenManager,
        CtxOpenFolder,
        CloseContextMenu
    };
    Type type = Type::None;
    int intVal = 0;
    std::string strVal;
};

class HudOverlay {
public:
    bool init(ID2D1DeviceContext* d2d, IDWriteFactory* dwrite, const std::string& fontFamily);
    void shutdown();

    void openContextMenu(int itemIdx, float mx, float my, float winW, float winH);
    void closeContextMenu() { ctxOpen_ = false; }
    bool isContextMenuOpen() const { return ctxOpen_; }
    int contextMenuItemIndex() const { return ctxItemIdx_; }

    void setDrawerOpen(bool open);
    bool isDrawerOpen() const { return drawerOpen_; }
    bool isPresetInputFocused() const { return drawerOpen_ && presetInputFocused_; }
    void handleCharInput(wchar_t ch);
    void handleKeyDown(WPARAM vk, HudAction& outAction);

    HudAction onPointerMove(float mx, float my);
    HudAction onMouseDown(const PickerSnapshot& snap, const LayoutFrameOutput& layout, float mx, float my, bool rightButton, float winW, float winH);
    void onMouseUp();
    bool onMouseWheel(float mx, float my, float delta, float winW, float winH);
    bool isDraggingSlider() const { return draggingSkew_ || draggingHex_; }

    void render(
        ID2D1DeviceContext* d2d,
        const PickerSnapshot& snap,
        const LayoutFrameOutput& layout,
        float winW,
        float winH,
        float reveal);

private:
    struct HitRegion {
        D2D1_RECT_F rect;
        HudAction action;
        bool isSliderSkew = false;
        bool isSliderHex = false;
        bool isPresetInput = false;
    };

    void ensureFormats(const std::string& fontFamily);
    D2D1_COLOR_F toD2D(ColorRGBA c, float mulAlpha = 1.0f) const;
    void drawPillText(
        ID2D1DeviceContext* d2d,
        IDWriteTextFormat* fmt,
        const std::wstring& text,
        float x, float y, float h, float padX, float radius,
        ColorRGBA bg, ColorRGBA border, float borderW, ColorRGBA fg,
        float& outW);
    void drawFixedPillText(
        ID2D1DeviceContext* d2d,
        IDWriteTextFormat* fmt,
        const std::wstring& text,
        D2D1_RECT_F rect,
        float radius,
        ColorRGBA bg, ColorRGBA border, float borderW, ColorRGBA fg);
    void drawLockIcon(
        ID2D1DeviceContext* d2d,
        float cx, float cy,
        bool locked,
        ColorRGBA fg);
    float measureTextWidth(IDWriteTextFormat* fmt, const std::wstring& text, float maxW = 600.0f);

    IDWriteFactory* dwrite_ = nullptr;
    Microsoft::WRL::ComPtr<ID2D1SolidColorBrush> brush_;
    Microsoft::WRL::ComPtr<IDWriteTextFormat> fmtTitle_;
    Microsoft::WRL::ComPtr<IDWriteTextFormat> fmtSmall_;
    Microsoft::WRL::ComPtr<IDWriteTextFormat> fmtMicro_;
    Microsoft::WRL::ComPtr<IDWriteTextFormat> fmtMicroBold_;
    Microsoft::WRL::ComPtr<IDWriteTextFormat> fmtHubNum_;
    Microsoft::WRL::ComPtr<IDWriteTextFormat> fmtHubLabel_;
    std::string activeFont_;

    bool ctxOpen_ = false;
    int ctxItemIdx_ = -1;
    float ctxX_ = 0.0f;
    float ctxY_ = 0.0f;

    bool drawerOpen_ = false;
    float drawerScrollY_ = 0.0f;
    float drawerContentH_ = 0.0f;
    bool presetInputFocused_ = false;
    std::string presetInputText_;

    float mouseX_ = -1000.0f;
    float mouseY_ = -1000.0f;
    bool draggingSkew_ = false;
    bool draggingHex_ = false;
    D2D1_RECT_F activeSliderRect_{};
    D2D1_RECT_F drawerRect_{};
    D2D1_RECT_F bottomBarRect_{};

    std::vector<HitRegion> hitRegions_;
};
