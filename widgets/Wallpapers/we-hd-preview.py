r"""
we-hd-preview.py — HD still + seamless animated WebP preview cache & gallery thumbnail builder.

Installed Wallpaper Engine items combine:
  - `<key>_ext.jpg`   : crisp 1920px HD still for instant first paint, Matugen palettes, and RMBG transitions
  - `<key>_anim.webp` : seamless crossfade-looped 1280x720@12fps HD animated WebP so ALL visible tiles (including
                        unfocused radial wedges / grid cards) animate crisply at 720p HD with smooth RAM/CPU,
                        while the focused tile seamlessly upgrades to full native 60-120fps `LiveHost`.
  - `<key>_anim.none` : marker for truly static wallpapers or presets with missing Workshop dependencies.
  - `--prune-we`      : prune orphaned/corrupt WE cache files within a bounded byte budget.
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
import numpy as np
import cv2
from PIL import Image
try:
    import winreg
except Exception:
    winreg = None


_VIDEO_EXTS = (".mp4", ".webm", ".mkv", ".mov", ".avi", ".wmv")


def _is_video_meta(meta: dict) -> bool:
    wt = str(meta.get("type") or "").strip().lower()
    fr = str(meta.get("file") or "").strip().lower()
    return wt == "video" or fr.endswith(_VIDEO_EXTS)


def _is_video_project_dir(project_dir: str) -> bool:
    if not project_dir:
        return False
    pj = os.path.join(project_dir, "project.json")
    if not os.path.isfile(pj):
        return False
    try:
        with open(pj, "r", encoding="utf-8", errors="replace") as f:
            meta = json.load(f)
        return _is_video_meta(meta)
    except Exception:
        return False


def _is_web_meta(meta: dict) -> bool:
    wt = str(meta.get("type") or "").strip().lower()
    fr = str(meta.get("file") or "").strip().lower()
    return wt in ("web", "application") or fr.endswith((".html", ".htm"))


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


def _resolve_native_picker_exe(hint: str = "") -> str:
    if hint and os.path.isfile(hint):
        return hint
    local = os.environ.get("LOCALAPPDATA") or os.path.expanduser("~")
    cand = os.path.join(local, "YASB", "data", "Wallpapers", "matter-picker.exe")
    if os.path.isfile(cand):
        return cand
    return ""


def is_valid_clip_mp4(path: str) -> bool:
    if not path or not os.path.isfile(path):
        return False
    try:
        if os.path.getsize(path) < 16384:
            return False
        with open(path, "rb") as f:
            hdr = f.read(16)
        return len(hdr) >= 12 and hdr[4:8] == b"ftyp"
    except Exception:
        return False


def _sample_clip_probes160(clip_path: str) -> list:
    """Sample 3 representative 160x90 float32 RGB probes from an authoritative WGC _clip.mp4."""
    out = []
    if not is_valid_clip_mp4(clip_path):
        return out
    cap = cv2.VideoCapture(clip_path)
    if not cap.isOpened():
        return out
    try:
        total = int(cap.get(cv2.CAP_PROP_FRAME_COUNT) or 0)
        indices = [int(total * r) for r in (0.18, 0.50, 0.80)] if total >= 15 else [0]
        seen = set()
        for idx in indices:
            idx = max(0, min(max(0, total - 1), idx)) if total > 0 else 0
            if idx in seen:
                continue
            seen.add(idx)
            if idx > 0:
                cap.set(cv2.CAP_PROP_POS_FRAMES, idx)
            ok, bgr = cap.read()
            if ok and bgr is not None and bgr.size > 0:
                sm = cv2.resize(bgr, (160, 90), interpolation=cv2.INTER_AREA)
                out.append(cv2.cvtColor(sm, cv2.COLOR_BGR2RGB).astype(np.float32))
    finally:
        cap.release()
    return out


def is_still_stale_vs_clip(ext_path: str, clip_path: str) -> bool:
    """Return True if _ext.jpg is older than the authoritative WGC _clip.mp4 or visually diverges from it."""
    if not is_valid_clip_mp4(clip_path):
        return False
    if not ext_path or not os.path.isfile(ext_path):
        return True
    try:
        if os.path.getmtime(ext_path) + 2.0 < os.path.getmtime(clip_path):
            return True
        clip_probes = _sample_clip_probes160(clip_path)
        if not clip_probes:
            return False
        buf = np.fromfile(ext_path, dtype=np.uint8)
        bgr = cv2.imdecode(buf, cv2.IMREAD_COLOR) if buf.size > 0 else None
        if bgr is None or bgr.size == 0:
            return True
        ep = cv2.cvtColor(cv2.resize(bgr, (160, 90), interpolation=cv2.INTER_AREA), cv2.COLOR_BGR2RGB).astype(np.float32)
        min_mad = min(float(np.mean(np.abs(ep - cp))) for cp in clip_probes)
        return min_mad > 20.0
    except Exception:
        return True


def is_anim_stale_vs_clip(anim_path: str, clip_path: str) -> bool:
    """Return True if _anim.webp is older than the authoritative WGC _clip.mp4 or visually diverges from it."""
    if not is_valid_clip_mp4(clip_path):
        return False
    if not anim_path or not os.path.isfile(anim_path):
        return True
    try:
        if os.path.getmtime(anim_path) + 2.0 < os.path.getmtime(clip_path):
            return True
        clip_probes = _sample_clip_probes160(clip_path)
        if not clip_probes:
            return False
        with Image.open(anim_path) as im:
            nf = int(getattr(im, "n_frames", 1))
            if nf < 2:
                return True
            im.seek(min(nf - 1, max(0, nf // 2)))
            ap = np.asarray(im.convert("RGB").resize((160, 90), Image.Resampling.BILINEAR), dtype=np.float32)
        min_mad = min(float(np.mean(np.abs(ap - cp))) for cp in clip_probes)
        return min_mad > 20.0
    except Exception:
        return True


def prune_orphaned_by_keys(
    d: str,
    valid_keys: set,
    max_bytes: int = 360 * 1024 * 1024,
    validate_we: bool = False,
    valid_dir_by_key: dict = None,
    pruned_valid_dirs: list = None,
) -> int:
    """Remove orphaned/corrupt/poisoned cache files and enforce bounded byte ceiling."""
    removed = 0
    try:
        if not os.path.isdir(d):
            return 0
        now = time.time()
        entries = []
        total_bytes = 0
        # Validate _ext.jpg BEFORE _anim.webp so sibling _anim.webp is still on disk for still-glitch checks
        names = sorted(
            os.listdir(d),
            key=lambda n: (
                0 if n.lower().endswith("_ext.jpg") else (1 if n.lower().endswith("_anim.webp") else 2),
                n.lower(),
            ),
        )
        for fn in names:
            fp = os.path.join(d, fn)
            if not os.path.isfile(fp):
                continue
            low = fn.lower()
            if low.endswith(".tmp"):
                try:
                    if (now - os.path.getmtime(fp)) > 30.0:
                        os.remove(fp)
                        removed += 1
                except OSError:
                    pass
                continue
            if validate_we and low.endswith("_meta.json"):
                try:
                    os.remove(fp)
                    removed += 1
                    continue
                except OSError:
                    pass
            if validate_we and low.endswith("_ext.jpg"):
                prefix_k = fn.split("_", 1)[0].lower()
                sib_anim = os.path.join(d, prefix_k + "_anim.webp")
                sib_clip = os.path.join(d, prefix_k + "_clip.mp4")
                vdir = valid_dir_by_key.get(prefix_k, "") if valid_dir_by_key else ""
                is_vid = _is_video_project_dir(vdir) if vdir else False
                is_native = bool(vdir) and (not is_vid)
                has_sib_clip = is_valid_clip_mp4(sib_clip)
                has_sib_anim = os.path.isfile(sib_anim)
                if is_native and has_sib_clip and is_still_stale_vs_clip(fp, sib_clip):
                    try:
                        bgr_fix = extract_video_hd_still(sib_clip)
                        if bgr_fix is not None:
                            save_jpeg_atomic(fp, bgr_fix, is_bgr=True, max_dim=1920, quality=92)
                    except OSError:
                        pass
                bad_still = (
                    (not is_valid_still_jpg(fp))
                    or is_still_poisoned(fp, sib_anim if has_sib_anim else "", is_video=is_vid)
                    or (is_native and not has_sib_clip and has_sib_anim and is_native_still_glitched(fp, sib_anim))
                )
                if bad_still:
                    try:
                        os.remove(fp)
                        removed += 1
                        if vdir and pruned_valid_dirs is not None and vdir not in pruned_valid_dirs:
                            pruned_valid_dirs.append(vdir)
                        continue
                    except OSError:
                        pass
            if validate_we and low.endswith("_anim.webp"):
                prefix_k = fn.split("_", 1)[0].lower()
                sib_clip = os.path.join(d, prefix_k + "_clip.mp4")
                sib_ext = os.path.join(d, prefix_k + "_ext.jpg")
                vdir = valid_dir_by_key.get(prefix_k, "") if valid_dir_by_key else ""
                is_native = bool(vdir) and (not _is_video_project_dir(vdir))
                has_sib_clip = is_valid_clip_mp4(sib_clip)
                if is_native and has_sib_clip and is_anim_stale_vs_clip(fp, sib_clip):
                    try:
                        extract_video_anim_webp(sib_clip, fp, ext_path=sib_ext, need_still=is_still_stale_vs_clip(sib_ext, sib_clip))
                    except OSError:
                        pass
                bad_anim = (not is_valid_anim_webp(fp)) or (is_native and not has_sib_clip and is_native_anim_glitched(fp))
                if bad_anim:
                    try:
                        os.remove(fp)
                        removed += 1
                        if vdir and pruned_valid_dirs is not None and vdir not in pruned_valid_dirs:
                            pruned_valid_dirs.append(vdir)
                        continue
                    except OSError:
                        pass
            if validate_we and low.endswith("_clip.mp4"):
                prefix_k = fn.split("_", 1)[0].lower()
                vdir = valid_dir_by_key.get(prefix_k, "") if valid_dir_by_key else ""
                if not is_valid_clip_mp4(fp):
                    try:
                        os.remove(fp)
                        removed += 1
                        if vdir and pruned_valid_dirs is not None and vdir not in pruned_valid_dirs:
                            pruned_valid_dirs.append(vdir)
                        continue
                    except OSError:
                        pass
            prefix = fn.split("_", 1)[0].lower()
            if valid_keys and prefix not in valid_keys:
                try:
                    os.remove(fp)
                    removed += 1
                    continue
                except OSError:
                    pass
            try:
                sz = os.path.getsize(fp)
                mt = os.path.getmtime(fp)
            except OSError:
                continue
            total_bytes += sz
            prio = 0 if (low.endswith("_hd.jpg") or low.endswith("_anim.webp") or low.endswith("_clip.mp4")) else 1
            entries.append((prio, mt, sz, fp))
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


# ── Fast Video Still Frame Extractor ────────────────────────────────────────

def _video_anim_window(cap):
    raw_fps = float(cap.get(cv2.CAP_PROP_FPS) or 30.0)
    if raw_fps < 8.0 or raw_fps > 240.0:
        raw_fps = 30.0
    total = int(cap.get(cv2.CAP_PROP_FRAME_COUNT) or 0)
    need = ANIM_FRAME_COUNT + ANIM_BLEND_FRAMES
    stride = max(1, int(round(raw_fps / ANIM_TARGET_FPS)))
    start_frame = int(total * 0.12) if total > need * stride + 30 else 0
    return raw_fps, total, need, stride, start_frame


def extract_video_hd_still(video_path: str):
    """Grab one crisp, bright frame from MP4/WebM/MKV aligned to the unblended _anim.webp window (~40ms)."""
    if not video_path or not os.path.isfile(video_path):
        return None
    cap = cv2.VideoCapture(video_path)
    if not cap.isOpened():
        return None
    try:
        _raw_fps, total, _need, stride, start_frame = _video_anim_window(cap)
        if total > 0:
            probes = [min(total - 1, start_frame + off * stride) for off in (5, 8, 11, 14)]
            probes = list(dict.fromkeys(p for p in probes if p >= 0))
        else:
            probes = [0]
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
        if best_score < 20.0 and total > 20:
            for pf in [int(total * r) for r in (0.15, 0.35, 0.55)]:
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
                skipped_puppet = False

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
                        skipped_puppet = True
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

                # Never emit a half-assembled scene when rigged puppet layers (characters/hair) were skipped
                if drawn_any and not skipped_puppet:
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
            # Reject legacy blurry 640x360 WebPs (230k px) while allowing HD portrait (720x1280),
            # square (720x720), ultrawide (1280x360), and native 480p-portrait (480x854) videos.
            if max(w, h) < 700 or min(w, h) < 280 or (w * h) < 300_000:
                return False
            im.seek(0)
            rgb = np.asarray(im.convert("RGB"), dtype=np.uint8)
            if float(rgb.mean()) < 4.0 and float(rgb.std()) < 3.0:
                return False
        return True
    except Exception:
        return False


_STATIC_FP_LOCK = threading.Lock()
_STATIC_FP_LOADED = False
_STATIC_FP_CACHE = None


def _sample_grid24x14_rgb(arr: np.ndarray, fit_mode: str = "", sw: int = 0, sh: int = 0, bg_rgb=(0, 0, 0)):
    """Sample interior 10%..90% 24x14 RGB fingerprint matching we-steam-bridge.cs."""
    if arr is None or arr.ndim < 3:
        return None
    ih, iw = arr.shape[:2]
    if iw < 8 or ih < 8:
        return None
    rows, cols = 14, 24
    vs = 0.10 + 0.80 * ((np.arange(rows, dtype=np.float64) + 0.5) / float(rows))
    us = 0.10 + 0.80 * ((np.arange(cols, dtype=np.float64) + 0.5) / float(cols))
    if not fit_mode or sw <= 0 or sh <= 0 or fit_mode == "stretch":
        ys = np.clip((vs * ih).astype(np.intp), 0, ih - 1)
        xs = np.clip((us * iw).astype(np.intp), 0, iw - 1)
        return arr[ys[:, None], xs[None, :], :3].astype(np.float32)

    if fit_mode in ("fill", "span"):
        src_asp = float(iw) / float(ih)
        dst_asp = float(sw) / float(sh)
        crop_x, crop_y, crop_w, crop_h = 0.0, 0.0, float(iw), float(ih)
        if src_asp > dst_asp:
            crop_w = float(ih) * dst_asp
            crop_x = (float(iw) - crop_w) * 0.5
        else:
            crop_h = float(iw) / dst_asp
            crop_y = (float(ih) - crop_h) / 3.0
        ys = np.clip((crop_y + vs * crop_h).astype(np.intp), 0, ih - 1)
        xs = np.clip((crop_x + us * crop_w).astype(np.intp), 0, iw - 1)
        return arr[ys[:, None], xs[None, :], :3].astype(np.float32)

    out = np.empty((rows, cols, 3), dtype=np.float32)
    out[:, :, 0] = bg_rgb[0]
    out[:, :, 1] = bg_rgb[1]
    out[:, :, 2] = bg_rgb[2]
    fit_x = fit_y = 0.0
    fit_w, fit_h = float(sw), float(sh)
    if fit_mode == "fit":
        sc = min(float(sw) / float(iw), float(sh) / float(ih))
        fit_w = iw * sc
        fit_h = ih * sc
        fit_x = (sw - fit_w) * 0.5
        fit_y = (sh - fit_h) * 0.5
    ox = (sw - iw) * 0.5
    oy = (sh - ih) * 0.5
    for r in range(rows):
        sy = vs[r] * sh
        for c in range(cols):
            sx = us[c] * sw
            px = py = -1
            if fit_mode == "fit":
                if fit_x <= sx < fit_x + fit_w and fit_y <= sy < fit_y + fit_h:
                    px = int(((sx - fit_x) / max(1.0, fit_w)) * iw)
                    py = int(((sy - fit_y) / max(1.0, fit_h)) * ih)
            elif fit_mode == "center":
                if ox <= sx < ox + iw and oy <= sy < oy + ih:
                    px = int(sx - ox)
                    py = int(sy - oy)
            elif fit_mode == "tile":
                px = int(sx) % iw
                py = int(sy) % ih
            if px >= 0 and py >= 0:
                px = max(0, min(iw - 1, px))
                py = max(0, min(ih - 1, py))
                out[r, c] = arr[py, px, :3]
    return out


def _grid_mad(a, b) -> float:
    if a is None or b is None or a.shape != b.shape:
        return -1.0
    return float(np.mean(np.abs(a - b)))


def get_windows_static_wallpaper_fp():
    """Return cached 24x14 RGB fingerprint of the user's Windows static desktop wallpaper."""
    global _STATIC_FP_LOADED, _STATIC_FP_CACHE
    if _STATIC_FP_LOADED:
        return _STATIC_FP_CACHE
    with _STATIC_FP_LOCK:
        if _STATIC_FP_LOADED:
            return _STATIC_FP_CACHE
        fp = None
        try:
            sw, sh = 1920, 1080
            try:
                user32 = ctypes.windll.user32
                try:
                    user32.SetProcessDpiAwarenessContext.argtypes = [ctypes.c_void_p]
                    user32.SetProcessDpiAwarenessContext.restype = ctypes.c_int
                    user32.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))
                except Exception:
                    pass
                user32.GetSystemMetrics.argtypes = [ctypes.c_int]
                user32.GetSystemMetrics.restype = ctypes.c_int
                mw = int(user32.GetSystemMetrics(0))
                mh = int(user32.GetSystemMetrics(1))
                if mw > 0 and mh > 0:
                    sw, sh = mw, mh
            except Exception:
                pass

            fit_mode = "fill"
            reg_wall = ""
            bg_rgb = (0, 0, 0)
            if winreg is not None:
                try:
                    with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Control Panel\Desktop") as k:
                        try:
                            tile = str(winreg.QueryValueEx(k, "TileWallpaper")[0]).strip()
                        except OSError:
                            tile = "0"
                        try:
                            style = str(winreg.QueryValueEx(k, "WallpaperStyle")[0]).strip()
                        except OSError:
                            style = "10"
                        try:
                            reg_wall = str(winreg.QueryValueEx(k, "WallPaper")[0]).strip()
                        except OSError:
                            reg_wall = ""
                        if tile == "1":
                            fit_mode = "tile"
                        elif style == "0":
                            fit_mode = "center"
                        elif style == "2":
                            fit_mode = "stretch"
                        elif style == "6":
                            fit_mode = "fit"
                        elif style == "22":
                            fit_mode = "span"
                        else:
                            fit_mode = "fill"
                except Exception:
                    pass
                try:
                    with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Control Panel\Colors") as k:
                        bg = str(winreg.QueryValueEx(k, "Background")[0]).strip().split()
                        if len(bg) >= 3:
                            bg_rgb = tuple(max(0, min(255, int(bg[i]))) for i in range(3))
                except Exception:
                    pass

            appdata = os.environ.get("APPDATA") or ""
            trans = os.path.join(appdata, r"Microsoft\Windows\Themes\TranscodedWallpaper") if appdata else ""
            for cand in (trans, reg_wall):
                if not cand or not os.path.isfile(cand):
                    continue
                try:
                    with Image.open(cand) as im:
                        arr = np.asarray(im.convert("RGB"), dtype=np.uint8)
                    fp = _sample_grid24x14_rgb(arr, fit_mode=fit_mode, sw=sw, sh=sh, bg_rgb=bg_rgb)
                    if fp is not None:
                        break
                except Exception:
                    continue
        except Exception:
            fp = None
        _STATIC_FP_CACHE = fp
        _STATIC_FP_LOADED = True
        return _STATIC_FP_CACHE


