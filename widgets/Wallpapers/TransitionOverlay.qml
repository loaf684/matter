pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Effects
import QtQuick.Shapes

// Fullscreen borderless, click-through transition overlay executing ALL 65 skwd-wall &
// skwd-paper transitions natively on Qt 6.12 GPU (ZERO per-frame CPU Canvas!):
//   - Compiled Qt 6 .qsb GLSL/HLSL50 ShaderEffect pipeline (`fx_transitions.frag.qsb`,
//     `sand_particles.frag.qsb`, `subject_studio.frag.qsb`)
//   - True GPU refraction, Voronoi crystal shatter, multi-octave full-res wallpaper-colored
//     sand particle swarms, and 7 v1.0.1 studio transitions (`pop-out`, `punch-in`, `tape`,
//     `colouring-book`, `cel-layers`, `rain-window`, `cloudburst`)
//   - Native premultiplied-alpha `liveReveal` over live Wallpaper Engine desktops
//   - Atomic Window.opacity finishFade (zero oldImg/backdrop bleed-through on commits!)
Window {
    id: overlay

    signal commitWallpaper()
    signal liveHoldReady()
    signal finished()

    property string mode: "subject-scan"
    property int durationMs: 1200
    property url oldUrl: ""
    property url newUrl: ""
    property url cutoutUrl: ""
    property url sketchUrl: ""
    property color accentColor: "#F5C2E7"
    property color paperColor: "#F1EBDC"
    property color inkColor: "#1B1824"
    property string titleText: ""
    property string metaText: ""
    property var bbox: ({ x: 0.25, y: 0.14, w: 0.50, h: 0.78, cx: 0.50, cy: 0.48 })
    property real subjectScore: 0.75
    property var oldColorGrid: null
    property var newColorGrid: null
    property var desktopLayout: null
    property bool oldIsStatic: false
    property int newOrigWidth: 0
    property int newOrigHeight: 0
    property int oldOrigWidth: 0
    property int oldOrigHeight: 0
    readonly property color desktopBgColor: (desktopLayout && desktopLayout.bgColor) ? desktopLayout.bgColor : "#000000"
    // Caps decoded GPU textures at <=64 MB (under Qt 6's 128 MB QImageReader limit) without ever upscaling smaller images
    readonly property size maxTexSourceSize: Qt.size(4096, 4096)

    property real progress: 0
    property bool active: false
    property bool awaitingReveal: false
    property bool holdingForNext: false
    property bool handoffActive: false
    property url handoffHoldUrl: ""
    property var handoffHoldRect: null
    property int warmupSwaps: 0
    property int warmupReadyTicks: 0
    property bool isLiveCommit: false
    property bool liveReveal: false
    property bool awaitingLiveCommit: false
    property bool liveHoldNotified: false
    property bool committed: false
    property bool waitForCommit: false
    property bool commitFinished: true
    property int commitToken: 0
    property int playSeq: 0
    property bool animDone: false

    readonly property var fxModeMap: ({
        "directional-wipe": 0, "sweep": 1, "colour-distance": 2, "polka-dots-curtain": 3,
        "mosaic-tumble": 4, "randomsquares": 5, "pixelate": 6, "pixelfade-wave": 7,
        "puzzle-right": 8, "voronoi-shatter": 9, "ink-splash": 10, "inkwell-drop": 11,
        "smoke": 12, "perlin": 13, "plasma-flow": 14, "liquid-ripple": 15,
        "wave-warp": 16, "heat-melt": 17, "flyeye": 18, "crazy-parametric": 19,
        "polar-function": 20, "crosshatch": 21, "sunlit-arcade": 22, "hyperspeed": 23,
        "crop-relay": 24, "glitch": 25, "glitch-displace": 26, "parametric-glitch": 27,
        "static-fade": 28, "crosswarp": 29, "morph": 30, "iris": 31,
        "circle-crop": 32, "paper-heart": 33, "rain-window": 34, "cloudburst": 35
    })
    readonly property int fxShaderModeId: (fxModeMap[mode] !== undefined) ? fxModeMap[mode] : -1
    readonly property bool isFxShaderMode: fxShaderModeId >= 0

    readonly property var sandModeMap: ({
        "sand": 0, "sand-bloom": 0, "sand-maelstrom": 1, "sand-murmuration": 2,
        "sand-donut": 3, "sand-globe": 4, "sand-helix": 5, "sand-galaxy": 6,
        "sand-mobius": 7, "sand-tornado": 8
    })
    readonly property int sandShaderModeId: (sandModeMap[mode] !== undefined) ? sandModeMap[mode] : -1
    readonly property bool isSandMode: sandShaderModeId >= 0

    readonly property var studioModeMap: ({
        "pop-out": 0, "punch-in": 1, "tape": 2, "colouring-book": 3, "cel-layers": 4
    })
    readonly property int studioShaderModeId: (studioModeMap[mode] !== undefined) ? studioModeMap[mode] : -1
    readonly property bool isSubjectStudioMode: studioShaderModeId >= 0
    readonly property int liveStudioModeId: liveReveal
        ? (mode === "photo-cutout" ? 5 : (mode === "drawing" ? 6 : (mode === "edge-transition" ? 7 : -1)))
        : -1
    readonly property bool usesStudioShader: isSubjectStudioMode || liveStudioModeId >= 0
    readonly property bool usesShaderPipeline: isFxShaderMode || isSandMode || usesStudioShader

    readonly property bool inFinalHold: active && !liveReveal && progress >= 0.995

    flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint
        | Qt.NoDropShadowWindowHint | Qt.WindowDoesNotAcceptFocus | Qt.WindowTransparentForInput
    color: "transparent"
    visible: active
    opacity: 0.0

    function normalizeMode(raw: string): string {
        if (raw === "subject-pop") return "photo-cutout"
        if (raw === "slats") return "slat-turn"
        if (raw === "sketch") return "drawing"
        if (raw === "fade") return "crossfade"
        if (raw === "sand") return "sand-bloom"
        if (raw === "auto" || raw === "random" || !raw) return "subject-scan"
        return raw
    }

    function _monitorsTileRectangle(mons: var): bool {
        if (!mons || mons.length < 2)
            return false
        const w0 = Number(mons[0].w || 0), h0 = Number(mons[0].h || 0)
        if (w0 <= 0 || h0 <= 0)
            return false
        let minX = Number(mons[0].x || 0), minY = Number(mons[0].y || 0)
        let maxX = minX + w0, maxY = minY + h0
        let area = 0
        for (let i = 0; i < mons.length; i++) {
            const mx = Number(mons[i].x || 0), my = Number(mons[i].y || 0)
            const mw = Number(mons[i].w || 0), mh = Number(mons[i].h || 0)
            if (mw !== w0 || mh !== h0)
                return false
            if (mx < minX) minX = mx
            if (my < minY) minY = my
            if (mx + mw > maxX) maxX = mx + mw
            if (my + mh > maxY) maxY = my + mh
            area += mw * mh
        }
        return area === (maxX - minX) * (maxY - minY)
    }

    function _transcodeSize(iw: int, ih: int, layout: var): var {
        if (iw <= 0 || ih <= 0 || !layout)
            return { w: iw, h: ih }
        const maxVd = Number(layout.maxVirtualDesktop || 0)
        const maxMon = Number(layout.maxMonitor || 0)
        if (maxVd <= 0 || maxMon <= 0)
            return { w: iw, h: ih }
        const aspect = iw / ih
        const limit = Math.max(maxVd, Math.floor(Math.max(maxMon * aspect, maxMon / aspect)))
        if (iw <= limit && ih <= limit)
            return { w: iw, h: ih }
        return {
            w: Math.max(1, Math.min(limit, Math.floor((limit / ih) * iw))),
            h: Math.max(1, Math.min(limit, Math.floor((limit / iw) * ih)))
        }
    }

    // Exact Windows 10/11 static wallpaper placement (Fill/Span 1/3 vertical anchor, Fit, Stretch, Center, Tile, Autospan, Transcode cap)
    function computePlacementRect(iw: real, ih: real, origW: int, origH: int, stageW: real, stageH: real, isStatic: bool): var {
        if (stageW <= 0 || stageH <= 0)
            return { x: 0, y: 0, w: Math.max(1, stageW), h: Math.max(1, stageH), tiled: false, tileW: Math.max(1, stageW), tileH: Math.max(1, stageH), coversStage: true }
        const effW = iw > 0 ? iw : (origW > 0 ? origW : stageW)
        const effH = ih > 0 ? ih : (origH > 0 ? origH : stageH)
        if (!isStatic) {
            const sc = Math.max(stageW / Math.max(1, effW), stageH / Math.max(1, effH))
            const dw = effW * sc
            const dh = effH * sc
            return { x: (stageW - dw) * 0.5, y: (stageH - dh) * 0.5, w: dw, h: dh, tiled: false, tileW: dw, tileH: dh, coversStage: true }
        }

        const layout = overlay.desktopLayout
        const dpr = Math.max(1.0, Screen.devicePixelRatio || 1.0)
        const estX = Math.round(overlay.x * dpr)
        const estY = Math.round(overlay.y * dpr)
        const estW = Math.max(1, Math.round(stageW * dpr))
        const estH = Math.max(1, Math.round(stageH * dpr))

        const mons = (layout && Array.isArray(layout.monitors)) ? layout.monitors : []
        let mx = estX, my = estY, mw = estW, mh = estH
        if (mons.length === 1 && Number(mons[0].w || 0) > 0 && Number(mons[0].h || 0) > 0) {
            mx = Number(mons[0].x || 0); my = Number(mons[0].y || 0)
            mw = Number(mons[0].w); mh = Number(mons[0].h)
        } else if (mons.length > 1) {
            let bestScore = 1e12
            const rawX = Math.round(overlay.x)
            const rawY = Math.round(overlay.y)
            for (let i = 0; i < mons.length; i++) {
                const m = mons[i]
                const cmw = Number(m && m.w ? m.w : 0)
                const cmh = Number(m && m.h ? m.h : 0)
                if (cmw <= 0 || cmh <= 0)
                    continue
                const cmx = Number(m.x || 0), cmy = Number(m.y || 0)
                const posDistScaled = Math.abs(cmx - estX) + Math.abs(cmy - estY)
                const posDistRaw = Math.abs(cmx - rawX) + Math.abs(cmy - rawY)
                const sizeDist = Math.abs(cmw - estW) + Math.abs(cmh - estH)
                const score = Math.min(posDistScaled, posDistRaw) + sizeDist * 4
                if (score < bestScore) {
                    bestScore = score
                    mx = cmx; my = cmy; mw = cmw; mh = cmh
                }
            }
        }

        const vr = (layout && layout.virtualRect && Number(layout.virtualRect.w || 0) > 0 && Number(layout.virtualRect.h || 0) > 0)
            ? layout.virtualRect
            : { x: mx, y: my, w: mw, h: mh }
        const vx = Number(vr.x || 0), vy = Number(vr.y || 0), vw = Number(vr.w || mw), vh = Number(vr.h || mh)

        const scaleX = stageW / Math.max(1, mw)
        const scaleY = stageH / Math.max(1, mh)

        const sameOrient = origW > 0 && origH > 0 && ((origW >= origH) === (effW >= effH))
        const srcW = sameOrient ? origW : Math.max(1, Math.round(effW))
        const srcH = sameOrient ? origH : Math.max(1, Math.round(effH))
        const tc = _transcodeSize(srcW, srcH, layout)
        const tw = Math.max(1, tc.w)
        const th = Math.max(1, tc.h)

        const mode = (layout && layout.fitMode) ? String(layout.fitMode) : "fill"
        const panoThresh = (layout && Number(layout.panoramaThreshold) > 0) ? Number(layout.panoramaThreshold) : 2.22
        const autoSpan = (mode === "fill" || mode === "fit") && _monitorsTileRectangle(mons) && tw >= th && (tw / th) > panoThresh

        let px = 0, py = 0, pw = mw, ph = mh
        let tiled = false
        let tileW = stageW, tileH = stageH

        if (mode === "stretch") {
            px = 0; py = 0; pw = mw; ph = mh
        } else if (mode === "tile") {
            const remX = (vx - mx) % tw
            const remY = (vy - my) % th
            const offX = remX > 0 ? (remX - tw) : remX
            const offY = remY > 0 ? (remY - th) : remY
            px = offX; py = offY
            pw = mw - offX; ph = mh - offY
            tiled = true
            tileW = tw * scaleX
            tileH = th * scaleY
        } else if (mode === "center") {
            pw = tw; ph = th
            px = Math.trunc((mw - pw) / 2)
            py = Math.trunc((mh - ph) / 2)
        } else if (mode === "fit") {
            const ax = autoSpan ? vx : mx, ay = autoSpan ? vy : my
            const aw = autoSpan ? vw : mw, ah = autoSpan ? vh : mh
            const s = Math.min(aw / tw, ah / th)
            pw = Math.max(1, Math.floor(tw * s + 0.5))
            ph = Math.max(1, Math.floor(th * s + 0.5))
            px = Math.trunc((aw - pw) / 2) + (ax - mx)
            py = Math.trunc((ah - ph) / 2) + (ay - my)
        } else {
            // Fill (10) & Span (22): horizontal center (1/2), vertical top-third (1/3) matching Windows CWallpaperRenderer!
            const useSpan = mode === "span" || autoSpan
            const ax = useSpan ? vx : mx, ay = useSpan ? vy : my
            const aw = useSpan ? vw : mw, ah = useSpan ? vh : mh
            const s = Math.max(aw / tw, ah / th)
            pw = Math.max(1, Math.floor(tw * s + 0.5))
            ph = Math.max(1, Math.floor(th * s + 0.5))
            px = Math.trunc((aw - pw) / 2) + (ax - mx)
            py = Math.round((ah - ph) / 3) + (ay - my)
        }

        const coversStage = tiled || (px <= 0 && py <= 0 && (px + pw) >= mw && (py + ph) >= mh)
        return {
            x: px * scaleX,
            y: py * scaleY,
            w: pw * scaleX,
            h: ph * scaleY,
            tiled: tiled,
            tileW: tiled ? tileW : (pw * scaleX),
            tileH: tiled ? tileH : (ph * scaleY),
            coversStage: coversStage
        }
    }

    function rectMatrix(iw: real, ih: real, rect: var): matrix4x4 {
        if (iw <= 0 || ih <= 0 || !rect || rect.w <= 0 || rect.h <= 0)
            return Qt.matrix4x4()
        const dpr = Math.max(1.0, Screen.devicePixelRatio || 1.0)
        const tw = rect.tiled ? Math.max(1, rect.tileW || rect.w) : rect.w
        const th = rect.tiled ? Math.max(1, rect.tileH || rect.h) : rect.h
        const sx = (tw * dpr) / iw
        const sy = (th * dpr) / ih
        return Qt.matrix4x4(sx, 0, 0, rect.x, 0, sy, 0, rect.y, 0, 0, 1, 0, 0, 0, 0, 1)
    }

    function _clearResources() {
        overlay.oldUrl = ""
        overlay.newUrl = ""
        overlay.cutoutUrl = ""
        overlay.sketchUrl = ""
        overlay.oldColorGrid = null
        overlay.newColorGrid = null
    }

    function _imgReady(img: var, urlVal: var): bool {
        if (String(urlVal || "") === "")
            return true
        return img.status === Image.Ready || img.status === Image.Error
    }

    function _stageImagesReady(): bool {
        if (overlay.awaitingLiveCommit)
            return _imgReady(oldImg, overlay.oldUrl)
        if (!overlay.liveReveal) {
            if (!_imgReady(newGpuWrap, overlay.newUrl))
                return false
            if (!_imgReady(finalHoldImg, overlay.newUrl))
                return false
            if (!_imgReady(oldImg, overlay.oldUrl))
                return false
        } else {
            if (!_imgReady(oldGpuWrap, overlay.oldUrl))
                return false
        }
        if ((overlay.liveReveal || overlay.usesShaderPipeline || overlay.mode === "slat-turn"
                || overlay.mode === "subject-scan" || overlay.mode === "photo-cutout")
            && !_imgReady(oldGpuWrap, overlay.oldUrl))
            return false
        if ((overlay.mode === "directional" || overlay.mode === "directional-scaled") && !_imgReady(dirOldImg, overlay.oldUrl))
            return false
        if (stage.usesSketch && !_imgReady(sketchGpuWrap, overlay.sketchUrl))
            return false
        if (stage.usesCutout && !_imgReady(cutoutGpuWrap, overlay.cutoutUrl))
            return false
        return true
    }

    function holdOldForLiveApply(opts: var) {
        anim.stop()
        finishFade.stop()
        commitTimer.stop()
        holdTimeoutTimer.stop()
        revealCheckTimer.stop()
        revealFallbackTimer.stop()
        prepHoldTimeoutTimer.stop()
        liveHoldTimeoutTimer.stop()

        const keepOpaque = overlay.active && overlay.opacity > 0.05
        if (keepOpaque && String(overlay.handoffHoldUrl || "") === "") {
            const useNew = !overlay.liveReveal && overlay.progress >= 0.45 && String(overlay.newUrl || "") !== ""
            const holdU = useNew ? overlay.newUrl : (String(overlay.oldUrl || "") !== "" ? overlay.oldUrl : overlay.newUrl)
            if (String(holdU || "") !== "") {
                overlay.handoffHoldUrl = holdU
                overlay.handoffHoldRect = useNew ? stage.newRect : stage.oldRect
                overlay.handoffActive = true
            }
        } else if (!keepOpaque) {
            overlay.handoffActive = false
            overlay.handoffHoldUrl = ""
            overlay.handoffHoldRect = null
            overlay.opacity = 0.0
        }

        const scr = opts.screen
        if (scr) {
            overlay.x = scr.virtualX
            overlay.y = scr.virtualY
            overlay.width = scr.width
            overlay.height = scr.height
        }

        overlay.playSeq++
        overlay.holdingForNext = false
        overlay.liveReveal = false
        overlay.isLiveCommit = true
        overlay.awaitingLiveCommit = true
        overlay.liveHoldNotified = false
        overlay.awaitingReveal = true
        overlay.warmupSwaps = 0
        overlay.warmupReadyTicks = 0
        overlay.progress = 0
        overlay.animDone = false
        overlay.committed = true
        overlay.waitForCommit = false
        overlay.commitFinished = true

        const nextOldUrl = opts.oldUrl || ""
        if (String(nextOldUrl).includes("transition_old_"))
            overlay.oldUrl = ""
        if (opts.desktopLayout && typeof opts.desktopLayout === "object")
            overlay.desktopLayout = opts.desktopLayout
        overlay.oldIsStatic = !!opts.oldIsStatic
        overlay.oldOrigWidth = Number(opts.oldOrigWidth || 0)
        overlay.oldOrigHeight = Number(opts.oldOrigHeight || 0)
        overlay.newUrl = ""
        overlay.cutoutUrl = ""
        overlay.sketchUrl = ""
        overlay.oldUrl = nextOldUrl

        overlay.active = true
        revealCheckTimer.restart()
        revealFallbackTimer.restart()
        liveHoldTimeoutTimer.restart()
        Qt.callLater(() => {
            if (overlay.active)
                overlay.requestUpdate()
        })
    }

    function revealAndStart() {
        if (!overlay.active || !overlay.awaitingReveal)
            return
        overlay.awaitingReveal = false
        overlay.holdingForNext = false
        overlay.handoffActive = false
        overlay.handoffHoldUrl = ""
        overlay.handoffHoldRect = null
        revealCheckTimer.stop()
        revealFallbackTimer.stop()
        prepHoldTimeoutTimer.stop()
        if (overlay.awaitingLiveCommit) {
            overlay.opacity = 1.0
            if (!overlay.liveHoldNotified) {
                overlay.liveHoldNotified = true
                overlay.liveHoldReady()
            }
            return
        }
        // Frame 0 (matching the real desktop 1:1) is ALREADY presented in the D3D11 front buffer;
        // flipping Window.opacity 0 -> 1 is an atomic DWM composite with ZERO black flash!
        overlay.opacity = 1.0
        if (!overlay.liveReveal) {
            commitTimer.interval = 16
            commitTimer.restart()
        } else {
            overlay.committed = true
        }
        anim.restart()
    }

    function holdForNextTransition(preferredUrl: url) {
        if (!overlay.active || overlay.opacity <= 0.05) {
            stopNow()
            return
        }
        anim.stop()
        finishFade.stop()
        commitTimer.stop()
        holdTimeoutTimer.stop()
        revealCheckTimer.stop()
        revealFallbackTimer.stop()

        if (overlay.holdingForNext && String(overlay.handoffHoldUrl || "") !== "") {
            overlay.handoffActive = true
            overlay.awaitingReveal = false
            overlay.opacity = 1.0
            prepHoldTimeoutTimer.restart()
            return
        }
        const useNew = !overlay.liveReveal && !overlay.awaitingLiveCommit && overlay.progress >= 0.45 && String(overlay.newUrl || "") !== ""
        const fallbackUrl = useNew ? overlay.newUrl : (String(overlay.oldUrl || "") !== "" ? overlay.oldUrl : overlay.newUrl)
        const holdU = String(preferredUrl || "") !== "" ? preferredUrl : fallbackUrl
        if (String(holdU || "") === "") {
            stopNow()
            return
        }
        if (String(holdU).includes("transition_old_"))
            overlay.handoffHoldUrl = ""
        overlay.handoffHoldUrl = holdU
        overlay.handoffHoldRect = (String(holdU) === String(overlay.newUrl)) ? stage.newRect : stage.oldRect
        overlay.handoffActive = true
        overlay.holdingForNext = true
        overlay.awaitingReveal = false
        overlay.opacity = 1.0
        prepHoldTimeoutTimer.restart()
    }

    onFrameSwapped: {
        if (overlay.active && overlay.awaitingReveal && overlay._stageImagesReady()) {
            overlay.warmupSwaps++
            if (overlay.warmupSwaps >= 2)
                overlay.revealAndStart()
            else
                overlay.requestUpdate()
        }
    }

    function play(opts: var) {
        anim.stop()
        finishFade.stop()
        commitTimer.stop()
        holdTimeoutTimer.stop()
        revealCheckTimer.stop()
        revealFallbackTimer.stop()
        prepHoldTimeoutTimer.stop()
        liveHoldTimeoutTimer.stop()

        const keepOpaque = overlay.active && overlay.opacity > 0.05
        if (keepOpaque) {
            if (!overlay.holdingForNext) {
                const useNew = !overlay.liveReveal && !overlay.awaitingLiveCommit && overlay.progress >= 0.45 && String(overlay.newUrl || "") !== ""
                const holdU = useNew ? overlay.newUrl : (String(overlay.oldUrl || "") !== "" ? overlay.oldUrl : overlay.newUrl)
                if (String(holdU || "") !== "") {
                    if (String(holdU).includes("transition_old_"))
                        overlay.handoffHoldUrl = ""
                    overlay.handoffHoldUrl = holdU
                    overlay.handoffHoldRect = useNew ? stage.newRect : stage.oldRect
                    overlay.handoffActive = true
                }
            }
            overlay.holdingForNext = false
            overlay.opacity = 1.0
        } else {
            overlay.handoffActive = false
            overlay.holdingForNext = false
            overlay.handoffHoldUrl = ""
            overlay.handoffHoldRect = null
            // Keep HWND alpha=0 BEFORE showing so DWM never flashes an uninitialized D3D11 backbuffer
            // or `#090B11` frame while textures decode & upload!
            overlay.opacity = 0.0
        }
        overlay.awaitingReveal = true
        overlay.warmupSwaps = 0
        overlay.warmupReadyTicks = 0

        const scr = opts.screen
        if (scr) {
            overlay.x = scr.virtualX
            overlay.y = scr.virtualY
            overlay.width = scr.width
            overlay.height = scr.height
        }

        overlay.playSeq++

        const nextOldUrl = opts.oldUrl || ""
        const nextNewUrl = opts.newUrl || ""
        if (String(nextOldUrl).includes("transition_old_"))
            overlay.oldUrl = ""
        overlay.cutoutUrl = ""
        overlay.sketchUrl = ""

        overlay.mode = normalizeMode(opts.mode || "subject-scan")
        overlay.durationMs = Math.max(300, Math.min(4000, opts.durationMs || 1200))
        overlay.accentColor = opts.accentColor || "#F5C2E7"
        overlay.paperColor = opts.paperColor || "#F1EBDC"
        overlay.inkColor = opts.inkColor || "#1B1824"
        overlay.titleText = opts.titleText || ""
        overlay.metaText = opts.metaText || ""
        overlay.bbox = opts.bbox || ({ x: 0.25, y: 0.14, w: 0.50, h: 0.78, cx: 0.50, cy: 0.48 })
        overlay.subjectScore = (typeof opts.subjectScore === "number") ? opts.subjectScore : 0.75
        overlay.oldColorGrid = opts.oldColorGrid || null
        overlay.newColorGrid = opts.newColorGrid || null
        if (opts.desktopLayout && typeof opts.desktopLayout === "object")
            overlay.desktopLayout = opts.desktopLayout
        overlay.oldIsStatic = !!opts.oldIsStatic
        overlay.newOrigWidth = Number(opts.newOrigWidth || 0)
        overlay.newOrigHeight = Number(opts.newOrigHeight || 0)
        overlay.oldOrigWidth = Number(opts.oldOrigWidth || 0)
        overlay.oldOrigHeight = Number(opts.oldOrigHeight || 0)
        overlay.isLiveCommit = !!opts.isLiveCommit
        overlay.liveReveal = !!opts.liveReveal
        overlay.awaitingLiveCommit = false
        overlay.liveHoldNotified = false

        overlay.oldUrl = nextOldUrl
        overlay.newUrl = nextNewUrl
        overlay.cutoutUrl = opts.cutoutUrl || ""
        overlay.sketchUrl = opts.sketchUrl || ""

        overlay.progress = 0
        overlay.committed = overlay.liveReveal
        overlay.waitForCommit = overlay.liveReveal ? false : !!opts.waitForCommit
        overlay.commitFinished = !overlay.waitForCommit
        overlay.commitToken = opts.commitToken || 0
        overlay.animDone = false

        overlay.active = true
        revealCheckTimer.restart()
        revealFallbackTimer.restart()
        Qt.callLater(() => {
            if (!overlay.active)
                return
            overlay.requestUpdate()
        })
    }

    function tryFinishOverlay() {
        if (!overlay.active || !overlay.animDone || finishFade.running)
            return
        if (overlay.waitForCommit && !overlay.commitFinished) {
            holdTimeoutTimer.restart()
            return
        }
        holdTimeoutTimer.stop()
        if (overlay.liveReveal) {
            // In liveReveal mode, p=1.0 is ALREADY 100% alpha-transparent over the running 100% live WE desktop!
            prepHoldTimeoutTimer.stop()
            liveHoldTimeoutTimer.stop()
            overlay.awaitingReveal = false
            overlay.awaitingLiveCommit = false
            overlay.liveHoldNotified = false
            overlay.holdingForNext = false
            overlay.handoffActive = false
            overlay.handoffHoldUrl = ""
            overlay.handoffHoldRect = null
            overlay.liveReveal = false
            overlay.active = false
            overlay.opacity = 0.0
            overlay._clearResources()
            overlay.finished()
            return
        }
        // Always perform an atomic Window.opacity fade from the native-res finalHoldImg frame
        // into the real desktop (120ms for settled static, 160ms for settled live WE) -> ZERO snap or flash!
        finishFade.duration = overlay.isLiveCommit ? 160 : 120
        finishFade.restart()
    }

    function refreshLiveHoldTimeout() {
        if (overlay.active && overlay.awaitingLiveCommit)
            liveHoldTimeoutTimer.restart()
    }

    function notifyCommitDone(token: int) {
        if (overlay.waitForCommit && token !== overlay.commitToken)
            return
        overlay.commitFinished = true
        if (overlay.active && overlay.animDone && !finishFade.running)
            tryFinishOverlay()
    }

    function stopNow() {
        anim.stop()
        finishFade.stop()
        commitTimer.stop()
        holdTimeoutTimer.stop()
        revealCheckTimer.stop()
        revealFallbackTimer.stop()
        prepHoldTimeoutTimer.stop()
        liveHoldTimeoutTimer.stop()
        overlay.awaitingReveal = false
        overlay.awaitingLiveCommit = false
        overlay.liveHoldNotified = false
        overlay.liveReveal = false
        overlay.holdingForNext = false
        overlay.handoffActive = false
        overlay.handoffHoldUrl = ""
        overlay.handoffHoldRect = null
        overlay.opacity = 0.0
        overlay.active = false
        overlay.progress = 0
        overlay.commitToken = 0
        _clearResources()
    }

    function clamp01(v: real): real { return Math.max(0, Math.min(1, v)) }
    function smoothstep(a: real, b: real, x: real): real {
        const t = clamp01((x - a) / Math.max(0.0001, b - a))
        return t * t * (3 - 2 * t)
    }
    function easeOutCubic(x: real): real { const t = clamp01(x); return 1 - Math.pow(1 - t, 3) }
    function easeInOutCubic(x: real): real {
        const t = clamp01(x)
        return t < 0.5 ? (4 * t * t * t) : (1 - Math.pow(-2 * t + 2, 3) / 2)
    }
    function easeOutBack(x: real): real {
        const t = clamp01(x)
        const c1 = 1.70158, c3 = c1 + 1
        return 1 + c3 * Math.pow(t - 1, 3) + c1 * Math.pow(t - 1, 2)
    }
    function easeOutBounce(x: real): real {
        let t = clamp01(x)
        const n1 = 7.5625, d1 = 2.75
        if (t < 1 / d1) return n1 * t * t
        if (t < 2 / d1) { t -= 1.5 / d1; return n1 * t * t + 0.75 }
        if (t < 2.5 / d1) { t -= 2.25 / d1; return n1 * t * t + 0.9375 }
        t -= 2.625 / d1
        return n1 * t * t + 0.984375
    }

    Timer {
        id: revealCheckTimer
        interval: 16
        repeat: true
        onTriggered: {
            if (!overlay.active || !overlay.awaitingReveal) {
                stop()
                return
            }
            if (overlay._stageImagesReady()) {
                overlay.warmupReadyTicks++
                overlay.requestUpdate()
                if (overlay.warmupSwaps >= 2 || overlay.warmupReadyTicks >= 3)
                    overlay.revealAndStart()
            }
        }
    }

    Timer {
        id: revealFallbackTimer
        interval: 500
        repeat: false
        onTriggered: overlay.revealAndStart()
    }

    Timer {
        id: prepHoldTimeoutTimer
        interval: 3500
        repeat: false
        onTriggered: {
            if (overlay.holdingForNext)
                overlay.stopNow()
        }
    }

    Timer {
        id: liveHoldTimeoutTimer
        interval: 24000
        repeat: false
        onTriggered: {
            if (overlay.awaitingLiveCommit)
                overlay.stopNow()
        }
    }

    Timer {
        id: commitTimer
        interval: 16
        repeat: false
        onTriggered: {
            if (!overlay.committed) {
                overlay.committed = true
                overlay.commitWallpaper()
            }
        }
    }

    Timer {
        id: holdTimeoutTimer
        interval: overlay.isLiveCommit ? 15000 : 9000
        repeat: false
        onTriggered: {
            overlay.commitFinished = true
            overlay.tryFinishOverlay()
        }
    }

    // Atomic Window.opacity fade — DWM composites the entire window as ONE surface (ZERO oldImg bleed!)
    NumberAnimation {
        id: finishFade
        target: overlay
        property: "opacity"
        from: 1.0
        to: 0.0
        duration: 120
        easing.type: Easing.InOutCubic
        onFinished: {
            prepHoldTimeoutTimer.stop()
            overlay.awaitingReveal = false
            overlay.holdingForNext = false
            overlay.handoffActive = false
            overlay.handoffHoldUrl = ""
            overlay.handoffHoldRect = null
            overlay.active = false
            overlay.opacity = 0.0
            overlay._clearResources()
            overlay.finished()
        }
    }

    NumberAnimation {
        id: anim
        target: overlay
        property: "progress"
        from: 0
        to: 1
        duration: overlay.durationMs
        easing.type: Easing.Linear
        onFinished: {
            if (!overlay.committed) {
                overlay.committed = true
                overlay.commitWallpaper()
            }
            overlay.animDone = true
            overlay.tryFinishOverlay()
        }
    }

    component WallpaperPlane: Item {
        id: wpPlane

        property url source: ""
        property var placement: null
        property bool cacheImage: true
        property bool showBackground: true
        property alias status: wpImg.status
        property alias implicitImageWidth: wpImg.implicitWidth
        property alias implicitImageHeight: wpImg.implicitHeight
        property alias imageItem: wpImg

        readonly property bool isTiled: !!(placement && placement.tiled)
        readonly property real tileScaleX: isTiled && wpImg.implicitWidth > 0 ? Math.max(0.05, (placement.tileW || wpImg.implicitWidth) / wpImg.implicitWidth) : 1.0
        readonly property real tileScaleY: isTiled && wpImg.implicitHeight > 0 ? Math.max(0.05, (placement.tileH || wpImg.implicitHeight) / wpImg.implicitHeight) : 1.0

        clip: true

        Rectangle {
            anchors.fill: parent
            color: overlay.desktopBgColor
            visible: wpPlane.showBackground && (!wpPlane.placement || !wpPlane.placement.coversStage)
        }

        Image {
            id: wpImg
            x: wpPlane.placement ? wpPlane.placement.x : 0
            y: wpPlane.placement ? wpPlane.placement.y : 0
            width: wpPlane.placement ? (wpPlane.isTiled ? (wpPlane.placement.w / wpPlane.tileScaleX) : wpPlane.placement.w) : wpPlane.width
            height: wpPlane.placement ? (wpPlane.isTiled ? (wpPlane.placement.h / wpPlane.tileScaleY) : wpPlane.placement.h) : wpPlane.height
            source: wpPlane.source
            sourceSize: overlay.maxTexSourceSize
            autoTransform: true
            fillMode: wpPlane.isTiled ? Image.Tile : Image.Stretch
            smooth: true
            cache: wpPlane.cacheImage
            asynchronous: false
            transform: Scale {
                xScale: wpPlane.tileScaleX
                yScale: wpPlane.tileScaleY
            }
        }
    }

    // ── ROOT STAGE ──────────────────────────────────────────────────────────
    Item {
        id: stage
        anchors.fill: parent
        visible: overlay.active
        clip: true

        readonly property real p: overlay.progress
        readonly property bool showBody: !overlay.inFinalHold
        readonly property var newRect: overlay.computePlacementRect(
            newGpuWrap.implicitImageWidth > 0 ? newGpuWrap.implicitImageWidth : finalHoldImg.implicitImageWidth,
            newGpuWrap.implicitImageHeight > 0 ? newGpuWrap.implicitImageHeight : finalHoldImg.implicitImageHeight,
            overlay.newOrigWidth,
            overlay.newOrigHeight,
            width,
            height,
            !overlay.isLiveCommit
        )
        readonly property var oldRect: overlay.computePlacementRect(
            oldImg.implicitImageWidth > 0 ? oldImg.implicitImageWidth : oldGpuWrap.implicitImageWidth,
            oldImg.implicitImageHeight > 0 ? oldImg.implicitImageHeight : oldGpuWrap.implicitImageHeight,
            overlay.oldOrigWidth,
            overlay.oldOrigHeight,
            width,
            height,
            overlay.oldIsStatic
        )
        readonly property bool newShapeNeedsComposite: !newRect.coversStage || newRect.tiled
        readonly property bool oldShapeNeedsComposite: !oldRect.coversStage || oldRect.tiled

        // Windows-placement-remapped subject bbox + true focal center so HUD, sticker card & iris lock 1:1 on any aspect ratio/style
        readonly property var mappedBbox: {
            const b = overlay.bbox || { x: 0.25, y: 0.14, w: 0.50, h: 0.78, cx: 0.50, cy: 0.48 }
            const r = stage.newRect
            const dw = (r && r.w > 0) ? (r.tiled ? (r.tileW || r.w) : r.w) : width
            const dh = (r && r.h > 0) ? (r.tiled ? (r.tileH || r.h) : r.h) : height
            const ox = r ? r.x : 0
            const oy = r ? r.y : 0
            const rx = Math.max(16, Math.min(width - 120, ox + b.x * dw))
            const ry = Math.max(36, Math.min(height - 120, oy + b.y * dh))
            const rx2 = Math.max(rx + 80, Math.min(width - 16, ox + (b.x + b.w) * dw))
            const ry2 = Math.max(ry + 80, Math.min(height - 16, oy + (b.y + b.h) * dh))
            const fcx = (typeof b.cx === "number") ? Math.max(rx + 24, Math.min(rx2 - 24, ox + b.cx * dw)) : ((rx + rx2) * 0.5)
            const fcy = (typeof b.cy === "number") ? Math.max(ry + 24, Math.min(ry2 - 24, oy + b.cy * dh)) : ((ry + ry2) * 0.5)
            return { x: rx, y: ry, w: rx2 - rx, h: ry2 - ry, cx: fcx, cy: fcy }
        }
        readonly property real bx: mappedBbox.x
        readonly property real by: mappedBbox.y
        readonly property real bw: mappedBbox.w
        readonly property real bh: mappedBbox.h
        readonly property real bcx: mappedBbox.cx
        readonly property real bcy: mappedBbox.cy
        readonly property bool hasCutout: String(overlay.cutoutUrl) !== ""
        readonly property bool hasSketch: String(overlay.sketchUrl) !== ""
        readonly property bool isSubjectMode: overlay.mode === "subject-scan" || overlay.mode === "photo-cutout"
        readonly property bool usesCutout: isSubjectMode || overlay.mode === "drawing" || overlay.mode === "edge-transition" || overlay.isSubjectStudioMode
        readonly property bool usesSketch: overlay.mode === "drawing" || overlay.mode === "edge-transition"
            || overlay.mode === "colouring-book" || overlay.mode === "cel-layers"
        readonly property vector2d normFocal: Qt.vector2d(bcx / Math.max(1, width), bcy / Math.max(1, height))
        readonly property vector4d normBbox: Qt.vector4d(bx / Math.max(1, width), by / Math.max(1, height), bw / Math.max(1, width), bh / Math.max(1, height))
        readonly property vector2d stageRes: Qt.vector2d(Math.max(1, width), Math.max(1, height))

        // ── HIDDEN GPU SOURCES (zero extra disk decodes, native 1440p/4K DPR!) ──
        Rectangle {
            id: blankTexItem
            z: -30
            width: 2; height: 2
            color: "transparent"
            visible: overlay.active
        }

        ShaderEffectSource {
            id: blankTex
            width: 2; height: 2
            visible: false
            live: true
            hideSource: true
            sourceItem: overlay.active ? blankTexItem : null
        }

        // Windows-aligned GPU sources kept `visible: true; opacity: 1.0` at `z: -20` BEHIND the
        // opaque `#090B11` backdrop (`z: -1`) in static mode, or hidden from direct render via
        // ShaderEffectSource `hideSource: true` in true-alpha `liveReveal` mode!
        WallpaperPlane {
            id: newGpuWrap
            z: -20
            anchors.fill: parent
            visible: overlay.active && stage.showBody && !overlay.liveReveal && !overlay.awaitingLiveCommit
            source: (overlay.active && !overlay.liveReveal && !overlay.awaitingLiveCommit) ? overlay.newUrl : ""
            placement: stage.newRect
        }

        ShaderEffectSource {
            id: newGpuTex
            anchors.fill: parent
            visible: false
            live: true
            hideSource: false
            sourceItem: (overlay.active && stage.showBody && !overlay.liveReveal && !overlay.awaitingLiveCommit && overlay.usesShaderPipeline) ? newGpuWrap : null
        }

        WallpaperPlane {
            id: oldGpuWrap
            z: -21
            anchors.fill: parent
            visible: overlay.active && stage.showBody && !overlay.awaitingLiveCommit && (overlay.liveReveal
                || overlay.usesShaderPipeline || overlay.mode === "slat-turn"
                || overlay.mode === "subject-scan" || overlay.mode === "photo-cutout")
            source: (overlay.active && !overlay.awaitingLiveCommit && (overlay.liveReveal
                || overlay.usesShaderPipeline || overlay.mode === "slat-turn"
                || overlay.mode === "subject-scan" || overlay.mode === "photo-cutout")) ? overlay.oldUrl : ""
            placement: stage.oldRect
            cacheImage: !String(overlay.oldUrl).includes("transition_old_")
        }

        ShaderEffectSource {
            id: oldLiveTex
            anchors.fill: parent
            visible: false
            live: true
            hideSource: overlay.liveReveal
            sourceItem: (overlay.active && stage.showBody && !overlay.awaitingLiveCommit && (overlay.liveReveal || overlay.usesShaderPipeline)) ? oldGpuWrap : null
        }

        WallpaperPlane {
            id: cutoutGpuWrap
            z: -23
            anchors.fill: parent
            visible: overlay.active && stage.showBody && !overlay.awaitingLiveCommit && stage.hasCutout && stage.usesCutout
            source: (overlay.active && !overlay.awaitingLiveCommit && stage.hasCutout && stage.usesCutout) ? overlay.cutoutUrl : ""
            placement: stage.newRect
            showBackground: false
        }

        ShaderEffectSource {
            id: cutoutLiveTex
            anchors.fill: parent
            visible: false
            live: true
            hideSource: overlay.liveReveal
            sourceItem: (overlay.active && stage.showBody && !overlay.awaitingLiveCommit && stage.hasCutout && stage.usesCutout && (overlay.liveReveal || overlay.usesStudioShader)) ? cutoutGpuWrap : null
        }

        WallpaperPlane {
            id: sketchGpuWrap
            z: -22
            anchors.fill: parent
            visible: overlay.active && stage.showBody && !overlay.awaitingLiveCommit && stage.usesSketch
            source: (overlay.active && !overlay.awaitingLiveCommit && stage.usesSketch) ? overlay.sketchUrl : ""
            placement: stage.newRect
        }

        ShaderEffectSource {
            id: sketchLiveTex
            anchors.fill: parent
            visible: false
            live: true
            hideSource: overlay.liveReveal
            sourceItem: (overlay.active && stage.showBody && !overlay.awaitingLiveCommit && stage.usesSketch && (overlay.liveReveal || overlay.usesStudioShader)) ? sketchGpuWrap : null
        }

        // Lazy composite textures ONLY used by ShapePath when Fit/small-Center/Tile needs letterbox bars or tiling (zero cost in Fill/Span/Stretch!).
        // Must stay `visible: true` behind the `z: -1` opaque backdrop so Qt 6 updates the layer FBO for ShapePath.fillItem!
        ShaderEffectSource {
            id: newStageFillTex
            z: -19
            anchors.fill: parent
            visible: overlay.active && stage.showBody && !overlay.liveReveal && !overlay.awaitingLiveCommit && stage.newShapeNeedsComposite
            live: true
            hideSource: false
            sourceItem: (overlay.active && stage.showBody && !overlay.liveReveal && !overlay.awaitingLiveCommit && stage.newShapeNeedsComposite) ? newGpuWrap : null
        }

        ShaderEffectSource {
            id: sketchStageFillTex
            z: -19
            anchors.fill: parent
            visible: overlay.active && stage.showBody && !overlay.liveReveal && !overlay.awaitingLiveCommit && (overlay.mode === "drawing" || overlay.mode === "edge-transition") && stage.newShapeNeedsComposite
            live: true
            hideSource: false
            sourceItem: (overlay.active && stage.showBody && !overlay.liveReveal && !overlay.awaitingLiveCommit && (overlay.mode === "drawing" || overlay.mode === "edge-transition") && stage.newShapeNeedsComposite) ? sketchGpuWrap : null
        }

        // Neon contour source for static edge-transition kept live behind opaque backdrop
        Shape {
            id: edgePolySrc
            z: -15
            anchors.fill: parent
            visible: overlay.active && stage.showBody && !overlay.liveReveal && !overlay.awaitingLiveCommit && overlay.mode === "edge-transition" && stage.hasSketch && sketchGpuWrap.status === Image.Ready && stage.p > 0.01
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                strokeColor: "transparent"; strokeWidth: 0
                fillItem: stage.newShapeNeedsComposite ? sketchStageFillTex : sketchGpuWrap.imageItem
                fillTransform: stage.newShapeNeedsComposite ? Qt.matrix4x4() : overlay.rectMatrix(sketchGpuWrap.implicitImageWidth, sketchGpuWrap.implicitImageHeight, stage.newRect)
                startX: 0; startY: 0
                PathLine { x: drawStage.sketchWave; y: 0 }
                PathLine { x: drawStage.sketchWave - stage.height * 0.62; y: stage.height }
                PathLine { x: 0; y: stage.height }
                PathLine { x: 0; y: 0 }
            }
        }

        // ── OPAQUE BACKDROP & OLD FRAME (hidden during true-alpha liveReveal so live WE desktop shines directly through!) ─
        Rectangle {
            z: -1
            anchors.fill: parent
            color: "#090B11"
            visible: stage.showBody && !overlay.liveReveal
        }

        WallpaperPlane {
            id: oldImg
            z: 0
            anchors.fill: parent
            source: (overlay.active && (!overlay.liveReveal || overlay.awaitingLiveCommit)) ? overlay.oldUrl : ""
            placement: stage.oldRect
            cacheImage: !String(overlay.oldUrl).includes("transition_old_")
            visible: stage.showBody
                && (!overlay.liveReveal || overlay.awaitingLiveCommit)
                && String(overlay.oldUrl) !== ""
                && (overlay.awaitingLiveCommit || (
                    (overlay.mode !== "slat-turn" || stage.p < 0.02)
                    && overlay.mode !== "directional"
                    && overlay.mode !== "directional-scaled"
                    && (overlay.mode !== "circle-crop" || stage.p < 0.01)
                ))
        }

        // ── 1) SUBJECT SCANNER HUD (subject-scan — AI lock-on, DoF separation & laser materialization!) ─
        Item {
            id: scanStage
            anchors.fill: parent
            visible: stage.showBody && !overlay.awaitingLiveCommit && overlay.mode === "subject-scan"

            readonly property bool strongSub: stage.hasCutout && overlay.subjectScore >= 0.22
            readonly property real dofEnv: overlay.smoothstep(0.0, 0.15, stage.p) * (1.0 - overlay.smoothstep(0.64, 0.90, stage.p))
            readonly property real wipeX: stage.width * overlay.easeOutCubic(overlay.clamp01((stage.p - 0.34) / 0.52))
            readonly property real scanFrac: overlay.easeInOutCubic(overlay.clamp01((stage.p - 0.04) / 0.42))
            readonly property real scanWorldY: stage.by + stage.bh * scanFrac
            readonly property real subLiftEnv: Math.sin(overlay.clamp01((stage.p - 0.04) / 0.88) * Math.PI)
            readonly property real subAlpha: overlay.smoothstep(0.04, 0.13, stage.p) * (1.0 - overlay.smoothstep(0.82, 0.96, stage.p))
            readonly property real lockIn: overlay.easeOutCubic(overlay.clamp01(stage.p / 0.18))
            readonly property real padExpand: (1.0 - lockIn) * 40

            // True-alpha live reveal: wipe old wallpaper away left-to-right to expose 100% live WE desktop underneath!
            Item {
                visible: overlay.liveReveal && scanStage.wipeX < stage.width - 0.5
                x: scanStage.wipeX
                y: 0
                width: Math.max(0, stage.width - scanStage.wipeX)
                height: stage.height
                clip: true

                MultiEffect {
                    x: -scanStage.wipeX
                    y: 0
                    width: stage.width
                    height: stage.height
                    source: oldLiveTex
                    autoPaddingEnabled: false
                    blurEnabled: scanStage.dofEnv > 0.01
                    blurMax: 24
                    blur: scanStage.dofEnv * 0.46
                    brightness: -scanStage.dofEnv * 0.16
                    scale: 1.0 - scanStage.dofEnv * 0.026
                    transformOrigin: Item.Center
                }
            }

            // Depth-of-field receding old backdrop (static mode)
            MultiEffect {
                anchors.fill: parent
                visible: !overlay.liveReveal && String(overlay.oldUrl) !== "" && scanStage.dofEnv > 0.01
                source: oldGpuWrap
                autoPaddingEnabled: false
                blurEnabled: true
                blurMax: 24
                blur: scanStage.dofEnv * 0.46
                brightness: -scanStage.dofEnv * 0.16
                scale: 1.0 - scanStage.dofEnv * 0.026
                transformOrigin: Item.Center
            }

            // New background sweeping BEHIND the floating elevated subject (static mode only; liveReveal shows live desktop!)
            Item {
                visible: !overlay.liveReveal
                anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
                width: scanStage.wipeX
                clip: true

                WallpaperPlane {
                    width: stage.width; height: stage.height
                    source: (overlay.active && !overlay.liveReveal && overlay.mode === "subject-scan") ? overlay.newUrl : ""
                    placement: stage.newRect
                }
            }

            // Luminous vertical energy frontier + soft feathered trail
            Item {
                x: scanStage.wipeX - 72
                y: 0; width: 76; height: stage.height
                opacity: overlay.smoothstep(0.34, 0.41, stage.p) * (1.0 - overlay.smoothstep(0.82, 0.90, stage.p))

                Rectangle {
                    anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
                    width: 72
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0.0; color: "transparent" }
                        GradientStop { position: 0.78; color: Qt.alpha(overlay.accentColor, 0.22) }
                        GradientStop { position: 1.0; color: Qt.alpha(overlay.accentColor, 0.65) }
                    }
                }
                Rectangle {
                    anchors.right: parent.right; anchors.top: parent.top; anchors.bottom: parent.bottom
                    width: 3
                    color: "#FFFFFF"
                }
            }

            // Laser-materialized high-res RMBG-1.4 subject cutout floating IN FRONT of the incoming background!
            Item {
                anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
                height: stage.p < 0.48 ? Math.max(0, Math.min(stage.height, scanStage.scanWorldY + 6)) : stage.height
                clip: stage.p < 0.48
                visible: stage.hasCutout && scanStage.subAlpha > 0.005

                MultiEffect {
                    width: stage.width; height: stage.height
                    source: overlay.liveReveal ? cutoutLiveTex : cutoutGpuWrap
                    autoPaddingEnabled: false
                    opacity: scanStage.subAlpha
                    shadowEnabled: true
                    shadowColor: Qt.alpha(overlay.accentColor, 0.76 * scanStage.subLiftEnv)
                    shadowBlur: 0.42
                    shadowScale: 1.008
                    shadowVerticalOffset: 8 * scanStage.subLiftEnv
                    scale: 1.0 + scanStage.subLiftEnv * 0.052
                    transformOrigin: Item.Center
                    transform: Translate { y: -scanStage.subLiftEnv * 10 }
                }
            }

            // Animated target-lock HUD reticle converging tightly onto the true RMBG-1.4 subject bounds
            Item {
                id: hudBox
                visible: scanStage.strongSub
                x: stage.bx - scanStage.padExpand
                y: stage.by - scanStage.padExpand
                width: stage.bw + scanStage.padExpand * 2
                height: stage.bh + scanStage.padExpand * 2
                opacity: overlay.smoothstep(0.03, 0.14, stage.p) * (1.0 - overlay.smoothstep(0.66, 0.82, stage.p))

                readonly property real cornerLen: Math.max(20, Math.min(38, Math.min(width, height) * 0.13))
                readonly property real localScanY: Math.max(0, Math.min(height, scanStage.scanWorldY - y))

                Rectangle {
                    anchors.fill: parent
                    color: Qt.alpha(overlay.accentColor, 0.04)
                    border.width: 1
                    border.color: Qt.alpha(overlay.accentColor, 0.28)
                }

                // Glowing corner brackets
                Rectangle { x: -1; y: -1; width: hudBox.cornerLen; height: 3; color: overlay.accentColor }
                Rectangle { x: -1; y: -1; width: 3; height: hudBox.cornerLen; color: overlay.accentColor }
                Rectangle { x: parent.width - hudBox.cornerLen + 1; y: -1; width: hudBox.cornerLen; height: 3; color: overlay.accentColor }
                Rectangle { x: parent.width - 2; y: -1; width: 3; height: hudBox.cornerLen; color: overlay.accentColor }
                Rectangle { x: -1; y: parent.height - 2; width: hudBox.cornerLen; height: 3; color: overlay.accentColor }
                Rectangle { x: -1; y: parent.height - hudBox.cornerLen + 1; width: 3; height: hudBox.cornerLen; color: overlay.accentColor }
                Rectangle { x: parent.width - hudBox.cornerLen + 1; y: parent.height - 2; width: hudBox.cornerLen; height: 3; color: overlay.accentColor }
                Rectangle { x: parent.width - 2; y: parent.height - hudBox.cornerLen + 1; width: 3; height: hudBox.cornerLen; color: overlay.accentColor }

                // Subtle focal crosshair locked onto subject center-of-mass / face
                Item {
                    x: (stage.bcx - hudBox.x) - 12
                    y: (stage.bcy - hudBox.y) - 12
                    width: 24; height: 24
                    opacity: 0.72 * scanStage.lockIn
                    Rectangle { x: 0; y: 11; width: 8; height: 2; color: overlay.accentColor }
                    Rectangle { x: 16; y: 11; width: 8; height: 2; color: overlay.accentColor }
                    Rectangle { x: 11; y: 0; width: 2; height: 8; color: overlay.accentColor }
                    Rectangle { x: 11; y: 16; width: 2; height: 8; color: overlay.accentColor }
                }

                // Dual-layer holographic scan beam sweeping down the subject
                Rectangle {
                    x: 2; y: Math.max(0, hudBox.localScanY - 36)
                    width: parent.width - 4; height: 38
                    visible: stage.p >= 0.04 && stage.p <= 0.50
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: "transparent" }
                        GradientStop { position: 0.72; color: Qt.alpha(overlay.accentColor, 0.24) }
                        GradientStop { position: 0.94; color: Qt.alpha(overlay.accentColor, 0.85) }
                        GradientStop { position: 1.0; color: "#FFFFFF" }
                    }
                }

                // Crisp telemetry pill with live subject lock confidence
                Rectangle {
                    x: 0; y: -32; height: 25
                    width: Math.min(Math.max(parent.width, 260), hudTelemetry.implicitWidth + 22)
                    radius: 5
                    color: Qt.alpha("#090C12", 0.88)
                    border.width: 1; border.color: Qt.alpha(overlay.accentColor, 0.62)

                    Text {
                        id: hudTelemetry
                        anchors.centerIn: parent
                        text: {
                            const name = (overlay.titleText || "WALLPAPER").toUpperCase()
                            const lockPct = Math.round(Math.max(0, Math.min(1, overlay.subjectScore)) * 100)
                            const lockTag = lockPct >= 30 ? `SUBJECT ${lockPct}%` : (overlay.metaText || "SCAN")
                            return `${lockTag}  ·  ${name.slice(0, 28)}`
                        }
                        color: overlay.accentColor
                        font.family: "Consolas"; font.pixelSize: 11; font.weight: 700
                    }
                }
            }
        }

        // ── 2) PHOTO CUTOUT / STUDIO DIE-CUT STICKER POP (photo-cutout) ─────
        Item {
            id: cutoutStage
            anchors.fill: parent
            visible: stage.showBody && !overlay.awaitingLiveCommit && overlay.mode === "photo-cutout"

            readonly property real dofEnv: overlay.smoothstep(0.0, 0.16, stage.p) * (1.0 - overlay.smoothstep(0.62, 0.88, stage.p))
            readonly property real bgOpen: overlay.easeOutCubic(overlay.clamp01((stage.p - 0.32) / 0.56))
            readonly property real cardIn: overlay.easeOutBack(overlay.clamp01((stage.p - 0.02) / 0.24))
            readonly property real cardFade: 1.0 - overlay.smoothstep(0.50, 0.76, stage.p)
            readonly property real subIn: overlay.easeOutBack(overlay.clamp01((stage.p - 0.04) / 0.28))
            readonly property real subSettle: overlay.smoothstep(0.74, 0.95, stage.p)
            readonly property real subAlpha: overlay.smoothstep(0.03, 0.12, stage.p) * (1.0 - overlay.smoothstep(0.82, 0.96, stage.p))
            readonly property real subScale: (0.94 + 0.105 * subIn) * (1.0 - subSettle) + 1.0 * subSettle
            readonly property real subLiftY: ((1.0 - subIn) * 46 - 10 * overlay.smoothstep(0.14, 0.40, stage.p)) * (1.0 - subSettle)
            readonly property real subTilt: (-1.4 * Math.sin(overlay.clamp01(stage.p / 0.80) * Math.PI)) * (1.0 - subSettle)
            readonly property real maxApertureR: Math.hypot(
                Math.max(stage.bcx, stage.width - stage.bcx),
                Math.max(stage.bcy, stage.height - stage.bcy)
            ) * 1.06

            // Live-reveal circular aperture punching straight through old backdrop onto 100% live WE desktop (GPU ShaderEffect!)
            ShaderEffect {
                anchors.fill: parent
                visible: overlay.liveReveal && overlay.active && cutoutStage.visible && stage.p < 0.996
                property variant oldTex: (visible && String(overlay.oldUrl) !== "") ? oldLiveTex : blankTex
                property variant newTex: blankTex
                property variant cutoutTex: blankTex
                property variant sketchTex: blankTex
                property real uProgress: stage.p
                property real uMode: 5
                property real uLiveReveal: 1.0
                property real uHasOld: String(overlay.oldUrl) !== "" ? 1.0 : 0.0
                property real uHasCutout: 0.0
                property real uHasSketch: 0.0
                property vector2d uResolution: stage.stageRes
                property vector4d uBbox: stage.normBbox
                property vector2d uFocal: stage.normFocal
                property color uAccent: overlay.accentColor
                property color uPaperColor: overlay.paperColor
                property color uInkColor: overlay.inkColor
                fragmentShader: Qt.resolvedUrl("shaders/subject_studio.frag.qsb")
            }

            // Depth-of-field receding old backdrop (static mode)
            MultiEffect {
                anchors.fill: parent
                visible: !overlay.liveReveal && String(overlay.oldUrl) !== "" && cutoutStage.dofEnv > 0.01
                source: oldGpuWrap
                autoPaddingEnabled: false
                blurEnabled: true
                blurMax: 24
                blur: cutoutStage.dofEnv * 0.52
                brightness: -cutoutStage.dofEnv * 0.20
                scale: 1.0 - cutoutStage.dofEnv * 0.042
                transformOrigin: Item.Center
            }

            // Subject-centered circular aperture blooming the new world (static mode)
            Shape {
                id: cutoutAperture
                anchors.fill: parent
                readonly property real rad: cutoutStage.maxApertureR * cutoutStage.bgOpen
                visible: !overlay.liveReveal && newGpuWrap.status === Image.Ready && rad > 2.0
                preferredRendererType: Shape.CurveRenderer

                ShapePath {
                    strokeColor: Qt.alpha("#FFFFFF", 0.55 * (1.0 - cutoutStage.bgOpen))
                    strokeWidth: 3.0
                    fillItem: stage.newShapeNeedsComposite ? newStageFillTex : newGpuWrap.imageItem
                    fillTransform: stage.newShapeNeedsComposite ? Qt.matrix4x4() : overlay.rectMatrix(newGpuWrap.implicitImageWidth, newGpuWrap.implicitImageHeight, stage.newRect)
                    PathAngleArc {
                        centerX: stage.bcx; centerY: stage.bcy
                        radiusX: Math.max(1, cutoutAperture.rad)
                        radiusY: Math.max(1, cutoutAperture.rad)
                        startAngle: 0; sweepAngle: 360
                    }
                }
            }

            // Stylized tilted editorial frosted accent backing card behind the cutout
            Rectangle {
                visible: stage.hasCutout && overlay.subjectScore >= 0.22
                x: stage.bx - 24; y: stage.by + 16
                width: stage.bw + 48; height: stage.bh - 8
                radius: 24
                gradient: Gradient {
                    GradientStop { position: 0.0; color: Qt.lighter(overlay.accentColor, 1.15) }
                    GradientStop { position: 1.0; color: Qt.darker(overlay.accentColor, 1.18) }
                }
                opacity: overlay.smoothstep(0.03, 0.15, stage.p) * cutoutStage.cardFade * 0.88
                scale: 0.74 + 0.26 * cutoutStage.cardIn
                rotation: -2.4 * (1.0 - cutoutStage.bgOpen)
                transformOrigin: Item.Center
                border.width: 2; border.color: Qt.alpha("#FFFFFF", 0.55)
            }

            // Elevated 3D die-cut sticker subject: soft drop shadow + crisp white die-cut rim + 1600px RMBG-1.4 cutout!
            Item {
                anchors.fill: parent
                visible: stage.hasCutout && cutoutStage.subAlpha > 0.005
                opacity: cutoutStage.subAlpha
                scale: cutoutStage.subScale
                rotation: cutoutStage.subTilt
                transformOrigin: Item.Center
                transform: Translate { y: cutoutStage.subLiftY }

                // Layer 1: Studio ambient drop shadow matching exact silhouette
                MultiEffect {
                    anchors.fill: parent
                    source: overlay.liveReveal ? cutoutLiveTex : cutoutGpuWrap
                    autoPaddingEnabled: false
                    shadowEnabled: true
                    shadowColor: Qt.rgba(0, 0, 0, 0.68 * (1.0 - cutoutStage.subSettle))
                    shadowBlur: 0.52
                    shadowVerticalOffset: 18 * (1.0 - cutoutStage.subSettle)
                    shadowHorizontalOffset: 4 * (1.0 - cutoutStage.subSettle)
                }

                // Layer 2: Crisp Apple-style die-cut luminous sticker rim around every hair & finger!
                MultiEffect {
                    anchors.fill: parent
                    source: overlay.liveReveal ? cutoutLiveTex : cutoutGpuWrap
                    autoPaddingEnabled: false
                    shadowEnabled: true
                    shadowColor: Qt.rgba(1, 1, 1, 0.92 * (1.0 - cutoutStage.subSettle))
                    shadowBlur: 0.10
                    shadowScale: 1.0 + 0.010 * (1.0 - cutoutStage.subSettle)
                    shadowVerticalOffset: 0
                    shadowHorizontalOffset: 0
                }
            }
        }

        // ── 3) DRAWING / INK SKETCH & NEON EDGE TRANSITION (SUBJECT-FIRST COLOR IGNITION!) ──
        //    Zero screen-edge border artifact! Subject blooms into vivid color FIRST over the ink sketch!
        Item {
            id: drawStage
            anchors.fill: parent
            visible: stage.showBody && !overlay.awaitingLiveCommit && (overlay.mode === "drawing" || overlay.mode === "edge-transition")

            readonly property bool isEdgeMode: overlay.mode === "edge-transition"
            readonly property real diagMax: stage.width + stage.height * 0.85
            readonly property real sketchWave: overlay.easeOutCubic(overlay.clamp01(stage.p / 0.50)) * diagMax
            readonly property real colorStart: stage.hasSketch ? 0.38 : 0.0
            readonly property real colorWave: overlay.easeOutCubic(overlay.clamp01((stage.p - colorStart) / Math.max(0.38, 0.92 - colorStart))) * diagMax
            readonly property real subBloom: overlay.smoothstep(0.24, 0.56, stage.p) * (1.0 - overlay.smoothstep(0.84, 0.96, stage.p))
            readonly property real subPulse: Math.sin(overlay.clamp01((stage.p - 0.24) / 0.68) * Math.PI)

            // Live-reveal: GPU ShaderEffect draws old wallpaper + diagonal pencil/neon sketch ribbon + hairlines!
            ShaderEffect {
                anchors.fill: parent
                visible: overlay.liveReveal && overlay.active && drawStage.visible && stage.p < 0.996
                property variant oldTex: (visible && String(overlay.oldUrl) !== "") ? oldLiveTex : blankTex
                property variant newTex: blankTex
                property variant cutoutTex: blankTex
                property variant sketchTex: (visible && stage.hasSketch) ? sketchLiveTex : blankTex
                property real uProgress: stage.p
                property real uMode: drawStage.isEdgeMode ? 7 : 6
                property real uLiveReveal: 1.0
                property real uHasOld: String(overlay.oldUrl) !== "" ? 1.0 : 0.0
                property real uHasCutout: 0.0
                property real uHasSketch: stage.hasSketch ? 1.0 : 0.0
                property vector2d uResolution: stage.stageRes
                property vector4d uBbox: stage.normBbox
                property vector2d uFocal: stage.normFocal
                property color uAccent: overlay.accentColor
                property color uPaperColor: overlay.paperColor
                property color uInkColor: overlay.inkColor
                fragmentShader: Qt.resolvedUrl("shaders/subject_studio.frag.qsb")
            }

            // Sketch pass (static mode)
            Item {
                id: sketchLayer
                anchors.fill: parent
                visible: !overlay.liveReveal && stage.hasSketch && sketchGpuWrap.status === Image.Ready && stage.p > 0.01

                Shape {
                    id: sketchPoly
                    anchors.fill: parent
                    visible: !drawStage.isEdgeMode
                    preferredRendererType: Shape.CurveRenderer
                    ShapePath {
                        strokeColor: "transparent"; strokeWidth: 0
                        fillItem: stage.newShapeNeedsComposite ? sketchStageFillTex : sketchGpuWrap.imageItem
                        fillTransform: stage.newShapeNeedsComposite ? Qt.matrix4x4() : overlay.rectMatrix(sketchGpuWrap.implicitImageWidth, sketchGpuWrap.implicitImageHeight, stage.newRect)
                        startX: 0; startY: 0
                        PathLine { x: drawStage.sketchWave; y: 0 }
                        PathLine { x: drawStage.sketchWave - stage.height * 0.62; y: stage.height }
                        PathLine { x: 0; y: stage.height }
                        PathLine { x: 0; y: 0 }
                    }
                }

                // Neon contour wireframe pass for static edge-transition
                MultiEffect {
                    anchors.fill: parent
                    visible: drawStage.isEdgeMode
                    source: edgePolySrc
                    brightness: -0.35
                    contrast: 0.72
                    colorization: 0.78
                    colorizationColor: overlay.accentColor
                }
            }

            // Full-color diagonal reveal (static mode only; liveReveal exposes 100% live WE directly!)
            Shape {
                anchors.fill: parent
                visible: !overlay.liveReveal && newGpuWrap.status === Image.Ready && stage.p >= drawStage.colorStart
                preferredRendererType: Shape.CurveRenderer
                ShapePath {
                    strokeColor: "transparent"; strokeWidth: 0
                    fillItem: stage.newShapeNeedsComposite ? newStageFillTex : newGpuWrap.imageItem
                    fillTransform: stage.newShapeNeedsComposite ? Qt.matrix4x4() : overlay.rectMatrix(newGpuWrap.implicitImageWidth, newGpuWrap.implicitImageHeight, stage.newRect)
                    startX: 0; startY: 0
                    PathLine { x: drawStage.colorWave; y: 0 }
                    PathLine { x: drawStage.colorWave - stage.height * 0.62; y: stage.height }
                    PathLine { x: 0; y: stage.height }
                    PathLine { x: 0; y: 0 }
                }
            }

            // Subject-First Color Ignition: the RMBG-1.4 subject blooms into full vivid color OVER the ink/neon sketch!
            MultiEffect {
                anchors.fill: parent
                visible: stage.hasCutout && overlay.subjectScore >= 0.24 && drawStage.subBloom > 0.005
                source: overlay.liveReveal ? cutoutLiveTex : cutoutGpuWrap
                autoPaddingEnabled: false
                opacity: drawStage.subBloom
                shadowEnabled: true
                shadowColor: drawStage.isEdgeMode
                    ? Qt.alpha(overlay.accentColor, 0.85 * drawStage.subPulse)
                    : Qt.rgba(0, 0, 0, 0.34 * drawStage.subPulse)
                shadowBlur: drawStage.isEdgeMode ? 0.50 : 0.65
                shadowScale: drawStage.isEdgeMode ? 1.008 : 1.0
                shadowVerticalOffset: drawStage.isEdgeMode ? 0 : (10 * drawStage.subPulse)
                scale: 1.0 + 0.022 * drawStage.subPulse
                transformOrigin: Item.Center
            }

            // Moving diagonal frontier hairline ONLY (static mode; liveReveal hairlines render in subject_studio.frag!)
            Shape {
                anchors.fill: parent
                visible: !overlay.liveReveal && stage.p > 0.01 && stage.p < 0.94
                preferredRendererType: Shape.CurveRenderer
                ShapePath {
                    fillColor: "transparent"
                    strokeColor: drawStage.isEdgeMode ? overlay.accentColor : Qt.alpha("#181A22", 0.52)
                    strokeWidth: 3
                    startX: drawStage.sketchWave; startY: 0
                    PathLine { x: drawStage.sketchWave - stage.height * 0.62; y: stage.height }
                }
                ShapePath {
                    fillColor: "transparent"
                    strokeColor: Qt.alpha(drawStage.isEdgeMode ? overlay.accentColor : "#FFFFFF", 0.88 * (1.0 - overlay.smoothstep(0.84, 0.94, stage.p)))
                    strokeWidth: 3.5
                    startX: drawStage.colorWave; startY: 0
                    PathLine { x: drawStage.colorWave - stage.height * 0.62; y: stage.height }
                }
            }
        }

        // ── 4) SLAT TURN (GPU ShaderEffectSource — Venetian blinds open onto 100% live WE in liveReveal!) ─
        Item {
            anchors.fill: parent
            visible: stage.showBody && !overlay.awaitingLiveCommit && overlay.mode === "slat-turn" && (overlay.liveReveal || stage.p >= 0.005)

            Repeater {
                model: (overlay.active && !overlay.awaitingLiveCommit && overlay.mode === "slat-turn") ? 12 : 0

                delegate: Item {
                    id: slat
                    required property int index

                    readonly property real slatW: stage.width / 12.0
                    readonly property real localP: overlay.clamp01((stage.p - index * 0.042) / 0.48)
                    readonly property real eased: overlay.smoothstep(0, 1, localP)
                    readonly property bool flipped: eased >= 0.5
                    // Static: 0° -> +90° (old) then -90° -> 0° (new). LiveReveal: Venetian blinds swing 0° -> 90° and vanish!
                    readonly property real angleDeg: overlay.liveReveal
                        ? (eased * 90.0)
                        : (flipped ? ((eased - 1.0) * 180.0) : (eased * 180.0))

                    readonly property int slatX: Math.floor(index * slatW)
                    readonly property int slatEnd: index === 11
                        ? Math.ceil(stage.width)
                        : Math.min(Math.ceil(stage.width), Math.floor((index + 1) * slatW) + 1)

                    x: slatX; y: 0
                    width: Math.max(1, slatEnd - slatX); height: stage.height
                    visible: !overlay.liveReveal || eased < 0.992

                    transform: Rotation {
                        origin.x: slat.width * 0.5; origin.y: slat.height * 0.5
                        axis { x: 0; y: 1; z: 0 }
                        angle: slat.angleDeg
                    }

                    ShaderEffectSource {
                        anchors.fill: parent
                        sourceItem: overlay.liveReveal ? oldGpuWrap : (slat.flipped ? newGpuWrap : oldGpuWrap)
                        sourceRect: Qt.rect(slat.x, 0, Math.min(slat.width, Math.max(1, stage.width - slat.x)), stage.height)
                        live: true
                        hideSource: false
                    }

                    Rectangle {
                        anchors.fill: parent
                        color: "#000000"
                        opacity: overlay.liveReveal ? (slat.eased * 0.48) : (Math.sin(slat.eased * Math.PI) * 0.44)
                    }
                }
            }
        }

        // ── 6) DIRECTIONAL & DIRECTIONAL SCALED ─────────────────────────────
        Item {
            anchors.fill: parent
            visible: stage.showBody && !overlay.awaitingLiveCommit && (overlay.mode === "directional" || overlay.mode === "directional-scaled")

            readonly property real ep: overlay.easeOutCubic(stage.p)
            readonly property bool scaled: overlay.mode === "directional-scaled"

            WallpaperPlane {
                id: dirOldImg
                width: stage.width; height: stage.height
                x: -stage.width * parent.ep
                scale: parent.scaled ? (1.0 - 0.10 * parent.ep) : 1.0
                source: (overlay.active && !overlay.awaitingLiveCommit && (overlay.mode === "directional" || overlay.mode === "directional-scaled")) ? overlay.oldUrl : ""
                placement: stage.oldRect
                cacheImage: !String(overlay.oldUrl).includes("transition_old_")
            }
            WallpaperPlane {
                visible: !overlay.liveReveal
                width: stage.width; height: stage.height
                x: stage.width * (1.0 - parent.ep)
                scale: parent.scaled ? (0.90 + 0.10 * parent.ep) : 1.0
                source: (overlay.active && !overlay.liveReveal && !overlay.awaitingLiveCommit && (overlay.mode === "directional" || overlay.mode === "directional-scaled")) ? overlay.newUrl : ""
                placement: stage.newRect
            }
        }

        // ── 7) BOUNCE (static: new drops in; liveReveal: old lifts/bounces off revealing 100% live WE!) ─
        WallpaperPlane {
            x: 0
            y: overlay.liveReveal
                ? (stage.height * overlay.easeOutBounce(stage.p))
                : (-stage.height * (1.0 - overlay.easeOutBounce(stage.p)))
            width: stage.width
            height: stage.height
            visible: stage.showBody && !overlay.awaitingLiveCommit && overlay.mode === "bounce"
            source: (overlay.active && !overlay.awaitingLiveCommit && overlay.mode === "bounce")
                ? (overlay.liveReveal ? overlay.oldUrl : overlay.newUrl)
                : ""
            placement: overlay.liveReveal ? stage.oldRect : stage.newRect
            cacheImage: overlay.liveReveal ? !String(overlay.oldUrl).includes("transition_old_") : true
        }

        // ── 8) CROSSFADE / FADECOLOR / ZOOM / ZOOM-BLUR-PULL / CHROMATIC-BLOOM / OVEREXPOSURE / SOFT-WARP-FADE ─
        Item {
            id: simpleStage
            anchors.fill: parent
            readonly property bool isSimpleMode: overlay.mode === "crossfade"
                || overlay.mode === "fadecolor"
                || overlay.mode === "zoom"
                || overlay.mode === "zoom-blur-pull"
                || overlay.mode === "chromatic-bloom"
                || overlay.mode === "overexposure"
                || overlay.mode === "soft-warp-fade"
            visible: stage.showBody && !overlay.awaitingLiveCommit && isSimpleMode

            readonly property real ep: overlay.smoothstep(0.0, 1.0, stage.p)
            readonly property real bell: Math.sin(stage.p * Math.PI)

            // Base crisp layer (static: fades new in; liveReveal: fades old out to alpha=0 revealing 100% live WE!)
            WallpaperPlane {
                anchors.fill: parent
                visible: overlay.mode === "crossfade" || overlay.mode === "fadecolor"
                    || overlay.mode === "zoom" || overlay.mode === "chromatic-bloom"
                source: (overlay.active && !overlay.awaitingLiveCommit && simpleStage.isSimpleMode)
                    ? (overlay.liveReveal ? overlay.oldUrl : overlay.newUrl)
                    : ""
                placement: overlay.liveReveal ? stage.oldRect : stage.newRect
                cacheImage: overlay.liveReveal ? !String(overlay.oldUrl).includes("transition_old_") : true
                opacity: overlay.liveReveal
                    ? (overlay.mode === "fadecolor" ? (1.0 - overlay.smoothstep(0.15, 0.55, stage.p)) : (1.0 - simpleStage.ep))
                    : (overlay.mode === "fadecolor" ? overlay.smoothstep(0.45, 0.85, stage.p) : simpleStage.ep)
                scale: overlay.liveReveal
                    ? (overlay.mode === "zoom" ? (1.0 + 0.24 * overlay.easeOutCubic(stage.p)) : (1.0 + 0.03 * simpleStage.ep))
                    : (overlay.mode === "zoom" ? (1.24 - 0.24 * overlay.easeOutCubic(stage.p)) : (1.03 - 0.03 * simpleStage.ep))
            }

            // Real GPU blur + scale pull for zoom-blur-pull, soft-warp-fade & overexposure!
            MultiEffect {
                anchors.fill: parent
                visible: overlay.mode === "zoom-blur-pull" || overlay.mode === "soft-warp-fade" || overlay.mode === "overexposure"
                source: overlay.liveReveal ? oldLiveTex : newGpuWrap
                blurEnabled: overlay.mode === "zoom-blur-pull" || overlay.mode === "soft-warp-fade"
                blurMax: 48
                blur: overlay.mode === "zoom-blur-pull" ? (simpleStage.bell * 0.85) : (simpleStage.bell * 0.58)
                brightness: overlay.mode === "overexposure" ? (Math.pow(simpleStage.bell, 1.3) * 0.72)
                    : (overlay.mode === "soft-warp-fade" ? (simpleStage.bell * 0.16) : 0.0)
                opacity: overlay.liveReveal
                    ? (overlay.mode === "overexposure" ? (1.0 - overlay.smoothstep(0.28, 0.64, stage.p)) : (1.0 - simpleStage.ep))
                    : (overlay.mode === "overexposure" ? overlay.smoothstep(0.36, 0.72, stage.p) : simpleStage.ep)
                scale: overlay.liveReveal
                    ? (overlay.mode === "zoom-blur-pull" ? (1.0 + 0.34 * overlay.easeOutCubic(stage.p))
                        : overlay.mode === "soft-warp-fade" ? (1.0 + 0.08 * overlay.easeOutCubic(stage.p))
                        : 1.0)
                    : (overlay.mode === "zoom-blur-pull" ? (1.38 - 0.38 * overlay.easeOutCubic(stage.p))
                        : overlay.mode === "soft-warp-fade" ? (1.08 - 0.08 * overlay.easeOutCubic(stage.p))
                        : 1.0)
            }

            // Real Cyan & Magenta RGB channel separation for chromatic-bloom (Translate, zero anchor conflict!)
            MultiEffect {
                anchors.fill: parent
                visible: overlay.mode === "chromatic-bloom"
                source: overlay.liveReveal ? oldLiveTex : newGpuWrap
                colorization: 0.75
                colorizationColor: "#00E5FF"
                scale: 1.05
                opacity: simpleStage.bell * 0.42
                transform: Translate { x: simpleStage.bell * 30 }
            }
            MultiEffect {
                anchors.fill: parent
                visible: overlay.mode === "chromatic-bloom"
                source: overlay.liveReveal ? oldLiveTex : newGpuWrap
                colorization: 0.75
                colorizationColor: "#FF2A85"
                scale: 1.05
                opacity: simpleStage.bell * 0.42
                transform: Translate { x: -simpleStage.bell * 30 }
            }

            Rectangle {
                anchors.fill: parent
                visible: overlay.mode === "fadecolor" || overlay.mode === "overexposure" || overlay.mode === "chromatic-bloom"
                color: overlay.mode === "fadecolor" ? overlay.accentColor : "#FFFFFF"
                opacity: overlay.mode === "fadecolor" ? simpleStage.bell * 0.88
                    : overlay.mode === "overexposure" ? Math.pow(simpleStage.bell, 1.4) * 0.88
                    : simpleStage.bell * 0.24
            }
        }

        // ── 9) QT 6 GPU SHADEREFFECT PIPELINE (.qsb HLSL50/GLSL — ZERO CPU CANVAS!) ─
        // 9a) All 36 FX / Glitch / Warp / Organic / Geometric / Rain Window / Cloudburst / Iris / Heart modes
        ShaderEffect {
            id: fxShaderStage
            z: 2
            anchors.fill: parent
            visible: stage.showBody && !overlay.awaitingLiveCommit && overlay.active && overlay.isFxShaderMode
            property variant oldTex: (visible && String(overlay.oldUrl) !== "") ? oldLiveTex : blankTex
            property variant newTex: (visible && !overlay.liveReveal) ? newGpuTex : blankTex
            property real uProgress: stage.p
            property real uMode: overlay.fxShaderModeId
            property real uLiveReveal: overlay.liveReveal ? 1.0 : 0.0
            property real uHasOld: String(overlay.oldUrl) !== "" ? 1.0 : 0.0
            property vector2d uResolution: stage.stageRes
            property vector2d uFocal: stage.normFocal
            property color uAccent: overlay.accentColor
            fragmentShader: Qt.resolvedUrl("shaders/fx_transitions.frag.qsb")
        }

        // 9b) All 9 Multi-Octave Full-Res GPU Sand Particle Swarms
        ShaderEffect {
            id: sandShaderStage
            z: 2
            anchors.fill: parent
            visible: stage.showBody && !overlay.awaitingLiveCommit && overlay.active && overlay.isSandMode
            property variant oldTex: (visible && String(overlay.oldUrl) !== "") ? oldLiveTex : blankTex
            property variant newTex: (visible && !overlay.liveReveal) ? newGpuTex : blankTex
            property real uProgress: stage.p
            property real uMode: overlay.sandShaderModeId
            property real uLiveReveal: overlay.liveReveal ? 1.0 : 0.0
            property real uHasOld: String(overlay.oldUrl) !== "" ? 1.0 : 0.0
            property vector2d uResolution: stage.stageRes
            property color uAccent: overlay.accentColor
            fragmentShader: Qt.resolvedUrl("shaders/sand_particles.frag.qsb")
        }

        // 9c) 5 New v1.0.1 Cutout/Sketch Studio Transitions: Pop Out, Punch In, Tape, Colouring Book, Cel Layers
        ShaderEffect {
            id: studioShaderStage
            z: 2
            anchors.fill: parent
            visible: stage.showBody && !overlay.awaitingLiveCommit && overlay.active && overlay.isSubjectStudioMode
            property variant oldTex: (visible && String(overlay.oldUrl) !== "") ? oldLiveTex : blankTex
            property variant newTex: (visible && !overlay.liveReveal) ? newGpuTex : blankTex
            property variant cutoutTex: (visible && stage.hasCutout) ? cutoutLiveTex : blankTex
            property variant sketchTex: (visible && stage.hasSketch) ? sketchLiveTex : blankTex
            property real uProgress: stage.p
            property real uMode: overlay.studioShaderModeId
            property real uLiveReveal: overlay.liveReveal ? 1.0 : 0.0
            property real uHasOld: String(overlay.oldUrl) !== "" ? 1.0 : 0.0
            property real uHasCutout: stage.hasCutout ? 1.0 : 0.0
            property real uHasSketch: stage.hasSketch ? 1.0 : 0.0
            property vector2d uResolution: stage.stageRes
            property vector4d uBbox: stage.normBbox
            property vector2d uFocal: stage.normFocal
            property color uAccent: overlay.accentColor
            property color uPaperColor: overlay.paperColor
            property color uInkColor: overlay.inkColor
            fragmentShader: Qt.resolvedUrl("shaders/subject_studio.frag.qsb")
        }

        // ── ROCK-SOLID FINAL HOLD IMAGE (static mode only; liveReveal is already 100% alpha=0 at p=1.0!) ─
        WallpaperPlane {
            id: finalHoldImg
            z: overlay.inFinalHold ? 50 : -25
            anchors.fill: parent
            visible: overlay.active && !overlay.liveReveal && !overlay.awaitingLiveCommit
            source: (overlay.active && !overlay.liveReveal && !overlay.awaitingLiveCommit) ? overlay.newUrl : ""
            placement: stage.newRect
        }

        // Opaque frozen frame bridging interrupted back-to-back switches so the desktop never blinks underneath
        WallpaperPlane {
            id: handoffCover
            z: 60
            anchors.fill: parent
            visible: overlay.active && overlay.handoffActive && String(overlay.handoffHoldUrl) !== ""
            source: overlay.handoffActive ? overlay.handoffHoldUrl : ""
            placement: overlay.handoffHoldRect
            cacheImage: !String(overlay.handoffHoldUrl).includes("transition_old_")
        }
    }
}
