#pragma once

#include <windows.h>
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <string>
#include <unordered_map>
#include <vector>

#include "json_mini.h"

struct ColorRGBA {
    float r = 1.0f;
    float g = 1.0f;
    float b = 1.0f;
    float a = 1.0f;

    ColorRGBA withAlpha(float alpha) const { return {r, g, b, alpha}; }
};

inline ColorRGBA parseHexColor(const std::string& hex, ColorRGBA fallback = {0.55f, 0.72f, 1.0f, 1.0f}) {
    if (hex.empty()) return fallback;
    size_t i = (hex[0] == '#') ? 1 : 0;
    std::string h = hex.substr(i);
    auto hexByte = [](const std::string& s, size_t off) -> float {
        auto hd = [](char c) -> int {
            if (c >= '0' && c <= '9') return c - '0';
            if (c >= 'a' && c <= 'f') return 10 + (c - 'a');
            if (c >= 'A' && c <= 'F') return 10 + (c - 'A');
            return 0;
        };
        return static_cast<float>((hd(s[off]) << 4) | hd(s[off + 1])) / 255.0f;
    };
    if (h.size() == 6) {
        return {hexByte(h, 0), hexByte(h, 2), hexByte(h, 4), 1.0f};
    }
    if (h.size() == 8) {
        return {hexByte(h, 2), hexByte(h, 4), hexByte(h, 6), hexByte(h, 0)};
    }
    return fallback;
}

inline std::wstring utf8ToWide(const std::string& s) {
    if (s.empty()) return {};
    int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0);
    if (n <= 0) return {};
    std::wstring w(static_cast<size_t>(n), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), w.data(), n);
    return w;
}

inline std::string wideToUtf8(const std::wstring& w) {
    if (w.empty()) return {};
    int n = WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), nullptr, 0, nullptr, nullptr);
    if (n <= 0) return {};
    std::string s(static_cast<size_t>(n), '\0');
    WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), s.data(), n, nullptr, nullptr);
    return s;
}

inline float clampf(float v, float lo, float hi) {
    return (v < lo) ? lo : ((v > hi) ? hi : v);
}

inline float clamp01(float v) {
    return clampf(v, 0.0f, 1.0f);
}

// Smooth C1 partition-of-unity focus weight matching WallpaperViews.qml
inline float focusWeight(float u) {
    float a = std::fabs(u);
    if (a >= 1.0f) return 0.0f;
    float t = 1.0f - a;
    return t * t * (3.0f - 2.0f * t);
}

struct PickerItem {
    std::string kind;          // "static" | "we" | "wallhaven" | "we_workshop"
    std::string id;
    std::string norm;
    std::string title;
    std::string badge;
    std::string weType;        // "scene" | "video" | "web" | "application"
    std::string fastThumbPath; // local path or URL
    std::string hdPreviewPath; // local path or URL
    std::string videoPath;     // local MP4/video path (WE video source or WGC _clip.mp4)
    std::string openDir;
    std::string wsId;
    std::string whId;
    bool isLive = false;
    bool isCurrent = false;
    bool isFavorite = false;
};

struct LayoutPreset {
    std::string id;
    std::string name;
    bool builtin = false;
    std::string viewMode = "slices";
    std::string slicePreset = "M";
    int sliceSkew = 28;
    bool sliceRoundCorners = true;
    int hexRadius = 108;
    bool hexArc = true;
};

struct PickerSnapshot {
    int screenX = 0;
    int screenY = 32;
    int screenW = 1920;
    int screenH = 1048;
    float dpr = 1.0f;

    int selectedIndex = 0;
    std::string currentWallpaperNorm;
    std::string viewMode = "slices";
    int sliceSkew = 28;
    bool sliceRoundCorners = true;
    std::string slicePreset = "M";
    int hexRadius = 108;
    bool hexArc = true;

    ColorRGBA accentColor = {0.55f, 0.72f, 1.0f, 1.0f};
    ColorRGBA textOnAccent = {0.06f, 0.08f, 0.12f, 1.0f};
    std::string fontFamily = "Google Sans Flex";

    int screenCount = 1;
    int pickerTargetMonitor = -1;
    std::vector<int> lockedMonitors;
    std::vector<std::string> desktopSources;
    std::vector<LayoutPreset> layoutPresets;
    std::string toast;
    bool loading = false;

    std::vector<PickerItem> items;

    bool isMonitorLocked(int idx) const {
        return std::find(lockedMonitors.begin(), lockedMonitors.end(), idx) != lockedMonitors.end();
    }
    bool allMonitorsLocked() const {
        int n = std::max(1, screenCount);
        for (int i = 0; i < n; ++i) {
            if (!isMonitorLocked(i)) return false;
        }
        return true;
    }
    bool hasSource(const std::string& src) const {
        return std::find(desktopSources.begin(), desktopSources.end(), src) != desktopSources.end();
    }
};

