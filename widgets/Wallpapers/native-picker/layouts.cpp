#include "layouts.h"

#include <algorithm>
#include <cmath>

namespace {

constexpr float kPi = 3.14159265358979323846f;

struct Vec2 { float x; float y; };

float hashUnit(int n, float salt) {
    float v = std::sin(static_cast<float>(n + 1) * 127.1f + salt * 311.7f) * 43758.5453f;
    return v - std::floor(v);
}

std::vector<Vec2> clipHalfPlane(const std::vector<Vec2>& poly, float nx, float ny, float c) {
    std::vector<Vec2> out;
    size_t len = poly.size();
    if (len < 3) return out;
    out.reserve(len + 1);
    for (size_t i = 0; i < len; ++i) {
        Vec2 a = poly[i];
        Vec2 b = poly[(i + 1) % len];
        float da = a.x * nx + a.y * ny - c;
        float db = b.x * nx + b.y * ny - c;
        if (da >= 0.0f) out.push_back(a);
        if ((da >= 0.0f) != (db >= 0.0f)) {
            float denom = da - db;
            float t = (std::fabs(denom) > 1e-6f) ? (da / denom) : 0.5f;
            out.push_back({a.x + t * (b.x - a.x), a.y + t * (b.y - a.y)});
        }
    }
    return out;
}

struct SliceDims { float h; float heroW; float sliverW; };

SliceDims getSlicePreset(const std::string& preset) {
    if (preset == "XS") return {240.0f, 426.0f, 50.0f};
    if (preset == "S")  return {310.0f, 552.0f, 60.0f};
    if (preset == "L")  return {490.0f, 870.0f, 80.0f};
    if (preset == "XL") return {560.0f, 996.0f, 88.0f};
    return {420.0f, 746.0f, 68.0f};
}

int wrapMod(int a, int n) {
    if (n <= 0) return -1;
    return ((a % n) + n) % n;
}

float depthOffsetFn(float n, float falloff = 0.24f) {
    float a = std::fabs(n);
    if (a < 1e-5f) return 0.0f;
    float sgn = (n < 0.0f) ? -1.0f : 1.0f;
    return sgn * std::log(1.0f + falloff * a) / falloff;
}

} // namespace

int LayoutEngine::gridColsFor(const PickerSnapshot& snap, float winW, float winH) const {
    if (snap.viewMode == "hex") {
        float r = clampf(static_cast<float>(snap.hexRadius), 74.0f, 155.0f);
        float hexW = std::round(std::sqrt(3.0f) * r);
        float stepX = hexW + 8.0f;
        return std::clamp(static_cast<int>(std::floor((winW - 120.0f - stepX * 0.5f) / std::max(1.0f, stepX))), 3, 9);
    }
    if (snap.viewMode == "wall") {
        return (winW >= 1700.0f) ? 5 : ((winW >= 1200.0f) ? 4 : 3);
    }
    (void)winH;
    return 1;
}

int LayoutEngine::gridRowsFor(const PickerSnapshot& snap, float winW, float winH) const {
    if (snap.viewMode == "hex") {
        float r = clampf(static_cast<float>(snap.hexRadius), 74.0f, 155.0f);
        float hexH = std::round(2.0f * r);
        float stepY = hexH * 0.75f + 8.0f * 0.8660254f;
        return std::clamp(static_cast<int>(std::floor((winH - 168.0f) / std::max(1.0f, stepY))), 2, 4);
    }
    if (snap.viewMode == "wall") {
        return (winH >= 900.0f) ? 3 : 2;
    }
    (void)winW;
    return 1;
}

float LayoutEngine::hoverAmtFor(int idx) const {
    auto it = hoverAmts_.find(idx);
    return (it == hoverAmts_.end()) ? 0.0f : it->second;
}

void LayoutEngine::resetForSnapshot(const PickerSnapshot& snap, bool immediate) {
    lastViewMode_ = snap.viewMode;
    hoveredIdx_ = -1;
    hoveredVirtualValid_ = false;
    hoverAmts_.clear();
    radialHoverAmts_.clear();
    ptrXSpring_.snap(0.0f);
    ptrYSpring_.snap(0.0f);
    onSelectionChanged(snap, immediate);
}

void LayoutEngine::onViewModeChanged(const PickerSnapshot& snap) {
    if (snap.viewMode != lastViewMode_) {
        lastViewMode_ = snap.viewMode;
        hoveredIdx_ = -1;
        hoveredVirtualValid_ = false;
        onSelectionChanged(snap, true);
    }
}

void LayoutEngine::setRadialTargetVirtual(int vIdx, bool immediate) {
    radialTargetVirtual_ = vIdx;
    if (immediate) scrollSpring_.snap(static_cast<float>(vIdx));
    else scrollSpring_.setTarget(static_cast<float>(vIdx), 7.0f, 4.0f);
}

int LayoutEngine::maxConcurrentVideosFor(const std::string& viewMode) {
    if (viewMode == "wall" || viewMode == "hex" || viewMode == "mosaic") return 6;
    if (viewMode == "slices" || viewMode == "carousel" || viewMode == "radial"
        || viewMode == "orbit" || viewMode == "coverflow" || viewMode == "depth"
        || viewMode == "hand" || viewMode == "collection") return 5;
    return 1; // sandy (single hero stage; neighbors pre-warmed on frame 0 for 0ms instant switch)
}

void LayoutEngine::onSelectionChanged(const PickerSnapshot& snap, bool immediate) {
    int n = static_cast<int>(snap.items.size());
    int safe = (n > 0) ? std::clamp(snap.selectedIndex, 0, n - 1) : 0;

    if (isWrappingView(snap.viewMode)) {
        if (immediate || n <= 0) {
            radialTargetVirtual_ = safe;
            scrollSpring_.snap(static_cast<float>(safe));
            return;
        }
        int curMod = wrapMod(radialTargetVirtual_, n);
        if (curMod == safe) {
            scrollSpring_.setTarget(static_cast<float>(radialTargetVirtual_), 7.0f, 4.0f);
            return;
        }
        float curPosMod = std::fmod(std::fmod(scrollSpring_.value, static_cast<float>(n)) + static_cast<float>(n), static_cast<float>(n));
        float diff = static_cast<float>(safe) - curPosMod;
        if (diff > n * 0.5f) diff -= static_cast<float>(n);
        else if (diff < -n * 0.5f) diff += static_cast<float>(n);
        radialTargetVirtual_ = static_cast<int>(std::lround(scrollSpring_.value + diff));
        scrollSpring_.setTarget(static_cast<float>(radialTargetVirtual_), 7.0f, 4.0f);
        return;
    }

    if (snap.viewMode == "hex" || snap.viewMode == "wall") {
        int cols = gridColsFor(snap, static_cast<float>(snap.screenW), static_cast<float>(snap.screenH));
        int rows = gridRowsFor(snap, static_cast<float>(snap.screenW), static_cast<float>(snap.screenH));
        int totalRows = std::max(1, (n + cols - 1) / std::max(1, cols));
        int maxTop = std::max(0, totalRows - rows);
        int targetRow = std::clamp((safe / std::max(1, cols)) - (rows - 1) / 2, 0, maxTop);
        if (immediate) scrollSpring_.snap(static_cast<float>(targetRow));
        else scrollSpring_.setTarget(static_cast<float>(targetRow), 5.0f, 2.5f);
        return;
    }

    if (immediate) scrollSpring_.snap(static_cast<float>(safe));
    else scrollSpring_.setTarget(static_cast<float>(safe), 7.0f, 4.0f);
}

