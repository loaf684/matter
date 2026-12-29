r"""
we-hd-preview.py — HD still + seamless animated WebP preview cache & gallery thumbnail builder.

Installed Wallpaper Engine items combine:
  - `<key>_ext.jpg`   : crisp 1920px HD still for instant first paint, Matugen palettes, and RMBG transitions
  - `<key>_anim.webp` : seamless crossfade-looped 1280x720@12fps HD animated WebP so ALL visible tiles (including
                        unfocused radial wedges / grid cards) animate crisply at 720p HD with smooth RAM/CPU,
                        while the focused tile seamlessly upgrades to full native 60-120fps `LiveHost`.
  - `<key>_anim.none` : marker for truly static wallpapers or presets with missing Workshop dependencies.
  - `--prune-we`      : prune orphaned/corrupt WE cache files within a bounded byte budget.
  - `--enhance-ws`    : 3x Lanczos upscale & de-dither for remote Steam Workshop preview GIFs (`ws_hd_cache/`).
  - `--gallery-thumbs`: fast/HD JPEG caches for local static Gallery images (`gallery_thumbs/`).
"""

import argparse
import concurrent.futures
import ctypes
import hashlib
import io
import json
import os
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


def _unique_tmp(path: str, suffix: str = "tmp") -> str:
    return f"{path}.{os.getpid()}.{threading.get_ident()}.{suffix}"


def _cleanup_tmp(tmp: str) -> None:
    if tmp and os.path.exists(tmp):
        try:
            os.remove(tmp)
        except Exception:
            pass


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


def prune_orphaned_by_keys(d: str, valid_keys: set, max_bytes: int = 360 * 1024 * 1024, validate_we: bool = False) -> int:
    """Remove orphaned/corrupt cache files and enforce bounded byte ceiling."""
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
            low = fn.lower()
            if validate_we and low.endswith("_meta.json"):
                try:
                    os.remove(fp)
                    removed += 1
                    continue
                except Exception:
                    pass
            if validate_we and low.endswith("_ext.jpg") and not is_valid_still_jpg(fp):
                try:
                    os.remove(fp)
                    removed += 1
                    continue
                except Exception:
                    pass
            if validate_we and low.endswith("_anim.webp") and not is_valid_anim_webp(fp):
                try:
                    os.remove(fp)
                    removed += 1
                    continue
                except Exception:
                    pass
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
            prio = 0 if (low.endswith("_hd.jpg") or low.endswith("_anim.webp")) else 1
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


def enhance_workshop_gif(ws_id: str, url: str, target_dim: int = 768, max_frames: int = 22) -> dict:
    """
    Enhance a remote Steam Workshop 256x256 preview GIF in real time (~0.4s):
      1. Edge-preserving bilateral filter at native res (clears 256-color GIF dithering noise)
      2. Lanczos4 3x upscale to 768px
      3. Subtle unsharp mask (restores crisp linework clarity without halos)
    Cached in bounded LRU `ws_hd_cache/` (max 40 items). Only used for uninstalled Workshop browsing.
    """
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


def decode_tex(raw: bytes):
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

        if is_vid:
            tmp_mp4 = None
            try:
                fd, tmp_mp4 = tempfile.mkstemp(suffix=".mp4")
                with os.fdopen(fd, "wb") as f:
                    f.write(payload)
                bgr = extract_video_hd_still(tmp_mp4)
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


# ── Fast Video Still Frame Extractor (NO _anim.webp baking!) ────────────────

def extract_video_hd_still(video_path: str):
    """Grab one crisp, bright mid-clip frame from MP4/WebM/MKV for unfocused cards (~40ms)."""
    if not video_path or not os.path.isfile(video_path):
        return None
    cap = cv2.VideoCapture(video_path)
    if not cap.isOpened():
        return None
    try:
        total = int(cap.get(cv2.CAP_PROP_FRAME_COUNT) or 0)
        probes = [int(total * r) for r in (0.15, 0.35, 0.55)] if total > 20 else [0]
        best_bgr = None
        best_score = -1.0
        for pf in probes:
            if pf > 0:
                cap.set(cv2.CAP_PROP_POS_FRAMES, pf)
            ok, frame = cap.read()
            if ok and frame is not None and frame.size > 0:
                sc = float(frame.mean()) * 0.4 + float(frame.std()) * 1.2
                if sc > best_score:
                    best_score = sc
                    best_bgr = frame.copy()
                if sc >= 55.0:
                    break
        return best_bgr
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


def extract_scene_image(project_dir: str):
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
                im = decode_tex(raw)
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
            im = decode_tex(read_pkg_entry(pkg_path, data_start, off, sz))
            if im is not None and max(im.width, im.height) >= 640 and im.width * im.height >= 300_000:
                return im.convert("RGB")

    return extract_folder_image_asset(project_dir)


def is_valid_still_jpg(path: str) -> bool:
    """Reject corrupt, pure-black (PrintWindow bug), or smooth blank-gradient loading frames."""
    try:
        if not os.path.isfile(path) or os.path.getsize(path) < 5000:
            return False
        buf = np.fromfile(path, dtype=np.uint8)
        if buf.size == 0:
            return False
        bgr = cv2.imdecode(buf, cv2.IMREAD_COLOR)
        if bgr is None or bgr.size == 0:
            return False
        h, w = bgr.shape[:2]
        if min(w, h) < 160:
            return False
        # Downscale probe for fast consistent Laplacian + luminance stats (~2ms)
        probe = cv2.resize(bgr, (320, 180), interpolation=cv2.INTER_AREA)
        gray = cv2.cvtColor(probe, cv2.COLOR_BGR2GRAY)
        mean_v = float(gray.mean())
        std_v = float(gray.std())
        if mean_v < 4.5 and std_v < 3.5:
            return False
        lap_v = float(cv2.Laplacian(gray, cv2.CV_64F).var())
        if std_v < 18.0 and lap_v < 18.0:
            return False
        return True
    except Exception:
        return False