def sample_image_grid24x14(path: str):
    try:
        buf = np.fromfile(path, dtype=np.uint8)
        if buf.size == 0:
            return None
        bgr = cv2.imdecode(buf, cv2.IMREAD_COLOR)
        if bgr is None or bgr.size == 0:
            return None
        rgb = cv2.cvtColor(bgr, cv2.COLOR_BGR2RGB)
        return _sample_grid24x14_rgb(rgb)
    except Exception:
        return None


def sample_anim_webp_grids(anim_path: str, indices=(5, 7, 9, 11, 13, 15, 0, 2)) -> list:
    out = []
    if not anim_path or not os.path.isfile(anim_path):
        return out
    try:
        with Image.open(anim_path) as im:
            n_frames = int(getattr(im, "n_frames", 1))
            if n_frames < 2:
                return out
            seen = set()
            for idx in indices:
                if idx < 0 or idx >= n_frames or idx in seen:
                    continue
                seen.add(idx)
                im.seek(idx)
                arr = np.asarray(im.convert("RGB"), dtype=np.uint8)
                g = _sample_grid24x14_rgb(arr)
                if g is not None:
                    out.append(g)
    except Exception:
        return out
    return out


def is_still_poisoned(ext_path: str, anim_path: str = "", is_video: bool = False) -> bool:
    """Detect _ext.jpg stills poisoned by Windows' static desktop wallpaper (current or prior)."""
    ext_fp = sample_image_grid24x14(ext_path)
    if ext_fp is None:
        return True
    has_anim_file = bool(anim_path and os.path.isfile(anim_path))
    static_fp = get_windows_static_wallpaper_fp()
    if static_fp is not None:
        mad_static = _grid_mad(ext_fp, static_fp)
        if 0.0 <= mad_static < 8.5:
            if has_anim_file:
                agrids = sample_anim_webp_grids(anim_path, (5, 0, 10))
                if agrids:
                    min_anim_static = min(_grid_mad(g, static_fp) for g in agrids)
                    if min_anim_static >= 15.0:
                        return True
                    if min_anim_static < 12.0:
                        return False
            elif is_video:
                return True
    if is_video and has_anim_file:
        agrids = sample_anim_webp_grids(anim_path, (5, 7, 9, 11, 13, 15, 0, 2))
        if agrids:
            min_mad = min(_grid_mad(ext_fp, g) for g in agrids)
            if min_mad > 48.0:
                return True
    return False


