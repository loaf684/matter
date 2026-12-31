#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float uProgress;
    float uMode;
    float uLiveReveal;
    float uHasOld;
    float uHasCutout;
    float uHasSketch;
    vec2 uResolution;
    vec4 uBbox;       // (x, y, w, h) normalized stage coordinates
    vec2 uFocal;      // (cx, cy) normalized stage coordinates
    vec4 uAccent;
    vec4 uPaperColor; // default warm paper #F1EBDC
    vec4 uInkColor;   // default graphite ink #1B1824
};

layout(binding = 1) uniform sampler2D oldTex;
layout(binding = 2) uniform sampler2D newTex;
layout(binding = 3) uniform sampler2D cutoutTex;
layout(binding = 4) uniform sampler2D sketchTex;

const float PI = 3.14159265359;

float clamp01(float v) { return clamp(v, 0.0, 1.0); }
float easeOutCubic(float x) { float t = clamp01(x); return 1.0 - pow(1.0 - t, 3.0); }
float easeInOutCubic(float x) {
    float t = clamp01(x);
    return t < 0.5 ? (4.0 * t * t * t) : (1.0 - pow(-2.0 * t + 2.0, 3.0) * 0.5);
}
float easeOutBack(float x) {
    float t = clamp01(x);
    float c1 = 1.70158, c3 = c1 + 1.0;
    return 1.0 + c3 * pow(t - 1.0, 3.0) + c1 * pow(t - 1.0, 2.0);
}

float hash12(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

float vnoise(vec2 p) {
    vec2 i = floor(p);
    vec2 f = fract(p);
    vec2 u = f * f * (3.0 - 2.0 * f);
    return mix(
        mix(hash12(i), hash12(i + vec2(1.0, 0.0)), u.x),
        mix(hash12(i + vec2(0.0, 1.0)), hash12(i + vec2(1.0, 1.0)), u.x),
        u.y
    );
}

vec3 sampleOld(vec2 uv) {
    if (uHasOld < 0.5) return vec3(0.035, 0.043, 0.067);
    return texture(oldTex, clamp(uv, 0.001, 0.999)).rgb;
}

vec3 sampleNew(vec2 uv) {
    return texture(newTex, clamp(uv, 0.001, 0.999)).rgb;
}

// Sample cutout premultiplied RGBA -> returns straight (rgb, alpha), or analytic subject oval fallback
vec4 sampleCutout(vec2 uv) {
    if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0)
        return vec4(0.0);
    if (uHasCutout > 0.5) {
        vec4 s = texture(cutoutTex, uv);
        vec3 rgb = (s.a > 0.003) ? (s.rgb / s.a) : vec3(0.0);
        return vec4(clamp(rgb, 0.0, 1.0), clamp01(s.a));
    }
    // Graceful analytic rounded-oval fallback around uBbox if cutout wasn't cached
    vec2 c = uBbox.xy + uBbox.zw * 0.5;
    vec2 r = max(vec2(0.12), uBbox.zw * 0.48);
    float d = length((uv - c) / r);
    float a = smoothstep(1.02, 0.92, d);
    vec3 rgb = (uLiveReveal > 0.5) ? sampleOld(uv) : sampleNew(uv);
    return vec4(rgb, a);
}

// 8-tap radial alpha dilation for crisp sticker border & silhouette outline
float dilatedCutoutAlpha(vec2 uv, float radiusPx) {
    vec2 texel = radiusPx / max(vec2(1.0), uResolution);
    float m = sampleCutout(uv).a;
    const vec2 dirs[8] = vec2[8](
        vec2(1.0, 0.0), vec2(-1.0, 0.0), vec2(0.0, 1.0), vec2(0.0, -1.0),
        vec2(0.7071, 0.7071), vec2(-0.7071, 0.7071), vec2(0.7071, -0.7071), vec2(-0.7071, -0.7071)
    );
    for (int i = 0; i < 8; i++) {
        m = max(m, sampleCutout(uv + dirs[i] * texel).a);
    }
    return m;
}