ANIM_OUT_W = 1280
ANIM_OUT_H = 720
ANIM_TARGET_FPS = 12.0
ANIM_FRAME_COUNT = 28
ANIM_BLEND_FRAMES = 5
ANIM_WEBP_QUALITY = 82
ANIM_WEBP_METHOD = 2


def is_valid_anim_webp(path: str) -> bool:
    """Verify animated WebP is intact, HD (>=720p class), multi-frame, and non-blank."""
    try:
        if not os.path.isfile(path) or os.path.getsize(path) < 12000:
            return False
        with Image.open(path) as im:
            if int(getattr(im, "n_frames", 1)) < 2:
                return False
            w, h = im.size
            # Reject legacy blurry 640x360 WebPs so they auto-upgrade to crisp 1280x720 HD
            if max(w, h) < 960 or min(w, h) < 360 or (w * h) < 500_000:
                return False
            im.seek(0)
            rgb = np.asarray(im.convert("RGB"), dtype=np.uint8)
            if float(rgb.mean()) < 4.0 and float(rgb.std()) < 3.0:
                return False
        return True
    except Exception:
        return False


def has_missing_dependency(project_dir: str, meta: dict) -> bool:
    """Detect Workshop preset items whose referenced parent dependency is not installed."""
    frel = str(meta.get("file") or "").strip()
    dep = str(meta.get("dependency") or "").strip()
    if frel or not dep:
        return False
    parent = os.path.dirname(norm_dir(project_dir))
    dep_pj = os.path.join(parent, dep, "project.json")
    return not os.path.isfile(dep_pj)


def _write_anim_none_marker(path: str) -> None:
    tmp = _unique_tmp(path)
    try:
        with open(tmp, "wb") as f:
            f.write(b"0")
        os.replace(tmp, path)
    finally:
        _cleanup_tmp(tmp)