inline bool parseSnapshotJson(const json::Value& v, PickerSnapshot& out, bool partialUpdate) {
    if (!v.isObject()) return false;
    if (const auto* sr = v.get("screenRect"); sr && sr->isObject()) {
        out.screenX = sr->i32("x", out.screenX);
        out.screenY = sr->i32("y", out.screenY);
        out.screenW = std::max(320, sr->i32("width", out.screenW));
        out.screenH = std::max(240, sr->i32("height", out.screenH));
    }
    if (v.get("dpr")) out.dpr = clampf(static_cast<float>(v.num("dpr", out.dpr)), 1.0f, 4.0f);
    if (v.get("selectedIndex")) out.selectedIndex = v.i32("selectedIndex", out.selectedIndex);
    if (v.get("currentWallpaperNorm")) out.currentWallpaperNorm = v.str("currentWallpaperNorm", out.currentWallpaperNorm);
    if (v.get("viewMode")) out.viewMode = v.str("viewMode", out.viewMode);
    if (v.get("sliceSkew")) out.sliceSkew = std::clamp(v.i32("sliceSkew", out.sliceSkew), 8, 60);
    if (v.get("sliceRoundCorners")) out.sliceRoundCorners = v.boolean("sliceRoundCorners", out.sliceRoundCorners);
    if (v.get("slicePreset")) out.slicePreset = v.str("slicePreset", out.slicePreset);
    if (v.get("hexRadius")) out.hexRadius = std::clamp(v.i32("hexRadius", out.hexRadius), 74, 155);
    if (v.get("hexArc")) out.hexArc = v.boolean("hexArc", out.hexArc);
    if (v.get("accentColor")) out.accentColor = parseHexColor(v.str("accentColor"), out.accentColor);
    if (v.get("textOnAccentColor")) out.textOnAccent = parseHexColor(v.str("textOnAccentColor"), out.textOnAccent);
    if (v.get("fontFamily")) {
        auto ff = v.str("fontFamily");
        if (!ff.empty()) out.fontFamily = ff;
    }
    if (v.get("screenCount")) out.screenCount = std::max(1, v.i32("screenCount", out.screenCount));
    if (v.get("pickerTargetMonitor")) out.pickerTargetMonitor = v.i32("pickerTargetMonitor", out.pickerTargetMonitor);
    if (v.get("toast")) out.toast = v.str("toast", "");
    if (v.get("loading")) out.loading = v.boolean("loading", false);

    if (const auto* lm = v.get("lockedMonitors"); lm && lm->isArray()) {
        out.lockedMonitors.clear();
        for (const auto& e : lm->a) {
            if (e.isNumber()) out.lockedMonitors.push_back(static_cast<int>(std::llround(e.n)));
        }
    }
    if (const auto* ds = v.get("desktopSources"); ds && ds->isArray()) {
        out.desktopSources.clear();
        for (const auto& e : ds->a) {
            if (e.isString()) out.desktopSources.push_back(e.s);
        }
    }
    if (const auto* lp = v.get("layoutPresets"); lp && lp->isArray()) {
        out.layoutPresets.clear();
        for (const auto& e : lp->a) {
            if (!e.isObject()) continue;
            LayoutPreset p;
            p.id = e.str("id");
            p.name = e.str("name");
            p.builtin = e.boolean("builtin", false);
            p.viewMode = e.str("viewMode", "slices");
            p.slicePreset = e.str("slicePreset", "M");
            p.sliceSkew = e.i32("sliceSkew", 28);
            p.sliceRoundCorners = e.boolean("sliceRoundCorners", true);
            p.hexRadius = e.i32("hexRadius", 108);
            p.hexArc = e.boolean("hexArc", true);
            if (!p.id.empty()) out.layoutPresets.push_back(std::move(p));
        }
    }
    if (const auto* items = v.get("items"); items && items->isArray()) {
        out.items.clear();
        out.items.reserve(items->a.size());
        for (const auto& e : items->a) {
            if (!e.isObject()) continue;
            PickerItem it;
            it.kind = e.str("kind", "static");
            it.id = e.str("id");
            it.norm = e.str("norm");
            it.title = e.str("title");
            it.badge = e.str("badge");
            it.weType = e.str("weType");
            it.fastThumbPath = e.str("fastThumbPath");
            it.hdPreviewPath = e.str("hdPreviewPath");
            it.videoPath = e.str("videoPath");
            it.openDir = e.str("openDir");
            it.wsId = e.str("wsId");
            it.whId = e.str("whId");
            it.isLive = e.boolean("isLive", false);
            it.isCurrent = e.boolean("isCurrent", false);
            it.isFavorite = e.boolean("isFavorite", false);
            out.items.push_back(std::move(it));
        }
    } else if (!partialUpdate) {
        out.items.clear();
    }
    return true;
}

// Single card draw descriptor generated by the layout engine and consumed by D3D11 renderer
struct CardDrawCmd {
    enum class ShapeKind : int {
        RoundedRect = 0,
        Parallelogram = 1,
        Hexagon = 2,
        ConvexPoly = 3
    };

    int itemIndex = -1;
    ShapeKind shape = ShapeKind::RoundedRect;

    // Logical screen-space bounding box in pixels (relative to window top-left)
    float x = 0.0f;
    float y = 0.0f;
    float w = 0.0f;
    float h = 0.0f;

    // Optional 3D rotation around card center (degrees) + uniform scale
    float rotXDeg = 0.0f;
    float rotYDeg = 0.0f;
    float rotZDeg = 0.0f;
    float scale = 1.0f;

    // Shape params
    float cornerRadius = 14.0f;
    float skewPx = 0.0f;

    // Convex polygon vertices in local card coordinates [0..w, 0..h], CCW or CW (up to 12)
    int polyCount = 0;
    std::array<float, 24> polyXY{}; // x0,y0,x1,y1,...

    // Media & shading
    float parallaxX = 0.0f;      // [-1..1] for depth view
    float opacity = 1.0f;
    float dimOpacity = 0.0f;
    float borderWidth = 1.2f;
    ColorRGBA borderColor = {1, 1, 1, 0.22f};
    bool hasShadow = false;
    float shadowOffsetY = 8.0f;
    float shadowAlpha = 0.32f;

    // Ordering & focus flags
    float zOrder = 0.0f;
    float focusAmt = 0.0f;
    float badgeAlpha = 0.0f;
    bool isFocused = false;
    bool allowVideo = false;
    bool allowHiRes = false;
    bool isCurrent = false;
    bool isRadialFullScreenUv = false; // radial wedges sample full-window cover UV!
    float radialWinW = 0.0f;
    float radialWinH = 0.0f;
};
