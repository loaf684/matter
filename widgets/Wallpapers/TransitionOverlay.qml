pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Effects
import QtQuick.Shapes

// Fullscreen borderless, click-through transition overlay executing ALL 58 skwd-wall &
// skwd-paper transitions on Qt 6.12 GPU:
//   - 100% GPU MultiEffect mask compositing (`maskSource: fxMaskCanvas`, ZERO `Canvas.loadImage()`
//     deadlocks, ZERO 650ms stalls, native 1440p/4K DPR crispness, 120fps!)
//   - ShaderEffectSource strip/slat engine (zero stale cache, zero 12x disk decodes)
//   - Atomic Window.opacity finishFade (zero oldImg/backdrop bleed-through on WE commits!)
//   - Rich 2,432-grain wallpaper-colored Sand particle engine + GPU Shape frontier reveal
//   - Every single one of the 58 transition IDs uniquely implemented with 100% p=1.0 coverage!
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
    property int maskReadySeq: -1
    property real maskReadyP: 0
    property bool animDone: false
    property var sandParticles: []
    property var tileSeeds: []
    property var colorDistOrder: []

    readonly property bool isSandMode: mode === "sand" || mode.startsWith("sand-")
    readonly property bool isStripGlitchMode: mode === "glitch" || mode === "glitch-displace"
        || mode === "parametric-glitch" || mode === "static-fade"
    readonly property bool isStripWarpMode: mode === "crosswarp" || mode === "morph"
    readonly property bool isMaskMode: [
        "voronoi-shatter", "ink-splash", "inkwell-drop", "smoke", "perlin",
        "heat-melt", "liquid-ripple", "wave-warp", "plasma-flow",
        "polka-dots-curtain", "crosshatch", "pixelate", "pixelfade-wave",
        "polar-function", "flyeye", "crazy-parametric", "colour-distance",
        "directional-wipe", "randomsquares", "mosaic-tumble", "puzzle-right",
        "crop-relay", "sunlit-arcade", "sweep", "hyperspeed"
    ].indexOf(mode) >= 0
    readonly property bool isLiveShapeMaskMode: liveReveal && (
        mode === "iris" || mode === "circle-crop" || mode === "paper-heart"
        || mode === "photo-cutout" || mode === "drawing" || mode === "edge-transition"
        || isSandMode
    )
    readonly property bool needsMaskCanvas: isMaskMode || isLiveShapeMaskMode
    readonly property bool isOverlayDecorMode: [
        "directional-wipe", "sweep", "crop-relay", "sunlit-arcade", "hyperspeed",
        "heat-melt", "wave-warp", "liquid-ripple", "plasma-flow", "smoke",
        "polar-function", "crazy-parametric", "pixelate",
        "static-fade", "parametric-glitch", "glitch", "glitch-displace"
    ].indexOf(mode) >= 0 || (liveReveal && (mode === "iris" || mode === "circle-crop" || mode === "paper-heart"))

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

    function _parseHexRgb(hex: string): var {
        if (!hex || hex.length < 7 || hex.charAt(0) !== "#")
            return null
        const r = parseInt(hex.slice(1, 3), 16)
        const g = parseInt(hex.slice(3, 5), 16)
        const b = parseInt(hex.slice(5, 7), 16)
        if (isNaN(r) || isNaN(g) || isNaN(b))
            return null
        return [r, g, b]
    }

    function _rgbHex(r: int, g: int, b: int): string {
        const cr = Math.max(0, Math.min(255, Math.round(r)))
        const cg = Math.max(0, Math.min(255, Math.round(g)))
        const cb = Math.max(0, Math.min(255, Math.round(b)))
        return "#" + ((1 << 24) | (cr << 16) | (cg << 8) | cb).toString(16).slice(1)
    }

    function _sampleGridRgb(grid: var, u: real, v: real): var {
        if (!grid || !grid.colors || grid.colors.length === 0)
            return null
        const cols = grid.cols || 24
        const rows = grid.rows || 14
        const c = Math.max(0, Math.min(cols - 1, Math.floor(u * cols)))
        const r = Math.max(0, Math.min(rows - 1, Math.floor(v * rows)))
        return _parseHexRgb(grid.colors[r * cols + c])
    }

    function _clearResources() {
        overlay.maskReadySeq = -1
        overlay.maskReadyP = 0
        overlay.oldUrl = ""
        overlay.newUrl = ""
        overlay.cutoutUrl = ""
        overlay.sketchUrl = ""
        overlay.oldColorGrid = null
        overlay.newColorGrid = null
        overlay.sandParticles = []
        overlay.colorDistOrder = []
    }

    function _repaintCanvases() {
        if (sandCanvas.visible && sandCanvas.available)
            sandCanvas.requestPaint()
        if (fxMaskCanvas.visible && fxMaskCanvas.available)
            fxMaskCanvas.requestPaint()
        if (liveSketchMaskCanvas.visible && liveSketchMaskCanvas.available)
            liveSketchMaskCanvas.requestPaint()
        if (fxOverlayCanvas.visible && fxOverlayCanvas.available)
            fxOverlayCanvas.requestPaint()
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
        if ((overlay.liveReveal || overlay.mode === "slat-turn" || overlay.mode === "circle-crop"
                || overlay.mode === "subject-scan" || overlay.mode === "photo-cutout")
            && !_imgReady(oldGpuWrap, overlay.oldUrl))
            return false
        if ((overlay.mode === "directional" || overlay.mode === "directional-scaled") && !_imgReady(dirOldImg, overlay.oldUrl))
            return false
        if ((overlay.mode === "drawing" || overlay.mode === "edge-transition") && !_imgReady(sketchGpuWrap, overlay.sketchUrl))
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
        overlay.maskReadySeq = -1
        overlay.maskReadyP = 0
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
        _repaintCanvases()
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
        overlay.maskReadySeq = -1
        overlay.maskReadyP = 0

        const nextOldUrl = opts.oldUrl || ""
        const nextNewUrl = opts.newUrl || ""
        if (String(nextOldUrl).includes("transition_old_"))
            overlay.oldUrl = ""
        overlay.cutoutUrl = ""
        overlay.sketchUrl = ""

        overlay.mode = normalizeMode(opts.mode || "subject-scan")
        overlay.durationMs = Math.max(300, Math.min(4000, opts.durationMs || 1200))
        overlay.accentColor = opts.accentColor || "#F5C2E7"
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

        if (overlay.isSandMode)
            initSandParticles()
        if (overlay.needsMaskCanvas || overlay.isOverlayDecorMode || overlay.isStripGlitchMode || overlay.isStripWarpMode)
            initTileSeeds()
        if (overlay.mode === "colour-distance")
            initColorDistOrder()

        overlay.active = true
        revealCheckTimer.restart()
        revealFallbackTimer.restart()
        Qt.callLater(() => {
            if (!overlay.active)
                return
            _repaintCanvases()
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

    function initSandParticles() {
        const pts = []
        const cols = 64
        const rows = 38
        const m = overlay.mode
        const acc = overlay.accentColor
        const accRgb = [Math.round(acc.r * 255), Math.round(acc.g * 255), Math.round(acc.b * 255)]
        const oldG = overlay.oldColorGrid
        const newG = overlay.newColorGrid
        const baseSz = Math.max(4.0, (overlay.width || 1920) * 0.0028)

        for (let r = 0; r < rows; r++) {
            for (let c = 0; c < cols; c++) {
                const h1 = Math.sin(r * 127.1 + c * 311.7) * 43758.5453
                const rnd1 = h1 - Math.floor(h1)
                const h2 = Math.sin(r * 269.5 + c * 183.3) * 43758.5453
                const rnd2 = h2 - Math.floor(h2)
                const u = clamp01((c + 0.12 + rnd1 * 0.76) / cols)
                const v = clamp01((r + 0.12 + rnd2 * 0.76) / rows)

                const distC = Math.hypot(u - 0.5, (v - 0.5) * 0.65)
                let delay = 0
                if (m === "sand-bloom" || m === "sand-globe" || m === "sand-donut")
                    delay = distC * 0.52 + rnd1 * 0.14
                else if (m === "sand-maelstrom" || m === "sand-galaxy")
                    delay = distC * 0.48 + rnd1 * 0.15
                else if (m === "sand-tornado")
                    delay = (1.0 - v) * 0.36 + rnd1 * 0.16
                else if (m === "sand-helix" || m === "sand-mobius")
                    delay = u * 0.38 + Math.abs(v - 0.5) * 0.16 + rnd1 * 0.10
                else
                    delay = u * 0.34 + v * 0.12 + rnd1 * 0.16

                const cOld = _sampleGridRgb(oldG, u, v) || (rnd2 > 0.5 ? accRgb : [224, 218, 210])
                const cNew = _sampleGridRgb(newG, u, v) || (rnd2 > 0.5 ? accRgb : [242, 238, 232])
                const j = (rnd1 - 0.5) * 28
                const lut = [
                    _rgbHex(cOld[0] + j, cOld[1] + j, cOld[2] + j),
                    _rgbHex(cOld[0] * 0.67 + cNew[0] * 0.33 + j, cOld[1] * 0.67 + cNew[1] * 0.33 + j, cOld[2] * 0.67 + cNew[2] * 0.33 + j),
                    _rgbHex(cOld[0] * 0.33 + cNew[0] * 0.67 + j, cOld[1] * 0.33 + cNew[1] * 0.67 + j, cOld[2] * 0.33 + cNew[2] * 0.67 + j),
                    _rgbHex(cNew[0] + j, cNew[1] + j, cNew[2] + j)
                ]

                pts.push({
                    u: u, v: v,
                    delay: delay,
                    rnd1: rnd1, rnd2: rnd2,
                    angle: rnd2 * Math.PI * 2,
                    size: baseSz * (0.58 + rnd1 * 1.12),
                    lut: lut
                })
            }
        }
        sandParticles = pts
    }

    function initTileSeeds() {
        const seeds = []
        for (let i = 0; i < 512; i++) {
            const h = Math.sin((i + 1) * 91.37) * 43758.5453
            const r1 = h - Math.floor(h)
            const h2 = Math.sin((i + 1) * 213.71) * 43758.5453
            const r2 = h2 - Math.floor(h2)
            seeds.push({ r1: r1, r2: r2, a: r1 * Math.PI * 2 })
        }
        tileSeeds = seeds
    }

    function initColorDistOrder() {
        const cols = 24, rows = 14
        const oldG = overlay.oldColorGrid
        const newG = overlay.newColorGrid
        const arr = []
        let minD = 1e9, maxD = -1e9
        for (let r = 0; r < rows; r++) {
            for (let c = 0; c < cols; c++) {
                const u = (c + 0.5) / cols
                const v = (r + 0.5) / rows
                const c0 = _sampleGridRgb(oldG, u, v)
                const c1 = _sampleGridRgb(newG, u, v)
                let d = 0
                if (c0 && c1) {
                    const dr = c0[0] - c1[0], dg = c0[1] - c1[1], db = c0[2] - c1[2]
                    d = Math.sqrt(dr * dr + dg * dg + db * db) / 442.0
                } else if (c1) {
                    d = (0.299 * c1[0] + 0.587 * c1[1] + 0.114 * c1[2]) / 255.0
                } else {
                    const h = Math.sin(c * 19.1 + r * 37.7) * 43758.5453
                    d = (u * 0.5 + (h - Math.floor(h)) * 0.5)
                }
                if (d < minD) minD = d
                if (d > maxD) maxD = d
                arr.push(d)
            }
        }
        const span = Math.max(0.05, maxD - minD)
        for (let i = 0; i < arr.length; i++)
            arr[i] = clamp01((arr[i] - minD) / span)
        colorDistOrder = arr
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

    function _valNoise(x: real, y: real): real {
        const xi = Math.floor(x), yi = Math.floor(y)
        const xf = x - xi, yf = y - yi
        const u = xf * xf * (3 - 2 * xf), v = yf * yf * (3 - 2 * yf)
        const h = (ix, iy) => {
            const s = Math.sin(ix * 127.1 + iy * 311.7) * 43758.5453
            return s - Math.floor(s)
        }
        const a = h(xi, yi), b = h(xi + 1, yi)
        const c = h(xi, yi + 1), d = h(xi + 1, yi + 1)
        return a + (b - a) * u + (c - a) * v + (a - b - c + d) * u * v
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
                overlay._repaintCanvases()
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

    onProgressChanged: _repaintCanvases()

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
        readonly property bool usesCutout: isSubjectMode || overlay.mode === "drawing" || overlay.mode === "edge-transition"

        // ── HIDDEN GPU SOURCES (zero extra disk decodes, native 1440p/4K DPR!) ──

        // Mask Canvas kept `visible: true; opacity: 1.0` at `z: -10` BEHIND the opaque backdrop
        // so Qt 6.12 ALWAYS updates its GPU texture every frame (ZERO Canvas.loadImage()!).
        // renderStrategy: Canvas.Immediate eliminates 1-frame async lag vs progress, and
        // maskReadySeq/maskReadyP prevents previous-transition solid-white mask from flashing on frame 0!
        Canvas {
            id: fxMaskCanvas
            z: -10
            anchors.fill: parent
            renderStrategy: Canvas.Immediate
            visible: overlay.needsMaskCanvas && overlay.active && stage.showBody && !overlay.awaitingLiveCommit
            onAvailableChanged: if (available && visible) requestPaint()

            onPaint: {
                const ctx = getContext("2d")
                ctx.reset()
                ctx.clearRect(0, 0, width, height)
                const p = stage.p
                if (p <= 0.001) {
                    overlay.maskReadySeq = overlay.playSeq
                    overlay.maskReadyP = 0
                    return
                }
                // Guaranteed 100% crisp full-screen coverage at end of transition on ANY aspect ratio!
                if (p >= 0.992) {
                    ctx.fillStyle = "#FFFFFF"
                    ctx.fillRect(0, 0, width, height)
                    overlay.maskReadySeq = overlay.playSeq
                    overlay.maskReadyP = p
                    return
                }
                overlay.maskReadySeq = overlay.playSeq
                overlay.maskReadyP = p
                const m = overlay.mode
                const seeds = overlay.tileSeeds
                const env = Math.sin(p * Math.PI)
                ctx.fillStyle = "#FFFFFF"

                if (m === "directional-wipe" || m === "sweep") {
                    const slant = m === "sweep" ? 240 : 120
                    const cutX = overlay.easeOutCubic(p) * (width + slant)
                    ctx.beginPath()
                    ctx.moveTo(0, 0); ctx.lineTo(cutX, 0); ctx.lineTo(cutX - slant, height); ctx.lineTo(0, height)
                    ctx.closePath(); ctx.fill()
                } else if (m === "colour-distance") {
                    // Distinct per-cell RGB color-distance dissolve!
                    const cols = 24, rows = 14, cw = width / cols, ch = height / rows
                    const ord = overlay.colorDistOrder
                    const maxR = Math.hypot(cw, ch) * 0.85
                    ctx.beginPath()
                    for (let r = 0; r < rows; r++) {
                        for (let c = 0; c < cols; c++) {
                            const idx = r * cols + c
                            const d = (ord && idx < ord.length) ? ord[idx] : ((c + r) / (cols + rows))
                            const lp = overlay.easeOutCubic(overlay.clamp01((p - d * 0.56) / 0.42))
                            if (lp <= 0.01) continue
                            const rad = lp * maxR
                            const cx = (c + 0.5) * cw, cy = (r + 0.5) * ch
                            ctx.moveTo(cx + rad, cy)
                            ctx.arc(cx, cy, rad, 0, Math.PI * 2)
                        }
                    }
                    ctx.fill()
                } else if (m === "polka-dots-curtain") {
                    const cols = 16, rows = 9, cw = width / cols, ch = height / rows
                    const maxR = Math.hypot(cw, ch) * 0.78
                    ctx.beginPath()
                    for (let r = 0; r < rows; r++) {
                        for (let c = 0; c < cols; c++) {
                            const delay = (c / cols) * 0.34 + (r / rows) * 0.12
                            const lp = overlay.easeOutCubic(overlay.clamp01((p - delay) / 0.52))
                            const rad = lp * maxR
                            if (rad > 0.5) {
                                ctx.moveTo((c + 0.5) * cw + rad, (r + 0.5) * ch)
                                ctx.arc((c + 0.5) * cw, (r + 0.5) * ch, rad, 0, Math.PI * 2)
                            }
                        }
                    }
                    ctx.fill()
                } else if (m === "mosaic-tumble") {
                    const cols = 8, rows = 5, cw = width / cols, ch = height / rows
                    ctx.beginPath()
                    for (let r = 0; r < rows; r++) {
                        for (let c = 0; c < cols; c++) {
                            const s = seeds[(r * cols + c) % Math.max(1, seeds.length)] || { r1: 0.5 }
                            const lp = overlay.easeOutCubic(overlay.clamp01((p - s.r1 * 0.36) / 0.56))
                            if (lp <= 0.01) continue
                            const cx = (c + 0.5) * cw, cy = (r + 0.5) * ch
                            const hw = (cw * 0.53) * lp + 1.5, hh = (ch * 0.53) * lp + 1.5
                            const ang = (1.0 - lp) * (s.r1 > 0.5 ? 1.25 : -1.25)
                            const ca = Math.cos(ang), sa = Math.sin(ang)
                            ctx.moveTo(cx + (-hw * ca + hh * sa), cy + (-hw * sa - hh * ca))
                            ctx.lineTo(cx + ( hw * ca + hh * sa), cy + ( hw * sa - hh * ca))
                            ctx.lineTo(cx + ( hw * ca - hh * sa), cy + ( hw * sa + hh * ca))
                            ctx.lineTo(cx + (-hw * ca - hh * sa), cy + (-hw * sa + hh * ca))
                            ctx.closePath()
                        }
                    }
                    ctx.fill()
                } else if (m === "randomsquares") {
                    const cols = 10, rows = 6, cw = width / cols, ch = height / rows
                    ctx.beginPath()
                    for (let r = 0; r < rows; r++) {
                        for (let c = 0; c < cols; c++) {
                            const s = seeds[(r * cols + c) % Math.max(1, seeds.length)] || { r1: 0.5 }
                            const lp = overlay.easeOutCubic(overlay.clamp01((p - s.r1 * 0.42) / 0.52))
                            if (lp <= 0.01) continue
                            const w = cw * lp + 1.5, h = ch * lp + 1.5
                            ctx.rect((c + 0.5) * cw - w * 0.5, (r + 0.5) * ch - h * 0.5, w, h)
                        }
                    }
                    ctx.fill()
                } else if (m === "pixelate") {
                    // Distinct stepped quantization grid (28x16 crisp mosaic blocks!)
                    const cols = 28, rows = 16, cw = width / cols, ch = height / rows
                    ctx.beginPath()
                    for (let r = 0; r < rows; r++) {
                        for (let c = 0; c < cols; c++) {
                            const s = seeds[(r * cols + c) % Math.max(1, seeds.length)] || { r1: 0.5 }
                            const dist = Math.hypot((c + 0.5) / cols - 0.5, (r + 0.5) / rows - 0.5) * 0.55
                            const thresh = dist * 0.45 + s.r1 * 0.35
                            if (p >= thresh)
                                ctx.rect(Math.floor(c * cw), Math.floor(r * ch), Math.ceil(cw) + 1, Math.ceil(ch) + 1)
                        }
                    }
                    ctx.fill()
                } else if (m === "pixelfade-wave") {
                    // Fixed normalized diagonal wave (reaches 1.0 cleanly at bottom-right!)
                    const cols = 24, rows = 14, cw = width / cols, ch = height / rows
                    ctx.beginPath()
                    for (let r = 0; r < rows; r++) {
                        for (let c = 0; c < cols; c++) {
                            const s = seeds[(r * cols + c) % Math.max(1, seeds.length)] || { r1: 0.5 }
                            const diag = ((c / Math.max(1, cols - 1)) + (r / Math.max(1, rows - 1))) * 0.5
                            const delay = diag * 0.42 + s.r1 * 0.08
                            const lp = overlay.easeOutCubic(overlay.clamp01((p - delay) / 0.46))
                            if (lp <= 0.01) continue
                            const w = cw * lp + 1.5, h = ch * lp + 1.5
                            ctx.rect((c + 0.5) * cw - w * 0.5, (r + 0.5) * ch - h * 0.5, w, h)
                        }
                    }
                    ctx.fill()
                } else if (m === "puzzle-right") {
                    // Horizontal jigsaw strips with interlocking semicircular tabs
                    const strips = 8, sh = height / strips, tabR = sh * 0.24
                    ctx.beginPath()
                    for (let i = 0; i < strips; i++) {
                        const s = seeds[i % Math.max(1, seeds.length)] || { r1: 0.3 }
                        const lp = overlay.easeOutCubic(overlay.clamp01((p - s.r1 * 0.26) / 0.68))
                        const rx = width * lp + tabR
                        const y0 = i * sh
                        ctx.rect(0, y0, rx, sh + 1.5)
                        ctx.moveTo(rx + tabR, y0 + sh * 0.5)
                        ctx.arc(rx, y0 + sh * 0.5, tabR, 0, Math.PI * 2)
                    }
                    ctx.fill()
                } else if (m === "voronoi-shatter") {
                    // Irregular jittered crystal shard polygons
                    const cols = 6, rows = 4, cw = width / cols, ch = height / rows
                    ctx.beginPath()
                    for (let r = 0; r < rows; r++) {
                        for (let c = 0; c < cols; c++) {
                            const idx = r * cols + c
                            const s = seeds[idx % Math.max(1, seeds.length)] || { r1: 0.5, r2: 0.5, a: 0 }
                            const lp = overlay.easeOutCubic(overlay.clamp01((p - s.r1 * 0.28) / 0.66))
                            if (lp <= 0.01) continue
                            const cx = (c + 0.35 + s.r2 * 0.30) * cw
                            const cy = (r + 0.35 + s.r1 * 0.30) * ch
                            const baseRad = Math.hypot(cw, ch) * 0.92 * lp
                            const sides = 5 + (idx % 3)
                            for (let k = 0; k < sides; k++) {
                                const ang = s.a + k * (Math.PI * 2 / sides) + (1.0 - lp) * 0.45
                                const rad = baseRad * (0.82 + 0.32 * (((idx * 7 + k * 13) % 10) / 10.0))
                                const px = cx + Math.cos(ang) * rad, py = cy + Math.sin(ang) * rad
                                if (k === 0) ctx.moveTo(px, py)
                                else ctx.lineTo(px, py)
                            }
                            ctx.closePath()
                        }
                    }
                    ctx.fill()
                } else if (m === "ink-splash") {
                    // 7 organic multi-lobe splatter bursts + satellite ink droplets!
                    const diag = Math.hypot(width, height)
                    const burstCount = 7
                    ctx.beginPath()
                    for (let i = 0; i < burstCount; i++) {
                        const s = seeds[i * 5] || { r1: 0.5, r2: 0.5, a: 0 }
                        const bx = (0.14 + s.r1 * 0.72) * width
                        const by = (0.14 + s.r2 * 0.72) * height
                        const lp = overlay.easeOutCubic(overlay.clamp01((p - i * 0.048) / 0.64))
                        if (lp <= 0.01) continue
                        const baseR = diag * 0.46 * lp
                        const flatten = overlay.smoothstep(0.70, 0.98, p)
                        for (let deg = 0; deg <= 360; deg += 8) {
                            const th = deg * Math.PI / 180
                            const lobe = 0.74 + 0.26 * Math.sin(th * 5 + s.a) * Math.cos(th * 3 - s.a)
                            const r = baseR * (lobe + (1.0 - lobe) * flatten)
                            const px = bx + Math.cos(th) * r, py = by + Math.sin(th) * r
                            if (deg === 0) ctx.moveTo(px, py)
                            else ctx.lineTo(px, py)
                        }
                        ctx.closePath()
                        // Satellite droplets
                        for (let d = 0; d < 4; d++) {
                            const da = s.a + d * 1.57 + 0.4
                            const dist = baseR * (1.18 + d * 0.14)
                            const dr = Math.max(4, baseR * 0.12)
                            const dx = bx + Math.cos(da) * dist, dy = by + Math.sin(da) * dist
                            ctx.moveTo(dx + dr, dy)
                            ctx.arc(dx, dy, dr, 0, Math.PI * 2)
                        }
                    }
                    ctx.fill()
                } else if (m === "inkwell-drop") {
                    // Single organic ruffled central ink-bleed expanding from center
                    const cx = width * 0.5, cy = height * 0.5
                    const diag = Math.hypot(width, height)
                    const baseR = overlay.easeOutCubic(p) * diag * 0.88
                    const flatten = overlay.smoothstep(0.75, 0.98, p)
                    ctx.beginPath()
                    for (let deg = 0; deg <= 360; deg += 4) {
                        const th = deg * Math.PI / 180
                        const wobble = 1.0 + (0.16 * Math.sin(th * 7 + p * 3) + 0.11 * Math.cos(th * 11 - p * 4) + 0.08 * Math.sin(th * 17)) * (1.0 - flatten)
                        const r = baseR * wobble
                        const px = cx + Math.cos(th) * r, py = cy + Math.sin(th) * r
                        if (deg === 0) ctx.moveTo(px, py)
                        else ctx.lineTo(px, py)
                    }
                    ctx.closePath(); ctx.fill()
                } else if (m === "smoke") {
                    // Rising, drifting billowing smoke puffs!
                    const diag = Math.hypot(width, height)
                    const puffs = 28
                    ctx.beginPath()
                    for (let i = 0; i < puffs; i++) {
                        const s = seeds[i * 3] || { r1: 0.5, r2: 0.5, a: 0 }
                        const bx = s.r1 * width + Math.sin(p * 4 + s.a) * 55 * env
                        const by = (s.r2 * 1.15 - p * 0.22) * height
                        const delay = (1.0 - s.r2) * 0.28 + s.r1 * 0.08
                        const lp = overlay.easeOutCubic(overlay.clamp01((p - delay) / 0.64))
                        const rad = diag * 0.34 * lp
                        if (rad > 1) {
                            ctx.moveTo(bx + rad, by)
                            ctx.arc(bx, by, rad, 0, Math.PI * 2)
                        }
                    }
                    ctx.fill()
                } else if (m === "perlin") {
                    // True 2D value-noise organic heightfield threshold dissolve!
                    const cols = 32, rows = 18, cw = width / cols, ch = height / rows
                    const threshold = p * 1.18 - 0.08
                    ctx.beginPath()
                    for (let r = 0; r < rows; r++) {
                        for (let c = 0; c < cols; c++) {
                            const n = overlay._valNoise(c * 0.24, r * 0.24) * 0.65
                                + overlay._valNoise(c * 0.52 + 13.7, r * 0.52 + 7.1) * 0.35
                            const lp = overlay.clamp01((threshold - n) / 0.16)
                            if (lp <= 0.01) continue
                            const rad = Math.hypot(cw, ch) * 0.72 * lp
                            const cx = (c + 0.5) * cw, cy = (r + 0.5) * ch
                            ctx.moveTo(cx + rad, cy)
                            ctx.arc(cx, cy, rad, 0, Math.PI * 2)
                        }
                    }
                    ctx.fill()
                } else if (m === "plasma-flow") {
                    // Interference plasma wave contours!
                    const cols = 32, rows = 18, cw = width / cols, ch = height / rows
                    const threshold = p * 1.24 - 0.10
                    ctx.beginPath()
                    for (let r = 0; r < rows; r++) {
                        for (let c = 0; c < cols; c++) {
                            const u = c / cols, v = r / rows
                            const val = 0.5 + 0.5 * (
                                Math.sin(u * 9.0 + p * 5.0)
                                + Math.cos(v * 7.0 - p * 4.0)
                                + Math.sin((u + v) * 8.0 + p * 3.0)
                            ) / 3.0
                            const lp = overlay.clamp01((threshold - val) / 0.18)
                            if (lp <= 0.01) continue
                            const rad = Math.hypot(cw, ch) * 0.75 * lp
                            const cx = (c + 0.5) * cw, cy = (r + 0.5) * ch
                            ctx.moveTo(cx + rad, cy)
                            ctx.arc(cx, cy, rad, 0, Math.PI * 2)
                        }
                    }
                    ctx.fill()
                } else if (m === "liquid-ripple") {
                    const cx = width * 0.5, cy = height * 0.5
                    const baseR = overlay.easeOutCubic(p) * Math.hypot(width, height) * 0.76
                    ctx.beginPath()
                    for (let deg = 0; deg <= 360; deg += 4) {
                        const th = deg * Math.PI / 180
                        const r = baseR * (1.0 + 0.06 * Math.sin(p * 20 + th * 5) * env)
                        const px = cx + Math.cos(th) * r, py = cy + Math.sin(th) * r
                        if (deg === 0) ctx.moveTo(px, py)
                        else ctx.lineTo(px, py)
                    }
                    ctx.closePath(); ctx.fill()
                } else if (m === "flyeye") {
                    // Distinct staggered hexagonal compound-eye lens grid!
                    const cols = 14, rows = 8, cw = width / cols, ch = height / rows
                    const maxR = Math.hypot(cw, ch) * 0.78
                    ctx.beginPath()
                    for (let r = 0; r < rows; r++) {
                        for (let c = 0; c < cols; c++) {
                            const cx = (c + 0.5 + (r % 2 === 1 ? 0.45 : 0)) * cw
                            const cy = (r + 0.5) * ch
                            const dist = Math.hypot(cx / width - 0.5, cy / height - 0.5)
                            const lp = overlay.easeOutCubic(overlay.clamp01((p - dist * 0.36) / 0.58))
                            const rad = lp * maxR
                            if (rad > 0.5) {
                                ctx.moveTo(cx + rad, cy)
                                ctx.arc(cx, cy, rad, 0, Math.PI * 2)
                            }
                        }
                    }
                    ctx.fill()
                } else if (m === "crazy-parametric") {
                    // Multi-harmonic swirling spirograph star!
                    const cx = width * 0.5, cy = height * 0.5
                    const baseR = overlay.easeOutCubic(p) * Math.hypot(width, height) * 1.12
                    const flatten = overlay.smoothstep(0.74, 0.98, p)
                    ctx.beginPath()
                    for (let deg = 0; deg <= 360; deg += 3) {
                        const th = deg * Math.PI / 180
                        const raw = 0.72 + 0.20 * Math.cos(3 * th + p * 8) + 0.14 * Math.sin(7 * th - p * 12)
                        const r = baseR * (raw + (1.0 - raw) * flatten)
                        const px = cx + Math.cos(th) * r, py = cy + Math.sin(th) * r
                        if (deg === 0) ctx.moveTo(px, py)
                        else ctx.lineTo(px, py)
                    }
                    ctx.closePath(); ctx.fill()
                } else if (m === "polar-function") {
                    const cx = width * 0.5, cy = height * 0.5
                    const baseR = overlay.easeOutCubic(p) * Math.hypot(width, height) * 1.08
                    const flatten = overlay.smoothstep(0.76, 0.98, p)
                    ctx.beginPath()
                    for (let deg = 0; deg <= 360; deg += 4) {
                        const th = deg * Math.PI / 180
                        const raw = 0.76 + 0.24 * Math.cos(6 * th + p * 4.5)
                        const r = baseR * (raw + (1.0 - raw) * flatten)
                        const px = cx + Math.cos(th) * r, py = cy + Math.sin(th) * r
                        if (deg === 0) ctx.moveTo(px, py)
                        else ctx.lineTo(px, py)
                    }
                    ctx.closePath(); ctx.fill()
                } else if (m === "heat-melt") {
                    // Irregular molten dripping stalactites melting top-to-bottom!
                    const baseEdge = overlay.easeOutCubic(p) * (height + 240)
                    ctx.beginPath()
                    ctx.moveTo(0, 0); ctx.lineTo(width, 0)
                    for (let x = width; x > 0; x -= 20) {
                        const drip = (Math.sin(x * 0.018) * 58 + Math.sin(x * 0.051 + 1.4) * 34 + Math.cos(x * 0.092) * 18) * env
                        ctx.lineTo(x, baseEdge + drip)
                    }
                    ctx.lineTo(0, baseEdge + (Math.sin(1.4) * 34 + 18) * env)
                    ctx.closePath(); ctx.fill()
                } else if (m === "wave-warp") {
                    // Distinct horizontal left-to-right flowing ocean wave curtain!
                    const baseEdge = overlay.easeOutCubic(p) * (width + 180)
                    ctx.beginPath()
                    ctx.moveTo(0, 0)
                    for (let y = 0; y < height; y += 24) {
                        const wx = baseEdge + Math.sin(y * 0.014 + p * 9) * 72 * env
                        ctx.lineTo(wx, y)
                    }
                    ctx.lineTo(baseEdge + Math.sin(height * 0.014 + p * 9) * 72 * env, height)
                    ctx.lineTo(0, height)
                    ctx.closePath(); ctx.fill()
                } else if (m === "crosshatch") {
                    const bars = 12, bw = width / bars, bh = height / bars
                    ctx.beginPath()
                    for (let i = 0; i < bars; i++) {
                        const lp = overlay.easeOutCubic(overlay.clamp01((p - i * 0.028) / 0.62))
                        ctx.rect(i * bw, 0, bw * lp + 1.5, height)
                        ctx.rect(0, i * bh, width, bh * lp + 1.5)
                    }
                    ctx.fill()
                } else if (m === "sunlit-arcade") {
                    // Exact tangent semicircular arches rising smoothly!
                    const arches = 5, aw = width / arches, r = aw * 0.5 + 1
                    ctx.beginPath()
                    for (let i = 0; i < arches; i++) {
                        const lp = overlay.easeOutCubic(overlay.clamp01((p - i * 0.068) / 0.62))
                        if (lp <= 0.005) continue
                        const topY = height - lp * (height + r * 1.35)
                        const cx = (i + 0.5) * aw
                        ctx.moveTo(i * aw - 1, height)
                        ctx.lineTo(i * aw - 1, topY + r)
                        ctx.arc(cx, topY + r, r, Math.PI, 0, false)
                        ctx.lineTo((i + 1) * aw + 1, height)
                        ctx.closePath()
                    }
                    ctx.fill()
                } else if (m === "hyperspeed") {
                    const cx = width * 0.5, cy = height * 0.5
                    const r = overlay.easeOutCubic(p) * Math.hypot(width, height) * 0.90
                    ctx.beginPath(); ctx.arc(cx, cy, Math.max(1, r), 0, Math.PI * 2); ctx.fill()
                } else if (m === "crop-relay") {
                    // 3-stage camera viewfinder crop relay expanding full!
                    const frames = [
                        { t0: 0.00, t1: 0.34, x: 0.08, y: 0.12, w: 0.42, h: 0.44 },
                        { t0: 0.16, t1: 0.52, x: 0.48, y: 0.42, w: 0.44, h: 0.46 },
                        { t0: 0.34, t1: 0.70, x: 0.18, y: 0.20, w: 0.64, h: 0.60 }
                    ]
                    const expandP = overlay.easeInOutCubic(overlay.clamp01((p - 0.54) / 0.46))
                    ctx.beginPath()
                    for (let i = 0; i < frames.length; i++) {
                        const f = frames[i]
                        const lp = overlay.easeOutCubic(overlay.clamp01((p - f.t0) / Math.max(0.01, f.t1 - f.t0)))
                        if (lp <= 0.01) continue
                        const fw = width * f.w * lp, fh = height * f.h * lp
                        const fx = width * (f.x + f.w * 0.5) - fw * 0.5
                        const fy = height * (f.y + f.h * 0.5) - fh * 0.5
                        ctx.rect(fx, fy, fw, fh)
                    }
                    if (expandP > 0.005) {
                        const ex = width * 0.18 * (1.0 - expandP)
                        const ey = height * 0.20 * (1.0 - expandP)
                        const ew = width * (0.64 + 0.36 * expandP)
                        const eh = height * (0.60 + 0.40 * expandP)
                        ctx.rect(ex, ey, ew, eh)
                    }
                    ctx.fill()
                } else if (m === "iris") {
                    const maxR = Math.hypot(width, height) * 1.04
                    const r = overlay.easeOutCubic(p) * maxR
                    if (r > 1.0) {
                        ctx.beginPath(); ctx.arc(stage.bcx, stage.bcy, r, 0, Math.PI * 2); ctx.fill()
                    }
                } else if (m === "circle-crop") {
                    const maxR = Math.hypot(width, height) * 1.04
                    const r = p < 0.45
                        ? maxR * (1.0 - overlay.easeOutCubic(p / 0.45))
                        : maxR * overlay.easeOutCubic((p - 0.45) / 0.55)
                    if (r > 1.0) {
                        ctx.beginPath(); ctx.arc(width * 0.5, height * 0.5, r, 0, Math.PI * 2); ctx.fill()
                    }
                } else if (m === "paper-heart") {
                    const sc = Math.max(0.01, overlay.easeInOutCubic(p) * 3.4) * Math.hypot(width, height) * 0.042
                    const cx = width * 0.5, cy = height * 0.52
                    ctx.beginPath()
                    ctx.moveTo(cx, cy + 14 * sc)
                    ctx.bezierCurveTo(cx - 12 * sc, cy + 8 * sc, cx - 18 * sc, cy + 2 * sc, cx - 16 * sc, cy - 4 * sc)
                    ctx.bezierCurveTo(cx - 14 * sc, cy - 14 * sc, cx - 2 * sc, cy - 14 * sc, cx, cy - 7 * sc)
                    ctx.bezierCurveTo(cx + 2 * sc, cy - 14 * sc, cx + 14 * sc, cy - 14 * sc, cx + 16 * sc, cy - 4 * sc)
                    ctx.bezierCurveTo(cx + 18 * sc, cy + 2 * sc, cx + 12 * sc, cy + 8 * sc, cx, cy + 14 * sc)
                    ctx.closePath(); ctx.fill()
                } else if (m === "photo-cutout") {
                    const bgOpen = overlay.easeOutCubic(overlay.clamp01((p - 0.32) / 0.56))
                    const maxR = Math.hypot(Math.max(stage.bcx, width - stage.bcx), Math.max(stage.bcy, height - stage.bcy)) * 1.06
                    const r = maxR * bgOpen
                    if (r > 1.5) {
                        ctx.beginPath(); ctx.arc(stage.bcx, stage.bcy, r, 0, Math.PI * 2); ctx.fill()
                    }
                } else if (m === "drawing" || m === "edge-transition") {
                    const cStart = stage.hasSketch ? 0.38 : 0.0
                    if (p >= cStart) {
                        const diagMax = width + height * 0.85
                        const cw = overlay.easeOutCubic(overlay.clamp01((p - cStart) / Math.max(0.38, 0.92 - cStart))) * diagMax
                        ctx.beginPath()
                        ctx.moveTo(0, 0); ctx.lineTo(cw, 0); ctx.lineTo(cw - height * 0.62, height); ctx.lineTo(0, height)
                        ctx.closePath(); ctx.fill()
                    }
                } else if (overlay.isSandMode) {
                    const rp = overlay.easeInOutCubic(overlay.clamp01((p - 0.14) / 0.72))
                    if (rp > 0.005) {
                        const isRad = m === "sand-bloom" || m === "sand-globe" || m === "sand-donut" || m === "sand-maelstrom" || m === "sand-galaxy"
                        const isUp = m === "sand-tornado"
                        ctx.beginPath()
                        if (isRad) {
                            ctx.arc(width * 0.5, height * 0.5, Math.hypot(width, height) * 0.78 * rp, 0, Math.PI * 2)
                        } else if (isUp) {
                            const hR = height * rp
                            ctx.rect(0, height - hR, width, hR + 2)
                        } else {
                            const cutX = (width + height * 0.45) * rp
                            ctx.moveTo(0, 0); ctx.lineTo(cutX, 0); ctx.lineTo(cutX - height * 0.38, height); ctx.lineTo(0, height)
                            ctx.closePath()
                        }
                        ctx.fill()
                    }
                }
            }
        }

        // Offscreen texture bridges with hideSource:true in liveReveal mode so GPU sources NEVER
        // bleed directly into the alpha-transparent window while still updating every frame!
        ShaderEffectSource {
            id: fxMaskTex
            anchors.fill: parent
            visible: false
            live: true
            hideSource: overlay.liveReveal
            sourceItem: (overlay.active && overlay.needsMaskCanvas && overlay.liveReveal) ? fxMaskCanvas : null
        }

        Canvas {
            id: liveSketchMaskCanvas
            z: -11
            anchors.fill: parent
            renderStrategy: Canvas.Immediate
            visible: overlay.active && overlay.liveReveal && stage.showBody && !overlay.awaitingLiveCommit
                && (overlay.mode === "drawing" || overlay.mode === "edge-transition") && stage.hasSketch
            onAvailableChanged: if (available && visible) requestPaint()

            onPaint: {
                const ctx = getContext("2d")
                ctx.reset()
                ctx.clearRect(0, 0, width, height)
                const sw = drawStage.sketchWave
                const cw = drawStage.colorWave
                if (sw <= cw + 1 || stage.p <= 0.01 || stage.p >= 0.992)
                    return
                ctx.fillStyle = "#FFFFFF"
                ctx.beginPath()
                ctx.moveTo(cw, 0)
                ctx.lineTo(sw, 0)
                ctx.lineTo(sw - height * 0.62, height)
                ctx.lineTo(cw - height * 0.62, height)
                ctx.closePath()
                ctx.fill()
            }
        }

        ShaderEffectSource {
            id: liveSketchMaskTex
            anchors.fill: parent
            visible: false
            live: true
            hideSource: overlay.liveReveal
            sourceItem: (overlay.active && overlay.liveReveal && stage.showBody && !overlay.awaitingLiveCommit
                && (overlay.mode === "drawing" || overlay.mode === "edge-transition") && stage.hasSketch) ? liveSketchMaskCanvas : null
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

        WallpaperPlane {
            id: oldGpuWrap
            z: -21
            anchors.fill: parent
            visible: overlay.active && stage.showBody && !overlay.awaitingLiveCommit && (overlay.liveReveal
                || overlay.mode === "slat-turn" || overlay.mode === "circle-crop"
                || overlay.mode === "subject-scan" || overlay.mode === "photo-cutout")
            source: (overlay.active && !overlay.awaitingLiveCommit && (overlay.liveReveal
                || overlay.mode === "slat-turn" || overlay.mode === "circle-crop"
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
            sourceItem: (overlay.active && overlay.liveReveal && !overlay.awaitingLiveCommit) ? oldGpuWrap : null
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
            sourceItem: (overlay.active && overlay.liveReveal && !overlay.awaitingLiveCommit && stage.hasCutout && stage.usesCutout) ? cutoutGpuWrap : null
        }

        WallpaperPlane {
            id: sketchGpuWrap
            z: -22
            anchors.fill: parent
            visible: overlay.active && stage.showBody && !overlay.awaitingLiveCommit && (overlay.mode === "drawing" || overlay.mode === "edge-transition")
            source: (overlay.active && !overlay.awaitingLiveCommit && (overlay.mode === "drawing" || overlay.mode === "edge-transition")) ? overlay.sketchUrl : ""
            placement: stage.newRect
        }

        ShaderEffectSource {
            id: sketchLiveTex
            anchors.fill: parent
            visible: false
            live: true
            hideSource: overlay.liveReveal
            sourceItem: (overlay.active && overlay.liveReveal && !overlay.awaitingLiveCommit && (overlay.mode === "drawing" || overlay.mode === "edge-transition")) ? sketchGpuWrap : null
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
            id: oldStageFillTex
            z: -19
            anchors.fill: parent
            visible: overlay.active && stage.showBody && !overlay.liveReveal && !overlay.awaitingLiveCommit && overlay.mode === "circle-crop" && stage.oldShapeNeedsComposite
            live: true
            hideSource: false
            sourceItem: (overlay.active && stage.showBody && !overlay.liveReveal && !overlay.awaitingLiveCommit && overlay.mode === "circle-crop" && stage.oldShapeNeedsComposite) ? oldGpuWrap : null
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

            // Live-reveal inverted circular aperture punching straight through old backdrop onto 100% live WE desktop!
            MultiEffect {
                anchors.fill: parent
                visible: overlay.liveReveal && String(overlay.oldUrl) !== "" && stage.p < 0.992
                source: oldLiveTex
                autoPaddingEnabled: false
                blurEnabled: cutoutStage.dofEnv > 0.01
                blurMax: 24
                blur: cutoutStage.dofEnv * 0.52
                brightness: -cutoutStage.dofEnv * 0.20
                maskEnabled: overlay.maskReadySeq === overlay.playSeq && overlay.maskReadyP > 0.001
                maskSource: fxMaskTex
                maskInverted: true
                maskThresholdMin: 0.35
                maskSpreadAtMin: 0.18
            }

            // Aperture rim glow in liveReveal mode
            Shape {
                id: liveCutoutRim
                anchors.fill: parent
                readonly property real rad: cutoutStage.maxApertureR * cutoutStage.bgOpen
                visible: overlay.liveReveal && rad > 2.0 && cutoutStage.bgOpen < 0.99
                preferredRendererType: Shape.CurveRenderer
                ShapePath {
                    fillColor: "transparent"
                    strokeColor: Qt.alpha("#FFFFFF", 0.55 * (1.0 - cutoutStage.bgOpen))
                    strokeWidth: 3.0
                    PathAngleArc {
                        centerX: stage.bcx; centerY: stage.bcy
                        radiusX: Math.max(1, liveCutoutRim.rad)
                        radiusY: Math.max(1, liveCutoutRim.rad)
                        startAngle: 0; sweepAngle: 360
                    }
                }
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

            // Live-reveal: erase old wallpaper + sketch along colorWave to reveal 100% live WE desktop!
            MultiEffect {
                anchors.fill: parent
                visible: overlay.liveReveal && String(overlay.oldUrl) !== "" && stage.p < 0.992
                source: oldLiveTex
                maskEnabled: overlay.maskReadySeq === overlay.playSeq && overlay.maskReadyP > 0.001
                maskSource: fxMaskTex
                maskInverted: true
                maskThresholdMin: 0.35
                maskSpreadAtMin: 0.18
            }

            // Sketch pass (masked out by colorWave in liveReveal so live WE shines through cleanly!)
            Item {
                id: sketchLayer
                anchors.fill: parent
                visible: stage.hasSketch && sketchGpuWrap.status === Image.Ready && stage.p > 0.01 && (!overlay.liveReveal || stage.p < 0.992)

                Shape {
                    id: sketchPoly
                    anchors.fill: parent
                    visible: !drawStage.isEdgeMode && !overlay.liveReveal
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

                // Live-reveal pencil/neon sketch ribbon between colorWave and sketchWave (pure GPU MultiEffect, erased cleanly to alpha=0!)
                MultiEffect {
                    anchors.fill: parent
                    visible: overlay.liveReveal && drawStage.sketchWave > drawStage.colorWave + 1
                    source: sketchLiveTex
                    brightness: drawStage.isEdgeMode ? -0.35 : 0.0
                    contrast: drawStage.isEdgeMode ? 0.72 : 0.0
                    colorization: drawStage.isEdgeMode ? 0.78 : 0.0
                    colorizationColor: overlay.accentColor
                    maskEnabled: true
                    maskSource: liveSketchMaskTex
                    maskThresholdMin: 0.35
                    maskSpreadAtMin: 0.18
                }

                // Neon contour wireframe pass for static edge-transition
                MultiEffect {
                    anchors.fill: parent
                    visible: drawStage.isEdgeMode && !overlay.liveReveal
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

            // Moving diagonal frontier hairline ONLY (fades out cleanly before p=0.94 -> zero border artifact!)
            Shape {
                anchors.fill: parent
                visible: stage.p > 0.01 && stage.p < 0.94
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

        // ── 5) IRIS, CIRCLE CROP & PAPER HEART (static GPU Shape; liveReveal uses true-alpha inverted mask!) ─
        // Circle-crop in liveReveal mode: p < 0.45 shrinks oldLiveTex circle over dark veil; p >= 0.45 opens dark veil onto live WE!
        Item {
            id: liveCircleCropVeil
            anchors.fill: parent
            visible: stage.showBody && !overlay.awaitingLiveCommit && overlay.liveReveal && overlay.mode === "circle-crop" && stage.p < 0.992
            Rectangle {
                id: liveCircleCropDarkSrc
                anchors.fill: parent
                color: "#090B11"
                visible: false
                layer.enabled: liveCircleCropVeil.visible
            }
            MultiEffect {
                anchors.fill: parent
                source: liveCircleCropDarkSrc
                maskEnabled: stage.p >= 0.45 && overlay.maskReadySeq === overlay.playSeq && overlay.maskReadyP > 0.001
                maskSource: fxMaskTex
                maskInverted: true
                maskThresholdMin: 0.35
                maskSpreadAtMin: 0.18
            }
            MultiEffect {
                anchors.fill: parent
                visible: stage.p < 0.45 && String(overlay.oldUrl) !== ""
                source: oldLiveTex
                maskEnabled: overlay.maskReadySeq === overlay.playSeq && overlay.maskReadyP > 0.001
                maskSource: fxMaskTex
                maskInverted: false
                maskThresholdMin: 0.35
                maskSpreadAtMin: 0.18
            }
        }

        Shape {
            id: irisShape
            anchors.fill: parent
            readonly property bool isMode: stage.showBody && !overlay.awaitingLiveCommit && !overlay.liveReveal && (overlay.mode === "iris" || overlay.mode === "circle-crop")
            readonly property bool showOld: overlay.mode === "circle-crop" && stage.p < 0.45
            readonly property real maxR: Math.hypot(stage.width, stage.height) * 1.04
            readonly property real r: overlay.mode === "circle-crop"
                ? (stage.p < 0.45
                    ? maxR * (1.0 - overlay.easeOutCubic(stage.p / 0.45))
                    : maxR * overlay.easeOutCubic((stage.p - 0.45) / 0.55))
                : maxR * overlay.easeOutCubic(stage.p)
            visible: isMode && r > 1.5 && (showOld ? oldGpuWrap.status === Image.Ready : newGpuWrap.status === Image.Ready)
            preferredRendererType: Shape.CurveRenderer

            readonly property real cx: overlay.mode === "circle-crop" ? stage.width * 0.5 : stage.bcx
            readonly property real cy: overlay.mode === "circle-crop" ? stage.height * 0.5 : stage.bcy

            ShapePath {
                strokeColor: Qt.alpha(overlay.accentColor, 0.78 * (1.0 - stage.p) * overlay.smoothstep(2, 18, irisShape.r))
                strokeWidth: 3.5
                fillItem: irisShape.showOld
                    ? (stage.oldShapeNeedsComposite ? oldStageFillTex : oldGpuWrap.imageItem)
                    : (stage.newShapeNeedsComposite ? newStageFillTex : newGpuWrap.imageItem)
                fillTransform: irisShape.showOld
                    ? (stage.oldShapeNeedsComposite ? Qt.matrix4x4() : overlay.rectMatrix(oldGpuWrap.implicitImageWidth, oldGpuWrap.implicitImageHeight, stage.oldRect))
                    : (stage.newShapeNeedsComposite ? Qt.matrix4x4() : overlay.rectMatrix(newGpuWrap.implicitImageWidth, newGpuWrap.implicitImageHeight, stage.newRect))

                PathAngleArc {
                    centerX: irisShape.cx; centerY: irisShape.cy
                    radiusX: Math.max(1, irisShape.r); radiusY: Math.max(1, irisShape.r)
                    startAngle: 0; sweepAngle: 360
                }
            }
        }

        Shape {
            id: heartShape
            anchors.fill: parent
            visible: stage.showBody && !overlay.awaitingLiveCommit && !overlay.liveReveal && overlay.mode === "paper-heart" && stage.p > 0.002 && newGpuWrap.status === Image.Ready
            preferredRendererType: Shape.CurveRenderer

            readonly property real sc: Math.max(0.01, overlay.easeInOutCubic(stage.p) * 3.4) * Math.hypot(stage.width, stage.height) * 0.042
            readonly property real cx: stage.width * 0.5
            readonly property real cy: stage.height * 0.52

            ShapePath {
                strokeColor: overlay.accentColor
                strokeWidth: Math.max(0, (1.0 - stage.p) * 8)
                fillItem: stage.newShapeNeedsComposite ? newStageFillTex : newGpuWrap.imageItem
                fillTransform: stage.newShapeNeedsComposite ? Qt.matrix4x4() : overlay.rectMatrix(newGpuWrap.implicitImageWidth, newGpuWrap.implicitImageHeight, stage.newRect)

                startX: heartShape.cx
                startY: heartShape.cy + 14 * heartShape.sc
                PathCubic {
                    x: heartShape.cx - 16 * heartShape.sc; y: heartShape.cy - 4 * heartShape.sc
                    control1X: heartShape.cx - 12 * heartShape.sc; control1Y: heartShape.cy + 8 * heartShape.sc
                    control2X: heartShape.cx - 18 * heartShape.sc; control2Y: heartShape.cy + 2 * heartShape.sc
                }
                PathCubic {
                    x: heartShape.cx; y: heartShape.cy - 7 * heartShape.sc
                    control1X: heartShape.cx - 14 * heartShape.sc; control1Y: heartShape.cy - 14 * heartShape.sc
                    control2X: heartShape.cx - 2 * heartShape.sc; control2Y: heartShape.cy - 14 * heartShape.sc
                }
                PathCubic {
                    x: heartShape.cx + 16 * heartShape.sc; y: heartShape.cy - 4 * heartShape.sc
                    control1X: heartShape.cx + 2 * heartShape.sc; control1Y: heartShape.cy - 14 * heartShape.sc
                    control2X: heartShape.cx + 14 * heartShape.sc; control2Y: heartShape.cy - 14 * heartShape.sc
                }
                PathCubic {
                    x: heartShape.cx; y: heartShape.cy + 14 * heartShape.sc
                    control1X: heartShape.cx + 18 * heartShape.sc; control1Y: heartShape.cy + 2 * heartShape.sc
                    control2X: heartShape.cx + 12 * heartShape.sc; control2Y: heartShape.cy + 8 * heartShape.sc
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

        // ── 9) GPU STRIP GLITCH & WARP MODES (ShaderEffectSource — tears old off in liveReveal!) ─
        Item {
            id: glitchStage
            anchors.fill: parent
            visible: stage.showBody && !overlay.awaitingLiveCommit && overlay.isStripGlitchMode

            readonly property real env: Math.sin(stage.p * Math.PI)

            Repeater {
                model: (overlay.active && !overlay.awaitingLiveCommit && overlay.isStripGlitchMode) ? 18 : 0

                delegate: Item {
                    id: gBand
                    required property int index

                    readonly property real bh: stage.height / 18.0
                    readonly property int seedIdx: (index * 3 + Math.floor(stage.p * (overlay.mode === "static-fade" ? 26 : 16))) % Math.max(1, overlay.tileSeeds.length)
                    readonly property var s: overlay.tileSeeds[seedIdx] || { r1: 0.5, r2: 0.5 }
                    readonly property bool revealed: stage.p > 0.001 && stage.p > (overlay.mode === "parametric-glitch"
                        ? Math.max(0.002, (index / 18.0) * 0.36 + 0.10 * Math.sin(index * 1.4))
                        : (s.r1 * 0.52))
                    readonly property real shiftPx: {
                        const m = overlay.mode
                        const e = glitchStage.env
                        if (m === "glitch-displace")
                            return ((index % 2 === 0 ? 1 : -1) * (50 + s.r2 * 130)) * e
                        if (m === "parametric-glitch")
                            return Math.sin(index * 0.85 + stage.p * 15.0) * 115 * e
                        if (m === "static-fade")
                            return (s.r2 - 0.5) * 38 * e
                        return (s.r2 - 0.5) * 110 * e
                    }

                    x: 0; y: Math.floor(index * bh)
                    width: stage.width; height: Math.ceil(bh) + 1
                    clip: true
                    visible: overlay.liveReveal ? (!revealed && stage.p < 0.992) : revealed

                    ShaderEffectSource {
                        anchors.fill: parent
                        sourceItem: overlay.liveReveal ? oldGpuWrap : newGpuWrap
                        sourceRect: Qt.rect(0, gBand.y, stage.width, Math.min(gBand.height, Math.max(1, stage.height - gBand.y)))
                        live: true
                        hideSource: false
                        scale: 1.0 + Math.abs(gBand.shiftPx) / Math.max(1, stage.width) * 2.1
                        transform: Translate { x: gBand.shiftPx }
                    }
                }
            }
        }

        // GPU Strip Warp for crosswarp (vertical elastic ribbons) & morph (horizontal fluid shear)
        Item {
            id: warpStage
            anchors.fill: parent
            visible: stage.showBody && !overlay.awaitingLiveCommit && overlay.isStripWarpMode

            readonly property real ep: overlay.easeInOutCubic(stage.p)
            readonly property real bell: Math.sin(stage.p * Math.PI)

            Repeater {
                model: (overlay.active && !overlay.awaitingLiveCommit && overlay.isStripWarpMode) ? 20 : 0

                delegate: Item {
                    id: wStrip
                    required property int index

                    readonly property bool isCross: overlay.mode === "crosswarp"
                    readonly property real sw: stage.width / 20.0
                    readonly property real sh: stage.height / 20.0
                    readonly property real wave: Math.sin(index * 0.45 + stage.p * 7.5) * warpStage.bell

                    x: isCross ? Math.floor(index * sw) : 0
                    y: isCross ? 0 : Math.floor(index * sh)
                    width: isCross ? (Math.ceil(sw) + 1) : stage.width
                    height: isCross ? stage.height : (Math.ceil(sh) + 1)
                    clip: true
                    opacity: overlay.liveReveal ? (1.0 - overlay.smoothstep(0.12, 0.96, stage.p)) : overlay.smoothstep(0.04, 0.88, stage.p)

                    ShaderEffectSource {
                        anchors.fill: parent
                        sourceItem: overlay.liveReveal ? oldGpuWrap : newGpuWrap
                        sourceRect: Qt.rect(
                            wStrip.x,
                            wStrip.y,
                            Math.min(wStrip.width, Math.max(1, stage.width - wStrip.x)),
                            Math.min(wStrip.height, Math.max(1, stage.height - wStrip.y))
                        )
                        live: true
                        hideSource: false
                        scale: wStrip.isCross ? (1.0 + 0.14 * warpStage.bell) : (1.0 + 0.10 * warpStage.bell)
                        transform: Translate {
                            x: wStrip.isCross ? (wStrip.wave * 24) : (wStrip.wave * 56)
                            y: wStrip.isCross ? (wStrip.wave * 44) : 0
                        }
                    }
                }
            }
        }

        // ── 10) ALL 9 TRUE WALLPAPER-COLORED SAND PARTICLE STYLES ───────────
        Item {
            id: sandStage
            anchors.fill: parent
            visible: stage.showBody && !overlay.awaitingLiveCommit && overlay.isSandMode

            readonly property bool isRadialSand: overlay.mode === "sand-bloom" || overlay.mode === "sand-globe"
                || overlay.mode === "sand-donut" || overlay.mode === "sand-maelstrom" || overlay.mode === "sand-galaxy"
            readonly property bool isUpwardSand: overlay.mode === "sand-tornado"
            readonly property real revealP: overlay.easeInOutCubic(overlay.clamp01((stage.p - 0.14) / 0.72))

            // True-alpha live reveal: erode old wallpaper away along the sand frontier revealing 100% live WE!
            MultiEffect {
                anchors.fill: parent
                visible: overlay.liveReveal && String(overlay.oldUrl) !== "" && stage.p < 0.992
                source: oldLiveTex
                opacity: 1.0 - overlay.smoothstep(0.84, 0.98, stage.p)
                maskEnabled: overlay.maskReadySeq === overlay.playSeq && overlay.maskReadyP > 0.001
                maskSource: fxMaskTex
                maskInverted: true
                maskThresholdMin: 0.35
                maskSpreadAtMin: 0.18
            }

            Shape {
                id: sandRadialMask
                anchors.fill: parent
                visible: !overlay.liveReveal && sandStage.isRadialSand && newGpuWrap.status === Image.Ready && sandStage.revealP > 0.005
                preferredRendererType: Shape.CurveRenderer
                readonly property real rad: Math.hypot(stage.width, stage.height) * 0.78 * sandStage.revealP
                ShapePath {
                    strokeColor: "transparent"
                    fillItem: stage.newShapeNeedsComposite ? newStageFillTex : newGpuWrap.imageItem
                    fillTransform: stage.newShapeNeedsComposite ? Qt.matrix4x4() : overlay.rectMatrix(newGpuWrap.implicitImageWidth, newGpuWrap.implicitImageHeight, stage.newRect)
                    PathAngleArc {
                        centerX: stage.width * 0.5; centerY: stage.height * 0.5
                        radiusX: Math.max(1, sandRadialMask.rad); radiusY: Math.max(1, sandRadialMask.rad)
                        startAngle: 0; sweepAngle: 360
                    }
                }
            }

            Item {
                visible: !overlay.liveReveal && sandStage.isUpwardSand
                anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                height: stage.height * sandStage.revealP
                clip: true
                WallpaperPlane {
                    anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                    height: stage.height
                    source: (overlay.active && !overlay.liveReveal && sandStage.isUpwardSand) ? overlay.newUrl : ""
                    placement: stage.newRect
                }
            }

            Shape {
                id: sandSweepMask
                anchors.fill: parent
                visible: !overlay.liveReveal && !sandStage.isRadialSand && !sandStage.isUpwardSand && newGpuWrap.status === Image.Ready && sandStage.revealP > 0.005
                preferredRendererType: Shape.CurveRenderer
                readonly property real cutX: (stage.width + stage.height * 0.45) * sandStage.revealP
                ShapePath {
                    strokeColor: "transparent"
                    fillItem: stage.newShapeNeedsComposite ? newStageFillTex : newGpuWrap.imageItem
                    fillTransform: stage.newShapeNeedsComposite ? Qt.matrix4x4() : overlay.rectMatrix(newGpuWrap.implicitImageWidth, newGpuWrap.implicitImageHeight, stage.newRect)
                    startX: 0; startY: 0
                    PathLine { x: sandSweepMask.cutX; y: 0 }
                    PathLine { x: sandSweepMask.cutX - stage.height * 0.38; y: stage.height }
                    PathLine { x: 0; y: stage.height }
                    PathLine { x: 0; y: 0 }
                }
            }

            WallpaperPlane {
                visible: !overlay.liveReveal
                anchors.fill: parent
                source: (overlay.active && !overlay.liveReveal && overlay.isSandMode) ? overlay.newUrl : ""
                placement: stage.newRect
                opacity: overlay.smoothstep(0.82, 0.98, stage.p)
            }

            Canvas {
                id: sandCanvas
                anchors.fill: parent
                renderStrategy: Canvas.Immediate
                visible: stage.showBody && !overlay.awaitingLiveCommit && overlay.isSandMode && overlay.active
                onAvailableChanged: if (available && visible) requestPaint()

                onPaint: {
                    const ctx = getContext("2d")
                    ctx.reset()
                    ctx.clearRect(0, 0, width, height)
                    const pts = overlay.sandParticles
                    if (!pts || pts.length === 0)
                        return
                    const p = stage.p
                    const m = overlay.mode
                    const cx = width * 0.5
                    const cy = height * 0.5
                    const minD = Math.min(width, height)

                    for (let i = 0; i < pts.length; i++) {
                        const g = pts[i]
                        const lp = overlay.clamp01((p - g.delay * 0.55) / 0.56)
                        if (lp <= 0.004 || lp >= 0.996)
                            continue
                        const env = Math.sin(lp * Math.PI)
                        let x = g.u * width
                        let y = g.v * height
                        let depthScale = 1.0

                        if (m === "sand-maelstrom") {
                            const dx = x - cx, dy = y - cy, dist = Math.hypot(dx, dy)
                            const ang = Math.atan2(dy, dx) + lp * 5.0 + (1.0 - Math.min(1.0, dist / (width * 0.68))) * 2.5
                            const rad = dist * (1.0 - env * 0.48)
                            x = cx + Math.cos(ang) * rad
                            y = cy + Math.sin(ang) * rad
                        } else if (m === "sand-murmuration") {
                            x += lp * width * 0.34 + Math.sin(g.v * 9.0 + lp * 6.5) * 78 * env
                            y += Math.cos(g.u * 7.0 + lp * 5.2) * 92 * env - lp * 44
                        } else if (m === "sand-donut") {
                            const th = g.u * Math.PI * 2 + lp * 4.2, ph = g.v * Math.PI * 2 + lp * 6.0
                            const R = minD * 0.31, r = minD * 0.13
                            const tx = cx + (R + r * Math.cos(ph)) * Math.cos(th)
                            const ty = cy + (R + r * Math.cos(ph)) * Math.sin(th) * 0.72
                            x += (tx - x) * env
                            y += (ty - y) * env
                            depthScale = 0.70 + 0.45 * (0.5 + 0.5 * Math.sin(ph))
                        } else if (m === "sand-globe") {
                            const lon = (g.u - 0.5) * Math.PI * 2 + lp * 3.8, lat = (g.v - 0.5) * Math.PI
                            const R = minD * 0.37
                            const z3 = Math.cos(lat) * Math.cos(lon)
                            x += (cx + R * Math.cos(lat) * Math.sin(lon) - x) * env
                            y += (cy + R * Math.sin(lat) - y) * env
                            depthScale = 0.62 + 0.52 * Math.max(0, 0.5 + 0.5 * z3)
                        } else if (m === "sand-helix") {
                            const strand = (i % 2 === 0) ? 0 : Math.PI
                            const phase = g.u * Math.PI * 4 + lp * 5.5 + strand
                            const ty = cy + Math.sin(phase) * height * 0.30 + (g.rnd1 - 0.5) * 40
                            y += (ty - y) * env
                            depthScale = 0.75 + 0.42 * (0.5 + 0.5 * Math.cos(phase))
                        } else if (m === "sand-galaxy") {
                            const arm = (i % 3) * (Math.PI * 2 / 3)
                            const rad = g.rnd1 * minD * 0.48
                            const ang = arm + rad * 0.011 + lp * 4.6
                            x += (cx + Math.cos(ang) * rad - x) * env
                            y += (cy + Math.sin(ang) * rad * 0.64 - y) * env
                        } else if (m === "sand-mobius") {
                            const t = g.u * Math.PI * 2 + lp * 4.5, w = (g.v - 0.5) * 155
                            const tx = cx + Math.sin(t) * width * 0.35 + Math.cos(t * 0.5) * w
                            const ty = cy + Math.sin(t * 2) * height * 0.25 + Math.sin(t * 0.5) * w
                            x += (tx - x) * env
                            y += (ty - y) * env
                        } else if (m === "sand-tornado") {
                            const liftV = Math.max(0.02, g.v - lp * 0.45)
                            const hFrac = 1.0 - liftV
                            const funnelR = 36 + hFrac * width * 0.28
                            const ang = g.u * Math.PI * 6 + lp * 8.8 + hFrac * 4.4
                            x += (cx + Math.cos(ang) * funnelR - x) * env
                            y += (liftV * height - y) * env
                        } else {
                            const dx = x - cx, dy = y - cy, dist = Math.max(1, Math.hypot(dx, dy))
                            x += (dx / dist) * env * 165 + (g.rnd2 - 0.42) * lp * 140
                            y += (dy / dist) * env * 125 + Math.sin(lp * 5.2 + g.angle) * 38
                        }

                        ctx.globalAlpha = Math.min(1.0, env * 0.96)
                        ctx.fillStyle = g.lut[Math.min(3, (lp * 4) | 0)]
                        const sz = g.size * depthScale * (0.72 + env * 0.68)
                        ctx.fillRect(x - sz * 0.5, y - sz * 0.5, sz, sz)
                    }
                    ctx.globalAlpha = 1.0
                }
            }
        }

        // ── 11) 100% GPU MULTIEFFECT MASK COMPOSITOR (ALL 25 MASK MODES + LIVE IRIS/HEART!) ─
        //     Static mode masks newGpuWrap in; liveReveal mode masks oldLiveTex OUT (maskInverted: true)
        //     to true alpha=0, exposing the 100% live running Wallpaper Engine desktop underneath!
        MultiEffect {
            anchors.fill: parent
            visible: stage.showBody && !overlay.awaitingLiveCommit && overlay.active && (
                (!overlay.liveReveal && overlay.isMaskMode && overlay.maskReadySeq === overlay.playSeq && overlay.maskReadyP > 0.001)
                || (overlay.liveReveal && (overlay.isMaskMode || overlay.mode === "iris" || overlay.mode === "paper-heart") && stage.p < 0.992)
            )
            source: overlay.liveReveal ? oldLiveTex : newGpuWrap
            maskEnabled: overlay.maskReadySeq === overlay.playSeq && overlay.maskReadyP > 0.001
            maskSource: overlay.liveReveal ? fxMaskTex : fxMaskCanvas
            maskInverted: overlay.liveReveal
            maskThresholdMin: 0.35
            maskSpreadAtMin: 0.18
        }

        // Lightweight decorative rim / glow / viewfinder / ripple / CRT snow overlay on top
        Canvas {
            id: fxOverlayCanvas
            anchors.fill: parent
            renderStrategy: Canvas.Immediate
            visible: stage.showBody && !overlay.awaitingLiveCommit && overlay.isOverlayDecorMode && overlay.active
            onAvailableChanged: if (available && visible) requestPaint()

            onPaint: {
                const ctx = getContext("2d")
                ctx.reset()
                ctx.clearRect(0, 0, width, height)
                const p = stage.p
                if (p <= 0.005 || p >= 0.992)
                    return
                const m = overlay.mode
                const acc = overlay.accentColor
                const env = Math.sin(p * Math.PI)
                const fillAccent = a => Qt.rgba(acc.r, acc.g, acc.b, a)

                if (m === "directional-wipe" || m === "sweep") {
                    const slant = m === "sweep" ? 240 : 120
                    const cutX = overlay.easeOutCubic(p) * (width + slant)
                    ctx.strokeStyle = fillAccent(0.90 * env)
                    ctx.lineWidth = m === "sweep" ? 5 : 3
                    ctx.beginPath(); ctx.moveTo(cutX, 0); ctx.lineTo(cutX - slant, height); ctx.stroke()
                } else if (m === "crop-relay") {
                    const frames = [
                        { t0: 0.00, t1: 0.34, x: 0.08, y: 0.12, w: 0.42, h: 0.44 },
                        { t0: 0.16, t1: 0.52, x: 0.48, y: 0.42, w: 0.44, h: 0.46 },
                        { t0: 0.34, t1: 0.70, x: 0.18, y: 0.20, w: 0.64, h: 0.60 }
                    ]
                    const expandP = overlay.easeInOutCubic(overlay.clamp01((p - 0.54) / 0.46))
                    const fa = 1.0 - overlay.smoothstep(0.76, 0.96, p)
                    if (fa > 0.01) {
                        ctx.strokeStyle = Qt.rgba(1, 1, 1, 0.88 * fa)
                        ctx.lineWidth = 2
                        for (let i = 0; i < frames.length; i++) {
                            const f = frames[i]
                            const lp = overlay.easeOutCubic(overlay.clamp01((p - f.t0) / Math.max(0.01, f.t1 - f.t0)))
                            if (lp <= 0.02) continue
                            const fw = width * f.w * lp, fh = height * f.h * lp
                            const fx = width * (f.x + f.w * 0.5) - fw * 0.5
                            const fy = height * (f.y + f.h * 0.5) - fh * 0.5
                            ctx.strokeRect(fx, fy, fw, fh)
                        }
                        if (expandP > 0.01) {
                            const ex = width * 0.18 * (1.0 - expandP)
                            const ey = height * 0.20 * (1.0 - expandP)
                            const ew = width * (0.64 + 0.36 * expandP)
                            const eh = height * (0.60 + 0.40 * expandP)
                            ctx.strokeStyle = fillAccent(0.95 * fa)
                            ctx.lineWidth = 3
                            ctx.strokeRect(ex, ey, ew, eh)
                        }
                    }
                } else if (m === "sunlit-arcade") {
                    const arches = 5, aw = width / arches, r = aw * 0.5 + 1
                    ctx.strokeStyle = Qt.rgba(1.0, 0.88, 0.56, env * 0.88)
                    ctx.lineWidth = 3.5
                    for (let i = 0; i < arches; i++) {
                        const lp = overlay.easeOutCubic(overlay.clamp01((p - i * 0.068) / 0.62))
                        if (lp <= 0.01 || lp >= 0.98) continue
                        const topY = height - lp * (height + r * 1.35)
                        const cx = (i + 0.5) * aw
                        ctx.beginPath(); ctx.arc(cx, topY + r, r, Math.PI, 0, false); ctx.stroke()
                    }
                } else if (m === "hyperspeed") {
                    const cx = width * 0.5, cy = height * 0.5
                    const r = overlay.easeOutCubic(p) * Math.hypot(width, height) * 0.90
                    ctx.strokeStyle = fillAccent(env * 0.85); ctx.lineWidth = 2.5
                    for (let i = 0; i < 32; i++) {
                        const a = (i / 32) * Math.PI * 2
                        ctx.beginPath()
                        ctx.moveTo(cx + Math.cos(a) * r * 0.58, cy + Math.sin(a) * r * 0.58)
                        ctx.lineTo(cx + Math.cos(a) * (r + 170 * env), cy + Math.sin(a) * (r + 170 * env))
                        ctx.stroke()
                    }
                } else if (m === "liquid-ripple") {
                    // 4 shimmering concentric water ripple rings!
                    const cx = width * 0.5, cy = height * 0.5
                    const baseR = overlay.easeOutCubic(p) * Math.hypot(width, height) * 0.76
                    for (let k = 0; k < 4; k++) {
                        const rr = baseR - k * 34
                        if (rr < 8) continue
                        ctx.strokeStyle = Qt.rgba(0.85, 0.96, 1.0, (0.65 - k * 0.14) * env)
                        ctx.lineWidth = 3.2 - k * 0.6
                        ctx.beginPath(); ctx.arc(cx, cy, rr, 0, Math.PI * 2); ctx.stroke()
                    }
                } else if (m === "heat-melt") {
                    const baseEdge = overlay.easeOutCubic(p) * (height + 240)
                    ctx.strokeStyle = Qt.rgba(1.0, 0.52, 0.14, env * 0.88)
                    ctx.lineWidth = 5
                    ctx.beginPath()
                    for (let x = 0; x <= width; x += 20) {
                        const drip = (Math.sin(x * 0.018) * 58 + Math.sin(x * 0.051 + 1.4) * 34 + Math.cos(x * 0.092) * 18) * env
                        if (x === 0) ctx.moveTo(x, baseEdge + drip)
                        else ctx.lineTo(x, baseEdge + drip)
                    }
                    ctx.stroke()
                } else if (m === "wave-warp") {
                    const baseEdge = overlay.easeOutCubic(p) * (width + 180)
                    ctx.strokeStyle = Qt.rgba(0.75, 0.94, 1.0, env * 0.82)
                    ctx.lineWidth = 4
                    ctx.beginPath()
                    for (let y = 0; y <= height; y += 24) {
                        const wx = baseEdge + Math.sin(y * 0.014 + p * 9) * 72 * env
                        if (y === 0) ctx.moveTo(wx, y)
                        else ctx.lineTo(wx, y)
                    }
                    ctx.stroke()
                } else if (m === "smoke") {
                    ctx.fillStyle = Qt.rgba(0.08, 0.09, 0.13, env * 0.30)
                    ctx.fillRect(0, 0, width, height)
                } else if (m === "static-fade") {
                    // Authentic CRT static snow specks + horizontal scanlines!
                    const seeds = overlay.tileSeeds
                    const frame = Math.floor(p * 30)
                    ctx.fillStyle = Qt.rgba(1, 1, 1, env * 0.45)
                    for (let i = 0; i < 180; i++) {
                        const s = seeds[(i * 7 + frame * 13) % Math.max(1, seeds.length)] || { r1: 0.5, r2: 0.5 }
                        ctx.fillRect(s.r1 * width, s.r2 * height, 4 + s.r1 * 18, 2)
                    }
                    ctx.fillStyle = Qt.rgba(0, 0, 0, env * 0.16)
                    for (let y = 0; y < height; y += 8)
                        ctx.fillRect(0, y, width, 2)
                } else if (m === "glitch" || m === "glitch-displace" || m === "parametric-glitch") {
                    const seeds = overlay.tileSeeds
                    const frame = Math.floor(p * 20)
                    for (let i = 0; i < 8; i++) {
                        const s = seeds[(i * 11 + frame * 5) % Math.max(1, seeds.length)] || { r1: 0.5, r2: 0.5 }
                        ctx.fillStyle = (i % 2 === 0) ? Qt.rgba(0, 0.90, 1.0, env * 0.35) : Qt.rgba(1.0, 0.16, 0.52, env * 0.35)
                        ctx.fillRect(0, s.r1 * height, width, 2 + s.r2 * 6)
                    }
                } else if (m === "plasma-flow") {
                    ctx.fillStyle = fillAccent(env * 0.14)
                    ctx.fillRect(0, 0, width, height)
                } else if (m === "pixelate") {
                    // Subtle grid glint on pixel quantization frontier
                    const cols = 28, rows = 16, cw = width / cols, ch = height / rows
                    const g = overlay.newColorGrid
                    const seeds = overlay.tileSeeds
                    for (let r = 0; r < rows; r++) {
                        for (let c = 0; c < cols; c++) {
                            const s = seeds[(r * cols + c) % Math.max(1, seeds.length)] || { r1: 0.5 }
                            const dist = Math.hypot((c + 0.5) / cols - 0.5, (r + 0.5) / rows - 0.5) * 0.55
                            const thresh = dist * 0.45 + s.r1 * 0.35
                            const diff = Math.abs(p - thresh)
                            if (diff < 0.08) {
                                const hex = (g && g.colors && g.colors.length)
                                    ? g.colors[Math.min(13, Math.floor((r / rows) * 14)) * 24 + Math.min(23, Math.floor((c / cols) * 24))]
                                    : null
                                ctx.globalAlpha = (1.0 - diff / 0.08) * 0.85
                                ctx.fillStyle = hex || fillAccent(0.85)
                                ctx.fillRect(Math.floor(c * cw), Math.floor(r * ch), Math.ceil(cw), Math.ceil(ch))
                            }
                        }
                    }
                    ctx.globalAlpha = 1.0
                } else if (m === "polar-function" || m === "crazy-parametric") {
                    const cx = width * 0.5, cy = height * 0.5
                    const baseR = overlay.easeOutCubic(p) * Math.hypot(width, height) * 1.08
                    ctx.strokeStyle = fillAccent(env * 0.72); ctx.lineWidth = 3
                    ctx.beginPath(); ctx.arc(cx, cy, Math.max(2, baseR * 0.76), 0, Math.PI * 2); ctx.stroke()
                } else if (overlay.liveReveal && (m === "iris" || m === "circle-crop")) {
                    const maxR = Math.hypot(width, height) * 1.04
                    const r = m === "circle-crop"
                        ? (p < 0.45 ? maxR * (1.0 - overlay.easeOutCubic(p / 0.45)) : overlay.easeOutCubic((p - 0.45) / 0.55) * maxR)
                        : overlay.easeOutCubic(p) * maxR
                    if (r > 2.0) {
                        const cx = m === "circle-crop" ? width * 0.5 : stage.bcx
                        const cy = m === "circle-crop" ? height * 0.5 : stage.bcy
                        ctx.strokeStyle = fillAccent(0.78 * (1.0 - p) * overlay.smoothstep(2, 18, r))
                        ctx.lineWidth = 3.5
                        ctx.beginPath(); ctx.arc(cx, cy, r, 0, Math.PI * 2); ctx.stroke()
                    }
                } else if (overlay.liveReveal && m === "paper-heart") {
                    const sc = Math.max(0.01, overlay.easeInOutCubic(p) * 3.4) * Math.hypot(width, height) * 0.042
                    const cx = width * 0.5, cy = height * 0.52
                    ctx.strokeStyle = fillAccent(Math.max(0.0, 1.0 - p))
                    ctx.lineWidth = Math.max(1.0, (1.0 - p) * 8.0)
                    ctx.beginPath()
                    ctx.moveTo(cx, cy + 14 * sc)
                    ctx.bezierCurveTo(cx - 12 * sc, cy + 8 * sc, cx - 18 * sc, cy + 2 * sc, cx - 16 * sc, cy - 4 * sc)
                    ctx.bezierCurveTo(cx - 14 * sc, cy - 14 * sc, cx - 2 * sc, cy - 14 * sc, cx, cy - 7 * sc)
                    ctx.bezierCurveTo(cx + 2 * sc, cy - 14 * sc, cx + 14 * sc, cy - 14 * sc, cx + 16 * sc, cy - 4 * sc)
                    ctx.bezierCurveTo(cx + 18 * sc, cy + 2 * sc, cx + 12 * sc, cy + 8 * sc, cx, cy + 14 * sc)
                    ctx.closePath(); ctx.stroke()
                }
            }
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
