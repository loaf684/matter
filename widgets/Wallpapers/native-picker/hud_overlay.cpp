#include "hud_overlay.h"

#include <algorithm>
#include <cmath>
#include <cstdio>

using Microsoft::WRL::ComPtr;

namespace {

bool ptInRect(float x, float y, const D2D1_RECT_F& r) {
    return x >= r.left && x <= r.right && y >= r.top && y <= r.bottom;
}

std::string radialSourceLabelOf(const PickerSnapshot& snap) {
    const auto& ds = snap.desktopSources;
    if (ds.empty() || ds.size() >= 5) return "ALL WALLPAPERS";
    if (ds.size() == 1) {
        const auto& id = ds[0];
        if (id == "we") return "INSTALLED WE";
        if (id == "favorites") return "FAVORITES";
        if (id == "gallery") return "GALLERY";
        if (id == "wallhaven") return "WALLHAVEN";
        if (id == "we_workshop") return "WE TRENDING";
        return id;
    }
    if (ds.size() == 2) {
        auto sh = [](const std::string& id) -> std::string {
            if (id == "we") return "WE";
            if (id == "favorites") return "FAV";
            if (id == "gallery") return "GAL";
            if (id == "wallhaven") return "WH";
            if (id == "we_workshop") return "TREND";
            return id;
        };
        return sh(ds[0]) + " · " + sh(ds[1]);
    }
    return std::to_string(ds.size()) + " SOURCES";
}

} // namespace

bool HudOverlay::init(ID2D1DeviceContext* d2d, IDWriteFactory* dwrite, const std::string& fontFamily) {
    shutdown();
    dwrite_ = dwrite;
    if (!d2d || !dwrite) return false;
    if (FAILED(d2d->CreateSolidColorBrush(D2D1::ColorF(1, 1, 1, 1), &brush_))) return false;
    ensureFormats(fontFamily.empty() ? "Google Sans Flex" : fontFamily);
    return true;
}

void HudOverlay::shutdown() {
    brush_.Reset();
    fmtTitle_.Reset();
    fmtSmall_.Reset();
    fmtMicro_.Reset();
    fmtMicroBold_.Reset();
    fmtHubNum_.Reset();
    fmtHubLabel_.Reset();
    activeFont_.clear();
    hitRegions_.clear();
    dwrite_ = nullptr;
}

void HudOverlay::ensureFormats(const std::string& fontFamily) {
    if (!dwrite_ || fontFamily == activeFont_) return;
    activeFont_ = fontFamily;
    std::wstring wfam = utf8ToWide(fontFamily);
    if (wfam.empty()) wfam = L"Segoe UI";

    auto makeFmt = [&](float size, DWRITE_FONT_WEIGHT weight, ComPtr<IDWriteTextFormat>& out,
                       DWRITE_TEXT_ALIGNMENT hAlign = DWRITE_TEXT_ALIGNMENT_LEADING) {
        out.Reset();
        dwrite_->CreateTextFormat(wfam.c_str(), nullptr, weight, DWRITE_FONT_STYLE_NORMAL,
            DWRITE_FONT_STRETCH_NORMAL, size, L"en-us", &out);
        if (out) {
            out->SetTextAlignment(hAlign);
            out->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
            out->SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP);
            ComPtr<IDWriteInlineObject> trim;
            DWRITE_TRIMMING tr{};
            tr.granularity = DWRITE_TRIMMING_GRANULARITY_CHARACTER;
            if (SUCCEEDED(dwrite_->CreateEllipsisTrimmingSign(out.Get(), &trim))) {
                out->SetTrimming(&tr, trim.Get());
            }
        }
    };

    makeFmt(14.5f, DWRITE_FONT_WEIGHT_SEMI_BOLD, fmtTitle_);
    makeFmt(13.0f, DWRITE_FONT_WEIGHT_MEDIUM, fmtSmall_);
    makeFmt(11.5f, DWRITE_FONT_WEIGHT_MEDIUM, fmtMicro_);
    makeFmt(10.0f, DWRITE_FONT_WEIGHT_BOLD, fmtMicroBold_);
    makeFmt(20.0f, DWRITE_FONT_WEIGHT_EXTRA_BOLD, fmtHubNum_, DWRITE_TEXT_ALIGNMENT_CENTER);
    makeFmt(8.5f,  DWRITE_FONT_WEIGHT_BOLD, fmtHubLabel_, DWRITE_TEXT_ALIGNMENT_CENTER);
}

D2D1_COLOR_F HudOverlay::toD2D(ColorRGBA c, float mulAlpha) const {
    return D2D1::ColorF(c.r, c.g, c.b, clamp01(c.a * mulAlpha));
}

float HudOverlay::measureTextWidth(IDWriteTextFormat* fmt, const std::wstring& text, float maxW) {
    if (!dwrite_ || !fmt || text.empty()) return 0.0f;
    ComPtr<IDWriteTextLayout> lay;
    if (FAILED(dwrite_->CreateTextLayout(text.c_str(), static_cast<UINT32>(text.size()), fmt, maxW, 40.0f, &lay))) {
        return static_cast<float>(text.size()) * 7.0f;
    }
    DWRITE_TEXT_METRICS m{};
    lay->GetMetrics(&m);
    return std::ceil(m.widthIncludingTrailingWhitespace);
}

void HudOverlay::drawPillText(
    ID2D1DeviceContext* d2d,
    IDWriteTextFormat* fmt,
    const std::wstring& text,
    float x, float y, float h, float padX, float radius,
    ColorRGBA bg, ColorRGBA border, float borderW, ColorRGBA fg,
    float& outW) {
    float tw = measureTextWidth(fmt, text, 340.0f);
    outW = tw + padX * 2.0f;
    D2D1_ROUNDED_RECT rr = D2D1::RoundedRect(D2D1::RectF(x, y, x + outW, y + h), radius, radius);
    brush_->SetColor(toD2D(bg));
    d2d->FillRoundedRectangle(rr, brush_.Get());
    if (borderW > 0.05f && border.a > 0.004f) {
        brush_->SetColor(toD2D(border));
        d2d->DrawRoundedRectangle(rr, brush_.Get(), borderW);
    }
    if (fmt && !text.empty()) {
        brush_->SetColor(toD2D(fg));
        d2d->DrawTextW(text.c_str(), static_cast<UINT32>(text.size()), fmt,
            D2D1::RectF(x + padX, y, x + outW - padX, y + h), brush_.Get(), D2D1_DRAW_TEXT_OPTIONS_CLIP);
    }
}

void HudOverlay::drawFixedPillText(
    ID2D1DeviceContext* d2d,
    IDWriteTextFormat* fmt,
    const std::wstring& text,
    D2D1_RECT_F rect,
    float radius,
    ColorRGBA bg, ColorRGBA border, float borderW, ColorRGBA fg) {
    D2D1_ROUNDED_RECT rr = D2D1::RoundedRect(rect, radius, radius);
    brush_->SetColor(toD2D(bg));
    d2d->FillRoundedRectangle(rr, brush_.Get());
    if (borderW > 0.05f && border.a > 0.004f) {
        brush_->SetColor(toD2D(border));
        d2d->DrawRoundedRectangle(rr, brush_.Get(), borderW);
    }
    if (fmt && !text.empty()) {
        float w = std::max(1.0f, rect.right - rect.left);
        float tw = measureTextWidth(fmt, text, std::max(1.0f, w - 8.0f));
        float padL = std::max(4.0f, (w - tw) * 0.5f);
        brush_->SetColor(toD2D(fg));
        d2d->DrawTextW(text.c_str(), static_cast<UINT32>(text.size()), fmt,
            D2D1::RectF(rect.left + padL, rect.top, rect.right - 4.0f, rect.bottom),
            brush_.Get(), D2D1_DRAW_TEXT_OPTIONS_CLIP);
    }
}

