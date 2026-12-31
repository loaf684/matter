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
    vec4 uAccent;
};

layout(binding = 1) uniform sampler2D oldTex;
layout(binding = 2) uniform sampler2D newTex;

const float PI = 3.14159265359;
const float TAU = 6.28318530718;

float clamp01(float v) { return clamp(v, 0.0, 1.0); }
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

// Per-style grain delay along the erosion frontier
float sandDelay(vec2 uv, int mode, float aspect) {
    vec2 dv = vec2((uv.x - 0.5) * aspect, uv.y - 0.5);
    float dc = length(dv) / max(0.5, length(vec2(0.5 * aspect, 0.5)));
    if (mode == 0 || mode == 1 || mode == 3 || mode == 4 || mode == 6) {
        // bloom, maelstrom, donut, globe, galaxy -> radial
        return dc * 0.50;
    } else if (mode == 8) {
        // tornado -> bottom-to-top
        return (1.0 - uv.y) * 0.44;
    } else if (mode == 5 || mode == 7) {
        // helix, mobius -> horizontal + center emphasis
        return uv.x * 0.40 + abs(uv.y - 0.5) * 0.16;
    }
    // murmuration -> sweeping breeze
    return uv.x * 0.36 + uv.y * 0.14;
}

// Forward advection displacement for a sand grain originating at `orig`
vec2 grainOffset(vec2 orig, float lp, float env, int mode, float aspect, vec2 rnd) {
    vec2 c = vec2(0.5);
    vec2 dv = orig - c;
    if (mode == 0) {
        // sand-bloom: radial burst + breezy swirl
        vec2 dir = dv / max(0.02, length(dv));
        return dir * env * 0.12 + vec2((rnd.x - 0.42) * lp * 0.09, sin(lp * 5.2 + rnd.y * TAU) * 0.035 * env);
    } else if (mode == 1) {
        // sand-maelstrom: spiral vortex spin
        vec2 adv = vec2(dv.x * aspect, dv.y);
        float r = length(adv);
        float ang = atan(adv.y, adv.x) + lp * 2.4 + (1.0 - clamp01(r)) * 1.6 * env;
        float nr = r * (1.0 - env * 0.36);
        vec2 tgt = c + vec2(cos(ang) * nr / aspect, sin(ang) * nr);
        return tgt - orig;
    } else if (mode == 2) {
        // sand-murmuration: flocking wave ribbons
        return vec2(
            lp * 0.22 + sin(orig.y * 9.0 + lp * 6.0) * 0.065 * env,
            cos(orig.x * 7.5 + lp * 5.0) * 0.085 * env - lp * 0.04
        );
    } else if (mode == 3) {
        // sand-donut: pull grains onto rotating 3D torus silhouette
        float th = orig.x * TAU + lp * 3.8;
        float ph = orig.y * TAU + lp * 5.5;
        float R = 0.28, r = 0.11;
        vec2 tgt = c + vec2((R + r * cos(ph)) * cos(th) / aspect, (R + r * cos(ph)) * sin(th) * 0.78);
        return (tgt - orig) * env * 0.72;
    } else if (mode == 4) {
        // sand-globe: 3D spinning sphere projection
        float lon = (orig.x - 0.5) * TAU + lp * 3.4;
        float lat = (orig.y - 0.5) * PI;
        float R = 0.35;
        vec2 tgt = c + vec2(R * cos(lat) * sin(lon) / aspect, R * sin(lat));
        return (tgt - orig) * env * 0.72;
    } else if (mode == 5) {
        // sand-helix: double-helix strands
        float strand = (rnd.x > 0.5) ? 0.0 : PI;
        float phase = orig.x * PI * 4.0 + lp * 5.2 + strand;
        float ty = 0.5 + sin(phase) * 0.28 + (rnd.y - 0.5) * 0.05;
        return vec2(sin(phase * 0.5) * 0.04 * env, (ty - orig.y) * env * 0.75);
    } else if (mode == 6) {
        // sand-galaxy: 3-arm logarithmic spiral
        float arm = floor(rnd.x * 3.0) * (TAU / 3.0);
        float rad = (0.04 + rnd.y * 0.42);
        float ang = arm + rad * 7.0 + lp * 4.2;
        vec2 tgt = c + vec2(cos(ang) * rad / aspect, sin(ang) * rad * 0.72);
        return (tgt - orig) * env * 0.72;
    } else if (mode == 7) {
        // sand-mobius: twisted figure-8 ribbon
        float t = orig.x * TAU + lp * 4.0;
        float w = (orig.y - 0.5) * 0.16;
        vec2 tgt = c + vec2((sin(t) * 0.36 + cos(t * 0.5) * w) / aspect, sin(t * 2.0) * 0.24 + sin(t * 0.5) * w);
        return (tgt - orig) * env * 0.72;
    } else {
        // 8: sand-tornado: rising spinning funnel
        float liftY = max(0.03, orig.y - lp * 0.40);
        float hFrac = 1.0 - liftY;
        float funnelR = 0.04 + hFrac * 0.28;
        float ang = orig.x * PI * 6.0 + lp * 7.5 + hFrac * 4.0;
        vec2 tgt = vec2(0.5 + cos(ang) * funnelR / aspect, liftY);
        return (tgt - orig) * env * 0.72;
    }
}

