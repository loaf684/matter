r"""
subject-cutout.py — Fast subject-segmentation, crisp frame extraction, ink sketch,
24x14 aspect-cover RGB color grids, multi-modal Smart Auto transition matcher,
and live desktop capture helper for `matter`.

Modes:
  --prepare <imagePath>  Compute (or return cached) crisp _frame.png, foreground
                         _cutout.png, ink _sketch.png, bbox, vivid accent color,
                         24x14 colorGrid, and top-3 Smart Auto recommendations.
  --old <oldImagePath>   Optional: also return oldColorGrid (24x14) in-process.
  --title <str>          Optional: wallpaper title metadata for Smart Auto.
  --tags <str>           Optional: comma/space tags metadata for Smart Auto.
  --animated             Hint that target is an animated Wallpaper Engine scene.
  --recent <csv>         Optional: recent auto modes to avoid repeating.
  --aspect <float>       Target screen aspect ratio for cover-cropped colorGrid.
  --capture <outPath>    Capture current primary desktop JPEG + 24x14 colorGrid.
  --grid <imagePath>     Standalone fast 24x14 colorGrid extraction.
"""

import argparse
import concurrent.futures
import hashlib
import http.server
import json
import math
import os
import queue
import re
import secrets
import subprocess
import sys
import threading
import time
import urllib.parse
import urllib.request

os.environ.setdefault("OMP_NUM_THREADS", "4")


def data_root() -> str:
    local = os.environ.get("LOCALAPPDATA") or os.path.expanduser("~")
    root = os.path.join(local, "YASB", "data", "Wallpapers")
    os.makedirs(root, exist_ok=True)
    return root


def cache_dir() -> str:
    d = os.path.join(data_root(), "subject_cache")
    os.makedirs(d, exist_ok=True)
    return d


def models_dir() -> str:
    d = os.path.join(data_root(), "models")
    os.makedirs(d, exist_ok=True)
    return d


def clamp01(v: float) -> float:
    if v < 0.0:
        return 0.0
    if v > 1.0:
        return 1.0
    return float(v)


def worker_state_path() -> str:
    return os.path.join(data_root(), "subject_worker.json")


def cache_index_path() -> str:
    return os.path.join(cache_dir(), "index.json")


def _unique_tmp(path: str, suffix: str = "tmp") -> str:
    return f"{path}.{os.getpid()}.{threading.get_ident()}.{suffix}"


def _cleanup_tmp(tmp: str) -> None:
    if tmp and os.path.exists(tmp):
        try:
            os.remove(tmp)
        except Exception:
            pass


_CACHE_INDEX_LOCK = threading.Lock()
_KEY_LOCKS_GUARD = threading.Lock()
_KEY_LOCKS: dict = {}


def _get_key_lock(key: str) -> threading.Lock:
    with _KEY_LOCKS_GUARD:
        lk = _KEY_LOCKS.get(key)
        if lk is None:
            if len(_KEY_LOCKS) > 256:
                for k in [k for k, v in _KEY_LOCKS.items() if not v.locked()]:
                    _KEY_LOCKS.pop(k, None)
            lk = threading.Lock()
            _KEY_LOCKS[key] = lk
        return lk


_WIN32_LOCK = threading.Lock()
_WIN32_CACHE = None


def _get_win32():
    global _WIN32_CACHE
    if _WIN32_CACHE is not None:
        return _WIN32_CACHE
    with _WIN32_LOCK:
        if _WIN32_CACHE is not None:
            return _WIN32_CACHE
        import ctypes
        from ctypes import wintypes

        user32 = ctypes.WinDLL("user32", use_last_error=True)
        gdi32 = ctypes.WinDLL("gdi32", use_last_error=True)
        kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)

        MONENUMPROC = ctypes.WINFUNCTYPE(
            wintypes.BOOL, wintypes.HMONITOR, wintypes.HDC, ctypes.POINTER(wintypes.RECT), wintypes.LPARAM
        )
        WNDENUMPROC = ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HWND, wintypes.LPARAM)

        try:
            user32.SetProcessDpiAwarenessContext.argtypes = [ctypes.c_void_p]
            user32.SetProcessDpiAwarenessContext.restype = wintypes.BOOL
        except Exception:
            pass
        user32.EnumDisplayMonitors.argtypes = [
            wintypes.HDC,
            ctypes.POINTER(wintypes.RECT),
            MONENUMPROC,
            wintypes.LPARAM,
        ]
        user32.EnumDisplayMonitors.restype = wintypes.BOOL
        user32.IsWindowVisible.argtypes = [wintypes.HWND]
        user32.IsWindowVisible.restype = wintypes.BOOL
        user32.GetClassNameW.argtypes = [wintypes.HWND, wintypes.LPWSTR, ctypes.c_int]
        user32.GetClassNameW.restype = ctypes.c_int
        user32.GetWindowRect.argtypes = [wintypes.HWND, ctypes.POINTER(wintypes.RECT)]
        user32.GetWindowRect.restype = wintypes.BOOL
        user32.EnumChildWindows.argtypes = [wintypes.HWND, WNDENUMPROC, wintypes.LPARAM]
        user32.EnumChildWindows.restype = wintypes.BOOL
        user32.EnumWindows.argtypes = [WNDENUMPROC, wintypes.LPARAM]
        user32.EnumWindows.restype = wintypes.BOOL
        user32.GetParent.argtypes = [wintypes.HWND]
        user32.GetParent.restype = wintypes.HWND
        user32.FindWindowExW.argtypes = [wintypes.HWND, wintypes.HWND, wintypes.LPCWSTR, wintypes.LPCWSTR]
        user32.FindWindowExW.restype = wintypes.HWND
        user32.GetDC.argtypes = [wintypes.HWND]
        user32.GetDC.restype = wintypes.HDC
        user32.ReleaseDC.argtypes = [wintypes.HWND, wintypes.HDC]
        user32.ReleaseDC.restype = ctypes.c_int
        user32.PrintWindow.argtypes = [wintypes.HWND, wintypes.HDC, wintypes.UINT]
        user32.PrintWindow.restype = wintypes.BOOL

        gdi32.CreateCompatibleDC.argtypes = [wintypes.HDC]
        gdi32.CreateCompatibleDC.restype = wintypes.HDC
        gdi32.CreateCompatibleBitmap.argtypes = [wintypes.HDC, ctypes.c_int, ctypes.c_int]
        gdi32.CreateCompatibleBitmap.restype = wintypes.HBITMAP
        gdi32.SelectObject.argtypes = [wintypes.HDC, wintypes.HGDIOBJ]
        gdi32.SelectObject.restype = wintypes.HGDIOBJ
        gdi32.DeleteObject.argtypes = [wintypes.HGDIOBJ]
        gdi32.DeleteObject.restype = wintypes.BOOL
        gdi32.DeleteDC.argtypes = [wintypes.HDC]
        gdi32.DeleteDC.restype = wintypes.BOOL
        gdi32.GetDIBits.argtypes = [
            wintypes.HDC,
            wintypes.HBITMAP,
            wintypes.UINT,
            wintypes.UINT,
            ctypes.c_void_p,
            ctypes.c_void_p,
            wintypes.UINT,
        ]
        gdi32.GetDIBits.restype = ctypes.c_int

        kernel32.OpenProcess.argtypes = [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD]
        kernel32.OpenProcess.restype = wintypes.HANDLE
        kernel32.GetExitCodeProcess.argtypes = [wintypes.HANDLE, ctypes.POINTER(wintypes.DWORD)]
        kernel32.GetExitCodeProcess.restype = wintypes.BOOL
        kernel32.CloseHandle.argtypes = [wintypes.HANDLE]
        kernel32.CloseHandle.restype = wintypes.BOOL
        kernel32.CreateMutexW.argtypes = [ctypes.c_void_p, wintypes.BOOL, wintypes.LPCWSTR]
        kernel32.CreateMutexW.restype = wintypes.HANDLE
        kernel32.ReleaseMutex.argtypes = [wintypes.HANDLE]
        kernel32.ReleaseMutex.restype = wintypes.BOOL

        _WIN32_CACHE = (user32, gdi32, kernel32, MONENUMPROC, WNDENUMPROC)
        return _WIN32_CACHE


def ensure_rmbg14_fp16() -> str:
    path = os.path.join(models_dir(), "rmbg14_fp16.onnx")
    if os.path.isfile(path) and os.path.getsize(path) > 50_000_000:
        return path
    url = "https://huggingface.co/briaai/RMBG-1.4/resolve/main/onnx/model_fp16.onnx"
    tmp = _unique_tmp(path, "part")
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "YASB-Matter/1.0"})
        with urllib.request.urlopen(req, timeout=60) as resp, open(tmp, "wb") as out:
            while True:
                chunk = resp.read(524288)
                if not chunk:
                    break
                out.write(chunk)
        if os.path.getsize(tmp) > 50_000_000:
            os.replace(tmp, path)
            return path
    except Exception:
        pass
    finally:
        _cleanup_tmp(tmp)
    return ""


def ensure_rmbg14() -> str:
    path = os.path.join(models_dir(), "rmbg14_q8.onnx")
    if os.path.isfile(path) and os.path.getsize(path) > 20_000_000:
        return path
    url = "https://huggingface.co/briaai/RMBG-1.4/resolve/main/onnx/model_quantized.onnx"
    tmp = _unique_tmp(path, "part")
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "YASB-Matter/1.0"})
        with urllib.request.urlopen(req, timeout=45) as resp, open(tmp, "wb") as out:
            while True:
                chunk = resp.read(262144)
                if not chunk:
                    break
                out.write(chunk)
        if os.path.getsize(tmp) > 20_000_000:
            os.replace(tmp, path)
            return path
    except Exception:
        pass
    finally:
        _cleanup_tmp(tmp)
    return ""


def ensure_u2netp() -> str:
    path = os.path.join(models_dir(), "u2netp.onnx")
    if os.path.isfile(path) and os.path.getsize(path) > 1_000_000:
        return path
    url = "https://github.com/danielgatis/rembg/releases/download/v0.0.0/u2netp.onnx"
    tmp = _unique_tmp(path, "part")
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "YASB-Matter/1.0"})
        with urllib.request.urlopen(req, timeout=15) as resp, open(tmp, "wb") as out:
            while True:
                chunk = resp.read(131072)
                if not chunk:
                    break
                out.write(chunk)
        if os.path.getsize(tmp) > 1_000_000:
            os.replace(tmp, path)
            return path
    except Exception:
        pass
    finally:
        _cleanup_tmp(tmp)
    return ""


def _rebuild_cache_index_unlocked() -> None:
    """Write lightweight sourcePath->metaFile index so QML hits disk cache in <0.5ms without Python."""
    d = cache_dir()
    by_source = {}
    tmp = ""
    try:
        entries = []
        for fn in os.listdir(d):
            if not fn.endswith(".json") or fn == "index.json":
                continue
            fp = os.path.join(d, fn)
            try:
                entries.append((os.path.getmtime(fp), fn, fp))
            except Exception:
                continue
        entries.sort()
        for _, fn, fp in entries:
            try:
                with open(fp, "r", encoding="utf-8") as f:
                    rec = json.load(f)
                src = rec.get("sourcePath")
                cp = rec.get("cutoutPath")
                if src and cp and os.path.isfile(cp):
                    by_source[os.path.abspath(src).lower()] = fn
            except Exception:
                continue
        idx_path = cache_index_path()
        tmp = _unique_tmp(idx_path)
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump({"version": 5, "bySource": by_source}, f, ensure_ascii=True)
        os.replace(tmp, idx_path)
    except Exception:
        pass
    finally:
        _cleanup_tmp(tmp)


def rebuild_cache_index() -> None:
    with _CACHE_INDEX_LOCK:
        _rebuild_cache_index_unlocked()


_CONFIG_LOCK = threading.Lock()
_DEFAULT_SUBJECT_CONFIG = {
    "devicePref": "auto",          # "auto" | "dgpu" | "igpu" | "cpu"
    "pausePrewarmOnBattery": True,
    "cacheMaxItems": 128,
    "cacheMaxMB": 128,
}


def subject_config_path() -> str:
    return os.path.join(data_root(), "subject_config.json")


def load_subject_config() -> dict:
    cfg = dict(_DEFAULT_SUBJECT_CONFIG)
    p = subject_config_path()
    try:
        if os.path.isfile(p):
            with open(p, "r", encoding="utf-8") as f:
                raw = json.load(f)
            if isinstance(raw, dict):
                pref = str(raw.get("devicePref") or "auto").strip().lower()
                if pref in ("auto", "dgpu", "igpu", "cpu"):
                    cfg["devicePref"] = pref
                if "pausePrewarmOnBattery" in raw:
                    cfg["pausePrewarmOnBattery"] = bool(raw.get("pausePrewarmOnBattery"))
                if "cacheMaxItems" in raw:
                    cfg["cacheMaxItems"] = max(24, min(1000, int(raw.get("cacheMaxItems") or 128)))
                if "cacheMaxMB" in raw:
                    cfg["cacheMaxMB"] = max(32, min(2048, int(raw.get("cacheMaxMB") or 128)))
    except Exception:
        pass
    return cfg


def save_subject_config(patch: dict) -> dict:
    with _CONFIG_LOCK:
        cfg = load_subject_config()
        if isinstance(patch, dict):
            if "devicePref" in patch:
                pref = str(patch.get("devicePref") or "auto").strip().lower()
                if pref in ("auto", "dgpu", "igpu", "cpu"):
                    cfg["devicePref"] = pref
            if "pausePrewarmOnBattery" in patch:
                cfg["pausePrewarmOnBattery"] = bool(patch.get("pausePrewarmOnBattery"))
            if "cacheMaxItems" in patch:
                cfg["cacheMaxItems"] = max(24, min(1000, int(patch.get("cacheMaxItems") or 128)))
            if "cacheMaxMB" in patch:
                cfg["cacheMaxMB"] = max(32, min(2048, int(patch.get("cacheMaxMB") or 128)))
        p = subject_config_path()
        tmp = _unique_tmp(p)
        try:
            with open(tmp, "w", encoding="utf-8") as f:
                json.dump(cfg, f, ensure_ascii=True)
            os.replace(tmp, p)
        except Exception:
            pass
        finally:
            _cleanup_tmp(tmp)
        return cfg


def get_power_status() -> dict:
    """Query Win32 GetSystemPowerStatus so hybrid laptops don't wake the dGPU on battery."""
    try:
        import ctypes

        class SYSTEM_POWER_STATUS(ctypes.Structure):
            _fields_ = [
                ("ACLineStatus", ctypes.c_ubyte),
                ("BatteryFlag", ctypes.c_ubyte),
                ("BatteryLifePercent", ctypes.c_ubyte),
                ("SystemStatusFlag", ctypes.c_ubyte),
                ("BatteryLifeTime", ctypes.c_ulong),
                ("BatteryFullLifeTime", ctypes.c_ulong),
            ]

        st = SYSTEM_POWER_STATUS()
        _, _, k32, _, _ = _get_win32()
        if k32.GetSystemPowerStatus(ctypes.byref(st)):
            ac = int(st.ACLineStatus)
            on_bat = (ac == 0)
            pct = int(st.BatteryLifePercent)
            if pct > 100:
                pct = -1
            return {
                "onBattery": on_bat,
                "acLine": ac,
                "batteryPercent": pct,
                "batterySaver": bool(st.SystemStatusFlag & 1),
            }
    except Exception:
        pass
    return {"onBattery": False, "acLine": 1, "batteryPercent": -1, "batterySaver": False}


def get_cache_stats() -> dict:
    d = cache_dir()
    items = 0
    total_bytes = 0
    try:
        for fn in os.listdir(d):
            if fn.endswith("_cutout_fast.bmp"):
                continue
            fp = os.path.join(d, fn)
            if os.path.isfile(fp):
                total_bytes += os.path.getsize(fp)
                if fn.endswith(".json") and fn != "index.json":
                    items += 1
    except Exception:
        pass
    return {"items": items, "bytes": total_bytes, "mb": round(total_bytes / (1024.0 * 1024.0), 1)}


def prune_cache(keep_prefix: str, max_items: int = None, max_bytes: int = None):
    cfg = load_subject_config()
    if max_items is None:
        max_items = int(cfg.get("cacheMaxItems", 128))
    if max_bytes is None:
        max_bytes = int(cfg.get("cacheMaxMB", 128)) * 1024 * 1024
    d = cache_dir()
    now = time.time()
    all_exts = (
        ".json",
        "_frame.jpg",
        "_frame.png",
        "_cutout.webp",
        "_cutout.png",
        "_cutout_fast.bmp",
        "_sketch.jpg",
        "_sketch.png",
    )
    with _CACHE_INDEX_LOCK:
        try:
            metas = []
            valid_prefixes = set()
            for fn in os.listdir(d):
                if not fn.endswith(".json") or fn == "index.json":
                    continue
                fp = os.path.join(d, fn)
                pref = fn[:-5]
                # Drop stale metadata records whose cutout file is missing (e.g. legacy PNG->WebP migration)
                cut_webp = os.path.join(d, pref + "_cutout.webp")
                if pref != keep_prefix and not os.path.isfile(cut_webp):
                    try:
                        os.remove(fp)
                    except Exception:
                        pass
                    continue
                valid_prefixes.add(pref)
                try:
                    metas.append((os.path.getmtime(fp), pref))
                except Exception:
                    pass
            # Remove orphaned asset files, legacy PNG assets, stale tmp files, and any leftover transient BMP files.
            # Never touch files <15s old so concurrent in-flight prep threads can never race with prune_cache!
            for fn in os.listdir(d):
                if fn.endswith(".json"):
                    continue
                pref = fn.split("_", 1)[0]
                fp = os.path.join(d, fn)
                if fn.endswith("_cutout_fast.bmp"):
                    try:
                        os.remove(fp)
                    except Exception:
                        pass
                    continue
                try:
                    if (now - os.path.getmtime(fp)) < 15.0:
                        continue
                except Exception:
                    continue
                if pref not in valid_prefixes or fn.endswith(("_frame.png", "_sketch.png", "_cutout.png", ".tmp")):
                    try:
                        os.remove(fp)
                    except Exception:
                        pass
            metas.sort()
            while len(metas) > max_items:
                _, prefix = metas.pop(0)
                if prefix == keep_prefix:
                    continue
                for ext in all_exts:
                    p = os.path.join(d, prefix + ext)
                    if os.path.exists(p):
                        try:
                            os.remove(p)
                        except Exception:
                            pass

            def _dir_bytes():
                tot = 0
                for fn in os.listdir(d):
                    if fn.endswith("_cutout_fast.bmp"):
                        continue
                    fp = os.path.join(d, fn)
                    if os.path.isfile(fp):
                        tot += os.path.getsize(fp)
                return tot

            while len(metas) > 1 and _dir_bytes() > max_bytes:
                _, prefix = metas.pop(0)
                if prefix == keep_prefix:
                    continue
                for ext in all_exts:
                    p = os.path.join(d, prefix + ext)
                    if os.path.exists(p):
                        try:
                            os.remove(p)
                        except Exception:
                            pass
            # Also sweep orphaned transition_old_*.tmp files left in data_root() by timeout-killed captures
            root_dir = data_root()
            for fn in os.listdir(root_dir):
                if fn.startswith("transition_old_") and fn.endswith(".tmp"):
                    fp = os.path.join(root_dir, fn)
                    try:
                        if os.path.isfile(fp) and (now - os.path.getmtime(fp)) > 30.0:
                            os.remove(fp)
                    except OSError:
                        pass
        except Exception:
            pass
        _rebuild_cache_index_unlocked()


# ── Pure-Python Stdlib Multi-Modal Smart Auto Scorer (<0.2ms, zero CV imports) ──