def _probe160_stats(rgb_160x90: np.ndarray):
    """Return (std, edge) for a 160x90 float32 RGB probe (~0.05ms)."""
    gray = 0.299 * rgb_160x90[:, :, 0] + 0.587 * rgb_160x90[:, :, 1] + 0.114 * rgb_160x90[:, :, 2]
    std_v = float(gray.std())
    dx = float(np.abs(gray[:, 1:] - gray[:, :-1]).mean())
    dy = float(np.abs(gray[1:, :] - gray[:-1, :]).mean())
    return std_v, 0.5 * (dx + dy)


def _probe160_block_stats(rgb_160x90: np.ndarray):
    """Split 160x90 float32 RGB probe into a 4x4 grid (16 cells of 40x22) -> (blocks_rgb, b_std, b_edge)."""
    sub = rgb_160x90[:88, :, :]
    gray = 0.299 * sub[:, :, 0] + 0.587 * sub[:, :, 1] + 0.114 * sub[:, :, 2]
    blocks_rgb = sub.reshape(4, 22, 4, 40, 3).transpose(0, 2, 1, 3, 4).reshape(16, 22, 40, 3)
    blocks_g = gray.reshape(4, 22, 4, 40).transpose(0, 2, 1, 3).reshape(16, 22, 40)
    b_std = blocks_g.std(axis=(1, 2))
    dx = np.abs(blocks_g[:, :, 1:] - blocks_g[:, :, :-1]).mean(axis=(1, 2))
    dy = np.abs(blocks_g[:, 1:, :] - blocks_g[:, :-1, :]).mean(axis=(1, 2))
    b_edge = 0.5 * (dx + dy)
    return blocks_rgb, b_std, b_edge


def _count_collapsed_blocks(b_rgb, b_std, b_edge, ref_b_rgb, ref_b_std, ref_b_edge) -> int:
    """Count 4x4 grid tiles whose local edge/contrast collapsed against clean reference tiles."""
    b_dmed = np.mean(np.abs(b_rgb - ref_b_rgb), axis=(1, 2, 3))
    edge_drop = (ref_b_edge > 4.0) & (b_edge < 0.42 * ref_b_edge) & (b_dmed > 10.0)
    std_drop = (ref_b_std > 14.0) & (b_std < 0.45 * ref_b_std) & (b_dmed > 12.0)
    return int(np.sum(edge_drop | std_drop))


def _is_probe_torn_vs_clean_ref(probe_rgb: np.ndarray, clean_probes: list) -> bool:
    """Detect whether a single native Scene/Web probe (still or frame) is torn or mid-pass vs clean references."""
    if not clean_probes:
        return False
    p_std, p_edge = _probe160_stats(probe_rgb)
    ref_stats = [_probe160_stats(g) for g in clean_probes]
    med_std = float(np.median([x[0] for x in ref_stats]))
    med_edge = float(np.median([x[1] for x in ref_stats]))
    min_diff = min(float(np.mean(np.abs(probe_rgb - g))) for g in clean_probes)
    if min_diff > 22.0:
        return True
    if med_std > 15.0 and p_std < 0.80 * med_std and min_diff > 8.0:
        return True
    if med_edge > 3.0 and p_edge < 0.68 * med_edge and min_diff > 8.0:
        return True
    if len(clean_probes) >= 2:
        clean_med = np.median(np.stack(clean_probes, axis=0), axis=0)
        med_clean_dm = float(np.median([float(np.mean(np.abs(g - clean_med))) for g in clean_probes]))
        ext_dm = float(np.mean(np.abs(probe_rgb - clean_med)))
        if ext_dm > max(7.5, 2.8 * med_clean_dm + 3.5) and min_diff > 7.0:
            return True
        b_list = [_probe160_block_stats(g) for g in clean_probes]
        ref_b_rgb = np.median(np.stack([x[0] for x in b_list], axis=0), axis=0)
        ref_b_std = np.median(np.stack([x[1] for x in b_list], axis=0), axis=0)
        ref_b_edge = np.median(np.stack([x[2] for x in b_list], axis=0), axis=0)
        pb_rgb, pb_std, pb_edge = _probe160_block_stats(probe_rgb)
        if _count_collapsed_blocks(pb_rgb, pb_std, pb_edge, ref_b_rgb, ref_b_std, ref_b_edge) >= 2:
            return True
    return False


def _find_native_glitch_indices(probes: list, stds: np.ndarray, edges: np.ndarray = None, cyclic: bool = True) -> set:
    """Detect Scene D3D11 mid-pass & CEF/WebGL tile-tear PrintWindow glitches (1-2 frame blinks, global & 4x4 collapses)."""
    n = len(probes)
    if n < 4:
        return set()
    med_std = float(np.median(stds))
    med_edge = float(np.median(edges)) if edges is not None else 0.0
    step_count = n if cyclic else (n - 1)
    step_diffs = [float(np.mean(np.abs(probes[(i + 1) % n] - probes[i]))) for i in range(step_count)]
    med_step = float(np.median(step_diffs)) if step_diffs else 0.0
    med_probe = np.median(np.stack(probes, axis=0), axis=0)
    dmeds = [float(np.mean(np.abs(p - med_probe))) for p in probes]
    med_dmed = float(np.median(dmeds))

    b_items = [_probe160_block_stats(p) for p in probes]
    b_rgbs = np.stack([x[0] for x in b_items], axis=0)
    b_stds = np.stack([x[1] for x in b_items], axis=0)
    b_edges = np.stack([x[2] for x in b_items], axis=0)
    med_b_rgb = np.median(b_rgbs, axis=0)
    med_b_std = np.median(b_stds, axis=0)
    med_b_edge = np.median(b_edges, axis=0)

    bad = set()
    for i in range(n):
        c = probes[i]
        if cyclic:
            pi, ni = (i - 1) % n, (i + 1) % n
        elif 0 < i < n - 1:
            pi, ni = i - 1, i + 1
        elif i == 0:
            pi, ni = 1, 2
        else:
            pi, ni = n - 2, n - 3
        p, nx = probes[pi], probes[ni]
        dp = float(np.mean(np.abs(c - p)))
        dn = float(np.mean(np.abs(c - nx)))
        dpn = float(np.mean(np.abs(p - nx)))
        dm_c = dmeds[i]
        std_drop_soft = (med_std > 12.0) and (float(stds[i]) < 0.95 * med_std)
        edge_drop_soft = (edges is not None) and (med_edge > 2.0) and (float(edges[i]) < 0.88 * med_edge)
        is_outlier_vs_nbr = dm_c > max(1.35 * min(dmeds[pi], dmeds[ni]) + 2.5, 1.8 * med_dmed + 2.5)
        is_blink1 = (
            (
                (dp > max(6.0, 4.0 * med_step) and dn > max(6.0, 4.0 * med_step) and dpn < 0.40 * min(dp, dn))
                or (dp > max(4.5, 6.0 * med_step) and dn > max(4.5, 6.0 * med_step) and dpn < 0.35 * min(dp, dn))
            )
            and (is_outlier_vs_nbr or std_drop_soft or edge_drop_soft)
        )
        is_blink2 = False
        if cyclic or (0 < i < n - 2):
            i2 = (i + 1) % n
            n2 = (i + 2) % n
            c2, nx2 = probes[i2], probes[n2]
            d_in = float(np.mean(np.abs(c - p)))
            d_out = float(np.mean(np.abs(c2 - nx2)))
            d_skip = float(np.mean(np.abs(p - nx2)))
            if (
                d_in > max(6.5, 4.5 * med_step)
                and d_out > max(6.5, 4.5 * med_step)
                and d_skip < 0.38 * min(d_in, d_out)
                and dm_c > 1.8 * med_dmed + 2.5
                and dmeds[i2] > 1.8 * med_dmed + 2.5
            ):
                bad.add(i)
                bad.add(i2)
                is_blink2 = True
        is_edge_glitch = (
            (not cyclic and i in (0, n - 1) and dp > max(6.0, 4.0 * med_step) and dm_c > max(7.5, 2.5 * med_dmed + 3.0))
            or (cyclic and i == 0 and dp > max(6.0, 4.0 * med_step) and dm_c > max(7.5, 3.0 * med_dmed + 3.5) and dmeds[n - 1] < 0.55 * dm_c)
        )
        is_collapse = (
            (med_std > 15.0 and float(stds[i]) < 0.80 * med_std and dm_c > 8.0)
            or (edges is not None and med_edge > 3.0 and float(edges[i]) < 0.65 * med_edge and dm_c > 8.0)
        )
        is_block_collapse = _count_collapsed_blocks(
            b_rgbs[i], b_stds[i], b_edges[i], med_b_rgb, med_b_std, med_b_edge
        ) >= 2
        if is_blink1 or is_blink2 or is_edge_glitch or is_collapse or is_block_collapse:
            bad.add(i)
    return bad


