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
import json
import math
import os
import re
import sys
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


def ensure_rmbg14() -> str:
    path = os.path.join(models_dir(), "rmbg14_q8.onnx")
    if os.path.isfile(path) and os.path.getsize(path) > 20_000_000:
        return path
    url = "https://huggingface.co/briaai/RMBG-1.4/resolve/main/onnx/model_quantized.onnx"
    tmp = path + ".part"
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
        try:
            if os.path.exists(tmp):
                os.remove(tmp)
        except Exception:
            pass
    return ""


def ensure_u2netp() -> str:
    path = os.path.join(models_dir(), "u2netp.onnx")
    if os.path.isfile(path) and os.path.getsize(path) > 1_000_000:
        return path
    url = "https://github.com/danielgatis/rembg/releases/download/v0.0.0/u2netp.onnx"
    tmp = path + ".part"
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
        try:
            if os.path.exists(tmp):
                os.remove(tmp)
        except Exception:
            pass
    return ""


def prune_cache(keep_prefix: str, max_items: int = 40, max_bytes: int = 28 * 1024 * 1024):
    d = cache_dir()
    try:
        metas = []
        valid_prefixes = set()
        for fn in os.listdir(d):
            if fn.endswith(".json"):
                fp = os.path.join(d, fn)
                pref = fn[:-5]
                valid_prefixes.add(pref)
                metas.append((os.path.getmtime(fp), pref))
        # Remove orphaned asset files without a matching .json (and legacy bloated PNG assets)
        for fn in os.listdir(d):
            if fn.endswith(".json"):
                continue
            pref = fn.split("_", 1)[0]
            fp = os.path.join(d, fn)
            if pref not in valid_prefixes or fn.endswith(("_frame.png", "_sketch.png", "_cutout.png")):
                try:
                    os.remove(fp)
                except Exception:
                    pass
        metas.sort()
        while len(metas) > max_items:
            _, prefix = metas.pop(0)
            if prefix == keep_prefix:
                continue
            for ext in (".json", "_frame.jpg", "_frame.png", "_cutout.webp", "_cutout.png", "_sketch.jpg", "_sketch.png"):
                p = os.path.join(d, prefix + ext)
                if os.path.exists(p):
                    try:
                        os.remove(p)
                    except Exception:
                        pass
        def _dir_bytes():
            tot = 0
            for fn in os.listdir(d):
                fp = os.path.join(d, fn)
                if os.path.isfile(fp):
                    tot += os.path.getsize(fp)
            return tot
        while len(metas) > 1 and _dir_bytes() > max_bytes:
            _, prefix = metas.pop(0)
            if prefix == keep_prefix:
                continue
            for ext in (".json", "_frame.jpg", "_frame.png", "_cutout.webp", "_cutout.png", "_sketch.jpg", "_sketch.png"):
                p = os.path.join(d, prefix + ext)
                if os.path.exists(p):
                    try:
                        os.remove(p)
                    except Exception:
                        pass
    except Exception:
        pass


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
    "drawing": "sketch",
    "edge-transition": "sketch",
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

def save_png_fast(path: str, bgr_or_bgra) -> None:
    import cv2

    ok, buf = cv2.imencode(".png", bgr_or_bgra, [cv2.IMWRITE_PNG_COMPRESSION, 1])
    if ok:
        tmp = path + ".tmp"
        with open(tmp, "wb") as f:
            f.write(buf.tobytes())
        os.replace(tmp, path)


def save_webp_alpha_fast(path: str, bgra, quality: int = 92) -> None:
    import cv2

    ok, buf = cv2.imencode(".webp", bgra, [cv2.IMWRITE_WEBP_QUALITY, quality])
    if ok:
        tmp = path + ".tmp"
        with open(tmp, "wb") as f:
            f.write(buf.tobytes())
        os.replace(tmp, path)