void LayoutEngine::stepBy(const PickerSnapshot& snap, int delta, int& outNewIndex) {
    int n = static_cast<int>(snap.items.size());
    if (n <= 0) { outNewIndex = -1; return; }
    int safe = std::clamp(snap.selectedIndex, 0, n - 1);
    if (isWrappingView(snap.viewMode) && n > 1) {
        outNewIndex = wrapMod(safe + delta, n);
        setRadialTargetVirtual(radialTargetVirtual_ + delta, false);
        return;
    }
    outNewIndex = std::clamp(safe + delta, 0, n - 1);
    if (snap.viewMode == "hex" || snap.viewMode == "wall") {
        int cols = gridColsFor(snap, static_cast<float>(snap.screenW), static_cast<float>(snap.screenH));
        int rows = gridRowsFor(snap, static_cast<float>(snap.screenW), static_cast<float>(snap.screenH));
        int totalRows = std::max(1, (n + cols - 1) / std::max(1, cols));
        int maxTop = std::max(0, totalRows - rows);
        int targetRow = std::clamp((outNewIndex / std::max(1, cols)) - (rows - 1) / 2, 0, maxTop);
        scrollSpring_.setTarget(static_cast<float>(targetRow), 5.0f, 2.5f);
    } else {
        scrollSpring_.setTarget(static_cast<float>(outNewIndex), 7.0f, 4.0f);
    }
}

void LayoutEngine::stepVertical(const PickerSnapshot& snap, int rowDelta, int& outNewIndex) {
    if (snap.viewMode == "hex" || snap.viewMode == "wall") {
        int n = static_cast<int>(snap.items.size());
        if (n <= 0) { outNewIndex = -1; return; }
        int cols = std::max(1, gridColsFor(snap, static_cast<float>(snap.screenW), static_cast<float>(snap.screenH)));
        int safe = std::clamp(snap.selectedIndex, 0, n - 1);
        int next = safe + rowDelta * cols;
        if (next >= n && safe < n - 1 && rowDelta > 0) {
            next = n - 1;
        }
        stepBy(snap, std::clamp(next, 0, n - 1) - safe, outNewIndex);
        return;
    }
    stepBy(snap, rowDelta, outNewIndex);
}

void LayoutEngine::stepWheel(const PickerSnapshot& snap, int delta, int& outNewIndex) {
    if (snap.viewMode == "hex" || snap.viewMode == "wall") {
        int n = static_cast<int>(snap.items.size());
        if (n <= 0) { outNewIndex = -1; return; }
        int cols = std::max(1, gridColsFor(snap, static_cast<float>(snap.screenW), static_cast<float>(snap.screenH)));
        int rows = std::max(1, gridRowsFor(snap, static_cast<float>(snap.screenW), static_cast<float>(snap.screenH)));
        int totalRows = std::max(1, (n + cols - 1) / cols);
        // If grid overflows vertically, wheel scrolls cleanly by row; if all items fit, wheel steps item-by-item
        if (totalRows > rows) {
            stepVertical(snap, delta, outNewIndex);
            return;
        }
    }
    stepBy(snap, delta, outNewIndex);
}

void LayoutEngine::onPointerMove(const PickerSnapshot& snap, float mx, float my, float winW, float winH) {
    if ((snap.viewMode == "hand" || snap.viewMode == "orbit") && winW > 1.0f && winH > 1.0f) {
        ptrXSpring_.target = clampf((mx / winW - 0.5f) * 2.0f, -1.0f, 1.0f);
        ptrYSpring_.target = clampf((my / winH - 0.5f) * 2.0f, -1.0f, 1.0f);
    }
    LayoutHit h = hitTest(snap, mx, my, winW, winH);
    if (snap.viewMode == "radial") {
        if (!h.isRadialHub && h.itemIndex >= 0) {
            hoveredVirtualValid_ = true;
            hoveredVirtualIdx_ = h.virtualIndex;
            hoveredIdx_ = h.itemIndex;
        } else {
            hoveredVirtualValid_ = false;
            hoveredIdx_ = -1;
        }
    } else {
        hoveredIdx_ = h.itemIndex;
    }
}

void LayoutEngine::onPointerLeave() {
    hoveredIdx_ = -1;
    hoveredVirtualValid_ = false;
    ptrXSpring_.target = 0.0f;
    ptrYSpring_.target = 0.0f;
}

bool LayoutEngine::tick(const PickerSnapshot& snap, float dt, float winW, float winH, float reveal) {
    (void)winW;
    (void)winH;
    (void)reveal;
    bool anim = false;
    if (snap.viewMode != lastViewMode_) {
        onViewModeChanged(snap);
    }
    anim |= scrollSpring_.step(dt, 180.0f, 0.85f);
    if (snap.viewMode == "hand" || snap.viewMode == "orbit") {
        anim |= ptrXSpring_.step(dt, 90.0f, 0.90f);
        anim |= ptrYSpring_.step(dt, 90.0f, 0.90f);
    }

    float rate = clampf(dt / 0.14f, 0.01f, 1.0f);
    if (hoveredIdx_ >= 0) {
        hoverAmts_.emplace(hoveredIdx_, 0.0f);
    }
    for (auto it = hoverAmts_.begin(); it != hoverAmts_.end();) {
        float target = (it->first == hoveredIdx_) ? 1.0f : 0.0f;
        float diff = target - it->second;
        if (std::fabs(diff) > 0.004f) {
            it->second += diff * rate;
            anim = true;
            ++it;
        } else {
            it->second = target;
            if (target == 0.0f) it = hoverAmts_.erase(it);
            else ++it;
        }
    }

    if (hoveredVirtualValid_) {
        radialHoverAmts_.emplace(hoveredVirtualIdx_, 0.0f);
    }
    for (auto it = radialHoverAmts_.begin(); it != radialHoverAmts_.end();) {
        float target = (hoveredVirtualValid_ && it->first == hoveredVirtualIdx_) ? 1.0f : 0.0f;
        float diff = target - it->second;
        if (std::fabs(diff) > 0.004f) {
            it->second += diff * rate;
            anim = true;
            ++it;
        } else {
            it->second = target;
            if (target == 0.0f) it = radialHoverAmts_.erase(it);
            else ++it;
        }
    }
    return anim;
}

