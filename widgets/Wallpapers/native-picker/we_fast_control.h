#pragma once

#include <string>

#include "json_mini.h"

namespace we_fast {

// Capture the live Wallpaper Engine desktop window (WPELiveWallpaper / WPEVideoWallpaper)
// directly to a JPEG file via PrintWindow + WIC (~12-25ms, zero process spawn),
// and cache its 16x9 RGB fingerprint in memory for subsequent apply-we calls.
json::Value handleCaptureDesktop(const json::Value& req);

// Ultra-fast resident Wallpaper Engine switch:
// - Fires wallpaper64.exe -control openWallpaper on millisecond 1 (zero CLR / PS cold start)
// - Computes/uses cached 16x9 fingerprints in parallel while WE loads
// - Tight 18ms live-frame settle detection (or immediate return when skipSettle=true)
json::Value handleApplyWe(const json::Value& req);

} // namespace we_fast