void HudOverlay::drawLockIcon(
    ID2D1DeviceContext* d2d,
    float cx, float cy,
    bool locked,
    ColorRGBA fg) {
    brush_->SetColor(toD2D(fg));
    float shX0 = cx - 2.6f, shX1 = cx + 2.6f;
    float shTop = cy - 5.2f;
    float shBot = cy - 1.0f;
    d2d->DrawLine(D2D1::Point2F(shX0, shBot), D2D1::Point2F(shX0, shTop + 1.8f), brush_.Get(), 1.35f);
    d2d->DrawLine(D2D1::Point2F(shX0, shTop + 1.8f), D2D1::Point2F(cx - 1.0f, shTop), brush_.Get(), 1.35f);
    d2d->DrawLine(D2D1::Point2F(cx - 1.0f, shTop), D2D1::Point2F(cx + 1.0f, shTop), brush_.Get(), 1.35f);
    d2d->DrawLine(D2D1::Point2F(cx + 1.0f, shTop), D2D1::Point2F(shX1, shTop + 1.8f), brush_.Get(), 1.35f);
    if (locked) {
        d2d->DrawLine(D2D1::Point2F(shX1, shTop + 1.8f), D2D1::Point2F(shX1, shBot), brush_.Get(), 1.35f);
    }
    D2D1_ROUNDED_RECT body = D2D1::RoundedRect(
        D2D1::RectF(cx - 4.2f, cy - 1.0f, cx + 4.2f, cy + 5.0f), 1.6f, 1.6f);
    if (locked) {
        d2d->FillRoundedRectangle(body, brush_.Get());
    } else {
        d2d->DrawRoundedRectangle(body, brush_.Get(), 1.35f);
    }
}

void HudOverlay::openContextMenu(int itemIdx, float mx, float my, float winW, float winH) {
    ctxOpen_ = true;
    ctxItemIdx_ = itemIdx;
    float estW = 196.0f;
    float estH = 140.0f;
    ctxX_ = clampf(mx, 12.0f, std::max(12.0f, winW - estW - 12.0f));
    ctxY_ = clampf(my, 12.0f, std::max(12.0f, winH - estH - 12.0f));
}

void HudOverlay::setDrawerOpen(bool open) {
    drawerOpen_ = open;
    if (!open) {
        presetInputFocused_ = false;
        draggingSkew_ = false;
        draggingHex_ = false;
    }
}

void HudOverlay::handleCharInput(wchar_t ch) {
    if (!drawerOpen_ || !presetInputFocused_) return;
    if (ch == L'\b') {
        // Erase one full UTF-8 codepoint from end
        while (!presetInputText_.empty()) {
            unsigned char b = static_cast<unsigned char>(presetInputText_.back());
            presetInputText_.pop_back();
            if ((b & 0xC0) != 0x80) break;
        }
    } else if (ch >= 32 && presetInputText_.size() < 60) {
        std::wstring w(1, ch);
        presetInputText_ += wideToUtf8(w);
    }
}

void HudOverlay::handleKeyDown(WPARAM vk, HudAction& outAction) {
    if (!drawerOpen_ || !presetInputFocused_) return;
    if (vk == VK_RETURN) {
        if (!presetInputText_.empty()) {
            outAction.type = HudAction::Type::SavePreset;
            outAction.strVal = presetInputText_;
            presetInputText_.clear();
        }
        presetInputFocused_ = false;
    } else if (vk == VK_ESCAPE) {
        presetInputFocused_ = false;
    }
}

HudAction HudOverlay::onPointerMove(float mx, float my) {
    mouseX_ = mx;
    mouseY_ = my;
    if (draggingSkew_) {
        float t = clamp01((mx - activeSliderRect_.left) / std::max(1.0f, activeSliderRect_.right - activeSliderRect_.left));
        int v = 8 + static_cast<int>(std::lround(t * 12.0f)) * 4;
        return {HudAction::Type::SetSliceSkew, std::clamp(v, 8, 56), ""};
    }
    if (draggingHex_) {
        float t = clamp01((mx - activeSliderRect_.left) / std::max(1.0f, activeSliderRect_.right - activeSliderRect_.left));
        int v = 76 + static_cast<int>(std::lround(t * 18.5f)) * 4;
        return {HudAction::Type::SetHexRadius, std::clamp(v, 76, 150), ""};
    }
    return {HudAction::Type::None, 0, ""};
}

void HudOverlay::onMouseUp() {
    draggingSkew_ = false;
    draggingHex_ = false;
}

bool HudOverlay::onMouseWheel(float mx, float my, float delta, float winW, float winH) {
    (void)winW;
    (void)winH;
    if (drawerOpen_ && ptInRect(mx, my, drawerRect_)) {
        float viewH = std::max(1.0f, (drawerRect_.bottom - drawerRect_.top) - 56.0f);
        float maxScroll = std::max(0.0f, drawerContentH_ - viewH);
        drawerScrollY_ = clampf(drawerScrollY_ - delta * 0.45f, 0.0f, maxScroll);
        return true;
    }
    return false;
}

HudAction HudOverlay::onMouseDown(const PickerSnapshot& snap, const LayoutFrameOutput& layout, float mx, float my, bool rightButton, float winW, float winH) {
    (void)layout;
    (void)winW;
    (void)winH;
    mouseX_ = mx;
    mouseY_ = my;

    // Context menu steals clicks when open
    if (ctxOpen_) {
        for (int i = static_cast<int>(hitRegions_.size()) - 1; i >= 0; --i) {
            const auto& hr = hitRegions_[i];
            if (hr.action.type == HudAction::Type::CtxApply
                || hr.action.type == HudAction::Type::CtxToggleFavorite
                || hr.action.type == HudAction::Type::CtxOpenManager
                || hr.action.type == HudAction::Type::CtxOpenFolder) {
                if (ptInRect(mx, my, hr.rect)) {
                    ctxOpen_ = false;
                    return hr.action;
                }
            }
        }
        ctxOpen_ = false;
        return {HudAction::Type::CloseContextMenu, 0, ""};
    }

    // Walk hit regions top-to-bottom (reverse draw order)
    presetInputFocused_ = false;
    for (int i = static_cast<int>(hitRegions_.size()) - 1; i >= 0; --i) {
        const auto& hr = hitRegions_[i];
        if (!ptInRect(mx, my, hr.rect)) continue;

        if (hr.isPresetInput) {
            presetInputFocused_ = true;
            return {HudAction::Type::Consumed, 0, ""};
        }
        if (hr.isSliderSkew) {
            draggingSkew_ = true;
            activeSliderRect_ = hr.rect;
            float t = clamp01((mx - hr.rect.left) / std::max(1.0f, hr.rect.right - hr.rect.left));
            int v = 8 + static_cast<int>(std::lround(t * 12.0f)) * 4;
            return {HudAction::Type::SetSliceSkew, std::clamp(v, 8, 56), ""};
        }
        if (hr.isSliderHex) {
            draggingHex_ = true;
            activeSliderRect_ = hr.rect;
            float t = clamp01((mx - hr.rect.left) / std::max(1.0f, hr.rect.right - hr.rect.left));
            int v = 76 + static_cast<int>(std::lround(t * 18.5f)) * 4;
            return {HudAction::Type::SetHexRadius, std::clamp(v, 76, 150), ""};
        }
        if (hr.action.type == HudAction::Type::CycleMonitor && rightButton) {
            int lockTarget = (snap.pickerTargetMonitor >= 0) ? snap.pickerTargetMonitor : 0;
            return {HudAction::Type::ToggleMonitorLock, lockTarget, ""};
        }
        if (hr.action.type == HudAction::Type::SavePreset) {
            std::string nm = presetInputText_;
            if (nm.empty()) nm = snap.viewMode + " " + snap.slicePreset;
            presetInputText_.clear();
            presetInputFocused_ = false;
            return {HudAction::Type::SavePreset, 0, nm};
        }
        return hr.action;
    }

    if (drawerOpen_ && ptInRect(mx, my, drawerRect_)) {
        return {HudAction::Type::Consumed, 0, ""};
    }
    if (ptInRect(mx, my, bottomBarRect_)) {
        return {HudAction::Type::Consumed, 0, ""};
    }
    return {HudAction::Type::None, 0, ""};
}