def _save_seamless_anim_webp(
    out_path: str,
    rgb_frames: list,
    target_fps: float = ANIM_TARGET_FPS,
    n_out: int = ANIM_FRAME_COUNT,
    k_blend: int = ANIM_BLEND_FRAMES,
    quality: int = ANIM_WEBP_QUALITY,
    method: int = ANIM_WEBP_METHOD,
) -> bool:
    """Crossfade tail frames onto head frames for a seamless infinite loop, then save atomically as WebP."""
    if not rgb_frames or len(rgb_frames) < 2:
        return False
    total = len(rgb_frames)
    if total >= n_out + k_blend:
        k = k_blend
        count = n_out
    elif total >= 12:
        k = min(k_blend, max(2, total // 5))
        count = total - k
    else:
        k = 0
        count = total

    pil_frames = []
    if k > 0:
        for i in range(k):
            alpha = (i + 1.0) / float(k + 1.0)
            mix = cv2.addWeighted(rgb_frames[i], alpha, rgb_frames[count + i], 1.0 - alpha, 0.0)
            pil_frames.append(Image.fromarray(mix, mode="RGB"))
        for i in range(k, count):
            pil_frames.append(Image.fromarray(rgb_frames[i], mode="RGB"))
    else:
        pil_frames = [Image.fromarray(fr, mode="RGB") for fr in rgb_frames[:count]]

    if len(pil_frames) < 2:
        return False
    dur_ms = max(55, min(115, int(round(1000.0 / max(8.0, float(target_fps))))))
    tmp = _unique_tmp(out_path)
    try:
        pil_frames[0].save(
            tmp,
            format="WEBP",
            save_all=True,
            append_images=pil_frames[1:],
            duration=dur_ms,
            loop=0,
            quality=quality,
            method=method,
        )
        os.replace(tmp, out_path)
    finally:
        _cleanup_tmp(tmp)
    return is_valid_anim_webp(out_path)


def _scale_anim_dims(w: int, h: int, max_w: int = ANIM_OUT_W, max_h: int = ANIM_OUT_H):
    if w <= 0 or h <= 0:
        return (ANIM_OUT_W, ANIM_OUT_H)
    sc = min(float(max_w) / float(w), float(max_h) / float(h), 1.0)
    nw = max(160, int(round(w * sc)) & ~1)
    nh = max(120, int(round(h * sc)) & ~1)
    return (nw, nh)


def extract_video_anim_webp(video_path: str, anim_path: str, ext_path: str = "", need_still: bool = False):
    """Build a seamless 28-frame 1280x720@12fps HD animated WebP directly from a video file (zero WE window)."""
    if not video_path or not os.path.isfile(video_path):
        return False, False
    cap = cv2.VideoCapture(video_path)
    if not cap.isOpened():
        return False, False
    still_saved = False
    try:
        raw_fps = float(cap.get(cv2.CAP_PROP_FPS) or 30.0)
        if raw_fps < 8.0 or raw_fps > 240.0:
            raw_fps = 30.0
        total = int(cap.get(cv2.CAP_PROP_FRAME_COUNT) or 0)
        target_fps = ANIM_TARGET_FPS
        n_out = ANIM_FRAME_COUNT
        k_blend = ANIM_BLEND_FRAMES
        need = n_out + k_blend
        stride = max(1, int(round(raw_fps / target_fps)))
        actual_fps = raw_fps / float(stride)
        start_frame = int(total * 0.12) if total > need * stride + 30 else 0
        if start_frame > 0:
            cap.set(cv2.CAP_PROP_POS_FRAMES, start_frame)

        rgb_frames = []
        best_still = None
        best_still_score = -1.0
        idx = 0
        max_steps = need * stride + 20
        while len(rgb_frames) < need and idx < max_steps:
            if not cap.grab():
                if start_frame > 0 and len(rgb_frames) < 12:
                    start_frame = 0
                    cap.set(cv2.CAP_PROP_POS_FRAMES, 0)
                    continue
                break
            if idx % stride == 0:
                ok, bgr = cap.retrieve()
                if ok and bgr is not None and bgr.size > 0:
                    h, w = bgr.shape[:2]
                    if need_still and len(rgb_frames) < 12:
                        sc = float(bgr.mean()) * 0.4 + float(bgr.std()) * 1.2
                        if sc > best_still_score:
                            best_still_score = sc
                            best_still = bgr.copy()
                    tw, th = _scale_anim_dims(w, h, ANIM_OUT_W, ANIM_OUT_H)
                    small = cv2.resize(bgr, (tw, th), interpolation=cv2.INTER_AREA) if (w != tw or h != th) else bgr
                    rgb_frames.append(cv2.cvtColor(small, cv2.COLOR_BGR2RGB))
            idx += 1

        if need_still and ext_path and best_still is not None and max(best_still.shape[0], best_still.shape[1]) >= 480:
            dims = save_jpeg_atomic(ext_path, best_still, is_bgr=True, max_dim=1920, quality=92)
            still_saved = bool(dims and is_valid_still_jpg(ext_path))

        if len(rgb_frames) < 2:
            return False, still_saved
        ok_anim = _save_seamless_anim_webp(
            anim_path,
            rgb_frames,
            target_fps=min(15.0, max(10.0, actual_fps)),
            n_out=n_out,
            k_blend=k_blend,
            quality=ANIM_WEBP_QUALITY,
            method=ANIM_WEBP_METHOD,
        )
        return ok_anim, still_saved
    finally:
        cap.release()


def _resolve_we_exe(we_exe_hint: str = "") -> str:
    if we_exe_hint and os.path.isfile(we_exe_hint):
        return we_exe_hint
    for cand in (
        r"C:\Program Files (x86)\Steam\steamapps\common\wallpaper_engine\wallpaper64.exe",
        r"C:\Program Files (x86)\Steam\steamapps\common\wallpaper_engine\wallpaper32.exe",
        r"C:\Program Files\Steam\steamapps\common\wallpaper_engine\wallpaper64.exe",
    ):
        if os.path.isfile(cand):
            return cand
    return ""


def _frame_interior_stats(bgr: np.ndarray):
    h, w = bgr.shape[:2]
    if h < 16 or w < 16:
        return (0.0, 0.0, 0.0)
    y0, y1 = max(0, int(h * 0.1)), max(1, int(h * 0.9))
    x0, x1 = max(0, int(w * 0.1)), max(1, int(w * 0.9))
    roi = bgr[y0:y1, x0:x1]
    gray = cv2.cvtColor(roi, cv2.COLOR_BGR2GRAY).astype(np.float32)
    mean_l = float(gray.mean())
    std_l = float(gray.std())
    dx = np.abs(gray[:, 1:] - gray[:, :-1]).mean() if gray.shape[1] > 1 else 0.0
    dy = np.abs(gray[1:, :] - gray[:-1, :]).mean() if gray.shape[0] > 1 else 0.0
    edge_l = float(0.5 * (dx + dy))
    return (mean_l, std_l, edge_l)


def run_native_anim_batch(project_dirs: list, we_exe: str = "", force: bool = False) -> dict:
    """
    Capture seamless 1280x720@12fps HD animated WebP previews (plus 1920x1080 HD stills) for Scene/Web
    wallpapers using ONE invisible offscreen WE window (`MatterAnimCap` at -32000,-32000, alpha=0).
    Serializes WE -control IPC via `Local\\MatterWeControlMutex` and aborts if WE is unresponsive.
    """
    clean_dirs = [norm_dir(d) for d in (project_dirs or []) if d and os.path.isfile(os.path.join(norm_dir(d), "project.json"))]
    if not clean_dirs:
        return {}
    exe = _resolve_we_exe(we_exe)
    if not exe:
        return {}

    user32 = ctypes.windll.user32
    gdi32 = ctypes.windll.gdi32
    try:
        user32.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))
    except Exception:
        pass

    user32.FindWindowW.argtypes = [ctypes.c_wchar_p, ctypes.c_wchar_p]
    user32.FindWindowW.restype = ctypes.c_void_p
    user32.IsWindow.argtypes = [ctypes.c_void_p]
    user32.IsWindow.restype = ctypes.c_int
    user32.IsHungAppWindow.argtypes = [ctypes.c_void_p]
    user32.IsHungAppWindow.restype = ctypes.c_int
    user32.SendMessageTimeoutW.argtypes = [
        ctypes.c_void_p, ctypes.c_uint, ctypes.c_size_t, ctypes.c_size_t,
        ctypes.c_uint, ctypes.c_uint, ctypes.POINTER(ctypes.c_size_t),
    ]
    user32.SendMessageTimeoutW.restype = ctypes.c_size_t

    def is_hwnd_responsive(hw, timeout_ms: int = 450) -> bool:
        if not hw or not user32.IsWindow(hw):
            return False
        try:
            if user32.IsHungAppWindow(hw):
                return False
            res = ctypes.c_size_t(0)
            ok = user32.SendMessageTimeoutW(hw, 0, 0, 0, 0x0003, int(timeout_ms), ctypes.byref(res))
            return bool(ok)
        except Exception:
            return False

    tray_hw = user32.FindWindowW("WPETrayWindow", None)
    if not is_hwnd_responsive(tray_hw, 500):
        return {}

    class RECT(ctypes.Structure):
        _fields_ = [("l", ctypes.c_long), ("t", ctypes.c_long), ("r", ctypes.c_long), ("b", ctypes.c_long)]

    class BIH(ctypes.Structure):
        _fields_ = [
            ("biSize", ctypes.c_uint32), ("biWidth", ctypes.c_int32), ("biHeight", ctypes.c_int32),
            ("biPlanes", ctypes.c_uint16), ("biBitCount", ctypes.c_uint16), ("biCompression", ctypes.c_uint32),
            ("biSizeImage", ctypes.c_uint32), ("biXPelsPerMeter", ctypes.c_int32), ("biYPelsPerMeter", ctypes.c_int32),
            ("biClrUsed", ctypes.c_uint32), ("biClrImportant", ctypes.c_uint32),
        ]

    GWL_STYLE = -16
    GWL_EXSTYLE = -20
    WS_BORDER_MASK = 0x00CF0000
    WS_POPUP = 0x80000000
    WS_CLIPSIBLINGS = 0x04000000
    WS_CLIPCHILDREN = 0x02000000
    WS_EX_APPWINDOW = 0x00040000
    WS_EX_TOOLWINDOW = 0x00000080
    WS_EX_NOACTIVATE = 0x08000000
    WS_EX_TRANSPARENT = 0x00000020
    WS_EX_LAYERED = 0x00080000
    SWP_NOZORDER = 0x0004
    SWP_NOACTIVATE = 0x0010
    SWP_FRAMECHANGED = 0x0020
    SWP_ASYNCWINDOWPOS = 0x4000
    PW_CLIENTONLY_FULL = 3
    WIN_NAME = "MatterAnimCap"
    # Render at 1920x1080 so Web/CEF overlays & Scene stills are true 1080p Full HD,
    # and supersample down via INTER_AREA to 1280x720 for razor-sharp 720p HD animated WebPs.
    RENDER_W, RENDER_H = 1920, 1080
    OUT_W, OUT_H = ANIM_OUT_W, ANIM_OUT_H

    def cloak_hwnd(hwnd, strip_borders: bool = False, resize_wh=None):
        if not hwnd or not is_hwnd_responsive(hwnd, 350):
            return
        changed = False
        if strip_borders:
            st = user32.GetWindowLongW(hwnd, GWL_STYLE) & 0xFFFFFFFF
            if (st & WS_BORDER_MASK) != 0:
                nst = (st & ~WS_BORDER_MASK) | WS_POPUP | WS_CLIPSIBLINGS | WS_CLIPCHILDREN
                if nst != st:
                    user32.SetWindowLongW(hwnd, GWL_STYLE, ctypes.c_int32(nst).value)
                    changed = True
        ex = user32.GetWindowLongW(hwnd, GWL_EXSTYLE) & 0xFFFFFFFF
        nex = (ex & ~WS_EX_APPWINDOW) | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TRANSPARENT | WS_EX_LAYERED
        if nex != ex:
            user32.SetWindowLongW(hwnd, GWL_EXSTYLE, ctypes.c_int32(nex).value)
            changed = True
        user32.SetLayeredWindowAttributes(hwnd, 0, 0, 2)
        if resize_wh is not None:
            rw, rh = resize_wh
            flags = SWP_NOACTIVATE | SWP_NOZORDER | (SWP_FRAMECHANGED if changed else 0)
            user32.SetWindowPos(hwnd, 0, -32000, -32000, int(rw), int(rh), flags)

    def grab_client_bgr(hwnd):
        if not hwnd or not is_hwnd_responsive(hwnd, 350):
            return None
        rc = RECT()
        if not user32.GetClientRect(hwnd, ctypes.byref(rc)):
            return None
        w, h = rc.r - rc.l, rc.b - rc.t
        if w < 32 or h < 32 or w > 4096 or h > 4096:
            return None
        hdc = user32.GetDC(0)
        if not hdc:
            return None
        mdc = gdi32.CreateCompatibleDC(hdc)
        bmp = gdi32.CreateCompatibleBitmap(hdc, w, h)
        old = gdi32.SelectObject(mdc, bmp)
        try:
            ok = user32.PrintWindow(hwnd, mdc, PW_CLIENTONLY_FULL)
            if not ok:
                ok = user32.PrintWindow(hwnd, mdc, 2)
            if not ok:
                return None
            bmi = BIH(biSize=40, biWidth=w, biHeight=-h, biPlanes=1, biBitCount=32, biCompression=0)
            buf = ctypes.create_string_buffer(w * h * 4)
            if gdi32.GetDIBits(mdc, bmp, 0, h, buf, ctypes.byref(bmi), 0) == 0:
                return None
            return np.frombuffer(buf, dtype=np.uint8).reshape(h, w, 4)[:, :, :3].copy()
        finally:
            gdi32.SelectObject(mdc, old)
            gdi32.DeleteObject(bmp)
            gdi32.DeleteDC(mdc)
            user32.ReleaseDC(0, hdc)

    # Serialize native WE offscreen capture across processes so two batches never fight over MatterAnimCap
    kernel32 = ctypes.windll.kernel32
    kernel32.CreateMutexW.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_wchar_p]
    kernel32.CreateMutexW.restype = ctypes.c_void_p
    kernel32.WaitForSingleObject.argtypes = [ctypes.c_void_p, ctypes.c_uint32]
    kernel32.WaitForSingleObject.restype = ctypes.c_uint32
    kernel32.ReleaseMutex.argtypes = [ctypes.c_void_p]
    kernel32.ReleaseMutex.restype = ctypes.c_int
    kernel32.CloseHandle.argtypes = [ctypes.c_void_p]
    kernel32.CloseHandle.restype = ctypes.c_int

    mutex = kernel32.CreateMutexW(None, False, "Local\\MatterWeAnimCapMutex")
    locked = False
    if mutex:
        wait_rc = kernel32.WaitForSingleObject(mutex, 120000)
        locked = wait_rc in (0, 0x80)
        if not locked:
            kernel32.CloseHandle(mutex)
            return {}

    def run_we_ctl_serialized(cmd_args: list, wait_exit: bool = False, timeout_s: float = 4.0) -> bool:
        ctl_m = kernel32.CreateMutexW(None, False, "Local\\MatterWeControlMutex")
        ctl_locked = False
        try:
            if ctl_m:
                rc = kernel32.WaitForSingleObject(ctl_m, 4000)
                ctl_locked = rc in (0, 0x80)
                if not ctl_locked:
                    return False
            if not is_hwnd_responsive(user32.FindWindowW("WPETrayWindow", None), 450):
                return False
            if wait_exit:
                subprocess.run(
                    cmd_args,
                    timeout=timeout_s,
                    creationflags=creationflags,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                )
            else:
                subprocess.Popen(
                    cmd_args,
                    creationflags=creationflags,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                )
            time.sleep(0.12)
            return True
        except Exception:
            return False
        finally:
            if ctl_m:
                if ctl_locked:
                    try:
                        kernel32.ReleaseMutex(ctl_m)
                    except Exception:
                        pass
                try:
                    kernel32.CloseHandle(ctl_m)
                except Exception:
                    pass

    cdir = cache_dir()
    creationflags = getattr(subprocess, "CREATE_NO_WINDOW", 0)
    prev_fg = user32.GetForegroundWindow()
    results = {}
    opened_any = False
    prev_thumb = None

    try:
        for pdir in clean_dirs:
            if not is_hwnd_responsive(user32.FindWindowW("WPETrayWindow", None), 450):
                break
            pj = os.path.join(pdir, "project.json")
            try:
                with open(pj, "r", encoding="utf-8", errors="replace") as f:
                    meta = json.load(f)
            except Exception:
                meta = {}

            key = we_cache_key(pdir)
            ext_path = os.path.join(cdir, key + "_ext.jpg")
            anim_path = os.path.join(cdir, key + "_anim.webp")
            none_path = os.path.join(cdir, key + "_anim.none")

            if has_missing_dependency(pdir, meta):
                _write_anim_none_marker(none_path)
                if is_valid_still_jpg(ext_path):
                    results[pdir.lower()] = {"ok": True, "dir": pdir, "path": ext_path, "animPath": "", "quality": "still", "cached": True}
                continue

            wt = str(meta.get("type") or "").strip().lower()
            fr = str(meta.get("file") or "").strip().lower()
            is_web = wt in ("web", "application") or fr.endswith((".html", ".htm"))
            need_still = force or not is_valid_still_jpg(ext_path)
            if not need_still and os.path.isfile(ext_path):
                try:
                    with Image.open(ext_path) as sim:
                        if max(sim.size) < 1600:
                            need_still = True
                except Exception:
                    need_still = True

            existing = user32.FindWindowW(None, WIN_NAME)
            reusing = bool(existing and user32.IsWindow(existing))
            # Close existing window cleanly before Web/CEF items so CEF never leaks the previous wallpaper's pixels
            if reusing and is_web:
                run_we_ctl_serialized([exe, "-control", "closeWallpaper", "-playInWindow", WIN_NAME], wait_exit=True, timeout_s=4.0)
                t_cl = time.perf_counter()
                while time.perf_counter() - t_cl < 1.5:
                    if not user32.FindWindowW(None, WIN_NAME):
                        break
                    time.sleep(0.04)
                time.sleep(0.25)
                existing = user32.FindWindowW(None, WIN_NAME)
                reusing = bool(existing and user32.IsWindow(existing))

            prev_thumb = None
            if reusing:
                prev_fr = grab_client_bgr(existing)
                if prev_fr is not None:
                    prev_thumb = cv2.resize(prev_fr, (64, 36), interpolation=cv2.INTER_AREA).astype(np.float32)
                cloak_hwnd(existing, strip_borders=False)
                time.sleep(0.22)

            if not run_we_ctl_serialized(
                [
                    exe, "-control", "openWallpaper", "-file", pj,
                    "-playInWindow", WIN_NAME,
                    "-x", "-32000", "-y", "-32000",
                    "-width", str(RENDER_W), "-height", str(RENDER_H),
                    "-borderless", "-activate", "0",
                ],
                wait_exit=False,
            ):
                break
            opened_any = True

            hwnd = 0
            t0 = time.perf_counter()
            while time.perf_counter() - t0 < 4.5:
                hwnd = user32.FindWindowW(None, WIN_NAME)
                if hwnd and user32.IsWindow(hwnd):
                    cloak_hwnd(hwnd, strip_borders=False)
                    if prev_fg and user32.GetForegroundWindow() == hwnd:
                        user32.SetForegroundWindow(prev_fg)
                    break
                time.sleep(0.02)
            if not hwnd or not user32.IsWindow(hwnd):
                continue

            min_wait = 1.1 if is_web else 0.25
            max_wait = 9.5 if is_web else 4.0
            req_std = 24.0 if is_web else 10.0
            req_mean = 12.0 if is_web else 5.0
            req_edge = 5.0 if is_web else 2.5
            saw_swap = not reusing
            ready = False

            while time.perf_counter() - t0 < max_wait:
                if prev_fg and user32.GetForegroundWindow() == hwnd:
                    user32.SetForegroundWindow(prev_fg)
                elapsed = time.perf_counter() - t0
                if elapsed >= min_wait:
                    fr = grab_client_bgr(hwnd)
                    if fr is not None:
                        m_l, s_l, e_l = _frame_interior_stats(fr)
                        if not saw_swap:
                            looks_blank = s_l < 2.5 and m_l < 5.0
                            looks_changed = False
                            if prev_thumb is not None:
                                cur_thumb = cv2.resize(fr, (64, 36), interpolation=cv2.INTER_AREA).astype(np.float32)
                                looks_changed = float(np.mean(np.abs(cur_thumb - prev_thumb))) > 16.0
                            if looks_blank or looks_changed or elapsed >= 2.2:
                                saw_swap = True
                        if saw_swap and s_l >= req_std and m_l >= req_mean and e_l >= req_edge:
                            ready = True
                            break
                time.sleep(0.11)

            if not ready:
                fr = grab_client_bgr(hwnd)
                if fr is not None:
                    m_l, s_l, _ = _frame_interior_stats(fr)
                    if saw_swap and (s_l >= 6.0 or m_l >= 8.0):
                        ready = True
            if not ready:
                continue

            # Extra settle so CEF/Live2D intro animations & loading spinners finish cleanly
            time.sleep(1.1 if is_web else 0.16)
            # Enforce exact borderless 1920x1080 client size before recording
            cloak_hwnd(hwnd, strip_borders=True, resize_wh=(RENDER_W, RENDER_H))
            time.sleep(0.16)

            # Capture 33 frames at 12fps (~2.75s) and supersample 1920x1080 -> 1280x720 seamless HD WebP loop (2.33s)
            target_fps = ANIM_TARGET_FPS
            n_out = ANIM_FRAME_COUNT
            k_blend = ANIM_BLEND_FRAMES
            need = n_out + k_blend
            step_s = 1.0 / target_fps
            rgb_frames = []
            best_bgr = None
            t_rec = time.perf_counter()
            for fi in range(need):
                target_t = t_rec + fi * step_s
                rem = target_t - time.perf_counter()
                if rem > 0.002:
                    time.sleep(rem)
                fr = grab_client_bgr(hwnd)
                if fr is None:
                    continue
                if best_bgr is None:
                    best_bgr = fr
                small = cv2.resize(fr, (OUT_W, OUT_H), interpolation=cv2.INTER_AREA)
                rgb_frames.append(cv2.cvtColor(small, cv2.COLOR_BGR2RGB))

            # If crisp HD still was missing, save directly from the already-1920x1080 frame!
            if need_still and best_bgr is not None:
                m_l, s_l, e_l = _frame_interior_stats(best_bgr)
                if s_l >= 14.0 and m_l >= 6.0 and e_l >= 3.0:
                    save_jpeg_atomic(ext_path, best_bgr, is_bgr=True, max_dim=1920, quality=92)

            anim_saved = ""
            if len(rgb_frames) >= 12:
                f0 = rgb_frames[0].astype(np.float32)
                span_diffs = []
                max_px = 0.0
                for j in range(6, len(rgb_frames), 3):
                    d = np.abs(rgb_frames[j].astype(np.float32) - f0)
                    span_diffs.append(float(d.mean()))
                    mp = float(d.max())
                    if mp > max_px:
                        max_px = mp
                best_span = max(span_diffs) if span_diffs else 0.0
                if max_px >= 5.0 or best_span >= 0.004:
                    if _save_seamless_anim_webp(
                        anim_path,
                        rgb_frames,
                        target_fps=target_fps,
                        n_out=n_out,
                        k_blend=k_blend,
                        quality=ANIM_WEBP_QUALITY,
                        method=ANIM_WEBP_METHOD,
                    ):
                        anim_saved = anim_path
                        if os.path.isfile(none_path):
                            try:
                                os.remove(none_path)
                            except Exception:
                                pass
                else:
                    _write_anim_none_marker(none_path)

            still_ok = ext_path if is_valid_still_jpg(ext_path) else ""
            if still_ok or anim_saved:
                results[pdir.lower()] = {
                    "ok": True,
                    "dir": pdir,
                    "path": still_ok,
                    "animPath": anim_saved,
                    "quality": "anim" if anim_saved else "still",
                    "cached": False,
                }
    finally:
        if opened_any:
            for _attempt in range(2):
                time.sleep(0.22)
                run_we_ctl_serialized([exe, "-control", "closeWallpaper", "-playInWindow", WIN_NAME], wait_exit=True, timeout_s=4.5)
                t_end = time.perf_counter()
                while time.perf_counter() - t_end < 1.2:
                    if not user32.FindWindowW(None, WIN_NAME):
                        break
                    time.sleep(0.05)
                if not user32.FindWindowW(None, WIN_NAME):
                    break
        if prev_fg and user32.IsWindow(prev_fg):
            try:
                cur_fg = user32.GetForegroundWindow()
                if cur_fg == 0:
                    user32.SetForegroundWindow(prev_fg)
            except Exception:
                pass
        if mutex:
            if locked:
                try:
                    kernel32.ReleaseMutex(mutex)
                except Exception:
                    pass
            try:
                kernel32.CloseHandle(mutex)
            except Exception:
                pass

    return results