// Sample sketch ink strength (0 = paper, 1 = dark graphite ink) with real-time GPU Sobel fallback!
float sampleInkStrength(vec2 uv) {
    if (uHasSketch > 0.5) {
        vec3 sk = texture(sketchTex, clamp(uv, 0.001, 0.999)).rgb;
        float lum = dot(sk, vec3(0.299, 0.587, 0.114));
        return smoothstep(0.86, 0.22, lum);
    }
    vec2 px = 1.5 / max(vec2(1.0), uResolution);
    vec3 tl = (uLiveReveal > 0.5) ? sampleOld(uv + vec2(-px.x, -px.y)) : sampleNew(uv + vec2(-px.x, -px.y));
    vec3 tc = (uLiveReveal > 0.5) ? sampleOld(uv + vec2(0.0, -px.y))   : sampleNew(uv + vec2(0.0, -px.y));
    vec3 tr = (uLiveReveal > 0.5) ? sampleOld(uv + vec2(px.x, -px.y))  : sampleNew(uv + vec2(px.x, -px.y));
    vec3 ml = (uLiveReveal > 0.5) ? sampleOld(uv + vec2(-px.x, 0.0))   : sampleNew(uv + vec2(-px.x, 0.0));
    vec3 mr = (uLiveReveal > 0.5) ? sampleOld(uv + vec2(px.x, 0.0))    : sampleNew(uv + vec2(px.x, 0.0));
    vec3 bl = (uLiveReveal > 0.5) ? sampleOld(uv + vec2(-px.x, px.y))  : sampleNew(uv + vec2(-px.x, px.y));
    vec3 bc = (uLiveReveal > 0.5) ? sampleOld(uv + vec2(0.0, px.y))    : sampleNew(uv + vec2(0.0, px.y));
    vec3 br = (uLiveReveal > 0.5) ? sampleOld(uv + vec2(px.x, px.y))   : sampleNew(uv + vec2(px.x, px.y));
    vec3 gx = -tl - 2.0 * ml - bl + tr + 2.0 * mr + br;
    vec3 gy = -tl - 2.0 * tc - tr + bl + 2.0 * bc + br;
    float edge = length(gx) + length(gy);
    return smoothstep(0.18, 0.72, edge);
}

// Composite premultiplied foreground (straight rgb, alpha) OVER premultiplied background
vec4 overPremul(vec3 fgRgb, float fgA, vec4 bgPremul) {
    float a = clamp01(fgA);
    return vec4(fgRgb * a + bgPremul.rgb * (1.0 - a), a + bgPremul.a * (1.0 - a));
}