def is_native_anim_glitched(anim_path: str) -> bool:
    """Detect baked-in Scene mid-pass or CEF tile-tear blinking frames in a native WE _anim.webp."""
    if not anim_path or not os.path.isfile(anim_path):
        return False
    try:
        probes = []
        stds = []
        edges = []
        with Image.open(anim_path) as im:
            nf = int(getattr(im, "n_frames", 1))
            if nf < 4:
                return False
            for i in range(nf):
                im.seek(i)
                arr = np.asarray(im.convert("RGB").resize((160, 90), Image.Resampling.BILINEAR), dtype=np.float32)
                s, e = _probe160_stats(arr)
                probes.append(arr)
                stds.append(s)
                edges.append(e)
        bad = _find_native_glitch_indices(
            probes,
            np.asarray(stds, dtype=np.float32),
            np.asarray(edges, dtype=np.float32),
            cyclic=True,
        )
        return len(bad) > 0
    except Exception:
        return False


def is_native_still_glitched(ext_path: str, anim_path: str = "") -> bool:
    """Detect torn or mid-pass native PrintWindow _ext.jpg stills by comparing against clean sibling _anim.webp frames."""
    if not ext_path or not os.path.isfile(ext_path) or not anim_path or not os.path.isfile(anim_path):
        return False
    try:
        buf = np.fromfile(ext_path, dtype=np.uint8)
        if buf.size == 0:
            return True
        bgr = cv2.imdecode(buf, cv2.IMREAD_COLOR)
        if bgr is None or bgr.size == 0:
            return True
        ext_rgb = cv2.cvtColor(cv2.resize(bgr, (160, 90), interpolation=cv2.INTER_AREA), cv2.COLOR_BGR2RGB).astype(np.float32)

        samples = []
        s_stds = []
        s_edges = []
        with Image.open(anim_path) as im:
            nf = int(getattr(im, "n_frames", 1))
            if nf < 2:
                return False
            for idx in range(nf):
                im.seek(idx)
                arr = np.asarray(im.convert("RGB").resize((160, 90), Image.Resampling.BILINEAR), dtype=np.float32)
                s, e = _probe160_stats(arr)
                samples.append(arr)
                s_stds.append(s)
                s_edges.append(e)
        if not samples:
            return False
        bad_anim = _find_native_glitch_indices(
            samples,
            np.asarray(s_stds, dtype=np.float32),
            np.asarray(s_edges, dtype=np.float32),
            cyclic=True,
        )
        med_std = float(np.median(s_stds))
        med_edge = float(np.median(s_edges))
        clean_samples = [
            samples[i] for i in range(len(samples))
            if i not in bad_anim and s_stds[i] >= 0.85 * med_std and s_edges[i] >= 0.78 * med_edge
        ] or [samples[i] for i in range(len(samples)) if i not in bad_anim] or samples
        return _is_probe_torn_vs_clean_ref(ext_rgb, clean_samples)
    except Exception:
        return False


def _scrub_native_frames(rgb_frames: list, probes: list, stds: list, edges: list):
    """Repair isolated 1-2 frame Scene/Web PrintWindow glitches by interpolation and drop unrepairable edge glitches."""
    n = len(rgb_frames)
    if n < 4:
        return rgb_frames, set()
    bad = _find_native_glitch_indices(
        probes,
        np.asarray(stds, dtype=np.float32),
        np.asarray(edges, dtype=np.float32),
        cyclic=False,
    )
    if not bad:
        return rgb_frames, bad
    cleaned = []
    for i in range(n):
        if i not in bad:
            cleaned.append(rgb_frames[i])
        elif 0 < i < n - 1 and (i - 1) not in bad and (i + 1) not in bad:
            cleaned.append(cv2.addWeighted(rgb_frames[i - 1], 0.5, rgb_frames[i + 1], 0.5, 0.0))
        elif 0 < i < n - 2 and (i - 1) not in bad and (i + 1) in bad and (i + 2) not in bad:
            cleaned.append(cv2.addWeighted(rgb_frames[i - 1], 2.0 / 3.0, rgb_frames[i + 2], 1.0 / 3.0, 0.0))
        elif 1 < i < n - 1 and (i - 2) not in bad and (i - 1) in bad and (i + 1) not in bad:
            cleaned.append(cv2.addWeighted(rgb_frames[i - 2], 1.0 / 3.0, rgb_frames[i + 1], 2.0 / 3.0, 0.0))
    if len(cleaned) >= 12:
        return cleaned, bad
    return rgb_frames, bad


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
        if not is_valid_anim_webp(tmp):
            return False
        os.replace(tmp, out_path)
        return True
    finally:
        _cleanup_tmp(tmp)


def _scale_anim_dims(w: int, h: int, max_w: int = ANIM_OUT_W, max_h: int = ANIM_OUT_H):
    if w <= 0 or h <= 0:
        return (ANIM_OUT_W, ANIM_OUT_H)
    long_lim = max(int(max_w), int(max_h))
    short_lim = min(int(max_w), int(max_h))
    lim_w, lim_h = (short_lim, long_lim) if h > w else (long_lim, short_lim)
    sc = min(float(lim_w) / float(w), float(lim_h) / float(h), 1.0)
    nw = max(160, int(round(w * sc)) & ~1)
    nh = max(120, int(round(h * sc)) & ~1)
    return (nw, nh)