def _default_bridge_exe() -> str:
    local = os.environ.get("LOCALAPPDATA") or os.path.expanduser("~")
    cand = os.path.join(local, "YASB", "data", "Wallpapers", "we-steam-bridge.exe")
    return cand if os.path.isfile(cand) else ""


def run_native_snap_batch(project_dirs: list, we_exe: str = "", bridge_path: str = "") -> dict:
    """
    Capture 100%-real native WE still frames invisibly offscreen (`we-steam-bridge.exe snap-we`)
    for Web/Live2D or complex Scene wallpapers that have no static composite on disk.
    """
    clean_dirs = [norm_dir(d) for d in (project_dirs or []) if d and os.path.isfile(os.path.join(norm_dir(d), "project.json"))]
    if not clean_dirs:
        return {}
    bridge = bridge_path if (bridge_path and os.path.isfile(bridge_path)) else _default_bridge_exe()
    if not bridge:
        return {}
    cmd = [bridge]
    if we_exe and os.path.isfile(we_exe):
        cmd.extend(["--we-exe", we_exe])
    cmd.extend(["--snap-dir", cache_dir(), "snap-we", "|".join(clean_dirs)])
    try:
        creationflags = getattr(subprocess, "CREATE_NO_WINDOW", 0)
        p = subprocess.run(
            cmd,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=max(35, 12 * len(clean_dirs)),
            creationflags=creationflags,
        )
        raw = (p.stdout or "").strip()
        if not raw:
            return {}
        data = json.loads(raw)
        res_map = data.get("results") if isinstance(data, dict) else None
        if not isinstance(res_map, dict):
            return {}
        out = {}
        for k, v in res_map.items():
            if not isinstance(v, dict) or not v.get("ok"):
                continue
            sp = str(v.get("path") or "")
            if sp and is_valid_still_jpg(sp):
                out[str(k).lower()] = {
                    "ok": True,
                    "dir": str(k),
                    "path": sp,
                    "width": int(v.get("width") or 0),
                    "height": int(v.get("height") or 0),
                    "quality": "still",
                    "cached": False,
                }
        return out
    except Exception:
        return {}