void main() {
    vec2 uv = qt_TexCoord0;
    float p = clamp01(uProgress);
    int mode = int(floor(uMode + 0.5));
    float aspect = uResolution.x / max(1.0, uResolution.y);

    if (p <= 0.0005) {
        fragColor = vec4(sampleOld(uv), 1.0) * qt_Opacity;
        return;
    }
    if (p >= 0.996) {
        if (uLiveReveal > 0.5) fragColor = vec4(0.0);
        else fragColor = vec4(sampleNew(uv), 1.0) * qt_Opacity;
        return;
    }

    vec3 paperBase = (uPaperColor.a > 0.01) ? uPaperColor.rgb : vec3(0.945, 0.922, 0.863);
    vec3 inkBase   = (uInkColor.a > 0.01)   ? uInkColor.rgb   : vec3(0.106, 0.094, 0.141);
    vec3 acc       = uAccent.rgb;

    // ── MODE 0: POP OUT (3D tilted white-bordered sticker pop while bg slides behind!) ──
    if (mode == 0) {
        float popIn = easeOutBack(clamp01(p / 0.30));
        float settle = smoothstep(0.70, 0.96, p);
        float lift = popIn * (1.0 - settle);

        // Background wipes cleanly from left to right behind the hovering subject
        float bgWipeP = easeInOutCubic(clamp01((p - 0.24) / 0.54));
        float slant = 0.06;
        float cutX = bgWipeP * (1.0 + slant) - uv.y * slant;
        float bgReveal = smoothstep(-0.008, 0.008, cutX - uv.x);

        // Subtle old backdrop pushback/dim while lifted
        vec2 oldUv = (uv - 0.5) / (1.0 - lift * 0.035) + 0.5;
        vec3 oldCol = sampleOld(oldUv) * (1.0 - lift * 0.22);
        vec4 bgPremul;
        if (uLiveReveal > 0.5) {
            float oldA = 1.0 - bgReveal;
            bgPremul = vec4(oldCol * oldA, oldA);
        } else {
            vec3 newCol = sampleNew(uv);
            bgPremul = vec4(mix(oldCol, newCol, bgReveal), 1.0);
        }

        // 3D-tilted lifted subject sticker transform anchored on subject focal center
        float sc = 1.0 + 0.095 * lift;
        float tilt = sin(clamp01(p / 0.85) * PI) * 0.065 * (1.0 - settle);
        float liftY = -0.028 * lift;
        vec2 rel = uv - uFocal - vec2(0.0, liftY);
        // Subtle 3D perspective keystone foreshortening
        float persp = 1.0 + rel.x * lift * 0.16;
        vec2 aRel = vec2(rel.x * aspect, rel.y) * persp / sc;
        float ca = cos(tilt), sa = sin(tilt);
        vec2 rRel = mat2(ca, -sa, sa, ca) * aRel;
        vec2 subUv = uFocal + vec2(rRel.x / aspect, rRel.y);

        // Grounded soft drop shadow offset down-right
        vec2 shUv = subUv - vec2(0.016, 0.028) * lift;
        float shA = (
            dilatedCutoutAlpha(shUv, 14.0 * lift) * 0.5 +
            dilatedCutoutAlpha(shUv + vec2(0.006, 0.010) * lift, 22.0 * lift) * 0.5
        ) * 0.58 * lift;
        float subOpacity = smoothstep(0.02, 0.12, p) * (uLiveReveal > 0.5 ? (1.0 - smoothstep(0.84, 0.97, p)) : 1.0);

        bgPremul = overPremul(vec3(0.0), shA * subOpacity, bgPremul);

        // Crisp die-cut white vinyl sticker border around cutout silhouette!
        float borderPx = 8.5 * lift;
        float outerA = (borderPx > 0.4) ? dilatedCutoutAlpha(subUv, borderPx) : 0.0;
        vec4 cut = sampleCutout(subUv);
        float rimA = clamp01(outerA - cut.a) * smoothstep(0.02, 0.20, lift);
        // Subtle glossy sheen across lifted sticker
        float gloss = smoothstep(0.25, 0.0, abs((uv.x + uv.y * 0.6) - (0.3 + p * 1.1))) * 0.16 * lift;
        vec3 stickerCol = mix(vec3(0.985, 0.985, 0.99), acc, 0.06);

        vec4 outP = overPremul(stickerCol, rimA * subOpacity, bgPremul);
        outP = overPremul(cut.rgb + vec3(gloss), cut.a * subOpacity, outP);
        fragColor = outP * qt_Opacity;
        return;
    }

    // ── MODE 1: PUNCH IN (subject silhouette opens as a portal & zooms camera through!) ──
    if (mode == 1) {
        float openP = easeOutCubic(clamp01(p / 0.34));
        float zoomP = easeInOutCubic(clamp01((p - 0.18) / 0.72));
        float settle = smoothstep(0.82, 0.98, p);

        // Camera zooms and slightly rolls through the subject portal toward uFocal
        float portalScale = mix(1.0, 4.6, pow(zoomP, 1.85));
        float roll = sin(zoomP * PI) * 0.11;
        vec2 dv = vec2((uv.x - uFocal.x) * aspect, uv.y - uFocal.y);
        float ca = cos(roll), sa = sin(roll);
        vec2 rdv = (mat2(ca, -sa, sa, ca) * dv) / portalScale;
        vec2 portalUv = uFocal + vec2(rdv.x / aspect, rdv.y);

        // Cutout silhouette in zoomed portal space forms the expanding aperture hole
        float holeA = sampleCutout(portalUv).a * openP;
        // Guarantee complete screen clearance as zoom finishes
        float fullClear = smoothstep(0.76, 0.94, p);
        float portalOpen = clamp01(max(holeA, fullClear));

        // Old wallpaper rushes past the camera edges with zoom scale
        vec3 oldCol = sampleOld(portalUv) * (1.0 - zoomP * 0.35);
        // Subtle radial zoom trail on old edges
        vec2 trailUv = uFocal + (portalUv - uFocal) * 0.96;
        oldCol = mix(oldCol, sampleOld(trailUv), zoomP * 0.35);

        // Luminous portal rim around the cutout silhouette!
        float rimOuter = dilatedCutoutAlpha(portalUv, 6.0 * (1.0 - settle) + 1.5);
        float rimBand = clamp01(rimOuter - holeA) * openP * (1.0 - fullClear);
        vec3 rimCol = mix(acc, vec3(1.0), 0.45);

        if (uLiveReveal > 0.5) {
            float oldA = 1.0 - portalOpen;
            vec4 bg = vec4(oldCol * oldA, oldA);
            bg = overPremul(rimCol, rimBand * 0.92, bg);
            fragColor = bg * qt_Opacity;
        } else {
            // New wallpaper approaches from slightly zoomed-out depth into 1:1
            float newScale = mix(1.16, 1.0, easeOutCubic(clamp01((p - 0.15) / 0.85)));
            vec2 newUv = uFocal + (uv - uFocal) / newScale;
            vec3 newCol = sampleNew(newUv);
            vec3 rgb = mix(oldCol, newCol, portalOpen);
            rgb = mix(rgb, rimCol, rimBand * 0.92);
            fragColor = vec4(rgb, 1.0) * qt_Opacity;
        }
        return;
    }

    // ── MODE 2: TAPE (crepe painter's tape strips lay over subject & diagonal bg, then peel back!) ──
    if (mode == 2) {
        // Diagonal strip coordinates (angled 28 degrees)
        float ang = -0.48;
        float ca = cos(ang), sa = sin(ang);
        vec2 ruv = mat2(ca, -sa, sa, ca) * vec2((uv.x - 0.5) * aspect, uv.y - 0.5);
        float stripCount = 7.0;
        float sCoord = (ruv.y + 0.85) * stripCount * 0.62;
        float sIdx = floor(sCoord);
        float sLocal = fract(sCoord); // 0..1 across tape width
        float rnd = hash12(vec2(sIdx, 14.3));
        float along = clamp01((ruv.x + 0.95) / 1.90); // 0..1 along tape length

        // Alternate strip peel direction for physical rhythm
        float dirAlong = (mod(sIdx, 2.0) < 0.5) ? along : (1.0 - along);
        float tDelay = clamp01((sIdx + 1.0) / (stripCount + 2.0)) * 0.24 + rnd * 0.08;
        // Phase A: tape lays down across old wallpaper (0..0.44); Phase B: tape peels back revealing new (0.34..0.94)
        float layP = easeOutCubic(clamp01((p - tDelay * 0.65) / 0.34));
        float peelP = easeInOutCubic(clamp01((p - 0.32 - tDelay) / 0.54));

        // Subtle jagged torn crepe edge at tape ends
        float tear = (vnoise(vec2(sLocal * 22.0, sIdx * 7.1)) - 0.5) * 0.03;
        float laid = smoothstep(layP + tear + 0.01, layP + tear - 0.01, dirAlong);
        float peeled = smoothstep(peelP + tear + 0.01, peelP + tear - 0.01, dirAlong);

        // Tape exists where laid AND not yet peeled, with crisp narrow gap between adjacent strips
        float gapMask = smoothstep(0.025, 0.055, sLocal) * smoothstep(0.975, 0.945, sLocal);
        float onTape = clamp01(laid * (1.0 - peeled)) * gapMask;

        // Subject masking outline highlight appears during Phase A
        float subMask = sampleCutout(uv).a;
        float subOutline = clamp01(dilatedCutoutAlpha(uv, 5.0) - subMask);
        float subOutlineVis = subOutline * smoothstep(0.05, 0.22, p) * (1.0 - smoothstep(0.55, 0.78, p));

        // Revealed area is everything peeled (guaranteed 1.0 by p >= 0.96)
        float reveal = clamp01(max(peeled, smoothstep(0.88, 0.97, p)));

        // Crepe paper fiber texture + curl crease highlight right at peel front!
        float crepe = vnoise(vec2(ruv.x * 90.0, ruv.y * 28.0)) * 0.08 + vnoise(vec2(ruv.x * 16.0, ruv.y * 240.0)) * 0.05;
        vec3 tapeCol = mix(paperBase, vec3(0.95, 0.91, 0.79), 0.55) - vec3(crepe);
        float curlDist = abs(dirAlong - peelP);
        float curlBand = smoothstep(0.065, 0.0, curlDist) * step(0.01, peelP) * step(peelP, 0.99) * gapMask;
        vec3 curlCol = mix(tapeCol * 1.14, vec3(1.0), 0.35);

        // Directional cast shadow right beside the peeling tape crease
        float shadowDist = (dirAlong - peelP);
        float castSh = smoothstep(0.045, 0.0, shadowDist) * step(0.0, shadowDist) * step(0.01, peelP) * step(peelP, 0.99) * gapMask * 0.38;

        vec3 oldCol = sampleOld(uv);
        vec4 bgPremul;
        if (uLiveReveal > 0.5) {
            float oldA = 1.0 - reveal;
            bgPremul = vec4(oldCol * oldA, oldA);
        } else {
            bgPremul = vec4(mix(oldCol, sampleNew(uv), reveal), 1.0);
        }

        // Apply cast shadow, tape strip, curl highlight, and subject-masking tape outline
        bgPremul = overPremul(vec3(0.0), castSh, bgPremul);
        bgPremul = overPremul(tapeCol, onTape * 0.96, bgPremul);
        bgPremul = overPremul(curlCol, curlBand * 0.90, bgPremul);
        bgPremul = overPremul(mix(paperBase, acc, 0.35), subOutlineVis * 0.85, bgPremul);
        fragColor = bgPremul * qt_Opacity;
        return;
    }

    // ── MODE 3: COLOURING BOOK (paper -> ink outline trace -> subject cel wash -> bg wash -> photo snap!) ──
    if (mode == 3) {
        vec4 cut = sampleCutout(uv);
        float ink = sampleInkStrength(uv);
        float grain = (vnoise(uv * uResolution * 0.35) - 0.5) * 0.055 + (vnoise(uv * 18.0) - 0.5) * 0.035;
        vec3 paper = clamp(paperBase + vec3(grain), 0.0, 1.0);

        // Stage 1 (0.00 -> 0.30): textured paper sweeps diagonally over old wallpaper
        float diag = (uv.x * 0.68 + uv.y * 0.32);
        float paperWave = smoothstep(diag - 0.10, diag + 0.10, easeOutCubic(clamp01(p / 0.30)) * 1.24 - 0.12);

        // Stage 2 (0.12 -> 0.48): ink outlines trace onto the paper progressively (subject first!)
        float inkDelay = mix(0.22 + diag * 0.18, 0.08 + length(uv - uFocal) * 0.25, cut.a);
        float inkTrace = smoothstep(inkDelay, inkDelay + 0.16, p);
        vec3 lineArtPage = mix(paper, inkBase, ink * inkTrace * 0.92);

        // Stage 3 (0.36 -> 0.64): Subject flat cel-wash fills inside cutout silhouette!
        vec3 srcCol = (uLiveReveal > 0.5) ? cut.rgb : sampleNew(uv);
        // Posterized flat gouache/watercolor wash derived from true colors
        vec3 flatWash = floor(srcCol * 5.0 + 0.5) / 5.0;
        flatWash = mix(flatWash, srcCol, 0.32) * (0.96 + grain * 0.8);
        float subFillDist = length((uv - uFocal) * vec2(aspect, 1.0));
        float subFillWave = smoothstep(subFillDist - 0.12, subFillDist + 0.12, easeOutCubic(clamp01((p - 0.34) / 0.30)) * 1.15);
        float subWashMask = cut.a * subFillWave;

        // Stage 4 (0.52 -> 0.80): Background flat wash spreads outward from subject
        float bgFillWave = smoothstep(subFillDist - 0.14, subFillDist + 0.14, easeOutCubic(clamp01((p - 0.50) / 0.30)) * 1.55);
        float totalWash = clamp01(max(subWashMask, bgFillWave));

        vec3 paintedPage = mix(lineArtPage, mix(flatWash, inkBase, ink * 0.72), totalWash);

        // Stage 5 (0.74 -> 0.96): crisp photo detail snaps in seamlessly!
        float photoSnap = easeInOutCubic(clamp01((p - 0.74) / 0.22));
        vec3 oldCol = sampleOld(uv);

        if (uLiveReveal > 0.5) {
            // LiveReveal: show paper/ink/subject-wash page, then lift cleanly to alpha=0!
            vec3 pageCol = mix(oldCol, paintedPage, paperWave);
            float outA = 1.0 - photoSnap;
            fragColor = vec4(pageCol * outA, outA) * qt_Opacity;
        } else {
            vec3 pageCol = mix(oldCol, paintedPage, paperWave);
            vec3 finalRgb = mix(pageCol, sampleNew(uv), photoSnap);
            fragColor = vec4(finalRgb, 1.0) * qt_Opacity;
        }
        return;
    }

    // ── MODE 4: CEL LAYERS (3D tilted multi-plane animation stand: BG cel + Subject cel + Ink Acetate cel!) ──
    if (mode == 4) {
        // Fan out planes in tilted 3D stand, slide into alignment, then flatten 1:1
        float openEnv = sin(clamp01(p / 0.94) * PI);
        float settle = smoothstep(0.76, 0.96, p);
        float sep = easeOutCubic(clamp01(p / 0.32)) * (1.0 - settle);
        float bgSwap = easeInOutCubic(clamp01((p - 0.22) / 0.44));

        // 3D tilted stand perspective helper for plane at height zOff (0 = bg, 1 = subject color, 2 = top ink cel)
        vec3 oldCol = sampleOld(uv);
        vec4 bgPremul;

        // Plane 0: Background cel (recedes slightly & tilts)
        vec2 p0Uv = (uv - 0.5) / (1.0 - sep * 0.04) + 0.5 + vec2(0.0, sep * 0.020);
        bool inP0 = p0Uv.x >= 0.0 && p0Uv.x <= 1.0 && p0Uv.y >= 0.0 && p0Uv.y <= 1.0;
        if (uLiveReveal > 0.5) {
            float oldA = 1.0 - bgSwap;
            bgPremul = vec4((inP0 ? sampleOld(p0Uv) : vec3(0.035, 0.043, 0.067)) * oldA, oldA);
        } else {
            vec3 p0Col = mix(sampleOld(p0Uv), sampleNew(p0Uv), bgSwap);
            // Dark desk surface visible around tilted background cel border
            vec3 desk = vec3(0.055, 0.062, 0.088);
            bgPremul = vec4(inP0 ? p0Col : desk, 1.0);
        }

        // Plane 1: Subject color cel hovering at Z=+1 with cast shadow onto background cel!
        vec2 off1 = vec2(-0.026, -0.022) * sep;
        float sc1 = 1.0 + 0.045 * sep;
        vec2 p1Uv = uFocal + (uv - uFocal - off1) / sc1;
        // Shadow of Plane 1 cast down-right onto Plane 0
        vec2 sh1Uv = p1Uv - vec2(0.018, 0.024) * sep;
        float sh1A = dilatedCutoutAlpha(sh1Uv, 10.0 * sep) * 0.42 * sep;
        vec4 cut1 = sampleCutout(p1Uv);
        float plane1Vis = smoothstep(0.06, 0.24, p) * (uLiveReveal > 0.5 ? (1.0 - settle) : 1.0);
        // Subtle flat cel-paint warmth while separated, returning to exact photo as sep->0
        vec3 celColor = mix(cut1.rgb, floor(cut1.rgb * 7.0 + 0.5) / 7.0, 0.35 * sep);
        bgPremul = overPremul(vec3(0.0), sh1A * plane1Vis, bgPremul);
        bgPremul = overPremul(celColor, cut1.a * plane1Vis, bgPremul);

        // Plane 2: Top transparent acetate ink-line cel hovering at Z=+2!
        vec2 off2 = vec2(-0.052, -0.044) * sep;
        float sc2 = 1.0 + 0.090 * sep;
        vec2 p2Uv = uFocal + (uv - uFocal - off2) / sc2;
        bool inP2 = p2Uv.x >= 0.0 && p2Uv.x <= 1.0 && p2Uv.y >= 0.0 && p2Uv.y <= 1.0;
        float celVis = smoothstep(0.10, 0.28, p) * (1.0 - smoothstep(0.72, 0.94, p));

        if (inP2 && celVis > 0.005) {
            float ink2 = sampleInkStrength(p2Uv);
            // Cast faint ink shadow onto Plane 1
            float inkSh = sampleInkStrength(p2Uv - vec2(0.010, 0.012) * sep) * 0.28 * sep;
            bgPremul = overPremul(vec3(0.0), inkSh * celVis, bgPremul);

            // Acetate sheet specular sheen + subtle frame border + anime peg-bar registration marks at top!
            float sheen = smoothstep(0.24, 0.0, abs((p2Uv.x - p2Uv.y * 0.55) - (0.1 + p * 0.9))) * 0.14 * sep;
            float frameDist = min(min(p2Uv.x, 1.0 - p2Uv.x), min(p2Uv.y, 1.0 - p2Uv.y));
            float frameLine = smoothstep(0.006, 0.001, frameDist) * 0.45 * sep;

            // 3 classic animation cel registration peg marks near top edge
            float peg = 0.0;
            if (p2Uv.y > 0.025 && p2Uv.y < 0.055) {
                float dC = length(vec2((p2Uv.x - 0.5) * aspect, p2Uv.y - 0.04));
                float dL = max(abs((p2Uv.x - 0.36) * aspect) - 0.022, abs(p2Uv.y - 0.04) - 0.007);
                float dR = max(abs((p2Uv.x - 0.64) * aspect) - 0.022, abs(p2Uv.y - 0.04) - 0.007);
                peg = max(smoothstep(0.011, 0.008, dC), max(smoothstep(0.003, 0.0, dL), smoothstep(0.003, 0.0, dR)));
            }

            bgPremul = overPremul(vec3(0.95, 0.98, 1.0), (sheen + frameLine) * celVis, bgPremul);
            bgPremul = overPremul(acc, peg * 0.65 * celVis * sep, bgPremul);
            bgPremul = overPremul(inkBase, ink2 * 0.92 * celVis, bgPremul);
        }

        fragColor = bgPremul * qt_Opacity;
        return;
    }

    // ── MODE 5: PHOTO-CUTOUT LIVE-REVEAL APERTURE (replaces fxMaskCanvas for liveReveal!) ──
    if (mode == 5) {
        float bgOpen = easeOutCubic(clamp01((p - 0.32) / 0.56));
        float maxR = length(vec2(max(uFocal.x, 1.0 - uFocal.x) * aspect, max(uFocal.y, 1.0 - uFocal.y))) * 1.06;
        float rad = maxR * bgOpen;
        vec2 dv = vec2((uv.x - uFocal.x) * aspect, uv.y - uFocal.y);
        float d = length(dv) - rad;
        float openA = smoothstep(0.004, -0.004, d);
        float dofEnv = smoothstep(0.0, 0.16, p) * (1.0 - smoothstep(0.62, 0.88, p));
        // Soft 5-tap blur + dim on receding old wallpaper
        float b = dofEnv * 0.008;
        vec3 oldCol = (
            sampleOld(uv) * 0.4 +
            sampleOld(uv + vec2(b, b)) * 0.15 +
            sampleOld(uv + vec2(-b, b)) * 0.15 +
            sampleOld(uv + vec2(b, -b)) * 0.15 +
            sampleOld(uv + vec2(-b, -b)) * 0.15
        ) * (1.0 - dofEnv * 0.22);
        float keepOld = 1.0 - openA;
        float rim = smoothstep(0.006, 0.0, abs(d)) * (1.0 - bgOpen) * smoothstep(0.005, 0.02, rad);
        vec4 res = overPremul(vec3(1.0), rim * 0.58, vec4(oldCol * keepOld, keepOld));
        fragColor = res * qt_Opacity;
        return;
    }

    // ── MODES 6 & 7: DRAWING (6) & EDGE-TRANSITION (7) LIVE-REVEAL GPU COMPOSITOR ──
    if (mode == 6 || mode == 7) {
        bool isEdge = (mode == 7);
        float slant = 0.62 / max(0.5, aspect);
        float diagMax = 1.0 + slant + 0.12;
        float sketchWave = easeOutCubic(clamp01(p / 0.50)) * diagMax;
        float cStart = (uHasSketch > 0.5) ? 0.38 : 0.0;
        float colorWave = easeOutCubic(clamp01((p - cStart) / max(0.38, 0.92 - cStart))) * diagMax;
        float pos = uv.x + uv.y * slant;

        float inSketch = smoothstep(sketchWave + 0.006, sketchWave - 0.006, pos);
        float inColor = smoothstep(colorWave + 0.006, colorWave - 0.006, pos);
        float keepOld = 1.0 - max(inSketch, inColor);
        float ribbonA = clamp01(inSketch - inColor);

        vec3 oldCol = sampleOld(uv);
        vec3 skCol;
        if (uHasSketch > 0.5) {
            vec3 rawSk = texture(sketchTex, clamp(uv, 0.001, 0.999)).rgb;
            if (isEdge) {
                float lum = dot(rawSk, vec3(0.299, 0.587, 0.114));
                float line = smoothstep(0.84, 0.20, lum);
                skCol = mix(vec3(0.05, 0.06, 0.10), acc * 1.25, line);
            } else {
                skCol = rawSk;
            }
        } else {
            float ink = sampleInkStrength(uv);
            skCol = isEdge ? mix(vec3(0.05, 0.06, 0.10), acc * 1.25, ink) : mix(paperBase, inkBase, ink);
        }

        vec4 res = vec4(oldCol * keepOld, keepOld);
        res = overPremul(skCol, ribbonA, res);
        // Hairline frontiers
        float fadeEnd = 1.0 - smoothstep(0.84, 0.94, p);
        float line1 = smoothstep(0.005, 0.0, abs(pos - sketchWave)) * fadeEnd;
        float line2 = smoothstep(0.006, 0.0, abs(pos - colorWave)) * fadeEnd * step(cStart, p);
        res = overPremul(isEdge ? acc : vec3(0.09, 0.10, 0.13), line1 * 0.65, res);
        res = overPremul(isEdge ? acc : vec3(1.0), line2 * 0.88, res);
        fragColor = res * qt_Opacity;
        return;
    }

    fragColor = vec4(sampleOld(uv), 1.0) * qt_Opacity;
}