LayoutFrameOutput LayoutEngine::buildFrame(const PickerSnapshot& snap, float winW, float winH, float reveal) {
    LayoutFrameOutput out{};
    out.cameraMoving = scrollSpring_.moving();
    int total = static_cast<int>(snap.items.size());
    if (total <= 0 || winW < 64.0f || winH < 64.0f) {
        out.stripBottomY = winH - 76.0f;
        return out;
    }

    int safeIdx = std::clamp(snap.selectedIndex, 0, total - 1);
    out.focusedItemIndex = safeIdx;
    float slideY = (1.0f - reveal) * 14.0f;
    ColorRGBA acc = snap.accentColor;
    const std::string& vm = snap.viewMode;

    // ── 1) SKEWED SLICES & CAROUSEL DOCK ──
    if (vm == "slices" || vm == "carousel") {
        SliceDims pd = getSlicePreset(snap.slicePreset);
        float stripH = clampf(pd.h, 220.0f, std::round(winH * 0.54f));
        float heroW = clampf(std::round(stripH * 16.0f / 9.0f), 400.0f, std::round(winW * 0.52f));
        float skewPx = (vm == "carousel") ? 0.0f : clampf(static_cast<float>(snap.sliceSkew), 8.0f, 60.0f);
        float slitPx = (skewPx > 0.5f) ? 8.0f : 10.0f;
        int sideSlots = std::clamp(static_cast<int>(std::floor((winW - heroW - 90.0f) / std::max(66.0f, pd.sliverW * 2.0f))), 4, 7);
        float sliverW = clampf(std::floor((winW - heroW - 110.0f) / std::max(2.0f, static_cast<float>(sideSlots * 2))), 50.0f, pd.sliverW);
        int poolHalf = sideSlots + 2;
        int cIdx = static_cast<int>(std::lround(scrollSpring_.value));

        out.stripBottomY = std::round((winH + stripH) * 0.5f);

        for (int d = -poolHalf; d <= poolHalf; ++d) {
            int idx = cIdx + d;
            if (idx < 0 || idx >= total) continue;
            float u = static_cast<float>(idx) - scrollSpring_.value;
            float f = focusWeight(u);
            float bw = sliverW + (heroW - sliverW) * f;
            float cw = bw + skewPx;
            float sgn = (u < 0.0f) ? -1.0f : ((u > 0.0f) ? 1.0f : 0.0f);
            float cx = winW * 0.5f + u * (sliverW + slitPx) + (heroW - sliverW) * (sgn * 0.5f * (1.0f - f));
            float leftFade = clamp01((cx + cw * 0.5f) / 96.0f);
            float rightFade = clamp01((winW - (cx - cw * 0.5f)) / 96.0f);
            float distFade = 0.52f + 0.48f * clamp01(1.0f - std::fabs(u) * 0.095f);
            float op = std::min(leftFade, rightFade) * distFade * reveal;
            if (op <= 0.006f) continue;

            float hAmt = hoverAmtFor(idx);
            const auto& item = snap.items[idx];
            CardDrawCmd c{};
            c.itemIndex = idx;
            c.shape = (skewPx > 0.5f) ? CardDrawCmd::ShapeKind::Parallelogram : CardDrawCmd::ShapeKind::RoundedRect;
            c.skewPx = skewPx;
            c.cornerRadius = snap.sliceRoundCorners ? (12.0f + 4.0f * f) : 0.0f;
            c.x = cx - cw * 0.5f;
            c.y = std::round((winH - stripH) * 0.5f) - hAmt * 8.0f * (1.0f - f) + slideY;
            c.w = cw;
            c.h = stripH;
            c.opacity = op;
            c.dimOpacity = std::max(0.0f, (1.0f - f) * (0.28f - 0.20f * hAmt));
            c.borderWidth = 1.1f + 1.2f * f + 0.5f * hAmt * (1.0f - f);
            c.borderColor = (f > 0.5f)
                ? (item.isCurrent ? acc : ColorRGBA{1, 1, 1, 0.94f})
                : (idx == hoveredIdx_ ? ColorRGBA{1, 1, 1, 0.62f} : ColorRGBA{1, 1, 1, 0.22f});
            c.zOrder = 50.0f * f + (idx == hoveredIdx_ ? 35.0f : (20.0f - std::min(18.0f, std::fabs(u) * 2.0f)));
            c.focusAmt = f;
            c.badgeAlpha = clamp01((f - 0.62f) / 0.34f);
            c.isFocused = (idx == safeIdx);
            c.allowHiRes = std::fabs(u) < 0.35f;
            c.allowVideo = c.isFocused || idx == hoveredIdx_ || std::fabs(u) <= 2.45f;
            c.isCurrent = item.isCurrent;
            out.cards.push_back(c);
        }
    }
    // ── 2) RADIAL FAN (GAPLESS 360° INFINITE WHEEL) ──
    else if (vm == "radial") {
        float hubX = winW;
        float hubY = winH * 0.5f;
        float fanR = std::hypot(winW, winH) * 1.18f;
        constexpr float activeSpan = 40.0f;
        constexpr float sideSpan = 17.5f;
        int cIdx = static_cast<int>(std::lround(scrollSpring_.value));

        out.isRadial = true;
        out.radialHubX = winW - 10.0f;
        out.radialHubY = hubY;
        out.radialHubRadius = 56.0f;
        float normScroll = std::fmod(std::fmod(scrollSpring_.value, static_cast<float>(total)) + static_cast<float>(total), static_cast<float>(total));
        out.radialProgressNorm = (normScroll + 1.0f) / static_cast<float>(total);
        out.stripBottomY = winH - 76.0f;

        for (int d = -5; d <= 5; ++d) {
            int vIdx = cIdx + d;
            int idx = wrapMod(vIdx, total);
            float u = static_cast<float>(vIdx) - scrollSpring_.value;
            float f = focusWeight(u);
            float span = sideSpan + (activeSpan - sideSpan) * f;
            float sgn = (u < 0.0f) ? -1.0f : ((u > 0.0f) ? 1.0f : 0.0f);
            float midDeg = 180.0f - (u * sideSpan + (activeSpan - sideSpan) * (sgn * 0.5f * (1.0f - f)));
            float a0 = (midDeg - span * 0.5f) * (kPi / 180.0f);
            float a1 = (midDeg + span * 0.5f) * (kPi / 180.0f);
            float ca0 = std::cos(a0), sa0 = std::sin(a0);
            float ca1 = std::cos(a1), sa1 = std::sin(a1);

            // 0.65px perpendicular outward ray expansion -> zero AA seam
            constexpr float pad = 0.65f;
            float n0x = sa0 * pad, n0y = -ca0 * pad;
            float n1x = -sa1 * pad, n1y = ca1 * pad;

            float x0 = hubX + n0x, y0 = hubY + n0y;
            float x1 = hubX + ca0 * fanR + n0x, y1 = hubY + sa0 * fanR + n0y;
            float x2 = hubX + ca1 * fanR + n1x, y2 = hubY + sa1 * fanR + n1y;
            float x3 = hubX + n1x, y3 = hubY + n1y;

            // Clip wedge against window rect so GPU bounding box stays strictly on screen
            std::vector<Vec2> poly = {{x0, y0}, {x1, y1}, {x2, y2}, {x3, y3}};
            poly = clipHalfPlane(poly,  1.0f,  0.0f, -2.0f);
            poly = clipHalfPlane(poly, -1.0f,  0.0f, -(winW + 2.0f));
            poly = clipHalfPlane(poly,  0.0f,  1.0f, -2.0f);
            poly = clipHalfPlane(poly,  0.0f, -1.0f, -(winH + 2.0f));
            if (poly.size() < 3) continue;

            float minX = 1e9f, minY = 1e9f, maxX = -1e9f, maxY = -1e9f;
            for (const auto& pt : poly) {
                minX = std::min(minX, pt.x); minY = std::min(minY, pt.y);
                maxX = std::max(maxX, pt.x); maxY = std::max(maxY, pt.y);
            }
            float cw = maxX - minX, ch = maxY - minY;
            if (cw < 2.0f || ch < 2.0f) continue;

            float hAmt = 0.0f;
            if (auto it = radialHoverAmts_.find(vIdx); it != radialHoverAmts_.end()) hAmt = it->second;
            bool isHov = hoveredVirtualValid_ && hoveredVirtualIdx_ == vIdx;
            const auto& item = snap.items[idx];

            CardDrawCmd c{};
            c.itemIndex = idx;
            c.shape = CardDrawCmd::ShapeKind::ConvexPoly;
            c.x = minX;
            c.y = minY;
            c.w = cw;
            c.h = ch;
            c.polyCount = std::min<int>(12, static_cast<int>(poly.size()));
            for (int k = 0; k < c.polyCount; ++k) {
                c.polyXY[k * 2 + 0] = poly[k].x - minX;
                c.polyXY[k * 2 + 1] = poly[k].y - minY;
            }
            c.isRadialFullScreenUv = true;
            c.radialWinW = winW;
            c.radialWinH = winH;
            c.opacity = reveal;
            c.dimOpacity = std::max(0.0f, (1.0f - f) * (std::min(0.50f, 0.16f + std::fabs(u) * 0.055f) - 0.24f * hAmt));
            c.borderWidth = 1.1f + 1.1f * f + 0.6f * hAmt * (1.0f - f);
            c.borderColor = (f > 0.55f)
                ? (item.isCurrent ? acc : ColorRGBA{1, 1, 1, 0.92f})
                : (isHov ? ColorRGBA{1, 1, 1, 0.72f} : ColorRGBA{1, 1, 1, 0.24f});
            c.zOrder = 40.0f * f + (isHov ? 24.0f : std::max(1.0f, 20.0f - std::fabs(u)));
            c.focusAmt = f;
            c.badgeAlpha = clamp01((f - 0.62f) / 0.34f);
            c.isFocused = (vIdx == radialTargetVirtual_);
            c.allowHiRes = std::fabs(u) < 0.35f;
            c.allowVideo = c.isFocused || isHov || std::fabs(u) <= 2.55f;
            c.isCurrent = item.isCurrent;
            out.cards.push_back(c);
        }
    }
    // ── 3) HEXAGON HONEYCOMB GRID ──
    else if (vm == "hex") {
        float r = clampf(static_cast<float>(snap.hexRadius), 74.0f, 155.0f);
        float hexW = std::round(std::sqrt(3.0f) * r);
        float hexH = std::round(2.0f * r);
        float gap = 8.0f;
        float stepX = hexW + gap;
        float stepY = hexH * 0.75f + gap * 0.8660254f;
        int cols = gridColsFor(snap, winW, winH);
        int rows = gridRowsFor(snap, winW, winH);
        int totalRows = std::max(1, (total + cols - 1) / cols);
        int visRows = std::min(rows, totalRows);
        float gridW = cols * stepX + stepX * 0.5f;
        float gridH = (visRows - 1) * stepY + hexH;
        float originX = std::round((winW - gridW) * 0.5f);
        float originY = std::round((winH - gridH) * 0.5f) - (snap.hexArc ? 16.0f : 0.0f);

        out.stripBottomY = std::min(winH - 64.0f, std::round(originY + gridH + (snap.hexArc ? 34.0f : 8.0f)));

        int rStart = std::max(0, static_cast<int>(std::floor(scrollSpring_.value)) - 1);
        int rEnd = std::min(totalRows - 1, static_cast<int>(std::ceil(scrollSpring_.value)) + rows);
        for (int rIdx = rStart; rIdx <= rEnd; ++rIdx) {
            float relRow = static_cast<float>(rIdx) - scrollSpring_.value;
            float edgeFade = clamp01(1.0f - std::max({0.0f, -relRow, relRow - static_cast<float>(rows - 1)}) * 1.15f);
            if (edgeFade <= 0.008f) continue;
            for (int cIdx = 0; cIdx < cols; ++cIdx) {
                int idx = rIdx * cols + cIdx;
                if (idx >= total) continue;
                float tx = originX + cIdx * stepX + ((rIdx % 2 == 1) ? stepX * 0.5f : 0.0f);
                float cx = tx + hexW * 0.5f;
                float normX = (gridW > 1.0f) ? clampf((cx - winW * 0.5f) / (gridW * 0.5f), -1.0f, 1.0f) : 0.0f;
                float arcOff = snap.hexArc ? (normX * normX * 32.0f) : 0.0f;
                float ty = originY + relRow * stepY + arcOff;

                bool isSel = (idx == safeIdx);
                float hAmt = hoverAmtFor(idx);
                const auto& item = snap.items[idx];

                CardDrawCmd c{};
                c.itemIndex = idx;
                c.shape = CardDrawCmd::ShapeKind::Hexagon;
                c.x = std::round(tx);
                c.y = ty + slideY;
                c.w = hexW;
                c.h = hexH;
                c.scale = isSel ? 1.09f : (1.0f + 0.04f * hAmt);
                c.opacity = edgeFade * reveal;
                c.dimOpacity = isSel ? 0.0f : (0.22f - 0.17f * hAmt);
                c.borderWidth = isSel ? 2.8f : 1.1f;
                c.borderColor = isSel ? acc : (idx == hoveredIdx_ ? ColorRGBA{1, 1, 1, 0.65f} : ColorRGBA{1, 1, 1, 0.20f});
                c.zOrder = isSel ? 12.0f : (idx == hoveredIdx_ ? 6.0f : 1.0f);
                c.focusAmt = isSel ? 1.0f : 0.0f;
                c.isFocused = isSel;
                c.allowHiRes = isSel || idx == hoveredIdx_;
                c.allowVideo = (c.opacity > 0.35f);
                c.isCurrent = item.isCurrent;
                out.cards.push_back(c);
            }
        }
    }
    // ── 4) FLOATING WALL (16:9 CARD GRID) ──
    else if (vm == "wall") {
        int cols = gridColsFor(snap, winW, winH);
        int rows = gridRowsFor(snap, winW, winH);
        float gap = 14.0f;
        float availW = std::min(winW - 110.0f, 1520.0f);
        float cardW = std::floor((availW - (cols - 1) * gap) / cols);
        float cardH = std::round(cardW * 9.0f / 16.0f);
        int totalRows = std::max(1, (total + cols - 1) / cols);
        int visRows = std::min(rows, totalRows);
        float gridW = cols * cardW + (cols - 1) * gap;
        float gridH = visRows * cardH + (visRows - 1) * gap;
        float originX = std::round((winW - gridW) * 0.5f);
        float originY = std::round((winH - gridH) * 0.5f) - 10.0f;

        out.stripBottomY = std::min(winH - 64.0f, std::round(originY + gridH + 8.0f));

        int rStart = std::max(0, static_cast<int>(std::floor(scrollSpring_.value)) - 1);
        int rEnd = std::min(totalRows - 1, static_cast<int>(std::ceil(scrollSpring_.value)) + rows);
        for (int rIdx = rStart; rIdx <= rEnd; ++rIdx) {
            float relRow = static_cast<float>(rIdx) - scrollSpring_.value;
            float edgeFade = clamp01(1.0f - std::max({0.0f, -relRow, relRow - static_cast<float>(rows - 1)}) * 1.15f);
            if (edgeFade <= 0.01f) continue;
            for (int cIdx = 0; cIdx < cols; ++cIdx) {
                int idx = rIdx * cols + cIdx;
                if (idx >= total) continue;
                bool isSel = (idx == safeIdx);
                float hAmt = hoverAmtFor(idx);
                const auto& item = snap.items[idx];

                CardDrawCmd c{};
                c.itemIndex = idx;
                c.shape = CardDrawCmd::ShapeKind::RoundedRect;
                c.cornerRadius = 12.0f;
                c.x = std::round(originX + cIdx * (cardW + gap));
                c.y = originY + relRow * (cardH + gap) + slideY;
                c.w = cardW;
                c.h = cardH;
                c.scale = isSel ? 1.04f : (1.0f + 0.02f * hAmt);
                c.opacity = edgeFade * reveal;
                c.dimOpacity = isSel ? 0.0f : (0.16f - 0.12f * hAmt);
                c.borderWidth = isSel ? 2.5f : 1.0f;
                c.borderColor = isSel ? acc : (idx == hoveredIdx_ ? ColorRGBA{1, 1, 1, 0.55f} : ColorRGBA{1, 1, 1, 0.18f});
                c.zOrder = isSel ? 12.0f : (idx == hoveredIdx_ ? 6.0f : 1.0f);
                c.focusAmt = isSel ? 1.0f : 0.0f;
                c.isFocused = isSel;
                c.allowHiRes = isSel || idx == hoveredIdx_;
                c.allowVideo = (c.opacity > 0.35f);
                c.isCurrent = item.isCurrent;
                out.cards.push_back(c);
            }
        }
    }
    // ── 5) TRUE VORONOI MOSAIC (SUTHERLAND-HODGMAN) ──
    else if (vm == "mosaic") {
        float boxW = std::min(winW - 110.0f, 1460.0f);
        float boxH = std::min(winH - 170.0f, 740.0f);
        float boxX = std::round((winW - boxW) * 0.5f);
        float boxY = std::round((winH - boxH) * 0.5f) - 10.0f;
        int L = (boxH >= 460.0f) ? 3 : 2;
        int cIdx = static_cast<int>(std::lround(scrollSpring_.value));
        float colStep = boxW / 4.2f;
        float rowStep = boxH / static_cast<float>(L);
        float camCol = scrollSpring_.value / static_cast<float>(L);

        out.stripBottomY = std::min(winH - 64.0f, std::round(boxY + boxH + 8.0f));

        struct Seed { int idx; float x; float y; float focus; };
        std::vector<Seed> rawSeeds;
        float activeXSum = 0, activeYSum = 0, activeWSum = 0;
        for (int d = -7; d <= 7; ++d) {
            int idx = cIdx + d;
            if (idx < 0 || idx >= total) continue;
            int col = idx / L;
            int lane = idx % L;
            float jx = (hashUnit(idx, 1.3f) - 0.5f) * colStep * 0.38f;
            float jy = (hashUnit(idx, 2.7f) - 0.5f) * rowStep * 0.34f;
            float stag = (lane % 2 == 1) ? colStep * 0.42f : 0.0f;
            float sx = boxW * 0.5f + (static_cast<float>(col) - camCol) * colStep + stag + jx;
            float sy = (static_cast<float>(lane) + 0.5f) * rowStep + jy;
            float f = focusWeight(static_cast<float>(idx) - scrollSpring_.value);
            if (f > 0.001f) {
                sx += (boxW * 0.5f - sx) * 0.45f * f;
                sy += (boxH * 0.5f - sy) * 0.34f * f;
                activeXSum += sx * f;
                activeYSum += sy * f;
                activeWSum += f;
            }
            rawSeeds.push_back({idx, sx, sy, f});
        }

        float activeX = (activeWSum > 0.001f) ? (activeXSum / activeWSum) : (boxW * 0.5f);
        float activeY = (activeWSum > 0.001f) ? (activeYSum / activeWSum) : (boxH * 0.5f);
        float repelScale = std::min(1.0f, activeWSum);

        std::vector<Seed> seeds;
        seeds.reserve(rawSeeds.size());
        for (const auto& s : rawSeeds) {
            float x = s.x, y = s.y;
            float nonFocus = 1.0f - s.focus;
            if (repelScale > 0.001f && nonFocus > 0.001f) {
                float dx = x - activeX, dy = y - activeY;
                float dist = std::hypot(dx, dy);
                if (dist > 4.0f) {
                    float push = 56.0f * repelScale * nonFocus * std::exp(-(dist * dist) / (2.0f * 230.0f * 230.0f));
                    x += (dx / dist) * push;
                    y += (dy / dist) * push;
                }
            }
            y = clampf(y, 18.0f, boxH - 18.0f);
            seeds.push_back({s.idx, x, y, s.focus});
        }

        constexpr float halfGap = 3.5f;
        constexpr float pad = 4.0f;
        std::vector<Vec2> baseBox = {{pad, pad}, {boxW - pad, pad}, {boxW - pad, boxH - pad}, {pad, boxH - pad}};

        for (size_t i = 0; i < seeds.size(); ++i) {
            const auto& si = seeds[i];
            std::vector<Vec2> poly = baseBox;
            for (size_t j = 0; j < seeds.size(); ++j) {
                if (i == j) continue;
                const auto& sj = seeds[j];
                float dx = si.x - sj.x, dy = si.y - sj.y;
                float dist = std::hypot(dx, dy);
                if (dist < 1.0f) continue;
                float nx = dx / dist, ny = dy / dist;
                float mx = 0.5f * (si.x + sj.x), my = 0.5f * (si.y + sj.y);
                float c = mx * nx + my * ny + halfGap;
                poly = clipHalfPlane(poly, nx, ny, c);
                if (poly.size() < 3) break;
            }
            if (poly.size() < 3) continue;
            float minX = 1e9f, minY = 1e9f, maxX = -1e9f, maxY = -1e9f;
            for (const auto& pt : poly) {
                minX = std::min(minX, pt.x); minY = std::min(minY, pt.y);
                maxX = std::max(maxX, pt.x); maxY = std::max(maxY, pt.y);
            }
            float cw = maxX - minX, ch = maxY - minY;
            if (cw < 16.0f || ch < 16.0f) continue;

            bool isSel = (si.idx == safeIdx);
            float hAmt = hoverAmtFor(si.idx);
            const auto& item = snap.items[si.idx];

            CardDrawCmd c{};
            c.itemIndex = si.idx;
            c.shape = CardDrawCmd::ShapeKind::ConvexPoly;
            c.x = boxX + minX;
            c.y = boxY + minY + slideY;
            c.w = cw;
            c.h = ch;
            c.polyCount = std::min<int>(12, static_cast<int>(poly.size()));
            for (int k = 0; k < c.polyCount; ++k) {
                c.polyXY[k * 2 + 0] = poly[k].x - minX;
                c.polyXY[k * 2 + 1] = poly[k].y - minY;
            }
            c.opacity = reveal;
            c.dimOpacity = isSel ? 0.0f : (0.24f - 0.19f * hAmt);
            c.borderWidth = isSel ? 2.6f : 1.1f;
            c.borderColor = isSel ? acc : (si.idx == hoveredIdx_ ? ColorRGBA{1, 1, 1, 0.68f} : ColorRGBA{1, 1, 1, 0.22f});
            c.zOrder = isSel ? 20.0f : (si.idx == hoveredIdx_ ? 12.0f : 2.0f);
            c.focusAmt = si.focus;
            c.isFocused = isSel;
            c.allowHiRes = isSel || si.idx == hoveredIdx_;
            c.allowVideo = (cw >= 120.0f && ch >= 80.0f);
            c.isCurrent = item.isCurrent;
            out.cards.push_back(c);
        }
    }
    // ── 6) 3D COVERFLOW ──
    else if (vm == "coverflow") {
        float cardH = clampf(std::round(winH * 0.48f), 250.0f, 460.0f);
        float cardW = std::round(cardH * 16.0f / 9.0f);
        int cIdx = static_cast<int>(std::lround(scrollSpring_.value));
        out.stripBottomY = std::round((winH + cardH) * 0.5f);

        for (int d = -5; d <= 5; ++d) {
            int idx = cIdx + d;
            if (idx < 0 || idx >= total) continue;
            float u = static_cast<float>(idx) - scrollSpring_.value;
            float a = std::fabs(u);
            float f = focusWeight(u);
            float sgn = (u < 0.0f) ? -1.0f : ((u > 0.0f) ? 1.0f : 0.0f);
            float t = std::min(1.0f, a);
            float offX = sgn * (a * cardW * 0.27f + cardW * 0.31f * t * (2.0f - t));
            float op = clamp01(1.0f - std::max(0.0f, a - 3.0f) * 0.85f) * (0.48f + 0.52f * clamp01(1.0f - a * 0.18f)) * reveal;
            if (op <= 0.01f) continue;

            float hAmt = hoverAmtFor(idx);
            const auto& item = snap.items[idx];
            CardDrawCmd c{};
            c.itemIndex = idx;
            c.shape = CardDrawCmd::ShapeKind::RoundedRect;
            c.cornerRadius = 16.0f;
            c.w = cardW;
            c.h = cardH;
            c.x = (winW - cardW) * 0.5f + offX;
            c.y = (winH - cardH) * 0.5f - hAmt * 10.0f * (1.0f - f) + slideY;
            c.scale = (0.74f + 0.26f * f - std::min(0.14f, std::max(0.0f, a - 1.0f) * 0.045f)) * (1.0f + 0.03f * hAmt * (1.0f - f));
            c.rotYDeg = -48.0f * std::tanh(u * 1.12f) * (1.0f - 0.14f * hAmt * (1.0f - f));
            c.opacity = op;
            c.dimOpacity = std::max(0.0f, (1.0f - f) * (0.28f - 0.18f * hAmt));
            c.borderWidth = 1.0f + 1.2f * f;
            c.borderColor = (f > 0.55f)
                ? (item.isCurrent ? acc : ColorRGBA{1, 1, 1, 0.92f})
                : (idx == hoveredIdx_ ? ColorRGBA{1, 1, 1, 0.60f} : ColorRGBA{1, 1, 1, 0.20f});
            c.zOrder = 100.0f - a * 20.0f;
            c.focusAmt = f;
            c.badgeAlpha = clamp01((f - 0.62f) / 0.34f);
            c.isFocused = (idx == safeIdx);
            c.allowHiRes = a < 0.35f;
            c.allowVideo = c.isFocused || idx == hoveredIdx_ || a <= 2.35f;
            c.isCurrent = item.isCurrent;
            out.cards.push_back(c);
        }
    }
    // ── 7) DEPTH STACK (LOGARITHMIC RECEDING ROW + PARALLAX) ──
    else if (vm == "depth") {
        constexpr float visR = 4.0f;
        constexpr float falloff = 0.24f;
        float rawH = clampf(std::round(winH * 0.50f), 260.0f, 480.0f);
        float rawW = clampf(std::round(rawH * 1.48f), 360.0f, std::round(winW * 0.44f));
        float rawSpacing = std::round(rawW * 0.40f);
        float natSpan = depthOffsetFn(visR, falloff) * rawSpacing + rawW * 0.5f;
        float fitSc = std::min(1.0f, std::max(1.0f, winW * 0.5f - 48.0f) / std::max(1.0f, natSpan));
        float cardW = rawW * fitSc;
        float cardH = rawH * fitSc;
        float maxPOff = std::max(0.01f, depthOffsetFn(visR + 1.0f, falloff));
        int cIdx = static_cast<int>(std::lround(scrollSpring_.value));

        out.stripBottomY = std::min(winH - 64.0f, std::round((winH + cardH) * 0.5f));

        for (int d = -5; d <= 5; ++d) {
            int idx = cIdx + d;
            if (idx < 0 || idx >= total) continue;
            float u = static_cast<float>(idx) - scrollSpring_.value;
            float a = std::fabs(u);
            float f = focusWeight(u);
            float edgeT = clamp01(visR + 1.0f - a);
            float edgeAlpha = edgeT * edgeT * (3.0f - 2.0f * edgeT);
            float op = edgeAlpha * reveal;
            if (op <= 0.008f) continue;

            float dScale = 1.0f / (1.0f + falloff * a);
            float dOff = depthOffsetFn(u, falloff);
            float pNorm = clampf(dOff / maxPOff, -1.0f, 1.0f);
            float hAmt = hoverAmtFor(idx);
            const auto& item = snap.items[idx];

            CardDrawCmd c{};
            c.itemIndex = idx;
            c.shape = CardDrawCmd::ShapeKind::RoundedRect;
            c.cornerRadius = snap.sliceRoundCorners ? std::max(4.0f, std::round(14.0f * dScale)) : 0.0f;
            c.w = cardW * dScale;
            c.h = cardH * dScale;
            c.x = winW * 0.5f + dOff * rawSpacing * fitSc - c.w * 0.5f;
            c.y = (winH - c.h) * 0.5f - hAmt * 12.0f * (1.0f - f) + slideY;
            c.scale = 1.0f + 0.03f * hAmt * (1.0f - f);
            c.parallaxX = pNorm;
            c.opacity = op;
            c.dimOpacity = std::max(0.0f, (1.0f - f) * (0.30f - 0.20f * hAmt));
            c.borderWidth = 1.0f + 1.3f * f + 0.5f * hAmt * (1.0f - f);
            c.borderColor = (f > 0.55f)
                ? (item.isCurrent ? acc : ColorRGBA{1, 1, 1, 0.94f})
                : (idx == hoveredIdx_ ? ColorRGBA{1, 1, 1, 0.65f} : ColorRGBA{1, 1, 1, 0.20f});
            c.zOrder = 100.0f - a * 18.0f + (idx == safeIdx ? 10.0f : 0.0f);
            c.focusAmt = f;
            c.badgeAlpha = clamp01((f - 0.62f) / 0.34f);
            c.isFocused = (idx == safeIdx);
            c.allowHiRes = a < 0.35f;
            c.allowVideo = c.isFocused || idx == hoveredIdx_ || a <= 2.35f;
            c.isCurrent = item.isCurrent;
            out.cards.push_back(c);
        }
    }
    // ── 8) CARD HAND (FANNED 3D ARCH + POINTER TILT) ──
    else if (vm == "hand") {
        float k = std::max(0.55f, std::min(winH / 900.0f, winW / 1440.0f));
        float cardW = std::round(230.0f * k);
        float cardH = std::round(450.0f * k);
        float spread = std::round(156.0f * k);
        float archPx = std::round(28.0f * k);
        float baseY = std::round(winH * 0.48f);
        float tiltRoll = ptrXSpring_.value * 2.2f;
        float tiltShiftX = ptrXSpring_.value * 16.0f * k;
        float tiltShiftY = ptrYSpring_.value * 10.0f * k;
        int cIdx = static_cast<int>(std::lround(scrollSpring_.value));

        out.stripBottomY = std::min(winH - 64.0f, std::round(baseY + cardH * 0.5f + archPx * 0.72f));

        for (int d = -4; d <= 4; ++d) {
            int idx = cIdx + d;
            if (idx < 0 || idx >= total) continue;
            float u = static_cast<float>(idx) - scrollSpring_.value;
            float a = std::fabs(u);
            float f = focusWeight(u);
            float edgeT = clamp01(4.1f - a);
            float op = edgeT * edgeT * (3.0f - 2.0f * edgeT) * reveal;
            if (op <= 0.008f) continue;

            float hAmt = hoverAmtFor(idx);
            float lift = f * 38.0f * k + hAmt * 26.0f * k * (1.0f - f);
            float cx = winW * 0.5f + u * spread + tiltShiftX * (0.4f + 0.6f * f);
            float cy = baseY + std::pow(a, 1.7f) * archPx - lift + tiltShiftY * (0.4f + 0.6f * f);
            const auto& item = snap.items[idx];

            CardDrawCmd c{};
            c.itemIndex = idx;
            c.shape = CardDrawCmd::ShapeKind::RoundedRect;
            c.cornerRadius = snap.sliceRoundCorners ? 16.0f : 0.0f;
            c.w = cardW;
            c.h = cardH;
            c.x = cx - cardW * 0.5f;
            c.y = cy - cardH * 0.5f + slideY;
            c.scale = (0.90f + 0.14f * f - std::min(0.10f, a * 0.022f)) * (1.0f + 0.04f * hAmt * (1.0f - f));
            c.rotYDeg = -u * 11.5f * (1.0f - 0.70f * f);
            c.rotZDeg = u * 8.5f * (1.0f - 0.65f * f - 0.30f * hAmt * (1.0f - f)) + tiltRoll;
            c.opacity = op;
            c.dimOpacity = std::max(0.0f, (1.0f - f) * (0.28f - 0.18f * hAmt));
            c.borderWidth = 1.0f + 1.4f * f + 0.5f * hAmt * (1.0f - f);
            c.borderColor = (f > 0.55f)
                ? (item.isCurrent ? acc : ColorRGBA{1, 1, 1, 0.94f})
                : (idx == hoveredIdx_ ? ColorRGBA{1, 1, 1, 0.68f} : ColorRGBA{1, 1, 1, 0.22f});
            c.zOrder = 100.0f - a * 16.0f + f * 35.0f + (idx == hoveredIdx_ ? 12.0f : 0.0f);
            c.focusAmt = f;
            c.badgeAlpha = clamp01((f - 0.62f) / 0.34f);
            c.isFocused = (idx == safeIdx);
            c.allowHiRes = a < 0.35f;
            c.allowVideo = c.isFocused || idx == hoveredIdx_ || a <= 2.35f;
            c.isCurrent = item.isCurrent;
            out.cards.push_back(c);
        }
    }
    // ── 9) SANDY STAGE (HERO SHOWCASE ABOVE SKEWED STRIP) ──
    else if (vm == "sandy") {
        float stripH = clampf(std::round(winH * 0.095f), 76.0f, 104.0f);
        float stripBottomY = winH - 80.0f;
        float stripTopY = stripBottomY - stripH;
        constexpr float skewPx = 18.0f;
        float thumbW = std::round(stripH * 1.48f);
        float stride = thumbW + 10.0f;
        int sideSlots = std::clamp(static_cast<int>(std::ceil((winW * 0.5f) / std::max(60.0f, stride))) + 1, 5, 10);
        int cIdx = static_cast<int>(std::lround(scrollSpring_.value));

        float heroAvailH = std::max(200.0f, stripTopY - 64.0f);
        float heroMaxH = std::min({std::round(heroAvailH * 0.88f), std::round(winH * 0.56f), 580.0f});
        float heroW = std::min(std::round(winW * 0.72f), std::round(heroMaxH * 16.0f / 9.0f));
        float heroH = std::round(heroW * 9.0f / 16.0f);
        float heroX = std::round((winW - heroW) * 0.5f);
        float heroY = std::round(30.0f + (stripTopY - 46.0f - heroH) * 0.5f);

        out.stripBottomY = std::min(winH - 64.0f, std::round(stripBottomY + 2.0f));

        // Hero showcase card (live GPU video!)
        {
            const auto& item = snap.items[safeIdx];
            CardDrawCmd hc{};
            hc.itemIndex = safeIdx;
            hc.shape = CardDrawCmd::ShapeKind::RoundedRect;
            hc.cornerRadius = snap.sliceRoundCorners ? 16.0f : 0.0f;
            hc.x = heroX;
            hc.y = heroY + slideY;
            hc.w = heroW;
            hc.h = heroH;
            hc.opacity = reveal;
            hc.borderWidth = 2.2f;
            hc.borderColor = item.isCurrent ? acc : ColorRGBA{1, 1, 1, 0.92f};
            hc.hasShadow = true;
            hc.shadowOffsetY = 10.0f;
            hc.shadowAlpha = 0.42f;
            hc.zOrder = 50.0f;
            hc.focusAmt = 1.0f;
            hc.badgeAlpha = 1.0f;
            hc.isFocused = true;
            hc.allowHiRes = true;
            hc.allowVideo = true;
            hc.isCurrent = item.isCurrent;
            out.cards.push_back(hc);
        }

        // Bottom skewed filmstrip (static fast thumbs only)
        for (int d = -sideSlots; d <= sideSlots; ++d) {
            int idx = cIdx + d;
            if (idx < 0 || idx >= total) continue;
            float u = static_cast<float>(idx) - scrollSpring_.value;
            float cx = winW * 0.5f + u * stride;
            float edgeDist = std::min(cx - 24.0f, winW - 24.0f - cx);
            float op = clamp01(edgeDist / std::max(60.0f, stride)) * reveal;
            if (op <= 0.01f) continue;

            bool isC = (idx == safeIdx);
            float hAmt = hoverAmtFor(idx);
            CardDrawCmd tc{};
            tc.itemIndex = idx;
            tc.shape = CardDrawCmd::ShapeKind::Parallelogram;
            tc.skewPx = skewPx;
            tc.w = thumbW + skewPx;
            tc.h = stripH;
            tc.x = cx - tc.w * 0.5f;
            tc.y = stripTopY + slideY;
            tc.scale = 1.0f + (isC ? 0.07f : 0.0f) + 0.08f * hAmt;
            tc.opacity = op;
            tc.dimOpacity = isC ? 0.0f : (0.24f - 0.20f * hAmt);
            tc.borderWidth = isC ? 2.4f : (idx == hoveredIdx_ ? 1.6f : 1.0f);
            tc.borderColor = isC ? acc : (idx == hoveredIdx_ ? ColorRGBA{1, 1, 1, 0.78f} : ColorRGBA{1, 1, 1, 0.22f});
            tc.zOrder = (idx == hoveredIdx_) ? 35.0f : (isC ? 25.0f : 10.0f);
            tc.isFocused = false;
            tc.allowHiRes = false;
            tc.allowVideo = false;
            out.cards.push_back(tc);
        }
    }
    // ── 10) 3D ORBITAL RING (INFINITE CYLINDRICAL 3D RING WITH POINTER TILT) ──
    else if (vm == "orbit") {
        float cardH = clampf(std::round(winH * 0.38f), 210.0f, 380.0f);
        float cardW = std::min(std::round(winW * 0.42f), std::round(cardH * 16.0f / 9.0f));
        cardH = std::round(cardW * 9.0f / 16.0f);
        float rx = std::min(winW * 0.38f, cardW * 1.42f);
        float ry = clampf(winH * 0.135f, 64.0f, 136.0f);
        float centerY = winH * 0.455f;
        int ringSlots = std::clamp(total, 5, 11);
        int visCount = std::min(total, 11);
        int halfNeg = (visCount - 1) / 2;
        int halfPos = visCount - 1 - halfNeg;
        int cIdx = static_cast<int>(std::lround(scrollSpring_.value));
        float tiltShiftX = ptrXSpring_.value * 18.0f;
        float tiltShiftY = ptrYSpring_.value * 14.0f;

        out.stripBottomY = std::min(winH - 64.0f, std::round(centerY + ry + cardH * 0.50f));

        for (int d = -halfNeg; d <= halfPos; ++d) {
            int vIdx = cIdx + d;
            int idx = wrapMod(vIdx, total);
            float u = static_cast<float>(vIdx) - scrollSpring_.value;
            float a = std::fabs(u);
            float f = focusWeight(u);
            float theta = u * (2.0f * kPi / static_cast<float>(ringSlots));
            float sTh = std::sin(theta);
            float cTh = std::cos(theta); // +1 front, -1 back
            float depth01 = (cTh + 1.0f) * 0.5f;

            float hAmt = hoverAmtFor(idx);
            float cx = winW * 0.5f + sTh * rx + tiltShiftX * (0.35f + 0.65f * depth01);
            float cy = centerY + (cTh - 0.12f) * ry - f * 20.0f - hAmt * 14.0f * (1.0f - f) + tiltShiftY * (cTh * 0.75f);
            float op = (0.28f + 0.72f * std::pow(depth01, 0.75f)) * reveal;
            if (op <= 0.01f) continue;

            const auto& item = snap.items[idx];
            CardDrawCmd c{};
            c.itemIndex = idx;
            c.shape = CardDrawCmd::ShapeKind::RoundedRect;
            c.cornerRadius = snap.sliceRoundCorners ? 16.0f : 0.0f;
            c.w = cardW;
            c.h = cardH;
            c.x = cx - cardW * 0.5f;
            c.y = cy - cardH * 0.5f + slideY;
            c.scale = (0.54f + 0.46f * depth01) * (1.0f + 0.09f * f) * (1.0f + 0.04f * hAmt * (1.0f - f));
            c.rotYDeg = -sTh * 56.0f * (1.0f - 0.28f * f);
            c.rotZDeg = -sTh * 4.2f * (1.0f - f) + ptrXSpring_.value * 1.6f;
            c.opacity = op;
            c.hasShadow = (cTh > 0.15f);
            c.shadowOffsetY = 9.0f;
            c.shadowAlpha = 0.34f * clamp01((cTh - 0.15f) / 0.85f);
            c.dimOpacity = std::max(0.0f, (1.0f - f) * (0.42f * (1.0f - depth01) + 0.14f - 0.18f * hAmt));
            c.borderWidth = 1.0f + 1.5f * f + 0.4f * hAmt * (1.0f - f);
            c.borderColor = (f > 0.55f)
                ? (item.isCurrent ? acc : ColorRGBA{1, 1, 1, 0.94f})
                : (idx == hoveredIdx_ ? ColorRGBA{1, 1, 1, 0.72f} : ColorRGBA{1, 1, 1, 0.22f * (0.4f + 0.6f * depth01)});
            c.zOrder = 100.0f + cTh * 60.0f + f * 30.0f + (idx == hoveredIdx_ ? 10.0f : 0.0f);
            c.focusAmt = f;
            c.badgeAlpha = clamp01((f - 0.62f) / 0.34f);
            c.isFocused = (idx == safeIdx && a < 0.65f);
            c.allowHiRes = a < 0.35f;
            c.allowVideo = c.isFocused || idx == hoveredIdx_ || (a <= 2.25f && cTh > -0.15f);
            c.isCurrent = item.isCurrent;
            out.cards.push_back(c);
        }
    }
    // ── 11) COLLECTION STACK (TILTED 3D VERTICAL DECK) ──
    else {
        float baseH = clampf(std::round(winH * 0.38f), 220.0f, 390.0f);
        float baseW = std::min(std::round(winW * 0.56f), std::round(baseH * 16.0f / 9.0f));
        float stepY = std::round(baseH * 0.22f);
        float centerY = std::round(winH * 0.47f);
        int cIdx = static_cast<int>(std::lround(scrollSpring_.value));

        out.stripBottomY = std::min(winH - 68.0f, std::round(centerY + baseH * 0.42f + stepY * 2.2f + 8.0f));

        for (int d = -5; d <= 5; ++d) {
            int idx = cIdx + d;
            if (idx < 0 || idx >= total) continue;
            float u = static_cast<float>(idx) - scrollSpring_.value;
            float a = std::fabs(u);
            float f = focusWeight(u);
            float edgeT = clamp01(5.0f - a);
            float op = edgeT * edgeT * (3.0f - 2.0f * edgeT) * reveal;
            if (op <= 0.008f) continue;

            float sgn = (u < 0.0f) ? -1.0f : ((u > 0.0f) ? 1.0f : 0.0f);
            float spreadY = sgn * 0.5f * (1.0f - f) * baseH * 0.24f;
            float hAmt = hoverAmtFor(idx);
            const auto& item = snap.items[idx];

            CardDrawCmd c{};
            c.itemIndex = idx;
            c.shape = CardDrawCmd::ShapeKind::RoundedRect;
            c.cornerRadius = snap.sliceRoundCorners ? 14.0f : 0.0f;
            c.w = baseW;
            c.h = baseH;
            c.x = (winW - baseW) * 0.5f;
            c.y = centerY + u * stepY + spreadY - f * 16.0f - hAmt * 10.0f * (1.0f - f) - baseH * 0.5f + slideY;
            c.scale = clampf(1.0f + u * 0.055f, 0.62f, 1.14f) * (1.0f + 0.06f * f) * (1.0f + 0.025f * hAmt * (1.0f - f));
            c.rotXDeg = -46.0f * (1.0f - 0.78f * f) + 10.0f * hAmt * (1.0f - f);
            c.opacity = op;
            c.hasShadow = true;
            c.shadowOffsetY = 8.0f;
            c.shadowAlpha = 0.30f;
            c.dimOpacity = std::max(0.0f, (1.0f - f) * (std::min(0.42f, 0.14f + std::max(0.0f, -u) * 0.07f) - 0.14f * hAmt));
            c.borderWidth = 1.0f + 1.4f * f + 0.4f * hAmt * (1.0f - f);
            c.borderColor = (f > 0.55f)
                ? (item.isCurrent ? acc : ColorRGBA{1, 1, 1, 0.94f})
                : (idx == hoveredIdx_ ? ColorRGBA{1, 1, 1, 0.65f} : ColorRGBA{1, 1, 1, 0.20f});
            c.zOrder = 50.0f + u * 6.0f + f * 50.0f + (idx == hoveredIdx_ ? 5.0f : 0.0f);
            c.focusAmt = f;
            c.badgeAlpha = clamp01((f - 0.62f) / 0.34f);
            c.isFocused = (idx == safeIdx);
            c.allowHiRes = a < 0.35f;
            c.allowVideo = c.isFocused || idx == hoveredIdx_ || a <= 2.35f;
            c.isCurrent = item.isCurrent;
            out.cards.push_back(c);
        }
    }

    std::stable_sort(out.cards.begin(), out.cards.end(), [](const CardDrawCmd& a, const CardDrawCmd& b) {
        return a.zOrder < b.zOrder;
    });
    return out;
}

