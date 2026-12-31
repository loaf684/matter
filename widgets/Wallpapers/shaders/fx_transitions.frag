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
    vec2 uResolution;
    vec2 uFocal;
    vec4 uAccent;
};

layout(binding = 1) uniform sampler2D oldTex;
layout(binding = 2) uniform sampler2D newTex;

const float PI = 3.14159265359;
const float TAU = 6.28318530718;

float clamp01(float v) { return clamp(v, 0.0, 1.0); }
float easeOutCubic(float x) { float t = clamp01(x); return 1.0 - pow(1.0 - t, 3.0); }
float easeInOutCubic(float x) {
    float t = clamp01(x);
    return t < 0.5 ? (4.0 * t * t * t) : (1.0 - pow(-2.0 * t + 2.0, 3.0) * 0.5);
}

float hash12(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

vec2 hash22(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.xx + p3.yz) * p3.zy);
}

float vnoise(vec2 p) {
    vec2 i = floor(p);
    vec2 f = fract(p);
    vec2 u = f * f * (3.0 - 2.0 * f);
    float a = hash12(i);
    float b = hash12(i + vec2(1.0, 0.0));
    float c = hash12(i + vec2(0.0, 1.0));
    float d = hash12(i + vec2(1.0, 1.0));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(vec2 p) {
    float v = 0.0;
    float a = 0.5;
    mat2 rot = mat2(0.80, -0.60, 0.60, 0.80);
    for (int i = 0; i < 4; i++) {
        v += a * vnoise(p);
        p = rot * p * 2.03 + vec2(17.1, 31.7);
        a *= 0.5;
    }
    return v;
}

vec3 sampleOld(vec2 uv) {
    if (uHasOld < 0.5) return vec3(0.035, 0.043, 0.067);
    return texture(oldTex, clamp(uv, 0.001, 0.999)).rgb;
}

vec3 sampleNew(vec2 uv) {
    return texture(newTex, clamp(uv, 0.001, 0.999)).rgb;
}

vec4 composeFinal(vec3 oldRgb, vec3 newRgb, float revealMask, vec3 decorRgb, float decorAlpha) {
    float m = clamp01(revealMask);
    float da = clamp01(decorAlpha);
    if (uLiveReveal > 0.5) {
        float oldA = 1.0 - m;
        float outA = da + oldA * (1.0 - da);
        vec3 premul = decorRgb * da + oldRgb * oldA * (1.0 - da);
        return vec4(premul, outA) * qt_Opacity;
    }
    vec3 base = mix(oldRgb, newRgb, m);
    vec3 outRgb = mix(base, decorRgb, da);
    return vec4(outRgb, 1.0) * qt_Opacity;
}

float sdHeart(vec2 p) {
    p.x = abs(p.x);
    if (p.y + p.x > 1.0) {
        vec2 q = p - vec2(0.25, 0.75);
        return sqrt(dot(q, q)) - sqrt(2.0) / 4.0;
    }
    vec2 q1 = p - vec2(0.0, 1.0);
    vec2 q2 = p - 0.5 * max(p.x + p.y, 0.0);
    return sqrt(min(dot(q1, q1), dot(q2, q2))) * sign(p.x - p.y);
}

// Procedural raindrop normal + mask for rain-window
vec3 rainLayer(vec2 uv, float t, float scale) {
    vec2 asp = vec2(scale * (uResolution.x / max(1.0, uResolution.y)), scale);
    vec2 st = uv * asp;
    float colId = floor(st.x);
    float colShift = hash12(vec2(colId, scale * 13.7));
    st.y += t * (0.45 + colShift * 0.55) + colShift * 7.0;

    vec2 id = floor(st);
    vec2 gv = fract(st) - 0.5;
    float n = hash12(id + scale * 19.3);

    float w = sin(uv.y * 12.0 + n * TAU) * 0.16;
    float x = (n - 0.5) * 0.62 + w * (0.4 - abs(gv.x));
    float y = -sin(t * 2.2 + n * TAU) * 0.28;
    vec2 dropPos = (gv - vec2(x, y)) * vec2(1.0, 0.68);
    float drop = smoothstep(0.16, 0.04, length(dropPos));

    // Trailing beads above the main drop
    vec2 trailPos = gv - vec2(x, fract(gv.y * 4.0) * 0.25 - 0.125);
    float trailMask = smoothstep(-0.02, 0.08, gv.y - y) * smoothstep(0.45, 0.05, gv.y - y);
    float trail = smoothstep(0.07, 0.02, length(trailPos * vec2(1.0, 1.3))) * trailMask;

    float fogTrail = smoothstep(0.12, 0.02, abs(gv.x - x)) * smoothstep(-0.05, 0.45, gv.y - y);
    vec2 normal = (dropPos * drop + trailPos * trail * 0.6) * 4.5;
    return vec3(normal, clamp01(drop + trail * 0.75 + fogTrail * 0.55));
}

void main() {
    vec2 uv = qt_TexCoord0;
    float p = clamp01(uProgress);
    int mode = int(floor(uMode + 0.5));
    float aspect = uResolution.x / max(1.0, uResolution.y);
    float px = 1.0 / max(1.0, min(uResolution.x, uResolution.y));

    if (p <= 0.0005) {
        vec3 c0 = sampleOld(uv);
        fragColor = vec4(c0, 1.0) * qt_Opacity;
        return;
    }
    if (p >= 0.996) {
        if (uLiveReveal > 0.5) {
            fragColor = vec4(0.0);
        } else {
            fragColor = vec4(sampleNew(uv), 1.0) * qt_Opacity;
        }
        return;
    }

    float env = sin(p * PI);
    vec3 acc = uAccent.rgb;
    vec3 oldRgb = sampleOld(uv);
    vec3 newRgb = (uLiveReveal > 0.5) ? vec3(0.0) : sampleNew(uv);
    float reveal = 0.0;
    vec3 decorRgb = acc;
    float decorAlpha = 0.0;

    if (mode == 0 || mode == 1) {
        // 0: directional-wipe, 1: sweep
        float slant = (mode == 1) ? 0.16 : 0.08;
        float cutX = easeOutCubic(p) * (1.0 + slant) - uv.y * slant;
        float d = cutX - uv.x;
        reveal = smoothstep(-px * 2.5, px * 2.5, d);
        float edgeW = (mode == 1) ? 0.045 : 0.016;
        float glow = exp(-abs(d) / max(0.001, edgeW)) * env;
        float core = smoothstep(px * 4.0, 0.0, abs(d)) * env;
        decorRgb = mix(acc, vec3(1.0), core * 0.65);
        decorAlpha = clamp01(glow * ((mode == 1) ? 0.72 : 0.55) + core * 0.75);
    } else if (mode == 2) {
        // 2: colour-distance (true per-pixel RGB Euclidean distance!)
        float dist;
        if (uLiveReveal > 0.5) {
            float lum = dot(oldRgb, vec3(0.299, 0.587, 0.114));
            dist = clamp01(lum * 0.72 + fbm(uv * 5.0) * 0.28);
        } else {
            dist = length(oldRgb - newRgb) / 1.73205;
        }
        float thresh = p * 1.18 - 0.09;
        reveal = smoothstep(dist - 0.08, dist + 0.08, thresh);
        float rim = exp(-abs(thresh - dist) * 28.0) * env;
        decorRgb = mix(acc, vec3(1.0), 0.35);
        decorAlpha = rim * 0.35;
    } else if (mode == 3) {
        // 3: polka-dots-curtain
        vec2 grid = vec2(16.0, 9.0);
        vec2 cell = floor(uv * grid);
        vec2 f = fract(uv * grid) - 0.5;
        f.x *= aspect * (grid.y / grid.x);
        float delay = (cell.x / grid.x) * 0.34 + (cell.y / grid.y) * 0.14;
        float lp = easeOutCubic(clamp01((p - delay) / 0.50));
        float rad = lp * 0.85;
        reveal = smoothstep(rad + 0.025, rad - 0.025, length(f));
    } else if (mode == 4) {
        // 4: mosaic-tumble
        vec2 grid = vec2(8.0, 5.0);
        vec2 cell = floor(uv * grid);
        vec2 f = fract(uv * grid) - 0.5;
        float rnd = hash12(cell + 11.3);
        float lp = easeOutCubic(clamp01((p - rnd * 0.34) / 0.58));
        float ang = (1.0 - lp) * (rnd > 0.5 ? 1.45 : -1.45);
        float ca = cos(ang), sa = sin(ang);
        vec2 rf = mat2(ca, -sa, sa, ca) * f;
        vec2 halfSz = vec2(0.515 * lp);
        vec2 boxD = abs(rf) - halfSz;
        float sd = max(boxD.x, boxD.y);
        reveal = (lp > 0.01) ? smoothstep(0.015, -0.015, sd) : 0.0;
        if (uLiveReveal < 0.5 && reveal > 0.01 && lp < 0.99) {
            vec2 sampleUv = (cell + 0.5 + rf / max(0.08, lp)) / grid;
            newRgb = sampleNew(sampleUv);
        }
        float border = smoothstep(0.035, 0.0, abs(sd)) * (1.0 - lp) * env;
        decorRgb = mix(vec3(1.0), acc, 0.5);
        decorAlpha = border * 0.55;
    } else if (mode == 5) {
        // 5: randomsquares
        vec2 grid = vec2(10.0, 6.0);
        vec2 cell = floor(uv * grid);
        vec2 f = fract(uv * grid) - 0.5;
        float rnd = hash12(cell + 43.7);
        float lp = easeOutCubic(clamp01((p - rnd * 0.42) / 0.52));
        float sd = max(abs(f.x), abs(f.y)) - 0.505 * lp;
        reveal = (lp > 0.01) ? smoothstep(0.012, -0.012, sd) : 0.0;
    } else if (mode == 6) {
        // 6: pixelate (true dynamic mosaic quantization!)
        float blockiness = sin(p * PI);
        float steps = mix(240.0, 22.0, pow(blockiness, 0.72));
        vec2 qGrid = vec2(steps, max(8.0, floor(steps / aspect)));
        vec2 qUv = (floor(uv * qGrid) + 0.5) / qGrid;
        oldRgb = sampleOld(qUv);
        if (uLiveReveal < 0.5) newRgb = sampleNew(qUv);
        vec2 cell = floor(uv * vec2(28.0, 16.0));
        float rnd = hash12(cell + 7.1);
        float dist = length((cell + 0.5) / vec2(28.0, 16.0) - 0.5) * 0.55;
        float thresh = dist * 0.45 + rnd * 0.35;
        reveal = smoothstep(thresh - 0.06, thresh + 0.06, p);
        float glint = exp(-abs(p - thresh) * 24.0) * env;
        decorRgb = mix(acc, vec3(1.0), 0.45);
        decorAlpha = glint * 0.38;
    } else if (mode == 7) {
        // 7: pixelfade-wave
        vec2 grid = vec2(24.0, 14.0);
        vec2 cell = floor(uv * grid);
        vec2 f = fract(uv * grid) - 0.5;
        float rnd = hash12(cell + 19.1);
        float diag = (cell.x / (grid.x - 1.0) + cell.y / (grid.y - 1.0)) * 0.5;
        float delay = diag * 0.42 + rnd * 0.08;
        float lp = easeOutCubic(clamp01((p - delay) / 0.46));
        float sd = max(abs(f.x), abs(f.y)) - 0.51 * lp;
        reveal = (lp > 0.01) ? smoothstep(0.015, -0.015, sd) : 0.0;
    } else if (mode == 8) {
        // 8: puzzle-right
        float strips = 8.0;
        float idx = floor(uv.y * strips);
        float ly = fract(uv.y * strips) - 0.5;
        float rnd = hash12(vec2(idx, 9.4));
        float lp = easeOutCubic(clamp01((p - rnd * 0.24) / 0.70));
        float rx = lp * 1.08;
        float tabR = 0.26 / strips * aspect;
        float dRect = uv.x - rx;
        float dTab = length(vec2((uv.x - rx) * aspect, ly / strips)) - 0.26 / strips;
        float sd = min(dRect, dTab);
        reveal = smoothstep(0.004, -0.004, sd);
        float seam = smoothstep(0.007, 0.0, abs(sd)) * env;
        decorRgb = mix(vec3(1.0), acc, 0.45);
        decorAlpha = seam * 0.65;
    } else if (mode == 9) {
        // 9: voronoi-shatter (true GPU Voronoi shards + crystalline refraction!)
        vec2 sc = vec2(6.5 * aspect, 6.5);
        vec2 ip = floor(uv * sc);
        vec2 fp = fract(uv * sc);
        float minD = 8.0;
        float secD = 8.0;
        vec2 bestCell = vec2(0.0);
        vec2 bestVec = vec2(0.0);
        for (int j = -1; j <= 1; j++) {
            for (int i = -1; i <= 1; i++) {
                vec2 nb = vec2(float(i), float(j));
                vec2 h = hash22(ip + nb);
                vec2 r = nb + 0.16 + 0.68 * h - fp;
                float d = dot(r, r);
                if (d < minD) {
                    secD = minD;
                    minD = d;
                    bestCell = ip + nb;
                    bestVec = r;
                } else if (d < secD) {
                    secD = d;
                }
            }
        }
        float edgeD = sqrt(secD) - sqrt(minD);
        float cellRnd = hash12(bestCell + 5.3);
        float lp = easeOutCubic(clamp01((p - cellRnd * 0.30) / 0.64));
        vec2 shardDir = normalize(hash22(bestCell + 23.1) - 0.5 + 0.001);
        float shatterAmt = (1.0 - lp) * env;
        oldRgb = sampleOld(uv + shardDir * shatterAmt * 0.045);
        if (uLiveReveal < 0.5) newRgb = sampleNew(uv - shardDir * (1.0 - lp) * 0.03);
        reveal = smoothstep(0.05, 0.95, lp);
        float crack = smoothstep(0.11, 0.0, edgeD) * env;
        decorRgb = mix(acc, vec3(1.0), 0.7);
        decorAlpha = crack * 0.78;
    } else if (mode == 10) {
        // 10: ink-splash (multi-lobe organic fBM ink splatters + glossy rim!)
        vec2 auv = vec2(uv.x * aspect, uv.y);
        float n = fbm(auv * 4.5 + vec2(p * 0.6, -p * 0.4));
        float field = 0.0;
        for (int i = 0; i < 7; i++) {
            float fi = float(i);
            vec2 h = hash22(vec2(fi * 7.3 + 2.1, fi * 13.7 + 4.9));
            vec2 c = vec2((0.14 + h.x * 0.72) * aspect, 0.14 + h.y * 0.72);
            float lp = easeOutCubic(clamp01((p - fi * 0.046) / 0.64));
            vec2 dv = auv - c;
            float ang = atan(dv.y, dv.x);
            float lobe = 0.72 + 0.28 * sin(ang * 5.0 + fi * 2.1) * cos(ang * 3.0 - fi);
            float rad = lp * 0.95 * mix(lobe, 1.0, smoothstep(0.65, 0.96, p));
            float blob = smoothstep(rad + 0.08, rad - 0.06, length(dv) + (n - 0.5) * 0.18 * (1.0 - smoothstep(0.75, 0.98, p)));
            field = max(field, blob);
        }
        reveal = smoothstep(0.32, 0.68, field);
        float wetRim = smoothstep(0.08, 0.36, field) * (1.0 - smoothstep(0.38, 0.70, field)) * env;
        decorRgb = mix(vec3(0.05, 0.06, 0.10), acc, 0.28);
        decorAlpha = wetRim * 0.78;
    } else if (mode == 11) {
        // 11: inkwell-drop (central ruffled ink bleed with capillary texture)
        vec2 dv = vec2((uv.x - 0.5) * aspect, uv.y - 0.5);
        float r = length(dv);
        float ang = atan(dv.y, dv.x);
        float flatten = smoothstep(0.74, 0.98, p);
        float n = fbm(vec2(cos(ang), sin(ang)) * 3.2 + dv * 3.5);
        float wobble = 1.0 + (0.18 * sin(ang * 7.0 + p * 3.0) + 0.11 * cos(ang * 11.0 - p * 4.0) + (n - 0.5) * 0.32) * (1.0 - flatten);
        float rad = easeOutCubic(p) * length(vec2(aspect * 0.62, 0.62)) * 1.18 * wobble;
        reveal = smoothstep(rad + 0.018, rad - 0.018, r);
        float rim = smoothstep(0.045, 0.0, abs(r - rad)) * env;
        decorRgb = vec3(0.04, 0.05, 0.09);
        decorAlpha = rim * 0.75;
    } else if (mode == 12) {
        // 12: smoke (rising turbulent billowing clouds!)
        vec2 flowUv = vec2(uv.x * aspect * 2.6 + sin(uv.y * 4.0 + p * 3.5) * 0.25, uv.y * 2.6 + p * 1.65);
        float cloud = fbm(flowUv) * 0.72 + fbm(flowUv * 2.1 - vec2(p * 1.1, p * 2.2)) * 0.28;
        float drift = (1.0 - uv.y) * 0.32 + cloud * 0.68;
        float thresh = p * 1.38 - 0.18;
        vec2 disp = vec2(fbm(flowUv + 4.2) - 0.5, fbm(flowUv + 9.7) - 0.5) * 0.055 * env;
        oldRgb = sampleOld(uv + disp);
        if (uLiveReveal < 0.5) newRgb = sampleNew(uv - disp * 0.6);
        reveal = smoothstep(drift - 0.14, drift + 0.14, thresh);
        float mist = exp(-abs(thresh - drift) * 6.5) * env;
        decorRgb = mix(vec3(0.11, 0.13, 0.18), vec3(0.72, 0.76, 0.84), cloud * 0.45);
        decorAlpha = mist * 0.68;
    } else if (mode == 13) {
        // 13: perlin
        float n = fbm(vec2(uv.x * aspect, uv.y) * 4.2);
        float thresh = p * 1.24 - 0.12;
        reveal = smoothstep(n - 0.07, n + 0.07, thresh);
        float contour = exp(-abs(thresh - n) * 26.0) * env;
        decorRgb = mix(acc, vec3(1.0), 0.35);
        decorAlpha = contour * 0.55;
    } else if (mode == 14) {
        // 14: plasma-flow
        float v1 = sin(uv.x * 10.0 + p * 5.2);
        float v2 = cos(uv.y * 8.0 - p * 4.4);
        float v3 = sin((uv.x * aspect + uv.y) * 7.5 + p * 3.6);
        float v4 = sin(length((uv - 0.5) * vec2(aspect, 1.0)) * 12.0 - p * 6.0);
        float val = 0.5 + 0.125 * (v1 + v2 + v3 + v4);
        float thresh = p * 1.28 - 0.14;
        vec2 warp = vec2(v1 - v2, v3 + v4) * 0.012 * env;
        oldRgb = sampleOld(uv + warp);
        if (uLiveReveal < 0.5) newRgb = sampleNew(uv - warp);
        reveal = smoothstep(val - 0.09, val + 0.09, thresh);
        float ridge = exp(-abs(thresh - val) * 18.0) * env;
        decorRgb = mix(acc, vec3(0.45, 0.90, 1.0), 0.5 + 0.5 * v1);
        decorAlpha = ridge * 0.68;
    } else if (mode == 15) {
        // 15: liquid-ripple (true water refraction + concentric rings!)
        vec2 dv = vec2((uv.x - 0.5) * aspect, uv.y - 0.5);
        float dist = length(dv);
        vec2 dir = dv / max(0.0001, dist);
        float front = easeOutCubic(p) * length(vec2(aspect * 0.55, 0.55)) * 1.12;
        float wave = sin((dist - front) * 44.0) * exp(-abs(dist - front) * 7.0) * env;
        vec2 refr = dir * wave * 0.036;
        oldRgb = sampleOld(uv + refr);
        if (uLiveReveal < 0.5) newRgb = sampleNew(uv - refr * 0.85);
        reveal = smoothstep(front + 0.04, front - 0.04, dist + wave * 0.025);
        float sheen = pow(clamp01(wave * 1.8), 2.0) * 0.85;
        decorRgb = vec3(0.86, 0.96, 1.0);
        decorAlpha = sheen;
    } else if (mode == 16) {
        // 16: wave-warp (horizontal ocean wave refraction!)
        float front = easeOutCubic(p) * 1.16 - 0.08;
        float wave = sin(uv.y * 12.0 + p * 9.5) * 0.055 * env + sin(uv.y * 23.0 - p * 6.0) * 0.018 * env;
        float d = (front + wave) - uv.x;
        float nearEdge = exp(-abs(d) * 14.0) * env;
        vec2 refr = vec2(sin(uv.y * 18.0 + p * 11.0), cos(uv.x * 16.0 - p * 8.0)) * 0.028 * nearEdge;
        oldRgb = sampleOld(uv + refr);
        if (uLiveReveal < 0.5) newRgb = sampleNew(uv - refr);
        reveal = smoothstep(-0.022, 0.022, d);
        float foam = exp(-abs(d) * 32.0) * env;
        decorRgb = vec3(0.82, 0.96, 1.0);
        decorAlpha = foam * 0.72;
    } else if (mode == 17) {
        // 17: heat-melt (molten dripping stalactites + heat shimmer!)
        float drip = (sin(uv.x * 22.0) * 0.065 + sin(uv.x * 57.0 + 1.4) * 0.038 + cos(uv.x * 103.0) * 0.020) * env;
        float edgeY = easeOutCubic(p) * 1.24 - 0.10 + drip;
        float d = edgeY - uv.y;
        float heat = exp(-abs(d) * 12.0) * env;
        vec2 shimmer = vec2(sin(uv.y * 48.0 + p * 16.0) * 0.008, -heat * 0.055) * heat;
        oldRgb = sampleOld(uv + shimmer);
        if (uLiveReveal < 0.5) newRgb = sampleNew(uv - shimmer * 0.5);
        reveal = smoothstep(-0.018, 0.018, d);
        float ember = exp(-abs(d) * 28.0) * env;
        decorRgb = mix(vec3(1.0, 0.42, 0.08), vec3(1.0, 0.88, 0.42), ember);
        decorAlpha = ember * 0.88;
    } else if (mode == 18) {
        // 18: flyeye (hexagonal compound-eye refracting lenses!)
        vec2 grid = vec2(14.0, 8.0);
        vec2 st = uv * grid;
        float row = floor(st.y);
        st.x += mod(row, 2.0) * 0.5;
        vec2 cell = floor(st);
        vec2 f = fract(st) - 0.5;
        vec2 cellCenter = (cell + 0.5 - vec2(mod(row, 2.0) * 0.5, 0.0)) / grid;
        float distC = length((cellCenter - 0.5) * vec2(aspect, 1.0));
        float lp = easeOutCubic(clamp01((p - distC * 0.34) / 0.58));
        float lensR = length(f * vec2(aspect * (grid.y / grid.x), 1.0));
        vec2 lensOff = f * (1.0 - lp) * 0.08 * env;
        oldRgb = sampleOld(uv + lensOff);
        if (uLiveReveal < 0.5) newRgb = sampleNew(uv - lensOff);
        float rad = lp * 0.82;
        reveal = smoothstep(rad + 0.03, rad - 0.03, lensR);
    } else if (mode == 19) {
        // 19: crazy-parametric (multi-harmonic spirograph + swirl!)
        vec2 dv = vec2((uv.x - 0.5) * aspect, uv.y - 0.5);
        float r = length(dv);
        float ang = atan(dv.y, dv.x);
        float flatten = smoothstep(0.74, 0.98, p);
        float shape = 0.72 + 0.20 * cos(3.0 * ang + p * 8.0) + 0.14 * sin(7.0 * ang - p * 12.0);
        float rad = easeOutCubic(p) * length(vec2(aspect * 0.55, 0.55)) * 1.45 * mix(shape, 1.0, flatten);
        float swirl = exp(-abs(r - rad) * 10.0) * env * 0.35;
        float ca = cos(swirl), sa = sin(swirl);
        vec2 swUv = vec2(0.5) + (mat2(ca, -sa, sa, ca) * dv) / vec2(aspect, 1.0);
        oldRgb = sampleOld(swUv);
        reveal = smoothstep(rad + 0.015, rad - 0.015, r);
        float rim = smoothstep(0.024, 0.0, abs(r - rad)) * env;
        decorRgb = mix(acc, vec3(1.0), 0.3);
        decorAlpha = rim * 0.78;
    } else if (mode == 20) {
        // 20: polar-function (6-petal blooming polar rose!)
        vec2 dv = vec2((uv.x - 0.5) * aspect, uv.y - 0.5);
        float r = length(dv);
        float ang = atan(dv.y, dv.x);
        float flatten = smoothstep(0.76, 0.98, p);
        float shape = 0.76 + 0.24 * cos(6.0 * ang + p * 4.5);
        float rad = easeOutCubic(p) * length(vec2(aspect * 0.55, 0.55)) * 1.38 * mix(shape, 1.0, flatten);
        reveal = smoothstep(rad + 0.014, rad - 0.014, r);
        float rim = smoothstep(0.020, 0.0, abs(r - rad)) * env;
        decorRgb = acc;
        decorAlpha = rim * 0.75;
    } else if (mode == 21) {
        // 21: crosshatch
        float bars = 12.0;
        float ix = floor(uv.x * bars), fx = fract(uv.x * bars);
        float iy = floor(uv.y * bars), fy = fract(uv.y * bars);
        float lpx = easeOutCubic(clamp01((p - ix * 0.026) / 0.62));
        float lpy = easeOutCubic(clamp01((p - iy * 0.026) / 0.62));
        float mx = smoothstep(lpx + 0.02, lpx - 0.02, fx);
        float my = smoothstep(lpy + 0.02, lpy - 0.02, fy);
        reveal = max(mx, my);
    } else if (mode == 22) {
        // 22: sunlit-arcade (5 tangent semicircular golden-lit rising arches!)
        float arches = 5.0;
        float idx = floor(uv.x * arches);
        float lx = (fract(uv.x * arches) - 0.5) / arches;
        float lp = easeOutCubic(clamp01((p - idx * 0.068) / 0.62));
        float r = (0.5 / arches) * aspect;
        float topY = 1.0 - lp * (1.0 + r * 1.38);
        float archCy = topY + r;
        float dRect = uv.y - archCy;
        float dCircle = length(vec2(lx * aspect, uv.y - archCy)) - r;
        float sd = (uv.y >= archCy) ? -1.0 : dCircle;
        if (lp <= 0.005) sd = 1.0;
        reveal = smoothstep(0.008, -0.008, sd);
        float rim = smoothstep(0.014, 0.0, abs(dCircle)) * step(uv.y, archCy + 0.01) * env;
        decorRgb = vec3(1.0, 0.88, 0.54);
        decorAlpha = rim * 0.90;
    } else if (mode == 23) {
        // 23: hyperspeed (radial zoom-blur starlight streaks!)
        vec2 dv = vec2((uv.x - 0.5) * aspect, uv.y - 0.5);
        float r = length(dv);
        float ang = atan(dv.y, dv.x);
        float front = easeOutCubic(p) * length(vec2(aspect * 0.55, 0.55)) * 1.25;
        vec2 dir = dv / max(0.001, r);
        vec3 accOld = vec3(0.0);
        for (int k = 0; k < 4; k++) {
            float fk = float(k) * 0.014 * env;
            accOld += sampleOld(uv - dir * fk);
        }
        oldRgb = accOld * 0.25;
        reveal = smoothstep(front + 0.05, front - 0.05, r);
        float rayHash = hash12(vec2(floor((ang + PI) / TAU * 72.0), 3.1));
        float streak = smoothstep(0.55, 0.96, sin(ang * 36.0 + rayHash * TAU))
            * smoothstep(front * 0.45, front, r) * smoothstep(front + 0.35 * env, front, r) * env;
        decorRgb = mix(acc, vec3(1.0), 0.55);
        decorAlpha = streak * 0.85;
    } else if (mode == 24) {
        // 24: crop-relay (3-stage camera viewfinder crop relay!)
        vec4 boxes[3];
        boxes[0] = vec4(0.08, 0.12, 0.42, 0.44);
        boxes[1] = vec4(0.48, 0.42, 0.44, 0.46);
        boxes[2] = vec4(0.18, 0.20, 0.64, 0.60);
        float t0[3]; t0[0] = 0.00; t0[1] = 0.16; t0[2] = 0.34;
        float t1[3]; t1[0] = 0.34; t1[1] = 0.52; t1[2] = 0.70;
        float frameA = 1.0 - smoothstep(0.76, 0.96, p);
        float inMask = 0.0;
        float borderA = 0.0;
        vec3 frameCol = vec3(1.0);
        for (int i = 0; i < 3; i++) {
            float lp = easeOutCubic(clamp01((p - t0[i]) / max(0.01, t1[i] - t0[i])));
            if (lp <= 0.01) continue;
            vec2 c = boxes[i].xy + boxes[i].zw * 0.5;
            vec2 hs = boxes[i].zw * 0.5 * lp;
            vec2 bd = abs(uv - c) - hs;
            float sd = max(bd.x, bd.y);
            inMask = max(inMask, smoothstep(0.003, -0.003, sd));
            borderA = max(borderA, smoothstep(0.004, 0.0, abs(sd)) * frameA);
        }
        float expP = easeInOutCubic(clamp01((p - 0.54) / 0.46));
        if (expP > 0.005) {
            vec2 tl = vec2(0.18, 0.20) * (1.0 - expP);
            vec2 sz = mix(vec2(0.64, 0.60), vec2(1.0, 1.0), expP);
            vec2 bd = abs(uv - (tl + sz * 0.5)) - sz * 0.5;
            float sd = max(bd.x, bd.y);
            inMask = max(inMask, smoothstep(0.003, -0.003, sd));
            float eb = smoothstep(0.005, 0.0, abs(sd)) * frameA;
            if (eb > borderA) { frameCol = acc; borderA = eb; }
        }
        reveal = inMask;
        decorRgb = frameCol;
        decorAlpha = borderA * 0.88;
    } else if (mode >= 25 && mode <= 28) {
        // 25: glitch, 26: glitch-displace, 27: parametric-glitch, 28: static-fade
        float bands = (mode == 28) ? 36.0 : 18.0;
        float bIdx = floor(uv.y * bands);
        float tTick = floor(p * ((mode == 28) ? 28.0 : 18.0));
        float r1 = hash12(vec2(bIdx, tTick + 1.7));
        float r2 = hash12(vec2(bIdx, tTick + 19.3));
        float thresh = (mode == 27)
            ? clamp01((bIdx / bands) * 0.44 + 0.12 * sin(bIdx * 1.4))
            : (r1 * 0.52);
        reveal = smoothstep(thresh - 0.04, thresh + 0.04, p);
        float shift = 0.0;
        if (mode == 26) shift = (mod(bIdx, 2.0) < 0.5 ? 1.0 : -1.0) * (0.03 + r2 * 0.08) * env;
        else if (mode == 27) shift = sin(bIdx * 0.85 + p * 15.0) * 0.07 * env;
        else if (mode == 28) shift = (r2 - 0.5) * 0.025 * env;
        else shift = (r2 - 0.5) * 0.065 * env;

        float chroma = ((mode == 28) ? 0.008 : 0.018) * env;
        vec2 su = vec2(uv.x + shift, uv.y);
        oldRgb = vec3(
            sampleOld(su + vec2(chroma, 0.0)).r,
            sampleOld(su).g,
            sampleOld(su - vec2(chroma, 0.0)).b
        );
        if (uLiveReveal < 0.5) {
            newRgb = vec3(
                sampleNew(su + vec2(chroma, 0.0)).r,
                sampleNew(su).g,
                sampleNew(su - vec2(chroma, 0.0)).b
            );
        }
        if (mode == 28) {
            float snow = hash12(floor(uv * vec2(320.0, 180.0)) + tTick * 7.3);
            float scan = step(0.5, fract(uv.y * uResolution.y * 0.25));
            decorRgb = vec3(snow);
            decorAlpha = clamp01(step(0.76, snow) * env * 0.52 + scan * env * 0.14);
        } else {
            float bar = step(0.86, hash12(vec2(floor(uv.y * 42.0), tTick * 3.1)));
            decorRgb = (mod(bIdx, 2.0) < 0.5) ? vec3(0.0, 0.90, 1.0) : vec3(1.0, 0.16, 0.52);
            decorAlpha = bar * env * 0.36;
        }
    } else if (mode == 29) {
        // 29: crosswarp (elastic 2D cross-warp!)
        float x = smoothstep(0.0, 1.0, (p * 2.0 + uv.x - 1.0));
        vec2 uvOld = (uv - 0.5) * (1.0 - x * 0.35) + 0.5 + vec2(x * 0.08, sin(uv.x * 8.0 + p * 7.0) * 0.03 * env);
        vec2 uvNew = (uv - 0.5) * (0.65 + x * 0.35) + 0.5 - vec2((1.0 - x) * 0.08, sin(uv.x * 8.0 + p * 7.0) * 0.03 * env);
        oldRgb = sampleOld(uvOld);
        if (uLiveReveal < 0.5) newRgb = sampleNew(uvNew);
        reveal = x;
    } else if (mode == 30) {
        // 30: morph (color-gradient fluid morph!)
        vec2 gOld = (oldRgb.rg - 0.5) * 0.16;
        vec2 gNew = (uLiveReveal > 0.5) ? vec2(sin(uv.y * 9.0), cos(uv.x * 9.0)) * 0.08 : ((newRgb.rg - 0.5) * 0.16);
        vec2 flow = mix(gOld, gNew, p) * env;
        oldRgb = sampleOld(uv + flow * p);
        if (uLiveReveal < 0.5) newRgb = sampleNew(uv - flow * (1.0 - p));
        reveal = easeInOutCubic(p);
    } else if (mode == 31) {
        // 31: iris (focal-point circular iris!)
        vec2 dv = vec2((uv.x - uFocal.x) * aspect, uv.y - uFocal.y);
        float maxR = length(vec2(max(uFocal.x, 1.0 - uFocal.x) * aspect, max(uFocal.y, 1.0 - uFocal.y))) * 1.05;
        float rad = easeOutCubic(p) * maxR;
        float d = length(dv) - rad;
        reveal = smoothstep(px * 3.0, -px * 3.0, d);
        float rim = smoothstep(px * 5.0, 0.0, abs(d)) * (1.0 - p) * smoothstep(0.01, 0.08, rad);
        decorRgb = acc;
        decorAlpha = rim * 0.85;
    } else if (mode == 32) {
        // 32: circle-crop (iris-in to dark, then iris-out to new!)
        vec2 dv = vec2((uv.x - 0.5) * aspect, uv.y - 0.5);
        float maxR = length(vec2(0.5 * aspect, 0.5)) * 1.05;
        vec3 darkBg = vec3(0.035, 0.043, 0.067);
        if (p < 0.45) {
            float rad = maxR * (1.0 - easeOutCubic(p / 0.45));
            float d = length(dv) - rad;
            float inCirc = smoothstep(px * 3.0, -px * 3.0, d);
            float rim = smoothstep(px * 5.0, 0.0, abs(d)) * smoothstep(0.005, 0.04, rad);
            vec3 rgb = mix(darkBg, oldRgb, inCirc);
            rgb = mix(rgb, acc, rim * 0.8);
            fragColor = vec4(rgb, 1.0) * qt_Opacity;
            return;
        } else {
            float rad = maxR * easeOutCubic((p - 0.45) / 0.55);
            float d = length(dv) - rad;
            reveal = smoothstep(px * 3.0, -px * 3.0, d);
            oldRgb = darkBg;
            float rim = smoothstep(px * 5.0, 0.0, abs(d)) * (1.0 - p);
            decorRgb = acc;
            decorAlpha = rim * 0.85;
        }
    } else if (mode == 33) {
        // 33: paper-heart (analytic heart SDF blooming!)
        float sc = max(0.005, easeInOutCubic(p) * 2.85);
        vec2 hp = vec2((uv.x - 0.5) * aspect, 0.56 - uv.y) / sc;
        float sd = sdHeart(hp) * sc;
        reveal = smoothstep(px * 3.0, -px * 3.0, sd);
        float rim = smoothstep(px * (3.0 + (1.0 - p) * 10.0), 0.0, abs(sd)) * (1.0 - p);
        decorRgb = acc;
        decorAlpha = rim * 0.92;
    } else if (mode == 34) {
        // 34: rain-window (NEW v1.0.1! Raindrops & gravity trails refracting + clearing misted glass!)
        float t = p * 3.8;
        vec3 r1 = rainLayer(uv, t, 7.5);
        vec3 r2 = rainLayer(uv + vec2(0.37, 0.19), t * 1.25, 13.0);
        vec3 r3 = rainLayer(uv + vec2(0.71, 0.63), t * 0.85, 22.0);
        vec2 rainNorm = (r1.xy * 0.55 + r2.xy * 0.35 + r3.xy * 0.20) * env;
        float dropMask = clamp01(r1.z * 0.75 + r2.z * 0.55 + r3.z * 0.35);

        // Condensation mist sweeps downward as rain streaks clear the glass
        float clearWave = easeInOutCubic(clamp01((p - (uv.y * 0.35 + (1.0 - dropMask) * 0.22)) / 0.58));
        float mistBlur = (1.0 - clearWave) * env * 0.014;
        vec3 frostedOld = (
            sampleOld(uv + rainNorm * 0.025 + vec2(mistBlur, mistBlur)) +
            sampleOld(uv + rainNorm * 0.025 + vec2(-mistBlur, mistBlur)) +
            sampleOld(uv + rainNorm * 0.025 + vec2(mistBlur, -mistBlur)) +
            sampleOld(uv + rainNorm * 0.025 + vec2(-mistBlur, -mistBlur))
        ) * 0.25;
        oldRgb = mix(sampleOld(uv + rainNorm * 0.032), frostedOld * 0.92 + vec3(0.05, 0.07, 0.10), (1.0 - dropMask) * env * 0.55);
        if (uLiveReveal < 0.5)
            newRgb = sampleNew(uv - rainNorm * 0.026 * (1.0 - smoothstep(0.72, 0.98, p)));

        reveal = clamp01(clearWave + dropMask * smoothstep(0.08, 0.52, p) * 0.65);
        // Specular highlight glints on raindrop beads
        float spec = smoothstep(0.18, 0.65, dot(normalize(vec3(rainNorm, 0.35)), normalize(vec3(-0.35, -0.55, 0.75)))) * dropMask * env;
        decorRgb = mix(vec3(0.84, 0.93, 1.0), vec3(1.0), 0.5);
        decorAlpha = spec * 0.55;
    } else if (mode == 35) {
        // 35: cloudburst (NEW v1.0.1! Billowing storm clouds + diagonal rain curtain + silver lightning!)
        vec2 auv = vec2(uv.x * aspect, uv.y);
        float c1 = fbm(auv * 2.4 + vec2(-p * 1.4, -p * 0.35));
        float c2 = fbm(auv * 5.2 + vec2(-p * 2.6, p * 0.9));
        float storm = c1 * 0.65 + c2 * 0.35;

        // Radial + diagonal clearing from upper-left cloud break
        float sweep = (uv.x * 0.55 + uv.y * 0.45) * 0.55 + storm * 0.45;
        float thresh = p * 1.38 - 0.18;
        reveal = smoothstep(sweep - 0.14, sweep + 0.14, thresh);

        // Diagonal wind-driven rain streaks
        vec2 rainUv = vec2(auv.x * 46.0 + auv.y * 14.0, auv.y * 7.5 - p * 18.0);
        float streakId = floor(rainUv.x);
        float streakH = hash12(vec2(streakId, 2.7));
        float rainStreak = smoothstep(0.86, 0.99, sin(rainUv.x * PI))
            * smoothstep(0.35, 0.95, fract(rainUv.y + streakH * 5.0)) * env;

        // Brief silver lightning flash inside the cloud front
        float flash = exp(-pow((p - 0.36) * 9.5, 2.0)) * 0.65 + exp(-pow((p - 0.52) * 14.0, 2.0)) * 0.40;
        float frontCloud = exp(-abs(thresh - sweep) * 7.0) * env;

        vec2 windDisp = vec2(-0.018, 0.012) * frontCloud;
        oldRgb = sampleOld(uv + windDisp);
        if (uLiveReveal < 0.5) newRgb = sampleNew(uv - windDisp * 0.6);

        vec3 cloudCol = mix(vec3(0.14, 0.18, 0.25), vec3(0.76, 0.85, 0.95), clamp01(c2 * 0.85 + flash));
        decorRgb = mix(cloudCol, vec3(0.90, 0.96, 1.0), clamp01(rainStreak * 0.7 + flash * 0.5));
        decorAlpha = clamp01(frontCloud * 0.78 + rainStreak * 0.32 + flash * storm * 0.35);
    }

    fragColor = composeFinal(oldRgb, newRgb, reveal, decorRgb, decorAlpha);
}