def extract_folder_image_asset(project_dir: str):
    """Find a genuine static wallpaper/background image on disk, strictly skipping Live2D/Spine sprite sheets."""
    best_im = None
    best_score = -1.0
    skip_tokens = (
        "mask", "noise", "lut", "icon", "logo", "sprite", "normal",
        "texture", "live2d", "spine", "atlas", "model", "moc",
        "particle", "arrow", "cursor", "button", "font", "interaction",
    )
    pow2_sizes = {512, 1024, 2048, 4096, 8192}
    for root, _dirs, files in os.walk(project_dir):
        rel_root = os.path.relpath(root, project_dir).lower().replace("\\", "/")
        if rel_root != "." and any(k in rel_root for k in ("texture", "live2d", "spine", "model", "atlas", "sprite", "parts")):
            continue
        for fn in files:
            low = fn.lower()
            if not low.endswith((".png", ".jpg", ".jpeg", ".webp")):
                continue
            if low.startswith("preview."):
                continue
            if any(k in low for k in skip_tokens):
                continue
            fp = os.path.join(root, fn)
            try:
                if os.path.getsize(fp) < 35000:
                    continue
                with Image.open(fp) as im:
                    w, h = im.size
                    if max(w, h) < 640 or w * h < 300_000:
                        continue
                    is_explicit_bg = any(k in low for k in ("background", "wallpaper", "wall", "bg", "scene", "cover"))
                    # Reject square power-of-2 texture atlases unless explicitly named as a background
                    if w == h and w in pow2_sizes and not is_explicit_bg:
                        continue
                    # Reject sprite sheets / cutouts with transparent backgrounds
                    if im.mode in ("RGBA", "LA") or (im.mode == "P" and "transparency" in im.info):
                        rgba = im.convert("RGBA")
                        small_a = np.asarray(rgba.resize((128, 128), Image.Resampling.BILINEAR))[:, :, 3]
                        if float((small_a < 235).mean()) > 0.08:
                            continue
                    bonus = 1.6 if is_explicit_bg else 1.0
                    score = float(w * h) * bonus
                    if score > best_score:
                        best_score = score
                        best_im = im.convert("RGB")
            except Exception:
                continue
    return best_im