// Inverse-advected crisp cellular particle octave
vec4 evalSandOctave(vec2 uv, float p, int mode, float aspect, float gridY, float sizeMult, float seedOff) {
    vec2 grid = vec2(floor(gridY * aspect), gridY);
    // Approximate inverse lookup center using local velocity
    float dApprox = sandDelay(uv, mode, aspect);
    float lpApprox = clamp01((p - dApprox * 0.56) / 0.54);
    float envApprox = sin(lpApprox * PI);
    vec2 approxOff = grainOffset(uv, lpApprox, envApprox, mode, aspect, vec2(0.5));
    vec2 backUv = uv - approxOff * 0.85;

    vec2 baseCell = floor(backUv * grid);
    vec3 bestCol = vec3(0.0);
    float bestAlpha = 0.0;

    for (int j = -1; j <= 1; j++) {
        for (int i = -1; i <= 1; i++) {
            vec2 cell = baseCell + vec2(float(i), float(j));
            vec2 h = hash22(cell + seedOff);
            vec2 orig = (cell + 0.12 + 0.76 * h) / grid;
            float delay = sandDelay(orig, mode, aspect) + h.x * 0.14;
            float lp = clamp01((p - delay * 0.56) / 0.54);
            if (lp <= 0.005 || lp >= 0.995) continue;

            float env = sin(lp * PI);
            vec2 pos = orig + grainOffset(orig, lp, env, mode, aspect, h);
            vec2 diff = (uv - pos) * vec2(grid.x, grid.y);
            float grainR = (0.28 + h.y * 0.34) * sizeMult * (0.65 + env * 0.75);
            float dist = length(diff);
            float gAlpha = smoothstep(grainR, grainR * 0.32, dist) * clamp01(env * 1.15);
            if (gAlpha > bestAlpha) {
                vec3 cOld = sampleOld(orig);
                vec3 cNew = (uLiveReveal > 0.5)
                    ? mix(cOld * 1.18, uAccent.rgb, 0.28)
                    : sampleNew(orig);
                float sparkle = 1.0 + (h.x - 0.5) * 0.22 + smoothstep(0.85, 1.0, h.y) * env * 0.25;
                bestCol = mix(cOld, cNew, lp) * sparkle;
                bestAlpha = gAlpha;
            }
        }
    }
    return vec4(bestCol, bestAlpha);
}