void HudOverlay::render(
    ID2D1DeviceContext* d2d,
    const PickerSnapshot& snap,
    const LayoutFrameOutput& layout,
    float winW,
    float winH,
    float reveal) {
    if (!d2d || !brush_ || reveal <= 0.005f) return;
    ensureFormats(snap.fontFamily);
    hitRegions_.clear();
    bottomBarRect_ = {};
    drawerRect_ = {};

    ColorRGBA acc = snap.accentColor;
    ColorRGBA onAcc = snap.textOnAccent;
    ColorRGBA glassBg{9.0f / 255.0f, 12.0f / 255.0f, 20.0f / 255.0f, 0.86f * reveal};
    ColorRGBA white{1.0f, 1.0f, 1.0f, reveal};
    ColorRGBA borderSoft{1.0f, 1.0f, 1.0f, 0.16f * reveal};

    // 1. Focused card badges (type badge, pulsing LIVE dot, Active chip)
    for (const auto& c : layout.cards) {
        if (!c.isFocused || c.badgeAlpha <= 0.02f || c.itemIndex < 0 || c.itemIndex >= static_cast<int>(snap.items.size()))
            continue;
        if (snap.viewMode == "radial" || snap.viewMode == "hex" || snap.viewMode == "wall" || snap.viewMode == "mosaic")
            continue;

        const auto& it = snap.items[c.itemIndex];
        float ba = c.badgeAlpha * reveal;
        float sw = c.w * c.scale;
        float sh = c.h * c.scale;
        float sx = c.x + (c.w - sw) * 0.5f;
        float sy = c.y + (c.h - sh) * 0.5f;
        float padL = (c.shape == CardDrawCmd::ShapeKind::Parallelogram ? (c.skewPx * c.scale) : 0.0f) + 12.0f;

        if (!it.badge.empty()) {
            float bw = 0.0f;
            drawPillText(d2d, fmtMicro_.Get(), utf8ToWide(it.badge),
                sx + padL, sy + 12.0f, 22.0f, 7.0f, 7.0f,
                {9.0f / 255.0f, 11.0f / 255.0f, 18.0f / 255.0f, 0.82f * ba},
                {1, 1, 1, 0.16f * ba}, 1.0f, {1, 1, 1, ba}, bw);
        }

        if (it.isLive) {
            std::wstring lt = L"LIVE";
            float tw = measureTextWidth(fmtMicro_.Get(), lt, 120.0f);
            float pillW = tw + 26.0f;
            float px = sx + sw - pillW - 14.0f;
            float py = sy + 12.0f;
            D2D1_ROUNDED_RECT rr = D2D1::RoundedRect(D2D1::RectF(px, py, px + pillW, py + 22.0f), 11.0f, 11.0f);
            brush_->SetColor(toD2D({9.0f / 255.0f, 11.0f / 255.0f, 18.0f / 255.0f, 0.82f * ba}));
            d2d->FillRoundedRectangle(rr, brush_.Get());
            brush_->SetColor(toD2D(acc, 0.65f * ba));
            d2d->DrawRoundedRectangle(rr, brush_.Get(), 1.0f);
            brush_->SetColor(toD2D(acc, ba));
            d2d->FillEllipse(D2D1::Ellipse(D2D1::Point2F(px + 10.0f, py + 11.0f), 3.0f, 3.0f), brush_.Get());
            brush_->SetColor(toD2D({1, 1, 1, ba}));
            d2d->DrawTextW(lt.c_str(), static_cast<UINT32>(lt.size()), fmtMicro_.Get(),
                D2D1::RectF(px + 17.0f, py, px + pillW - 6.0f, py + 22.0f), brush_.Get());
        }

        if (it.isCurrent) {
            float aw = 0.0f;
            drawPillText(d2d, fmtMicro_.Get(), L"✓ Active",
                sx + 14.0f, sy + sh - 36.0f, 24.0f, 8.0f, 7.0f,
                acc.withAlpha(ba), {0, 0, 0, 0}, 0.0f, onAcc.withAlpha(ba), aw);
        }
    }

    // 2. Radial mode LIVE pill + right-edge circular counter hub
    if (layout.isRadial && !snap.items.empty()) {
        int safeIdx = std::clamp(snap.selectedIndex, 0, static_cast<int>(snap.items.size()) - 1);
        if (snap.items[safeIdx].isLive) {
            float lw = 0.0f;
            drawPillText(d2d, fmtMicro_.Get(), L"●  LIVE WALLPAPER",
                28.0f, winH * 0.5f - 12.0f, 24.0f, 10.0f, 12.0f,
                {9.0f / 255.0f, 11.0f / 255.0f, 18.0f / 255.0f, 0.80f * reveal},
                acc.withAlpha(0.65f * reveal), 1.0f, white, lw);
        }

        float hx = layout.radialHubX, hy = layout.radialHubY, hr = layout.radialHubRadius;
        D2D1_ELLIPSE ell = D2D1::Ellipse(D2D1::Point2F(hx, hy), hr, hr);
        brush_->SetColor(toD2D({10.0f / 255.0f, 14.0f / 255.0f, 22.0f / 255.0f, reveal}));
        d2d->FillEllipse(ell, brush_.Get());
        brush_->SetColor(toD2D({1, 1, 1, 0.20f * reveal}));
        d2d->DrawEllipse(ell, brush_.Get(), 1.5f);

        // Progress arc along left semicircle (90°..270°)
        float sweepDeg = std::max(8.0f, layout.radialProgressNorm * 180.0f);
        float arcR = hr - 2.5f;
        int segs = std::max(6, static_cast<int>(sweepDeg / 6.0f));
        brush_->SetColor(toD2D(acc, reveal));
        for (int s = 0; s < segs; ++s) {
            float a0 = (90.0f + (sweepDeg * s) / segs) * (3.14159265f / 180.0f);
            float a1 = (90.0f + (sweepDeg * (s + 1)) / segs) * (3.14159265f / 180.0f);
            d2d->DrawLine(
                D2D1::Point2F(hx + std::cos(a0) * arcR, hy + std::sin(a0) * arcR),
                D2D1::Point2F(hx + std::cos(a1) * arcR, hy + std::sin(a1) * arcR),
                brush_.Get(), 2.5f);
        }

        wchar_t numBuf[16];
        std::swprintf(numBuf, 16, L"%02d", safeIdx + 1);
        float textLeft = hx - hr + 8.0f;
        float textRight = winW - 4.0f;
        brush_->SetColor(toD2D(white));
        d2d->DrawTextW(numBuf, static_cast<UINT32>(wcslen(numBuf)), fmtHubNum_.Get(),
            D2D1::RectF(textLeft, hy - 26.0f, textRight, hy - 2.0f), brush_.Get());

        std::wstring srcW = utf8ToWide(radialSourceLabelOf(snap));
        brush_->SetColor(toD2D({1, 1, 1, 0.68f * reveal}));
        d2d->DrawTextW(srcW.c_str(), static_cast<UINT32>(srcW.size()), fmtHubLabel_.Get(),
            D2D1::RectF(textLeft, hy - 2.0f, textRight, hy + 11.0f), brush_.Get(), D2D1_DRAW_TEXT_OPTIONS_CLIP);

        std::wstring totW = L"/ " + std::to_wstring(snap.items.size());
        brush_->SetColor(toD2D({1, 1, 1, 0.56f * reveal}));
        d2d->DrawTextW(totW.c_str(), static_cast<UINT32>(totW.size()), fmtHubLabel_.Get(),
            D2D1::RectF(textLeft, hy + 11.0f, textRight, hy + 24.0f), brush_.Get());
    }

    // 4. Bottom Floating HUD Pill
    if (!snap.items.empty()) {
        int safeIdx = std::clamp(snap.selectedIndex, 0, static_cast<int>(snap.items.size()) - 1);
        const auto& sel = snap.items[safeIdx];

        std::wstring titleW = utf8ToWide(sel.title);
        std::string kindTag = (sel.kind == "we") ? "Wallpaper Engine"
            : (sel.kind == "we_workshop") ? "WE Trending 7d"
            : (sel.kind == "wallhaven") ? "Wallhaven Hot"
            : "Gallery";
        std::wstring metaW = utf8ToWide(kindTag + "  ·  " + std::to_string(safeIdx + 1) + " / " + std::to_string(snap.items.size()));

        int monCount = std::max(1, snap.screenCount);
        bool monLocked = (snap.pickerTargetMonitor >= 0) ? snap.isMonitorLocked(snap.pickerTargetMonitor) : snap.allMonitorsLocked();
        std::wstring monW;
        if (snap.pickerTargetMonitor < 0) {
            monW = (monCount > 1) ? (L"All (" + std::to_wstring(monCount) + L")") : L"Display 1";
        } else {
            monW = L"Display " + std::to_wstring(snap.pickerTargetMonitor + 1);
        }
        std::wstring layW = L"Layout";

        float titleWpx = std::min(300.0f, measureTextWidth(fmtSmall_.Get(), titleW, 300.0f));
        float metaWpx = measureTextWidth(fmtMicro_.Get(), metaW, 240.0f);
        float favW = 26.0f;
        float monIconPad = monLocked ? 14.0f : 0.0f;
        float monPillW = measureTextWidth(fmtMicro_.Get(), monW, 140.0f) + monIconPad + 16.0f;
        float layPillW = measureTextWidth(fmtMicro_.Get(), layW, 100.0f) + 18.0f;

        float rowW = titleWpx + 10.0f + metaWpx + 10.0f + favW + 10.0f + monPillW + 10.0f + layPillW;
        float barW = std::min(winW - 48.0f, rowW + 24.0f);
        float barH = 40.0f;
        float barX = std::round((winW - barW) * 0.5f);
        float barY = std::min(winH - barH - 22.0f, layout.stripBottomY + 18.0f);
        bottomBarRect_ = D2D1::RectF(barX, barY, barX + barW, barY + barH);

        D2D1_ROUNDED_RECT barRR = D2D1::RoundedRect(bottomBarRect_, 20.0f, 20.0f);
        brush_->SetColor(toD2D({9.0f / 255.0f, 12.0f / 255.0f, 20.0f / 255.0f, 0.86f * reveal}));
        d2d->FillRoundedRectangle(barRR, brush_.Get());
        brush_->SetColor(toD2D(borderSoft));
        d2d->DrawRoundedRectangle(barRR, brush_.Get(), 1.0f);

        float cx = barX + 12.0f;
        brush_->SetColor(toD2D(white));
        d2d->DrawTextW(titleW.c_str(), static_cast<UINT32>(titleW.size()), fmtSmall_.Get(),
            D2D1::RectF(cx, barY, cx + titleWpx, barY + barH), brush_.Get(), D2D1_DRAW_TEXT_OPTIONS_CLIP);
        cx += titleWpx + 10.0f;

        brush_->SetColor(toD2D({1, 1, 1, 0.62f * reveal}));
        d2d->DrawTextW(metaW.c_str(), static_cast<UINT32>(metaW.size()), fmtMicro_.Get(),
            D2D1::RectF(cx, barY, cx + metaWpx, barY + barH), brush_.Get());
        cx += metaWpx + 10.0f;

        // Favorite star chip
        {
            D2D1_RECT_F fr = D2D1::RectF(cx, barY + 7.0f, cx + favW, barY + 33.0f);
            bool hov = ptInRect(mouseX_, mouseY_, fr);
            D2D1_ROUNDED_RECT frr = D2D1::RoundedRect(fr, 13.0f, 13.0f);
            brush_->SetColor(toD2D({1, 1, 1, (hov ? 0.18f : 0.08f) * reveal}));
            d2d->FillRoundedRectangle(frr, brush_.Get());
            ColorRGBA fCol = sel.isFavorite ? ColorRGBA{0.984f, 0.749f, 0.141f, 0.8f * reveal} : ColorRGBA{1, 1, 1, 0.14f * reveal};
            brush_->SetColor(toD2D(fCol));
            d2d->DrawRoundedRectangle(frr, brush_.Get(), 1.0f);

            std::wstring star = sel.isFavorite ? L"★" : L"☆";
            brush_->SetColor(toD2D(sel.isFavorite ? ColorRGBA{0.984f, 0.749f, 0.141f, reveal} : ColorRGBA{1, 1, 1, 0.88f * reveal}));
            d2d->DrawTextW(star.c_str(), 1, fmtSmall_.Get(), D2D1::RectF(fr.left + 6.5f, fr.top - 1.0f, fr.right, fr.bottom), brush_.Get());
            hitRegions_.push_back({fr, {HudAction::Type::ToggleFavorite, safeIdx, sel.id}});
            cx += favW + 10.0f;
        }

        // Target monitor chip
        {
            D2D1_RECT_F mr = D2D1::RectF(cx, barY + 7.0f, cx + monPillW, barY + 33.0f);
            bool hov = ptInRect(mouseX_, mouseY_, mr);
            ColorRGBA mBg = monLocked ? ColorRGBA{0.96f, 0.62f, 0.04f, 0.24f * reveal}
                : (snap.pickerTargetMonitor >= 0 ? acc.withAlpha(0.24f * reveal)
                    : ColorRGBA{1, 1, 1, (hov ? 0.16f : 0.08f) * reveal});
            ColorRGBA mBd = monLocked ? ColorRGBA{0.96f, 0.62f, 0.04f, 0.65f * reveal}
                : (snap.pickerTargetMonitor >= 0 ? acc.withAlpha(0.60f * reveal) : ColorRGBA{1, 1, 1, 0.14f * reveal});
            ColorRGBA mFg = monLocked ? ColorRGBA{0.99f, 0.90f, 0.54f, reveal} : white;
            D2D1_ROUNDED_RECT mrr = D2D1::RoundedRect(mr, 13.0f, 13.0f);
            brush_->SetColor(toD2D(mBg));
            d2d->FillRoundedRectangle(mrr, brush_.Get());
            brush_->SetColor(toD2D(mBd));
            d2d->DrawRoundedRectangle(mrr, brush_.Get(), 1.0f);
            if (monLocked) {
                drawLockIcon(d2d, mr.left + 12.5f, (mr.top + mr.bottom) * 0.5f, true, {0.984f, 0.749f, 0.141f, reveal});
            }
            brush_->SetColor(toD2D(mFg));
            d2d->DrawTextW(monW.c_str(), static_cast<UINT32>(monW.size()), fmtMicro_.Get(),
                D2D1::RectF(mr.left + 8.0f + monIconPad, mr.top, mr.right - 6.0f, mr.bottom),
                brush_.Get(), D2D1_DRAW_TEXT_OPTIONS_CLIP);
            hitRegions_.push_back({mr, {HudAction::Type::CycleMonitor, 0, ""}});
            cx += monPillW + 10.0f;
        }

        // Layout drawer pill
        {
            D2D1_RECT_F lr = D2D1::RectF(cx, barY + 7.0f, cx + layPillW, barY + 33.0f);
            bool hov = ptInRect(mouseX_, mouseY_, lr);
            ColorRGBA lBg = drawerOpen_ ? acc.withAlpha(reveal) : ColorRGBA{1, 1, 1, (hov ? 0.16f : 0.08f) * reveal};
            ColorRGBA lBd = drawerOpen_ ? ColorRGBA{0, 0, 0, 0} : ColorRGBA{1, 1, 1, 0.14f * reveal};
            ColorRGBA lFg = drawerOpen_ ? onAcc.withAlpha(reveal) : white;
            float dummyW = 0.0f;
            drawPillText(d2d, fmtMicro_.Get(), layW, lr.left, lr.top, 26.0f, 9.0f, 13.0f, lBg, lBd, drawerOpen_ ? 0.0f : 1.0f, lFg, dummyW);
            hitRegions_.push_back({lr, {HudAction::Type::ToggleDrawer, 0, ""}});
        }
    }

    // 5. Empty State Pill
    if (snap.items.empty()) {
        float ew = 280.0f, eh = 64.0f;
        D2D1_RECT_F er = D2D1::RectF((winW - ew) * 0.5f, (winH - eh) * 0.5f, (winW + ew) * 0.5f, (winH + eh) * 0.5f);
        D2D1_ROUNDED_RECT err = D2D1::RoundedRect(er, 14.0f, 14.0f);
        brush_->SetColor(toD2D(glassBg));
        d2d->FillRoundedRectangle(err, brush_.Get());
        brush_->SetColor(toD2D(borderSoft));
        d2d->DrawRoundedRectangle(err, brush_.Get(), 1.0f);
        std::wstring msg = snap.loading ? L"Loading wallpapers…" : L"No wallpapers found";
        float tw = measureTextWidth(fmtSmall_.Get(), msg, ew - 20.0f);
        brush_->SetColor(toD2D(white));
        d2d->DrawTextW(msg.c_str(), static_cast<UINT32>(msg.size()), fmtSmall_.Get(),
            D2D1::RectF(er.left + (ew - tw) * 0.5f, er.top, er.right, er.bottom), brush_.Get());
    }

    // 6. Top Status Toast
    if (!snap.toast.empty()) {
        std::wstring tws = utf8ToWide(snap.toast);
        float tw = measureTextWidth(fmtMicro_.Get(), tws, winW - 80.0f);
        float pw = tw + 24.0f;
        float px = std::round((winW - pw) * 0.5f);
        float dummyW = 0.0f;
        drawPillText(d2d, fmtMicro_.Get(), tws, px, 20.0f, 30.0f, 12.0f, 15.0f,
            {9.0f / 255.0f, 12.0f / 255.0f, 20.0f / 255.0f, 0.88f * reveal},
            acc.withAlpha(0.55f * reveal), 1.0f, acc.withAlpha(reveal), dummyW);
    }

    // 7. Preview Layout Drawer (L key / Layout pill)
    if (drawerOpen_) {
        static const std::pair<const char*, const wchar_t*> kModes[] = {
            {"slices", L"Slices"}, {"depth", L"Depth"}, {"hand", L"Card Hand"},
            {"sandy", L"Sandy"}, {"collection", L"Collection"}, {"orbit", L"Orbit"},
            {"hex", L"Hex"}, {"wall", L"Wall"}, {"carousel", L"Carousel"},
            {"radial", L"Radial"}, {"mosaic", L"Mosaic"}, {"coverflow", L"Coverflow"}
        };
        static const std::pair<const char*, const wchar_t*> kSrcs[] = {
            {"we", L"Installed WE"}, {"favorites", L"Favorites"}, {"gallery", L"Gallery"},
            {"wallhaven", L"Wallhaven"}, {"we_workshop", L"Workshop"}
        };

        float dw = clampf(winW * 0.25f, 304.0f, 356.0f);
        float contentW = dw - 28.0f;
        const auto& vm = snap.viewMode;
        bool hasGeom = (vm == "slices" || vm == "carousel" || vm == "hex" || vm == "depth"
            || vm == "hand" || vm == "sandy" || vm == "collection" || vm == "orbit");
        int nMons = std::max(1, snap.screenCount);

        std::vector<const LayoutPreset*> userPresets;
        for (const auto& p : snap.layoutPresets) {
            if (!p.builtin) userPresets.push_back(&p);
        }

        auto measureFlowHeight = [&](const std::vector<std::wstring>& labels) -> float {
            if (labels.empty()) return 0.0f;
            float fx = 0.0f, rows = 1.0f;
            for (const auto& lb : labels) {
                float cw = measureTextWidth(fmtMicro_.Get(), lb, contentW - 16.0f) + 14.0f;
                if (fx + cw > contentW && fx > 0.0f) {
                    fx = 0.0f;
                    rows += 1.0f;
                }
                fx += cw + 5.0f;
            }
            return (rows - 1.0f) * 30.0f + 25.0f;
        };

        // Pre-measure exact drawer content height so the panel hugs its content cleanly on Frame 1
        float estH = 0.0f;
        {
            std::vector<std::wstring> modeLabels;
            for (const auto& m : kModes) modeLabels.emplace_back(m.second);
            estH += 20.0f + measureFlowHeight(modeLabels) + 12.0f;

            if (hasGeom) {
                estH += 10.0f + 20.0f;
                if (vm == "slices" || vm == "carousel") estH += 32.0f;
                if (vm == "slices") estH += 30.0f;
                if (vm == "hex") estH += 30.0f + 32.0f;
                if (vm == "carousel" || vm == "depth" || vm == "hand" || vm == "sandy" || vm == "collection" || vm == "orbit") estH += 32.0f;
                estH += 6.0f;
            }

            std::vector<std::wstring> srcLabels;
            for (const auto& s : kSrcs) srcLabels.emplace_back(s.second);
            estH += 10.0f + 20.0f + measureFlowHeight(srcLabels) + 12.0f;

            estH += 10.0f + 20.0f;
            if (nMons <= 1) {
                estH += 32.0f;
            } else {
                estH += 30.0f + static_cast<float>(nMons) * 30.0f;
            }
            estH += 8.0f;

            estH += 10.0f + 20.0f;
            if (!userPresets.empty()) {
                std::vector<std::wstring> pLabels;
                for (const auto* p : userPresets) {
                    pLabels.push_back(utf8ToWide(p->name));
                    pLabels.push_back(L"×");
                }
                estH += measureFlowHeight(pLabels) + 10.0f;
            }
            estH += 34.0f;
        }

        float maxDrawerH = std::max(240.0f, winH - 104.0f);
        float dh = clampf(estH + 64.0f, 220.0f, maxDrawerH);
        float dx = winW - dw - 18.0f;
        float anchorBottom = (bottomBarRect_.top > 0.0f) ? (bottomBarRect_.top - 14.0f) : (winH - 76.0f);
        float dy = clampf(anchorBottom - dh, 24.0f, std::max(24.0f, winH - dh - 76.0f));
        drawerRect_ = D2D1::RectF(dx, dy, dx + dw, dy + dh);

        D2D1_ROUNDED_RECT drr = D2D1::RoundedRect(drawerRect_, 16.0f, 16.0f);
        brush_->SetColor(toD2D({9.0f / 255.0f, 12.0f / 255.0f, 20.0f / 255.0f, 0.94f * reveal}));
        d2d->FillRoundedRectangle(drr, brush_.Get());
        brush_->SetColor(toD2D({1, 1, 1, 0.18f * reveal}));
        d2d->DrawRoundedRectangle(drr, brush_.Get(), 1.0f);

        // Header
        brush_->SetColor(toD2D(white));
        std::wstring hdr = L"Preview Layout";
        d2d->DrawTextW(hdr.c_str(), static_cast<UINT32>(hdr.size()), fmtTitle_.Get(),
            D2D1::RectF(dx + 14.0f, dy + 10.0f, dx + dw - 44.0f, dy + 38.0f), brush_.Get());

        D2D1_RECT_F clsR = D2D1::RectF(dx + dw - 38.0f, dy + 12.0f, dx + dw - 14.0f, dy + 36.0f);
        bool clsHov = ptInRect(mouseX_, mouseY_, clsR);
        drawFixedPillText(d2d, fmtTitle_.Get(), L"×", clsR, 12.0f,
            {1, 1, 1, (clsHov ? 0.18f : 0.08f) * reveal}, {0, 0, 0, 0}, 0.0f, white);
        hitRegions_.push_back({clsR, {HudAction::Type::CloseDrawer, 0, ""}});

        brush_->SetColor(toD2D({1, 1, 1, 0.12f * reveal}));
        d2d->DrawLine(D2D1::Point2F(dx + 14.0f, dy + 44.0f), D2D1::Point2F(dx + dw - 14.0f, dy + 44.0f), brush_.Get(), 1.0f);

        // Clipped scrollable body
        D2D1_RECT_F clipR = D2D1::RectF(dx + 10.0f, dy + 48.0f, dx + dw - 10.0f, dy + dh - 10.0f);
        d2d->PushAxisAlignedClip(clipR, D2D1_ANTIALIAS_MODE_PER_PRIMITIVE);

        float x0 = dx + 14.0f;
        float y = dy + 54.0f - drawerScrollY_;
        float yStart = y;

        auto drawDivider = [&]() {
            brush_->SetColor(toD2D({1, 1, 1, 0.09f * reveal}));
            d2d->DrawLine(D2D1::Point2F(x0, y), D2D1::Point2F(x0 + contentW, y), brush_.Get(), 1.0f);
            y += 10.0f;
        };

        auto sectionHeader = [&](const std::wstring& s) {
            brush_->SetColor(toD2D({1, 1, 1, 0.55f * reveal}));
            d2d->DrawTextW(s.c_str(), static_cast<UINT32>(s.size()), fmtMicroBold_.Get(),
                D2D1::RectF(x0, y, x0 + contentW, y + 16.0f), brush_.Get());
            y += 20.0f;
        };

        auto flowChip = [&](float& fx, float& fy, const std::wstring& label, bool active, bool accentBorder, HudAction act) {
            float tw = measureTextWidth(fmtMicro_.Get(), label, contentW - 16.0f);
            float cw = tw + 14.0f;
            if (fx + cw > x0 + contentW && fx > x0) {
                fx = x0;
                fy += 30.0f;
            }
            D2D1_RECT_F r = D2D1::RectF(fx, fy, fx + cw, fy + 25.0f);
            bool hov = ptInRect(mouseX_, mouseY_, r);
            ColorRGBA bg = active ? acc.withAlpha(reveal)
                : (hov ? acc.withAlpha(0.24f * reveal) : ColorRGBA{1, 1, 1, 0.08f * reveal});
            ColorRGBA bd = active ? ColorRGBA{0, 0, 0, 0}
                : (accentBorder ? acc.withAlpha(0.50f * reveal) : ColorRGBA{1, 1, 1, 0.14f * reveal});
            ColorRGBA fg = active ? onAcc.withAlpha(reveal) : white;
            float dummyW = 0.0f;
            drawPillText(d2d, fmtMicro_.Get(), label, r.left, r.top, 25.0f, 7.0f, 7.0f, bg, bd, active ? 0.0f : 1.0f, fg, dummyW);
            if (r.bottom > clipR.top && r.top < clipR.bottom) {
                hitRegions_.push_back({r, act});
            }
            fx += cw + 5.0f;
        };

        // 1. View Style (single canonical list of all 12 styles — zero duplicates)
        sectionHeader(L"VIEW STYLE");
        {
            float fx = x0, fy = y;
            for (const auto& m : kModes) {
                flowChip(fx, fy, m.second, snap.viewMode == m.first, false, {HudAction::Type::SetViewMode, 0, m.first});
            }
            y = fy + 25.0f + 12.0f;
        }

        // 2. Contextual Style Options
        if (hasGeom) {
            drawDivider();
            sectionHeader(L"STYLE OPTIONS");
            if (vm == "slices" || vm == "carousel") {
                brush_->SetColor(toD2D({1, 1, 1, 0.82f * reveal}));
                d2d->DrawTextW(L"Size", 4, fmtMicro_.Get(), D2D1::RectF(x0, y, x0 + 50.0f, y + 24.0f), brush_.Get());
                float fx = x0 + contentW - 5 * 38.0f + 4.0f;
                static const char* kPresets[] = {"XS", "S", "M", "L", "XL"};
                for (const char* p : kPresets) {
                    bool on = (snap.slicePreset == p);
                    D2D1_RECT_F r = D2D1::RectF(fx, y, fx + 34.0f, y + 24.0f);
                    bool hov = ptInRect(mouseX_, mouseY_, r);
                    drawFixedPillText(d2d, fmtMicro_.Get(), utf8ToWide(p), r, 6.0f,
                        on ? acc.withAlpha(reveal) : ColorRGBA{1, 1, 1, (hov ? 0.16f : 0.08f) * reveal},
                        {0, 0, 0, 0}, 0.0f, on ? onAcc.withAlpha(reveal) : white);
                    if (r.bottom > clipR.top && r.top < clipR.bottom) {
                        hitRegions_.push_back({r, {HudAction::Type::SetSlicePreset, 0, p}});
                    }
                    fx += 38.0f;
                }
                y += 32.0f;
            }
            if (vm == "slices") {
                brush_->SetColor(toD2D({1, 1, 1, 0.82f * reveal}));
                d2d->DrawTextW(L"Skew", 4, fmtMicro_.Get(), D2D1::RectF(x0, y, x0 + 42.0f, y + 22.0f), brush_.Get());
                D2D1_RECT_F sr = D2D1::RectF(x0 + 46.0f, y + 4.0f, x0 + contentW - 40.0f, y + 18.0f);
                float t = clamp01(static_cast<float>(snap.sliceSkew - 8) / 48.0f);
                float midY = (sr.top + sr.bottom) * 0.5f;
                brush_->SetColor(toD2D({1, 1, 1, 0.16f * reveal}));
                d2d->FillRoundedRectangle(D2D1::RoundedRect(D2D1::RectF(sr.left, midY - 2.0f, sr.right, midY + 2.0f), 2.0f, 2.0f), brush_.Get());
                float kx = sr.left + t * (sr.right - sr.left);
                brush_->SetColor(toD2D(acc, reveal));
                d2d->FillRoundedRectangle(D2D1::RoundedRect(D2D1::RectF(sr.left, midY - 2.0f, kx, midY + 2.0f), 2.0f, 2.0f), brush_.Get());
                d2d->FillEllipse(D2D1::Ellipse(D2D1::Point2F(kx, midY), 6.0f, 6.0f), brush_.Get());
                std::wstring valW = std::to_wstring(snap.sliceSkew) + L"px";
                brush_->SetColor(toD2D(white));
                d2d->DrawTextW(valW.c_str(), static_cast<UINT32>(valW.size()), fmtMicro_.Get(),
                    D2D1::RectF(sr.right + 6.0f, y, x0 + contentW, y + 22.0f), brush_.Get());
                if (sr.bottom > clipR.top && sr.top < clipR.bottom) {
                    hitRegions_.push_back({D2D1::RectF(sr.left - 4.0f, y, sr.right + 4.0f, y + 22.0f), {HudAction::Type::SetSliceSkew, snap.sliceSkew, ""}, true, false, false});
                }
                y += 30.0f;
            }
            if (vm == "hex") {
                brush_->SetColor(toD2D({1, 1, 1, 0.82f * reveal}));
                d2d->DrawTextW(L"Radius", 6, fmtMicro_.Get(), D2D1::RectF(x0, y, x0 + 48.0f, y + 22.0f), brush_.Get());
                D2D1_RECT_F sr = D2D1::RectF(x0 + 52.0f, y + 4.0f, x0 + contentW - 44.0f, y + 18.0f);
                float t = clamp01(static_cast<float>(snap.hexRadius - 76) / 74.0f);
                float midY = (sr.top + sr.bottom) * 0.5f;
                brush_->SetColor(toD2D({1, 1, 1, 0.16f * reveal}));
                d2d->FillRoundedRectangle(D2D1::RoundedRect(D2D1::RectF(sr.left, midY - 2.0f, sr.right, midY + 2.0f), 2.0f, 2.0f), brush_.Get());
                float kx = sr.left + t * (sr.right - sr.left);
                brush_->SetColor(toD2D(acc, reveal));
                d2d->FillRoundedRectangle(D2D1::RoundedRect(D2D1::RectF(sr.left, midY - 2.0f, kx, midY + 2.0f), 2.0f, 2.0f), brush_.Get());
                d2d->FillEllipse(D2D1::Ellipse(D2D1::Point2F(kx, midY), 6.0f, 6.0f), brush_.Get());
                std::wstring valW = std::to_wstring(snap.hexRadius) + L"px";
                brush_->SetColor(toD2D(white));
                d2d->DrawTextW(valW.c_str(), static_cast<UINT32>(valW.size()), fmtMicro_.Get(),
                    D2D1::RectF(sr.right + 6.0f, y, x0 + contentW, y + 22.0f), brush_.Get());
                if (sr.bottom > clipR.top && sr.top < clipR.bottom) {
                    hitRegions_.push_back({D2D1::RectF(sr.left - 4.0f, y, sr.right + 4.0f, y + 22.0f), {HudAction::Type::SetHexRadius, snap.hexRadius, ""}, false, true, false});
                }
                y += 30.0f;

                brush_->SetColor(toD2D({1, 1, 1, 0.82f * reveal}));
                d2d->DrawTextW(L"Curved Arc", 10, fmtMicro_.Get(), D2D1::RectF(x0, y, x0 + contentW - 56.0f, y + 24.0f), brush_.Get());
                D2D1_RECT_F tr = D2D1::RectF(x0 + contentW - 46.0f, y, x0 + contentW, y + 24.0f);
                drawFixedPillText(d2d, fmtMicro_.Get(), snap.hexArc ? L"On" : L"Off", tr, 12.0f,
                    snap.hexArc ? acc.withAlpha(reveal) : ColorRGBA{1, 1, 1, 0.14f * reveal}, {0, 0, 0, 0}, 0.0f,
                    snap.hexArc ? onAcc.withAlpha(reveal) : white);
                if (tr.bottom > clipR.top && tr.top < clipR.bottom) {
                    hitRegions_.push_back({tr, {HudAction::Type::ToggleHexArc, 0, ""}});
                }
                y += 32.0f;
            }
            if (vm == "carousel" || vm == "depth" || vm == "hand" || vm == "sandy" || vm == "collection" || vm == "orbit") {
                brush_->SetColor(toD2D({1, 1, 1, 0.82f * reveal}));
                d2d->DrawTextW(L"Rounded Corners", 15, fmtMicro_.Get(), D2D1::RectF(x0, y, x0 + contentW - 56.0f, y + 24.0f), brush_.Get());
                D2D1_RECT_F tr = D2D1::RectF(x0 + contentW - 46.0f, y, x0 + contentW, y + 24.0f);
                drawFixedPillText(d2d, fmtMicro_.Get(), snap.sliceRoundCorners ? L"On" : L"Off", tr, 12.0f,
                    snap.sliceRoundCorners ? acc.withAlpha(reveal) : ColorRGBA{1, 1, 1, 0.14f * reveal}, {0, 0, 0, 0}, 0.0f,
                    snap.sliceRoundCorners ? onAcc.withAlpha(reveal) : white);
                if (tr.bottom > clipR.top && tr.top < clipR.bottom) {
                    hitRegions_.push_back({tr, {HudAction::Type::ToggleRoundCorners, 0, ""}});
                }
                y += 32.0f;
            }
            y += 6.0f;
        }

        // 3. Sources Quick Toggles
        drawDivider();
        sectionHeader(L"SOURCES");
        {
            float fx = x0, fy = y;
            for (const auto& s : kSrcs) {
                bool on = snap.hasSource(s.first);
                flowChip(fx, fy, s.second, on, on, {HudAction::Type::ToggleSource, 0, s.first});
            }
            y = fy + 25.0f + 12.0f;
        }

        // 4. Target Display & Lock (clean single-display vs multi-display rows, crisp vector padlock)
        drawDivider();
        sectionHeader(nMons <= 1 ? L"DISPLAY" : L"TARGET DISPLAY");
        {
            auto drawLockPill = [&](D2D1_RECT_F lr, bool lk, int monIdx) {
                bool hov = ptInRect(mouseX_, mouseY_, lr);
                ColorRGBA bg = lk ? ColorRGBA{0.96f, 0.62f, 0.04f, 0.26f * reveal}
                    : ColorRGBA{1, 1, 1, (hov ? 0.16f : 0.08f) * reveal};
                ColorRGBA bd = lk ? ColorRGBA{0.96f, 0.62f, 0.04f, 0.68f * reveal}
                    : ColorRGBA{1, 1, 1, 0.14f * reveal};
                ColorRGBA fg = lk ? ColorRGBA{0.99f, 0.90f, 0.54f, reveal} : ColorRGBA{1, 1, 1, 0.80f * reveal};
                D2D1_ROUNDED_RECT lrr = D2D1::RoundedRect(lr, 7.0f, 7.0f);
                brush_->SetColor(toD2D(bg));
                d2d->FillRoundedRectangle(lrr, brush_.Get());
                brush_->SetColor(toD2D(bd));
                d2d->DrawRoundedRectangle(lrr, brush_.Get(), 1.0f);
                drawLockIcon(d2d, lr.left + 12.0f, (lr.top + lr.bottom) * 0.5f, lk,
                    lk ? ColorRGBA{0.984f, 0.749f, 0.141f, reveal} : ColorRGBA{1, 1, 1, 0.68f * reveal});
                std::wstring lt = lk ? L"Locked" : L"Lock";
                brush_->SetColor(toD2D(fg));
                d2d->DrawTextW(lt.c_str(), static_cast<UINT32>(lt.size()), fmtMicro_.Get(),
                    D2D1::RectF(lr.left + 21.0f, lr.top, lr.right - 6.0f, lr.bottom), brush_.Get(), D2D1_DRAW_TEXT_OPTIONS_CLIP);
                if (lr.bottom > clipR.top && lr.top < clipR.bottom) {
                    hitRegions_.push_back({lr, {HudAction::Type::ToggleMonitorLock, monIdx, ""}});
                }
            };

            if (nMons <= 1) {
                bool lk = snap.isMonitorLocked(0);
                brush_->SetColor(toD2D({1, 1, 1, 0.84f * reveal}));
                d2d->DrawTextW(L"Display 1", 9, fmtMicro_.Get(), D2D1::RectF(x0, y, x0 + contentW - 84.0f, y + 25.0f), brush_.Get());
                D2D1_RECT_F lr = D2D1::RectF(x0 + contentW - 76.0f, y, x0 + contentW, y + 25.0f);
                drawLockPill(lr, lk, 0);
                y += 32.0f;
            } else {
                float fx = x0, fy = y;
                flowChip(fx, fy, L"All Unlocked", snap.pickerTargetMonitor < 0, false, {HudAction::Type::SetMonitor, -1, ""});
                y = fy + 30.0f;
                for (int i = 0; i < nMons; ++i) {
                    bool on = (snap.pickerTargetMonitor == i);
                    bool lk = snap.isMonitorLocked(i);
                    D2D1_RECT_F dr = D2D1::RectF(x0, y, x0 + contentW - 82.0f, y + 25.0f);
                    bool dHov = ptInRect(mouseX_, mouseY_, dr);
                    drawFixedPillText(d2d, fmtMicro_.Get(), L"Display " + std::to_wstring(i + 1), dr, 7.0f,
                        on ? acc.withAlpha(reveal) : ColorRGBA{1, 1, 1, (dHov ? 0.16f : 0.08f) * reveal},
                        on ? ColorRGBA{0, 0, 0, 0} : ColorRGBA{1, 1, 1, 0.14f * reveal}, on ? 0.0f : 1.0f,
                        on ? onAcc.withAlpha(reveal) : white);
                    if (dr.bottom > clipR.top && dr.top < clipR.bottom) {
                        hitRegions_.push_back({dr, {HudAction::Type::SetMonitor, i, ""}});
                    }
                    D2D1_RECT_F lr = D2D1::RectF(x0 + contentW - 76.0f, y, x0 + contentW, y + 25.0f);
                    drawLockPill(lr, lk, i);
                    y += 30.0f;
                }
            }
            y += 8.0f;
        }

        // 5. Saved Custom Presets (user-saved only — zero built-in style duplicates)
        drawDivider();
        sectionHeader(L"SAVED PRESETS");
        {
            if (!userPresets.empty()) {
                float fx = x0, fy = y;
                for (const auto* p : userPresets) {
                    bool matches = (p->viewMode == snap.viewMode
                        && p->slicePreset == snap.slicePreset
                        && p->sliceSkew == snap.sliceSkew
                        && p->sliceRoundCorners == snap.sliceRoundCorners
                        && p->hexRadius == snap.hexRadius
                        && p->hexArc == snap.hexArc);
                    std::wstring nm = utf8ToWide(p->name);
                    flowChip(fx, fy, nm, matches, true, {HudAction::Type::ApplyPreset, 0, p->id});
                    flowChip(fx, fy, L"×", false, false, {HudAction::Type::DeletePreset, 0, p->id});
                }
                y = fy + 25.0f + 10.0f;
            }

            float saveW = 54.0f;
            D2D1_RECT_F inR = D2D1::RectF(x0, y, x0 + contentW - saveW - 6.0f, y + 28.0f);
            D2D1_ROUNDED_RECT inRR = D2D1::RoundedRect(inR, 7.0f, 7.0f);
            brush_->SetColor(toD2D({1, 1, 1, 0.08f * reveal}));
            d2d->FillRoundedRectangle(inRR, brush_.Get());
            brush_->SetColor(toD2D(presetInputFocused_ ? acc.withAlpha(reveal) : ColorRGBA{1, 1, 1, 0.15f * reveal}));
            d2d->DrawRoundedRectangle(inRR, brush_.Get(), 1.0f);
            std::wstring inTxt = presetInputText_.empty()
                ? (presetInputFocused_ ? L"|" : L"Save current settings…")
                : (utf8ToWide(presetInputText_) + (presetInputFocused_ ? L"|" : L""));
            brush_->SetColor(toD2D((presetInputText_.empty() && !presetInputFocused_) ? ColorRGBA{1, 1, 1, 0.42f * reveal} : white));
            d2d->DrawTextW(inTxt.c_str(), static_cast<UINT32>(inTxt.size()), fmtMicro_.Get(),
                D2D1::RectF(inR.left + 8.0f, inR.top, inR.right - 8.0f, inR.bottom), brush_.Get(), D2D1_DRAW_TEXT_OPTIONS_CLIP);
            if (inR.bottom > clipR.top && inR.top < clipR.bottom) {
                HitRegion hr{inR, {HudAction::Type::Consumed, 0, ""}, false, false, true};
                hitRegions_.push_back(hr);
            }

            D2D1_RECT_F svR = D2D1::RectF(inR.right + 6.0f, y, x0 + contentW, y + 28.0f);
            drawFixedPillText(d2d, fmtMicro_.Get(), L"Save", svR, 7.0f,
                acc.withAlpha(reveal), {0, 0, 0, 0}, 0.0f, onAcc.withAlpha(reveal));
            if (svR.bottom > clipR.top && svR.top < clipR.bottom) {
                hitRegions_.push_back({svR, {HudAction::Type::SavePreset, 0, ""}});
            }
            y += 34.0f;
        }

        drawerContentH_ = (y - yStart) + 12.0f;
        float viewH = std::max(1.0f, (drawerRect_.bottom - drawerRect_.top) - 56.0f);
        drawerScrollY_ = clampf(drawerScrollY_, 0.0f, std::max(0.0f, drawerContentH_ - viewH));
        d2d->PopAxisAlignedClip();
    }

    // 8. Right-click Context Menu (always top-most)
    if (ctxOpen_ && ctxItemIdx_ >= 0 && ctxItemIdx_ < static_cast<int>(snap.items.size())) {
        const auto& it = snap.items[ctxItemIdx_];
        bool hasDir = !it.openDir.empty();
        int rows = hasDir ? 4 : 3;
        float mw = 196.0f;
        float mh = rows * 32.0f + 12.0f;
        D2D1_RECT_F mr = D2D1::RectF(ctxX_, ctxY_, ctxX_ + mw, ctxY_ + mh);
        D2D1_ROUNDED_RECT mrr = D2D1::RoundedRect(mr, 12.0f, 12.0f);
        brush_->SetColor(toD2D({9.0f / 255.0f, 12.0f / 255.0f, 20.0f / 255.0f, 0.95f * reveal}));
        d2d->FillRoundedRectangle(mrr, brush_.Get());
        brush_->SetColor(toD2D({1, 1, 1, 0.16f * reveal}));
        d2d->DrawRoundedRectangle(mrr, brush_.Get(), 1.0f);

        float ry = ctxY_ + 6.0f;
        auto drawCtxRow = [&](const std::wstring& label, ColorRGBA fg, HudAction act) {
            D2D1_RECT_F rr = D2D1::RectF(ctxX_ + 6.0f, ry, ctxX_ + mw - 6.0f, ry + 30.0f);
            if (ptInRect(mouseX_, mouseY_, rr)) {
                brush_->SetColor(toD2D({1, 1, 1, 0.14f * reveal}));
                d2d->FillRoundedRectangle(D2D1::RoundedRect(rr, 7.0f, 7.0f), brush_.Get());
            }
            brush_->SetColor(toD2D(fg));
            d2d->DrawTextW(label.c_str(), static_cast<UINT32>(label.size()), fmtMicro_.Get(),
                D2D1::RectF(rr.left + 10.0f, rr.top, rr.right - 8.0f, rr.bottom), brush_.Get());
            hitRegions_.push_back({rr, act});
            ry += 32.0f;
        };

        drawCtxRow(L"Apply Wallpaper", white, {HudAction::Type::CtxApply, ctxItemIdx_, it.id});
        drawCtxRow(it.isFavorite ? L"Remove Favorite" : L"Add to Favorites",
            it.isFavorite ? ColorRGBA{0.984f, 0.749f, 0.141f, reveal} : white,
            {HudAction::Type::CtxToggleFavorite, ctxItemIdx_, it.id});
        drawCtxRow(L"Open in Manager", white, {HudAction::Type::CtxOpenManager, ctxItemIdx_, it.id});
        if (hasDir) {
            drawCtxRow(L"Open Folder", white, {HudAction::Type::CtxOpenFolder, ctxItemIdx_, it.openDir});
        }
    }
}