def extract_one_project(project_dir: str, force: bool = False, allow_native_snap: bool = False, we_exe: str = "", bridge_path: str = "") -> dict:
    """
    Build both crisp HD still (`<key>_ext.jpg`) AND seamless animated preview (`<key>_anim.webp`):
      - Missing-dependency preset -> keep still image + `_anim.none` marker (zero WE launch)
      - Video -> direct OpenCV HD still + 36-frame seamless 640x360@15fps animated WebP
      - Scene / Web -> native offscreen WE capture (`MatterAnimCap`) for 100% shader & Live2D parity
    """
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
    none_path = os.path.join(cdir, key + "_anim.none")

    legacy_meta = os.path.join(cdir, key + "_meta.json")
    if os.path.isfile(legacy_meta):
        try:
            os.remove(legacy_meta)
        except Exception:
            pass

    pmt = payload_mtime(pdir, meta)

    has_still = False
    if os.path.isfile(ext_path):
        if not force and os.path.getmtime(ext_path) >= pmt and is_valid_still_jpg(ext_path):
            has_still = True
        elif not is_valid_still_jpg(ext_path):
            try:
                os.remove(ext_path)
            except Exception:
                pass

    has_anim = False
    if os.path.isfile(anim_path):
        if not force and os.path.getmtime(anim_path) >= pmt and is_valid_anim_webp(anim_path):
            has_anim = True
        elif not is_valid_anim_webp(anim_path):
            try:
                os.remove(anim_path)
            except Exception:
                pass

    has_none = (not force) and os.path.isfile(none_path) and os.path.getmtime(none_path) >= pmt

    if has_still and (has_anim or has_none):
        return {
            "ok": True,
            "dir": pdir,
            "path": ext_path,
            "animPath": anim_path if has_anim else "",
            "quality": "anim" if has_anim else "still",
            "cached": True,
        }

    # Missing-dependency presets cannot render in WE; ensure static still & mark non-animatable immediately
    if has_missing_dependency(pdir, meta):
        if not has_still:
            im = extract_folder_image_asset(pdir)
            if im is None:
                prev_rel = str(meta.get("preview") or "preview.jpg").strip()
                prev_p = os.path.join(pdir, prev_rel.replace("/", "\\"))
                if os.path.isfile(prev_p):
                    try:
                        with Image.open(prev_p) as pim:
                            im = pim.convert("RGB")
                    except Exception:
                        im = None
            if im is not None:
                dims = save_jpeg_atomic(ext_path, im, is_bgr=False, max_dim=1920, quality=92)
                has_still = bool(dims and is_valid_still_jpg(ext_path))
        _write_anim_none_marker(none_path)
        return {
            "ok": has_still,
            "dir": pdir,
            "path": ext_path if has_still else "",
            "animPath": "",
            "quality": "still",
            "cached": False,
        }

    wtype = str(meta.get("type") or "").strip().lower()
    frel = str(meta.get("file") or "").strip()
    is_video = wtype == "video" or frel.lower().endswith((".mp4", ".webm", ".mkv", ".mov", ".avi", ".wmv"))
    is_web = wtype == "web" or frel.lower().endswith((".html", ".htm"))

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
        ok_anim, still_saved = extract_video_anim_webp(vid_path, anim_path, ext_path=ext_path, need_still=(not has_still))
        if still_saved:
            has_still = True
        if not has_still:
            bgr = extract_video_hd_still(vid_path)
            if bgr is not None and max(bgr.shape[0], bgr.shape[1]) >= 480:
                dims = save_jpeg_atomic(ext_path, bgr, is_bgr=True, max_dim=1920, quality=92)
                has_still = bool(dims and is_valid_still_jpg(ext_path))
        if ok_anim:
            has_anim = True
            if os.path.isfile(none_path):
                try:
                    os.remove(none_path)
                except Exception:
                    pass
        if has_still or has_anim:
            return {
                "ok": True,
                "dir": pdir,
                "path": ext_path if has_still else "",
                "animPath": anim_path if has_anim else "",
                "quality": "anim" if has_anim else "still",
                "cached": False,
            }

    if allow_native_snap:
        captured = run_native_anim_batch([pdir], we_exe=we_exe, force=force)
        hit = captured.get(pdir.lower())
        if hit and hit.get("ok"):
            return hit
        if not has_still:
            snapped = run_native_snap_batch([pdir], we_exe=we_exe, bridge_path=bridge_path)
            shit = snapped.get(pdir.lower())
            if shit and shit.get("ok"):
                return shit
            if not is_web and not is_video:
                im = extract_scene_image(pdir) or extract_folder_image_asset(pdir)
                if im is not None and max(im.width, im.height) >= 640 and im.width * im.height >= 300_000:
                    dims = save_jpeg_atomic(ext_path, im, is_bgr=False, max_dim=1920, quality=92)
                    if dims and is_valid_still_jpg(ext_path):
                        return {"ok": True, "dir": pdir, "path": ext_path, "animPath": "", "width": dims[0], "height": dims[1], "quality": "still", "cached": False}

    return {
        "ok": False,
        "dir": pdir,
        "path": ext_path if has_still else "",
        "needsNativeSnap": True,
        "isWeb": is_web,
        "isVideo": is_video,
        "error": "Needs native WE capture",
    }