_LEXICON = {
    "cyber_neon": (
        "cyberpunk", "neon", "synthwave", "retrowave", "vaporwave", "outrun",
        "glitch", "matrix", "sci-fi", "scifi", "mecha", "cyber", "hud",
        "hologram", "holographic", "tron", "futuristic", "edgerunners", "blade runner",
        "tech", "circuit", "laser", "led", "night city", "hacker",
    ),
    "pixel_retro": (
        "pixel", "pixel art", "pixelart", "8-bit", "8bit", "16-bit", "16bit",
        "retro", "arcade", "sprite", "voxel", "gameboy", "nes", "snes", "chiptune",
    ),
    "space_cosmos": (
        "space", "galaxy", "nebula", "cosmos", "cosmic", "planet", "astronaut",
        "stars", "starry", "starfield", "black hole", "blackhole", "moon", "lunar",
        "eclipse", "aurora", "milky way", "universe", "interstellar", "saturn", "comet",
    ),
    "water_ocean": (
        "ocean", "sea", "water", "underwater", "wave", "waves", "beach", "rain",
        "rainy", "lake", "river", "waterfall", "aquarium", "coral", "whale",
        "coast", "shore", "surf", "tide", "ice", "glacier", "submerged", "ripple",
    ),
    "sakura_floral": (
        "sakura", "cherry blossom", "blossom", "petal", "petals", "hanami",
        "flower", "flowers", "floral", "rose", "lotus", "spring", "bloom", "lily",
    ),
    "fire_sunset": (
        "fire", "flame", "flames", "lava", "volcano", "ember", "embers", "inferno",
        "sunset", "sunrise", "golden hour", "desert", "dunes", "sunlit", "autumn",
        "fall", "sun", "solar", "amber", "dusk", "horizon", "warm",
    ),
    "nature_wind": (
        "forest", "nature", "tree", "trees", "leaves", "meadow", "mountain",
        "mountains", "landscape", "wind", "ghibli", "clouds", "sky", "snow",
        "winter", "valley", "field", "woods", "scenery", "hill", "jungle", "grass",
    ),
    "monochrome_ink": (
        "sketch", "manga", "ink", "lineart", "line art", "monochrome",
        "black and white", "b&w", "sumi-e", "sumie", "watercolor", "drawing",
        "ukiyo-e", "ukiyoe", "pencil", "charcoal", "calligraphy", "wash", "grayscale",
    ),
    "architecture": (
        "city", "cityscape", "architecture", "building", "buildings", "street",
        "tokyo", "shibuya", "kyoto", "train", "station", "interior", "room",
        "bridge", "geometric", "minimalist", "minimal", "modern", "skyscraper", "alley",
    ),
    "dark_gothic": (
        "dark", "smoke", "fog", "mist", "horror", "gothic", "shadow", "shadows",
        "skull", "halloween", "noir", "abyss", "void", "demon", "grim", "souls",
        "bloodborne", "elden", "phantom", "eclipse", "haunted",
    ),
    "vortex_storm": (
        "storm", "tornado", "vortex", "whirlpool", "spiral", "portal", "maelstrom",
        "thunder", "lightning", "cyclone", "tempest", "hurricane", "swirl",
    ),
    "romance_cute": (
        "love", "heart", "romance", "romantic", "cute", "kawaii", "pastel",
        "valentine", "dreamy", "cozy", "lofi", "lo-fi", "chill", "sweet", "pink",
    ),
    "abstract_vivid": (
        "abstract", "fractal", "psychedelic", "colorful", "crystal", "prism",
        "kaleidoscope", "fluid", "3d", "render", "shader", "geometric", "polygon",
        "rainbow", "gradient", "aurora", "vivid",
    ),
    "character_hero": (
        "character", "anime", "portrait", "girl", "boy", "woman", "man",
        "warrior", "samurai", "knight", "hero", "vtuber", "genshin", "honkai",
        "star rail", "zenless", "miku", "hatsune", "hu tao", "raiden", "furina",
        "frieren", "nier", "2b", "eva", "chainsaw", "jujutsu", "naruto", "bleach",
        "one piece", "pokemon", "car", "supercar", "porsche", "gtr", "jdm", "dragon",
        "cat", "wolf", "fox", "waifu", "cosplay", "figurine", "mecha", "gundam",
    ),
}

_MODE_FAMILY = {
    "subject-scan": "subject",
    "photo-cutout": "subject",
    "pop-out": "subject",
    "punch-in": "subject",
    "tape": "subject",
    "drawing": "sketch",
    "edge-transition": "sketch",
    "colouring-book": "sketch",
    "cel-layers": "sketch",
    "sand-bloom": "sand",
    "sand-maelstrom": "sand",
    "sand-murmuration": "sand",
    "sand-galaxy": "sand",
    "sand-globe": "sand",
    "sand-tornado": "sand",
    "sand-helix": "sand",
    "sand-mobius": "sand",
    "glitch-displace": "glitch",
    "chromatic-bloom": "glitch",
    "hyperspeed": "glitch",
    "liquid-ripple": "liquid",
    "wave-warp": "liquid",
    "rain-window": "liquid",
    "heat-melt": "liquid",
    "ink-splash": "organic",
    "inkwell-drop": "organic",
    "paper-heart": "organic",
    "slat-turn": "architectural",
    "sunlit-arcade": "architectural",
    "crop-relay": "architectural",
    "pixelate": "pixel",
    "pixelfade-wave": "pixel",
    "voronoi-shatter": "vivid_geo",
    "polar-function": "vivid_geo",
    "mosaic-tumble": "vivid_geo",
    "iris": "atmospheric",
    "smoke": "atmospheric",
    "cloudburst": "atmospheric",
    "soft-warp-fade": "atmospheric",
}


def parse_metadata_signals(title: str, tags: str, source_path: str) -> dict:
    parts = []
    if title:
        parts.append(str(title))
    if tags:
        parts.append(str(tags))
    if not title and source_path:
        stem = os.path.splitext(os.path.basename(source_path))[0]
        # Ignore meaningless hash/ID stems like wallhaven-abc123 or preview
        low_stem = stem.lower()
        if (
            low_stem not in ("preview", "wallpaper", "image", "thumb", "cover")
            and not re.fullmatch(r"(wallhaven[-_])?[a-z0-9]{5,8}", low_stem)
            and not re.fullmatch(r"\d+", low_stem)
        ):
            parts.append(re.sub(r"[_\-.]+", " ", stem))

    blob = " " + re.sub(r"[^a-z0-9&\-]+", " ", " ".join(parts).lower()) + " "
    out = {}
    for theme, kws in _LEXICON.items():
        hits = 0
        for kw in kws:
            if f" {kw} " in blob:
                hits += 1
        out[theme] = min(1.0, hits * 0.62) if hits > 0 else 0.0
    return out


def score_transitions(
    cv_m: dict,
    title: str = "",
    tags: str = "",
    is_animated: bool = False,
    recent: list = None,
    source_path: str = "",
) -> dict:
    """
    Pure-Python multi-modal scorer combining U2Net foreground quality,
    rich OpenCV/HSV/spatial metrics, and title/tag semantic weights.
    Returns top-3 family-diverse recommendations + anti-repeat winner.
    """
    m = cv_m or {}
    meta = parse_metadata_signals(title, tags, source_path)

    sub = float(m.get("subject_score", 0.0))
    emblem = bool(m.get("is_floating_emblem", False))
    portrait = bool(m.get("is_portrait_hero", False))
    dark = float(m.get("dark_ratio", 0.0))
    bright = float(m.get("bright_ratio", 0.0))
    vivid = float(m.get("vivid_ratio", 0.0))
    warm = float(m.get("warm_ratio", 0.0))
    fire = float(m.get("fire_sunset_ratio", 0.0))
    gold = float(m.get("gold_sun_ratio", 0.0))
    blue = float(m.get("cool_blue_ratio", 0.0))
    green = float(m.get("nature_green_ratio", 0.0))
    hue_div = float(m.get("hue_diversity", 0.0))
    sky = float(m.get("sky_score", 0.0))
    water = float(m.get("water_score", 0.0))
    night_sky = float(m.get("night_sky_score", 0.0))
    neon = float(m.get("neon_score", 0.0))
    sakura = float(m.get("sakura_score", 0.0))
    mono = float(m.get("monochrome_score", 0.0))
    ink = float(m.get("ink_sketch_score", 0.0))
    noir = float(m.get("noir_mood_score", 0.0))
    pixel = float(m.get("pixel_art_score", 0.0))
    arch = float(m.get("arch_score", 0.0))
    illus = float(m.get("illustration_score", 0.0))
    radial = float(m.get("radial_glow", 0.0))
    edge = float(m.get("edge_density", 0.0))
    m_val = float(m.get("mean_val", 0.5))

    candidates = []

    def add(mode: str, score: float, reason: str):
        if score > 0.05:
            candidates.append((mode, round(float(score), 4), reason))

    # ── 1) SUBJECT MODES (strictly gated by real U2Net subject quality) ──
    if sub >= 0.36:
        anim_b = 0.14 if is_animated else 0.0
        cyber_b = 0.18 * max(neon, meta["cyber_neon"])
        dark_b = 0.12 * dark
        char_b = 0.16 * meta["character_hero"]
        scan_score = 0.50 * sub + 0.16 * (1.0 if portrait else 0.35) + anim_b + cyber_b + dark_b + char_b
        scan_reason = (
            "Animated neon hero subject" if (is_animated and max(neon, meta["cyber_neon"]) > 0.35)
            else "Animated character scene" if is_animated
            else "Cyber / dark hero subject" if (dark > 0.30 and max(neon, meta["cyber_neon"]) > 0.25)
            else "Focused hero subject"
        )
        add("subject-scan", scan_score, scan_reason)

        cut_score = (
            0.52 * sub
            + 0.16 * (1.0 if portrait else 0.35)
            + 0.15 * illus
            + 0.12 * vivid
            + 0.10 * sakura
            + 0.14 * meta["character_hero"]
            + 0.08 * meta["romance_cute"]
            + (0.06 if (is_animated and bright > 0.25) else 0.0)
        )
        cut_reason = (
            "Sakura / pastel character cutout" if max(sakura, meta["sakura_floral"]) > 0.35
            else "Illustrated character cutout" if illus > 0.45
            else "Vibrant foreground subject"
        )
        add("photo-cutout", cut_score, cut_reason)

        add(
            "pop-out",
            0.50 * sub + 0.18 * vivid + 0.16 * illus + 0.12 * (1.0 if portrait else 0.3) + 0.12 * meta["character_hero"],
            "Sticker pop-out hero subject",
        )
        add(
            "punch-in",
            0.46 * sub + 0.22 * radial + 0.16 * dark + 0.14 * (1.0 if emblem else 0.3) + 0.12 * max(neon, meta["cyber_neon"]),
            "Dramatic subject portal zoom",
        )
        add(
            "tape",
            0.42 * sub + 0.18 * warm + 0.18 * bright + 0.16 * illus + 0.12 * meta["romance_cute"],
            "Editorial masking-tape peel",
        )

    # ── 2) PIXEL ART / RETRO ──
    pix_sig = max(pixel, meta["pixel_retro"])
    if pix_sig > 0.22:
        add(
            "pixelate",
            0.80 * pixel + 0.78 * meta["pixel_retro"] + 0.20 * min(pixel, meta["pixel_retro"]),
            "Pixel-art / retro aesthetic",
        )
        add(
            "pixelfade-wave",
            0.66 * pixel + 0.64 * meta["pixel_retro"] + 0.10 * vivid,
            "Retro pixel wave",
        )

    # ── 3) SKETCH / MONOCHROME / INK ──
    edge_hi = clamp01((edge - 0.05) / 0.12)
    add(
        "drawing",
        0.74 * ink + 0.60 * meta["monochrome_ink"] + 0.24 * illus * (1.0 - dark) + 0.20 * mono,
        "Ink sketch / line-art style" if max(ink, meta["monochrome_ink"]) > 0.35 else "Clean illustrated linework",
    )
    add(
        "edge-transition",
        0.26 * edge_hi + 0.28 * max(arch, neon) + 0.42 * meta["monochrome_ink"] + 0.18 * illus * mono,
        "Crisp contour edge lines",
    )
    add(
        "colouring-book",
        0.58 * ink + 0.46 * meta["monochrome_ink"] + 0.36 * illus + 0.22 * sub + 0.14 * bright,
        "Illustrated colouring-book wash",
    )
    if sub >= 0.30 or illus > 0.38:
        add(
            "cel-layers",
            0.48 * illus + 0.38 * sub + 0.18 * vivid + 0.16 * meta["character_hero"] + 0.12 * edge_hi,
            "Multi-plane anime cel layers",
        )

    # ── 4) CYBERPUNK / NEON / GLITCH ──
    add(
        "glitch-displace",
        0.72 * neon + 0.64 * meta["cyber_neon"] + 0.18 * dark * clamp01(vivid * 2.5) + 0.12 * edge_hi,
        "Neon cyberpunk energy",
    )
    add(
        "chromatic-bloom",
        0.66 * neon + 0.50 * meta["cyber_neon"] + 0.22 * vivid + 0.18 * radial + 0.12 * dark,
        "Glowing neon chromatic bloom",
    )
    add(
        "hyperspeed",
        0.52 * radial + 0.46 * meta["cyber_neon"] + 0.44 * meta["space_cosmos"] + 0.16 * (1.0 if is_animated else 0.0) + 0.14 * dark,
        "High-speed sci-fi / radial motion",
    )

    # ── 5) SPACE / COSMOS / NIGHT / RADIAL ──
    add(
        "sand-galaxy",
        0.66 * night_sky + 0.70 * meta["space_cosmos"] + 0.34 * radial + 0.16 * dark,
        "Cosmic / starry night vista",
    )
    add(
        "sand-globe",
        0.52 * (1.0 if emblem else 0.0) + 0.56 * meta["space_cosmos"] + 0.36 * radial + 0.14 * blue,
        "Planetary / centered orb composition",
    )
    add(
        "iris",
        0.54 * (1.0 if emblem else 0.0) + 0.48 * radial + 0.32 * night_sky + 0.24 * meta["space_cosmos"] + 0.10 * dark,
        "Glowing centerpiece focus",
    )

    # ── 6) WATER / OCEAN / RAIN / ICE ──
    add(
        "liquid-ripple",
        0.52 * water + 0.68 * meta["water_ocean"] + 0.16 * blue * clamp01(m_val * 1.3) + 0.10 * sky,
        "Ocean / water ripple scene",
    )
    add(
        "wave-warp",
        0.46 * water + 0.56 * meta["water_ocean"] + 0.18 * blue * (1.0 - sub * 0.5) + 0.12 * dark * blue,
        "Deep water / flowing waves",
    )
    add(
        "rain-window",
        0.54 * water + 0.66 * meta["water_ocean"] + 0.22 * noir + 0.18 * blue * dark + 0.14 * neon,
        "Rain-streaked atmospheric glass",
    )
    add(
        "cloudburst",
        0.56 * meta["vortex_storm"] + 0.42 * water + 0.36 * sky + 0.22 * blue + 0.18 * dark,
        "Dramatic storm cloudburst",
    )

    # ── 7) GOLDEN HOUR / SUNSET / FIRE / DESERT ──
    add(
        "sunlit-arcade",
        0.64 * gold + 0.34 * warm + 0.44 * meta["fire_sunset"] + 0.20 * bright + 0.16 * sky,
        "Golden sunlit scenery",
    )
    add(
        "sand-bloom",
        0.56 * fire + 0.40 * warm + 0.58 * meta["fire_sunset"] + 0.14 * gold,
        "Warm sunset / golden dunes",
    )
    add(
        "heat-melt",
        0.62 * fire + 0.54 * meta["fire_sunset"] + 0.16 * vivid * warm,
        "Fiery ember & warm glow",
    )

    # ── 8) NATURE / WIND / SAKURA / FLORAL / ROMANCE ──
    add(
        "sand-murmuration",
        0.64 * green + 0.56 * meta["nature_wind"] + 0.28 * sky + 0.22 * sakura,
        "Lush nature & sweeping foliage",
    )
    add(
        "ink-splash",
        0.72 * sakura + 0.76 * meta["sakura_floral"] + 0.18 * illus + 0.14 * vivid + 0.14 * meta["romance_cute"],
        "Sakura / floral artistic bloom",
    )
    add(
        "paper-heart",
        0.68 * meta["romance_cute"] + 0.44 * sakura + 0.14 * bright,
        "Dreamy pastel / cozy vibe",
    )

    # ── 9) STORM / VORTEX / HIGH-ENERGY ABSTRACT ──
    add(
        "sand-maelstrom",
        0.68 * meta["vortex_storm"] + 0.30 * dark * vivid + 0.22 * radial + 0.18 * water,
        "Swirling vortex / stormy drama",
    )
    add(
        "sand-tornado",
        0.62 * meta["vortex_storm"] + 0.24 * fire + 0.18 * dark,
        "Dynamic storm funnel energy",
    )
    add(
        "voronoi-shatter",
        0.52 * vivid + 0.34 * hue_div + 0.58 * meta["abstract_vivid"] + 0.16 * clamp01(edge * 7.0),
        "Vivid high-detail crystal art",
    )
    add(
        "polar-function",
        0.46 * hue_div + 0.40 * vivid + 0.52 * meta["abstract_vivid"] + 0.22 * radial,
        "Kaleidoscopic vivid abstract",
    )

    # ── 10) ARCHITECTURE / URBAN / EDITORIAL ──
    add(
        "slat-turn",
        0.66 * arch + 0.56 * meta["architecture"] + 0.18 * clamp01(edge * 6.0) + 0.12 * (1.0 - sub),
        "Urban architectural geometry",
    )
    add(
        "crop-relay",
        0.48 * arch + 0.44 * meta["architecture"] + 0.22 * (1.0 - mono) * clamp01(edge * 5.0),
        "Editorial framed cityscape",
    )

    # ── 11) DARK ATMOSPHERE / NOIR / MINIMALIST SOFT ──
    add(
        "smoke",
        0.68 * noir + 0.62 * meta["dark_gothic"] + 0.36 * dark * (1.0 - vivid) + 0.20 * mono,
        "Dark gothic / moody atmosphere",
    )
    add(
        "soft-warp-fade",
        0.38 * clamp01((0.055 - edge) / 0.045) + 0.16 * sky + 0.16 * mono + 0.18 * meta["romance_cute"],
        "Soft minimalist calm vista",
    )

    # Sort descending by score
    candidates.sort(key=lambda x: x[1], reverse=True)

    # Pick Top-3 with family diversity (at most 1 per family so choices feel varied & smart)
    top3 = []
    used_families = set()
    for mode, sc, reason in candidates:
        fam = _MODE_FAMILY.get(mode, mode)
        if fam in used_families:
            continue
        used_families.add(fam)
        top3.append({"mode": mode, "score": sc, "reason": reason})
        if len(top3) >= 3:
            break

    if not top3:
        top3 = [{"mode": "slat-turn", "score": 0.4, "reason": "Cinematic wide scenery"}]

    # Apply anti-repetition penalty from --recent (unless #1 dominates overwhelmingly)
    rec_list = [r.strip() for r in (recent or []) if r and r.strip()]
    chosen = top3[0]
    if rec_list and len(top3) > 1:
        def eff_score(item):
            sc = item["score"]
            if item["mode"] == rec_list[0]:
                sc -= 0.26
            elif len(rec_list) > 1 and item["mode"] == rec_list[1]:
                sc -= 0.13
            elif item["mode"] in rec_list:
                sc -= 0.07
            return sc

        # Only override #1 if it doesn't dominate #2 by > 0.38 (e.g. unmistakable pixel art)
        if (top3[0]["score"] - top3[1]["score"]) <= 0.38:
            chosen = max(top3, key=eff_score)

    return {
        "recommendedTransition": chosen["mode"],
        "recommendedReason": chosen["reason"],
        "recommendations": top3,
    }