def extract_video_anim_webp(video_path: str, anim_path: str, ext_path: str = "", need_still: bool = True):
    """Build a seamless 28-frame 1280x720@12fps HD animated WebP + crisp 1920px still directly from a video file."""
    if not video_path or not os.path.isfile(video_path):
        return False, False
    cap = cv2.VideoCapture(video_path)
    if not cap.isOpened():
        return False, False
    still_saved = False
    try:
        raw_fps, _total, need, stride, start_frame = _video_anim_window(cap)
        n_out = ANIM_FRAME_COUNT
        k_blend = ANIM_BLEND_FRAMES
        actual_fps = raw_fps / float(stride)
        if start_frame > 0:
            cap.set(cv2.CAP_PROP_POS_FRAMES, start_frame)

        rgb_frames = []
        best_still = None
        best_still_score = -1.0
        fallback_still = None
        fallback_still_score = -1.0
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
                    fi = len(rgb_frames)
                    if need_still:
                        if k_blend <= fi < (k_blend + 12):
                            sc = float(bgr.mean()) * 0.4 + float(bgr.std()) * 1.2
                            if sc > best_still_score:
                                best_still_score = sc
                                best_still = bgr.copy()
                        elif fi < k_blend:
                            sc = float(bgr.mean()) * 0.4 + float(bgr.std()) * 1.2
                            if sc > fallback_still_score:
                                fallback_still_score = sc
                                fallback_still = bgr.copy()
                    tw, th = _scale_anim_dims(w, h, ANIM_OUT_W, ANIM_OUT_H)
                    small = cv2.resize(bgr, (tw, th), interpolation=cv2.INTER_AREA) if (w != tw or h != th) else bgr
                    rgb_frames.append(cv2.cvtColor(small, cv2.COLOR_BGR2RGB))
            idx += 1

        chosen_still = best_still if best_still is not None else fallback_still
        if need_still and ext_path and chosen_still is not None and max(chosen_still.shape[0], chosen_still.shape[1]) >= 480:
            dims = save_jpeg_atomic(ext_path, chosen_still, is_bgr=True, max_dim=1920, quality=92)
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
        dwmapi = ctypes.windll.dwmapi
        dwmapi.DwmSetWindowAttribute.argtypes = [
            ctypes.c_void_p, ctypes.c_uint32, ctypes.c_void_p, ctypes.c_uint32,
        ]
        dwmapi.DwmSetWindowAttribute.restype = ctypes.c_long
        dwmapi.DwmFlush.argtypes = []
        dwmapi.DwmFlush.restype = ctypes.c_long
    except Exception:
        dwmapi = None

    try:
        user32.SetProcessDpiAwarenessContext.argtypes = [ctypes.c_void_p]
        user32.SetProcessDpiAwarenessContext.restype = ctypes.c_int
        user32.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))
    except Exception:
        pass

    class RECT(ctypes.Structure):
        _fields_ = [("l", ctypes.c_long), ("t", ctypes.c_long), ("r", ctypes.c_long), ("b", ctypes.c_long)]

    class BIH(ctypes.Structure):
        _fields_ = [
            ("biSize", ctypes.c_uint32), ("biWidth", ctypes.c_int32), ("biHeight", ctypes.c_int32),
            ("biPlanes", ctypes.c_uint16), ("biBitCount", ctypes.c_uint16), ("biCompression", ctypes.c_uint32),
            ("biSizeImage", ctypes.c_uint32), ("biXPelsPerMeter", ctypes.c_int32), ("biYPelsPerMeter", ctypes.c_int32),
            ("biClrUsed", ctypes.c_uint32), ("biClrImportant", ctypes.c_uint32),
        ]

    # Explicit 64-bit Win32/GDI prototypes (prevents HWND/HDC/HBITMAP truncation & GDI handle leaks)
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
    user32.GetWindowLongW.argtypes = [ctypes.c_void_p, ctypes.c_int]
    user32.GetWindowLongW.restype = ctypes.c_long
    user32.SetWindowLongW.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_long]
    user32.SetWindowLongW.restype = ctypes.c_long
    user32.SetLayeredWindowAttributes.argtypes = [ctypes.c_void_p, ctypes.c_uint32, ctypes.c_ubyte, ctypes.c_uint32]
    user32.SetLayeredWindowAttributes.restype = ctypes.c_int
    user32.SetWindowPos.argtypes = [
        ctypes.c_void_p, ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_uint,
    ]
    user32.SetWindowPos.restype = ctypes.c_int
    user32.GetClientRect.argtypes = [ctypes.c_void_p, ctypes.POINTER(RECT)]
    user32.GetClientRect.restype = ctypes.c_int
    user32.GetWindowRect.argtypes = [ctypes.c_void_p, ctypes.POINTER(RECT)]
    user32.GetWindowRect.restype = ctypes.c_int
    user32.GetDC.argtypes = [ctypes.c_void_p]
    user32.GetDC.restype = ctypes.c_void_p
    user32.ReleaseDC.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
    user32.ReleaseDC.restype = ctypes.c_int
    user32.PrintWindow.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_uint]
    user32.PrintWindow.restype = ctypes.c_int
    user32.GetForegroundWindow.argtypes = []
    user32.GetForegroundWindow.restype = ctypes.c_void_p
    user32.SetForegroundWindow.argtypes = [ctypes.c_void_p]
    user32.SetForegroundWindow.restype = ctypes.c_int
    user32.PostMessageW.argtypes = [ctypes.c_void_p, ctypes.c_uint, ctypes.c_size_t, ctypes.c_size_t]
    user32.PostMessageW.restype = ctypes.c_int
    user32.GetSystemMetrics.argtypes = [ctypes.c_int]
    user32.GetSystemMetrics.restype = ctypes.c_int

    gdi32.CreateCompatibleDC.argtypes = [ctypes.c_void_p]
    gdi32.CreateCompatibleDC.restype = ctypes.c_void_p
    gdi32.CreateCompatibleBitmap.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int]
    gdi32.CreateCompatibleBitmap.restype = ctypes.c_void_p
    gdi32.SelectObject.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
    gdi32.SelectObject.restype = ctypes.c_void_p
    gdi32.GetDIBits.argtypes = [
        ctypes.c_void_p, ctypes.c_void_p, ctypes.c_uint, ctypes.c_uint,
        ctypes.c_void_p, ctypes.c_void_p, ctypes.c_uint,
    ]
    gdi32.GetDIBits.restype = ctypes.c_int
    gdi32.DeleteObject.argtypes = [ctypes.c_void_p]
    gdi32.DeleteObject.restype = ctypes.c_int
    gdi32.DeleteDC.argtypes = [ctypes.c_void_p]
    gdi32.DeleteDC.restype = ctypes.c_int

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
    SWP_NOSIZE = 0x0001
    SWP_NOZORDER = 0x0004
    SWP_NOACTIVATE = 0x0010
    SWP_FRAMECHANGED = 0x0020
    SWP_ASYNCWINDOWPOS = 0x4000
    WM_CLOSE = 0x0010
    DWMWA_DISALLOW_PEEK = 11
    DWMWA_EXCLUDED_FROM_PEEK = 12
    PW_CLIENTONLY_FULL = 3
    WIN_NAME = "MatterAnimCap"
    # Render at 1920x1080 so Web/CEF overlays & Scene stills are true 1080p Full HD,
    # and supersample down via INTER_AREA to 1280x720 for razor-sharp 720p HD animated WebPs.
    RENDER_W, RENDER_H = 1920, 1080
    OUT_W, OUT_H = ANIM_OUT_W, ANIM_OUT_H

    # Wallpaper Engine's `-control openWallpaper -playInWindow ... -x <X> -y <Y>` CLI parser
    # treats negative coordinates (e.g. `-x -32000`) as flags and clamps them to (0, 0), causing
    # a visible black top-left 1920x1080 box flash! Always use strictly positive offscreen coords.
    def get_positive_offscreen_point():
        right, bottom = 1920, 1080
        try:
            vx = int(user32.GetSystemMetrics(76))
            vy = int(user32.GetSystemMetrics(77))
            vw = int(user32.GetSystemMetrics(78))
            vh = int(user32.GetSystemMetrics(79))
            if vw > 0:
                right = vx + vw
            if vh > 0:
                bottom = vy + vh
        except Exception:
            pass
        return (
            min(30000, max(20000, right + 8000)),
            min(30000, max(20000, bottom + 8000)),
        )

    class _GUID(ctypes.Structure):
        _fields_ = [
            ("Data1", ctypes.c_uint32),
            ("Data2", ctypes.c_uint16),
            ("Data3", ctypes.c_uint16),
            ("Data4", ctypes.c_ubyte * 8),
        ]

    _CLSID_TASKBAR_LIST = _GUID(0x56FDF344, 0xFD6D, 0x11D0, (ctypes.c_ubyte * 8)(0x95, 0x8A, 0x00, 0x60, 0x97, 0xC9, 0xA0, 0x90))
    _IID_ITASKBAR_LIST = _GUID(0x56FDF342, 0xFD6D, 0x11D0, (ctypes.c_ubyte * 8)(0x95, 0x8A, 0x00, 0x60, 0x97, 0xC9, 0xA0, 0x90))
    try:
        ole32 = ctypes.windll.ole32
        ole32.CoInitializeEx.argtypes = [ctypes.c_void_p, ctypes.c_uint32]
        ole32.CoInitializeEx.restype = ctypes.c_long
        ole32.CoUninitialize.argtypes = []
        ole32.CoUninitialize.restype = None
        ole32.CoCreateInstance.argtypes = [
            ctypes.POINTER(_GUID), ctypes.c_void_p, ctypes.c_uint32,
            ctypes.POINTER(_GUID), ctypes.POINTER(ctypes.c_void_p),
        ]
        ole32.CoCreateInstance.restype = ctypes.c_long
    except Exception:
        ole32 = None

    def try_remove_from_taskbar(hwnd):
        if not hwnd or ole32 is None or not user32.IsWindow(hwnd):
            return
        com_inited = False
        tb_ptr = ctypes.c_void_p(0)
        try:
            hr_init = ole32.CoInitializeEx(None, 0x2)  # COINIT_APARTMENTTHREADED
            if hr_init in (0, 1):
                com_inited = True
            hr = ole32.CoCreateInstance(
                ctypes.byref(_CLSID_TASKBAR_LIST), None, 1,  # CLSCTX_INPROC_SERVER
                ctypes.byref(_IID_ITASKBAR_LIST), ctypes.byref(tb_ptr),
            )
            if hr == 0 and tb_ptr.value:
                vtable = ctypes.cast(tb_ptr, ctypes.POINTER(ctypes.POINTER(ctypes.c_void_p))).contents
                hr_init_fn = ctypes.WINFUNCTYPE(ctypes.c_long, ctypes.c_void_p)(vtable[3])
                del_tab_fn = ctypes.WINFUNCTYPE(ctypes.c_long, ctypes.c_void_p, ctypes.c_void_p)(vtable[5])
                if hr_init_fn(tb_ptr) == 0:
                    del_tab_fn(tb_ptr, hwnd)
        except Exception:
            pass
        finally:
            if tb_ptr.value:
                try:
                    vtable = ctypes.cast(tb_ptr, ctypes.POINTER(ctypes.POINTER(ctypes.c_void_p))).contents
                    release_fn = ctypes.WINFUNCTYPE(ctypes.c_ulong, ctypes.c_void_p)(vtable[2])
                    release_fn(tb_ptr)
                except Exception:
                    pass
            if com_inited:
                try:
                    ole32.CoUninitialize()
                except Exception:
                    pass

    def try_exclude_from_peek(hwnd):
        if not hwnd or dwmapi is None or not user32.IsWindow(hwnd):
            return
        try:
            one = ctypes.c_int(1)
            dwmapi.DwmSetWindowAttribute(hwnd, DWMWA_EXCLUDED_FROM_PEEK, ctypes.byref(one), 4)
            dwmapi.DwmSetWindowAttribute(hwnd, DWMWA_DISALLOW_PEEK, ctypes.byref(one), 4)
        except Exception:
            pass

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
        off_x, off_y = get_positive_offscreen_point()
        if resize_wh is not None:
            rw, rh = resize_wh
            flags = SWP_NOACTIVATE | SWP_NOZORDER | (SWP_FRAMECHANGED if changed else 0)
            user32.SetWindowPos(hwnd, 0, off_x, off_y, int(rw), int(rh), flags)
        else:
            flags = SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOZORDER | SWP_ASYNCWINDOWPOS | (SWP_FRAMECHANGED if changed else 0)
            user32.SetWindowPos(hwnd, 0, off_x, off_y, 0, 0, flags)
        try_remove_from_taskbar(hwnd)
        try_exclude_from_peek(hwnd)

    def grab_client_bgr(hwnd, flush_dwm: bool = False, prefer_full_content: bool = False):
        if not hwnd or not is_hwnd_responsive(hwnd, 350):
            return None
        if flush_dwm and dwmapi is not None:
            try:
                dwmapi.DwmFlush()
            except Exception:
                pass
        rc = RECT()
        if not user32.GetClientRect(hwnd, ctypes.byref(rc)):
            return None
        w, h = rc.r - rc.l, rc.b - rc.t
        if w < 32 or h < 32 or w > 4096 or h > 4096:
            return None
        is_borderless = False
        if prefer_full_content:
            wrc = RECT()
            if user32.GetWindowRect(hwnd, ctypes.byref(wrc)):
                is_borderless = ((wrc.r - wrc.l) == w and (wrc.b - wrc.t) == h)
        hdc = user32.GetDC(0)
        if not hdc:
            return None
        mdc = gdi32.CreateCompatibleDC(hdc)
        bmp = gdi32.CreateCompatibleBitmap(hdc, w, h)
        old = gdi32.SelectObject(mdc, bmp)
        try:
            if prefer_full_content and is_borderless:
                ok = user32.PrintWindow(hwnd, mdc, 2)
                if not ok:
                    ok = user32.PrintWindow(hwnd, mdc, PW_CLIENTONLY_FULL)
            else:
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
                    stdin=subprocess.DEVNULL,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                )
            else:
                subprocess.Popen(
                    cmd_args,
                    creationflags=creationflags,
                    stdin=subprocess.DEVNULL,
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

    def close_named_we_window(win_name: str) -> None:
        # WE's `-control closeWallpaper` takes `-location "<name>"` (NOT `-playInWindow`, which WE
        # ignores and treats as bare `closeWallpaper`, closing EVERY active desktop wallpaper!).
        if not win_name:
            return
        if not user32.FindWindowW(None, win_name):
            return
        for attempt in range(2):
            if attempt > 0:
                time.sleep(0.22)
            if not user32.FindWindowW(None, win_name):
                return
            run_we_ctl_serialized(
                [exe, "-control", "closeWallpaper", "-location", win_name],
                wait_exit=True,
                timeout_s=4.0,
            )
            t_end = time.perf_counter()
            while time.perf_counter() - t_end < 0.8:
                if not user32.FindWindowW(None, win_name):
                    return
                time.sleep(0.03)
        # Safe per-HWND fallback: never touches desktop WPELiveWallpaper
        h_rem = user32.FindWindowW(None, win_name)
        if h_rem and user32.IsWindow(h_rem):
            try:
                user32.PostMessageW(h_rem, WM_CLOSE, 0, 0)
                t_end2 = time.perf_counter()
                while time.perf_counter() - t_end2 < 0.5:
                    if not user32.FindWindowW(None, win_name):
                        break
                    time.sleep(0.03)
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
                close_named_we_window(WIN_NAME)
                time.sleep(0.22)
                existing = user32.FindWindowW(None, WIN_NAME)
                reusing = bool(existing and user32.IsWindow(existing))

            prev_thumb = None
            if reusing:
                prev_fr = grab_client_bgr(existing)
                if prev_fr is not None:
                    prev_thumb = cv2.resize(prev_fr, (64, 36), interpolation=cv2.INTER_AREA).astype(np.float32)
                cloak_hwnd(existing, strip_borders=False)
                time.sleep(0.22)

            off_x, off_y = get_positive_offscreen_point()
            if not run_we_ctl_serialized(
                [
                    exe, "-control", "openWallpaper", "-file", pj,
                    "-playInWindow", WIN_NAME,
                    "-x", str(off_x), "-y", str(off_y),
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
                    # Strip borders and lock exact 1920x1080 client size IMMEDIATELY (never 160ms before
                    # recording) so CEF/WebGL never suffers a mid-recording viewport resize/tile storm.
                    cloak_hwnd(hwnd, strip_borders=True, resize_wh=(RENDER_W, RENDER_H))
                    if prev_fg and user32.GetForegroundWindow() == hwnd:
                        user32.SetForegroundWindow(prev_fg)
                    break
                time.sleep(0.005)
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
            time.sleep(1.25 if is_web else 0.16)
            # Only resize if client rect drifted from exact 1920x1080; give CEF ample re-render settle if resized
            rc_chk = RECT()
            if (not user32.GetClientRect(hwnd, ctypes.byref(rc_chk))) or (rc_chk.r - rc_chk.l != RENDER_W) or (rc_chk.b - rc_chk.t != RENDER_H):
                cloak_hwnd(hwnd, strip_borders=True, resize_wh=(RENDER_W, RENDER_H))
                time.sleep(0.65 if is_web else 0.16)

            # Capture 37 frames (33 + 4 spare to absorb any dropped edge glitches) at 12fps and supersample
            # 1920x1080 -> 1280x720 seamless HD WebP loop (2.33s).
            target_fps = ANIM_TARGET_FPS
            n_out = ANIM_FRAME_COUNT
            k_blend = ANIM_BLEND_FRAMES
            need = n_out + k_blend
            capture_count = need + 4
            step_s = 1.0 / target_fps
            rgb_frames = []
            probes = []
            p_stds = []
            p_edges = []
            still_cands = []
            ref_stds = []
            ref_edges = []
            ref_probes = []
            step_hist = []
            ref_b_rgb = None
            ref_b_std = None
            ref_b_edge = None
            prev_probe = None

            # Warmup 5 probes for all native captures (Scene & Web) using pixel-wise median so frame 0/1
            # start with clean global & 4x4 baselines even if a warmup grab catches a mid-pass D3D11 frame.
            warm = []
            for wi in range(5):
                if wi > 0:
                    time.sleep(0.035)
                wfr = grab_client_bgr(hwnd, flush_dwm=True, prefer_full_content=True)
                if wfr is None:
                    continue
                wpr = cv2.cvtColor(cv2.resize(wfr, (160, 90), interpolation=cv2.INTER_AREA), cv2.COLOR_BGR2RGB).astype(np.float32)
                ws, we = _probe160_stats(wpr)
                warm.append((wpr, ws, we))
            if warm:
                warm_med = np.median(np.stack([x[0] for x in warm], axis=0), axis=0)
                warm_scored = sorted(
                    warm,
                    key=lambda x: (float(np.mean(np.abs(x[0] - warm_med))), -(x[1] + x[2] * 2.0)),
                )
                top_w = warm_scored[: max(1, min(3, len(warm_scored)))]
                ref_stds = [x[1] for x in top_w]
                ref_edges = [x[2] for x in top_w]
                ref_probes = [x[0] for x in top_w]
                prev_probe = top_w[0][0]
                wb = [_probe160_block_stats(x[0]) for x in top_w]
                ref_b_rgb = np.median(np.stack([x[0] for x in wb], axis=0), axis=0)
                ref_b_std = np.median(np.stack([x[1] for x in wb], axis=0), axis=0)
                ref_b_edge = np.median(np.stack([x[2] for x in wb], axis=0), axis=0)

            t_rec = time.perf_counter()
            for fi in range(capture_count):
                target_t = t_rec + fi * step_s
                rem = target_t - time.perf_counter()
                if rem > 0.002:
                    time.sleep(rem)
                fr = grab_client_bgr(hwnd, flush_dwm=True, prefer_full_content=True)
                if fr is None:
                    continue
                small = cv2.resize(fr, (OUT_W, OUT_H), interpolation=cv2.INTER_AREA)
                rgb_sm = cv2.cvtColor(small, cv2.COLOR_BGR2RGB)
                pr = cv2.resize(rgb_sm, (160, 90), interpolation=cv2.INTER_AREA).astype(np.float32)
                ps, pe = _probe160_stats(pr)

                # PrintWindow can catch D3D11 Scene mid-render-pass frames or CEF/WebGL tile tears;
                # flush DWM and retry up to 3x, using snap-back comparison so fast animations never stutter.
                accepted_clean = True
                if ref_stds:
                    med_rs = float(np.median(ref_stds))
                    med_re = float(np.median(ref_edges))
                    med_s = float(np.median(step_hist)) if len(step_hist) >= 3 else 2.0
                    recent_refs = ref_probes[-12:]
                    ref_med_pr = np.median(np.stack(recent_refs, axis=0), axis=0) if recent_refs else None
                    ref_med_dm = (
                        float(np.median([float(np.mean(np.abs(rp - ref_med_pr))) for rp in recent_refs]))
                        if (ref_med_pr is not None and len(recent_refs) >= 2) else 2.0
                    )

                    def _live_issue(c_pr, c_ps, c_pe):
                        d_prev = float(np.mean(np.abs(c_pr - prev_probe))) if prev_probe is not None else 0.0
                        d_ref = float(np.mean(np.abs(c_pr - ref_med_pr))) if ref_med_pr is not None else 0.0
                        hard_torn = (
                            (med_rs > 12.0 and c_ps < 0.88 * med_rs)
                            or (med_re > 2.0 and c_pe < 0.80 * med_re)
                            or (d_prev > 8.0 and (c_ps < 0.95 * med_rs or c_pe < 0.88 * med_re))
                        )
                        if not hard_torn and ref_b_rgb is not None:
                            cb_rgb, cb_std, cb_edge = _probe160_block_stats(c_pr)
                            if _count_collapsed_blocks(cb_rgb, cb_std, cb_edge, ref_b_rgb, ref_b_std, ref_b_edge) >= 2:
                                hard_torn = True
                        jump_suspect = (
                            (d_prev > max(6.0, 3.5 * med_s))
                            or (ref_med_pr is not None and d_ref > max(9.0, 2.8 * ref_med_dm + 4.0) and d_prev > max(4.5, 2.5 * med_s))
                        )
                        return hard_torn, jump_suspect, d_prev, d_ref

                    hard0, jump0, dp0, dr0 = _live_issue(pr, ps, pe)
                    if hard0 or jump0:
                        cands = [(hard0, jump0, dp0, dr0, fr, rgb_sm, pr, ps, pe)]
                        for _retry in range(3):
                            time.sleep(0.020)
                            fr2 = grab_client_bgr(hwnd, flush_dwm=True, prefer_full_content=True)
                            if fr2 is None:
                                continue
                            sm2 = cv2.resize(fr2, (OUT_W, OUT_H), interpolation=cv2.INTER_AREA)
                            rgb2 = cv2.cvtColor(sm2, cv2.COLOR_BGR2RGB)
                            pr2 = cv2.resize(rgb2, (160, 90), interpolation=cv2.INTER_AREA).astype(np.float32)
                            ps2, pe2 = _probe160_stats(pr2)
                            h2, j2, dp2, dr2 = _live_issue(pr2, ps2, pe2)
                            cands.append((h2, j2, dp2, dr2, fr2, rgb2, pr2, ps2, pe2))
                            if not h2 and not j2:
                                break
                        fully_clean = [c for c in cands if not c[0] and not c[1]]
                        if fully_clean:
                            best = min(fully_clean, key=lambda c: c[2])
                            _, _, _, _, fr, rgb_sm, pr, ps, pe = best
                            accepted_clean = True
                        elif hard0:
                            best = min(cands, key=lambda c: (1 if c[0] else 0, c[2] + c[3] * 0.5 - (c[7] + c[8] * 2.0) * 0.05))
                            _, _, _, _, fr, rgb_sm, pr, ps, pe = best
                            accepted_clean = not best[0]
                        else:
                            retries = cands[1:]
                            snapped = [
                                c for c in retries
                                if (not c[0]) and ((dp0 > 0.1 and c[2] < 0.62 * dp0) or (dr0 > 0.1 and c[3] < 0.62 * dr0))
                            ]
                            if snapped:
                                best = min(snapped, key=lambda c: c[2] + c[3] * 0.5)
                                _, _, _, _, fr, rgb_sm, pr, ps, pe = best
                                accepted_clean = True
                            else:
                                accepted_clean = True

                cur_idx = len(rgb_frames)
                rgb_frames.append(rgb_sm)
                probes.append(pr)
                p_stds.append(ps)
                p_edges.append(pe)
                if accepted_clean:
                    if prev_probe is not None:
                        step_hist.append(float(np.mean(np.abs(pr - prev_probe))))
                    ref_stds.append(ps)
                    ref_edges.append(pe)
                    ref_probes.append(pr)
                    prev_probe = pr
                if cur_idx in (0, 5, 11, 17, 23, 29):
                    still_cands.append((cur_idx, fr, pr, ps, pe))

            bad_native_idx = set()
            if len(rgb_frames) >= 12:
                rgb_frames, bad_native_idx = _scrub_native_frames(rgb_frames, probes, p_stds, p_edges)

            # Pick the sharpest non-glitched 1920x1080 frame (closest to clean median) instead of blindly frame 0
            best_bgr = None
            clean_probes = [probes[i] for i in range(len(probes)) if i not in bad_native_idx] or probes
            med_clean_probe = np.median(np.stack(clean_probes, axis=0), axis=0) if clean_probes else None
            clean_cands = [c for c in still_cands if c[0] not in bad_native_idx] or still_cands
            if clean_cands:
                best_cand_score = -1e9
                for _ci, c_bgr, c_pr, c_ps, c_pe in clean_cands:
                    mad_med = float(np.mean(np.abs(c_pr - med_clean_probe))) if med_clean_probe is not None else 0.0
                    sc = (c_ps + c_pe * 2.0) - mad_med * 1.5
                    if sc > best_cand_score:
                        best_cand_score = sc
                        best_bgr = c_bgr

            # Also heal an existing torn/mid-pass _ext.jpg if it diverges or tile-collapses vs our clean recording
            if not need_still and clean_probes and os.path.isfile(ext_path):
                try:
                    ebuf = np.fromfile(ext_path, dtype=np.uint8)
                    ebgr = cv2.imdecode(ebuf, cv2.IMREAD_COLOR) if ebuf.size > 0 else None
                    if ebgr is not None and ebgr.size > 0:
                        ergb = cv2.cvtColor(cv2.resize(ebgr, (160, 90), interpolation=cv2.INTER_AREA), cv2.COLOR_BGR2RGB).astype(np.float32)
                        if _is_probe_torn_vs_clean_ref(ergb, clean_probes):
                            need_still = True
                except Exception:
                    need_still = True

            # Save crisp 1920x1080 HD still directly from the selected clean frame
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
        if opened_any or user32.FindWindowW(None, WIN_NAME):
            time.sleep(0.12)
            close_named_we_window(WIN_NAME)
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


def run_native_wgc_clip_batch(
    project_dirs: list,
    we_exe: str = "",
    picker_exe: str = "",
    force: bool = False,
) -> dict:
    """
    Record zero-delay 1080p@30fps bf=0, refs=1 H.264 MP4 clips (`<key>_clip.mp4`) + HD stills (`<key>_ext.jpg`)
    via matter-picker.exe's Windows.Graphics.Capture + Media Foundation pipeline, then derive `<key>_anim.webp`
    directly from each recorded clip without reopening Wallpaper Engine.
    """
    p_exe = _resolve_native_picker_exe(picker_exe)
    if not p_exe:
        return {}
    clean_dirs = [norm_dir(d) for d in (project_dirs or []) if d and os.path.isfile(os.path.join(norm_dir(d), "project.json"))]
    if not clean_dirs:
        return {}

    cdir = cache_dir()
    results = {}
    to_record = []
    for pdir in clean_dirs:
        pj = os.path.join(pdir, "project.json")
        try:
            with open(pj, "r", encoding="utf-8", errors="replace") as f:
                meta = json.load(f)
        except Exception:
            meta = {}
        key = we_cache_key(pdir)
        ext_path = os.path.join(cdir, key + "_ext.jpg")
        anim_path = os.path.join(cdir, key + "_anim.webp")
        clip_path = os.path.join(cdir, key + "_clip.mp4")
        none_path = os.path.join(cdir, key + "_anim.none")
        if has_missing_dependency(pdir, meta):
            _write_anim_none_marker(none_path)
            if is_valid_still_jpg(ext_path):
                results[pdir.lower()] = {"ok": True, "dir": pdir, "path": ext_path, "animPath": "", "videoPath": "", "quality": "still", "cached": True}
            continue
        if (not force) and is_valid_clip_mp4(clip_path):
            has_still = is_valid_still_jpg(ext_path) and not is_still_stale_vs_clip(ext_path, clip_path)
            has_anim = is_valid_anim_webp(anim_path) and not is_anim_stale_vs_clip(anim_path, clip_path)
            if not has_anim:
                ok_a, saved_s = extract_video_anim_webp(clip_path, anim_path, ext_path=ext_path, need_still=not has_still)
                if ok_a:
                    has_anim = True
                if saved_s:
                    has_still = True
            if not has_still:
                bgr = extract_video_hd_still(clip_path)
                if bgr is not None:
                    dims = save_jpeg_atomic(ext_path, bgr, is_bgr=True, max_dim=1920, quality=92)
                    has_still = bool(dims and is_valid_still_jpg(ext_path))
            results[pdir.lower()] = {
                "ok": True,
                "dir": pdir,
                "path": ext_path if has_still else "",
                "animPath": anim_path if has_anim else "",
                "videoPath": clip_path,
                "quality": "anim" if has_anim else "clip",
                "cached": True,
            }
            continue
        to_record.append(pdir)

    if not to_record:
        return results

    cmd = [
        p_exe,
        "--record-we-batch", "|".join(to_record),
        "--width", "1920",
        "--height", "1080",
        "--fps", "30",
        "--duration", "4.5",
    ]
    if we_exe:
        cmd.extend(["--we-exe", we_exe])
    if force:
        cmd.append("--force")

    creationflags = getattr(subprocess, "CREATE_NO_WINDOW", 0)
    try:
        proc = subprocess.run(
            cmd,
            capture_output=True,
            text=True,
            timeout=max(45, 22 * len(to_record)),
            creationflags=creationflags,
        )
        raw = (proc.stdout or "").strip()
        if not raw:
            return results
        last_line = raw.splitlines()[-1].strip()
        data = json.loads(last_line)
    except Exception:
        return results

    for item in (data.get("results") or []):
        if not isinstance(item, dict) or not item.get("ok"):
            continue
        pdir = norm_dir(str(item.get("dir") or ""))
        if not pdir:
            continue
        key = we_cache_key(pdir)
        ext_path = os.path.join(cdir, key + "_ext.jpg")
        anim_path = os.path.join(cdir, key + "_anim.webp")
        clip_path = str(item.get("mp4Path") or os.path.join(cdir, key + "_clip.mp4"))
        none_path = os.path.join(cdir, key + "_anim.none")
        if not is_valid_clip_mp4(clip_path):
            continue
        if os.path.isfile(none_path):
            try:
                os.remove(none_path)
            except Exception:
                pass
        has_still = is_valid_still_jpg(ext_path) and not is_still_stale_vs_clip(ext_path, clip_path)
        # Always rebuild _anim.webp from freshly recorded WGC _clip.mp4 (or when stale/divergent)
        has_anim = (not force) and bool(item.get("cached", False)) and is_valid_anim_webp(anim_path) and not is_anim_stale_vs_clip(anim_path, clip_path)
        if not has_anim:
            ok_a, saved_s = extract_video_anim_webp(clip_path, anim_path, ext_path=ext_path, need_still=not has_still)
            if ok_a:
                has_anim = True
            if saved_s:
                has_still = True
        if not has_still:
            bgr = extract_video_hd_still(clip_path)
            if bgr is not None:
                dims = save_jpeg_atomic(ext_path, bgr, is_bgr=True, max_dim=1920, quality=92)
                has_still = bool(dims and is_valid_still_jpg(ext_path))
        results[pdir.lower()] = {
            "ok": True,
            "dir": pdir,
            "path": ext_path if has_still else "",
            "animPath": anim_path if has_anim else "",
            "videoPath": clip_path,
            "quality": "anim" if has_anim else "clip",
            "cached": bool(item.get("cached", False)),
        }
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


def extract_one_project(project_dir: str, force: bool = False, allow_native_snap: bool = False, we_exe: str = "", bridge_path: str = "", picker_exe: str = "") -> dict:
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
    clip_path = os.path.join(cdir, key + "_clip.mp4")
    none_path = os.path.join(cdir, key + "_anim.none")
    resolved_picker = _resolve_native_picker_exe(picker_exe)

    legacy_meta = os.path.join(cdir, key + "_meta.json")
    if os.path.isfile(legacy_meta):
        try:
            os.remove(legacy_meta)
        except Exception:
            pass

    pmt = payload_mtime(pdir, meta)
    is_video = _is_video_meta(meta)
    is_web = _is_web_meta(meta)
    frel = str(meta.get("file") or "").strip()

    is_native = not is_video
    anim_exists = os.path.isfile(anim_path)
    valid_anim = is_valid_anim_webp(anim_path) if anim_exists else False
    glitched_anim = (not valid_anim) or (is_native and is_native_anim_glitched(anim_path)) if anim_exists else False
    has_anim = bool(
        anim_exists
        and not force
        and os.path.getmtime(anim_path) >= pmt
        and valid_anim
        and not glitched_anim
    )

    # Validate _ext.jpg BEFORE deleting a glitched _anim.webp so sibling clean frames remain available
    has_still = False
    if os.path.isfile(ext_path):
        valid_still = is_valid_still_jpg(ext_path)
        sib_anim_ref = anim_path if valid_anim else ""
        poisoned_still = (
            (not valid_still)
            or is_still_poisoned(ext_path, sib_anim_ref, is_video=is_video)
            or (is_native and bool(sib_anim_ref) and is_native_still_glitched(ext_path, sib_anim_ref))
        )
        if not force and os.path.getmtime(ext_path) >= pmt and valid_still and not poisoned_still:
            has_still = True
        elif not valid_still or poisoned_still:
            try:
                os.remove(ext_path)
            except Exception:
                pass

    if anim_exists and (not valid_anim or glitched_anim):
        try:
            os.remove(anim_path)
        except Exception:
            pass

    has_clip = (not force) and is_valid_clip_mp4(clip_path) and os.path.getmtime(clip_path) >= pmt
    has_none = (not force) and os.path.isfile(none_path) and os.path.getmtime(none_path) >= pmt

    # When an authoritative WGC _clip.mp4 already exists for a native Scene/Web item,
    # heal any stale/divergent PrintWindow _ext.jpg or _anim.webp directly from it without reopening WE!
    if is_native and has_clip:
        still_bad = (not has_still) or is_still_stale_vs_clip(ext_path, clip_path)
        anim_bad = (not has_anim) or is_anim_stale_vs_clip(anim_path, clip_path)
        if anim_bad:
            ok_a, saved_s = extract_video_anim_webp(clip_path, anim_path, ext_path=ext_path, need_still=still_bad)
            if ok_a:
                has_anim = True
            if saved_s:
                has_still = True
                still_bad = False
        if still_bad:
            bgr = extract_video_hd_still(clip_path)
            if bgr is not None:
                dims = save_jpeg_atomic(ext_path, bgr, is_bgr=True, max_dim=1920, quality=92)
                if dims and is_valid_still_jpg(ext_path):
                    has_still = True

    # Resolve direct video file path for WE video wallpapers (no re-encoding needed for D3D11VA!)
    direct_vid_path = ""
    if is_video:
        cand_v = os.path.join(pdir, frel.replace("/", "\\")) if frel else ""
        if cand_v and os.path.isfile(cand_v):
            direct_vid_path = cand_v
        else:
            best_sz = 0
            for fn in os.listdir(pdir):
                if fn.lower().endswith(_VIDEO_EXTS):
                    cand = os.path.join(pdir, fn)
                    sz = os.path.getsize(cand)
                    if sz > best_sz:
                        best_sz = sz
                        direct_vid_path = cand

    need_clip_for_native = is_native and bool(resolved_picker) and (not has_clip) and (not has_none)
    if has_still and (has_anim or has_none) and (not need_clip_for_native):
        return {
            "ok": True,
            "dir": pdir,
            "path": ext_path,
            "animPath": anim_path if has_anim else "",
            "videoPath": direct_vid_path if is_video else (clip_path if has_clip else ""),
            "quality": "anim" if has_anim else ("clip" if has_clip else "still"),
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

    if is_video:
        vid_path = os.path.join(pdir, frel.replace("/", "\\")) if frel else ""
        if not (vid_path and os.path.isfile(vid_path)):
            best_sz = 0
            for fn in os.listdir(pdir):
                if fn.lower().endswith(_VIDEO_EXTS):
                    cand = os.path.join(pdir, fn)
                    sz = os.path.getsize(cand)
                    if sz > best_sz:
                        best_sz = sz
                        vid_path = cand
        ok_anim = False
        if not has_anim:
            # Always save an authoritative video frame as _ext.jpg when building _anim.webp
            ok_anim, still_saved = extract_video_anim_webp(vid_path, anim_path, ext_path=ext_path, need_still=True)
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
                "videoPath": vid_path or direct_vid_path,
                "quality": "anim" if has_anim else "still",
                "cached": False,
            }

    if allow_native_snap:
        if resolved_picker:
            wgc_cap = run_native_wgc_clip_batch([pdir], we_exe=we_exe, picker_exe=resolved_picker, force=force)
            whit = wgc_cap.get(pdir.lower())
            if whit and whit.get("ok"):
                return whit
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
    parser.add_argument("--picker-exe", default="", help="Path to matter-picker.exe for WGC 1080p bf=0 refs=1 MP4 clip recording")
    parser.add_argument("--gallery-thumbs", default="", help="Path to newline-separated list file of local Gallery images to cache fast/HD JPEG thumbnails for")
    parser.add_argument("--prune-gallery", action="store_true", help="Remove orphaned gallery_thumbs not present in the --gallery-thumbs list")
    parser.add_argument("--prune-we", default="", help="Pipe-separated list of ALL currently installed WE project dirs to prune orphaned we_hd_previews")
    parser.add_argument("--max-native", type=int, default=0, help="Max Scene/Web native WE captures per batch run (0 = unlimited)")
    parser.add_argument("--force", action="store_true", help="Force re-extraction even if cached")
    args = parser.parse_args()

    try:
        if args.gallery_thumbs:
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
            valid_dirs = [norm_dir(d.strip()) for d in args.prune_we.split("|") if d.strip()]
            valid_keys = {we_cache_key(d) for d in valid_dirs}
            valid_dir_by_key = {we_cache_key(d): d for d in valid_dirs}
            pruned_valid_dirs = []
            pruned = prune_orphaned_by_keys(
                cache_dir(),
                valid_keys,
                max_bytes=720 * 1024 * 1024,
                validate_we=True,
                valid_dir_by_key=valid_dir_by_key,
                pruned_valid_dirs=pruned_valid_dirs,
            )
            results = {}
            has_more = False
            for pdir in pruned_valid_dirs:
                if _is_video_project_dir(pdir):
                    r = extract_one_project(pdir, force=False, allow_native_snap=False, we_exe=args.we_exe, bridge_path=args.bridge, picker_exe=args.picker_exe)
                    if r.get("ok"):
                        results[norm_dir(r["dir"]).lower()] = r
                else:
                    has_more = True
            res = {"ok": True, "pruned": pruned, "count": len(results), "hasMore": has_more, "results": results}
        elif args.extract:
            res = extract_one_project(args.extract, force=args.force, allow_native_snap=True, we_exe=args.we_exe, bridge_path=args.bridge, picker_exe=args.picker_exe)
        elif args.batch:
            dirs = [d.strip() for d in args.batch.split("|") if d.strip()]
            results = {}
            need_native = []
            dir_order = {norm_dir(d).lower(): idx for idx, d in enumerate(dirs)}
            with concurrent.futures.ThreadPoolExecutor(max_workers=4) as ex:
                futs = {ex.submit(extract_one_project, d, args.force, False, args.we_exe, args.bridge, args.picker_exe): d for d in dirs}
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
                wgc_fallback = batch_native
                resolved_picker = _resolve_native_picker_exe(args.picker_exe)
                if resolved_picker:
                    wgc_cap = run_native_wgc_clip_batch(batch_native, we_exe=args.we_exe, picker_exe=resolved_picker, force=args.force)
                    for k, v in wgc_cap.items():
                        results[k] = v
                    wgc_fallback = [d for d in batch_native if norm_dir(d).lower() not in results]
                if wgc_fallback:
                    captured = run_native_anim_batch(wgc_fallback, we_exe=args.we_exe, force=args.force)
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
                        with open(pj, "r", encoding="utf-8", errors="replace") as f:
                            meta = json.load(f)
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
            valid_prune_dirs = [norm_dir(d.strip()) for d in args.prune_we.split("|") if d.strip()] if args.prune_we else []
            valid_keys = {we_cache_key(d) for d in valid_prune_dirs}
            valid_dir_by_key = {we_cache_key(d): d for d in valid_prune_dirs}
            pruned_valid_dirs = []
            pruned = prune_orphaned_by_keys(
                cache_dir(),
                valid_keys,
                max_bytes=720 * 1024 * 1024,
                validate_we=True,
                valid_dir_by_key=valid_dir_by_key,
                pruned_valid_dirs=pruned_valid_dirs,
            )
            for pdir in pruned_valid_dirs:
                dk = norm_dir(pdir).lower()
                if dk in results:
                    continue
                if _is_video_project_dir(pdir):
                    r = extract_one_project(pdir, force=False, allow_native_snap=False, we_exe=args.we_exe, bridge_path=args.bridge, picker_exe=args.picker_exe)
                    if r.get("ok"):
                        results[dk] = r
                else:
                    has_more = True
            res = {"ok": True, "count": len(results), "pruned": pruned, "hasMore": has_more, "remaining": remaining, "results": results}
        else:
            res = {"ok": False, "error": "Specify --batch, --extract, --prune-we, or --gallery-thumbs"}
    except Exception as ex:
        res = {"ok": False, "error": str(ex)}

    sys.stdout.write(json.dumps(res, ensure_ascii=True))


if __name__ == "__main__":
    main()