def build_gallery_thumb_one(img_path: str, force: bool = False) -> dict:
    """
    Build ultra-fast libjpeg-turbo friendly preview caches for local Gallery images:
      - <key>_fast.jpg : 960px quality=82 (~65KB, ~1.5ms Qt decode for peripheral slots)
      - <key>_hd.jpg   : 2560px quality=90 (~350KB, ~6ms Qt decode for focused 1440p hero)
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
    parser.add_argument("--batch", default="", help="Pipe-separated WE project directories to extract static unfocused stills for")
    parser.add_argument("--extract", default="", help="Single WE project directory to extract static unfocused still for")
    parser.add_argument("--we-exe", default="", help="Wallpaper Engine executable path for native offscreen web/scene still snap")
    parser.add_argument("--bridge", default="", help="Path to we-steam-bridge.exe")
    parser.add_argument("--enhance-ws", default="", help="Workshop ID to 3x-upscale & de-dither Steam preview GIF for")
    parser.add_argument("--enhance-url", default="", help="Steam preview GIF URL paired with --enhance-ws")
    parser.add_argument("--gallery-thumbs", default="", help="Path to newline-separated list file of local Gallery images to cache fast/HD JPEG thumbnails for")
    parser.add_argument("--prune-gallery", action="store_true", help="Remove orphaned gallery_thumbs not present in the --gallery-thumbs list")
    parser.add_argument("--prune-we", default="", help="Pipe-separated list of ALL currently installed WE project dirs to prune orphaned we_hd_previews")
    parser.add_argument("--max-native", type=int, default=0, help="Max Scene/Web native WE captures per batch run (0 = unlimited)")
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
            valid_keys = {file_cache_key(p) for p in paths} if args.prune_gallery else set()
            pruned = prune_orphaned_by_keys(gallery_thumb_dir(), valid_keys, max_bytes=60 * 1024 * 1024)
            res = {"ok": True, "count": len(results), "pruned": pruned, "results": results}
        elif args.prune_we and not args.batch:
            valid_dirs = [d.strip() for d in args.prune_we.split("|") if d.strip()]
            valid_keys = {we_cache_key(d) for d in valid_dirs}
            pruned = prune_orphaned_by_keys(cache_dir(), valid_keys, max_bytes=360 * 1024 * 1024, validate_we=True)
            res = {"ok": True, "pruned": pruned}
        elif args.extract:
            res = extract_one_project(args.extract, force=args.force, allow_native_snap=True, we_exe=args.we_exe, bridge_path=args.bridge)
        elif args.batch:
            dirs = [d.strip() for d in args.batch.split("|") if d.strip()]
            results = {}
            need_native = []
            dir_order = {norm_dir(d).lower(): idx for idx, d in enumerate(dirs)}
            with concurrent.futures.ThreadPoolExecutor(max_workers=4) as ex:
                futs = {ex.submit(extract_one_project, d, args.force, False, args.we_exe, args.bridge): d for d in dirs}
                for fut in concurrent.futures.as_completed(futs):
                    r = fut.result()
                    if r.get("ok"):
                        results[norm_dir(r["dir"]).lower()] = r
                    elif r.get("needsNativeSnap") and r.get("dir"):
                        need_native.append(r["dir"])
            need_native.sort(key=lambda d: dir_order.get(norm_dir(d).lower(), 999999))
            has_more = False
            remaining = 0
            if need_native:
                if args.max_native > 0 and len(need_native) > args.max_native:
                    batch_native = need_native[:args.max_native]
                    has_more = True
                    remaining = len(need_native) - len(batch_native)
                else:
                    batch_native = need_native
                captured = run_native_anim_batch(batch_native, we_exe=args.we_exe, force=args.force)
                for k, v in captured.items():
                    results[k] = v
                # Fallback to static scene.pkg extraction for any non-web item missing its still if WE wasn't running
                for d in batch_native:
                    dk = norm_dir(d).lower()
                    if dk in results:
                        continue
                    ep = os.path.join(cache_dir(), we_cache_key(d) + "_ext.jpg")
                    if is_valid_still_jpg(ep):
                        continue
                    pj = os.path.join(norm_dir(d), "project.json")
                    try:
                        meta = json.load(open(pj, "r", encoding="utf-8", errors="replace"))
                    except Exception:
                        meta = {}
                    wt = str(meta.get("type") or "").strip().lower()
                    fr = str(meta.get("file") or "").strip().lower()
                    if wt == "web" or fr.endswith((".html", ".htm")):
                        continue
                    im = extract_scene_image(norm_dir(d)) or extract_folder_image_asset(norm_dir(d))
                    if im is not None and max(im.width, im.height) >= 640 and im.width * im.height >= 300_000:
                        dims = save_jpeg_atomic(ep, im, is_bgr=False, max_dim=1920, quality=92)
                        if dims and is_valid_still_jpg(ep):
                            results[dk] = {"ok": True, "dir": norm_dir(d), "path": ep, "animPath": "", "width": dims[0], "height": dims[1], "quality": "still", "cached": False}
            valid_keys = {we_cache_key(d.strip()) for d in args.prune_we.split("|") if d.strip()} if args.prune_we else set()
            pruned = prune_orphaned_by_keys(cache_dir(), valid_keys, max_bytes=360 * 1024 * 1024, validate_we=True)
            res = {"ok": True, "count": len(results), "pruned": pruned, "hasMore": has_more, "remaining": remaining, "results": results}
        else:
            res = {"ok": False, "error": "Specify --batch, --extract, --prune-we, --enhance-ws, or --gallery-thumbs"}
    except Exception as ex:
        res = {"ok": False, "error": str(ex)}

    sys.stdout.write(json.dumps(res, ensure_ascii=True))


if __name__ == "__main__":
    main()
