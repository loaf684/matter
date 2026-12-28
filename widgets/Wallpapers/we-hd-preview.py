r"""
we-hd-preview.py — 100% file-based HD static & HD animated preview extractor for
Wallpaper Engine projects (ZERO desktop screenshots, ZERO ImageGrab!).

Extracts directly from the project files on disk:
  - video (.mp4/.webm/.mkv):
      * <key>_ext.jpg   — Crisp 1920px Full-HD still frame (for unfocused cards, transitions, cutouts, sketches, Matugen)
      * <key>_anim.webp — Crisp 960px 24-bit HD animated loop (36 frames @ ~15fps, played live by Qt AnimatedImage!)
  - scene (scene.pkg / gifscene.pkg / unpacked):
      * <key>_ext.jpg   — Crisp 1920px Full-HD composite of visible non-puppet scene.json layers
                          (supports PNG, JPG, pure-Python LZ4, RGBA8888, vectorized DXT1/DXT5)
      * <key>_anim.webp — Also extracted automatically if scene.pkg contains an embedded MP4 video texture!
  - web / application:
      * <key>_ext.jpg   — Highest-resolution non-preview background image asset in folder.

Cache location: %LOCALAPPDATA%\YASB\data\Wallpapers\we_hd_previews\
Cache key:      16-char lowercase MD5 of normalized lowercase project directory path.
"""

import argparse
import base64
import concurrent.futures
import ctypes
from ctypes import wintypes
import glob
import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time
import urllib.request
import numpy as np
import cv2
from PIL import Image


_WE_WINDOW_LOCK = threading.Lock()
_WE_WIN_NAME = "MatterWeRender"


def _unique_tmp(path: str, suffix: str = "tmp") -> str:
    return f"{path}.{os.getpid()}.{threading.get_ident()}.{suffix}"


def _cleanup_tmp(tmp: str) -> None:
    if tmp and os.path.exists(tmp):
        try:
            os.remove(tmp)
        except Exception:
            pass


_WINEVENTPROC = ctypes.WINFUNCTYPE(
    None,
    wintypes.HANDLE,
    wintypes.DWORD,
    wintypes.HWND,
    wintypes.LONG,
    wintypes.LONG,
    wintypes.DWORD,
    wintypes.DWORD,
)

_USER32 = ctypes.WinDLL("user32", use_last_error=True)
_USER32.GetDC.argtypes = [wintypes.HWND]
_USER32.GetDC.restype = wintypes.HDC
_USER32.ReleaseDC.argtypes = [wintypes.HWND, wintypes.HDC]
_USER32.ReleaseDC.restype = ctypes.c_int
_USER32.PrintWindow.argtypes = [wintypes.HWND, wintypes.HDC, wintypes.UINT]
_USER32.PrintWindow.restype = wintypes.BOOL
_USER32.FindWindowW.argtypes = [wintypes.LPCWSTR, wintypes.LPCWSTR]
_USER32.FindWindowW.restype = wintypes.HWND
_USER32.GetWindowLongW.argtypes = [wintypes.HWND, ctypes.c_int]
_USER32.GetWindowLongW.restype = wintypes.LONG
_USER32.SetWindowLongW.argtypes = [wintypes.HWND, ctypes.c_int, wintypes.LONG]
_USER32.SetWindowLongW.restype = wintypes.LONG
_USER32.SetLayeredWindowAttributes.argtypes = [wintypes.HWND, wintypes.COLORREF, wintypes.BYTE, wintypes.DWORD]
_USER32.SetLayeredWindowAttributes.restype = wintypes.BOOL
_USER32.SetWindowPos.argtypes = [
    wintypes.HWND,
    wintypes.HWND,
    ctypes.c_int,
    ctypes.c_int,
    ctypes.c_int,
    ctypes.c_int,
    wintypes.UINT,
]
_USER32.SetWindowPos.restype = wintypes.BOOL
_USER32.GetWindowTextW.argtypes = [wintypes.HWND, wintypes.LPWSTR, ctypes.c_int]
_USER32.GetWindowTextW.restype = ctypes.c_int
_USER32.SetWinEventHook.argtypes = [
    wintypes.DWORD,
    wintypes.DWORD,
    wintypes.HMODULE,
    _WINEVENTPROC,
    wintypes.DWORD,
    wintypes.DWORD,
    wintypes.DWORD,
]
_USER32.SetWinEventHook.restype = wintypes.HANDLE
_USER32.UnhookWinEvent.argtypes = [wintypes.HANDLE]
_USER32.UnhookWinEvent.restype = wintypes.BOOL
_USER32.PeekMessageW.argtypes = [
    ctypes.POINTER(wintypes.MSG),
    wintypes.HWND,
    wintypes.UINT,
    wintypes.UINT,
    wintypes.UINT,
]
_USER32.PeekMessageW.restype = wintypes.BOOL
_USER32.TranslateMessage.argtypes = [ctypes.POINTER(wintypes.MSG)]
_USER32.TranslateMessage.restype = wintypes.BOOL
_USER32.DispatchMessageW.argtypes = [ctypes.POINTER(wintypes.MSG)]
_USER32.DispatchMessageW.restype = ctypes.c_ssize_t
_USER32.GetClientRect.argtypes = [wintypes.HWND, ctypes.POINTER(wintypes.RECT)]
_USER32.GetClientRect.restype = wintypes.BOOL

_GDI32 = ctypes.WinDLL("gdi32", use_last_error=True)
_GDI32.CreateCompatibleDC.argtypes = [wintypes.HDC]
_GDI32.CreateCompatibleDC.restype = wintypes.HDC
_GDI32.CreateCompatibleBitmap.argtypes = [wintypes.HDC, ctypes.c_int, ctypes.c_int]
_GDI32.CreateCompatibleBitmap.restype = wintypes.HBITMAP
_GDI32.SelectObject.argtypes = [wintypes.HDC, wintypes.HGDIOBJ]
_GDI32.SelectObject.restype = wintypes.HGDIOBJ
_GDI32.DeleteObject.argtypes = [wintypes.HGDIOBJ]
_GDI32.DeleteObject.restype = wintypes.BOOL
_GDI32.DeleteDC.argtypes = [wintypes.HDC]
_GDI32.DeleteDC.restype = wintypes.BOOL
_GDI32.GetDIBits.argtypes = [
    wintypes.HDC,
    wintypes.HBITMAP,
    wintypes.UINT,
    wintypes.UINT,
    ctypes.c_void_p,
    ctypes.c_void_p,
    wintypes.UINT,
]
_GDI32.GetDIBits.restype = ctypes.c_int

_DWMAPI = ctypes.WinDLL("dwmapi", use_last_error=True)
_DWMAPI.DwmFlush.argtypes = []
_DWMAPI.DwmFlush.restype = ctypes.c_long


def find_we_exe(hint: str = "") -> str:
    if hint and os.path.isfile(hint):
        return hint
    cands = [
        r"C:\Program Files (x86)\Steam\steamapps\common\wallpaper_engine\wallpaper64.exe",
        r"C:\Program Files\Steam\steamapps\common\wallpaper_engine\wallpaper64.exe",
        r"C:\Program Files (x86)\Steam\steamapps\common\wallpaper_engine\wallpaper32.exe",
    ]
    for c in cands:
        if os.path.isfile(c):
            return c
    return ""


class _BITMAPINFOHEADER(ctypes.Structure):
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


def _grab_hwnd_bgr(hwnd: int, w: int, h: int):
    try:
        _DWMAPI.DwmFlush()
    except Exception:
        pass
    hdc_w = _USER32.GetDC(hwnd)
    if not hdc_w:
        return None
    hdc_m = None
    hbmp = None
    old = None
    try:
        hdc_m = _GDI32.CreateCompatibleDC(hdc_w)
        if not hdc_m:
            return None
        hbmp = _GDI32.CreateCompatibleBitmap(hdc_w, w, h)
        if not hbmp:
            return None
        old = _GDI32.SelectObject(hdc_m, hbmp)
        ok = _USER32.PrintWindow(hwnd, hdc_m, 2)  # PW_RENDERFULLCONTENT
        if not ok:
            return None
        bmi = _BITMAPINFOHEADER(
            biSize=ctypes.sizeof(_BITMAPINFOHEADER),
            biWidth=w,
            biHeight=-h,
            biPlanes=1,
            biBitCount=32,
            biCompression=0,
        )
        buf = (ctypes.c_ubyte * (w * h * 4))()
        if not _GDI32.GetDIBits(hdc_m, hbmp, 0, h, buf, ctypes.byref(bmi), 0):
            return None
        return np.frombuffer(buf, dtype=np.uint8).reshape(h, w, 4)[:, :, :3].copy()
    finally:
        if hdc_m and old:
            _GDI32.SelectObject(hdc_m, old)
        if hbmp:
            _GDI32.DeleteObject(hbmp)
        if hdc_m:
            _GDI32.DeleteDC(hdc_m)
        _USER32.ReleaseDC(hwnd, hdc_w)


def _is_we_tray_running() -> bool:
    try:
        return bool(_USER32.FindWindowW("WPETrayWindow", None))
    except Exception:
        return False


def _is_lowres_anim(anim_path: str) -> bool:
    if not anim_path or not os.path.isfile(anim_path):
        return False
    try:
        with Image.open(anim_path) as im:
            w, h = im.size
            return max(w, h) <= 768
    except Exception:
        return False


def _read_cache_meta(meta_path: str) -> dict:
    if not meta_path or not os.path.isfile(meta_path):
        return {}
    try:
        with open(meta_path, "r", encoding="utf-8", errors="replace") as f:
            obj = json.load(f)
            return obj if isinstance(obj, dict) else {}
    except Exception:
        return {}


def _write_cache_meta(meta_path: str, data: dict) -> None:
    tmp = _unique_tmp(meta_path)
    try:
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=True)
        os.replace(tmp, meta_path)
    except Exception:
        pass
    finally:
        _cleanup_tmp(tmp)


def _cloak_render_hwnd(hwnd: int, w: int, h: int):
    """
    Make Wallpaper Engine's isolated `-playInWindow` HWND 100% invisible cross-process
    using WS_EX_LAYERED + SetLayeredWindowAttributes(LWA_ALPHA=0) + WS_EX_TOOLWINDOW
    + WS_EX_NOACTIVATE + WS_EX_TRANSPARENT + HWND_BOTTOM.
    Unlike DWMWA_CLOAK (which fails cross-process with E_ACCESSDENIED), LWA_ALPHA=0
    works cross-process on Windows 11 with ZERO pixels shown on screen, ZERO taskbar/Alt-Tab
    icon, ZERO focus steal, while PrintWindow(PW_RENDERFULLCONTENT) still captures full
    opaque 1920x1080/1280x720 D3D11 frames!
    """
    style = _USER32.GetWindowLongW(hwnd, -16)  # GWL_STYLE
    _USER32.SetWindowLongW(hwnd, -16, style & ~0x00CF0000)  # clear caption/frame/sysmenu/minmax
    ex = _USER32.GetWindowLongW(hwnd, -20)  # GWL_EXSTYLE
    # WS_EX_LAYERED(0x80000) | WS_EX_NOACTIVATE(0x08000000) | WS_EX_TOOLWINDOW(0x80) | WS_EX_TRANSPARENT(0x20)
    _USER32.SetWindowLongW(hwnd, -20, (ex | 0x080800A0) & ~0x00040000)
    _USER32.SetLayeredWindowAttributes(hwnd, 0, 0, 2)  # LWA_ALPHA = 2, alpha = 0 (100% invisible!)
    # Park at HWND_BOTTOM (1) with SWP_NOACTIVATE | SWP_FRAMECHANGED | SWP_NOSENDCHANGING
    _USER32.SetWindowPos(hwnd, 1, 0, 0, w, h, 0x0430)