// Cohesive parametric 3D swarm highlight for donut/globe/helix/galaxy/mobius/tornado
vec4 evalSwarmFormation(vec2 uv, float p, int mode, float aspect) {
    float env = sin(p * PI);
    if (env <= 0.01 || mode <= 2) return vec4(0.0);

    vec2 dv = vec2((uv.x - 0.5) * aspect, uv.y - 0.5);
    float r = length(dv);
    float ang = atan(dv.y, dv.x);
    float mask = 0.0;
    vec2 sampleUv = uv;
    float shade = 1.0;

    if (mode == 3) {
        // Donut torus band
        float R = 0.27, rr = 0.11;
        float td = abs(r - R);
        mask = smoothstep(rr, rr * 0.25, td);
        float phi = (r - R) / rr;
        sampleUv = fract(vec2((ang + PI) / TAU - p * 0.65, phi * 0.5 + 0.5 + p * 0.4));
        shade = 0.72 + 0.38 * cos(phi * 1.5);
    } else if (mode == 4) {
        // 3D Globe
        float R = 0.35;
        if (r < R) {
            float z = sqrt(max(0.0, R * R - r * r));
            float lon = atan(dv.x, z) - p * 3.4;
            float lat = asin(clamp(dv.y / R, -1.0, 1.0));
            mask = smoothstep(R, R * 0.90, r);
            sampleUv = vec2(fract(lon / TAU + 0.5), clamp01(lat / PI + 0.5));
            shade = 0.62 + 0.55 * (z / R);
        }
    } else if (mode == 5) {
        // Double helix strands
        float ph1 = uv.x * PI * 4.0 + p * 5.2;
        float y1 = 0.5 + sin(ph1) * 0.27;
        float y2 = 0.5 + sin(ph1 + PI) * 0.27;
        float d1 = abs(uv.y - y1), d2 = abs(uv.y - y2);
        mask = max(smoothstep(0.065, 0.012, d1), smoothstep(0.065, 0.012, d2));
        shade = (d1 < d2) ? (0.75 + 0.35 * cos(ph1)) : (0.75 - 0.35 * cos(ph1));
        sampleUv = vec2(uv.x, fract(uv.y + p * 0.5));
    } else if (mode == 6) {
        // 3-arm galaxy
        float arm = cos(3.0 * (ang - r * 7.5 - p * 4.2));
        mask = smoothstep(0.20, 0.88, arm) * smoothstep(0.46, 0.04, r);
        sampleUv = vec2(fract((ang + PI) / TAU - p * 0.5), clamp01(r * 2.1));
        shade = 0.80 + 0.45 * (1.0 - r * 2.0);
    } else if (mode == 7) {
        // Möbius figure-8 ribbon
        float tx = dv.x / max(0.001, 0.34);
        float ribY1 = sin(asin(clamp(tx, -1.0, 1.0)) * 2.0) * 0.22;
        float d = (abs(tx) <= 1.0) ? abs(dv.y - ribY1) : 1.0;
        mask = smoothstep(0.085, 0.015, d) * smoothstep(1.02, 0.88, abs(tx));
        sampleUv = vec2(fract(uv.x + p * 0.6), clamp01(uv.y));
        shade = 0.85 + 0.25 * cos(uv.x * PI * 3.0 + p * 4.0);
    } else if (mode == 8) {
        // Rising spinning tornado funnel
        float hFrac = 1.0 - uv.y;
        float funnelR = 0.045 + hFrac * 0.28;
        float swirlX = sin(uv.y * 14.0 + p * 10.0) * 0.025;
        float td = abs(dv.x - swirlX);
        mask = smoothstep(funnelR + 0.04, funnelR * 0.25, td) * smoothstep(0.02, 0.12, 1.0 - abs(uv.y - (1.0 - p * 0.9)));
        sampleUv = vec2(fract(dv.x / max(0.05, funnelR) * 0.5 + 0.5 + p * 1.4), clamp01(uv.y + p * 0.3));
        shade = 0.78 + 0.35 * (1.0 - td / max(0.05, funnelR));
    }

    if (mask <= 0.005) return vec4(0.0);
    // Granular stipple inside the 3D formation so it reads as fine suspended sand!
    float stipple = hash12(floor(sampleUv * vec2(260.0, 150.0)));
    float grainMask = smoothstep(0.32, 0.82, stipple) * mask * env;
    vec3 cOld = sampleOld(sampleUv);
    vec3 cNew = (uLiveReveal > 0.5) ? mix(cOld * 1.15, uAccent.rgb, 0.30) : sampleNew(sampleUv);
    return vec4(mix(cOld, cNew, p) * shade, grainMask * 0.88);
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

    // Eroding granular frontier between old wallpaper and new wallpaper
    float delay = sandDelay(uv, mode, aspect);
    float fineNoise = hash12(floor(uv * vec2(220.0, 130.0))) * 0.14 + vnoise(uv * 16.0) * 0.10;
    float erodeThresh = easeInOutCubic(clamp01((p - 0.08) / 0.84)) * 1.18 - 0.06;
    float reveal = smoothstep(delay + fineNoise - 0.09, delay + fineNoise + 0.09, erodeThresh);
    reveal = max(reveal, smoothstep(0.84, 0.98, p));

    vec3 oldRgb = sampleOld(uv);
    vec3 newRgb = (uLiveReveal > 0.5) ? vec3(0.0) : sampleNew(uv);

    // 3 multi-scale GPU sand grain octaves (tens of thousands of crisp grains!)
    vec4 gFine = evalSandOctave(uv, p, mode, aspect, 96.0, 0.85, 3.1);
    vec4 gMed  = evalSandOctave(uv, p, mode, aspect, 56.0, 0.95, 19.7);
    vec4 gHero = evalSandOctave(uv, p, mode, aspect, 32.0, 0.92, 47.3);
    vec4 swarm = evalSwarmFormation(uv, p, mode, aspect);

    // Composite particle octaves front-to-back into a single premultiplied grain layer
    vec3 pCol = swarm.rgb;
    float pA = swarm.a;

    pCol = mix(pCol, gFine.rgb, gFine.a);
    pA = clamp01(pA + gFine.a * (1.0 - pA));

    pCol = mix(pCol, gMed.rgb, gMed.a);
    pA = clamp01(pA + gMed.a * (1.0 - pA));

    pCol = mix(pCol, gHero.rgb, gHero.a);
    pA = clamp01(pA + gHero.a * (1.0 - pA));

    // Fade grains cleanly out at the very end so final frame matches 1:1
    pA *= (1.0 - smoothstep(0.90, 0.992, p));

    if (uLiveReveal > 0.5) {
        float oldA = 1.0 - reveal;
        float outA = pA + oldA * (1.0 - pA);
        vec3 premul = pCol * pA + oldRgb * oldA * (1.0 - pA);
        fragColor = vec4(premul, outA) * qt_Opacity;
    } else {
        vec3 base = mix(oldRgb, newRgb, reveal);
        vec3 outRgb = mix(base, pCol, pA);
        fragColor = vec4(outRgb, 1.0) * qt_Opacity;
    }
}