# ── Heavy CV / Segmentation Helpers (lazy-imported ONLY on cache miss) ──

def save_webp_alpha_fast(path: str, bgra, quality: int = 88, fast_method: bool = True) -> None:
    if fast_method:
        tmp = _unique_tmp(path)
        try:
            import cv2
            from PIL import Image

            rgba = cv2.cvtColor(bgra, cv2.COLOR_BGRA2RGBA)
            Image.fromarray(rgba, "RGBA").save(tmp, format="WEBP", quality=quality, method=0)
            os.replace(tmp, path)
            return
        except Exception:
            pass
        finally:
            _cleanup_tmp(tmp)
    import cv2

    ok, buf = cv2.imencode(".webp", bgra, [cv2.IMWRITE_WEBP_QUALITY, quality])
    if ok:
        tmp = _unique_tmp(path)
        try:
            with open(tmp, "wb") as f:
                f.write(buf.tobytes())
            os.replace(tmp, path)
        finally:
            _cleanup_tmp(tmp)


def save_jpg_fast(path: str, bgr, quality: int = 88) -> None:
    import cv2

    ok, buf = cv2.imencode(".jpg", bgr, [cv2.IMWRITE_JPEG_QUALITY, quality])
    if ok:
        tmp = _unique_tmp(path)
        try:
            with open(tmp, "wb") as f:
                f.write(buf.tobytes())
            os.replace(tmp, path)
        finally:
            _cleanup_tmp(tmp)