def save_jpg_fast(path: str, bgr, quality: int = 88) -> None:
    import cv2

    ok, buf = cv2.imencode(".jpg", bgr, [cv2.IMWRITE_JPEG_QUALITY, quality])
    if ok:
        tmp = path + ".tmp"
        with open(tmp, "wb") as f:
            f.write(buf.tobytes())
        os.replace(tmp, path)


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
        try:
            cap = cv2.VideoCapture(image_path)
            if cap.isOpened():
                n = int(cap.get(cv2.CAP_PROP_FRAME_COUNT) or 0)
                if n > 2:
                    cap.set(cv2.CAP_PROP_POS_FRAMES, n // 3)
                    ret, f = cap.read()
                    if ret and f is not None and float(f.mean()) >= 10.0:
                        bgr = f
                cap.release()
        except Exception:
            pass

    if bgr is None:
        from PIL import Image

        with Image.open(image_path) as im:
            if getattr(im, "is_animated", False):
                im.seek(0)
                if getattr(im, "n_frames", 1) > 2:
                    arr0 = np.array(im.convert("RGB"))
                    if float(arr0.mean()) < 10.0:
                        im.seek(im.n_frames // 3)
            rgb = np.array(im.convert("RGB"))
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
    if max_dim > 1600:
        scale = 1600.0 / float(max_dim)
        tw, th = max(1, int(round(w * scale))), max(1, int(round(h * scale)))
        return cv2.resize(orig_bgr, (tw, th), interpolation=cv2.INTER_AREA)
    return orig_bgr


def build_color_grid_rgb(rgb, cols: int = 24, rows: int = 14, target_aspect: float = 16.0 / 9.0) -> dict:
    import cv2

    h, w = rgb.shape[:2]
    cur_aspect = w / float(max(1, h))
    if cur_aspect > target_aspect * 1.02:
        nw = max(1, int(round(h * target_aspect)))
        x0 = (w - nw) // 2
        cropped = rgb[:, x0 : x0 + nw]
    elif cur_aspect < target_aspect * 0.98:
        nh = max(1, int(round(w / target_aspect)))
        y0 = (h - nh) // 2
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


def _fast_guided_filter(guide_f32, src_f32, radius: int = 4, eps: float = 1e-4):
    import cv2

    k = (2 * radius + 1, 2 * radius + 1)
    mean_I = cv2.boxFilter(guide_f32, cv2.CV_32F, k)
    mean_p = cv2.boxFilter(src_f32, cv2.CV_32F, k)
    mean_Ip = cv2.boxFilter(guide_f32 * src_f32, cv2.CV_32F, k)
    cov_Ip = mean_Ip - mean_I * mean_p
    mean_II = cv2.boxFilter(guide_f32 * guide_f32, cv2.CV_32F, k)
    var_I = mean_II - mean_I * mean_I
    a = cov_Ip / (var_I + eps)
    b = mean_p - a * mean_I
    mean_a = cv2.boxFilter(a, cv2.CV_32F, k)
    mean_b = cv2.boxFilter(b, cv2.CV_32F, k)
    return mean_a * guide_f32 + mean_b


def refine_alpha_and_decontaminate(work_bgr, raw_alpha_f32):
    """
    Studio-grade post-processing on the neural segmentation matte:
      1. Clean faint detached background smudges while preserving intentional props (ice shards, pets).
      2. Snap semi-transparent hair/clothing fringes tightly onto real image edges via guided filter.
      3. Crush imperceptible <0.07 haze to 0 (zero drop-shadow / sticker-outline artifacts!) and
         boost >0.91 core cleanly to 1.0.
      4. Color-decontaminate semi-transparent edge pixels using nearest solid foreground RGB
         so cutouts floating over any background have ZERO dark/colored fringe halos!
    """
    import numpy as np
    import cv2

    h, w = work_bgr.shape[:2]
    a = np.clip(raw_alpha_f32.astype(np.float32), 0.0, 1.0)

    # 1) Remove tiny/faint detached smudge blobs while retaining strong subject + nearby props
    bin_soft = (a > 0.16).astype(np.uint8)
    num_l, labels, stats, _ = cv2.connectedComponentsWithStats(bin_soft, connectivity=8)
    if num_l > 2:
        areas = stats[1:, cv2.CC_STAT_AREA]
        max_area = int(areas.max()) if areas.size else 0
        min_keep_area = max(64, int(w * h * 0.0018))
        keep_mask = np.zeros((h, w), dtype=np.float32)
        for idx in range(1, num_l):
            area = int(stats[idx, cv2.CC_STAT_AREA])
            if area >= max_area * 0.12:
                keep_mask[labels == idx] = 1.0
                continue
            if area < min_keep_area:
                continue
            comp = labels == idx
            peak = float(a[comp].max())
            mean_c = float(a[comp].mean())
            # Keep solid intentional floating elements (e.g. ice shards, roses, pets), drop wispy haze
            if peak >= 0.78 and mean_c >= 0.42:
                keep_mask[comp] = 1.0
        if keep_mask.max() > 0.5:
            # Smoothly feather the keep mask so kept components never get hard-clipped
            keep_mask = cv2.dilate(keep_mask, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (9, 9)))
            keep_mask = cv2.GaussianBlur(keep_mask, (7, 7), 0)
            a = a * keep_mask

    # 2) Edge-guided matting ONLY inside the narrow silhouette fringe band (preserves solid core!)
    edge_band = ((a > 0.04) & (a < 0.96)).astype(np.uint8)
    if int(edge_band.sum()) > 100:
        edge_dil = cv2.dilate(edge_band, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (7, 7)))
        edge_w = cv2.GaussianBlur(edge_dil.astype(np.float32), (5, 5), 0)
        guide = cv2.cvtColor(work_bgr, cv2.COLOR_BGR2GRAY).astype(np.float32) / 255.0
        guided = np.clip(_fast_guided_filter(guide, a, radius=4, eps=1.2e-4), 0.0, 1.0)
        a = a * (1.0 - 0.65 * edge_w) + guided * (0.65 * edge_w)

    # 3) Clean S-curve matte tightening: zero invisible background haze, crisp solid core
    a = np.clip((a - 0.07) / 0.85, 0.0, 1.0)
    # Slight smooth contrast in mid-tones while preserving fine antialiased hair strands
    a = np.where(a < 0.5, 0.5 * np.power(2.0 * a, 1.12), 1.0 - 0.5 * np.power(2.0 * (1.0 - a), 1.12))
    a = np.clip(a, 0.0, 1.0)

    # 4) Foreground RGB decontamination on semi-transparent fringe pixels (half-res bleed -> 4x faster, zero halo!)
    out_bgr = work_bgr.copy()
    solid = a > 0.82
    fringe = (a > 0.02) & (a <= 0.82)
    if int(solid.sum()) > 200 and int(fringe.sum()) > 40:
        hw, hh = max(1, w // 2), max(1, h // 2)
        fg_only = np.where(solid[..., None], work_bgr, 0)
        fg_s = cv2.resize(fg_only, (hw, hh), interpolation=cv2.INTER_AREA).astype(np.float32)
        ws = cv2.resize(solid.astype(np.float32), (hw, hh), interpolation=cv2.INTER_AREA)
        num_s = cv2.GaussianBlur(fg_s, (7, 7), 0)
        den_s = cv2.GaussianBlur(ws, (7, 7), 0)[..., None]
        est_s = np.where(den_s > 0.05, num_s / np.maximum(den_s, 1e-4), fg_s)
        est_fg = cv2.resize(est_s, (w, h), interpolation=cv2.INTER_LINEAR)
        valid = cv2.resize((den_s[..., 0] > 0.05).astype(np.float32), (w, h), interpolation=cv2.INTER_LINEAR) > 0.25
        blend = np.clip((0.82 - a) / 0.72, 0.0, 0.78)[..., None]
        mix = np.where((fringe & valid)[..., None], work_bgr.astype(np.float32) * (1.0 - blend) + est_fg * blend, work_bgr.astype(np.float32))
        out_bgr = np.clip(mix, 0, 255).astype(np.uint8)

    alpha_u8 = np.clip(np.round(a * 255.0), 0, 255).astype(np.uint8)
    return out_bgr, alpha_u8


def segment_rmbg14_fast(rgb, model_path: str):
    import numpy as np
    import cv2
    import onnxruntime as ort

    h, w = rgb.shape[:2]
    # RMBG-1.4 (IS-Net 1024x1024) normalization: mean=0.5, std=1.0
    inp = cv2.resize(rgb, (1024, 1024), interpolation=cv2.INTER_LINEAR).astype(np.float32) / 255.0 - 0.5
    inp = np.transpose(inp, (2, 0, 1))[None, ...]

    opts = ort.SessionOptions()
    opts.intra_op_num_threads = max(4, min(6, (os.cpu_count() or 4) // 2 or 4))
    opts.inter_op_num_threads = 1
    opts.graph_optimization_level = ort.GraphOptimizationLevel.ORT_ENABLE_ALL
    opts.log_severity_level = 3
    sess = ort.InferenceSession(model_path, sess_options=opts, providers=["CPUExecutionProvider"])
    pred = sess.run(None, {sess.get_inputs()[0].name: inp})[0][0, 0]

    pmin, pmax = float(pred.min()), float(pred.max())
    pred = (pred - pmin) / (pmax - pmin) if (pmax - pmin) > 1e-6 else np.zeros_like(pred)
    mask = cv2.resize(pred, (w, h), interpolation=cv2.INTER_LINEAR)
    return mask, "rmbg14-q8"


def segment_u2netp_fast(rgb, model_path: str):
    import numpy as np
    import cv2

    cv2.setNumThreads(max(4, min(8, os.cpu_count() or 4)))
    h, w = rgb.shape[:2]
    inp = cv2.resize(rgb, (320, 320), interpolation=cv2.INTER_AREA).astype(np.float32) / 255.0
    inp = (inp - np.array([0.485, 0.456, 0.406], np.float32)) / np.array([0.229, 0.224, 0.225], np.float32)
    inp = np.transpose(inp, (2, 0, 1))[None, ...]

    method = "u2netp-dnn"
    try:
        net = cv2.dnn.readNetFromONNX(model_path)
        net.setInput(inp)
        pred = net.forward()[0, 0]
    except Exception:
        import onnxruntime as ort

        opts = ort.SessionOptions()
        opts.intra_op_num_threads = max(4, min(8, os.cpu_count() or 4))
        opts.log_severity_level = 3
        sess = ort.InferenceSession(model_path, sess_options=opts, providers=["CPUExecutionProvider"])
        pred = sess.run(None, {sess.get_inputs()[0].name: inp})[0][0, 0]
        method = "u2netp-ort"

    pmin, pmax = float(pred.min()), float(pred.max())
    pred = (pred - pmin) / (pmax - pmin) if (pmax - pmin) > 1e-6 else np.zeros_like(pred)
    mask = cv2.resize(pred, (w, h), interpolation=cv2.INTER_LINEAR)
    return mask, method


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
    smooth = cv2.bilateralFilter(gray, 7, 45, 45)
    inv = 255 - smooth
    k = max(11, int(round(w * 0.016)) | 1)
    blur = cv2.GaussianBlur(inv, (k, k), 0)
    dodge = cv2.divide(smooth, np.maximum(1, 255 - blur), scale=256.0)

    # Multi-scale fine ink linework (DoG + Canny contour)
    g1 = cv2.GaussianBlur(smooth.astype(np.float32), (0, 0), 0.9)
    g2 = cv2.GaussianBlur(smooth.astype(np.float32), (0, 0), 2.1)
    dog = np.clip((g1 - g2) * 4.2, -40.0, 40.0)
    dog_ink = np.clip(255.0 - np.maximum(0.0, -dog) * 5.5, 0.0, 255.0).astype(np.uint8)
    edges = cv2.Canny(smooth, 48, 132)
    edges_inv = 255 - edges

    return (
        dodge.astype(np.float32) * 0.58
        + dog_ink.astype(np.float32) * 0.24
        + edges_inv.astype(np.float32) * 0.18
    )


def make_sketch_bgr(work_bgr, alpha_mask=None, precomputed_base=None):
    import numpy as np
    import cv2

    h, w = work_bgr.shape[:2]
    combined = precomputed_base if precomputed_base is not None else make_sketch_base(work_bgr)

    # Subject-aware sketch emphasis: crisp high-contrast artist ink on foreground subject,
    # softer airy pencil paper tone on the background!
    if alpha_mask is not None and alpha_mask.shape[:2] == (h, w):
        af = alpha_mask.astype(np.float32) / 255.0
        sil = cv2.Canny((af * 255.0).astype(np.uint8), 80, 180)
        sil = cv2.dilate(sil, np.ones((2, 2), np.uint8), iterations=1).astype(np.float32) / 255.0
        fg_t = np.clip(combined / 255.0, 0.0, 1.0)
        fg_crisp = np.power(fg_t, 1.18)
        bg_soft = 0.20 + 0.80 * fg_t
        t = bg_soft * (1.0 - af) + fg_crisp * af
        t = np.clip(t - sil * 0.45, 0.0, 1.0)
    else:
        t = np.clip(combined / 255.0, 0.0, 1.0)

    paper = np.zeros_like(work_bgr, dtype=np.float32)
    # Warm fine-art paper in BGR order (R=245, G=242, B=235; graphite ink R=24, G=26, B=34)
    paper[..., 0] = 34 + t * (235 - 34)
    paper[..., 1] = 26 + t * (242 - 26)
    paper[..., 2] = 24 + t * (245 - 24)
    return np.clip(paper, 0, 255).astype(np.uint8)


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

    h, w = alpha_mask.shape[:2]
    bin_m = (alpha_mask > 135).astype(np.uint8)
    total_px = int(bin_m.sum())
    if total_px < 100:
        return {"x": 0.22, "y": 0.12, "w": 0.56, "h": 0.76, "cx": 0.50, "cy": 0.48, "coverage": 0.0}

    # Filter out tiny isolated corner specks when computing the visual bounding box & focal center
    use_m = bin_m
    num_l, labels, stats, _ = cv2.connectedComponentsWithStats(bin_m, connectivity=8)
    if num_l > 2:
        areas = stats[1:, cv2.CC_STAT_AREA]
        max_a = int(areas.max())
        kept = np.zeros_like(bin_m)
        for idx in range(1, num_l):
            if int(stats[idx, cv2.CC_STAT_AREA]) >= max(120, int(max_a * 0.08)):
                kept[labels == idx] = 1
        if int(kept.sum()) >= 100:
            use_m = kept

    ys, xs = np.where(use_m > 0)
    # Use tight 1st/99th percentile bounds so thin stray hairs never inflate the HUD reticle
    x0 = int(np.percentile(xs, 1.0))
    x1 = int(np.percentile(xs, 99.0))
    y0 = int(np.percentile(ys, 1.0))
    y1 = int(np.percentile(ys, 99.0))
    # True weighted center-of-mass with subtle upper-body bias for tall portraits (locks onto face/torso!)
    cx = float(xs.mean()) / float(w)
    cy = float(ys.mean()) / float(h)
    bh_norm = max(0.08, (y1 - y0 + 1) / float(h))
    if bh_norm >= 0.52 and (y1 / float(h)) >= 0.82:
        cy = clamp01(y0 / float(h) + bh_norm * 0.36)
    cov = float(total_px) / float(max(1, w * h))
    return {
        "x": round(x0 / float(w), 4),
        "y": round(y0 / float(h), 4),
        "w": round(max(0.08, (x1 - x0 + 1) / float(w)), 4),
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
) -> dict:
    # ZERO heavy imports before cache lookup!
    if not image_path or not os.path.isfile(image_path):
        return {"ok": False, "error": "Image not found"}

    st = os.stat(image_path)
    aspect_tag = f"{target_aspect:.2f}"
    key_raw = f"{os.path.abspath(image_path).lower()}|{st.st_size}|{int(st.st_mtime)}|{aspect_tag}|v5"
    key = hashlib.sha1(key_raw.encode("utf-8")).hexdigest()[:16]

    cdir = cache_dir()
    meta_path = os.path.join(cdir, key + ".json")
    frame_path = os.path.join(cdir, key + "_frame.jpg")
    cutout_path = os.path.join(cdir, key + "_cutout.webp")
    sketch_path = os.path.join(cdir, key + "_sketch.jpg")

    if (
        os.path.isfile(meta_path)
        and os.path.isfile(frame_path)
        and os.path.isfile(cutout_path)
        and os.path.isfile(sketch_path)
    ):
        try:
            with open(meta_path, "r", encoding="utf-8") as f:
                cached = json.load(f)
            if cached.get("cvMetrics") and cached.get("colorGrid"):
                ranked = score_transitions(
                    cached["cvMetrics"],
                    title=title,
                    tags=tags,
                    is_animated=is_animated,
                    recent=recent,
                    source_path=image_path,
                )
                out = dict(cached)
                out.update(ranked)
                out["ok"] = True
                out["cached"] = True
                if old_path and os.path.isfile(old_path):
                    old_grid = build_color_grid_from_path(old_path, target_aspect)
                    if old_grid:
                        out["oldColorGrid"] = old_grid
                return out
        except Exception:
            pass

    # Ultra-fast grid-only path for Sand transitions (~25ms, skips neural segmentation!)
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
            "width": orig_w,
            "height": orig_h,
            "colorGrid": cgrid,
        }
        if old_path and os.path.isfile(old_path):
            old_grid = build_color_grid_from_path(old_path, target_aspect)
            if old_grid:
                out["oldColorGrid"] = old_grid
        return out

    # Cache miss: now import OpenCV + NumPy (no PIL needed on fast path!)
    import numpy as np
    import cv2

    orig_bgr, orig_w, orig_h, is_gif = load_source_bgr(image_path)
    orig_rgb = cv2.cvtColor(orig_bgr, cv2.COLOR_BGR2RGB)
    pixel_art_score = detect_pixel_art(orig_rgb, is_gif)

    work_bgr = prepare_working_bgr(orig_bgr, is_gif, pixel_art_score)
    work_rgb = cv2.cvtColor(work_bgr, cv2.COLOR_BGR2RGB)
    fh, fw = work_bgr.shape[:2]

    # Prefer RMBG-1.4 (1024x1024 studio segmentation for anime & photo), fallback to u2netp -> GrabCut
    rmbg_path = os.path.join(models_dir(), "rmbg14_q8.onnx")
    if not (os.path.isfile(rmbg_path) and os.path.getsize(rmbg_path) > 20_000_000):
        rmbg_path = ensure_rmbg14() if allow_download else ""

    u2_path = os.path.join(models_dir(), "u2netp.onnx")
    if not rmbg_path and not (os.path.isfile(u2_path) and os.path.getsize(u2_path) > 1_000_000):
        u2_path = ensure_u2netp() if allow_download else ""

    method = "opencv"
    raw_alpha_f = None
    # Overlap sketch linework + colorGrid + frame JPEG encode IN PARALLEL with RMBG-1.4 inference!
    with concurrent.futures.ThreadPoolExecutor(max_workers=3) as bg_ex:
        fut_sketch = bg_ex.submit(make_sketch_base, work_bgr)
        fut_grid = bg_ex.submit(build_color_grid_rgb, work_rgb, 24, 14, target_aspect)
        fut_frame = bg_ex.submit(save_jpg_fast, frame_path, work_bgr, 90)
        if rmbg_path:
            try:
                raw_alpha_f, method = segment_rmbg14_fast(work_rgb, rmbg_path)
            except Exception:
                raw_alpha_f = None
        if raw_alpha_f is None and u2_path:
            try:
                raw_alpha_f, method = segment_u2netp_fast(work_rgb, u2_path)
            except Exception:
                raw_alpha_f = None
        sketch_base = fut_sketch.result()
        color_grid = fut_grid.result()
        fut_frame.result()

    if raw_alpha_f is not None:
        clean_bgr, alpha = refine_alpha_and_decontaminate(work_bgr, raw_alpha_f)
    else:
        alpha = segment_opencv_fallback(work_rgb)
        clean_bgr = work_bgr

    bgra = np.dstack([clean_bgr, alpha])
    sketch_bgr = make_sketch_bgr(work_bgr, alpha, precomputed_base=sketch_base)

    # Encode 1600px cutout as compact 14x-smaller RGBA WebP (exact lossless alpha!) + sketch JPEG in parallel
    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as ex:
        f2 = ex.submit(save_webp_alpha_fast, cutout_path, bgra, 92)
        f3 = ex.submit(save_jpg_fast, sketch_path, sketch_bgr, 88)
        f2.result()
        f3.result()

    bbox = compute_bbox(alpha)
    accent = extract_accent_hex(work_rgb, alpha)
    cv_metrics = extract_cv_metrics(work_rgb, alpha, bbox, pixel_art_score)
    ranked = score_transitions(
        cv_metrics,
        title=title,
        tags=tags,
        is_animated=is_animated,
        recent=recent,
        source_path=image_path,
    )

    cache_record = {
        "ok": True,
        "cached": False,
        "method": method,
        "sourcePath": os.path.abspath(image_path),
        "framePath": frame_path,
        "cutoutPath": cutout_path,
        "sketchPath": sketch_path,
        "width": orig_w,
        "height": orig_h,
        "frameWidth": int(fw),
        "frameHeight": int(fh),
        "bbox": bbox,
        "subjectScore": cv_metrics.get("subject_score", 0.0),
        "accent": accent,
        "colorGrid": color_grid,
        "cvMetrics": cv_metrics,
        "recommendedTransition": ranked["recommendedTransition"],
        "recommendedReason": ranked["recommendedReason"],
        "recommendations": ranked["recommendations"],
    }
    try:
        with open(meta_path, "w", encoding="utf-8") as f:
            json.dump(cache_record, f)
    except Exception:
        pass
    prune_cache(key)

    result = dict(cache_record)
    if old_path and os.path.isfile(old_path):
        old_grid = build_color_grid_from_path(old_path, target_aspect)
        if old_grid:
            result["oldColorGrid"] = old_grid
    return result


def _try_printwindow_wpe():
    """Capture Wallpaper Engine's live child HWND directly (zero YASB bar / zero app windows!)."""
    try:
        import ctypes
        import ctypes.wintypes as wintypes
        from PIL import Image

        user32 = ctypes.windll.user32
        gdi32 = ctypes.windll.gdi32
        try:
            user32.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))
        except Exception:
            pass
        found = []
        WNDENUMPROC = ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HWND, wintypes.LPARAM)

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
                    found.append((w * h, int(hwnd), w, h))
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
        _, hwnd, w, h = found[0]

        hwnd_dc = user32.GetDC(hwnd)
        mem_dc = gdi32.CreateCompatibleDC(hwnd_dc)
        bmp = gdi32.CreateCompatibleBitmap(hwnd_dc, w, h)
        old_bmp = gdi32.SelectObject(mem_dc, bmp)
        ok = user32.PrintWindow(hwnd, mem_dc, 2)  # PW_RENDERFULLCONTENT
        if not ok:
            ok = user32.PrintWindow(hwnd, mem_dc, 0)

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

        gdi32.SelectObject(mem_dc, old_bmp)
        gdi32.DeleteObject(bmp)
        gdi32.DeleteDC(mem_dc)
        user32.ReleaseDC(hwnd, hwnd_dc)

        if not ok or lines == 0:
            return None
        im = Image.frombuffer("RGBA", (w, h), bytes(buf), "raw", "BGRA", 0, 1).convert("RGB")
        # Quick non-black check on tiny thumbnail
        probe = im.resize((24, 14), Image.Resampling.BOX).tobytes()
        avg = sum(probe) / float(max(1, len(probe)))
        if avg <= 6.0:
            return None
        return im
    except Exception:
        return None