LayoutHit LayoutEngine::hitTest(const PickerSnapshot& snap, float mx, float my, float winW, float winH) {
    LayoutHit hit{};
    int total = static_cast<int>(snap.items.size());
    if (total <= 0) return hit;

    const std::string& vm = snap.viewMode;

    // Radial exact polar hit-test
    if (vm == "radial") {
        float hubVisX = winW - 10.0f, hubY = winH * 0.5f;
        if (std::hypot(mx - hubVisX, my - hubY) <= 58.0f) {
            hit.isRadialHub = true;
            return hit;
        }
        float dx = mx - winW;
        float dy = my - hubY;
        float deg = std::fmod(std::atan2(dy, dx) * (180.0f / kPi) + 360.0f, 360.0f);
        int cIdx = static_cast<int>(std::lround(scrollSpring_.value));
        constexpr float activeSpan = 40.0f, sideSpan = 17.5f;
        for (int d = -5; d <= 5; ++d) {
            int vIdx = cIdx + d;
            float u = static_cast<float>(vIdx) - scrollSpring_.value;
            float f = focusWeight(u);
            float hs = (sideSpan + (activeSpan - sideSpan) * f) * 0.5f;
            float sgn = (u < 0.0f) ? -1.0f : ((u > 0.0f) ? 1.0f : 0.0f);
            float mid = 180.0f - (u * sideSpan + (activeSpan - sideSpan) * (sgn * 0.5f * (1.0f - f)));
            float diff = std::fmod(deg - mid + 540.0f, 360.0f) - 180.0f;
            if (std::fabs(diff) <= hs) {
                hit.virtualIndex = vIdx;
                hit.itemIndex = wrapMod(vIdx, total);
                return hit;
            }
        }
        return hit;
    }

    // Build current frame cards and test front-to-back in exact card local space!
    auto frame = buildFrame(snap, winW, winH, 1.0f);
    for (int i = static_cast<int>(frame.cards.size()) - 1; i >= 0; --i) {
        const auto& c = frame.cards[i];
        float cx = c.x + c.w * 0.5f;
        float cy = c.y + c.h * 0.5f;
        float dx = (mx - cx) / std::max(0.05f, c.scale);
        float dy = (my - cy) / std::max(0.05f, c.scale);
        if (std::fabs(c.rotZDeg) > 0.01f) {
            float rad = -c.rotZDeg * (kPi / 180.0f);
            float cr = std::cos(rad), sr = std::sin(rad);
            float rx = dx * cr - dy * sr;
            float ry = dx * sr + dy * cr;
            dx = rx; dy = ry;
        }
        if (std::fabs(c.rotYDeg) > 1.0f) {
            float cY = std::max(0.32f, std::fabs(std::cos(c.rotYDeg * (kPi / 180.0f))));
            dx /= cY;
        }
        if (std::fabs(c.rotXDeg) > 1.0f) {
            float cX = std::max(0.35f, std::fabs(std::cos(c.rotXDeg * (kPi / 180.0f))));
            dy /= cX;
        }
        float lx = dx + c.w * 0.5f;
        float ly = dy + c.h * 0.5f;
        if (lx < 0.0f || lx > c.w || ly < 0.0f || ly > c.h) continue;

        bool inside = false;
        if (c.shape == CardDrawCmd::ShapeKind::RoundedRect) {
            inside = true;
        } else if (c.shape == CardDrawCmd::ShapeKind::Parallelogram) {
            float xL = c.skewPx * (1.0f - ly / std::max(1.0f, c.h));
            float xR = c.w - c.skewPx * (ly / std::max(1.0f, c.h));
            inside = (lx >= xL && lx <= xR);
        } else if (c.shape == CardDrawCmd::ShapeKind::Hexagon) {
            float hw = c.w * 0.5f, hh = c.h * 0.5f;
            float ax = std::fabs(dx), ay = std::fabs(dy);
            inside = (ax <= hw && ay <= hh && (ay / hh + ax / (2.0f * hw) <= 1.0f));
        } else if (c.shape == CardDrawCmd::ShapeKind::ConvexPoly && c.polyCount >= 3) {
            // Winding-invariant ray cast inside convex polygon
            bool in = false;
            for (int a = 0, b = c.polyCount - 1; a < c.polyCount; b = a++) {
                float x1 = c.polyXY[a * 2], y1 = c.polyXY[a * 2 + 1];
                float x2 = c.polyXY[b * 2], y2 = c.polyXY[b * 2 + 1];
                if (((y1 > ly) != (y2 > ly)) && (lx < (x2 - x1) * (ly - y1) / ((y2 - y1) + 1e-6f) + x1)) {
                    in = !in;
                }
            }
            inside = in;
        }

        if (inside) {
            hit.itemIndex = c.itemIndex;
            return hit;
        }
    }
    return hit;
}