def load_source_bgr(image_path: str):
    import numpy as np
    import cv2

    is_gif = image_path.lower().endswith(".gif")
    bgr = None
    try:
        raw = np.fromfile(image_path, dtype=np.uint8)
        if raw.size > 0:
            bgr = cv2.imdecode(raw, cv2.IMREAD_COLOR)
    except Exception:
        bgr = None

    # Skip near-black fade-in frame 0 on animated WE GIFs
    if is_gif and bgr is not None and float(bgr.mean()) < 10.0:
        cap = None
        try:
            cap = cv2.VideoCapture(image_path)
            if cap.isOpened():
                n = int(cap.get(cv2.CAP_PROP_FRAME_COUNT) or 0)
                if n > 2:
                    cap.set(cv2.CAP_PROP_POS_FRAMES, n // 3)
                    ret, f = cap.read()
                    if ret and f is not None and float(f.mean()) >= 10.0:
                        bgr = f
        except Exception:
            pass
        finally:
            if cap is not None:
                try:
                    cap.release()
                except Exception:
                    pass

    if bgr is None:
        from PIL import Image, ImageOps

        with Image.open(image_path) as im:
            if getattr(im, "is_animated", False):
                im.seek(0)
                if getattr(im, "n_frames", 1) > 2:
                    arr0 = np.array(im.convert("RGB"))
                    if float(arr0.mean()) < 10.0:
                        im.seek(im.n_frames // 3)
                rgb = np.array(im.convert("RGB"))
            else:
                rgb = np.array(ImageOps.exif_transpose(im).convert("RGB"))
            bgr = cv2.cvtColor(rgb, cv2.COLOR_RGB2BGR)

    h, w = bgr.shape[:2]
    return bgr, int(w), int(h), is_gif


def detect_pixel_art(orig_rgb, is_gif: bool) -> float:
    import numpy as np

    h, w = orig_rgb.shape[:2]
    ch, cw = min(h, 256), min(w, 256)
    if ch < 24 or cw < 24:
        return 0.0
    y0, x0 = (h - ch) // 2, (w - cw) // 2
    crop = orig_rgb[y0 : y0 + ch, x0 : x0 + cw].astype(np.int16)
    dx = np.abs(crop[:, 1:] - crop[:, :-1]).max(axis=2)
    dy = np.abs(crop[1:, :] - crop[:-1, :]).max(axis=2)
    zero_runs = float(((dx[:-1, :] == 0) & (dy[:, :-1] == 0)).mean())
    nz_x = dx[dx > 0]
    nz_y = dy[dy > 0]
    if nz_x.size < 40 or nz_y.size < 40:
        return 0.0
    step_sharp = 0.5 * (float(np.median(nz_x)) + float(np.median(nz_y)))
    step = max(1, min(ch, cw) // 96)
    small_q = (crop[::step, ::step] >> 3).reshape(-1, 3)
    uniq = int(np.unique(small_q[:, 0] * 1024 + small_q[:, 1] * 32 + small_q[:, 2]).size)
    palette_score = clamp01((110.0 - uniq) / 85.0)
    run_thresh = 0.52 if (is_gif and max(w, h) < 320) else 0.40
    run_score = clamp01((zero_runs - run_thresh) / 0.32)
    sharp_score = clamp01((step_sharp - 14.0) / 24.0)
    return round(run_score * sharp_score * (0.55 + 0.45 * palette_score), 4)


def prepare_working_bgr(orig_bgr, is_gif: bool, pixel_art_score: float):
    import cv2

    h, w = orig_bgr.shape[:2]
    max_dim = max(w, h)
    if max_dim < 720:
        scale = 800.0 / float(max(1, max_dim))
        tw, th = max(1, int(round(w * scale))), max(1, int(round(h * scale)))
        if pixel_art_score > 0.62:
            return cv2.resize(orig_bgr, (tw, th), interpolation=cv2.INTER_NEAREST)
        src = cv2.bilateralFilter(orig_bgr, 5, 26, 26) if (is_gif or max_dim <= 400) else orig_bgr
        interp = cv2.INTER_CUBIC if (is_gif or max_dim <= 400) else cv2.INTER_LANCZOS4
        up = cv2.resize(src, (tw, th), interpolation=interp)
        blur = cv2.GaussianBlur(up, (0, 0), 1.15)
        w_sharp = 1.18 if (is_gif or max_dim <= 400) else 1.12
        return cv2.addWeighted(up, w_sharp, blur, 1.0 - w_sharp, 0)
    if max_dim > 1280:
        scale = 1280.0 / float(max_dim)
        tw, th = max(1, int(round(w * scale))), max(1, int(round(h * scale)))
        return cv2.resize(orig_bgr, (tw, th), interpolation=cv2.INTER_AREA)
    return orig_bgr


def read_desktop_fit_mode() -> str:
    try:
        import winreg

        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Control Panel\Desktop") as k:
            try:
                tile = str(winreg.QueryValueEx(k, "TileWallpaper")[0]).strip()
            except Exception:
                tile = "0"
            try:
                style = str(winreg.QueryValueEx(k, "WallpaperStyle")[0]).strip()
            except Exception:
                style = "10"
        if tile == "1":
            return "tile"
        if style == "0":
            return "center"
        if style == "2":
            return "stretch"
        if style == "6":
            return "fit"
        if style == "22":
            return "span"
        return "fill"
    except Exception:
        return "fill"


def get_desktop_layout() -> dict:
    fit_mode = read_desktop_fit_mode()
    max_vd = 0
    max_mon = 0
    pano = 2.22
    bg_hex = "#000000"
    try:
        import winreg

        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Control Panel\Desktop") as k:
            for name, target in (
                ("MaxVirtualDesktopDimension", "vd"),
                ("MaxMonitorDimension", "mon"),
                ("PanoramaThreshold", "pano"),
            ):
                try:
                    val = int(winreg.QueryValueEx(k, name)[0])
                    if target == "vd" and val > 0:
                        max_vd = val
                    elif target == "mon" and val > 0:
                        max_mon = val
                    elif target == "pano" and val > 0:
                        pano = round(val / 1000.0, 4)
                except Exception:
                    pass
    except Exception:
        pass
    try:
        import winreg

        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Control Panel\Colors") as k:
            bg_raw = str(winreg.QueryValueEx(k, "Background")[0]).strip()
            parts = bg_raw.split()
            if len(parts) >= 3:
                r = max(0, min(255, int(parts[0])))
                g = max(0, min(255, int(parts[1])))
                b = max(0, min(255, int(parts[2])))
                bg_hex = f"#{r:02X}{g:02X}{b:02X}"
    except Exception:
        pass

    monitors = []
    vrect = None
    try:
        import ctypes

        user32, _, _, MONCB, _ = _get_win32()
        try:
            user32.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))
        except Exception:
            pass

        def _cb(_hm, _hdc, lprect, _lp):
            rc = lprect.contents
            w = int(rc.right - rc.left)
            h = int(rc.bottom - rc.top)
            if w > 0 and h > 0:
                monitors.append({"x": int(rc.left), "y": int(rc.top), "w": w, "h": h})
            return True

        user32.EnumDisplayMonitors(None, None, MONCB(_cb), 0)
        if monitors:
            min_x = min(m["x"] for m in monitors)
            min_y = min(m["y"] for m in monitors)
            max_x = max(m["x"] + m["w"] for m in monitors)
            max_y = max(m["y"] + m["h"] for m in monitors)
            vrect = {"x": min_x, "y": min_y, "w": max_x - min_x, "h": max_y - min_y}
    except Exception:
        pass

    return {
        "fitMode": fit_mode,
        "bgColor": bg_hex,
        "maxVirtualDesktop": max_vd,
        "maxMonitor": max_mon,
        "panoramaThreshold": pano,
        "monitors": monitors,
        "virtualRect": vrect,
    }


def build_color_grid_rgb(rgb, cols: int = 24, rows: int = 14, target_aspect: float = 16.0 / 9.0, fit_mode: str = "") -> dict:
    import cv2

    h, w = rgb.shape[:2]
    cur_aspect = w / float(max(1, h))
    eff_mode = fit_mode or read_desktop_fit_mode()
    if cur_aspect > target_aspect * 1.02:
        nw = max(1, int(round(h * target_aspect)))
        x0 = (w - nw) // 2
        cropped = rgb[:, x0 : x0 + nw]
    elif cur_aspect < target_aspect * 0.98:
        nh = max(1, int(round(w / target_aspect)))
        # Match Windows Fill/Span vertical 1/3 overflow anchor so Sand & color-distance match desktop pixels
        y0 = int(round((h - nh) / 3.0)) if eff_mode in ("fill", "span") else ((h - nh) // 2)
        y0 = max(0, min(h - nh, y0))
        cropped = rgb[y0 : y0 + nh, :]
    else:
        cropped = rgb
    small = cv2.resize(cropped, (cols, rows), interpolation=cv2.INTER_AREA)
    flat = small.reshape(-1, 3)
    colors = [f"#{int(r):02X}{int(g):02X}{int(b):02X}" for r, g, b in flat]
    return {"cols": cols, "rows": rows, "colors": colors}


def build_color_grid_from_path(image_path: str, target_aspect: float = 16.0 / 9.0):
    if not image_path or not os.path.isfile(image_path):
        return None
    import cv2

    bgr, _, _, _ = load_source_bgr(image_path)
    rgb = cv2.cvtColor(bgr, cv2.COLOR_BGR2RGB)
    return build_color_grid_rgb(rgb, 24, 14, target_aspect)


_ALPHA_LUT = None


def _get_alpha_lut():
    global _ALPHA_LUT
    if _ALPHA_LUT is None:
        import numpy as np

        lut = np.zeros(256, dtype=np.uint8)
        for i in range(256):
            x = clamp01((i / 255.0 - 0.07) / 0.85)
            x = 0.5 * ((2.0 * x) ** 1.12) if x < 0.5 else 1.0 - 0.5 * ((2.0 * (1.0 - x)) ** 1.12)
            lut[i] = int(round(clamp01(x) * 255.0))
        _ALPHA_LUT = lut
    return _ALPHA_LUT


def refine_alpha_and_decontaminate(work_bgr, raw_alpha_f32):
    """
    Zero-bloat studio matting (~18ms at 1280x720, 10x faster than full-res):
      1. Clean faint detached background smudges at 256x144 while preserving intentional props.
      2. Snap semi-transparent hair/clothing fringes onto real image edges via half-res guided filter.
      3. Instant LUT S-curve matte tightening directly into preallocated BGRA buffer.
      4. Zero-allocation sparse fringe RGB decontamination (samples half-res bleed directly by index!).
    """
    import numpy as np
    import cv2

    h, w = work_bgr.shape[:2]
    p = np.clip(raw_alpha_f32.astype(np.float32, copy=False), 0.0, 1.0)

    # 1) Connected-component smudge cleanup on 256x144 (~2ms)
    a_q = cv2.resize(p, (256, 144), interpolation=cv2.INTER_AREA)
    bin_q = (a_q > 0.16).astype(np.uint8)
    num_l, labels, stats, _ = cv2.connectedComponentsWithStats(bin_q, connectivity=8)
    keep_q = None
    if num_l > 2:
        areas = stats[1:, cv2.CC_STAT_AREA]
        max_area = int(areas.max()) if areas.size else 0
        min_keep = max(6, int(256 * 144 * 0.0018))
        kq = np.zeros((144, 256), dtype=np.float32)
        for idx in range(1, num_l):
            area = int(stats[idx, cv2.CC_STAT_AREA])
            if area >= max_area * 0.12:
                kq[labels == idx] = 1.0
                continue
            if area < min_keep:
                continue
            comp = labels == idx
            if float(a_q[comp].max()) >= 0.78 and float(a_q[comp].mean()) >= 0.42:
                kq[comp] = 1.0
        if kq.max() > 0.5:
            kq = cv2.dilate(kq, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (5, 5)))
            keep_q = cv2.GaussianBlur(kq, (5, 5), 0)

    # 2) Half-res edge-guided matting strictly inside silhouette fringe band (~10ms)
    hw, hh = max(1, w // 2), max(1, h // 2)
    a_h = cv2.resize(p, (hw, hh), interpolation=cv2.INTER_LINEAR)
    if keep_q is not None:
        a_h *= cv2.resize(keep_q, (hw, hh), interpolation=cv2.INTER_LINEAR)
    bgr_h = cv2.resize(work_bgr, (hw, hh), interpolation=cv2.INTER_AREA)
    eb_h = ((a_h > 0.04) & (a_h < 0.96)).astype(np.uint8)
    if int(eb_h.sum()) > 25:
        gray_h = cv2.cvtColor(bgr_h, cv2.COLOR_BGR2GRAY).astype(np.float32) * (1.0 / 255.0)
        k = (5, 5)
        mI = cv2.boxFilter(gray_h, cv2.CV_32F, k)
        mp = cv2.boxFilter(a_h, cv2.CV_32F, k)
        mIp = cv2.boxFilter(gray_h * a_h, cv2.CV_32F, k)
        mII = cv2.boxFilter(gray_h * gray_h, cv2.CV_32F, k)
        ga = (mIp - mI * mp) / (mII - mI * mI + 1.2e-4)
        gb = mp - ga * mI
        ma = cv2.boxFilter(ga, cv2.CV_32F, k)
        mb = cv2.boxFilter(gb, cv2.CV_32F, k)
        ew_h = cv2.GaussianBlur(
            cv2.dilate(eb_h, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (5, 5))).astype(np.float32),
            (3, 3),
            0,
        )
        guided_h = np.clip(ma * gray_h + mb, 0.0, 1.0)
        a_h = a_h + (guided_h - a_h) * (0.65 * ew_h)

    # 3) Single-pass LUT S-curve into preallocated BGRA buffer (avoids separate copy + np.dstack!)
    a_full = cv2.resize(a_h, (w, h), interpolation=cv2.INTER_LINEAR)
    alpha_u8 = _get_alpha_lut()[np.clip(a_full * 255.0 + 0.5, 0, 255).astype(np.uint8)]
    bgra = np.empty((h, w, 4), dtype=np.uint8)
    bgra[..., :3] = work_bgr
    bgra[..., 3] = alpha_u8

    # 4) Zero-full-res-alloc sparse fringe decontamination (~2ms)
    solid_h = a_h > 0.82
    fringe_ys, fringe_xs = np.nonzero((alpha_u8 > 5) & (alpha_u8 <= 209))
    if int(solid_h.sum()) > 80 and fringe_ys.size > 40:
        ws = solid_h.astype(np.float32)
        fg_s = bgr_h.astype(np.float32) * ws[..., None]
        num_s = cv2.GaussianBlur(fg_s, (7, 7), 0)
        den_s = cv2.GaussianBlur(ws, (7, 7), 0)
        ok_s = den_s > 0.05
        hy = np.minimum(hh - 1, fringe_ys >> 1)
        hx = np.minimum(hw - 1, fringe_xs >> 1)
        v = ok_s[hy, hx]
        if np.any(v):
            vy, vx, vhy, vhx = fringe_ys[v], fringe_xs[v], hy[v], hx[v]
            est = num_s[vhy, vhx] / np.maximum(den_s[vhy, vhx][..., None], 1e-4)
            blend = np.clip((209.0 - alpha_u8[vy, vx].astype(np.float32)) * (1.0 / 183.6), 0.0, 0.78)[..., None]
            orig_f = work_bgr[vy, vx].astype(np.float32)
            bgra[vy, vx, :3] = np.clip(orig_f * (1.0 - blend) + est * blend, 0, 255).astype(np.uint8)

    # Zero RGB under alpha==0 so Qt bilinear scaling & MultiEffect shadow blur never bleed background pixels!
    bgra[alpha_u8 == 0, :3] = 0
    return bgra, alpha_u8


def enumerate_dml_adapters() -> list:
    """Enumerate all hardware DXGI GPU adapters with VRAM & discrete/integrated classification."""
    out = []
    try:
        import ctypes

        dxgi = ctypes.WinDLL("dxgi")
        dxgi.CreateDXGIFactory1.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_void_p)]
        dxgi.CreateDXGIFactory1.restype = ctypes.c_long

        class GUID(ctypes.Structure):
            _fields_ = [
                ("Data1", ctypes.c_uint32),
                ("Data2", ctypes.c_uint16),
                ("Data3", ctypes.c_uint16),
                ("Data4", ctypes.c_ubyte * 8),
            ]

        class LUID(ctypes.Structure):
            _fields_ = [("LowPart", ctypes.c_uint32), ("HighPart", ctypes.c_int32)]

        class DXGI_ADAPTER_DESC1(ctypes.Structure):
            _fields_ = [
                ("Description", ctypes.c_wchar * 128),
                ("VendorId", ctypes.c_uint),
                ("DeviceId", ctypes.c_uint),
                ("SubSysId", ctypes.c_uint),
                ("Revision", ctypes.c_uint),
                ("DedicatedVideoMemory", ctypes.c_size_t),
                ("DedicatedSystemMemory", ctypes.c_size_t),
                ("SharedSystemMemory", ctypes.c_size_t),
                ("AdapterLuid", LUID),
                ("Flags", ctypes.c_uint),
            ]

        iid = GUID(
            0x770AAE78,
            0xF26F,
            0x4DBA,
            (ctypes.c_ubyte * 8)(0xA8, 0x29, 0x25, 0x3C, 0x83, 0xD1, 0xB3, 0x87),
        )
        factory = ctypes.c_void_p()
        if dxgi.CreateDXGIFactory1(ctypes.byref(iid), ctypes.byref(factory)) != 0:
            return out
        vt = ctypes.cast(ctypes.cast(factory, ctypes.POINTER(ctypes.c_void_p))[0], ctypes.POINTER(ctypes.c_void_p))
        enum_fn = ctypes.WINFUNCTYPE(ctypes.c_long, ctypes.c_void_p, ctypes.c_uint, ctypes.POINTER(ctypes.c_void_p))(vt[12])
        rel_factory = ctypes.WINFUNCTYPE(ctypes.c_ulong, ctypes.c_void_p)(vt[2])
        idx = 0
        while True:
            adp = ctypes.c_void_p()
            if enum_fn(factory, idx, ctypes.byref(adp)) != 0:
                break
            avt = ctypes.cast(ctypes.cast(adp, ctypes.POINTER(ctypes.c_void_p))[0], ctypes.POINTER(ctypes.c_void_p))
            desc_fn = ctypes.WINFUNCTYPE(ctypes.c_long, ctypes.c_void_p, ctypes.POINTER(DXGI_ADAPTER_DESC1))(avt[10])
            rel_adp = ctypes.WINFUNCTYPE(ctypes.c_ulong, ctypes.c_void_p)(avt[2])
            desc = DXGI_ADAPTER_DESC1()
            if desc_fn(adp, ctypes.byref(desc)) == 0:
                if (desc.Flags & 2) == 0:
                    vram_mb = int(int(desc.DedicatedVideoMemory) // (1024 * 1024))
                    name = str(desc.Description or "").strip()
                    low = name.lower()
                    is_igpu_hint = ("uhd" in low or "iris" in low or "radeon(tm) graphics" in low or "vega" in low) and vram_mb < 2048
                    out.append({
                        "id": idx,
                        "name": name or f"GPU {idx}",
                        "vramMB": vram_mb,
                        "isDiscrete": (vram_mb >= 2048) or (not is_igpu_hint and vram_mb >= 1024),
                    })
            rel_adp(adp)
            idx += 1
        rel_factory(factory)
    except Exception:
        pass
    return out


def _select_dml_device(device_pref: str = "auto") -> tuple:
    """Return (device_id, device_name) respecting Auto / dGPU / iGPU override & battery policy."""
    adapters = enumerate_dml_adapters()
    if not adapters:
        return (0, "Default GPU")
    pref = (device_pref or "auto").strip().lower()
    if pref == "auto":
        # On hybrid laptops running on battery, prefer integrated GPU so we never wake a sleeping dGPU!
        if len(adapters) >= 2 and get_power_status().get("onBattery", False):
            igpus = sorted(adapters, key=lambda a: a["vramMB"])
            return (int(igpus[0]["id"]), str(igpus[0]["name"]))
        pref = "dgpu"
    if pref == "igpu":
        igpus = [a for a in adapters if not a.get("isDiscrete")]
        pick = min(igpus, key=lambda a: a["vramMB"]) if igpus else min(adapters, key=lambda a: a["vramMB"])
        return (int(pick["id"]), str(pick["name"]))
    # dgpu
    pick = max(adapters, key=lambda a: a["vramMB"])
    return (int(pick["id"]), str(pick["name"]))


def _best_dml_device_id() -> int:
    return _select_dml_device("dgpu")[0]


# Singleton warm segmentation session (reused across calls inside the persistent HTTP worker!)
_SEG_LOCK = threading.Lock()
_SEG_INFER_LOCK = threading.Lock()
_MODEL_DL_LOCK = threading.Lock()
_SEG_STATE = {
    "loaded": False,
    "sess": None,
    "method": "",
    "input_name": "",
    "size": 1024,
    "kind": "",
    "provider": "",
    "devicePref": "auto",
    "deviceName": "",
    "fallbackNotice": "",
}


def _reset_seg_session() -> None:
    with _SEG_LOCK:
        _SEG_STATE.update(
            loaded=False,
            sess=None,
            method="",
            input_name="",
            size=1024,
            kind="",
            provider="",
            deviceName="",
            fallbackNotice="",
        )


def _get_seg_session(allow_download: bool = True, force_cpu: bool = False, device_pref: str = None):
    cfg = load_subject_config()
    eff_pref = (device_pref or cfg.get("devicePref") or "auto").strip().lower()
    if eff_pref not in ("auto", "dgpu", "igpu", "cpu"):
        eff_pref = "auto"
    want_cpu = bool(force_cpu or eff_pref == "cpu")

    with _SEG_LOCK:
        if _SEG_STATE["loaded"] and _SEG_STATE["sess"] is not None:
            same_pref = (_SEG_STATE.get("devicePref") == eff_pref) or (want_cpu and _SEG_STATE.get("provider") == "CPUExecutionProvider")
            if same_pref and (not want_cpu or _SEG_STATE.get("provider") == "CPUExecutionProvider"):
                return dict(_SEG_STATE)
            # Device preference changed: clear session so we rebind to the chosen device
            _SEG_STATE.update(loaded=False, sess=None, method="", input_name="", kind="", provider="", deviceName="", fallbackNotice="")

    import onnxruntime as ort

    avail = ort.get_available_providers()
    # Respect explicit iGPU override by skipping CUDA (which always binds NVIDIA dGPU)
    has_cuda = (not want_cpu) and (eff_pref != "igpu") and ("CUDAExecutionProvider" in avail)
    has_dml = (not want_cpu) and ("DmlExecutionProvider" in avail)
    if eff_pref == "auto" and get_power_status().get("onBattery", False):
        adapters = enumerate_dml_adapters()
        if len(adapters) >= 2:
            has_cuda = False  # Don't wake NVIDIA dGPU on battery when an iGPU is available

    # 1) GPU path (CUDA or DirectML on RTX/Radeon/Arc/iGPU): use FP16 RMBG-1.4 (~47-68ms vs 2682ms CPU!)
    # Perform any HTTP downloads OUTSIDE _SEG_LOCK so background warmup never blocks active clicks!
    if has_cuda or has_dml:
        fp16_path = os.path.join(models_dir(), "rmbg14_fp16.onnx")
        if not (os.path.isfile(fp16_path) and os.path.getsize(fp16_path) > 50_000_000):
            if allow_download:
                with _MODEL_DL_LOCK:
                    fp16_path = ensure_rmbg14_fp16()
            else:
                fp16_path = ""
        if fp16_path:
            with _SEG_LOCK:
                if _SEG_STATE["loaded"] and _SEG_STATE["sess"] is not None and _SEG_STATE.get("devicePref") == eff_pref:
                    return dict(_SEG_STATE)
                try:
                    opts = ort.SessionOptions()
                    opts.log_severity_level = 3
                    opts.enable_mem_pattern = False
                    opts.execution_mode = ort.ExecutionMode.ORT_SEQUENTIAL
                    if has_cuda:
                        provs = ["CUDAExecutionProvider", "CPUExecutionProvider"]
                        dev_id, dev_name = 0, "CUDA GPU"
                        adapters = enumerate_dml_adapters()
                        if adapters:
                            dev_name = max(adapters, key=lambda a: a["vramMB"])["name"]
                    else:
                        dev_id, dev_name = _select_dml_device(eff_pref)
                        provs = [("DmlExecutionProvider", {"device_id": dev_id}), "CPUExecutionProvider"]
                    sess = ort.InferenceSession(fp16_path, sess_options=opts, providers=provs)
                    active_providers = sess.get_providers()
                    if "CUDAExecutionProvider" in active_providers or "DmlExecutionProvider" in active_providers:
                        if "CUDAExecutionProvider" in active_providers:
                            method, pname = "rmbg14-fp16-cuda", "CUDAExecutionProvider"
                        else:
                            method, pname = f"rmbg14-fp16-dml{dev_id}", "DmlExecutionProvider"
                        _SEG_STATE.update(
                            loaded=True,
                            sess=sess,
                            method=method,
                            input_name=sess.get_inputs()[0].name,
                            size=1024,
                            kind="rmbg14",
                            provider=pname,
                            devicePref=eff_pref,
                            deviceName=dev_name,
                            fallbackNotice="",
                        )
                        # Prune obsolete CPU/legacy models ONLY once GPU FP16 is genuinely active (~47 MB reclaimed)
                        for old_m in ("rmbg14_q8.onnx", "u2netp.onnx"):
                            op = os.path.join(models_dir(), old_m)
                            if os.path.isfile(op):
                                try:
                                    os.remove(op)
                                except Exception:
                                    pass
                        return dict(_SEG_STATE)
                    # DirectML/CUDA silently fell back to CPU-only: discard slow FP16-on-CPU session
                    # and fall through to the much faster INT8 rmbg14_q8.onnx CPU path!
                    del sess
                except Exception:
                    pass

    # 2) CPU path: INT8 quantized RMBG-1.4 (never feed INT8 QOperator graph to DirectML!)
    q8_path = os.path.join(models_dir(), "rmbg14_q8.onnx")
    if not (os.path.isfile(q8_path) and os.path.getsize(q8_path) > 20_000_000):
        if allow_download:
            with _MODEL_DL_LOCK:
                q8_path = ensure_rmbg14()
        else:
            q8_path = ""
    if q8_path:
        with _SEG_LOCK:
            if _SEG_STATE["loaded"] and _SEG_STATE["sess"] is not None:
                if want_cpu and _SEG_STATE.get("provider") == "CPUExecutionProvider":
                    return dict(_SEG_STATE)
            try:
                opts = ort.SessionOptions()
                opts.intra_op_num_threads = max(4, min(6, (os.cpu_count() or 4) // 2 or 4))
                opts.inter_op_num_threads = 1
                opts.graph_optimization_level = ort.GraphOptimizationLevel.ORT_ENABLE_ALL
                opts.log_severity_level = 3
                sess = ort.InferenceSession(q8_path, sess_options=opts, providers=["CPUExecutionProvider"])
                fb_msg = "" if eff_pref == "cpu" else "GPU unavailable — fell back to CPU (RMBG-1.4 INT8)"
                _SEG_STATE.update(
                    loaded=True,
                    sess=sess,
                    method="rmbg14-q8-cpu",
                    input_name=sess.get_inputs()[0].name,
                    size=1024,
                    kind="rmbg14",
                    provider="CPUExecutionProvider",
                    devicePref=eff_pref,
                    deviceName="CPU",
                    fallbackNotice=fb_msg,
                )
                return dict(_SEG_STATE)
            except Exception:
                pass

    # 3) Lightweight fallback: u2netp (GPU DML if available & not want_cpu, else CPU)
    u2_path = os.path.join(models_dir(), "u2netp.onnx")
    if not (os.path.isfile(u2_path) and os.path.getsize(u2_path) > 1_000_000):
        if allow_download:
            with _MODEL_DL_LOCK:
                u2_path = ensure_u2netp()
        else:
            u2_path = ""
    if u2_path:
        with _SEG_LOCK:
            if _SEG_STATE["loaded"] and _SEG_STATE["sess"] is not None:
                if want_cpu and _SEG_STATE.get("provider") == "CPUExecutionProvider":
                    return dict(_SEG_STATE)
            try:
                opts = ort.SessionOptions()
                opts.log_severity_level = 3
                if has_dml:
                    opts.enable_mem_pattern = False
                    opts.execution_mode = ort.ExecutionMode.ORT_SEQUENTIAL
                    dev_id, dev_name = _select_dml_device(eff_pref)
                    provs = [("DmlExecutionProvider", {"device_id": dev_id}), "CPUExecutionProvider"]
                else:
                    opts.intra_op_num_threads = max(4, min(8, os.cpu_count() or 4))
                    dev_id, dev_name = 0, "CPU"
                    provs = ["CPUExecutionProvider"]
                sess = ort.InferenceSession(u2_path, sess_options=opts, providers=provs)
                active_providers = sess.get_providers()
                if "DmlExecutionProvider" in active_providers:
                    method, pname = f"u2netp-dml{dev_id}", "DmlExecutionProvider"
                    fb_msg = "Using light segmentation pack (u2netp on GPU)"
                else:
                    method, pname = "u2netp-ort", "CPUExecutionProvider"
                    dev_name = "CPU"
                    fb_msg = "Using light CPU fallback (u2netp)"
                _SEG_STATE.update(
                    loaded=True,
                    sess=sess,
                    method=method,
                    input_name=sess.get_inputs()[0].name,
                    size=320,
                    kind="u2netp",
                    provider=pname,
                    devicePref=eff_pref,
                    deviceName=dev_name,
                    fallbackNotice=fb_msg,
                )
                return dict(_SEG_STATE)
            except Exception:
                pass

    # 4) Emergency CPU recovery when GPU failed after legacy CPU models were pruned and download is disabled
    if want_cpu:
        fp16_path = os.path.join(models_dir(), "rmbg14_fp16.onnx")
        if os.path.isfile(fp16_path) and os.path.getsize(fp16_path) > 50_000_000:
            with _SEG_LOCK:
                if _SEG_STATE["loaded"] and _SEG_STATE["sess"] is not None and _SEG_STATE.get("provider") == "CPUExecutionProvider":
                    return dict(_SEG_STATE)
                try:
                    opts = ort.SessionOptions()
                    opts.intra_op_num_threads = max(4, min(6, (os.cpu_count() or 4) // 2 or 4))
                    opts.inter_op_num_threads = 1
                    opts.log_severity_level = 3
                    sess = ort.InferenceSession(fp16_path, sess_options=opts, providers=["CPUExecutionProvider"])
                    _SEG_STATE.update(
                        loaded=True,
                        sess=sess,
                        method="rmbg14-fp16-cpu",
                        input_name=sess.get_inputs()[0].name,
                        size=1024,
                        kind="rmbg14",
                        provider="CPUExecutionProvider",
                        devicePref=eff_pref,
                        deviceName="CPU",
                        fallbackNotice="GPU recovered via CPU fallback (RMBG-1.4 FP16)" if eff_pref != "cpu" else "",
                    )
                    return dict(_SEG_STATE)
                except Exception:
                    pass

    with _SEG_LOCK:
        return dict(_SEG_STATE)


def warmup_seg_session() -> None:
    """Preload model & run 2 dummy passes so DirectML hits peak steady-state speed before user clicks."""
    try:
        import numpy as np

        st = _get_seg_session(allow_download=True)
        sess = st.get("sess")
        if sess is None:
            return
        sz = int(st.get("size", 1024))
        dummy = np.zeros((1, 3, sz, sz), dtype=np.float32)
        with _SEG_INFER_LOCK:
            sess.run(None, {st["input_name"]: dummy})
            if st.get("provider") in ("DmlExecutionProvider", "CUDAExecutionProvider"):
                sess.run(None, {st["input_name"]: dummy})
    except Exception:
        _reset_seg_session()


def _prepare_seg_input(bgr, sz: int, kind: str):
    import numpy as np
    import cv2

    if kind == "rmbg14":
        # Single fused AVX2 C++ pass: BGR->RGB + resize(1024) + (x-127.5)/255 + HWC->NCHW (~3ms vs ~20ms!)
        return cv2.dnn.blobFromImage(bgr, 1.0 / 255.0, (sz, sz), (127.5, 127.5, 127.5), swapRB=True, crop=False)
    rgb = cv2.cvtColor(cv2.resize(bgr, (sz, sz), interpolation=cv2.INTER_AREA), cv2.COLOR_BGR2RGB).astype(np.float32) * (1.0 / 255.0)
    rgb = (rgb - np.array([0.485, 0.456, 0.406], np.float32)) / np.array([0.229, 0.224, 0.225], np.float32)
    return np.ascontiguousarray(np.transpose(rgb, (2, 0, 1))[None, ...])


def segment_neural_fast(bgr, allow_download: bool = True):
    import numpy as np

    st = _get_seg_session(allow_download=allow_download)
    sess = st.get("sess")
    if sess is None:
        return None, "opencv"

    inp = _prepare_seg_input(bgr, int(st["size"]), st["kind"])
    used_method = st["method"]
    try:
        with _SEG_INFER_LOCK:
            pred = sess.run(None, {st["input_name"]: inp})[0][0, 0]
    except Exception:
        # Clear poisoned session (e.g., DirectML TDR after sleep/wake) and attempt one clean CPU fallback
        _reset_seg_session()
        st_fb = _get_seg_session(allow_download=allow_download, force_cpu=True)
        sess_fb = st_fb.get("sess")
        if sess_fb is None:
            return None, "opencv"
        try:
            inp_fb = _prepare_seg_input(bgr, int(st_fb["size"]), st_fb["kind"])
            with _SEG_INFER_LOCK:
                pred = sess_fb.run(None, {st_fb["input_name"]: inp_fb})[0][0, 0]
            used_method = st_fb["method"]
        except Exception:
            _reset_seg_session()
            return None, "opencv"

    pmin, pmax = float(pred.min()), float(pred.max())
    pred = (pred - pmin) * (1.0 / (pmax - pmin)) if (pmax - pmin) > 1e-6 else np.zeros_like(pred)
    return pred, used_method


def segment_opencv_fallback(rgb):
    import numpy as np
    import cv2

    h, w = rgb.shape[:2]
    scale = min(1.0, 420.0 / max(h, w))
    sw, sh = max(32, int(w * scale)), max(32, int(h * scale))
    small = cv2.resize(rgb, (sw, sh), interpolation=cv2.INTER_AREA)
    bgr = cv2.cvtColor(small, cv2.COLOR_RGB2BGR)

    mask_gc = np.zeros((sh, sw), np.uint8)
    rect = (int(sw * 0.12), int(sh * 0.06), int(sw * 0.76), int(sh * 0.88))
    bgd = np.zeros((1, 65), np.float64)
    fgd = np.zeros((1, 65), np.float64)
    try:
        cv2.grabCut(bgr, mask_gc, rect, bgd, fgd, 3, cv2.GC_INIT_WITH_RECT)
        fg = np.where((mask_gc == 1) | (mask_gc == 3), 255, 0).astype(np.uint8)
    except Exception:
        fg = np.zeros((sh, sw), np.uint8)
        cv2.ellipse(fg, (sw // 2, sh // 2), (int(sw * 0.32), int(sh * 0.42)), 0, 0, 360, 255, -1)

    kernel = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (5, 5))
    fg = cv2.morphologyEx(fg, cv2.MORPH_CLOSE, kernel)
    fg = cv2.GaussianBlur(fg, (9, 9), 0)
    return cv2.resize(fg, (w, h), interpolation=cv2.INTER_LINEAR)


def make_sketch_base(work_bgr):
    import numpy as np
    import cv2

    h, w = work_bgr.shape[:2]
    gray = cv2.cvtColor(work_bgr, cv2.COLOR_BGR2GRAY)
    # Half-res bilateral tone smoothing (~5x faster than full-res 7x7 bilateralFilter, crisp full-res linework!)
    hw, hh = max(1, w // 2), max(1, h // 2)
    gray_h = cv2.resize(gray, (hw, hh), interpolation=cv2.INTER_AREA)
    smooth_h = cv2.bilateralFilter(gray_h, 5, 42, 42)
    inv_h = 255 - smooth_h
    k = max(7, int(round(hw * 0.018)) | 1)
    blur_h = cv2.GaussianBlur(inv_h, (k, k), 0)
    dodge_h = cv2.divide(smooth_h, np.maximum(1, 255 - blur_h), scale=256.0)
    dodge = cv2.resize(dodge_h, (w, h), interpolation=cv2.INTER_LINEAR)

    # Crisp full-res DoG + Canny ink linework
    g1 = cv2.GaussianBlur(gray, (3, 3), 0.9).astype(np.float32)
    g2 = cv2.GaussianBlur(gray, (7, 7), 2.1).astype(np.float32)
    dog = np.clip((g1 - g2) * 4.2, -40.0, 40.0)
    dog_ink = np.clip(255.0 - np.maximum(0.0, -dog) * 5.5, 0.0, 255.0)
    edges_inv = 255.0 - cv2.Canny(gray, 52, 138).astype(np.float32)

    return dodge.astype(np.float32) * 0.58 + dog_ink * 0.24 + edges_inv * 0.18


_PAPER_LUT = None


def _get_paper_lut():
    global _PAPER_LUT
    if _PAPER_LUT is None:
        import numpy as np

        t = np.linspace(0.0, 1.0, 256, dtype=np.float32)
        lut = np.empty((256, 3), dtype=np.uint8)
        # Warm fine-art paper in BGR order (R=245, G=242, B=235; graphite ink R=24, G=26, B=34)
        lut[:, 0] = np.clip(np.round(34.0 + t * (235.0 - 34.0)), 0, 255).astype(np.uint8)
        lut[:, 1] = np.clip(np.round(26.0 + t * (242.0 - 26.0)), 0, 255).astype(np.uint8)
        lut[:, 2] = np.clip(np.round(24.0 + t * (245.0 - 24.0)), 0, 255).astype(np.uint8)
        _PAPER_LUT = lut
    return _PAPER_LUT


def make_sketch_bgr(work_bgr, alpha_mask=None, precomputed_base=None):
    import numpy as np
    import cv2

    h, w = work_bgr.shape[:2]
    combined = precomputed_base if precomputed_base is not None else make_sketch_base(work_bgr)

    # Subject-aware sketch emphasis via fast uint8 paper LUT (~6x faster than float32 RGB compose!)
    if alpha_mask is not None and alpha_mask.shape[:2] == (h, w):
        af = alpha_mask.astype(np.float32) * (1.0 / 255.0)
        sil = cv2.dilate(cv2.Canny(alpha_mask, 80, 180), np.ones((2, 2), np.uint8), iterations=1)
        fg_t = np.clip(combined * (1.0 / 255.0), 0.0, 1.0)
        fg_crisp = fg_t * fg_t * 0.22 + fg_t * 0.78  # fast approx of t^1.18 without pow()!
        bg_soft = 0.20 + 0.80 * fg_t
        t = bg_soft * (1.0 - af) + fg_crisp * af
        if sil.any():
            t = np.clip(t - (sil > 0).astype(np.float32) * 0.45, 0.0, 1.0)
        t_u8 = np.clip(t * 255.0 + 0.5, 0, 255).astype(np.uint8)
    else:
        t_u8 = np.clip(combined + 0.5, 0, 255).astype(np.uint8)

    return _get_paper_lut()[t_u8]


def extract_accent_hex_fast(bgr, alpha_mask) -> str:
    import numpy as np
    import cv2

    small_b = cv2.resize(bgr, (256, 144), interpolation=cv2.INTER_AREA)
    small_a = cv2.resize(alpha_mask, (256, 144), interpolation=cv2.INTER_AREA)
    small_rgb = cv2.cvtColor(small_b, cv2.COLOR_BGR2RGB)
    return extract_accent_hex(small_rgb, small_a)


def quick_subject_score(bgr, alpha_mask, bbox: dict) -> float:
    """~1.5ms fast subject-confidence score for subject-scan/photo-cutout (skips full 27-feature CV!)."""
    import numpy as np
    import cv2

    small = cv2.resize(bgr, (256, 144), interpolation=cv2.INTER_AREA)
    mask_s = cv2.resize(alpha_mask, (256, 144), interpolation=cv2.INTER_AREA)
    cov = float((mask_s > 110).mean())
    if cov <= 0.035 or cov >= 0.86:
        cov_score = 0.0
    elif cov < 0.11:
        cov_score = (cov - 0.035) / 0.075
    elif cov <= 0.58:
        cov_score = 1.0
    else:
        cov_score = (0.86 - cov) / 0.28

    bin_fg = (mask_s > 128).astype(np.uint8)
    total_fg = int(bin_fg.sum())
    if total_fg > 30:
        num_labels, _, stats, _ = cv2.connectedComponentsWithStats(bin_fg, connectivity=8)
        largest_cc_ratio = clamp01(int(stats[1:, cv2.CC_STAT_AREA].max()) / float(total_fg)) if num_labels > 1 else 0.0
    else:
        largest_cc_ratio = 0.0

    mask_clarity_n = clamp01((float(((mask_s > 190) | (mask_s < 30)).mean()) - 0.62) / 0.30)
    fg_px = mask_s > 170
    bg_px = mask_s < 40
    if int(fg_px.sum()) > 120 and int(bg_px.sum()) > 120:
        fg_sep = float(np.linalg.norm(small[fg_px].astype(np.float32).mean(axis=0) - small[bg_px].astype(np.float32).mean(axis=0)) / 255.0)
    else:
        fg_sep = 0.0
    fg_sep_n = clamp01((fg_sep - 0.08) / 0.22)
    border_fg = (float(bin_fg[0, :].mean()) + float(bin_fg[:, 0].mean()) + float(bin_fg[:, -1].mean())) / 3.0
    edge_clean = clamp01(1.0 - border_fg * 2.2)
    bw = float(bbox.get("w", 0.5))
    bh = float(bbox.get("h", 0.5))
    bcx = float(bbox.get("x", 0.25)) + bw * 0.5
    compactness_n = clamp01((cov / max(0.01, bw * bh) - 0.22) / 0.45)
    center_bias = 1.0 - min(1.0, abs(bcx - 0.5) * 1.8)
    return round(
        cov_score
        * (0.30 * largest_cc_ratio + 0.25 * mask_clarity_n + 0.20 * fg_sep_n + 0.15 * edge_clean + 0.10 * compactness_n)
        * (0.65 + 0.35 * center_bias),
        4,
    )


def extract_accent_hex(rgb, alpha_mask) -> str:
    import numpy as np

    fg = rgb[alpha_mask > 140]

    def pick(sample):
        if len(sample) < 60:
            return None
        if len(sample) > 6000:
            sample = sample[:: max(1, len(sample) // 6000)]
        f = sample.astype(np.float32) / 255.0
        cmax = f.max(axis=1)
        cmin = f.min(axis=1)
        sat = np.where(cmax > 1e-4, (cmax - cmin) / np.maximum(cmax, 1e-4), 0.0)
        valid = (cmax >= 0.24) & ~((cmax > 0.95) & (sat < 0.14))
        if int(valid.sum()) < 40:
            return None
        s_v, c_v, p_v = sat[valid], cmax[valid], sample[valid]
        score = s_v * (1.0 - np.abs(c_v - 0.66))
        top = p_v[np.argsort(score)[-min(180, len(score)) :]]
        med = np.median(top, axis=0).astype(int)
        return f"#{int(med[0]):02X}{int(med[1]):02X}{int(med[2]):02X}"

    return pick(fg) or pick(rgb.reshape(-1, 3)) or "#F5C2E7"


def compute_bbox(alpha_mask):
    import numpy as np
    import cv2

    # Run on 256x144 mask (~0.4ms vs 15ms at 1600x900) for identical normalized [0..1] bounds
    sh, sw = 144, 256
    am = cv2.resize(alpha_mask, (sw, sh), interpolation=cv2.INTER_AREA) if alpha_mask.shape[1] > sw else alpha_mask
    h, w = am.shape[:2]
    bin_m = (am > 135).astype(np.uint8)
    total_px = int(bin_m.sum())
    if total_px < 16:
        return {"x": 0.22, "y": 0.12, "w": 0.56, "h": 0.76, "cx": 0.50, "cy": 0.48, "coverage": 0.0}

    use_m = bin_m
    num_l, labels, stats, _ = cv2.connectedComponentsWithStats(bin_m, connectivity=8)
    if num_l > 2:
        areas = stats[1:, cv2.CC_STAT_AREA]
        max_a = int(areas.max())
        kept = np.zeros_like(bin_m)
        for idx in range(1, num_l):
            if int(stats[idx, cv2.CC_STAT_AREA]) >= max(10, int(max_a * 0.08)):
                kept[labels == idx] = 1
        if int(kept.sum()) >= 16:
            use_m = kept

    ys, xs = np.where(use_m > 0)
    x0 = float(np.percentile(xs, 1.0))
    x1 = float(np.percentile(xs, 99.0))
    y0 = float(np.percentile(ys, 1.0))
    y1 = float(np.percentile(ys, 99.0))
    cx = float(xs.mean()) / float(w)
    cy = float(ys.mean()) / float(h)
    bh_norm = max(0.08, (y1 - y0 + 1.0) / float(h))
    if bh_norm >= 0.52 and (y1 / float(h)) >= 0.82:
        cy = clamp01(y0 / float(h) + bh_norm * 0.36)
    cov = float(total_px) / float(max(1, w * h))
    return {
        "x": round(x0 / float(w), 4),
        "y": round(y0 / float(h), 4),
        "w": round(max(0.08, (x1 - x0 + 1.0) / float(w)), 4),
        "h": round(bh_norm, 4),
        "cx": round(cx, 4),
        "cy": round(cy, 4),
        "coverage": round(cov, 4),
    }


def extract_cv_metrics(rgb, alpha_mask, bbox: dict, pixel_art_score: float) -> dict:
    import numpy as np
    import cv2

    small = cv2.resize(rgb, (256, 144), interpolation=cv2.INTER_AREA)
    mask_s = cv2.resize(alpha_mask, (256, 144), interpolation=cv2.INTER_AREA)
    hsv = cv2.cvtColor(small, cv2.COLOR_RGB2HSV)
    H = hsv[..., 0].astype(np.float32)  # 0..179
    S = hsv[..., 1].astype(np.float32) / 255.0
    V = hsv[..., 2].astype(np.float32) / 255.0

    mean_sat = float(S.mean())
    mean_val = float(V.mean())
    dark_ratio = float((V < 0.22).mean())
    bright_ratio = float((V > 0.78).mean())
    vivid_ratio = float(((S > 0.55) & (V > 0.35)).mean())

    colored = (S > 0.20) & (V > 0.14)
    warm_ratio = float((colored & ((H <= 26) | (H >= 165))).mean())
    fire_sunset_ratio = float(((S > 0.48) & (V > 0.42) & ((H <= 20) | (H >= 170))).mean())
    gold_sun_ratio = float(((S > 0.30) & (V > 0.48) & (H >= 12) & (H <= 32)).mean())
    cool_blue_ratio = float((colored & (H >= 88) & (H <= 134)).mean())
    nature_green_ratio = float((colored & (H >= 34) & (H <= 82)).mean())

    # Hue diversity across 12 hue bins
    col_h = H[colored]
    if col_h.size > 120:
        hist, _ = np.histogram(col_h, bins=12, range=(0.0, 180.0))
        hue_diversity = float((hist > (col_h.size * 0.025)).mean())
    else:
        hue_diversity = 0.0

    # Edges, gradients & illustration flatness
    gray = cv2.cvtColor(small, cv2.COLOR_RGB2GRAY)
    edges = cv2.Canny(gray, 60, 150)
    edge_density = float((edges > 0).mean())
    gx = cv2.Sobel(gray, cv2.CV_32F, 1, 0, ksize=3)
    gy = cv2.Sobel(gray, cv2.CV_32F, 0, 1, ksize=3)
    agx, agy = np.abs(gx), np.abs(gy)
    grad_mag = np.hypot(agx, agy)
    flat_ratio = float((grad_mag < 16.0).mean())
    illustration_score = clamp01((flat_ratio - 0.48) / 0.25) * max(0.30, clamp01(edge_density / 0.05))

    # Radial center glow
    center_v = float(V[36:108, 64:192].mean())
    border_mask = np.ones((144, 256), dtype=bool)
    border_mask[24:120, 44:212] = False
    border_v = float(V[border_mask].mean())
    radial_glow = clamp01((center_v - border_v - 0.04) / 0.22)

    # Spatial sky vs water vs night sky
    top_slice = slice(0, 58)
    bot_slice = slice(86, 144)
    top_edges = float((edges[top_slice, :] > 0).mean())
    top_val = float(V[top_slice, :].mean())
    bot_val = float(V[bot_slice, :].mean())
    top_blue = float((colored[top_slice, :] & (H[top_slice, :] >= 88) & (H[top_slice, :] <= 134)).mean())
    top_warm = float((colored[top_slice, :] & ((H[top_slice, :] <= 28) | (H[top_slice, :] >= 165)) & (V[top_slice, :] > 0.45)).mean())
    sky_smooth = clamp01((0.068 - top_edges) / 0.052)
    sky_bright = clamp01((top_val - bot_val + 0.12) / 0.28)
    sky_score = clamp01(max(top_blue * 2.2, top_warm * 1.9, (top_val > 0.62) * 0.55) * sky_smooth * (0.45 + 0.55 * sky_bright))

    bot_blue = float((colored[bot_slice, :] & (H[bot_slice, :] >= 84) & (H[bot_slice, :] <= 136)).mean())
    ripple_ratio = float(agy[bot_slice, :].mean() / (agx[bot_slice, :].mean() + 1e-4))
    ripple_boost = clamp01((ripple_ratio - 1.15) / 0.55)
    water_score = clamp01(bot_blue * 1.85 * (0.28 + 0.72 * ripple_boost))

    v_top = V[top_slice, :]
    star_specks = float(((v_top - cv2.GaussianBlur(v_top, (5, 5), 0)) > 0.24).mean())
    star_boost = 1.0 if (0.0008 <= star_specks <= 0.045) else 0.0
    night_sky_score = clamp01(
        clamp01((dark_ratio - 0.35) / 0.35)
        * (0.45 * clamp01((0.35 - top_val) / 0.25) + 0.35 * max(star_boost, radial_glow) + 0.20 * clamp01(cool_blue_ratio * 3.0))
    )

    # Neon / cyberpunk with local glow contrast
    local_glow = V - cv2.GaussianBlur(V, (15, 15), 0)
    neon_hues = (
        ((H >= 125) & (H <= 168))
        | ((H >= 82) & (H <= 105))
        | ((H >= 165) & (H <= 179))
        | ((H >= 105) & (H <= 125))
    ) & (S > 0.60) & (V > 0.48)
    neon_area = float(neon_hues.mean())
    neon_glow = float((neon_hues & (local_glow > 0.10)).mean())
    neon_score = clamp01(
        (clamp01(neon_area / 0.14) * 0.45 + clamp01(neon_glow / 0.035) * 0.55)
        * (0.45 + 0.55 * clamp01(dark_ratio / 0.40))
    )

    # Sakura / floral pink (strictly H 148..176 to exclude H 0..18 skin tones!)
    sakura_mask = (H >= 148) & (H <= 176) & (S >= 0.12) & (S <= 0.62) & (V >= 0.56)
    sakura_ratio = float(sakura_mask.mean())
    petal_tex = 1.0 if (0.035 <= edge_density <= 0.17) else 0.55
    sakura_score = clamp01((sakura_ratio / 0.16) * (0.65 + 0.35 * max(bright_ratio, sky_score)) * petal_tex)

    # Monochrome / ink sketch / noir
    monochrome_score = clamp01((0.20 - mean_sat) / 0.16) * clamp01((0.08 - vivid_ratio) / 0.08)
    ink_sketch_score = monochrome_score * clamp01((edge_density - 0.03) / 0.08) * (0.45 + 0.55 * clamp01(mean_val / 0.65))
    noir_mood_score = monochrome_score * clamp01((0.45 - mean_val) / 0.35)

    # Architecture / urban geometry (cardinal gradient excess + HoughLinesP)
    strong = grad_mag > 40.0
    if int(strong.sum()) > 80:
        theta = np.degrees(np.arctan2(agy[strong], agx[strong]))  # 0..90
        cardinal = float(((theta <= 7.0) | (theta >= 83.0)).mean())
        diagonal = float(((theta >= 30.0) & (theta <= 60.0)).mean())
        ortho_excess = clamp01((cardinal - diagonal - 0.15) / 0.45)
    else:
        ortho_excess = 0.0
    lines = cv2.HoughLinesP(edges, 1, np.pi / 180.0, threshold=32, minLineLength=24, maxLineGap=4)
    line_count = 0 if lines is None else len(lines)
    line_score = clamp01(line_count / 35.0)
    arch_score = clamp01(0.55 * ortho_excess + 0.45 * line_score)

    # Continuous neural foreground subject quality score (tuned for RMBG-1.4 portraits & wide shots!)
    cov = float((mask_s > 110).mean())
    if cov <= 0.035 or cov >= 0.86:
        cov_score = 0.0
    elif cov < 0.11:
        cov_score = (cov - 0.035) / 0.075
    elif cov <= 0.58:
        cov_score = 1.0
    else:
        cov_score = (0.86 - cov) / 0.28

    bin_fg = (mask_s > 128).astype(np.uint8)
    total_fg = int(bin_fg.sum())
    if total_fg > 30:
        num_labels, _, stats, _ = cv2.connectedComponentsWithStats(bin_fg, connectivity=8)
        if num_labels > 1:
            max_cc = int(stats[1:, cv2.CC_STAT_AREA].max())
            largest_cc_ratio = clamp01(max_cc / float(total_fg))
        else:
            largest_cc_ratio = 0.0
    else:
        largest_cc_ratio = 0.0

    mask_clarity = float(((mask_s > 190) | (mask_s < 30)).mean())
    mask_clarity_n = clamp01((mask_clarity - 0.62) / 0.30)

    fg_px = mask_s > 170
    bg_px = mask_s < 40
    if int(fg_px.sum()) > 120 and int(bg_px.sum()) > 120:
        fg_mean = small[fg_px].astype(np.float32).mean(axis=0)
        bg_mean = small[bg_px].astype(np.float32).mean(axis=0)
        fg_sep = float(np.linalg.norm(fg_mean - bg_mean) / 255.0)
    else:
        fg_sep = 0.0
    fg_sep_n = clamp01((fg_sep - 0.08) / 0.22)

    # Top, left, right border leak (bottom excluded so anchored characters pass cleanly!)
    border_fg = (
        float(bin_fg[0, :].mean())
        + float(bin_fg[:, 0].mean())
        + float(bin_fg[:, -1].mean())
    ) / 3.0
    edge_clean = clamp01(1.0 - border_fg * 2.2)

    bw = float(bbox.get("w", 0.5))
    bh = float(bbox.get("h", 0.5))
    bcx = float(bbox.get("x", 0.25)) + bw * 0.5
    compactness_n = clamp01((cov / max(0.01, bw * bh) - 0.22) / 0.45)
    center_bias = 1.0 - min(1.0, abs(bcx - 0.5) * 1.8)

    subject_score = (
        cov_score
        * (
            0.30 * largest_cc_ratio
            + 0.25 * mask_clarity_n
            + 0.20 * fg_sep_n
            + 0.15 * edge_clean
            + 0.10 * compactness_n
        )
        * (0.65 + 0.35 * center_bias)
    )
    is_floating_emblem = (
        subject_score >= 0.52
        and cov <= 0.32
        and border_fg < 0.04
        and (float(bbox.get("y", 0.0)) + bh) < 0.88
    )
    is_portrait_hero = (
        subject_score >= 0.56
        and bh >= 0.42
        and (float(bbox.get("y", 0.0)) + bh) >= 0.78
    )

    return {
        "subject_score": round(subject_score, 4),
        "is_floating_emblem": is_floating_emblem,
        "is_portrait_hero": is_portrait_hero,
        "mean_sat": round(mean_sat, 4),
        "mean_val": round(mean_val, 4),
        "dark_ratio": round(dark_ratio, 4),
        "bright_ratio": round(bright_ratio, 4),
        "vivid_ratio": round(vivid_ratio, 4),
        "warm_ratio": round(warm_ratio, 4),
        "fire_sunset_ratio": round(fire_sunset_ratio, 4),
        "gold_sun_ratio": round(gold_sun_ratio, 4),
        "cool_blue_ratio": round(cool_blue_ratio, 4),
        "nature_green_ratio": round(nature_green_ratio, 4),
        "hue_diversity": round(hue_diversity, 4),
        "sky_score": round(sky_score, 4),
        "water_score": round(water_score, 4),
        "night_sky_score": round(night_sky_score, 4),
        "neon_score": round(neon_score, 4),
        "sakura_score": round(sakura_score, 4),
        "monochrome_score": round(monochrome_score, 4),
        "ink_sketch_score": round(ink_sketch_score, 4),
        "noir_mood_score": round(noir_mood_score, 4),
        "pixel_art_score": round(pixel_art_score, 4),
        "arch_score": round(arch_score, 4),
        "illustration_score": round(illustration_score, 4),
        "radial_glow": round(radial_glow, 4),
        "edge_density": round(edge_density, 4),
    }


# Async archival queue used in persistent HTTP worker mode:
# Returns 5ms BMP32-V4 immediately to Qt while compressing compact WebP + sketch + index off-thread!
_ARCHIVE_Q: "queue.Queue" = queue.Queue()
_ARCHIVE_STARTED = False
_ARCHIVE_LOCK = threading.Lock()


def _archive_loop():
    while True:
        item = _ARCHIVE_Q.get()
        if item is None:
            _ARCHIVE_Q.task_done()
            break
        try:
            (
                key,
                work_bgr,
                alpha,
                meta_path,
                cutout_webp_path,
                sketch_path,
                need_write_sketch,
                need_full_metrics,
                pixel_art_score,
                target_aspect,
                title,
                tags,
                is_animated,
                recent,
                image_path,
                cache_record,
            ) = item
            if need_write_sketch and not os.path.isfile(sketch_path):
                sketch_bgr = make_sketch_bgr(work_bgr, alpha)
                save_jpg_fast(sketch_path, sketch_bgr, 88)
            rec = dict(cache_record)
            if need_full_metrics:
                import cv2

                w_rgb = cv2.cvtColor(work_bgr, cv2.COLOR_BGR2RGB)
                cvm = extract_cv_metrics(w_rgb, alpha, rec["bbox"], pixel_art_score)
                ranked = score_transitions(
                    cvm,
                    title=title,
                    tags=tags,
                    is_animated=is_animated,
                    recent=recent,
                    source_path=image_path,
                )
                rec["cvMetrics"] = cvm
                rec["subjectScore"] = cvm.get("subject_score", rec.get("subjectScore", 0.75))
                rec["colorGrid"] = build_color_grid_rgb(w_rgb, 24, 14, target_aspect)
                rec["recommendedTransition"] = ranked["recommendedTransition"]
                rec["recommendedReason"] = ranked["recommendedReason"]
                rec["recommendations"] = ranked["recommendations"]
            with _get_key_lock(key):
                if not need_full_metrics and os.path.isfile(meta_path):
                    try:
                        with open(meta_path, "r", encoding="utf-8") as f:
                            existing = json.load(f)
                        if isinstance(existing.get("cvMetrics"), dict) and len(existing["cvMetrics"]) > 4:
                            for fk in ("cvMetrics", "subjectScore", "colorGrid", "recommendedTransition", "recommendedReason", "recommendations"):
                                if fk in existing and existing[fk] is not None:
                                    rec[fk] = existing[fk]
                    except Exception:
                        pass
                rec["cutoutPath"] = cutout_webp_path
                rec["sketchPath"] = sketch_path if os.path.isfile(sketch_path) else ""
                tmp_m = _unique_tmp(meta_path)
                try:
                    with open(tmp_m, "w", encoding="utf-8") as f:
                        json.dump(rec, f, ensure_ascii=True)
                    os.replace(tmp_m, meta_path)
                finally:
                    _cleanup_tmp(tmp_m)
            prune_cache(key)
        except Exception:
            pass
        finally:
            _ARCHIVE_Q.task_done()


def _ensure_archiver():
    global _ARCHIVE_STARTED
    with _ARCHIVE_LOCK:
        if not _ARCHIVE_STARTED:
            t = threading.Thread(target=_archive_loop, name="subject-archiver", daemon=True)
            t.start()
            _ARCHIVE_STARTED = True


def _flush_archiver(timeout: float = 4.0):
    if not _ARCHIVE_STARTED:
        return
    done = threading.Event()

    def _join():
        try:
            _ARCHIVE_Q.join()
        finally:
            done.set()

    t = threading.Thread(target=_join, daemon=True)
    t.start()
    done.wait(timeout=timeout)


def _mode_needs_sketch(mode: str) -> bool:
    m = (mode or "").strip().lower()
    return m in ("", "auto", "random", "drawing", "sketch", "edge-transition", "colouring-book", "cel-layers")


def _mode_needs_full(mode: str) -> bool:
    m = (mode or "").strip().lower()
    return m in ("", "auto", "random") or m.startswith("sand")


def cmd_prepare(
    image_path: str,
    allow_download: bool,
    is_animated: bool = False,
    title: str = "",
    tags: str = "",
    recent: list = None,
    old_path: str = "",
    target_aspect: float = 16.0 / 9.0,
    grid_only: bool = False,
    mode: str = "",
    async_archive: bool = False,
) -> dict:
    # ZERO heavy imports before cache lookup!
    if not image_path or not os.path.isfile(image_path):
        return {"ok": False, "error": "Image not found"}

    st = os.stat(image_path)
    src_mtime = int(st.st_mtime)
    src_size = int(st.st_size)
    aspect_tag = f"{target_aspect:.2f}"
    key_raw = f"{os.path.abspath(image_path).lower()}|{src_size}|{src_mtime}|{aspect_tag}|v5"
    key = hashlib.sha1(key_raw.encode("utf-8")).hexdigest()[:16]

    cdir = cache_dir()
    meta_path = os.path.join(cdir, key + ".json")
    frame_path = os.path.join(cdir, key + "_frame.jpg")
    cutout_webp_path = os.path.join(cdir, key + "_cutout.webp")
    sketch_path = os.path.join(cdir, key + "_sketch.jpg")
    need_sketch_now = _mode_needs_sketch(mode)
    is_gif_ext = image_path.lower().endswith(".gif")

    if os.path.isfile(meta_path):
        try:
            with open(meta_path, "r", encoding="utf-8") as f:
                cached = json.load(f)
            c_cut = cutout_webp_path if os.path.isfile(cutout_webp_path) else ""
            need_full_c = _mode_needs_full(mode)
            sketch_ok = (not need_sketch_now) or os.path.isfile(sketch_path)
            frame_ok = (not is_gif_ext) or os.path.isfile(frame_path)
            metrics_ok = (not need_full_c) or (bool(cached.get("colorGrid")) and isinstance(cached.get("cvMetrics"), dict) and len(cached["cvMetrics"]) > 4)
            if c_cut and sketch_ok and frame_ok and metrics_ok:
                out = dict(cached)
                out["cutoutPath"] = c_cut
                out["sketchPath"] = sketch_path if os.path.isfile(sketch_path) else ""
                out["framePath"] = frame_path if os.path.isfile(frame_path) else ""
                out["srcMtime"] = src_mtime
                out["srcSize"] = src_size
                if isinstance(cached.get("cvMetrics"), dict) and len(cached["cvMetrics"]) > 4:
                    ranked = score_transitions(
                        cached["cvMetrics"],
                        title=title,
                        tags=tags,
                        is_animated=is_animated,
                        recent=recent,
                        source_path=image_path,
                    )
                    out.update(ranked)
                out["ok"] = True
                out["cached"] = True
                out["desktopLayout"] = get_desktop_layout()
                if old_path and os.path.isfile(old_path):
                    old_grid = build_color_grid_from_path(old_path, target_aspect)
                    if old_grid:
                        out["oldColorGrid"] = old_grid
                return out
        except Exception:
            pass

    # Ultra-fast grid-only path for Sand transitions (~15ms, skips neural segmentation!)
    if grid_only:
        import cv2

        orig_bgr, orig_w, orig_h, _ = load_source_bgr(image_path)
        orig_rgb = cv2.cvtColor(orig_bgr, cv2.COLOR_BGR2RGB)
        cgrid = build_color_grid_rgb(orig_rgb, 24, 14, target_aspect)
        out = {
            "ok": True,
            "cached": False,
            "gridOnly": True,
            "sourcePath": os.path.abspath(image_path),
            "srcMtime": src_mtime,
            "srcSize": src_size,
            "width": orig_w,
            "height": orig_h,
            "colorGrid": cgrid,
            "desktopLayout": get_desktop_layout(),
        }
        if old_path and os.path.isfile(old_path):
            old_grid = build_color_grid_from_path(old_path, target_aspect)
            if old_grid:
                out["oldColorGrid"] = old_grid
        return out

    # Cache miss: load image + run GPU-accelerated RMBG-1.4 FP16 (or CPU fallback)
    import numpy as np
    import cv2

    orig_bgr, orig_w, orig_h, is_gif = load_source_bgr(image_path)
    # detect_pixel_art is channel-order invariant (runs on 256x256 crop -> skips full-res BGR->RGB!)
    pixel_art_score = detect_pixel_art(orig_bgr, is_gif)

    work_bgr = prepare_working_bgr(orig_bgr, is_gif, pixel_art_score)
    fh, fw = work_bgr.shape[:2]
    need_frame_file = is_gif or max(orig_w, orig_h) < 720
    m_low = (mode or "").strip().lower()
    need_full_metrics_now = (not async_archive) or _mode_needs_full(mode)

    # Overlap sketch/frame ONLY when required now with GPU inference (zero wasted CPU thread overhead!)
    sketch_base = None
    color_grid = None
    if need_sketch_now or need_frame_file:
        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as bg_ex:
            fut_sketch = bg_ex.submit(make_sketch_base, work_bgr) if need_sketch_now else None
            fut_frame = bg_ex.submit(save_jpg_fast, frame_path, work_bgr, 90) if need_frame_file else None
            raw_alpha_f, method = segment_neural_fast(work_bgr, allow_download=allow_download)
            if fut_sketch is not None:
                sketch_base = fut_sketch.result()
            if fut_frame is not None:
                fut_frame.result()
    else:
        raw_alpha_f, method = segment_neural_fast(work_bgr, allow_download=allow_download)

    if raw_alpha_f is not None:
        bgra, alpha = refine_alpha_and_decontaminate(work_bgr, raw_alpha_f)
    else:
        work_rgb_fb = cv2.cvtColor(work_bgr, cv2.COLOR_BGR2RGB)
        alpha = segment_opencv_fallback(work_rgb_fb)
        bgra = np.empty((fh, fw, 4), dtype=np.uint8)
        bgra[..., :3] = work_bgr
        bgra[..., 3] = alpha
        bgra[alpha == 0, :3] = 0

    # Write permanent compact RGBA WebP (method=0, ~68-150ms, 100% native Qt 6 alpha) in parallel with bbox/accent!
    with concurrent.futures.ThreadPoolExecutor(max_workers=3) as ex:
        fut_bbox = ex.submit(compute_bbox, alpha)
        fut_accent = ex.submit(extract_accent_hex_fast, work_bgr, alpha)
        fut_cut = ex.submit(save_webp_alpha_fast, cutout_webp_path, bgra, 88, True)
        active_cutout_path = cutout_webp_path

        fut_sk_save = None
        if need_sketch_now or not async_archive:
            sketch_bgr = make_sketch_bgr(work_bgr, alpha, precomputed_base=sketch_base)
            fut_sk_save = ex.submit(save_jpg_fast, sketch_path, sketch_bgr, 88)

        bbox = fut_bbox.result()
        accent = fut_accent.result()
        if need_full_metrics_now:
            work_rgb = cv2.cvtColor(work_bgr, cv2.COLOR_BGR2RGB)
            color_grid = build_color_grid_rgb(work_rgb, 24, 14, target_aspect)
            cv_metrics = extract_cv_metrics(work_rgb, alpha, bbox, pixel_art_score)
            ranked = score_transitions(
                cv_metrics,
                title=title,
                tags=tags,
                is_animated=is_animated,
                recent=recent,
                source_path=image_path,
            )
            sub_score = cv_metrics.get("subject_score", 0.0)
        else:
            sub_score = quick_subject_score(work_bgr, alpha, bbox)
            cv_metrics = {"subject_score": sub_score}
            ranked = {
                "recommendedTransition": m_low or "subject-scan",
                "recommendedReason": "Focused hero subject",
                "recommendations": [{"mode": m_low or "subject-scan", "score": sub_score, "reason": "Focused hero subject"}],
            }

        fut_cut.result()
        if fut_sk_save is not None:
            fut_sk_save.result()

    cache_record = {
        "ok": True,
        "cached": False,
        "method": method,
        "sourcePath": os.path.abspath(image_path),
        "srcMtime": src_mtime,
        "srcSize": src_size,
        "framePath": frame_path if need_frame_file else "",
        "cutoutPath": active_cutout_path,
        "sketchPath": sketch_path if os.path.isfile(sketch_path) else "",
        "width": orig_w,
        "height": orig_h,
        "frameWidth": int(fw),
        "frameHeight": int(fh),
        "bbox": bbox,
        "subjectScore": sub_score,
        "accent": accent,
        "colorGrid": color_grid,
        "cvMetrics": cv_metrics,
        "recommendedTransition": ranked["recommendedTransition"],
        "recommendedReason": ranked["recommendedReason"],
        "recommendations": ranked["recommendations"],
    }

    def _write_meta_locked():
        with _get_key_lock(key):
            rec_to_write = dict(cache_record)
            if not need_full_metrics_now and os.path.isfile(meta_path):
                try:
                    with open(meta_path, "r", encoding="utf-8") as f:
                        existing = json.load(f)
                    if isinstance(existing.get("cvMetrics"), dict) and len(existing["cvMetrics"]) > 4:
                        for fk in ("cvMetrics", "subjectScore", "colorGrid", "recommendedTransition", "recommendedReason", "recommendations"):
                            if fk in existing and existing[fk] is not None:
                                rec_to_write[fk] = existing[fk]
                except Exception:
                    pass
            rec_to_write["sketchPath"] = sketch_path if os.path.isfile(sketch_path) else ""
            tmp_m = _unique_tmp(meta_path)
            try:
                with open(tmp_m, "w", encoding="utf-8") as f:
                    json.dump(rec_to_write, f, ensure_ascii=True)
                os.replace(tmp_m, meta_path)
            except Exception:
                pass
            finally:
                _cleanup_tmp(tmp_m)

    if async_archive:
        # Write immediate meta pointing to permanent WebP, then generate off-critical-path
        # sketch + full CV metrics + cache index + prune completely off-thread!
        _write_meta_locked()
        _ensure_archiver()
        _ARCHIVE_Q.put(
            (
                key,
                work_bgr,
                alpha,
                meta_path,
                cutout_webp_path,
                sketch_path,
                not need_sketch_now,
                not need_full_metrics_now,
                pixel_art_score,
                target_aspect,
                title,
                tags,
                is_animated,
                recent,
                image_path,
                cache_record,
            )
        )
    else:
        _write_meta_locked()
        prune_cache(key)

    result = dict(cache_record)
    result["desktopLayout"] = get_desktop_layout()
    result["provider"] = _SEG_STATE.get("provider", "")
    result["deviceName"] = _SEG_STATE.get("deviceName", "")
    result["fallbackNotice"] = _SEG_STATE.get("fallbackNotice", "") if method != "opencv" else "ONNX unavailable — using OpenCV GrabCut fallback"
    result["onBattery"] = bool(get_power_status().get("onBattery", False))
    if old_path and os.path.isfile(old_path):
        old_grid = build_color_grid_from_path(old_path, target_aspect)
        if old_grid:
            result["oldColorGrid"] = old_grid
    return result


def _find_active_wpe_hwnd(bbox=None):
    """Return (hwnd, left, top, w, h) for active desktop Wallpaper Engine child window, or None."""
    try:
        import ctypes
        import ctypes.wintypes as wintypes

        user32, _, _, _, WNDENUMPROC = _get_win32()
        try:
            user32.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))
        except Exception:
            pass
        found = []

        def check_child(hwnd, _lp):
            if not user32.IsWindowVisible(hwnd):
                return True
            cls = ctypes.create_unicode_buffer(128)
            user32.GetClassNameW(hwnd, cls, 128)
            c = cls.value
            if c in ("WPEUIFadeWindow", "WPETrayWindow", "WPEEventWindow"):
                return True
            if c.startswith("WPE") or "Wallpaper" in c:
                rect = wintypes.RECT()
                user32.GetWindowRect(hwnd, ctypes.byref(rect))
                w = rect.right - rect.left
                h = rect.bottom - rect.top
                if w >= 640 and h >= 360:
                    overlap = 0
                    if bbox is not None:
                        ix0 = max(rect.left, bbox[0])
                        iy0 = max(rect.top, bbox[1])
                        ix1 = min(rect.right, bbox[2])
                        iy1 = min(rect.bottom, bbox[3])
                        if ix1 > ix0 and iy1 > iy0:
                            overlap = (ix1 - ix0) * (iy1 - iy0)
                    found.append((overlap, w * h, int(hwnd), rect.left, rect.top, w, h))
            return True

        child_cb = WNDENUMPROC(check_child)

        def check_top(hwnd, _lp):
            cls = ctypes.create_unicode_buffer(64)
            user32.GetClassNameW(hwnd, cls, 64)
            if cls.value in ("Progman", "WorkerW"):
                user32.EnumChildWindows(hwnd, child_cb, 0)
            return True

        user32.EnumWindows(WNDENUMPROC(check_top), 0)
        if not found:
            return None
        found.sort(reverse=True)
        _, _, hwnd, left, top, w, h = found[0]
        return (hwnd, left, top, w, h)
    except Exception:
        return None


def _printwindow_hwnd_to_pil(hwnd, crop_box=None):
    """Capture an HWND with PrintWindow(PW_RENDERFULLCONTENT) and reject solid-black failures."""
    try:
        import ctypes
        import ctypes.wintypes as wintypes
        from PIL import Image

        user32, gdi32, _, _, _ = _get_win32()
        rect = wintypes.RECT()
        if not user32.GetWindowRect(hwnd, ctypes.byref(rect)):
            return None
        w = rect.right - rect.left
        h = rect.bottom - rect.top
        if w < 16 or h < 16 or w > 8192 or h > 8192:
            return None

        hwnd_dc = user32.GetDC(hwnd)
        if not hwnd_dc:
            return None
        mem_dc = None
        bmp = None
        old_bmp = None
        ok = 0
        lines = 0
        buf = None
        try:
            mem_dc = gdi32.CreateCompatibleDC(hwnd_dc)
            if not mem_dc:
                return None
            bmp = gdi32.CreateCompatibleBitmap(hwnd_dc, w, h)
            if not bmp:
                return None
            old_bmp = gdi32.SelectObject(mem_dc, bmp)
            ok = user32.PrintWindow(hwnd, mem_dc, 2)  # PW_RENDERFULLCONTENT
            if not ok:
                ok = user32.PrintWindow(hwnd, mem_dc, 0)
            if not ok:
                return None

            class BITMAPINFOHEADER(ctypes.Structure):
                _fields_ = [
                    ("biSize", wintypes.DWORD),
                    ("biWidth", wintypes.LONG),
                    ("biHeight", wintypes.LONG),
                    ("biPlanes", wintypes.WORD),
                    ("biBitCount", wintypes.WORD),
                    ("biCompression", wintypes.DWORD),
                    ("biSizeImage", wintypes.DWORD),
                    ("biXPelsPerMeter", wintypes.LONG),
                    ("biYPelsPerMeter", wintypes.LONG),
                    ("biClrUsed", wintypes.DWORD),
                    ("biClrImportant", wintypes.DWORD),
                ]

            bmi = BITMAPINFOHEADER()
            bmi.biSize = ctypes.sizeof(BITMAPINFOHEADER)
            bmi.biWidth = w
            bmi.biHeight = -h
            bmi.biPlanes = 1
            bmi.biBitCount = 32
            bmi.biCompression = 0

            buf = (ctypes.c_ubyte * (w * h * 4))()
            lines = gdi32.GetDIBits(mem_dc, bmp, 0, h, buf, ctypes.byref(bmi), 0)
        finally:
            if mem_dc and old_bmp:
                gdi32.SelectObject(mem_dc, old_bmp)
            if bmp:
                gdi32.DeleteObject(bmp)
            if mem_dc:
                gdi32.DeleteDC(mem_dc)
            user32.ReleaseDC(hwnd, hwnd_dc)

        if not ok or lines == 0 or buf is None:
            return None
        im = Image.frombuffer("RGBA", (w, h), bytes(buf), "raw", "BGRA", 0, 1).convert("RGB")
        if crop_box is not None:
            x0, y0, x1, y1 = crop_box
            x0 = max(0, min(w - 1, x0))
            y0 = max(0, min(h - 1, y0))
            x1 = max(x0 + 1, min(w, x1))
            y1 = max(y0 + 1, min(h, y1))
            if (x0, y0, x1, y1) != (0, 0, w, h):
                im = im.crop((x0, y0, x1, y1))
        probe = im.resize((24, 14), Image.Resampling.BOX).tobytes()
        avg = sum(probe) / float(max(1, len(probe)))
        if avg <= 4.0:
            return None
        return im
    except Exception:
        return None


def _try_printwindow_wpe(wpe_info=None, bbox=None):
    """Capture Wallpaper Engine's live desktop frame (zero YASB bar / zero desktop icons!).
    On Windows 11 24H2+, PrintWindow on child WPEDesktop* windows returns black, whereas
    their parent WorkerW (behind SHELLDLL_DefView) and CEF's `Intermediate D3D Window` work cleanly.
    """
    try:
        import ctypes
        import ctypes.wintypes as wintypes

        info = wpe_info if wpe_info is not None else _find_active_wpe_hwnd(bbox=bbox)
        if not info:
            return None
        wpe_hwnd, wpe_l, wpe_t, wpe_w, wpe_h = info
        user32, _, _, _, WNDENUMPROC = _get_win32()

        # Intersect the target monitor bbox (when given) with the WPE window rect
        target_l, target_t, target_r, target_b = wpe_l, wpe_t, wpe_l + wpe_w, wpe_t + wpe_h
        if bbox is not None:
            ix0 = max(target_l, bbox[0])
            iy0 = max(target_t, bbox[1])
            ix1 = min(target_r, bbox[2])
            iy1 = min(target_b, bbox[3])
            if ix1 - ix0 >= 64 and iy1 - iy0 >= 64:
                target_l, target_t, target_r, target_b = ix0, iy0, ix1, iy1

        wpe_crop = None
        if target_l > wpe_l or target_t > wpe_t or target_r < (wpe_l + wpe_w) or target_b < (wpe_t + wpe_h):
            wpe_crop = (target_l - wpe_l, target_t - wpe_t, target_r - wpe_l, target_b - wpe_t)

        candidates = []
        par = user32.GetParent(wpe_hwnd)
        if par:
            p_cls = ctypes.create_unicode_buffer(64)
            user32.GetClassNameW(par, p_cls, 64)
            if p_cls.value == "WorkerW" and not user32.FindWindowExW(par, 0, "SHELLDLL_DefView", None):
                prect = wintypes.RECT()
                crop_box = None
                if user32.GetWindowRect(par, ctypes.byref(prect)):
                    pw = prect.right - prect.left
                    ph = prect.bottom - prect.top
                    rx = target_l - prect.left
                    ry = target_t - prect.top
                    rw = target_r - target_l
                    rh = target_b - target_t
                    if rx > 0 or ry > 0 or rw < pw or rh < ph:
                        crop_box = (rx, ry, rx + rw, ry + rh)
                candidates.append((int(par), crop_box))

        d3d_children = []

        def find_d3d(ch, _lp):
            if not user32.IsWindowVisible(ch):
                return True
            cc = ctypes.create_unicode_buffer(64)
            user32.GetClassNameW(ch, cc, 64)
            if cc.value == "Intermediate D3D Window":
                d3d_children.append(int(ch))
                return False
            return True

        user32.EnumChildWindows(wpe_hwnd, WNDENUMPROC(find_d3d), 0)
        for ch in d3d_children:
            candidates.append((ch, wpe_crop))

        candidates.append((wpe_hwnd, wpe_crop))

        for cand_hwnd, crop_box in candidates:
            im = _printwindow_hwnd_to_pil(cand_hwnd, crop_box=crop_box)
            if im is not None:
                return im
        return None
    except Exception:
        return None


def _try_windows_static_wallpaper():
    """Read Windows' actual static wallpaper file (Registry or TranscodedWallpaper) — ZERO top bar, ZERO open apps!"""
    try:
        import winreg
        from PIL import Image, ImageOps

        candidates = []
        try:
            with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Control Panel\Desktop") as k:
                val, _ = winreg.QueryValueEx(k, "WallPaper")
                if val and isinstance(val, str) and os.path.isfile(val):
                    candidates.append(val)
        except Exception:
            pass
        appdata = os.environ.get("APPDATA") or ""
        if appdata:
            tc = os.path.join(appdata, "Microsoft", "Windows", "Themes", "TranscodedWallpaper")
            if os.path.isfile(tc):
                candidates.append(tc)
        for p in candidates:
            try:
                with Image.open(p) as im:
                    return ImageOps.exif_transpose(im).convert("RGB")
            except Exception:
                continue
    except Exception:
        pass
    return None


def _parse_hex_rgb(hex_str: str):
    s = str(hex_str or "").strip().lstrip("#")
    if len(s) == 6:
        try:
            return (int(s[0:2], 16), int(s[2:4], 16), int(s[4:6], 16))
        except Exception:
            pass
    return (0, 0, 0)


def _build_color_grid_pil(
    img,
    cols: int = 24,
    rows: int = 14,
    target_aspect: float = 16.0 / 9.0,
    fit_mode: str = "fill",
    bg_color: str = "#000000",
) -> dict:
    from PIL import Image

    rgb_im = img.convert("RGB")
    w, h = rgb_im.size
    eff_mode = (fit_mode or "fill").strip().lower()
    cur_aspect = w / float(max(1, h))

    if eff_mode == "stretch":
        framed = rgb_im
    elif eff_mode == "fit":
        ch = 140
        cw = max(24, int(round(ch * target_aspect)))
        scale = min(cw / float(max(1, w)), ch / float(max(1, h)))
        nw = max(1, int(round(w * scale)))
        nh = max(1, int(round(h * scale)))
        canvas = Image.new("RGB", (cw, ch), _parse_hex_rgb(bg_color))
        resized = rgb_im.resize((nw, nh), Image.Resampling.BOX)
        canvas.paste(resized, ((cw - nw) // 2, (ch - nh) // 2))
        framed = canvas
    elif cur_aspect > target_aspect * 1.02:
        nw = max(1, int(round(h * target_aspect)))
        x0 = (w - nw) // 2
        framed = rgb_im.crop((x0, 0, x0 + nw, h))
    elif cur_aspect < target_aspect * 0.98:
        nh = max(1, int(round(w / target_aspect)))
        y0 = int(round((h - nh) / 3.0)) if eff_mode in ("fill", "span") else ((h - nh) // 2)
        y0 = max(0, min(h - nh, y0))
        framed = rgb_im.crop((0, y0, w, y0 + nh))
    else:
        framed = rgb_im

    small = framed.resize((cols, rows), Image.Resampling.BOX)
    raw = small.tobytes()
    colors = [f"#{raw[i]:02X}{raw[i + 1]:02X}{raw[i + 2]:02X}" for i in range(0, len(raw), 3)]
    return {"cols": cols, "rows": rows, "colors": colors}


def cmd_capture(out_path: str, bbox_str: str = "", no_static: bool = False) -> dict:
    from PIL import Image, ImageGrab

    try:
        os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
        bbox = None
        if bbox_str:
            parts = [int(round(float(x))) for x in bbox_str.split(",") if x.strip()]
            if len(parts) == 4 and parts[2] > 0 and parts[3] > 0:
                bbox = (parts[0], parts[1], parts[0] + parts[2], parts[1] + parts[3])

        # 1) Prefer direct WPELiveWallpaper / parent WorkerW capture when WE is active (zero YASB bar, zero open apps!)
        # 2) Only read Windows' Registry / TranscodedWallpaper static file when WE is NOT active (and no_static is False) —
        #    otherwise a PrintWindow hiccup on WE would show the stale last static wallpaper instead of the live WE frame!
        wpe_info = _find_active_wpe_hwnd(bbox=bbox)
        source_kind = ""
        img = _try_printwindow_wpe(wpe_info, bbox=bbox) if wpe_info is not None else None
        if img is not None:
            source_kind = "wpe"
        elif not no_static and wpe_info is None:
            img = _try_windows_static_wallpaper()
            if img is not None:
                source_kind = "static"
        if img is None:
            source_kind = "screen"
            if bbox is not None:
                img = ImageGrab.grab(bbox=bbox, all_screens=True)
            else:
                img = ImageGrab.grab()

        orig_w, orig_h = img.width, img.height
        # Downscale ultra-high-res static wallpapers (>2560px) before JPEG save so transition capture
        # finishes well under desktopCaptureProc's 6s timeout while preserving orig_w/orig_h metadata.
        save_img = img
        if max(orig_w, orig_h) > 2560:
            sc = 2560.0 / float(max(orig_w, orig_h))
            save_img = img.resize(
                (max(1, int(round(orig_w * sc))), max(1, int(round(orig_h * sc)))),
                Image.Resampling.BILINEAR,
            )

        out_dir = os.path.dirname(os.path.abspath(out_path))
        out_base = os.path.basename(out_path)
        try:
            now_s = time.time()
            for fn in os.listdir(out_dir):
                if (fn.startswith(out_base + ".") or fn.startswith("transition_old_")) and fn.endswith(".tmp"):
                    fp = os.path.join(out_dir, fn)
                    try:
                        if os.path.isfile(fp) and (now_s - os.path.getmtime(fp)) > 30.0:
                            os.remove(fp)
                    except OSError:
                        pass
        except OSError:
            pass

        tmp_path = _unique_tmp(out_path)
        try:
            save_img.save(tmp_path, format="JPEG", quality=88)
            os.replace(tmp_path, out_path)
        finally:
            _cleanup_tmp(tmp_path)

        desktop_layout = get_desktop_layout()
        if source_kind == "static":
            fit_mode = str(desktop_layout.get("fitMode") or "fill")
            bg_color = str(desktop_layout.get("bgColor") or "#000000")
            target_aspect = 16.0 / 9.0
            if bbox is not None:
                bw = max(1, bbox[2] - bbox[0])
                bh = max(1, bbox[3] - bbox[1])
                target_aspect = bw / float(bh)
            elif fit_mode == "span" and isinstance(desktop_layout.get("virtualRect"), dict):
                vr = desktop_layout["virtualRect"]
                if vr.get("w", 0) > 0 and vr.get("h", 0) > 0:
                    target_aspect = vr["w"] / float(vr["h"])
            elif desktop_layout.get("monitors"):
                mons = desktop_layout["monitors"]
                prim = next((m for m in mons if m.get("x") == 0 and m.get("y") == 0), mons[0])
                if prim.get("w", 0) > 0 and prim.get("h", 0) > 0:
                    target_aspect = prim["w"] / float(prim["h"])
            color_grid = _build_color_grid_pil(
                save_img,
                cols=24,
                rows=14,
                target_aspect=target_aspect,
                fit_mode=fit_mode,
                bg_color=bg_color,
            )
        else:
            # Sample 24x14 true pixel RGB grid directly in memory (+1ms, zero cv2/numpy import, zero deprecation warnings!)
            small = save_img.convert("RGB").resize((24, 14), Image.Resampling.BOX)
            raw = small.tobytes()
            colors = [f"#{raw[i]:02X}{raw[i + 1]:02X}{raw[i + 2]:02X}" for i in range(0, len(raw), 3)]
            color_grid = {"cols": 24, "rows": 14, "colors": colors}

        return {
            "ok": True,
            "path": os.path.abspath(out_path),
            "width": orig_w,
            "height": orig_h,
            "isStatic": source_kind == "static",
            "desktopLayout": desktop_layout,
            "colorGrid": color_grid,
        }
    except Exception as ex:
        return {"ok": False, "error": str(ex)}


def cmd_grid(image_path: str, target_aspect: float = 16.0 / 9.0) -> dict:
    if not image_path or not os.path.isfile(image_path):
        return {"ok": False, "error": "Image not found"}
    grid = build_color_grid_from_path(image_path, target_aspect)
    if not grid:
        return {"ok": False, "error": "Grid extraction failed"}
    return {"ok": True, "colorGrid": grid}


def cmd_crop(src_path: str, dst_path: str, rx: float, ry: float, rw: float, rh: float, max_width: int = 0) -> dict:
    """Lossless/high-quality aspect-locked crop & save copy (supports PNG, JPG, WebP, AVIF, BMP)."""
    from PIL import Image, ImageOps

    if not src_path or not os.path.isfile(src_path):
        return {"ok": False, "error": "Source image not found"}
    if not dst_path:
        return {"ok": False, "error": "Destination path required"}
    try:
        with Image.open(src_path) as raw_im:
            im = ImageOps.exif_transpose(raw_im)
            w, h = im.size
            x0 = max(0, min(w - 1, int(round(max(0.0, min(1.0, float(rx))) * w))))
            y0 = max(0, min(h - 1, int(round(max(0.0, min(1.0, float(ry))) * h))))
            cw = max(16, int(round(max(0.01, min(1.0, float(rw))) * w)))
            ch = max(16, int(round(max(0.01, min(1.0, float(rh))) * h)))
            x1 = min(w, x0 + cw)
            y1 = min(h, y0 + ch)
            if x1 - x0 < 16:
                x0 = max(0, x1 - 16)
            if y1 - y0 < 16:
                y0 = max(0, y1 - 16)
            cropped = im.crop((x0, y0, x1, y1))
            if max_width > 0 and cropped.width > max_width:
                sc = float(max_width) / float(cropped.width)
                cropped = cropped.resize((max_width, max(1, int(round(cropped.height * sc)))), Image.Resampling.LANCZOS)
            os.makedirs(os.path.dirname(os.path.abspath(dst_path)), exist_ok=True)
            ext = os.path.splitext(dst_path)[1].lower()
            tmp = _unique_tmp(dst_path)
            try:
                if ext == ".png":
                    cropped.save(tmp, format="PNG", compress_level=6)
                elif ext == ".webp":
                    cropped.save(tmp, format="WEBP", quality=94, method=4)
                else:
                    if cropped.mode not in ("RGB", "L"):
                        cropped = cropped.convert("RGB")
                    cropped.save(tmp, format="JPEG", quality=95, subsampling=0)
                os.replace(tmp, dst_path)
            finally:
                _cleanup_tmp(tmp)
            return {
                "ok": True,
                "path": os.path.abspath(dst_path),
                "width": int(cropped.width),
                "height": int(cropped.height),
            }
    except Exception as ex:
        return {"ok": False, "error": str(ex)}


def cmd_status() -> dict:
    cfg = load_subject_config()
    pwr = get_power_status()
    return {
        "ok": True,
        "config": cfg,
        "power": pwr,
        "adapters": enumerate_dml_adapters(),
        "cache": get_cache_stats(),
        "provider": _SEG_STATE.get("provider", ""),
        "method": _SEG_STATE.get("method", ""),
        "deviceName": _SEG_STATE.get("deviceName", ""),
        "fallbackNotice": _SEG_STATE.get("fallbackNotice", ""),
    }


# ── Persistent Warm GPU HTTP Worker (zero Python/ORT/GPU startup latency!) ──

_LOCAL_OPENER = urllib.request.build_opener(urllib.request.ProxyHandler({}))


def _pid_alive(pid: int) -> bool:
    if pid <= 0:
        return False
    try:
        import ctypes
        from ctypes import wintypes

        _, _, k32, _, _ = _get_win32()
        h = k32.OpenProcess(0x1000, False, int(pid))  # PROCESS_QUERY_LIMITED_INFORMATION
        if not h:
            return False
        try:
            code = wintypes.DWORD(0)
            ok = k32.GetExitCodeProcess(h, ctypes.byref(code))
            return bool(ok and code.value == 259)  # STILL_ACTIVE
        finally:
            k32.CloseHandle(h)
    except Exception:
        return False


def _probe_worker(port: int, token: str, timeout: float = 1.5):
    try:
        url = f"http://127.0.0.1:{int(port)}/health?t={urllib.parse.quote(str(token))}"
        with _LOCAL_OPENER.open(url, timeout=timeout) as r:
            if r.status == 200:
                return json.loads(r.read().decode("utf-8"))
    except Exception:
        pass
    return None


def cmd_worker_start(idle_sec: int = 90) -> dict:
    st_path = worker_state_path()

    def _try_reuse(timeout_s: float = 0.35):
        if not os.path.isfile(st_path):
            return None
        try:
            with open(st_path, "r", encoding="utf-8") as f:
                st = json.load(f)
            pid = int(st.get("pid") or 0)
            port = int(st.get("port") or 0)
            tok_cur = str(st.get("token") or "")
            if port > 0 and tok_cur and _pid_alive(pid):
                h = _probe_worker(port, tok_cur, timeout=timeout_s)
                if h and h.get("ok"):
                    return {
                        "ok": True,
                        "reused": True,
                        "port": port,
                        "token": tok_cur,
                        "pid": pid,
                        "ready": bool(h.get("ready")),
                        "provider": h.get("provider", ""),
                    }
        except Exception:
            pass
        return None

    # 1) Reuse already-running warm worker in ~2ms (tight 350ms loopback probe avoids dead-port stalls)
    reused = _try_reuse(timeout_s=0.35)
    if reused is not None:
        return reused

    # 2) Spawn hidden pythonw worker (CREATE_NO_WINDOW only; DETACHED_PROCESS is mutually exclusive)
    py_exe = sys.executable
    pyw = os.path.join(os.path.dirname(py_exe), "pythonw.exe")
    launcher = pyw if os.path.isfile(pyw) else py_exe
    flags = 0x08000000  # CREATE_NO_WINDOW

    def _spawn(token_val: str):
        cmd = [
            launcher, "-B", os.path.abspath(__file__),
            "--serve", "--token", token_val, "--idle", str(max(60, int(idle_sec))),
        ]
        return subprocess.Popen(
            cmd,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            creationflags=flags,
            close_fds=True,
        )

    tok = secrets.token_hex(12)
    try:
        proc = _spawn(tok)
    except Exception as ex:
        return {"ok": False, "error": f"Failed to spawn worker: {ex}"}

    # 3) Wait up to 4.5s for HTTP listener to bind; retry once if child exited on teardown mutex race
    retried = False
    deadline = time.monotonic() + 4.5
    while time.monotonic() < deadline:
        time.sleep(0.03)
        if os.path.isfile(st_path):
            try:
                with open(st_path, "r", encoding="utf-8") as f:
                    st = json.load(f)
                tok2 = str(st.get("token") or "")
                port = int(st.get("port") or 0)
                pid2 = int(st.get("pid") or 0)
                if port > 0 and tok2:
                    if tok2 == tok:
                        h = _probe_worker(port, tok2, timeout=0.3)
                        if h and h.get("ok"):
                            return {
                                "ok": True,
                                "reused": False,
                                "port": port,
                                "token": tok2,
                                "pid": pid2,
                                "ready": bool(h.get("ready")),
                                "provider": h.get("provider", ""),
                            }
                    elif _pid_alive(pid2):
                        h = _probe_worker(port, tok2, timeout=0.3)
                        if h and h.get("ok"):
                            return {
                                "ok": True,
                                "reused": True,
                                "port": port,
                                "token": tok2,
                                "pid": pid2,
                                "ready": bool(h.get("ready")),
                                "provider": h.get("provider", ""),
                            }
            except Exception:
                pass
        if proc.poll() is not None:
            reused2 = _try_reuse(timeout_s=0.3)
            if reused2 is not None:
                return reused2
            if not retried and (deadline - time.monotonic()) > 0.8:
                retried = True
                time.sleep(0.15)
                tok = secrets.token_hex(12)
                try:
                    proc = _spawn(tok)
                except Exception as ex:
                    return {"ok": False, "error": f"Failed to respawn worker: {ex}"}
            else:
                return {"ok": False, "error": "Worker exited during startup"}
    return {"ok": False, "error": "Worker startup timeout"}


def cmd_worker_stop() -> dict:
    st_path = worker_state_path()
    if os.path.isfile(st_path):
        try:
            with open(st_path, "r", encoding="utf-8") as f:
                st = json.load(f)
            port = int(st.get("port") or 0)
            tok = str(st.get("token") or "")
            if port > 0 and tok:
                url = f"http://127.0.0.1:{port}/shutdown?t={urllib.parse.quote(tok)}"
                try:
                    _LOCAL_OPENER.open(url, timeout=1.5).read()
                except Exception:
                    pass
        except Exception:
            pass
    return {"ok": True}


def cmd_serve(token: str, idle_sec: int = 90) -> None:
    # Enforce strict single-instance GPU worker via Win32 named mutex (prevents duplicate VRAM use!)
    _mutex_handle = None
    _k32 = None
    try:
        import ctypes

        _, _, _k32, _, _ = _get_win32()
        _mutex_handle = _k32.CreateMutexW(None, True, "Local\\YASB_Matter_SubjectWorker_v1")
        if not _mutex_handle or ctypes.get_last_error() == 183:  # ERROR_ALREADY_EXISTS
            if _mutex_handle:
                _k32.CloseHandle(_mutex_handle)
            return
    except Exception:
        pass

    tok = token or secrets.token_hex(12)
    idle_limit = max(45, int(idle_sec))
    last_activity = [time.monotonic()]
    active_reqs = [0]
    act_lock = threading.Lock()
    inflight_lock = threading.Lock()
    inflight = {}  # (abs_lower, grid_only, need_sketch) -> Future
    warm_ready = [False]
    stop_event = threading.Event()
    st_path = worker_state_path()
    my_pid = os.getpid()

    bulk_lock = threading.Lock()
    bulk_cancel = threading.Event()
    bulk_state = {
        "running": False,
        "cancelled": False,
        "total": 0,
        "done": 0,
        "prepared": 0,
        "cached": 0,
        "skipped": 0,
        "failed": 0,
        "skipReasons": {"battery": 0, "flat_no_subject": 0, "missing": 0, "error": 0},
        "currentTitle": "",
        "fallbackNotice": "",
    }

    def touch():
        with act_lock:
            last_activity[0] = time.monotonic()

    def _run_bulk_job(items_list: list, mode_str: str, respect_battery: bool):
        try:
            for item in items_list:
                if bulk_cancel.is_set() or stop_event.is_set():
                    with bulk_lock:
                        bulk_state["cancelled"] = True
                    break
                touch()
                p = str(item.get("path") or "") if isinstance(item, dict) else str(item or "")
                title = str(item.get("title") or os.path.basename(p)) if isinstance(item, dict) else os.path.basename(p)
                tags = str(item.get("tags") or "") if isinstance(item, dict) else ""
                is_anim = bool(item.get("animated", False)) if isinstance(item, dict) else False
                with bulk_lock:
                    bulk_state["currentTitle"] = title
                if respect_battery and get_power_status().get("onBattery", False):
                    with bulk_lock:
                        bulk_state["skipped"] += 1
                        bulk_state["skipReasons"]["battery"] += 1
                        bulk_state["done"] += 1
                    continue
                if not p or not os.path.isfile(p):
                    with bulk_lock:
                        bulk_state["skipped"] += 1
                        bulk_state["skipReasons"]["missing"] += 1
                        bulk_state["done"] += 1
                    continue
                try:
                    res = cmd_prepare(
                        p,
                        allow_download=True,
                        is_animated=is_anim,
                        title=title,
                        tags=tags,
                        mode=mode_str or "auto",
                        async_archive=False,
                    )
                    with bulk_lock:
                        if res.get("ok"):
                            if res.get("cached"):
                                bulk_state["cached"] += 1
                            else:
                                bulk_state["prepared"] += 1
                            if float(res.get("subjectScore", 1.0)) < 0.18:
                                bulk_state["skipReasons"]["flat_no_subject"] += 1
                            if res.get("fallbackNotice"):
                                bulk_state["fallbackNotice"] = str(res["fallbackNotice"])
                        else:
                            bulk_state["failed"] += 1
                            bulk_state["skipReasons"]["error"] += 1
                        bulk_state["done"] += 1
                except Exception:
                    with bulk_lock:
                        bulk_state["failed"] += 1
                        bulk_state["skipReasons"]["error"] += 1
                        bulk_state["done"] += 1
        finally:
            with bulk_lock:
                bulk_state["running"] = False
                bulk_state["currentTitle"] = ""

    class Handler(http.server.BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, fmt, *args):
            pass

        def _send_json(self, code: int, obj: dict):
            raw = json.dumps(obj, ensure_ascii=True).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(raw)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("Connection", "close")
            self.end_headers()
            self.wfile.write(raw)

        def _auth_ok(self, qs: dict) -> bool:
            t_list = qs.get("t") or []
            return bool(t_list) and secrets.compare_digest(t_list[0], tok)

        def do_GET(self):
            parsed = urllib.parse.urlsplit(self.path)
            qs = urllib.parse.parse_qs(parsed.query)
            if not self._auth_ok(qs):
                self._send_json(403, {"ok": False, "error": "forbidden"})
                return
            if parsed.path == "/health":
                touch()
                cfg = load_subject_config()
                pwr = get_power_status()
                self._send_json(
                    200,
                    {
                        "ok": True,
                        "pid": my_pid,
                        "ready": warm_ready[0],
                        "provider": _SEG_STATE.get("provider", ""),
                        "method": _SEG_STATE.get("method", ""),
                        "deviceName": _SEG_STATE.get("deviceName", ""),
                        "devicePref": cfg.get("devicePref", "auto"),
                        "fallbackNotice": _SEG_STATE.get("fallbackNotice", ""),
                        "onBattery": pwr.get("onBattery", False),
                        "batteryPercent": pwr.get("batteryPercent", -1),
                        "batterySaver": pwr.get("batterySaver", False),
                        "pausePrewarmOnBattery": cfg.get("pausePrewarmOnBattery", True),
                        "cacheMaxItems": cfg.get("cacheMaxItems", 128),
                        "cacheMaxMB": cfg.get("cacheMaxMB", 128),
                        "cache": get_cache_stats(),
                        "adapters": enumerate_dml_adapters(),
                        "idle": round(time.monotonic() - last_activity[0], 1),
                    },
                )
                return
            if parsed.path == "/bulk-status":
                touch()
                with bulk_lock:
                    snap = dict(bulk_state)
                    snap["skipReasons"] = dict(bulk_state["skipReasons"])
                snap["ok"] = True
                snap["cache"] = get_cache_stats()
                snap["onBattery"] = get_power_status().get("onBattery", False)
                self._send_json(200, snap)
                return
            if parsed.path == "/shutdown":
                self._send_json(200, {"ok": True})
                stop_event.set()
                threading.Thread(target=httpd.shutdown, daemon=True).start()
                return
            self._send_json(404, {"ok": False, "error": "not found"})

        def do_POST(self):
            parsed = urllib.parse.urlsplit(self.path)
            qs = urllib.parse.parse_qs(parsed.query)
            if not self._auth_ok(qs):
                self._send_json(403, {"ok": False, "error": "forbidden"})
                return
            touch()
            with act_lock:
                active_reqs[0] += 1
            try:
                length = int(self.headers.get("Content-Length") or 0)
                raw = self.rfile.read(length) if length > 0 else b"{}"
                body = json.loads(raw.decode("utf-8")) if raw else {}

                if parsed.path == "/config":
                    old_pref = load_subject_config().get("devicePref", "auto")
                    cfg = save_subject_config(body if isinstance(body, dict) else {})
                    if cfg.get("devicePref") != old_pref:
                        _reset_seg_session()
                        warm_ready[0] = False
                        threading.Thread(
                            target=lambda: (warmup_seg_session(), warm_ready.__setitem__(0, True)),
                            name="subject-gpu-rebind",
                            daemon=True,
                        ).start()
                    if isinstance(body, dict) and ("cacheMaxItems" in body or "cacheMaxMB" in body):
                        prune_cache("")
                    st_out = cmd_status()
                    st_out["ready"] = warm_ready[0]
                    self._send_json(200, st_out)
                    return

                if parsed.path == "/bulk-prepare":
                    items_list = body.get("items") if isinstance(body.get("items"), list) else []
                    mode_str = str(body.get("mode") or "auto")
                    respect_bat = bool(body.get("respectBattery", load_subject_config().get("pausePrewarmOnBattery", True)))
                    with bulk_lock:
                        if bulk_state["running"]:
                            self._send_json(200, {"ok": True, "alreadyRunning": True, **bulk_state})
                            return
                        bulk_cancel.clear()
                        bulk_state.update(
                            running=True,
                            cancelled=False,
                            total=len(items_list),
                            done=0,
                            prepared=0,
                            cached=0,
                            skipped=0,
                            failed=0,
                            skipReasons={"battery": 0, "flat_no_subject": 0, "missing": 0, "error": 0},
                            currentTitle="",
                            fallbackNotice="",
                        )
                    threading.Thread(
                        target=_run_bulk_job,
                        args=(items_list, mode_str, respect_bat),
                        name="subject-bulk-prepare",
                        daemon=True,
                    ).start()
                    self._send_json(200, {"ok": True, "started": True, "total": len(items_list)})
                    return

                if parsed.path == "/bulk-cancel":
                    bulk_cancel.set()
                    with bulk_lock:
                        bulk_state["cancelled"] = True
                    self._send_json(200, {"ok": True})
                    return

                if parsed.path == "/crop":
                    out = cmd_crop(
                        str(body.get("src") or ""),
                        str(body.get("dst") or ""),
                        float(body.get("x", 0.0)),
                        float(body.get("y", 0.0)),
                        float(body.get("w", 1.0)),
                        float(body.get("h", 1.0)),
                        int(body.get("maxWidth", 0) or 0),
                    )
                    self._send_json(200, out)
                    return

                if parsed.path == "/prepare":
                    img_path = str(body.get("path") or "")
                    grid_only = bool(body.get("gridOnly"))
                    is_prewarm = bool(body.get("prewarm", False))
                    if is_prewarm:
                        cfg_p = load_subject_config()
                        if cfg_p.get("pausePrewarmOnBattery", True) and get_power_status().get("onBattery", False):
                            self._send_json(200, {"ok": False, "skipped": True, "skipReason": "battery", "onBattery": True})
                            return
                    mode = str(body.get("mode") or "")
                    title = str(body.get("title") or "")
                    tags = str(body.get("tags") or "")
                    is_anim = bool(body.get("animated"))
                    recent = body.get("recent") if isinstance(body.get("recent"), list) else []
                    old_path = str(body.get("oldPath") or "")
                    aspect = max(0.5, min(4.0, float(body.get("aspect") or (16.0 / 9.0))))
                    allow_dl = bool(body.get("allowDownload", True))
                    need_sk = _mode_needs_sketch(mode)
                    need_full = _mode_needs_full(mode)

                    # Deduplicate concurrent identical image prep (e.g. click joins in-flight hover prewarm!)
                    dedup_key = (os.path.abspath(img_path).lower(), grid_only, need_sk, need_full) if img_path else None
                    entry = None
                    is_owner = False
                    owner_old_norm = os.path.abspath(old_path).lower() if old_path else ""
                    if dedup_key is not None:
                        with inflight_lock:
                            entry = inflight.get(dedup_key)
                            if entry is None:
                                fut = concurrent.futures.Future()
                                entry = (fut, owner_old_norm, aspect)
                                inflight[dedup_key] = entry
                                is_owner = True

                    if is_owner:
                        fut = entry[0]
                        try:
                            res = cmd_prepare(
                                img_path,
                                allow_download=allow_dl,
                                is_animated=is_anim,
                                title=title,
                                tags=tags,
                                recent=recent,
                                old_path=old_path,
                                target_aspect=aspect,
                                grid_only=grid_only,
                                mode=mode,
                                async_archive=True,
                            )
                            fut.set_result(res)
                        except Exception as ex:
                            fut.set_exception(ex)
                        finally:
                            with inflight_lock:
                                inflight.pop(dedup_key, None)
                        out = fut.result()
                    elif entry is not None:
                        fut, owner_old, owner_aspect = entry
                        base = dict(fut.result())
                        # Re-rank ONLY when full cvMetrics are present (>4 keys)
                        if base.get("ok") and isinstance(base.get("cvMetrics"), dict) and len(base["cvMetrics"]) > 4:
                            ranked = score_transitions(
                                base["cvMetrics"],
                                title=title,
                                tags=tags,
                                is_animated=is_anim,
                                recent=recent,
                                source_path=img_path,
                            )
                            base.update(ranked)
                        if base.get("ok") and (need_full or grid_only) and not base.get("colorGrid"):
                            cg = build_color_grid_from_path(img_path, aspect)
                            if cg:
                                base["colorGrid"] = cg
                        if old_path and os.path.isfile(old_path):
                            if owner_old_norm != owner_old or abs(aspect - owner_aspect) > 0.01 or not base.get("oldColorGrid"):
                                og = build_color_grid_from_path(old_path, aspect)
                                if og:
                                    base["oldColorGrid"] = og
                                else:
                                    base.pop("oldColorGrid", None)
                        else:
                            base.pop("oldColorGrid", None)
                        base["desktopLayout"] = get_desktop_layout()
                        out = base
                    else:
                        out = {"ok": False, "error": "Missing path"}
                    self._send_json(200, out)
                    return

                if parsed.path == "/capture":
                    out_path = str(body.get("outPath") or "")
                    bbox_str = str(body.get("bbox") or "")
                    no_static = bool(body.get("noStatic"))
                    out = cmd_capture(out_path, bbox_str=bbox_str, no_static=no_static)
                    if isinstance(out, dict) and "desktopLayout" not in out:
                        out["desktopLayout"] = get_desktop_layout()
                    self._send_json(200, out)
                    return

                self._send_json(404, {"ok": False, "error": "not found"})
            except Exception as ex:
                self._send_json(500, {"ok": False, "error": str(ex)})
            finally:
                touch()
                with act_lock:
                    active_reqs[0] = max(0, active_reqs[0] - 1)

    class _Server(http.server.ThreadingHTTPServer):
        daemon_threads = True
        allow_reuse_address = True

    httpd = _Server(("127.0.0.1", 0), Handler)
    port = int(httpd.server_address[1])

    # Publish worker state atomically BEFORE GPU warmup so client connects in <150ms!
    tmp = _unique_tmp(st_path)
    try:
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump({"pid": my_pid, "port": port, "token": tok, "startedAt": time.time()}, f)
        os.replace(tmp, st_path)
    except Exception:
        pass
    finally:
        _cleanup_tmp(tmp)

    # Background GPU session load + 1 warmup pass + initial cache index cleanup
    def _bg_warm():
        try:
            rebuild_cache_index()
            warmup_seg_session()
        finally:
            warm_ready[0] = True

    threading.Thread(target=_bg_warm, name="subject-gpu-warm", daemon=True).start()

    # Idle watchdog so 0 MB RAM/VRAM is kept when user isn't switching wallpapers
    def _watchdog():
        while not stop_event.wait(15.0):
            with act_lock:
                busy = active_reqs[0] > 0
                idle_for = time.monotonic() - last_activity[0]
            with bulk_lock:
                if bulk_state["running"]:
                    busy = True
            if not busy and idle_for >= idle_limit:
                stop_event.set()
                try:
                    httpd.shutdown()
                except Exception:
                    pass
                break

    threading.Thread(target=_watchdog, name="subject-idle-watch", daemon=True).start()

    try:
        httpd.serve_forever(poll_interval=0.25)
    finally:
        # Remove state file & release single-instance mutex BEFORE flushing background archiver
        # so a concurrent --worker-start never races against a 4s dead-socket teardown window.
        try:
            httpd.server_close()
        except Exception:
            pass
        try:
            if os.path.isfile(st_path):
                with open(st_path, "r", encoding="utf-8") as f:
                    cur = json.load(f)
                if int(cur.get("pid") or 0) == my_pid:
                    os.remove(st_path)
        except Exception:
            pass
        if _mutex_handle and _k32 is not None:
            try:
                _k32.ReleaseMutex(_mutex_handle)
                _k32.CloseHandle(_mutex_handle)
            except Exception:
                pass
        _flush_archiver(timeout=4.0)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--prepare", default="", help="Path to wallpaper image/gif to segment & analyze")
    parser.add_argument("--mode", default="", help="Optional active transition mode hint (skips sketch if unused)")
    parser.add_argument("--old", default="", help="Optional old wallpaper path for oldColorGrid extraction")
    parser.add_argument("--title", default="", help="Optional wallpaper title metadata")
    parser.add_argument("--tags", default="", help="Optional comma/space tags metadata")
    parser.add_argument("--animated", action="store_true", help="Hint that source is an animated WE scene")
    parser.add_argument("--recent", default="", help="Comma-separated recent auto transition IDs")
    parser.add_argument("--aspect", type=float, default=16.0 / 9.0, help="Target screen aspect ratio")
    parser.add_argument("--no-download", action="store_true", help="Do not download ONNX models if absent")
    parser.add_argument("--grid-only", action="store_true", help="Fast 24x14 colorGrid only (skips segmentation for Sand modes)")
    parser.add_argument("--capture", default="", help="Capture current screen to JPEG path + colorGrid")
    parser.add_argument("--bbox", default="", help="Optional x,y,w,h physical screen bbox for --capture")
    parser.add_argument("--no-static", action="store_true", help="Do not fall back to Registry static wallpaper during --capture")
    parser.add_argument("--grid", default="", help="Standalone 24x14 colorGrid extraction for an image")
    parser.add_argument("--worker-start", action="store_true", help="Ensure persistent warm GPU worker is running")
    parser.add_argument("--worker-stop", action="store_true", help="Shut down persistent warm GPU worker")
    parser.add_argument("--serve", action="store_true", help="Run persistent warm localhost HTTP GPU worker")
    parser.add_argument("--token", default="", help="Auth token for --serve")
    parser.add_argument("--idle", type=int, default=90, help="Idle auto-exit seconds for --serve")
    parser.add_argument("--status", action="store_true", help="Return hardware GPU adapters, battery, and cache status")
    parser.add_argument("--set-config", default="", help="JSON string to update subject_config.json")
    parser.add_argument("--crop", default="", help="JSON string {src,dst,x,y,w,h,maxWidth} to crop and save copy")
    args = parser.parse_args()

    if args.serve:
        cmd_serve(token=args.token, idle_sec=args.idle)
        return

    try:
        recent_list = [s.strip() for s in args.recent.split(",") if s.strip()] if args.recent else []
        if args.status:
            res = cmd_status()
        elif args.set_config:
            cfg = save_subject_config(json.loads(args.set_config))
            prune_cache("")
            res = cmd_status()
            res["config"] = cfg
        elif args.crop:
            c = json.loads(args.crop)
            res = cmd_crop(
                str(c.get("src") or ""),
                str(c.get("dst") or ""),
                float(c.get("x", 0.0)),
                float(c.get("y", 0.0)),
                float(c.get("w", 1.0)),
                float(c.get("h", 1.0)),
                int(c.get("maxWidth", 0) or 0),
            )
        elif args.worker_start:
            res = cmd_worker_start(idle_sec=args.idle)
        elif args.worker_stop:
            res = cmd_worker_stop()
        elif args.prepare:
            res = cmd_prepare(
                args.prepare,
                allow_download=not args.no_download,
                is_animated=args.animated,
                title=args.title,
                tags=args.tags,
                recent=recent_list,
                old_path=args.old,
                target_aspect=max(0.5, min(4.0, args.aspect)),
                grid_only=args.grid_only,
                mode=args.mode,
                async_archive=False,
            )
        elif args.capture:
            res = cmd_capture(args.capture, bbox_str=args.bbox, no_static=bool(args.no_static))
        elif args.grid:
            res = cmd_grid(args.grid, target_aspect=max(0.5, min(4.0, args.aspect)))
        else:
            res = {"ok": False, "error": "Specify --prepare, --capture, --grid, --worker-start, or --serve"}
    except Exception as ex:
        res = {"ok": False, "error": str(ex)}

    sys.stdout.write(json.dumps(res, ensure_ascii=True))


if __name__ == "__main__":
    main()