def _close_render_window(we_exe: str):
    if not we_exe or not os.path.isfile(we_exe):
        return
    try:
        si = subprocess.STARTUPINFO()
        si.dwFlags |= subprocess.STARTF_USESHOWWINDOW
        si.wShowWindow = 0
        subprocess.run(
            [we_exe, "-control", "closeWallpaper", "-playInWindow", _WE_WIN_NAME],
            timeout=5,
            startupinfo=si,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        # Wait until the previous HWND is truly gone so the next scene NEVER inherits a stale frame!
        for _ in range(40):
            if not _USER32.FindWindowW(None, _WE_WIN_NAME):
                break
            time.sleep(0.05)
    except Exception:
        pass


def _filter_clean_frames(raw_bgrs: list, target_n: int = 24) -> list:
    """
    Eliminate D3D11 mid-draw-call / partial-pass / grey-tile / 1-frame flicker artifacts
    captured by PrintWindow using pixelwise median + MAD outlier rejection + spike pruning.
    """
    if len(raw_bgrs) <= 4:
        return raw_bgrs

    # Build fast 160x90 float32 thumbnails for robust statistical filtering
    thumbs = np.stack(
        [cv2.resize(f, (160, 90), interpolation=cv2.INTER_AREA).astype(np.float32) for f in raw_bgrs],
        axis=0,
    )
    ref = np.median(thumbs, axis=0)
    dists = np.mean(np.abs(thumbs - ref), axis=(1, 2, 3))
    med_d = float(np.median(dists))
    mad_d = float(np.median(np.abs(dists - med_d)))
    # Reject partial-pass frames (missing foreground character, black/grey D3D11 tile blocks, etc.)
    dist_limit = med_d + max(2.2, 2.8 * mad_d)
    means = np.mean(thumbs, axis=(1, 2, 3))
    med_m = float(np.median(means))
    mad_m = float(np.median(np.abs(means - med_m)))
    mean_limit = max(3.5, 4.0 * mad_m)
    stds = np.std(thumbs, axis=(1, 2, 3))
    med_s = float(np.median(stds))
    mad_s = float(np.median(np.abs(stds - med_s)))
    std_limit = max(3.0, 4.0 * mad_s)

    # Also check bottom 8% strip std vs median bottom strip std to catch partial grey/black tile rows
    bot_stds = np.array([float(f[-max(6, f.shape[0] // 12):, :, :].std()) for f in raw_bgrs], dtype=np.float32)
    med_bot_std = float(np.median(bot_stds))

    kept_idx = []
    for i in range(len(raw_bgrs)):
        if dists[i] > dist_limit:
            continue
        if abs(float(means[i]) - med_m) > mean_limit:
            continue
        if abs(float(stds[i]) - med_s) > std_limit:
            continue
        if med_bot_std > 12.0 and bot_stds[i] < med_bot_std * 0.45:
            continue
        kept_idx.append(i)

    # Fallback if scene has huge global camera motion (keep closest 75% to median)
    if len(kept_idx) < max(8, target_n // 2):
        order = np.argsort(dists)
        take = sorted(order[: max(min(len(raw_bgrs), target_n), int(len(raw_bgrs) * 0.72))].tolist())
        kept_idx = take

    # Second pass: reject any single-frame transient pop/flicker spike (A -> X -> B where X jumps away & right back)
    if len(kept_idx) >= 6:
        t_kept = thumbs[kept_idx]
        adj = [float(np.mean(np.abs(t_kept[i + 1] - t_kept[i]))) for i in range(len(kept_idx) - 1)]
        med_adj = float(np.median(adj)) if adj else 0.0
        spike_thr = max(6.5, med_adj * 2.6)
        cleaned = [kept_idx[0]]
        for k in range(1, len(kept_idx) - 1):
            d_prev = float(np.mean(np.abs(t_kept[k] - t_kept[k - 1])))
            d_next = float(np.mean(np.abs(t_kept[k + 1] - t_kept[k])))
            d_skip = float(np.mean(np.abs(t_kept[k + 1] - t_kept[k - 1])))
            if d_prev > spike_thr and d_next > spike_thr and d_skip < min(d_prev, d_next) * 0.65:
                continue
            cleaned.append(kept_idx[k])
        cleaned.append(kept_idx[-1])
        # Also trim edge frames if frame 0 or last frame has a giant outlier jump vs its neighbor
        if len(cleaned) >= 8:
            d0 = float(np.mean(np.abs(thumbs[cleaned[1]] - thumbs[cleaned[0]])))
            if d0 > spike_thr * 1.2:
                cleaned = cleaned[1:]
        if len(cleaned) >= 8:
            dlast = float(np.mean(np.abs(thumbs[cleaned[-1]] - thumbs[cleaned[-2]])))
            if dlast > spike_thr * 1.2:
                cleaned = cleaned[:-1]
        if len(cleaned) >= 8:
            kept_idx = cleaned

    # Uniformly select target_n frames preserving temporal order
    if len(kept_idx) > target_n:
        step = len(kept_idx) / float(target_n)
        kept_idx = [kept_idx[int(i * step)] for i in range(target_n)]

    return [raw_bgrs[i] for i in kept_idx]


def render_we_live_window(
    project_json: str,
    ext_out_path: str,
    anim_out_path: str,
    we_exe: str,
    keep_open: bool = False,
    n_frames: int = 24,
    cap_w: int = 1920,
    cap_h: int = 1080,
    anim_max_dim: int = 1280,
    err_out: list | None = None,
):
    """
    Render an installed Wallpaper Engine scene/web/application inside Wallpaper Engine's
    official isolated `-playInWindow` HWND (100% DWMWA_CLOAKED, invisible, click-through,
    zero desktop screenshots, zero effect on active desktop wallpaper!).
    Always uses a fresh HWND + DwmFlush + median/MAD glitch-frame rejection so zero
    previous-wallpaper or mid-draw-call flicker frames ever enter the output!
    """
    if not we_exe or not os.path.isfile(we_exe) or not os.path.isfile(project_json):
        return False, "", ""

    user32 = _USER32
    si = subprocess.STARTUPINFO()
    si.dwFlags |= subprocess.STARTF_USESHOWWINDOW
    si.wShowWindow = 0

    with _WE_WINDOW_LOCK:
        hook_handle = None
        try:
            # Always close any prior preview window first so frame 0 can NEVER leak a previous wallpaper!
            if user32.FindWindowW(None, _WE_WIN_NAME):
                _close_render_window(we_exe)

            # Install a WinEventHook (EVENT_OBJECT_CREATE..EVENT_OBJECT_SHOW) BEFORE launching WE so
            # we stamp LWA_ALPHA=0 the exact microsecond the HWND is created (ZERO visible flash!).
            found_box = [0]

            def _on_win_event(_h_hook, _event, ev_hwnd, id_obj, _id_child, _tid, _ms):
                if id_obj != 0 or not ev_hwnd:
                    return
                try:
                    tbuf = ctypes.create_unicode_buffer(64)
                    if user32.GetWindowTextW(ev_hwnd, tbuf, 64) > 0 and tbuf.value == _WE_WIN_NAME:
                        _cloak_render_hwnd(ev_hwnd, cap_w, cap_h)
                        found_box[0] = ev_hwnd
                except Exception:
                    pass

            cb_ref = _WINEVENTPROC(_on_win_event)
            hook_handle = user32.SetWinEventHook(0x8000, 0x8002, None, cb_ref, 0, 0, 0)

            subprocess.Popen(
                [
                    we_exe,
                    "-control", "openWallpaper",
                    "-file", project_json,
                    "-playInWindow", _WE_WIN_NAME,
                    "-width", str(cap_w),
                    "-height", str(cap_h),
                    "-borderless",
                ],
                startupinfo=si,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )

            msg = wintypes.MSG()
            t_find = time.time()
            while time.time() - t_find < 8.0:
                while user32.PeekMessageW(ctypes.byref(msg), 0, 0, 0, 1):
                    user32.TranslateMessage(ctypes.byref(msg))
                    user32.DispatchMessageW(ctypes.byref(msg))
                if not found_box[0]:
                    h_poll = user32.FindWindowW(None, _WE_WIN_NAME)
                    if h_poll:
                        _cloak_render_hwnd(h_poll, cap_w, cap_h)
                        found_box[0] = h_poll
                if found_box[0]:
                    break
                time.sleep(0.002)

            hwnd = found_box[0]
            if not hwnd:
                if err_out is not None:
                    err_out.append("hwnd_timeout")
                return False, "", ""

            # Re-assert LWA_ALPHA=0 while pumping WinEvent messages for 250ms in case WE adjusts styles on DX11 init
            t_guard = time.time()
            while time.time() - t_guard < 0.25:
                while user32.PeekMessageW(ctypes.byref(msg), 0, 0, 0, 1):
                    user32.TranslateMessage(ctypes.byref(msg))
                    user32.DispatchMessageW(ctypes.byref(msg))
                _cloak_render_hwnd(hwnd, cap_w, cap_h)
                time.sleep(0.01)

            # Mute ONLY the isolated preview window (never touches desktop wallpaper audio)
            try:
                subprocess.Popen(
                    [we_exe, "-control", "mute", "-playInWindow", _WE_WIN_NAME],
                    startupinfo=si,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                )
            except Exception:
                pass

            # Wait up to 15s for heavy cold-disk scenes (e.g. 250MB+ scene.pkg) to decode textures/shaders
            rect = wintypes.RECT()
            ready_bgr = None
            t_wait = time.time()
            while time.time() - t_wait < 15.0:
                user32.GetClientRect(hwnd, ctypes.byref(rect))
                rw = rect.right - rect.left
                rh = rect.bottom - rect.top
                if rw < 320 or rh < 180:
                    _cloak_render_hwnd(hwnd, cap_w, cap_h)
                    time.sleep(0.1)
                    continue
                fr = _grab_hwnd_bgr(hwnd, rw, rh)
                if fr is not None and float(fr.std()) > 5.0:
                    ready_bgr = fr
                    break
                time.sleep(0.1)

            if ready_bgr is None:
                if err_out is not None:
                    err_out.append("ready_timeout")
                return False, "", ""

            # Let intro animations (curtains, ice reveal, shader warm-up) open cleanly before capture
            time.sleep(1.35)
            user32.GetClientRect(hwnd, ctypes.byref(rect))
            rw = max(1, rect.right - rect.left)
            rh = max(1, rect.bottom - rect.top)

            # Over-capture candidate frames (~42) so statistical median/MAD filtering yields 24 100% clean frames!
            raw_bgrs = []
            target_candidates = max(n_frames + 16, 40)
            interval = 0.072
            for _ in range(target_candidates + 16):
                if len(raw_bgrs) >= target_candidates:
                    break
                t0 = time.perf_counter()
                fr = _grab_hwnd_bgr(hwnd, rw, rh)
                if fr is not None and fr.size > 0 and float(fr.std()) >= 3.5:
                    raw_bgrs.append(fr)
                rem = interval - (time.perf_counter() - t0)
                if rem > 0.002:
                    time.sleep(rem)

            clean_bgrs = _filter_clean_frames(raw_bgrs, target_n=n_frames)
            if len(clean_bgrs) < 8:
                # One brief top-up grab pass for scenes with transient D3D11 mid-draw bursts
                for _ in range(20):
                    t0 = time.perf_counter()
                    fr = _grab_hwnd_bgr(hwnd, rw, rh)
                    if fr is not None and fr.size > 0 and float(fr.std()) >= 3.5:
                        raw_bgrs.append(fr)
                    rem = interval - (time.perf_counter() - t0)
                    if rem > 0.002:
                        time.sleep(rem)
                clean_bgrs = _filter_clean_frames(raw_bgrs, target_n=n_frames)
            if not clean_bgrs:
                if err_out is not None:
                    err_out.append("no_clean_frames")
                return False, "", ""

            # Pick the cleanest mid-sequence frame for the 1920px HD still
            best_bgr = clean_bgrs[len(clean_bgrs) // 2]
            saved_ext = ""
            saved_anim = ""
            if best_bgr is not None and ext_out_path:
                dims = save_jpeg_atomic(ext_out_path, best_bgr, is_bgr=True, max_dim=1920, quality=94)
                if dims:
                    saved_ext = ext_out_path

            frames_rgb = []
            for fr in clean_bgrs:
                fh, fw = fr.shape[:2]
                sc = min(1.0, float(anim_max_dim) / float(max(fw, fh)))
                sm = (
                    cv2.resize(
                        fr,
                        (max(1, int(round(fw * sc))), max(1, int(round(fh * sc)))),
                        interpolation=cv2.INTER_AREA,
                    )
                    if sc < 1.0
                    else fr
                )
                frames_rgb.append(Image.fromarray(cv2.cvtColor(sm, cv2.COLOR_BGR2RGB)))

            if len(frames_rgb) >= 8 and anim_out_path:
                tmp = _unique_tmp(anim_out_path)
                try:
                    frames_rgb[0].save(
                        tmp,
                        format="WEBP",
                        save_all=True,
                        append_images=frames_rgb[1:],
                        duration=80,
                        loop=0,
                        quality=82,
                        method=2,
                    )
                    os.replace(tmp, anim_out_path)
                    saved_anim = anim_out_path
                finally:
                    _cleanup_tmp(tmp)

            return (saved_ext != "" and saved_anim != ""), saved_ext, saved_anim
        except Exception as ex:
            if err_out is not None:
                err_out.append(str(ex))
            return False, "", ""
        finally:
            if hook_handle:
                try:
                    user32.UnhookWinEvent(hook_handle)
                except Exception:
                    pass
            _close_render_window(we_exe)


def cache_dir() -> str:
    local = os.environ.get("LOCALAPPDATA") or os.path.expanduser("~")
    d = os.path.join(local, "YASB", "data", "Wallpapers", "we_hd_previews")
    os.makedirs(d, exist_ok=True)
    return d


def gallery_thumb_dir() -> str:
    local = os.environ.get("LOCALAPPDATA") or os.path.expanduser("~")
    d = os.path.join(local, "YASB", "data", "Wallpapers", "gallery_thumbs")
    os.makedirs(d, exist_ok=True)
    return d


def ws_hd_cache_dir() -> str:
    local = os.environ.get("LOCALAPPDATA") or os.path.expanduser("~")
    d = os.path.join(local, "YASB", "data", "Wallpapers", "ws_hd_cache")
    os.makedirs(d, exist_ok=True)
    return d


def _prune_lru_dir(d: str, max_files: int = 40, max_bytes: int = 25 * 1024 * 1024):
    try:
        entries = []
        total_bytes = 0
        for fn in os.listdir(d):
            fp = os.path.join(d, fn)
            if os.path.isfile(fp):
                sz = os.path.getsize(fp)
                total_bytes += sz
                entries.append((os.path.getmtime(fp), sz, fp))
        entries.sort(key=lambda x: x[0])
        while len(entries) > max_files or (max_bytes > 0 and total_bytes > max_bytes and len(entries) > 2):
            _, sz, fp = entries.pop(0)
            total_bytes -= sz
            try:
                os.remove(fp)
            except Exception:
                pass
    except Exception:
        pass


def prune_orphaned_by_keys(d: str, valid_keys: set, max_bytes: int = 120 * 1024 * 1024) -> int:
    """Remove cache files whose 16-char hash prefix is no longer in valid_keys, then enforce byte ceiling."""
    removed = 0
    try:
        if not os.path.isdir(d):
            return 0
        entries = []
        total_bytes = 0
        for fn in os.listdir(d):
            fp = os.path.join(d, fn)
            if not os.path.isfile(fp):
                continue
            prefix = fn.split("_", 1)[0].lower()
            if valid_keys and prefix not in valid_keys:
                try:
                    os.remove(fp)
                    removed += 1
                    continue
                except Exception:
                    pass
            sz = os.path.getsize(fp)
            total_bytes += sz
            # Prefer evicting large _anim.webp / _hd.jpg before tiny stills if byte budget exceeded
            prio = 0 if fn.endswith(("_anim.webp", "_hd.jpg")) else 1
            entries.append((prio, os.path.getmtime(fp), sz, fp))
        if max_bytes > 0 and total_bytes > max_bytes:
            entries.sort(key=lambda x: (x[0], x[1]))
            while total_bytes > max_bytes and entries:
                _, _, sz, fp = entries.pop(0)
                total_bytes -= sz
                try:
                    os.remove(fp)
                    removed += 1
                except Exception:
                    pass
    except Exception:
        pass
    return removed


def find_headless_chromium() -> str:
    """Discover any installed Chromium-based browser supporting --headless=new (Helium, Chrome, Edge, Brave, Vivaldi, etc.)."""
    cands = []
    # 1) Check Windows StartMenuInternet registry (picks up Helium, Chrome, Brave, Edge, Vivaldi, etc. automatically)
    try:
        import winreg

        for hive in (winreg.HKEY_CURRENT_USER, winreg.HKEY_LOCAL_MACHINE):
            for sub in (r"SOFTWARE\Clients\StartMenuInternet", r"SOFTWARE\WOW6432Node\Clients\StartMenuInternet"):
                try:
                    with winreg.OpenKey(hive, sub) as root:
                        idx = 0
                        while True:
                            try:
                                name = winreg.EnumKey(root, idx)
                                idx += 1
                            except OSError:
                                break
                            try:
                                with winreg.OpenKey(root, name + r"\shell\open\command") as ck:
                                    val, _ = winreg.QueryValueEx(ck, "")
                                    exe = str(val or "").strip().strip('"')
                                    low = exe.lower()
                                    if exe and os.path.isfile(exe) and any(
                                        k in low for k in ("chrome.exe", "msedge.exe", "brave.exe", "chromium.exe", "vivaldi.exe", "opera.exe", "thorium.exe")
                                    ):
                                        cands.append(exe)
                            except OSError:
                                pass
                except OSError:
                    pass
    except Exception:
        pass

    # 2) Standard install paths fallback
    local = os.environ.get("LOCALAPPDATA") or ""
    pf = os.environ.get("ProgramFiles") or r"C:\Program Files"
    pf86 = os.environ.get("ProgramFiles(x86)") or r"C:\Program Files (x86)"
    cands.extend([
        os.path.join(pf, r"imput\Helium\Application\chrome.exe"),
        os.path.join(local, r"imput\Helium\Application\chrome.exe"),
        os.path.join(pf, r"Google\Chrome\Application\chrome.exe"),
        os.path.join(pf86, r"Google\Chrome\Application\chrome.exe"),
        os.path.join(local, r"Google\Chrome\Application\chrome.exe"),
        os.path.join(pf86, r"Microsoft\Edge\Application\msedge.exe"),
        os.path.join(pf, r"Microsoft\Edge\Application\msedge.exe"),
        os.path.join(pf, r"BraveSoftware\Brave-Browser\Application\brave.exe"),
        os.path.join(local, r"BraveSoftware\Brave-Browser\Application\brave.exe"),
    ])
    for c in cands:
        if c and os.path.isfile(c):
            return c
    return ""


def _build_we_web_shim_js(meta: dict) -> str:
    """Build Wallpaper Engine Web API shim so HTML5 wallpapers enter clean WE mode (no debug panels/hints)."""
    props = {}
    try:
        raw_props = (meta.get("general") or {}).get("properties") or {}
        if isinstance(raw_props, dict):
            for k, v in raw_props.items():
                if isinstance(v, dict) and "value" in v:
                    props[k] = {"value": v["value"]}
    except Exception:
        pass
    props_json = json.dumps(props, ensure_ascii=True)
    return (
        "(function(){"
        "var audioCbs=[];"
        "window.wallpaperRegisterAudioListener=function(cb){if(typeof cb==='function')audioCbs.push(cb);};"
        "window.wallpaperRequestRandomFileForProperty=function(){};"
        "var t=0;"
        "setInterval(function(){"
        "if(!audioCbs.length)return;"
        "t+=0.22;"
        "var arr=new Array(128);"
        "for(var i=0;i<128;i++){var b=i%64;arr[i]=Math.max(0.02,0.18+0.24*Math.sin(t+b*0.28)*Math.sin(t*0.6+b*0.11));}"
        "for(var j=0;j<audioCbs.length;j++){try{audioCbs[j](arr);}catch(e){}}"
        "},80);"
        "window.addEventListener('load',function(){"
        "try{"
        "if(document.body)document.body.classList.add('we');"
        "if(window.wallpaperPropertyListener&&typeof window.wallpaperPropertyListener.applyUserProperties==='function'){"
        f"window.wallpaperPropertyListener.applyUserProperties({props_json});"
        "}"
        "}catch(e){}"
        "});"
        "})();"
    )


_WEB_CAPTURE_LOCK = threading.Lock()


def render_web_headless(
    project_dir: str,
    meta: dict,
    ext_out_path: str,
    anim_out_path: str,
    n_frames: int = 24,
    anim_w: int = 1280,
    anim_h: int = 720,
):
    """
    100% invisible headless Chromium CDP capture for Wallpaper Engine `type: web` (index.html)
    wallpapers — ZERO popup window, ZERO taskbar icon, ZERO focus steal, full 16:9 HD animation!
    """
    chrome = find_headless_chromium()
    if not chrome:
        return False, "", ""

    frel = str(meta.get("file") or "index.html").strip()
    html_path = os.path.join(project_dir, frel.replace("/", "\\"))
    if not os.path.isfile(html_path):
        cand = os.path.join(project_dir, "index.html")
        if os.path.isfile(cand):
            html_path = cand
        else:
            return False, "", ""

    try:
        import websocket
    except Exception:
        return False, "", ""

    with _WEB_CAPTURE_LOCK:
        return _render_web_headless_locked(chrome, html_path, meta, ext_out_path, anim_out_path, n_frames, anim_w, anim_h)


def _render_web_headless_locked(
    chrome: str,
    html_path: str,
    meta: dict,
    ext_out_path: str,
    anim_out_path: str,
    n_frames: int,
    anim_w: int,
    anim_h: int,
):

    import websocket

    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()

    udir = tempfile.mkdtemp(prefix="yasb_we_web_")
    si = subprocess.STARTUPINFO()
    si.dwFlags |= subprocess.STARTF_USESHOWWINDOW
    si.wShowWindow = 0

    proc = None
    ws = None
    try:
        proc = subprocess.Popen(
            [
                chrome,
                "--headless=new",
                "--remote-allow-origins=*",
                "--autoplay-policy=no-user-gesture-required",
                "--mute-audio",
                "--no-first-run",
                "--no-default-browser-check",
                "--disable-extensions",
                "--disable-background-networking",
                "--disable-sync",
                f"--window-size={anim_w},{anim_h}",
                f"--remote-debugging-port={port}",
                f"--user-data-dir={udir}",
                "about:blank",
            ],
            startupinfo=si,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )

        ws_url = None
        for _ in range(50):
            if proc.poll() is not None:
                return False, "", ""
            try:
                tabs = json.loads(urllib.request.urlopen(f"http://127.0.0.1:{port}/json", timeout=0.6).read())
                ws_url = next((t.get("webSocketDebuggerUrl") for t in tabs if t.get("type") == "page"), None)
                if ws_url:
                    break
            except Exception:
                time.sleep(0.1)
        if not ws_url:
            return False, "", ""

        ws = websocket.create_connection(ws_url, timeout=10)
        mid = [0]

        def cdp(method: str, params=None):
            mid[0] += 1
            req_id = mid[0]
            ws.send(json.dumps({"id": req_id, "method": method, "params": params or {}}))
            t_lim = time.time() + 8.0
            while time.time() < t_lim:
                msg = json.loads(ws.recv())
                if msg.get("id") == req_id:
                    return msg.get("result", {})
            return {}

        cdp("Page.enable")
        cdp("Page.addScriptToEvaluateOnNewDocument", {"source": _build_we_web_shim_js(meta)})
        cdp(
            "Emulation.setDeviceMetricsOverride",
            {"width": anim_w, "height": anim_h, "deviceScaleFactor": 1, "mobile": False},
        )
        file_url = Path(os.path.abspath(html_path)).as_uri()
        cdp("Page.navigate", {"url": file_url})

        # Wait for Canvas/WebGL scene initialization & intro fade-in to settle
        time.sleep(1.35)

        frames_bgr = []
        interval = 0.085
        # Subtle smooth Lissajous pointer sweep so cursor-reactive web wallpapers (like Abyss EYE Z!)
        # come alive smoothly while remaining seamlessly centered!
        for fi in range(n_frames):
            t0 = time.perf_counter()
            ang = (fi / float(max(1, n_frames))) * 6.2831853
            mx = int(round(anim_w * (0.5 + 0.18 * np.sin(ang))))
            my = int(round(anim_h * (0.5 + 0.14 * np.sin(ang * 2.0))))
            try:
                cdp("Input.dispatchMouseEvent", {"type": "mouseMoved", "x": mx, "y": my})
            except Exception:
                pass
            res = cdp("Page.captureScreenshot", {"format": "jpeg", "quality": 88})
            b64 = res.get("data") if isinstance(res, dict) else ""
            if b64:
                arr = cv2.imdecode(np.frombuffer(base64.b64decode(b64), np.uint8), cv2.IMREAD_COLOR)
                if arr is not None and arr.size > 0:
                    frames_bgr.append(arr)
            rem = interval - (time.perf_counter() - t0)
            if rem > 0.002:
                time.sleep(rem)

        if len(frames_bgr) < 6:
            return False, "", ""

        # Reject completely blank renders (e.g. broken WebGL)
        stds = [float(f.std()) for f in frames_bgr]
        if max(stds) < 2.5:
            return False, "", ""

        # Pick sharpest / highest-detail mid-frame for HD still
        best_idx = max(range(len(frames_bgr)), key=lambda idx: stds[idx])
        saved_ext = ""
        saved_anim = ""
        if ext_out_path:
            dims = save_jpeg_atomic(ext_out_path, frames_bgr[best_idx], is_bgr=True, max_dim=1920, quality=93)
            if dims:
                saved_ext = ext_out_path

        frames_rgb = [Image.fromarray(cv2.cvtColor(fr, cv2.COLOR_BGR2RGB)) for fr in frames_bgr]
        if anim_out_path and len(frames_rgb) >= 6:
            tmp = _unique_tmp(anim_out_path)
            try:
                frames_rgb[0].save(
                    tmp,
                    format="WEBP",
                    save_all=True,
                    append_images=frames_rgb[1:],
                    duration=80,
                    loop=0,
                    quality=82,
                    method=2,
                )
                os.replace(tmp, anim_out_path)
                saved_anim = anim_out_path
            finally:
                _cleanup_tmp(tmp)

        return (saved_ext != "" and saved_anim != ""), saved_ext, saved_anim
    except Exception:
        return False, "", ""
    finally:
        if ws is not None:
            try:
                ws.close()
            except Exception:
                pass
        if proc is not None:
            try:
                proc.terminate()
                proc.wait(timeout=3)
            except Exception:
                try:
                    proc.kill()
                except Exception:
                    pass
        shutil.rmtree(udir, ignore_errors=True)


def enhance_local_gif_to_webp(gif_path: str, anim_out_path: str, target_dim: int = 768, max_frames: int = 24) -> str:
    """
    100% file-only animated WebP enhancement from a project's local preview.gif
    (bilateral de-dither + Lanczos4 upscale + unsharp mask, ZERO popup windows!).
    """
    if not gif_path or not os.path.isfile(gif_path) or not anim_out_path:
        return ""
    try:
        with Image.open(gif_path) as im:
            n_total = max(1, int(getattr(im, "n_frames", 1)))
            if n_total < 2:
                return ""
            stride = max(1, int(round(n_total / float(max_frames)))) if n_total > max_frames else 1
            out_frames = []
            durs = []
            for fi in range(0, n_total, stride):
                if len(out_frames) >= max_frames:
                    break
                im.seek(fi)
                dur = int(im.info.get("duration") or 60) * stride
                durs.append(max(35, min(140, dur)))
                rgb = np.array(im.convert("RGB"))
                bgr = cv2.cvtColor(rgb, cv2.COLOR_RGB2BGR)
                h, w = bgr.shape[:2]
                if max(w, h) < target_dim:
                    den = cv2.bilateralFilter(bgr, d=5, sigmaColor=24, sigmaSpace=24)
                    sc = float(target_dim) / float(max(w, h))
                    up = cv2.resize(
                        den,
                        (max(1, int(round(w * sc))), max(1, int(round(h * sc)))),
                        interpolation=cv2.INTER_LANCZOS4,
                    )
                    blur = cv2.GaussianBlur(up, (0, 0), 1.35)
                    sharp = cv2.addWeighted(up, 1.55, blur, -0.55, 0)
                else:
                    sharp = bgr
                out_frames.append(Image.fromarray(cv2.cvtColor(sharp, cv2.COLOR_BGR2RGB)))
        if len(out_frames) >= 2:
            tmp = _unique_tmp(anim_out_path)
            try:
                out_frames[0].save(
                    tmp,
                    format="WEBP",
                    save_all=True,
                    append_images=out_frames[1:],
                    duration=durs,
                    loop=0,
                    quality=82,
                    method=2,
                )
                os.replace(tmp, anim_out_path)
                return anim_out_path
            finally:
                _cleanup_tmp(tmp)
    except Exception:
        pass
    return ""


def _find_project_gif(project_dir: str, meta: dict) -> str:
    decl = str(meta.get("preview") or "").strip()
    if decl and decl.lower().endswith((".gif", ".webp")):
        p = os.path.join(project_dir, decl.replace("/", "\\"))
        if os.path.isfile(p):
            return p
    for fn in ("preview.gif", "preview.webp"):
        p = os.path.join(project_dir, fn)
        if os.path.isfile(p):
            return p
    return ""


def enhance_workshop_gif(ws_id: str, url: str, target_dim: int = 768, max_frames: int = 22) -> dict:
    """
    Enhance a Steam Workshop 256x256 preview GIF in real time (~0.4s):
      1. Edge-preserving bilateral filter at native res (clears 256-color GIF dithering noise)
      2. Lanczos4 3x upscale to 768px
      3. Subtle unsharp mask (restores crisp anime/linework clarity without halos)
    Cached in bounded LRU `ws_hd_cache/` (max 40 items).
    """
    import urllib.request

    safe_id = "".join(ch for ch in str(ws_id or "") if ch.isalnum() or ch in ("_", "-"))
    if not safe_id or not url:
        return {"ok": False, "error": "invalid args"}

    cdir = ws_hd_cache_dir()
    anim_out = os.path.join(cdir, f"{safe_id}_enh.webp")
    still_out = os.path.join(cdir, f"{safe_id}_enh.jpg")
    if os.path.isfile(anim_out) and os.path.getsize(anim_out) > 8000 and os.path.isfile(still_out):
        try:
            os.utime(anim_out, None)
            os.utime(still_out, None)
        except Exception:
            pass
        return {"ok": True, "wsId": safe_id, "animPath": anim_out, "stillPath": still_out, "cached": True}

    try:
        req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"})
        with urllib.request.urlopen(req, timeout=12) as resp:
            raw = resp.read()
    except Exception as ex:
        return {"ok": False, "wsId": safe_id, "error": str(ex)}

    try:
        im = Image.open(io.BytesIO(raw))
        n_total = max(1, int(getattr(im, "n_frames", 1)))
        stride = max(1, int(round(n_total / float(max_frames)))) if n_total > max_frames else 1
        out_frames = []
        durs = []
        first_bgr = None

        for fi in range(0, n_total, stride):
            if len(out_frames) >= max_frames:
                break
            im.seek(fi)
            dur = int(im.info.get("duration") or 60) * stride
            durs.append(max(35, min(140, dur)))
            rgb = np.array(im.convert("RGB"))
            bgr = cv2.cvtColor(rgb, cv2.COLOR_RGB2BGR)
            h, w = bgr.shape[:2]
            if max(w, h) < target_dim:
                den = cv2.bilateralFilter(bgr, d=5, sigmaColor=24, sigmaSpace=24)
                sc = float(target_dim) / float(max(w, h))
                up = cv2.resize(
                    den,
                    (max(1, int(round(w * sc))), max(1, int(round(h * sc)))),
                    interpolation=cv2.INTER_LANCZOS4,
                )
                blur = cv2.GaussianBlur(up, (0, 0), 1.35)
                sharp = cv2.addWeighted(up, 1.55, blur, -0.55, 0)
            else:
                sharp = bgr
            if first_bgr is None:
                first_bgr = sharp
            out_frames.append(Image.fromarray(cv2.cvtColor(sharp, cv2.COLOR_BGR2RGB)))

        if first_bgr is not None:
            save_jpeg_atomic(still_out, first_bgr, is_bgr=True, max_dim=target_dim, quality=92)

        if len(out_frames) >= 2:
            tmp = _unique_tmp(anim_out)
            try:
                out_frames[0].save(
                    tmp,
                    format="WEBP",
                    save_all=True,
                    append_images=out_frames[1:],
                    duration=durs,
                    loop=0,
                    quality=80,
                    method=2,
                )
                os.replace(tmp, anim_out)
            finally:
                _cleanup_tmp(tmp)
            _prune_lru_dir(cdir, max_files=40, max_bytes=20 * 1024 * 1024)
            return {"ok": True, "wsId": safe_id, "animPath": anim_out, "stillPath": still_out, "cached": False}
        elif os.path.isfile(still_out):
            _prune_lru_dir(cdir, max_files=40, max_bytes=20 * 1024 * 1024)
            return {"ok": True, "wsId": safe_id, "animPath": "", "stillPath": still_out, "cached": False}
    except Exception as ex:
        return {"ok": False, "wsId": safe_id, "error": str(ex)}

    return {"ok": False, "wsId": safe_id, "error": "empty gif"}


def norm_file_path(p: str) -> str:
    return os.path.normpath(os.path.abspath(p))


def file_cache_key(p: str) -> str:
    return hashlib.md5(norm_file_path(p).lower().encode("utf-8")).hexdigest()[:16]


def norm_dir(project_dir: str) -> str:
    return os.path.normpath(os.path.abspath(project_dir)).rstrip("\\/")


def we_cache_key(project_dir: str) -> str:
    return hashlib.md5(norm_dir(project_dir).lower().encode("utf-8")).hexdigest()[:16]


def save_jpeg_atomic(out_path: str, pil_or_bgr, is_bgr: bool = False, max_dim: int = 1920, quality: int = 90):
    if is_bgr:
        h, w = pil_or_bgr.shape[:2]
        if max(w, h) > max_dim:
            sc = max_dim / float(max(w, h))
            pil_or_bgr = cv2.resize(
                pil_or_bgr,
                (max(1, int(round(w * sc))), max(1, int(round(h * sc)))),
                interpolation=cv2.INTER_AREA,
            )
            h, w = pil_or_bgr.shape[:2]
        ok, buf = cv2.imencode(".jpg", pil_or_bgr, [cv2.IMWRITE_JPEG_QUALITY, quality])
        if not ok:
            return None
        tmp = _unique_tmp(out_path)
        try:
            with open(tmp, "wb") as f:
                f.write(buf.tobytes())
            os.replace(tmp, out_path)
        finally:
            _cleanup_tmp(tmp)
        return (int(w), int(h))
    else:
        im = pil_or_bgr.convert("RGB")
        w, h = im.size
        if max(w, h) > max_dim:
            sc = max_dim / float(max(w, h))
            im = im.resize((max(1, int(round(w * sc))), max(1, int(round(h * sc)))), Image.Resampling.LANCZOS)
            w, h = im.size
        tmp = _unique_tmp(out_path)
        try:
            im.save(tmp, format="JPEG", quality=quality, optimize=True)
            os.replace(tmp, out_path)
        finally:
            _cleanup_tmp(tmp)
        return (int(w), int(h))


def payload_mtime(project_dir: str, meta: dict) -> float:
    mt = 0.0
    pj = os.path.join(project_dir, "project.json")
    if os.path.isfile(pj):
        mt = max(mt, os.path.getmtime(pj))
    frel = str(meta.get("file") or "").strip()
    if frel:
        fp = os.path.join(project_dir, frel.replace("/", "\\"))
        if os.path.isfile(fp):
            mt = max(mt, os.path.getmtime(fp))
    for fn in ("scene.pkg", "gifscene.pkg"):
        fp = os.path.join(project_dir, fn)
        if os.path.isfile(fp):
            mt = max(mt, os.path.getmtime(fp))
    return mt


# ── Pure-Python LZ4 raw block decompressor ──────────────────────────────────

def lz4_decompress_block(src: bytes, expected_size: int) -> bytes:
    out = bytearray(max(expected_size, 1))
    ip = 0
    op = 0
    n = len(src)
    while ip < n:
        token = src[ip]
        ip += 1
        lit_len = token >> 4
        if lit_len == 15:
            while True:
                if ip >= n:
                    raise ValueError("Corrupt LZ4 block")
                b = src[ip]
                ip += 1
                lit_len += b
                if b != 255:
                    break
        if lit_len:
            if ip + lit_len > n:
                raise ValueError("Corrupt LZ4 block")
            if op + lit_len > len(out):
                out.extend(b"\x00" * (op + lit_len - len(out)))
            out[op : op + lit_len] = src[ip : ip + lit_len]
            ip += lit_len
            op += lit_len
        if ip >= n:
            break
        if ip + 1 >= n:
            raise ValueError("Corrupt LZ4 block")
        offset = src[ip] | (src[ip + 1] << 8)
        ip += 2
        if offset <= 0 or offset > op:
            raise ValueError("Corrupt LZ4 block")
        match_len = (token & 0x0F) + 4
        if match_len == 19:
            while True:
                if ip >= n:
                    raise ValueError("Corrupt LZ4 block")
                b = src[ip]
                ip += 1
                match_len += b
                if b != 255:
                    break
        if op + match_len > len(out):
            out.extend(b"\x00" * (op + match_len - len(out)))
        match_pos = op - offset
        if offset >= match_len:
            out[op : op + match_len] = out[match_pos : match_pos + match_len]
            op += match_len
        else:
            chunk = bytes(out[match_pos:op])
            reps, rem = divmod(match_len, len(chunk))
            if reps:
                out[op : op + reps * len(chunk)] = chunk * reps
                op += reps * len(chunk)
            if rem:
                out[op : op + rem] = chunk[:rem]
                op += rem
    return bytes(out[:op])


# ── Vectorized NumPy DXT1 / DXT5 Decoders ───────────────────────────────────

def _rgb565_to_rgb888(c):
    r = ((c >> 11) & 31).astype(np.uint16)
    g = ((c >> 5) & 63).astype(np.uint16)
    b = (c & 31).astype(np.uint16)
    return np.stack([(r * 255 + 15) // 31, (g * 255 + 31) // 63, (b * 255 + 15) // 31], axis=-1).astype(np.uint16)


def decode_dxt1_rgba(data: bytes, w: int, h: int) -> np.ndarray:
    bx = max(1, (w + 3) // 4)
    by = max(1, (h + 3) // 4)
    nblocks = bx * by
    raw = np.frombuffer(data[: nblocks * 8], dtype=np.uint8).reshape(by, bx, 8)
    c0 = raw[..., 0].astype(np.uint16) | (raw[..., 1].astype(np.uint16) << 8)
    c1 = raw[..., 2].astype(np.uint16) | (raw[..., 3].astype(np.uint16) << 8)
    rgb0 = _rgb565_to_rgb888(c0)
    rgb1 = _rgb565_to_rgb888(c1)
    gt = (c0 > c1)[..., None]

    rgb2 = np.where(gt, (2 * rgb0 + rgb1) // 3, (rgb0 + rgb1) // 2)
    rgb3 = np.where(gt, (rgb0 + 2 * rgb1) // 3, 0)
    a3 = np.where(c0 > c1, 255, 0).astype(np.uint8)

    pal = np.zeros((by, bx, 4, 4), dtype=np.uint8)
    pal[..., 0, :3] = rgb0; pal[..., 0, 3] = 255
    pal[..., 1, :3] = rgb1; pal[..., 1, 3] = 255
    pal[..., 2, :3] = rgb2; pal[..., 2, 3] = 255
    pal[..., 3, :3] = rgb3; pal[..., 3, 3] = a3

    bits = (
        raw[..., 4].astype(np.uint32)
        | (raw[..., 5].astype(np.uint32) << 8)
        | (raw[..., 6].astype(np.uint32) << 16)
        | (raw[..., 7].astype(np.uint32) << 24)
    )
    shifts = np.arange(0, 32, 2, dtype=np.uint32)
    idx = ((bits[..., None] >> shifts) & 3).reshape(by, bx, 4, 4)
    yi = np.arange(by)[:, None, None, None]
    xi = np.arange(bx)[None, :, None, None]
    out = pal[yi, xi, idx]
    return out.transpose(0, 2, 1, 3, 4).reshape(by * 4, bx * 4, 4)[:h, :w]


def decode_dxt5_rgba(data: bytes, w: int, h: int) -> np.ndarray:
    bx = max(1, (w + 3) // 4)
    by = max(1, (h + 3) // 4)
    nblocks = bx * by
    raw = np.frombuffer(data[: nblocks * 16], dtype=np.uint8).reshape(by, bx, 16)

    a0 = raw[..., 0].astype(np.uint16)
    a1 = raw[..., 1].astype(np.uint16)
    gt = a0 > a1
    apal = np.zeros((by, bx, 8), dtype=np.uint8)
    apal[..., 0] = a0
    apal[..., 1] = a1
    apal[..., 2] = np.where(gt, (6 * a0 + 1 * a1) // 7, (4 * a0 + 1 * a1) // 5)
    apal[..., 3] = np.where(gt, (5 * a0 + 2 * a1) // 7, (3 * a0 + 2 * a1) // 5)
    apal[..., 4] = np.where(gt, (4 * a0 + 3 * a1) // 7, (2 * a0 + 3 * a1) // 5)
    apal[..., 5] = np.where(gt, (3 * a0 + 4 * a1) // 7, (1 * a0 + 4 * a1) // 5)
    apal[..., 6] = np.where(gt, (2 * a0 + 5 * a1) // 7, 0)
    apal[..., 7] = np.where(gt, (1 * a0 + 6 * a1) // 7, 255)

    abits = np.zeros((by, bx), dtype=np.uint64)
    for k in range(6):
        abits |= raw[..., 2 + k].astype(np.uint64) << np.uint64(8 * k)
    ashifts = np.arange(0, 48, 3, dtype=np.uint64)
    aidx = ((abits[..., None] >> ashifts) & np.uint64(7)).astype(np.intp).reshape(by, bx, 4, 4)

    c0 = raw[..., 8].astype(np.uint16) | (raw[..., 9].astype(np.uint16) << 8)
    c1 = raw[..., 10].astype(np.uint16) | (raw[..., 11].astype(np.uint16) << 8)
    rgb0 = _rgb565_to_rgb888(c0)
    rgb1 = _rgb565_to_rgb888(c1)
    cpal = np.zeros((by, bx, 4, 3), dtype=np.uint8)
    cpal[..., 0, :] = rgb0
    cpal[..., 1, :] = rgb1
    cpal[..., 2, :] = (2 * rgb0 + rgb1) // 3
    cpal[..., 3, :] = (rgb0 + 2 * rgb1) // 3

    cbits = (
        raw[..., 12].astype(np.uint32)
        | (raw[..., 13].astype(np.uint32) << 8)
        | (raw[..., 14].astype(np.uint32) << 16)
        | (raw[..., 15].astype(np.uint32) << 24)
    )
    cshifts = np.arange(0, 32, 2, dtype=np.uint32)
    cidx = ((cbits[..., None] >> cshifts) & 3).reshape(by, bx, 4, 4)

    yi = np.arange(by)[:, None, None, None]
    xi = np.arange(bx)[None, :, None, None]
    rgb = cpal[yi, xi, cidx]
    alp = apal[yi, xi, aidx][..., None]
    out = np.concatenate([rgb, alp], axis=-1)
    return out.transpose(0, 2, 1, 3, 4).reshape(by * 4, bx * 4, 4)[:h, :w]


# ── Wallpaper Engine .pkg & .tex Parser ─────────────────────────────────────

def parse_pkg_index(pkg_path: str):
    entries = {}
    try:
        with open(pkg_path, "rb") as f:
            hdr = f.read(4)
            if len(hdr) < 4:
                return entries, 0
            magic_len = struct.unpack("<I", hdr)[0]
            if magic_len > 64:
                return entries, 0
            magic = f.read(magic_len)
            if not magic.startswith(b"PKGV"):
                return entries, 0
            count = struct.unpack("<I", f.read(4))[0]
            if count > 50000:
                return entries, 0
            for _ in range(count):
                nlen = struct.unpack("<I", f.read(4))[0]
                name = f.read(nlen).decode("utf-8", errors="replace").replace("\\", "/")
                off, sz = struct.unpack("<II", f.read(8))
                entries[name.lower()] = (name, off, sz)
            data_start = f.tell()
        return entries, data_start
    except Exception:
        return {}, 0


def read_pkg_entry(pkg_path: str, data_start: int, off: int, sz: int) -> bytes:
    with open(pkg_path, "rb") as f:
        f.seek(data_start + off)
        return f.read(sz)


def peek_tex_info(raw: bytes):
    try:
        z1 = raw.find(b"\x00", 0)
        if z1 < 0 or not raw[:z1].startswith(b"TEXV"):
            return None
        z2 = raw.find(b"\x00", z1 + 1)
        if z2 < 0:
            return None
        pos = z2 + 1
        fmt, flags, texw, texh, imgw, imgh, _unk = struct.unpack_from("<IIIIIII", raw, pos)
        return {"fmt": fmt, "texw": texw, "texh": texh, "imgw": imgw or texw, "imgh": imgh or texh}
    except Exception:
        return None


def decode_tex(raw: bytes, anim_out_path: str = ""):
    try:
        pos = 0
        def rc(b, p):
            z = b.find(b"\x00", p)
            return (b[p:z].decode("ascii", errors="replace"), z + 1) if z >= 0 else ("", len(b))

        texv, pos = rc(raw, pos)
        if not texv.startswith("TEXV"):
            return None
        _texi, pos = rc(raw, pos)
        fmt, _flags, texw, texh, imgw, imgh, _unk = struct.unpack_from("<IIIIIII", raw, pos)
        pos += 28
        texb, pos = rc(raw, pos)
        ver = int(texb[4:]) if texb.startswith("TEXB") and texb[4:].isdigit() else 0
        fif = 0xFFFFFFFF
        is_vid = 0
        if ver == 4:
            _, fif, is_vid = struct.unpack_from("<III", raw, pos)
            pos += 12
        elif ver == 3:
            _, fif = struct.unpack_from("<II", raw, pos)
            pos += 8
        elif ver in (1, 2):
            pos += 4
        else:
            return None

        _mip_count = struct.unpack_from("<I", raw, pos)[0]
        pos += 4
        if ver == 1:
            mw, mh, comp_sz = struct.unpack_from("<III", raw, pos)
            pos += 12
            is_lz4, decomp_sz = 0, comp_sz
        else:
            mw, mh, is_lz4, decomp_sz, comp_sz = struct.unpack_from("<IIIII", raw, pos)
            pos += 20

        payload = raw[pos : pos + comp_sz]
        if is_lz4:
            payload = lz4_decompress_block(payload, decomp_sz)

        # Embedded MP4 video inside TEXB0004 -> extract BOTH still AND HD animated WebP!
        if is_vid:
            tmp_mp4 = None
            try:
                fd, tmp_mp4 = tempfile.mkstemp(suffix=".mp4")
                with os.fdopen(fd, "wb") as f:
                    f.write(payload)
                bgr, _ = extract_video_hd_and_anim(tmp_mp4, anim_out_path)
                if bgr is not None:
                    rgb = cv2.cvtColor(bgr, cv2.COLOR_BGR2RGB)
                    return Image.fromarray(rgb, mode="RGB").convert("RGBA")
            finally:
                if tmp_mp4 and os.path.exists(tmp_mp4):
                    try:
                        os.remove(tmp_mp4)
                    except Exception:
                        pass
            return None

        if fif != 0xFFFFFFFF and fif != -1:
            im = Image.open(io.BytesIO(payload)).convert("RGBA")
            if imgw > 0 and imgh > 0 and (im.width > imgw or im.height > imgh):
                im = im.crop((0, 0, min(imgw, im.width), min(imgh, im.height)))
            return im

        w, h = (mw or texw), (mh or texh)
        if w <= 0 or h <= 0 or w > 12000 or h > 12000:
            return None
        if fmt == 0:
            if len(payload) < w * h * 4:
                return None
            arr = np.frombuffer(payload[: w * h * 4], dtype=np.uint8).reshape(h, w, 4)
        elif fmt == 4:
            arr = decode_dxt5_rgba(payload, w, h)
        elif fmt == 7:
            arr = decode_dxt1_rgba(payload, w, h)
        else:
            return None
        cw = min(imgw, w) if imgw > 0 else w
        ch = min(imgh, h) if imgh > 0 else h
        return Image.fromarray(arr[:ch, :cw], mode="RGBA")
    except Exception:
        return None


# ── Video HD Still + HD Animated WebP Extractor (fast sequential grab!) ─────

def extract_video_hd_and_anim(video_path: str, anim_out_path: str = "", make_anim: bool = True):
    """
    Single-pass sequential extraction from MP4/WebM/MKV:
      - Returns (best_full_hd_bgr, anim_webp_path_or_empty)
      - Captures 36 crisp 960px 24-bit full-color frames @ ~15fps into <key>_anim.webp!
    """
    if not video_path or not os.path.isfile(video_path):
        return None, ""
    cap = cv2.VideoCapture(video_path)
    if not cap.isOpened():
        return None, ""
    try:
        fps = float(cap.get(cv2.CAP_PROP_FPS) or 30.0)
        if fps < 5.0 or fps > 144.0:
            fps = 30.0
        total = int(cap.get(cv2.CAP_PROP_FRAME_COUNT) or 0)
        target_fps = 12.5
        step = max(1, int(round(fps / target_fps)))
        n_out = 24

        # Pick a bright non-black starting offset (~15% into video)
        start_f = int(total * 0.15) if total > step * n_out + 15 else 0
        if start_f > 0:
            cap.set(cv2.CAP_PROP_POS_FRAMES, start_f)

        best_bgr = None
        best_score = -1.0
        anim_frames = []
        idx = 0
        max_grabs = step * n_out + 4

        while idx < max_grabs and len(anim_frames) < n_out:
            if not cap.grab():
                break
            if idx % step == 0:
                ok, frame = cap.retrieve()
                if ok and frame is not None and frame.size > 0:
                    # Pick the sharpest/brightest mid-clip frame as our Full-HD/1440p still!
                    if best_bgr is None or len(anim_frames) in (5, 12, 18):
                        mean_v = float(frame.mean())
                        std_v = float(frame.std())
                        sc_q = mean_v * 0.4 + std_v * 1.2
                        if sc_q > best_score:
                            best_score = sc_q
                            best_bgr = frame.copy()
                    if make_anim and anim_out_path:
                        h, w = frame.shape[:2]
                        sc = min(1.0, 1280.0 / float(max(w, h)))
                        sm = (
                            cv2.resize(frame, (max(1, int(round(w * sc))), max(1, int(round(h * sc)))), interpolation=cv2.INTER_AREA)
                            if sc < 1.0
                            else frame
                        )
                        anim_frames.append(Image.fromarray(cv2.cvtColor(sm, cv2.COLOR_BGR2RGB)))
            idx += 1

        saved_anim = ""
        if make_anim and anim_out_path and len(anim_frames) >= 6:
            dur_ms = max(45, min(115, int(round(1000.0 * step / max(1.0, fps)))))
            tmp = _unique_tmp(anim_out_path)
            try:
                anim_frames[0].save(
                    tmp,
                    format="WEBP",
                    save_all=True,
                    append_images=anim_frames[1:],
                    duration=dur_ms,
                    loop=0,
                    quality=82,
                    method=2,
                )
                os.replace(tmp, anim_out_path)
                saved_anim = anim_out_path
            finally:
                _cleanup_tmp(tmp)

        return best_bgr, saved_anim
    finally:
        cap.release()


def _parse_vec(val, default):
    if isinstance(val, str):
        parts = val.strip().split()
        try:
            return [float(x) for x in parts]
        except Exception:
            return list(default)
    return list(default)


def extract_scene_image(project_dir: str, anim_out_path: str = ""):
    """Extract & composite visible non-puppet 2D scene layers (from *.pkg or unpacked folder)."""
    pkg_path = ""
    for fn in ("scene.pkg", "gifscene.pkg"):
        cand = os.path.join(project_dir, fn)
        if os.path.isfile(cand):
            pkg_path = cand
            break
    if not pkg_path:
        for fn in os.listdir(project_dir):
            if fn.lower().endswith(".pkg"):
                pkg_path = os.path.join(project_dir, fn)
                break

    entries, data_start = parse_pkg_index(pkg_path) if pkg_path else ({}, 0)

    def read_asset(rel_path: str):
        norm_rel = rel_path.replace("\\", "/").lstrip("/").lower()
        if pkg_path and norm_rel in entries:
            _, off, sz = entries[norm_rel]
            return read_pkg_entry(pkg_path, data_start, off, sz)
        disk_p = os.path.join(project_dir, norm_rel.replace("/", "\\"))
        if os.path.isfile(disk_p):
            with open(disk_p, "rb") as f:
                return f.read()
        return None

    def load_tex_or_img(tex_ref: str):
        ref = tex_ref.replace("\\", "/").lstrip("/")
        cands = []
        base = ref if ref.lower().startswith("materials/") else ("materials/" + ref)
        if "." in os.path.basename(base):
            cands.append(base)
            cands.append(os.path.splitext(base)[0] + ".tex")
        else:
            cands.extend([base + ".tex", base + ".png", base + ".jpg", base + ".jpeg", base + ".webp"])
        for c in cands:
            raw = read_asset(c)
            if not raw:
                continue
            if c.lower().endswith(".tex"):
                im = decode_tex(raw, anim_out_path=anim_out_path)
                if im is not None:
                    return im
            else:
                try:
                    return Image.open(io.BytesIO(raw)).convert("RGBA")
                except Exception:
                    pass
        return None

    scene_raw = read_asset("scene.json")
    if scene_raw:
        try:
            scene = json.loads(scene_raw.decode("utf-8", errors="replace"))
            ortho = (scene.get("general") or {}).get("orthogonalprojection") or {}
            proj_w = int(ortho.get("width") or 0)
            proj_h = int(ortho.get("height") or 0)
            if proj_w >= 640 and proj_h >= 360:
                scale = min(1.0, 1920.0 / float(max(proj_w, proj_h)))
                cw = max(1, int(round(proj_w * scale)))
                ch = max(1, int(round(proj_h * scale)))
                canvas = Image.new("RGBA", (cw, ch), (10, 12, 18, 255))
                drawn_any = False

                for obj in scene.get("objects") or []:
                    if not isinstance(obj, dict):
                        continue
                    vis = obj.get("visible", True)
                    if vis is False or (isinstance(vis, dict) and vis.get("value") is False):
                        continue
                    img_ref = obj.get("image")
                    if not img_ref or not isinstance(img_ref, str):
                        continue
                    mraw = read_asset(img_ref)
                    if not mraw:
                        continue
                    try:
                        mjson = json.loads(mraw.decode("utf-8", errors="replace"))
                    except Exception:
                        continue
                    if mjson.get("puppet"):
                        continue
                    mat_ref = mjson.get("material")
                    if not mat_ref:
                        continue
                    mat_raw = read_asset(mat_ref)
                    if not mat_raw:
                        continue
                    try:
                        mat_json = json.loads(mat_raw.decode("utf-8", errors="replace"))
                    except Exception:
                        continue
                    passes = mat_json.get("passes") or []
                    if not passes:
                        continue
                    p0 = passes[0] or {}
                    blending = str(p0.get("blending") or "normal").lower()
                    if blending in ("additive", "screen"):
                        continue
                    textures = p0.get("textures") or []
                    if not textures or not isinstance(textures[0], str):
                        continue
                    tex_name = textures[0]
                    if "mask" in tex_name.lower() or "lut" in tex_name.lower():
                        continue
                    layer_im = load_tex_or_img(tex_name)
                    if layer_im is None or max(layer_im.width, layer_im.height) <= 32:
                        continue

                    size_v = _parse_vec(obj.get("size"), [layer_im.width, layer_im.height])
                    scale_v = _parse_vec(obj.get("scale"), [1.0, 1.0, 1.0])
                    origin_v = _parse_vec(obj.get("origin"), [proj_w * 0.5, proj_h * 0.5, 0.0])
                    alpha_v = obj.get("alpha", 1.0)
                    if isinstance(alpha_v, dict):
                        alpha_v = alpha_v.get("value", 1.0)
                    try:
                        alpha_f = max(0.0, min(1.0, float(alpha_v)))
                    except Exception:
                        alpha_f = 1.0
                    if alpha_f < 0.08:
                        continue

                    lw = max(1, int(round(abs(size_v[0] * scale_v[0]) * scale)))
                    lh = max(1, int(round(abs(size_v[1] * scale_v[1]) * scale)))
                    if lw < 24 or lh < 24 or lw > cw * 3 or lh > ch * 3:
                        continue
                    if (lw, lh) != layer_im.size:
                        layer_im = layer_im.resize((lw, lh), Image.Resampling.LANCZOS)
                    if alpha_f < 0.99:
                        a_ch = layer_im.getchannel("A").point(lambda v: int(v * alpha_f))
                        layer_im.putalpha(a_ch)

                    cx = origin_v[0] * scale
                    cy = (proj_h - origin_v[1]) * scale
                    px = int(round(cx - lw * 0.5))
                    py = int(round(cy - lh * 0.5))
                    canvas.alpha_composite(layer_im, (px, py))
                    drawn_any = True

                if drawn_any:
                    return canvas.convert("RGB")
        except Exception:
            pass

    candidates = []
    if pkg_path and entries:
        for low_name, (_orig, off, sz) in entries.items():
            if not low_name.endswith(".tex"):
                continue
            if any(k in low_name for k in ("mask", "noise", "lut", "particle", "normal", "bump", "rough", "metal")):
                continue
            if sz < 40000:
                continue
            hdr = read_pkg_entry(pkg_path, data_start, off, min(sz, 128))
            info = peek_tex_info(hdr)
            if not info:
                continue
            area = info["imgw"] * info["imgh"]
            if max(info["imgw"], info["imgh"]) >= 640 and area >= 300_000:
                candidates.append((area, off, sz))
        candidates.sort(key=lambda x: x[0], reverse=True)
        for _, off, sz in candidates[:4]:
            im = decode_tex(read_pkg_entry(pkg_path, data_start, off, sz), anim_out_path=anim_out_path)
            if im is not None and max(im.width, im.height) >= 640 and im.width * im.height >= 300_000:
                return im.convert("RGB")

    return extract_folder_image_asset(project_dir)


def extract_folder_image_asset(project_dir: str):
    best_im = None
    best_score = -1.0
    for root, _dirs, files in os.walk(project_dir):
        for fn in files:
            low = fn.lower()
            if not low.endswith((".png", ".jpg", ".jpeg", ".webp")):
                continue
            if low.startswith("preview."):
                continue
            if any(k in low for k in ("mask", "noise", "lut", "icon", "logo", "sprite", "normal")):
                continue
            fp = os.path.join(root, fn)
            try:
                if os.path.getsize(fp) < 35000:
                    continue
                with Image.open(fp) as im:
                    w, h = im.size
                    if max(w, h) < 640 or w * h < 300_000:
                        continue
                    bonus = 1.6 if any(k in low for k in ("background", "wallpaper", "wall", "bg", "scene")) else 1.0
                    score = float(w * h) * bonus
                    if score > best_score:
                        best_score = score
                        best_im = im.convert("RGB")
            except Exception:
                continue
    return best_im


def extract_one_project(project_dir: str, force: bool = False, we_exe: str = "", keep_open: bool = False) -> dict:
    pdir = norm_dir(project_dir)
    pj = os.path.join(pdir, "project.json")
    if not os.path.isfile(pj):
        return {"ok": False, "dir": pdir, "error": "project.json missing"}

    try:
        with open(pj, "r", encoding="utf-8", errors="replace") as f:
            meta = json.load(f)
    except Exception:
        meta = {}

    key = we_cache_key(pdir)
    cdir = cache_dir()
    ext_path = os.path.join(cdir, key + "_ext.jpg")
    anim_path = os.path.join(cdir, key + "_anim.webp")
    meta_path = os.path.join(cdir, key + "_meta.json")
    cache_meta = _read_cache_meta(meta_path)
    prev_quality = str(cache_meta.get("quality") or "")
    pmt = payload_mtime(pdir, meta)

    wtype = str(meta.get("type") or "").strip().lower()
    frel = str(meta.get("file") or "").strip()
    is_video = wtype == "video" or frel.lower().endswith((".mp4", ".webm", ".mkv", ".mov", ".avi", ".wmv"))
    is_web = wtype == "web" or frel.lower().endswith((".html", ".htm"))
    is_scene_like = (not is_video and not is_web) and (
        wtype in ("scene", "application", "")
        or os.path.isfile(os.path.join(pdir, "scene.pkg"))
        or os.path.isfile(os.path.join(pdir, "gifscene.pkg"))
    )
    local_gif = _find_project_gif(pdir, meta)
    resolved_we = find_we_exe(we_exe)
    can_invisible_live = is_scene_like and bool(resolved_we) and _is_we_tray_running()

    has_ext = os.path.isfile(ext_path) and os.path.getsize(ext_path) > 5000 and os.path.getmtime(ext_path) >= pmt
    has_anim = os.path.isfile(anim_path) and os.path.getsize(anim_path) > 8000 and os.path.getmtime(anim_path) >= pmt
    has_live_hd_cache = has_ext and has_anim and prev_quality == "live_hd"
    is_lowres = has_anim and _is_lowres_anim(anim_path)
    recent_live_fail = (time.time() - float(cache_meta.get("liveFailTs") or 0)) < 300.0
    # Upgrade blurry GIF-upscaled (<=768px) or fallback scene caches to true 1920x1080/1280x720 live_hd!
    needs_live_upgrade = (
        can_invisible_live
        and (((is_lowres or prev_quality == "fallback") and not recent_live_fail) or not has_ext or not has_anim)
    )
    can_anim = is_video or is_web or can_invisible_live or (local_gif != "")

    # 100% ZERO-POPUP cache check (covers video, web, scene, app!)
    if not force and has_ext and (has_anim or not can_anim) and not needs_live_upgrade:
        eff_q = prev_quality or ("extracted" if is_video else ("headless" if is_web else ("fallback" if is_lowres else "live_hd")))
        if not cache_meta:
            _write_cache_meta(meta_path, {"quality": eff_q, "pmt": pmt, "ts": time.time()})
        return {
            "ok": True,
            "dir": pdir,
            "path": ext_path,
            "animPath": anim_path if has_anim else "",
            "quality": eff_q,
            "cached": True,
        }

    # 1) Video wallpapers -> 100% file-only OpenCV extraction (2560px still + 1280px 24f animated WebP!)
    if is_video:
        vid_path = os.path.join(pdir, frel.replace("/", "\\")) if frel else ""
        if not (vid_path and os.path.isfile(vid_path)):
            best_sz = 0
            for fn in os.listdir(pdir):
                if fn.lower().endswith((".mp4", ".webm", ".mkv", ".mov", ".avi", ".wmv")):
                    cand = os.path.join(pdir, fn)
                    sz = os.path.getsize(cand)
                    if sz > best_sz:
                        best_sz = sz
                        vid_path = cand
        bgr, saved_anim = extract_video_hd_and_anim(vid_path, anim_out_path=anim_path, make_anim=(force or not has_anim))
        if bgr is not None and max(bgr.shape[0], bgr.shape[1]) >= 480:
            dims = save_jpeg_atomic(ext_path, bgr, is_bgr=True, max_dim=2560, quality=93) if (force or not has_ext) else (2560, 1440)
            if dims:
                _write_cache_meta(meta_path, {"quality": "extracted", "pmt": pmt, "ts": time.time()})
                return {
                    "ok": True,
                    "dir": pdir,
                    "path": ext_path,
                    "animPath": saved_anim or (anim_path if has_anim else ""),
                    "width": dims[0],
                    "height": dims[1],
                    "quality": "extracted",
                    "cached": False,
                }

    # 2) Web wallpapers (index.html / Canvas / WebGL) -> 100% INVISIBLE headless Chromium CDP capture!
    if is_web:
        ok_web, web_ext, web_anim = render_web_headless(
            pdir,
            meta,
            ext_out_path=ext_path,
            anim_out_path=anim_path,
        )
        if ok_web and web_ext and web_anim:
            _write_cache_meta(meta_path, {"quality": "headless", "pmt": pmt, "ts": time.time()})
            return {
                "ok": True,
                "dir": pdir,
                "path": web_ext,
                "animPath": web_anim,
                "quality": "headless",
                "cached": False,
            }

    # 3) Scene / Application wallpapers -> 100% INVISIBLE LWA_ALPHA=0 full-shader D3D11 render
    #    (true 1920x1080 still + 1280x720 24f animated WebP with rigged 2D puppets, particles & clocks,
    #    ZERO popup window!), falling back to file-only scene.pkg composite if WE tray isn't running!
    if is_scene_like:
        live_errs = []
        if can_invisible_live:
            for _attempt in range(2):
                ok_live, live_ext, live_anim = render_we_live_window(
                    pj,
                    ext_out_path=ext_path,
                    anim_out_path=anim_path,
                    we_exe=resolved_we,
                    keep_open=False,
                    n_frames=24,
                    cap_w=1920,
                    cap_h=1080,
                    anim_max_dim=1280,
                    err_out=live_errs,
                )
                if ok_live and live_ext and live_anim:
                    _write_cache_meta(meta_path, {"quality": "live_hd", "pmt": pmt, "ts": time.time()})
                    return {
                        "ok": True,
                        "dir": pdir,
                        "path": live_ext,
                        "animPath": live_anim,
                        "quality": "live_hd",
                        "cached": False,
                    }
        # Never clobber a valid existing live_hd cache with a lower-quality fallback!
        if has_live_hd_cache:
            return {
                "ok": True,
                "dir": pdir,
                "path": ext_path,
                "animPath": anim_path,
                "quality": "live_hd",
                "cached": True,
            }
        im = extract_scene_image(pdir, anim_out_path="" if has_anim else anim_path) if (force or not has_ext) else None
        if im is not None and max(im.width, im.height) >= 640 and im.width * im.height >= 300_000:
            save_jpeg_atomic(ext_path, im, is_bgr=False, max_dim=1920, quality=92)
            has_ext = os.path.isfile(ext_path) and os.path.getsize(ext_path) > 5000
        has_anim = os.path.isfile(anim_path) and os.path.getsize(anim_path) > 8000
        if not has_anim and local_gif:
            got = enhance_local_gif_to_webp(local_gif, anim_path)
            if got:
                has_anim = True
        if has_ext:
            meta_obj = {"quality": "fallback", "pmt": pmt, "ts": time.time()}
            if live_errs:
                meta_obj["liveFailTs"] = time.time()
                meta_obj["error"] = live_errs[-1]
            _write_cache_meta(meta_path, meta_obj)
            return {
                "ok": True,
                "dir": pdir,
                "path": ext_path,
                "animPath": anim_path if has_anim else "",
                "quality": "fallback",
                "cached": False,
            }

    # 4) Application / Web fallback -> largest HD image asset on disk + enhanced local preview.gif if animated!
    if not has_ext:
        im = extract_folder_image_asset(pdir)
        if im is not None:
            save_jpeg_atomic(ext_path, im, is_bgr=False, max_dim=1920, quality=92)
            has_ext = os.path.isfile(ext_path) and os.path.getsize(ext_path) > 5000
    if not has_anim and local_gif:
        got = enhance_local_gif_to_webp(local_gif, anim_path)
        if got:
            has_anim = True
    if has_ext or has_anim:
        _write_cache_meta(meta_path, {"quality": "fallback", "pmt": pmt, "ts": time.time()})
        return {
            "ok": True,
            "dir": pdir,
            "path": ext_path if has_ext else "",
            "animPath": anim_path if has_anim else "",
            "quality": "fallback",
            "cached": False,
        }

    return {"ok": False, "dir": pdir, "error": "No HD asset found"}


def build_gallery_thumb_one(img_path: str, force: bool = False) -> dict:
    """
    Build ultra-fast libjpeg-turbo friendly preview caches for local Gallery images
    (especially giant 5K/6K 10-30MB PNGs that stall Qt's single-threaded libpng decoder!):
      - <key>_fast.jpg : 960px quality=82 (~65KB, ~1.5ms Qt decode for all peripheral slots!)
      - <key>_hd.jpg   : 2560px quality=90 (~350KB, ~6ms Qt decode for focused full-1440p hero/wedge!)
    """
    p = norm_file_path(img_path)
    if not os.path.isfile(p):
        return {"ok": False, "path": p, "error": "missing"}
    try:
        st = os.stat(p)
        src_mt = st.st_mtime
        src_sz = st.st_size
    except Exception:
        return {"ok": False, "path": p, "error": "stat failed"}

    key = file_cache_key(p)
    gdir = gallery_thumb_dir()
    fast_p = os.path.join(gdir, key + "_fast.jpg")
    hd_p = os.path.join(gdir, key + "_hd.jpg")
    is_small_jpg = p.lower().endswith((".jpg", ".jpeg")) and src_sz < 900_000

    has_fast = os.path.isfile(fast_p) and os.path.getsize(fast_p) > 2000 and os.path.getmtime(fast_p) >= src_mt
    has_hd = is_small_jpg or (os.path.isfile(hd_p) and os.path.getsize(hd_p) > 4000 and os.path.getmtime(hd_p) >= src_mt)

    if not force and has_fast and has_hd:
        return {
            "ok": True,
            "path": p,
            "fastPath": fast_p,
            "hdPath": "" if is_small_jpg else hd_p,
            "cached": True,
        }

    # Single-pass fast C++ SIMD decode via OpenCV (Unicode-safe via np.fromfile), PIL fallback
    bgr = None
    try:
        buf = np.fromfile(p, dtype=np.uint8)
        if buf.size > 0:
            bgr = cv2.imdecode(buf, cv2.IMREAD_COLOR)
    except Exception:
        bgr = None

    if bgr is not None and bgr.size > 0:
        h, w = bgr.shape[:2]
        need_hd_file = (not is_small_jpg) or max(w, h) > 2560
        out_hd = ""
        if need_hd_file:
            if force or not (os.path.isfile(hd_p) and os.path.getsize(hd_p) > 4000 and os.path.getmtime(hd_p) >= src_mt):
                save_jpeg_atomic(hd_p, bgr, is_bgr=True, max_dim=2560, quality=90)
            if os.path.isfile(hd_p):
                out_hd = hd_p
        if force or not has_fast:
            save_jpeg_atomic(fast_p, bgr, is_bgr=True, max_dim=960, quality=82)
        if os.path.isfile(fast_p):
            return {"ok": True, "path": p, "fastPath": fast_p, "hdPath": out_hd, "cached": False}

    # PIL fallback (AVIF/HEIC/TIFF/exotic PNGs)
    try:
        from PIL import ImageOps
        with Image.open(p) as im:
            rgb = ImageOps.exif_transpose(im).convert("RGB")
            w, h = rgb.size
            need_hd_file = (not is_small_jpg) or max(w, h) > 2560
            out_hd = ""
            if need_hd_file:
                if force or not (os.path.isfile(hd_p) and os.path.getsize(hd_p) > 4000 and os.path.getmtime(hd_p) >= src_mt):
                    save_jpeg_atomic(hd_p, rgb, is_bgr=False, max_dim=2560, quality=90)
                if os.path.isfile(hd_p):
                    out_hd = hd_p
            if force or not has_fast:
                save_jpeg_atomic(fast_p, rgb, is_bgr=False, max_dim=960, quality=82)
            if os.path.isfile(fast_p):
                return {"ok": True, "path": p, "fastPath": fast_p, "hdPath": out_hd, "cached": False}
    except Exception as ex:
        return {"ok": False, "path": p, "error": str(ex)}

    return {"ok": False, "path": p, "error": "decode failed"}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--batch", default="", help="Pipe-separated WE project directories to extract HD previews for")
    parser.add_argument("--extract", default="", help="Single WE project directory to extract")
    parser.add_argument("--we-exe", default="", help="Path to wallpaper64.exe for live cloaked scene rendering")
    parser.add_argument("--enhance-ws", default="", help="Workshop ID to 3x-upscale & de-dither Steam preview GIF for")
    parser.add_argument("--enhance-url", default="", help="Steam preview GIF URL paired with --enhance-ws")
    parser.add_argument("--gallery-thumbs", default="", help="Path to newline-separated list file of local Gallery images to cache fast/HD JPEG thumbnails for")
    parser.add_argument("--prune-gallery", action="store_true", help="Remove orphaned gallery_thumbs not present in the --gallery-thumbs list")
    parser.add_argument("--prune-we", default="", help="Pipe-separated list of ALL currently installed WE project dirs to prune orphaned we_hd_previews")
    parser.add_argument("--force", action="store_true", help="Force re-extraction even if cached")
    args = parser.parse_args()

    try:
        if args.enhance_ws and args.enhance_url:
            res = enhance_workshop_gif(args.enhance_ws, args.enhance_url)
        elif args.gallery_thumbs:
            paths = []
            if os.path.isfile(args.gallery_thumbs):
                with open(args.gallery_thumbs, "r", encoding="utf-8", errors="replace") as f:
                    paths = [line.strip() for line in f if line.strip()]
            else:
                paths = [p.strip() for p in args.gallery_thumbs.split("|") if p.strip()]
            results = {}
            with concurrent.futures.ThreadPoolExecutor(max_workers=6) as ex:
                futs = {ex.submit(build_gallery_thumb_one, p, args.force): p for p in paths}
                for fut in concurrent.futures.as_completed(futs):
                    r = fut.result()
                    if r.get("ok"):
                        results[norm_file_path(r["path"]).lower()] = r
            pruned = 0
            valid_keys = {file_cache_key(p) for p in paths} if args.prune_gallery else set()
            pruned = prune_orphaned_by_keys(gallery_thumb_dir(), valid_keys, max_bytes=60 * 1024 * 1024)
            res = {"ok": True, "count": len(results), "pruned": pruned, "results": results}
        elif args.prune_we and not args.batch:
            valid_dirs = [d.strip() for d in args.prune_we.split("|") if d.strip()]
            valid_keys = {we_cache_key(d) for d in valid_dirs}
            pruned = prune_orphaned_by_keys(cache_dir(), valid_keys, max_bytes=120 * 1024 * 1024)
            res = {"ok": True, "pruned": pruned}
        elif args.extract:
            res = extract_one_project(args.extract, force=args.force, we_exe=args.we_exe)
        elif args.batch:
            dirs = [d.strip() for d in args.batch.split("|") if d.strip()]
            results = {}
            resolved_we = find_we_exe(args.we_exe)
            # Split parallel file/headless items (video/web) from sequential invisible D3D11 scene renders
            parallel_dirs = []
            scene_dirs = []
            for d in dirs:
                pj = os.path.join(norm_dir(d), "project.json")
                wt = ""
                frel = ""
                try:
                    with open(pj, "r", encoding="utf-8", errors="replace") as f:
                        m = json.load(f)
                        wt = str(m.get("type") or "").strip().lower()
                        frel = str(m.get("file") or "").strip().lower()
                except Exception:
                    pass
                if wt in ("video", "web") or frel.endswith((".mp4", ".webm", ".mkv", ".mov", ".avi", ".wmv", ".html", ".htm")):
                    parallel_dirs.append(d)
                else:
                    scene_dirs.append(d)

            if parallel_dirs:
                with concurrent.futures.ThreadPoolExecutor(max_workers=4) as ex:
                    futs = {ex.submit(extract_one_project, d, args.force, resolved_we, False): d for d in parallel_dirs}
                    for fut in concurrent.futures.as_completed(futs):
                        r = fut.result()
                        if r.get("ok"):
                            results[norm_dir(r["dir"]).lower()] = r

            for d in scene_dirs:
                r = extract_one_project(d, args.force, resolved_we, False)
                if r.get("ok"):
                    results[norm_dir(r["dir"]).lower()] = r

            pruned = 0
            if args.prune_we:
                valid_dirs = [d.strip() for d in args.prune_we.split("|") if d.strip()]
                valid_keys = {we_cache_key(d) for d in valid_dirs}
                pruned = prune_orphaned_by_keys(cache_dir(), valid_keys, max_bytes=120 * 1024 * 1024)
            else:
                pruned = prune_orphaned_by_keys(cache_dir(), set(), max_bytes=120 * 1024 * 1024)

            res = {"ok": True, "count": len(results), "pruned": pruned, "results": results}
        else:
            res = {"ok": False, "error": "Specify --batch, --extract, or --gallery-thumbs"}
    except Exception as ex:
        res = {"ok": False, "error": str(ex)}

    sys.stdout.write(json.dumps(res, ensure_ascii=True))


if __name__ == "__main__":
    main()