def _try_windows_static_wallpaper():
    """Read Windows' actual static wallpaper file (Registry or TranscodedWallpaper) — ZERO top bar, ZERO open apps!"""
    try:
        import winreg
        from PIL import Image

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
                    return im.convert("RGB")
            except Exception:
                continue
    except Exception:
        pass
    return None


def cmd_capture(out_path: str, bbox_str: str = "") -> dict:
    from PIL import Image, ImageGrab

    try:
        os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
        # 1) Prefer direct WPELiveWallpaper capture when WE is active (zero YASB bar, zero open apps!)
        # 2) Otherwise read Windows' real static wallpaper directly from Registry / TranscodedWallpaper!
        #    Only fall back to ImageGrab if neither exists (eliminates YASB top bar & open-window ghosts!).
        img = _try_printwindow_wpe()
        if img is None:
            img = _try_windows_static_wallpaper()
        if img is None:
            bbox = None
            if bbox_str:
                parts = [int(round(float(x))) for x in bbox_str.split(",") if x.strip()]
                if len(parts) == 4 and parts[2] > 0 and parts[3] > 0:
                    bbox = (parts[0], parts[1], parts[0] + parts[2], parts[1] + parts[3])
            if bbox is not None:
                img = ImageGrab.grab(bbox=bbox, all_screens=True)
            else:
                img = ImageGrab.grab()
        tmp_path = out_path + ".tmp"
        img.save(tmp_path, format="JPEG", quality=88)
        os.replace(tmp_path, out_path)
        # Sample 24x14 true pixel RGB grid directly in memory (+1ms, zero cv2/numpy import, zero deprecation warnings!)
        small = img.convert("RGB").resize((24, 14), Image.Resampling.BOX)
        raw = small.tobytes()
        colors = [f"#{raw[i]:02X}{raw[i + 1]:02X}{raw[i + 2]:02X}" for i in range(0, len(raw), 3)]
        return {
            "ok": True,
            "path": os.path.abspath(out_path),
            "width": img.width,
            "height": img.height,
            "colorGrid": {"cols": 24, "rows": 14, "colors": colors},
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


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--prepare", default="", help="Path to wallpaper image/gif to segment & analyze")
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
    parser.add_argument("--grid", default="", help="Standalone 24x14 colorGrid extraction for an image")
    args = parser.parse_args()

    try:
        recent_list = [s.strip() for s in args.recent.split(",") if s.strip()] if args.recent else []
        if args.prepare:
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
            )
        elif args.capture:
            res = cmd_capture(args.capture, bbox_str=args.bbox)
        elif args.grid:
            res = cmd_grid(args.grid, target_aspect=max(0.5, min(4.0, args.aspect)))
        else:
            res = {"ok": False, "error": "Specify --prepare, --capture, or --grid"}
    except Exception as ex:
        res = {"ok": False, "error": str(ex)}

    sys.stdout.write(json.dumps(res, ensure_ascii=True))


if __name__ == "__main__":
    main()
