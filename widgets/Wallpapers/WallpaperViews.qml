pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Effects
import QtQuick.Layouts
import QtQuick.Shapes

// ALL 11 Desktop Preview Styles floating directly on the unblurred transparent desktop,
// driven by cyclic persistent delegate pools + SpringAnimation cameras for silky 60fps
// continuous motion (zero slot-teleporting, zero texture-flush flicker, exact geometry hit-tests):
//   - "slices":     skwd-wall skewed parallelogram accordion strip
//   - "carousel":   straight rounded pill-sliver accordion dock
//   - "radial":     100% GAPLESS full-360° infinite rotating pie-slice wheel & right hub
//   - "hex":        floating honeycomb hexagon grid with smooth row camera & optional arc
//   - "wall":       borderless floating 16:9 wallpaper grid with smooth vertical scroll
//   - "mosaic":     true Sutherland-Hodgman Voronoi polygon mosaic with C1-smooth spotlight
//   - "coverflow":  smooth 3D perspective carousel with continuous tanh angle curve
//   - "depth":      skwd-wall logarithmic receding depth row with card parallax
//   - "hand":       skwd-wall fanned 3D playing-card arch with pointer tilt
//   - "sandy":      skwd-wall hero showcase above skewed thumbnail filmstrip
//   - "collection": skwd-wall tilted 3D vertical card stack
Item {
    id: views

    required property var wallpapers
    required property var items
    property int selectedIndex: 0
    property string viewMode: "slices" // "slices" | "carousel" | "radial" | "hex" | "wall" | "mosaic" | "coverflow" | "depth" | "hand" | "sandy" | "collection"
    property string currentWallpaperNorm: ""
    property bool activeVisible: true
    property bool stageMounted: true
    property bool desktopMode: true
    property bool opening: false

    // skwd-wall customizable geometry
    property int sliceSkew: 28
    property bool sliceRoundCorners: true
    property string slicePreset: "M" // "XS" | "S" | "M" | "L" | "XL"
    property int hexRadius: 108
    property bool hexArc: true

    signal selectIndex(int idx)
    signal hoverIndex(int idx)
    signal activateItem(var item)
    signal openContextMenu(var item, real sx, real sy)
    signal loadMoreNeeded()
    signal backgroundClicked()

    readonly property real dpr: Math.max(1.0, Screen.devicePixelRatio || 1.0)
    readonly property int totalCount: items ? items.length : 0
    readonly property int safeIndex: totalCount > 0 ? Math.max(0, Math.min(totalCount - 1, selectedIndex)) : -1
    readonly property var activeItem: (safeIndex >= 0 && items && safeIndex < items.length) ? items[safeIndex] : null

    readonly property bool cameraMoving: {
        if (!activeVisible || !stageMounted || totalCount <= 0)
            return false
        if (viewMode === "slices" || viewMode === "carousel")
            return Math.abs(safeIndex - slicesStage.scrollPos) > 0.012
        if (viewMode === "radial")
            return Math.abs(radialStage.targetScrollIdx - radialStage.scrollPos) > 0.012
        if (viewMode === "hex")
            return Math.abs(hexStage.targetTopRow - hexStage.scrollRow) > 0.012
        if (viewMode === "wall")
            return Math.abs(wallStage.targetTopRow - wallStage.scrollRow) > 0.012
        if (viewMode === "mosaic")
            return Math.abs(safeIndex - mosaicStage.scrollPos) > 0.012
        if (viewMode === "coverflow")
            return Math.abs(safeIndex - coverStage.scrollPos) > 0.012
        if (viewMode === "depth")
            return Math.abs(safeIndex - depthStage.scrollPos) > 0.012
        if (viewMode === "hand")
            return Math.abs(safeIndex - handStage.scrollPos) > 0.012
        if (viewMode === "sandy")
            return Math.abs(safeIndex - sandyStage.scrollPos) > 0.012
        if (viewMode === "collection")
            return Math.abs(safeIndex - collectionStage.scrollPos) > 0.012
        if (viewMode === "orbit")
            return Math.abs(orbitStage.targetScrollIdx - orbitStage.scrollPos) > 0.012
        return false
    }

    property bool _scrollHold: false
    readonly property bool animPaused: !activeVisible || !stageMounted || opening || cameraMoving || _scrollHold
    property int animWave: 0

    Timer {
        id: scrollResumeTimer
        interval: 150
        repeat: false
        onTriggered: views._scrollHold = false
    }

    Timer {
        id: animWaveTimer
        interval: 45
        repeat: true
        onTriggered: {
            if (views.animPaused) {
                stop()
                views.animWave = 0
                return
            }
            if (views.animWave < 6)
                views.animWave++
            else
                stop()
        }
    }

    Component.onCompleted: {
        if (!animPaused) {
            animWave = 1
            animWaveTimer.restart()
        }
    }

    function markScrolling() {
        _scrollHold = true
        scrollResumeTimer.restart()
    }

    onAnimPausedChanged: {
        if (animPaused) {
            animWaveTimer.stop()
            animWave = 0
        } else {
            animWave = 1
            animWaveTimer.restart()
        }
    }

    onCameraMovingChanged: {
        if (cameraMoving) {
            _scrollHold = true
            scrollResumeTimer.stop()
        } else if (_scrollHold) {
            scrollResumeTimer.restart()
        }
    }

    readonly property string radialSourceLabel: {
        const picked = Array.isArray(wallpapers.desktopSources) ? wallpapers.desktopSources : []
        if (picked.length === 0 || wallpapers.desktopSourcesAllOn())
            return qsTr("ALL WALLPAPERS")
        if (picked.length === 1) {
            const id = picked[0]
            if (id === "we") return qsTr("INSTALLED WE")
            if (id === "favorites") return qsTr("FAVORITES")
            if (id === "gallery") return qsTr("GALLERY")
            if (id === "wallhaven") return qsTr("WALLHAVEN")
            if (id === "we_workshop") return qsTr("WE TRENDING")
            return String(id).toUpperCase()
        }
        if (picked.length === 2) {
            const shortOf = id => id === "we" ? qsTr("WE")
                : id === "favorites" ? qsTr("FAV")
                : id === "gallery" ? qsTr("GAL")
                : id === "wallhaven" ? qsTr("WH")
                : id === "we_workshop" ? qsTr("TREND")
                : String(id).toUpperCase()
            return shortOf(picked[0]) + " · " + shortOf(picked[1])
        }
        return qsTr("%1 SOURCES").arg(picked.length)
    }

    onViewModeChanged: {
        _scrollHold = false
        scrollResumeTimer.stop()
    }

    onActiveVisibleChanged: {
        if (!activeVisible) {
            _scrollHold = false
            scrollResumeTimer.stop()
        }
    }

    readonly property real stripBottomY: {
        if (viewMode === "slices" || viewMode === "carousel")
            return Math.round((height + slicesStage.stripH) * 0.5)
        if (viewMode === "coverflow")
            return Math.round((height + coverStage.cardH) * 0.5)
        if (viewMode === "hex")
            return Math.min(height - 64, Math.round(hexStage.originY + hexStage.gridH + (hexArc ? 34 : 8)))
        if (viewMode === "wall")
            return Math.min(height - 64, Math.round(wallStage.originY + wallStage.gridH + 8))
        if (viewMode === "mosaic")
            return Math.min(height - 64, Math.round(mosaicStage.boxY + mosaicStage.boxH + 8))
        if (viewMode === "depth")
            return Math.min(height - 64, Math.round((height + depthStage.cardH) * 0.5))
        if (viewMode === "hand")
            return Math.min(height - 64, Math.round(handStage.baseY + handStage.cardH * 0.5 + handStage.archPx * 0.72))
        if (viewMode === "sandy")
            return Math.min(height - 64, Math.round(sandyStage.stripBottomY + 2))
        if (viewMode === "collection")
            return Math.min(height - 64, Math.round(collectionStage.stackBottomY + 8))
        if (viewMode === "orbit")
            return Math.min(height - 64, Math.round(orbitStage.orbitBottomY))
        return height - 76
    }

    function decodeSize(logicalW: int, logicalH: int): size {
        return Qt.size(
            Math.min(2560, Math.max(64, Math.round(logicalW * dpr))),
            Math.min(1440, Math.max(64, Math.round(logicalH * dpr)))
        )
    }

    function clamp01(v: real): real {
        return Math.max(0.0, Math.min(1.0, v))
    }

    // Smooth C1 partition-of-unity weight: focusWeight(-f) + focusWeight(1-f) === 1 for f in [0,1]
    function focusWeight(u: real): real {
        const a = Math.abs(u)
        if (a >= 1.0)
            return 0.0
        const t = 1.0 - a
        return t * t * (3.0 - 2.0 * t)
    }

    function _revSuffix(obj: var): string {
        return (obj && obj.previewRev && obj.previewRev > 0) ? ("?v=" + obj.previewRev) : ""
    }

    function itemThumbUrl(it: var): string {
        if (!it)
            return ""
        if (it.hdPreviewPath && it.hdPreviewPath !== "")
            return wallpapers.pathToFileUrl(it.hdPreviewPath)
        if (it.kind === "we_workshop" || it.kind === "wallhaven")
            return it.fullUrl || it.thumbUrl || ""
        if (it.kind === "we" && (!it.path || it.path === ""))
            return it.thumbUrl || ""
        return wallpapers.pathToFileUrl(it.previewPath || it.path || "") + _revSuffix(it)
    }

    function itemFastThumbUrl(it: var): string {
        if (!it)
            return ""
        if (it.fastThumbPath && it.fastThumbPath !== "")
            return wallpapers.pathToFileUrl(it.fastThumbPath)
        if (it.hdPreviewPath && it.hdPreviewPath !== "")
            return wallpapers.pathToFileUrl(it.hdPreviewPath)
        if (it.kind === "we_workshop" || it.kind === "wallhaven")
            return it.thumbUrl || it.fullUrl || ""
        if (it.kind === "we" && (!it.path || it.path === ""))
            return it.thumbUrl || ""
        return wallpapers.pathToFileUrl(it.previewPath || it.path || "") + _revSuffix(it)
    }

    function itemIsLiveWe(it: var): bool {
        if (!it)
            return false
        return it.kind === "we" || it.kind === "we_workshop"
    }

    function itemAnimUrl(it: var): string {
        if (!it)
            return ""
        return wallpapers.weAnimUrlOf(it)
    }

    function itemIsAnimatedGif(it: var): bool {
        return itemAnimUrl(it) !== ""
    }

    function itemIsCurrent(it: var): bool {
        if (!it || currentWallpaperNorm === "")
            return false
        if (it.kind === "wallhaven") {
            const sp = wallpapers.normalizePath(wallpapers.whSavedPath(it))
            return currentWallpaperNorm === sp
        }
        if (it.kind === "we_workshop") {
            const inst = wallpapers.findInstalledWeByWorkshopId(it.wsId)
            return inst !== null && wallpapers.normalizePath(inst.path) === currentWallpaperNorm
        }
        return it.norm !== "" && it.norm === currentWallpaperNorm
    }

    function itemBadgeText(it: var): string {
        if (!it)
            return ""
        if (it.kind === "we")
            return it.weType ? (`WE · ${String(it.weType).toUpperCase()}`) : "WE"
        if (it.kind === "we_workshop")
            return it.weType ? (`TRENDING · ${String(it.weType).toUpperCase()}`) : "TRENDING"
        if (it.kind === "wallhaven")
            return it.resolution ? (`HOT · ${it.resolution}`) : "WALLHAVEN"
        return "GALLERY"
    }

    function coverMatrix(iw: real, ih: real, tw: real, th: real): matrix4x4 {
        return coverMatrixRect(iw, ih, 0, 0, tw, th)
    }

    function coverMatrixParallax(iw: real, ih: real, tw: real, th: real, parallaxNorm: real): matrix4x4 {
        if (iw <= 0 || ih <= 0 || tw <= 0 || th <= 0)
            return Qt.matrix4x4()
        const sc = Math.max((tw * dpr) / iw, (th * dpr) / ih)
        const drawnW = (iw / dpr) * sc
        const drawnH = (ih / dpr) * sc
        const extraX = Math.max(0.0, (drawnW - tw) * 0.5)
        const shiftX = Math.max(-extraX, Math.min(extraX, parallaxNorm * extraX * 0.85))
        const ox = (tw - drawnW) * 0.5 + shiftX
        const oy = (th - drawnH) * 0.5
        return Qt.matrix4x4(
            sc, 0, 0, ox,
            0, sc, 0, oy,
            0, 0, 1, 0,
            0, 0, 0, 1
        )
    }

    function coverMatrixRect(iw: real, ih: real, rx: real, ry: real, rw: real, rh: real): matrix4x4 {
        if (iw <= 0 || ih <= 0 || rw <= 0 || rh <= 0)
            return Qt.matrix4x4()
        const sc = Math.max((rw * dpr) / iw, (rh * dpr) / ih)
        const ox = rx + (rw - (iw / dpr) * sc) * 0.5
        const oy = ry + (rh - (ih / dpr) * sc) * 0.5
        return Qt.matrix4x4(
            sc, 0, 0, ox,
            0, sc, 0, oy,
            0, 0, 1, 0,
            0, 0, 0, 1
        )
    }

    function stepBy(delta: int) {
        if (totalCount <= 0)
            return
        let next = safeIndex + delta
        if (viewMode === "radial" && totalCount > 1) {
            next = ((next % totalCount) + totalCount) % totalCount
            radialStage.stepVirtualBy(delta)
        } else if (viewMode === "orbit" && totalCount > 1) {
            next = ((next % totalCount) + totalCount) % totalCount
            orbitStage.stepVirtualBy(delta)
        } else {
            next = Math.max(0, Math.min(totalCount - 1, next))
        }
        if (next !== safeIndex)
            selectIndex(next)
        if (next >= totalCount - 8)
            loadMoreNeeded()
    }

    property real _wheelAccum: 0
    property double _wheelLastMs: 0
    function handleWheel(event: var, stepUnits: int) {
        const dy = event.angleDelta.y !== 0 ? event.angleDelta.y : event.angleDelta.x
        if (dy === 0)
            return
        const now = Date.now()
        if (now - _wheelLastMs > 220 || (_wheelAccum !== 0 && ((_wheelAccum > 0) !== (dy > 0))))
            _wheelAccum = 0
        _wheelLastMs = now
        _wheelAccum += dy
        const threshold = 90
        while (Math.abs(_wheelAccum) >= threshold) {
            const dir = _wheelAccum < 0 ? 1 : -1
            _wheelAccum -= (dir < 0 ? threshold : -threshold)
            markScrolling()
            stepBy(dir * stepUnits)
        }
        event.accepted = true
    }

    // ── Reusable HiDPI Rounded Card Renderer (direct Image -> ShapePath.fillItem, MultiEffect HD Anim) ─
    component RoundedCardMedia: Item {
        id: rcm

        property var itemData: null
        property bool focused: false
        property bool allowHiRes: true
        property bool allowAnim: true
        property bool activeStage: true
        property int animTier: 1
        property real radius: 14
        property color borderColor: Qt.alpha("#FFFFFF", 0.22)
        property real borderWidth: 1
        property real dimOpacity: 0
        property real parallaxX: 0
        property int decodeW: 720
        property int decodeH: 405

        readonly property string animSource: itemData ? views.itemAnimUrl(itemData) : ""
        readonly property bool isGif: allowAnim && animSource !== ""
        readonly property string imgSource: itemData ? views.itemThumbUrl(itemData) : ""
        readonly property string fastSource: itemData ? views.itemFastThumbUrl(itemData) : ""

        Rectangle {
            anchors.fill: parent
            radius: rcm.radius
            color: "#0C101A"
        }

        // Permanent invariant fast thumbnail — never flushes texture on focus change!
        Image {
            id: fastImg
            visible: false
            source: rcm.fastSource
            sourceSize: views.decodeSize(rcm.decodeW, rcm.decodeH)
            smooth: true
            asynchronous: true
            cache: true
        }

        Shape {
            anchors.fill: parent
            opacity: fastImg.status === Image.Ready ? 1.0 : 0.0
            visible: opacity > 0.004
            preferredRendererType: Shape.CurveRenderer
            Behavior on opacity { enabled: !views.opening; NumberAnimation { duration: 75; easing.type: Easing.OutCubic } }

            ShapePath {
                strokeColor: "transparent"
                fillItem: fastImg
                fillTransform: views.coverMatrixParallax(fastImg.implicitWidth, fastImg.implicitHeight, rcm.width, rcm.height, rcm.parallaxX)
                PathRectangle { width: rcm.width; height: rcm.height; radius: rcm.radius }
            }
        }

        // Full-res HD upgrade on focus
        Image {
            id: hiImg
            visible: false
            source: (rcm.focused && rcm.allowHiRes && rcm.imgSource !== "") ? rcm.imgSource : ""
            sourceSize: views.decodeSize(1600, 900)
            smooth: true
            asynchronous: true
            cache: true
        }

        Shape {
            anchors.fill: parent
            opacity: (hiImg.status === Image.Ready && hiImg.source.toString() !== "") ? 1.0 : 0.0
            visible: opacity > 0.004
            preferredRendererType: Shape.CurveRenderer
            Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

            ShapePath {
                strokeColor: "transparent"
                fillItem: hiImg
                fillTransform: views.coverMatrixParallax(hiImg.implicitWidth, hiImg.implicitHeight, rcm.width, rcm.height, rcm.parallaxX)
                PathRectangle { width: rcm.width; height: rcm.height; radius: rcm.radius }
            }
        }

        // Live animated WebP playback via MultiEffect mask (staggered activation on settle; drops FBOs while scrolling/hidden!)
        Loader {
            id: rcmAnimLoader
            readonly property bool stageOn: views.activeVisible && rcm.activeStage && rcm.isGif && rcm.animSource !== ""
            readonly property bool waveHit: !views.animPaused && views.animWave >= rcm.animTier
            property bool animMounted: false
            anchors.fill: parent
            active: stageOn && animMounted
            onStageOnChanged: animMounted = stageOn && waveHit
            onWaveHitChanged: if (stageOn && waveHit && !animMounted) animMounted = true
            Component.onCompleted: if (stageOn && waveHit) animMounted = true
            sourceComponent: Item {
                id: rcmAnimRoot
                anchors.fill: parent

                property string latchedSrc: ""
                readonly property bool waveReady: !views.animPaused && views.animWave >= rcm.animTier
                function syncSrc() {
                    if (waveReady && latchedSrc !== rcm.animSource)
                        latchedSrc = rcm.animSource
                }
                Component.onCompleted: syncSrc()
                onWaveReadyChanged: syncSrc()
                Connections {
                    target: rcm
                    function onAnimSourceChanged() { rcmAnimRoot.syncSrc() }
                }

                readonly property bool animActive: views.activeVisible
                    && rcm.activeStage
                    && waveReady
                    && latchedSrc !== ""
                    && latchedSrc === rcm.animSource

                Item {
                    id: rcmAnimWrap
                    anchors.fill: parent
                    visible: false
                    layer.enabled: rcmAnimRoot.animActive
                    layer.smooth: true
                    layer.textureSize: Qt.size(
                        Math.min(1280, Math.max(320, Math.round(rcm.width * views.dpr))),
                        Math.min(720, Math.max(180, Math.round(rcm.height * views.dpr)))
                    )
                    AnimatedImage {
                        id: rcmAnimImg
                        property bool hasAnimated: false
                        anchors.fill: parent
                        source: rcmAnimRoot.latchedSrc
                        fillMode: Image.PreserveAspectCrop
                        playing: rcmAnimRoot.animActive
                        smooth: true
                        asynchronous: true
                        cache: false
                        onSourceChanged: hasAnimated = false
                        onCurrentFrameChanged: if (currentFrame > 0) hasAnimated = true
                    }
                }
                Item {
                    id: rcmMaskWrap
                    anchors.fill: parent
                    visible: false
                    layer.enabled: rcmAnimRoot.animActive
                    layer.smooth: true
                    layer.textureSize: Qt.size(
                        Math.min(1280, Math.max(256, Math.round(rcm.width * views.dpr))),
                        Math.min(720, Math.max(144, Math.round(rcm.height * views.dpr)))
                    )
                    Shape {
                        anchors.fill: parent
                        preferredRendererType: Shape.CurveRenderer
                        ShapePath {
                            strokeColor: "transparent"
                            fillColor: "#FFFFFF"
                            PathRectangle { width: rcm.width; height: rcm.height; radius: rcm.radius }
                        }
                    }
                }
                MultiEffect {
                    anchors.fill: parent
                    source: rcmAnimWrap.layer.enabled ? rcmAnimWrap : null
                    maskEnabled: rcmMaskWrap.layer.enabled
                    maskSource: rcmMaskWrap.layer.enabled ? rcmMaskWrap : null
                    maskThresholdMin: 0.5
                    maskSpreadAtMin: 1.0
                    opacity: (rcmAnimRoot.animActive && rcmAnimImg.status === AnimatedImage.Ready && (rcmAnimImg.frameCount > 1 || rcmAnimImg.hasAnimated)) ? 1.0 : 0.0
                    visible: rcmAnimRoot.animActive && rcmAnimWrap.layer.enabled && rcmMaskWrap.layer.enabled && opacity > 0.004
                    Behavior on opacity { enabled: rcmAnimRoot.animActive; NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                }
            }
        }

        Rectangle {
            anchors.fill: parent
            radius: rcm.radius
            color: Qt.rgba(0, 0, 0, rcm.dimOpacity)
            border.width: rcm.borderWidth
            border.color: rcm.borderColor
            Behavior on color { ColorAnimation { duration: 170; easing.type: Easing.OutCubic } }
            Behavior on border.color { ColorAnimation { duration: 170; easing.type: Easing.OutCubic } }
            Behavior on border.width { NumberAnimation { duration: 170; easing.type: Easing.OutCubic } }
        }
    }

    // ════════════════════════════════════════════════════════════════════════
    // 1) SKEWED SLICES & CAROUSEL DOCK ("slices" & "carousel")
    // ════════════════════════════════════════════════════════════════════════
    Item {
        id: slicesStage
        anchors.fill: parent
        visible: views.stageMounted && (views.viewMode === "slices" || views.viewMode === "carousel") && views.totalCount > 0
        clip: true

        property real scrollPos: Math.max(0, views.safeIndex)
        property bool _snapScroll: false
        property int hoveredIdx: -1
        readonly property int centerIdx: Math.round(scrollPos)

        Behavior on scrollPos {
            enabled: !slicesStage._snapScroll && slicesStage.visible && views.activeVisible
            SpringAnimation { spring: 4.8; damping: 0.42; epsilon: 0.002 }
        }

        function syncScroll(target: int, immediate: bool) {
            const t = Math.max(0, target)
            if (immediate || !visible || !views.activeVisible) {
                _snapScroll = true; scrollPos = t; _snapScroll = false
                return
            }
            if (Math.abs(t - scrollPos) > 7) {
                _snapScroll = true
                scrollPos = t - Math.sign(t - scrollPos) * 4
                _snapScroll = false
            }
            scrollPos = t
        }

        onVisibleChanged: {
            hoveredIdx = -1
            if (visible)
                syncScroll(views.safeIndex, true)
        }
        Connections {
            target: views
            function onSafeIndexChanged() { slicesStage.syncScroll(views.safeIndex, false) }
            function onItemsChanged() { slicesStage.syncScroll(views.safeIndex, true) }
            function onActiveVisibleChanged() { if (!views.activeVisible) slicesStage.hoveredIdx = -1 }
        }

        readonly property var presetDims: {
            if (views.slicePreset === "XS") return { h: 240, heroW: 426, sliverW: 50 }
            if (views.slicePreset === "S")  return { h: 310, heroW: 552, sliverW: 60 }
            if (views.slicePreset === "L")  return { h: 490, heroW: 870, sliverW: 80 }
            if (views.slicePreset === "XL") return { h: 560, heroW: 996, sliverW: 88 }
            return { h: 420, heroW: 746, sliverW: 68 } // M
        }
        readonly property real stripH: Math.max(220, Math.min(Math.round(height * 0.54), presetDims.h))
        readonly property real heroW: Math.max(400, Math.min(Math.round(width * 0.52), Math.round(stripH * 16 / 9)))
        readonly property real skewPx: views.viewMode === "carousel" ? 0 : Math.max(8, Math.min(60, views.sliceSkew))
        readonly property real slitPx: skewPx > 0.5 ? 8 : 10
        readonly property int sideSlots: Math.max(4, Math.min(7, Math.floor((width - heroW - 90) / Math.max(66, presetDims.sliverW * 2))))
        readonly property real sliverW: Math.max(50, Math.min(presetDims.sliverW, Math.floor((width - heroW - 110) / Math.max(2, sideSlots * 2))))
        readonly property int poolSize: sideSlots * 2 + 5

        function cardBodyW(u: real): real {
            return sliverW + (heroW - sliverW) * views.focusWeight(u)
        }

        function cardCenterX(u: real): real {
            const w = views.focusWeight(u)
            const sgn = u < 0 ? -1.0 : (u > 0 ? 1.0 : 0.0)
            const g = sgn * 0.5 * (1.0 - w)
            return width * 0.5 + u * (sliverW + slitPx) + (heroW - sliverW) * g
        }

        function hitTestSlice(mx: real, my: real): int {
            const topY = (height - stripH) * 0.5
            if (my < topY - 12 || my > topY + stripH + 6)
                return -1
            const c = centerIdx
            const half = Math.floor(poolSize / 2)
            let bestIdx = -1
            let bestZ = -1
            for (let d = -half; d <= half; d++) {
                const idx = c + d
                if (idx < 0 || idx >= views.totalCount)
                    continue
                const u = idx - scrollPos
                const f = views.focusWeight(u)
                const bw = cardBodyW(u)
                const cw = bw + skewPx
                const cx = cardCenterX(u)
                const lx = cx - cw * 0.5
                const cardTopY = topY - (idx === hoveredIdx ? 8.0 * (1.0 - f) : 0.0)
                const ly = my - cardTopY
                if (ly < 0 || ly > stripH)
                    continue
                const xL = lx + skewPx * (1.0 - ly / stripH)
                const xR = lx + cw - skewPx * (ly / stripH)
                if (mx >= xL && mx <= xR) {
                    const cz = Math.round(50 * f) + (idx === hoveredIdx ? 35 : (20 - Math.min(18, Math.round(Math.abs(u) * 2))))
                    if (cz > bestZ) {
                        bestZ = cz
                        bestIdx = idx
                    }
                }
            }
            return bestIdx
        }

        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: event => views.handleWheel(event, 1)
        }

        Repeater {
            model: slicesStage.visible ? slicesStage.poolSize : 0

            delegate: Item {
                id: slot
                required property int index

                // Single atomic binding prevents QML binding-diamond index glitches when centerIdx steps!
                readonly property int itemIdx: {
                    const c = slicesStage.centerIdx
                    const P = slicesStage.poolSize
                    const half = Math.floor(P / 2)
                    const cm = ((c % P) + P) % P
                    let d = ((index - cm) % P + P) % P
                    if (d > half) d -= P
                    return c + d
                }
                readonly property real relPos: itemIdx - slicesStage.scrollPos
                readonly property bool valid: itemIdx >= 0 && itemIdx < views.totalCount
                readonly property var itemData: valid ? views.items[itemIdx] : null
                readonly property real focusAmt: views.focusWeight(relPos)
                readonly property bool isCenter: itemIdx === views.safeIndex
                readonly property bool allowHiRes: !views.animPaused && Math.abs(relPos) < 0.32
                readonly property real sk: slicesStage.skewPx
                readonly property bool isCur: itemData ? views.itemIsCurrent(itemData) : false
                readonly property bool isHovered: valid && itemIdx === slicesStage.hoveredIdx
                property real hoverAmt: isHovered ? 1.0 : 0.0
                Behavior on hoverAmt { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }

                readonly property real bodyW: slicesStage.cardBodyW(relPos)
                readonly property real cardW: bodyW + sk
                readonly property real cx: slicesStage.cardCenterX(relPos)
                readonly property real leftEdgeFade: views.clamp01((cx + cardW * 0.5) / 96.0)
                readonly property real rightEdgeFade: views.clamp01((slicesStage.width - (cx - cardW * 0.5)) / 96.0)
                readonly property real distFade: 0.52 + 0.48 * views.clamp01(1.0 - Math.abs(relPos) * 0.095)

                x: cx - cardW * 0.5
                y: Math.round((slicesStage.height - height) * 0.5) - hoverAmt * 8.0 * (1.0 - focusAmt)
                width: cardW
                height: slicesStage.stripH
                z: Math.round(50 * focusAmt) + (isHovered ? 35 : (20 - Math.min(18, Math.round(Math.abs(relPos) * 2))))
                opacity: valid ? (Math.min(leftEdgeFade, rightEdgeFade) * distFade) : 0.0
                visible: valid && opacity > 0.006

                RoundedCardMedia {
                    anchors.fill: parent
                    visible: slot.valid && slot.sk <= 0.5
                    itemData: slot.itemData
                    focused: slot.isCenter
                    allowHiRes: slot.allowHiRes
                    allowAnim: slot.valid && slot.isCenter
                    activeStage: slicesStage.visible
                    animTier: 1
                    radius: views.sliceRoundCorners ? (12 + 4 * slot.focusAmt) : 0
                    decodeW: 960
                    decodeH: 540
                    dimOpacity: Math.max(0.0, (1.0 - slot.focusAmt) * (0.26 - 0.18 * slot.hoverAmt))
                    borderWidth: 1.0 + 1.2 * slot.focusAmt + 0.5 * slot.hoverAmt * (1.0 - slot.focusAmt)
                    borderColor: slot.focusAmt > 0.5
                        ? (slot.isCur ? views.wallpapers.settings.accentColor : Qt.alpha("#FFFFFF", 0.94))
                        : (slot.isHovered ? Qt.alpha("#FFFFFF", 0.62) : Qt.alpha("#FFFFFF", 0.22))
                }

                Item {
                    id: skewBox
                    anchors.fill: parent
                    visible: slot.valid && slot.sk > 0.5

                    readonly property string aSrc: slot.itemData ? views.itemAnimUrl(slot.itemData) : ""
                    readonly property bool isGif: slot.valid && slot.isCenter && aSrc !== ""
                    readonly property string fSrc: slot.itemData ? views.itemFastThumbUrl(slot.itemData) : ""
                    readonly property string hSrc: slot.itemData ? views.itemThumbUrl(slot.itemData) : ""

                    Image {
                        id: skFast
                        visible: false
                        source: skewBox.fSrc
                        sourceSize: views.decodeSize(960, 540)
                        smooth: true; asynchronous: true; cache: true
                    }
                    Image {
                        id: skHi
                        visible: false
                        source: (slot.isCenter && slot.allowHiRes && skewBox.hSrc !== "") ? skewBox.hSrc : ""
                        sourceSize: views.decodeSize(1600, 900)
                        smooth: true; asynchronous: true; cache: true
                    }

                    Shape {
                        anchors.fill: parent
                        preferredRendererType: Shape.CurveRenderer
                        ShapePath {
                            strokeColor: "transparent"
                            fillColor: "#0C101A"
                            startX: slot.sk + 1; startY: 1
                            PathLine { x: skewBox.width - 1; y: 1 }
                            PathLine { x: skewBox.width - slot.sk - 1; y: skewBox.height - 1 }
                            PathLine { x: 1; y: skewBox.height - 1 }
                            PathLine { x: slot.sk + 1; y: 1 }
                        }
                    }

                    Shape {
                        anchors.fill: parent
                        opacity: skFast.status === Image.Ready ? 1.0 : 0.0
                        visible: opacity > 0.004
                        preferredRendererType: Shape.CurveRenderer
                        Behavior on opacity { enabled: !views.opening; NumberAnimation { duration: 75; easing.type: Easing.OutCubic } }
                        ShapePath {
                            strokeColor: "transparent"
                            fillItem: skFast
                            fillTransform: views.coverMatrix(skFast.implicitWidth, skFast.implicitHeight, skewBox.width, skewBox.height)
                            startX: slot.sk + 1; startY: 1
                            PathLine { x: skewBox.width - 1; y: 1 }
                            PathLine { x: skewBox.width - slot.sk - 1; y: skewBox.height - 1 }
                            PathLine { x: 1; y: skewBox.height - 1 }
                            PathLine { x: slot.sk + 1; y: 1 }
                        }
                    }

                    Shape {
                        anchors.fill: parent
                        opacity: (skHi.status === Image.Ready && skHi.source.toString() !== "") ? 1.0 : 0.0
                        visible: opacity > 0.004
                        preferredRendererType: Shape.CurveRenderer
                        Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                        ShapePath {
                            strokeColor: "transparent"
                            fillItem: skHi
                            fillTransform: views.coverMatrix(skHi.implicitWidth, skHi.implicitHeight, skewBox.width, skewBox.height)
                            startX: slot.sk + 1; startY: 1
                            PathLine { x: skewBox.width - 1; y: 1 }
                            PathLine { x: skewBox.width - slot.sk - 1; y: skewBox.height - 1 }
                            PathLine { x: 1; y: skewBox.height - 1 }
                            PathLine { x: slot.sk + 1; y: 1 }
                        }
                    }

                    Loader {
                        id: skAnimLoader
                        readonly property int tier: 1
                        readonly property bool stageOn: views.activeVisible && slicesStage.visible && skewBox.visible && skewBox.isGif && skewBox.aSrc !== ""
                        readonly property bool waveHit: !views.animPaused && views.animWave >= tier
                        property bool animMounted: false
                        anchors.fill: parent
                        active: stageOn && animMounted
                        onStageOnChanged: animMounted = stageOn && waveHit
                        onWaveHitChanged: if (stageOn && waveHit && !animMounted) animMounted = true
                        Component.onCompleted: if (stageOn && waveHit) animMounted = true
                        sourceComponent: Item {
                            id: skAnimRoot
                            anchors.fill: parent

                            property string latchedSrc: ""
                            readonly property bool waveReady: !views.animPaused && views.animWave >= skAnimLoader.tier
                            function syncSrc() {
                                if (waveReady && latchedSrc !== skewBox.aSrc)
                                    latchedSrc = skewBox.aSrc
                            }
                            Component.onCompleted: syncSrc()
                            onWaveReadyChanged: syncSrc()
                            Connections {
                                target: skewBox
                                function onASrcChanged() { skAnimRoot.syncSrc() }
                            }

                            readonly property bool animActive: views.activeVisible
                                && slicesStage.visible
                                && skewBox.visible
                                && waveReady
                                && latchedSrc !== ""
                                && latchedSrc === skewBox.aSrc

                            Item {
                                id: skAnimWrap
                                anchors.fill: parent
                                visible: false
                                layer.enabled: skAnimRoot.animActive
                                layer.smooth: true
                                layer.textureSize: Qt.size(
                                    Math.min(1280, Math.max(320, Math.round(skewBox.width * views.dpr))),
                                    Math.min(720, Math.max(180, Math.round(skewBox.height * views.dpr)))
                                )
                                AnimatedImage {
                                    id: skAnimImg
                                    property bool hasAnimated: false
                                    anchors.fill: parent
                                    source: skAnimRoot.latchedSrc
                                    fillMode: Image.PreserveAspectCrop
                                    playing: skAnimRoot.animActive
                                    smooth: true
                                    asynchronous: true
                                    cache: false
                                    onSourceChanged: hasAnimated = false
                                    onCurrentFrameChanged: if (currentFrame > 0) hasAnimated = true
                                }
                            }
                            Item {
                                id: skMaskWrap
                                anchors.fill: parent
                                visible: false
                                layer.enabled: skAnimRoot.animActive
                                layer.smooth: true
                                layer.textureSize: Qt.size(
                                    Math.min(1280, Math.max(256, Math.round(skewBox.width * views.dpr))),
                                    Math.min(720, Math.max(144, Math.round(skewBox.height * views.dpr)))
                                )
                                Shape {
                                    anchors.fill: parent
                                    preferredRendererType: Shape.CurveRenderer
                                    ShapePath {
                                        strokeColor: "transparent"
                                        fillColor: "#FFFFFF"
                                        startX: slot.sk + 1; startY: 1
                                        PathLine { x: skewBox.width - 1; y: 1 }
                                        PathLine { x: skewBox.width - slot.sk - 1; y: skewBox.height - 1 }
                                        PathLine { x: 1; y: skewBox.height - 1 }
                                        PathLine { x: slot.sk + 1; y: 1 }
                                    }
                                }
                            }
                            MultiEffect {
                                anchors.fill: parent
                                source: skAnimWrap.layer.enabled ? skAnimWrap : null
                                maskEnabled: skMaskWrap.layer.enabled
                                maskSource: skMaskWrap.layer.enabled ? skMaskWrap : null
                                maskThresholdMin: 0.5
                                maskSpreadAtMin: 1.0
                                opacity: (skAnimRoot.animActive && skAnimImg.status === AnimatedImage.Ready && (skAnimImg.frameCount > 1 || skAnimImg.hasAnimated)) ? 1.0 : 0.0
                                visible: skAnimRoot.animActive && skAnimWrap.layer.enabled && skMaskWrap.layer.enabled && opacity > 0.004
                                Behavior on opacity { enabled: skAnimRoot.animActive; NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                            }
                        }
                    }

                    Shape {
                        anchors.fill: parent
                        preferredRendererType: Shape.CurveRenderer
                        ShapePath {
                            fillColor: Qt.rgba(0, 0, 0, Math.max(0.0, (1.0 - slot.focusAmt) * (0.28 - 0.20 * slot.hoverAmt)))
                            strokeColor: slot.focusAmt > 0.5
                                ? (slot.isCur ? views.wallpapers.settings.accentColor : Qt.alpha("#FFFFFF", 0.94))
                                : (slot.isHovered ? Qt.alpha("#FFFFFF", 0.62) : Qt.alpha("#FFFFFF", 0.22))
                            strokeWidth: 1.1 + 1.2 * slot.focusAmt + 0.5 * slot.hoverAmt * (1.0 - slot.focusAmt)
                            startX: slot.sk + 1; startY: 1
                            PathLine { x: skewBox.width - 1; y: 1 }
                            PathLine { x: skewBox.width - slot.sk - 1; y: skewBox.height - 1 }
                            PathLine { x: 1; y: skewBox.height - 1 }
                            PathLine { x: slot.sk + 1; y: 1 }
                        }
                    }
                }

                readonly property real badgeAlpha: views.clamp01((focusAmt - 0.62) / 0.34)

                Rectangle {
                    opacity: slot.badgeAlpha
                    visible: opacity > 0.01 && views.itemBadgeText(slot.itemData) !== ""
                    anchors.left: parent.left; anchors.leftMargin: slot.sk + 12
                    anchors.top: parent.top; anchors.topMargin: 12
                    height: 22; width: cBadgeTxt.implicitWidth + 14; radius: 7
                    color: Qt.alpha("#090B12", 0.82); border.width: 1; border.color: Qt.alpha("#FFFFFF", 0.16)
                    Text { id: cBadgeTxt; anchors.centerIn: parent; text: views.itemBadgeText(slot.itemData); color: "#FFFFFF"; font: views.wallpapers.settings.popupMicroFont }
                }

                Rectangle {
                    opacity: slot.badgeAlpha
                    visible: opacity > 0.01 && views.itemIsLiveWe(slot.itemData)
                    anchors.right: parent.right; anchors.rightMargin: 14
                    anchors.top: parent.top; anchors.topMargin: 12
                    height: 22; width: liveBadgeRow.implicitWidth + 14; radius: 11
                    color: Qt.alpha("#090B12", 0.82); border.width: 1; border.color: Qt.alpha(views.wallpapers.settings.accentColor, 0.65)
                    Row {
                        id: liveBadgeRow; anchors.centerIn: parent; spacing: 5
                        Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 6; height: 6; radius: 3; color: views.wallpapers.settings.accentColor }
                        Text { anchors.verticalCenter: parent.verticalCenter; text: qsTr("LIVE"); color: "#FFFFFF"; font: views.wallpapers.settings.popupMicroFont }
                    }
                }

                Rectangle {
                    opacity: slot.badgeAlpha
                    visible: opacity > 0.01 && slot.isCur
                    anchors.left: parent.left; anchors.leftMargin: 14
                    anchors.bottom: parent.bottom; anchors.bottomMargin: 12
                    height: 24; width: actChipTxt.implicitWidth + 16; radius: 7
                    color: views.wallpapers.settings.accentColor
                    Text { id: actChipTxt; anchors.centerIn: parent; text: qsTr("✓ Active"); color: views.wallpapers.settings.textOnAccentColor; font: views.wallpapers.settings.popupMicroFont }
                }
            }
        }

        MouseArea {
            anchors.fill: parent
            z: 90
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            cursorShape: slicesStage.hoveredIdx >= 0 ? Qt.PointingHandCursor : Qt.ArrowCursor
            onPositionChanged: mouse => {
                const idx = slicesStage.hitTestSlice(mouse.x, mouse.y)
                if (idx !== slicesStage.hoveredIdx) {
                    slicesStage.hoveredIdx = idx
                    if (idx >= 0)
                        views.hoverIndex(idx)
                }
            }
            onExited: slicesStage.hoveredIdx = -1
            onClicked: mouse => {
                const idx = slicesStage.hitTestSlice(mouse.x, mouse.y)
                if (idx < 0 || idx >= views.totalCount) {
                    views.backgroundClicked()
                    return
                }
                const it = views.items[idx]
                if (!it)
                    return
                if (mouse.button === Qt.RightButton) {
                    views.selectIndex(idx)
                    const pt = mapToGlobal(mouse.x, mouse.y)
                    views.openContextMenu(it, pt.x, pt.y)
                    return
                }
                if (idx === views.safeIndex)
                    views.activateItem(it)
                else
                    views.selectIndex(idx)
            }
        }

    }

    // ════════════════════════════════════════════════════════════════════════
    // 2) RADIAL FAN ("radial" — 100% GAPLESS 360° INFINITE ROTATING WHEEL)
    //    28 × 11.5° + 38.0° = 360.0° EXACTLY + 0.65px ray overlap = ZERO gap anywhere!
    // ════════════════════════════════════════════════════════════════════════
    Item {
        id: radialStage
        anchors.fill: parent
        visible: views.stageMounted && views.viewMode === "radial" && views.totalCount > 0
        clip: true

        property real scrollPos: Math.max(0, views.safeIndex)
        property int targetScrollIdx: Math.max(0, views.safeIndex)
        property bool _snapScroll: false
        property bool _hoveredValid: false
        property int hoveredVirtualIdx: 0
        readonly property int centerIdx: Math.round(scrollPos)

        Behavior on scrollPos {
            enabled: !radialStage._snapScroll && radialStage.visible && views.activeVisible
            SpringAnimation { spring: 4.8; damping: 0.42; epsilon: 0.002 }
        }

        function stepVirtualBy(delta: int) {
            targetScrollIdx = targetScrollIdx + delta
            if (!visible || !views.activeVisible) {
                _snapScroll = true; scrollPos = targetScrollIdx; _snapScroll = false
                return
            }
            if (Math.abs(targetScrollIdx - scrollPos) > 7) {
                _snapScroll = true
                scrollPos = targetScrollIdx - Math.sign(targetScrollIdx - scrollPos) * 4
                _snapScroll = false
            }
            scrollPos = targetScrollIdx
        }

        function scrollToVirtual(vIdx: int) {
            targetScrollIdx = vIdx
            if (!visible || !views.activeVisible) {
                _snapScroll = true; scrollPos = vIdx; _snapScroll = false
                return
            }
            if (Math.abs(vIdx - scrollPos) > 7) {
                _snapScroll = true
                scrollPos = vIdx - Math.sign(vIdx - scrollPos) * 4
                _snapScroll = false
            }
            scrollPos = vIdx
        }

        function syncScroll(target: int, immediate: bool) {
            const N = views.totalCount
            if (N <= 0)
                return
            const t = Math.max(0, Math.min(N - 1, target))
            if (immediate || !visible || !views.activeVisible) {
                _snapScroll = true
                targetScrollIdx = t
                scrollPos = t
                _snapScroll = false
                return
            }
            // Shortest modular path around the infinite wheel (no 60-item rewind across 0 <-> N-1!)
            const curTargetMod = ((targetScrollIdx % N) + N) % N
            if (curTargetMod === t)
                return
            const curMod = ((scrollPos % N) + N) % N
            let diff = t - curMod
            if (diff > N * 0.5) diff -= N
            else if (diff < -N * 0.5) diff += N
            const nextV = Math.round(scrollPos + diff)
            scrollToVirtual(nextV)
        }

        onVisibleChanged: {
            _hoveredValid = false
            if (visible)
                syncScroll(views.safeIndex, true)
        }
        Connections {
            target: views
            function onSafeIndexChanged() { radialStage.syncScroll(views.safeIndex, false) }
            function onItemsChanged() {
                const N = views.totalCount
                if (N <= 0)
                    return
                const t = Math.max(0, Math.min(N - 1, views.safeIndex))
                if (((radialStage.targetScrollIdx % N) + N) % N !== t)
                    radialStage.syncScroll(t, true)
            }
            function onActiveVisibleChanged() { if (!views.activeVisible) radialStage._hoveredValid = false }
        }

        // Apex sits on exact right screen edge (x = width) so 100% of the monitor is strictly [90°, 270°]:
        //   4 × 17.5° (above) + 40.0° (center) + 4 × 17.5° (below) = 180.0° = EXACTLY 9 visible wedges!
        //   Buffer wedges ±5 live strictly off-screen (>width) at rest and glide smoothly in during scroll.
        readonly property real hubX: width
        readonly property real hubY: height * 0.5
        readonly property real hubVisualX: width - 10
        readonly property real hubRadius: 56.0
        readonly property real innerR: 0.0
        readonly property real fanRadius: Math.hypot(width, height) * 1.18
        readonly property real activeSpanDeg: 40.0
        readonly property real sideSpanDeg: 17.5
        readonly property int poolSize: 11

        function wedgeSpanDeg(u: real): real {
            return sideSpanDeg + (activeSpanDeg - sideSpanDeg) * views.focusWeight(u)
        }

        function wedgeCenterDeg(u: real): real {
            const w = views.focusWeight(u)
            const sgn = u < 0 ? -1.0 : (u > 0 ? 1.0 : 0.0)
            const g = sgn * 0.5 * (1.0 - w)
            return 180.0 - (u * sideSpanDeg + (activeSpanDeg - sideSpanDeg) * g)
        }

        function hitTestRadial(mx: real, my: real): var {
            if (Math.hypot(mx - hubVisualX, my - hubY) <= hubRadius + 2)
                return { hub: true }
            const dx = mx - hubX
            const dy = my - hubY
            const N = views.totalCount
            if (N <= 0)
                return null
            const deg = ((Math.atan2(dy, dx) * 180.0 / Math.PI) + 360.0) % 360.0
            const c = centerIdx
            const half = Math.floor(poolSize / 2)
            for (let d = -half; d <= half; d++) {
                const vIdx = c + d
                const u = vIdx - scrollPos
                const mid = wedgeCenterDeg(u)
                const hs = wedgeSpanDeg(u) * 0.5
                const angDiff = ((deg - mid) % 360.0 + 540.0) % 360.0 - 180.0
                if (Math.abs(angDiff) <= hs)
                    return { hub: false, virtualIdx: vIdx, itemIdx: ((vIdx % N) + N) % N }
            }
            return null
        }

        Rectangle {
            anchors.fill: parent
            color: "#090C14"
            z: 0
        }

        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: event => views.handleWheel(event, 1)
        }

        Repeater {
            model: radialStage.visible ? radialStage.poolSize : 0

            delegate: Item {
                id: wedge
                required property int index

                // Single atomic binding prevents QML binding-diamond index glitches when centerIdx steps!
                readonly property int virtualIdx: {
                    const c = radialStage.centerIdx
                    const P = radialStage.poolSize
                    const half = Math.floor(P / 2)
                    const cm = ((c % P) + P) % P
                    let d = ((index - cm) % P + P) % P
                    if (d > half) d -= P
                    return c + d
                }
                readonly property int wrappedIdx: views.totalCount > 0 ? (((virtualIdx % views.totalCount) + views.totalCount) % views.totalCount) : -1
                readonly property real relPos: virtualIdx - radialStage.scrollPos
                readonly property bool valid: wrappedIdx >= 0 && wrappedIdx < views.totalCount
                readonly property var itemData: valid ? views.items[wrappedIdx] : null
                readonly property real focusAmt: views.focusWeight(relPos)
                readonly property bool isCenter: virtualIdx === radialStage.targetScrollIdx
                readonly property bool allowHiRes: !views.animPaused && Math.abs(relPos) < 0.30
                readonly property string aSrc: itemData ? views.itemAnimUrl(itemData) : ""
                readonly property bool isGif: valid && isCenter && aSrc !== ""
                readonly property bool isCur: itemData ? views.itemIsCurrent(itemData) : false
                readonly property bool isHovered: valid && radialStage._hoveredValid && virtualIdx === radialStage.hoveredVirtualIdx
                property real hoverAmt: isHovered ? 1.0 : 0.0
                Behavior on hoverAmt { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

                readonly property real midDeg: radialStage.wedgeCenterDeg(relPos)
                readonly property real halfSpan: radialStage.wedgeSpanDeg(relPos) * 0.5
                readonly property real a0: (midDeg - halfSpan) * Math.PI / 180.0
                readonly property real a1: (midDeg + halfSpan) * Math.PI / 180.0
                readonly property real ca0: Math.cos(a0)
                readonly property real sa0: Math.sin(a0)
                readonly property real ca1: Math.cos(a1)
                readonly property real sa1: Math.sin(a1)

                // Exact geometric rays (for crisp divider rim strokes)
                readonly property real ix0: radialStage.hubX + ca0 * radialStage.innerR
                readonly property real iy0: radialStage.hubY + sa0 * radialStage.innerR
                readonly property real ox0: radialStage.hubX + ca0 * radialStage.fanRadius
                readonly property real oy0: radialStage.hubY + sa0 * radialStage.fanRadius
                readonly property real ox1: radialStage.hubX + ca1 * radialStage.fanRadius
                readonly property real oy1: radialStage.hubY + sa1 * radialStage.fanRadius
                readonly property real ix1: radialStage.hubX + ca1 * radialStage.innerR
                readonly property real iy1: radialStage.hubY + sa1 * radialStage.innerR

                // Constant 0.65px perpendicular outward expansion for fills -> ZERO AA seam, ZERO gap!
                readonly property real pad: 0.65
                readonly property real n0x:  sa0 * pad
                readonly property real n0y: -ca0 * pad
                readonly property real n1x: -sa1 * pad
                readonly property real n1y:  ca1 * pad

                readonly property string fSrc: itemData ? views.itemFastThumbUrl(itemData) : ""
                readonly property string hSrc: itemData ? views.itemThumbUrl(itemData) : ""

                anchors.fill: parent
                z: Math.round(40 * focusAmt) + (isHovered ? 24 : Math.max(1, 20 - Math.round(Math.abs(relPos))))
                visible: valid

                Image {
                    id: wFast
                    visible: false
                    source: wedge.fSrc
                    sourceSize: Qt.size(960, 540)
                    smooth: true; asynchronous: true; cache: true
                }
                Image {
                    id: wHi
                    visible: false
                    source: (wedge.isCenter && wedge.allowHiRes && wedge.hSrc !== "") ? wedge.hSrc : ""
                    sourceSize: views.decodeSize(1920, 1080)
                    smooth: true; asynchronous: true; cache: true
                }

                // Opaque placeholder wedge
                Shape {
                    anchors.fill: parent
                    preferredRendererType: Shape.CurveRenderer
                    ShapePath {
                        strokeColor: "transparent"
                        fillColor: "#0C101A"
                        startX: wedge.ix0 + wedge.n0x; startY: wedge.iy0 + wedge.n0y
                        PathLine { x: wedge.ox0 + wedge.n0x; y: wedge.oy0 + wedge.n0y }
                        PathLine { x: wedge.ox1 + wedge.n1x; y: wedge.oy1 + wedge.n1y }
                        PathLine { x: wedge.ix1 + wedge.n1x; y: wedge.iy1 + wedge.n1y }
                        PathLine { x: wedge.ix0 + wedge.n0x; y: wedge.iy0 + wedge.n0y }
                    }
                }

                // Instant fast Image wedge fill (zero dark pulse while spinning fast!)
                Shape {
                    anchors.fill: parent
                    opacity: wFast.status === Image.Ready ? 1.0 : 0.0
                    visible: opacity > 0.004
                    preferredRendererType: Shape.CurveRenderer
                    Behavior on opacity { enabled: !views.opening; NumberAnimation { duration: 75; easing.type: Easing.OutCubic } }
                    ShapePath {
                        strokeColor: "transparent"
                        fillItem: wFast
                        fillTransform: views.coverMatrix(wFast.implicitWidth, wFast.implicitHeight, wedge.width, wedge.height)
                        startX: wedge.ix0 + wedge.n0x; startY: wedge.iy0 + wedge.n0y
                        PathLine { x: wedge.ox0 + wedge.n0x; y: wedge.oy0 + wedge.n0y }
                        PathLine { x: wedge.ox1 + wedge.n1x; y: wedge.oy1 + wedge.n1y }
                        PathLine { x: wedge.ix1 + wedge.n1x; y: wedge.iy1 + wedge.n1y }
                        PathLine { x: wedge.ix0 + wedge.n0x; y: wedge.iy0 + wedge.n0y }
                    }
                }

                // Full-HD settled center wedge upgrade
                Shape {
                    anchors.fill: parent
                    opacity: (wHi.status === Image.Ready && wHi.source.toString() !== "") ? 1.0 : 0.0
                    visible: opacity > 0.004
                    preferredRendererType: Shape.CurveRenderer
                    Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                    ShapePath {
                        strokeColor: "transparent"
                        fillItem: wHi
                        fillTransform: views.coverMatrix(wHi.implicitWidth, wHi.implicitHeight, wedge.width, wedge.height)
                        startX: wedge.ix0 + wedge.n0x; startY: wedge.iy0 + wedge.n0y
                        PathLine { x: wedge.ox0 + wedge.n0x; y: wedge.oy0 + wedge.n0y }
                        PathLine { x: wedge.ox1 + wedge.n1x; y: wedge.oy1 + wedge.n1y }
                        PathLine { x: wedge.ix1 + wedge.n1x; y: wedge.iy1 + wedge.n1y }
                        PathLine { x: wedge.ix0 + wedge.n0x; y: wedge.iy0 + wedge.n0y }
                    }
                }

                // Live animated WebP playback on focused center wedge only (drops FBOs while scrolling/hidden!)
                Loader {
                    id: wAnimLoader
                    readonly property int tier: 1
                    readonly property bool stageOn: views.activeVisible && radialStage.visible && wedge.isGif && wedge.aSrc !== ""
                    readonly property bool waveHit: !views.animPaused && views.animWave >= tier
                    property bool animMounted: false
                    anchors.fill: parent
                    active: stageOn && animMounted
                    onStageOnChanged: animMounted = stageOn && waveHit
                    onWaveHitChanged: if (stageOn && waveHit && !animMounted) animMounted = true
                    Component.onCompleted: if (stageOn && waveHit) animMounted = true
                    sourceComponent: Item {
                        id: wAnimRoot
                        anchors.fill: parent

                        property string latchedSrc: ""
                        readonly property bool waveReady: !views.animPaused && views.animWave >= wAnimLoader.tier
                        function syncSrc() {
                            if (waveReady && latchedSrc !== wedge.aSrc)
                                latchedSrc = wedge.aSrc
                        }
                        Component.onCompleted: syncSrc()
                        onWaveReadyChanged: syncSrc()
                        Connections {
                            target: wedge
                            function onASrcChanged() { wAnimRoot.syncSrc() }
                        }

                        readonly property bool animActive: views.activeVisible
                            && radialStage.visible
                            && waveReady
                            && latchedSrc !== ""
                            && latchedSrc === wedge.aSrc

                        Item {
                            id: wAnimWrap
                            anchors.fill: parent
                            visible: false
                            layer.enabled: wAnimRoot.animActive
                            layer.smooth: true
                            layer.textureSize: Qt.size(1280, 720)
                            AnimatedImage {
                                id: wAnimImg
                                property bool hasAnimated: false
                                anchors.fill: parent
                                source: wAnimRoot.latchedSrc
                                fillMode: Image.PreserveAspectCrop
                                playing: wAnimRoot.animActive
                                smooth: true
                                asynchronous: true
                                cache: false
                                onSourceChanged: hasAnimated = false
                                onCurrentFrameChanged: if (currentFrame > 0) hasAnimated = true
                            }
                        }
                        Item {
                            id: wMaskWrap
                            anchors.fill: parent
                            visible: false
                            layer.enabled: wAnimRoot.animActive
                            layer.smooth: true
                            layer.textureSize: Qt.size(1280, 720)
                            Shape {
                                anchors.fill: parent
                                preferredRendererType: Shape.CurveRenderer
                                ShapePath {
                                    strokeColor: "transparent"
                                    fillColor: "#FFFFFF"
                                    startX: wedge.ix0 + wedge.n0x; startY: wedge.iy0 + wedge.n0y
                                    PathLine { x: wedge.ox0 + wedge.n0x; y: wedge.oy0 + wedge.n0y }
                                    PathLine { x: wedge.ox1 + wedge.n1x; y: wedge.oy1 + wedge.n1y }
                                    PathLine { x: wedge.ix1 + wedge.n1x; y: wedge.iy1 + wedge.n1y }
                                    PathLine { x: wedge.ix0 + wedge.n0x; y: wedge.iy0 + wedge.n0y }
                                }
                            }
                        }
                        MultiEffect {
                            anchors.fill: parent
                            source: wAnimWrap.layer.enabled ? wAnimWrap : null
                            maskEnabled: wMaskWrap.layer.enabled
                            maskSource: wMaskWrap.layer.enabled ? wMaskWrap : null
                            maskThresholdMin: 0.5
                            maskSpreadAtMin: 1.0
                            opacity: (wAnimRoot.animActive && wAnimImg.status === AnimatedImage.Ready && (wAnimImg.frameCount > 1 || wAnimImg.hasAnimated)) ? 1.0 : 0.0
                            visible: wAnimRoot.animActive && wAnimWrap.layer.enabled && wMaskWrap.layer.enabled && opacity > 0.004
                            Behavior on opacity { enabled: wAnimRoot.animActive; NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                        }
                    }
                }

                // Peripheral dim + razor-crisp hairline divider right on the exact ray seam
                Shape {
                    anchors.fill: parent
                    preferredRendererType: Shape.CurveRenderer
                    ShapePath {
                        fillColor: Qt.rgba(
                            0.02, 0.03, 0.06,
                            Math.max(0.0, (1.0 - wedge.focusAmt) * (Math.min(0.50, 0.16 + Math.abs(wedge.relPos) * 0.055) - 0.24 * wedge.hoverAmt))
                        )
                        strokeColor: wedge.focusAmt > 0.55
                            ? (wedge.isCur ? views.wallpapers.settings.accentColor : Qt.alpha("#FFFFFF", 0.92))
                            : (wedge.isHovered ? Qt.alpha("#FFFFFF", 0.72) : Qt.alpha("#FFFFFF", 0.24))
                        strokeWidth: 1.1 + 1.1 * wedge.focusAmt + 0.6 * wedge.hoverAmt * (1.0 - wedge.focusAmt)
                        startX: wedge.ix0; startY: wedge.iy0
                        PathLine { x: wedge.ox0; y: wedge.oy0 }
                        PathLine { x: wedge.ox1; y: wedge.oy1 }
                        PathLine { x: wedge.ix1; y: wedge.iy1 }
                        PathLine { x: wedge.ix0; y: wedge.iy0 }
                    }
                }
            }
        }

        MouseArea {
            anchors.fill: parent
            z: 80
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            cursorShape: radialStage._hoveredValid ? Qt.PointingHandCursor : Qt.ArrowCursor
            onPositionChanged: mouse => {
                const hit = radialStage.hitTestRadial(mouse.x, mouse.y)
                if (hit && !hit.hub) {
                    const changed = !radialStage._hoveredValid || radialStage.hoveredVirtualIdx !== hit.virtualIdx
                    radialStage._hoveredValid = true
                    radialStage.hoveredVirtualIdx = hit.virtualIdx
                    if (changed && hit.itemIdx >= 0)
                        views.hoverIndex(hit.itemIdx)
                } else {
                    radialStage._hoveredValid = false
                }
            }
            onExited: radialStage._hoveredValid = false
            onClicked: mouse => {
                const hit = radialStage.hitTestRadial(mouse.x, mouse.y)
                if (!hit) {
                    views.backgroundClicked()
                    return
                }
                if (hit.hub)
                    return
                const targetItem = views.items[hit.itemIdx]
                if (!targetItem)
                    return
                if (mouse.button === Qt.RightButton) {
                    radialStage.scrollToVirtual(hit.virtualIdx)
                    views.selectIndex(hit.itemIdx)
                    const pt = mapToGlobal(mouse.x, mouse.y)
                    views.openContextMenu(targetItem, pt.x, pt.y)
                    return
                }
                if (hit.virtualIdx === radialStage.targetScrollIdx)
                    views.activateItem(targetItem)
                else {
                    radialStage.scrollToVirtual(hit.virtualIdx)
                    views.selectIndex(hit.itemIdx)
                }
            }
        }

        Rectangle {
            z: 90
            visible: views.activeItem !== null && views.itemIsLiveWe(views.activeItem)
            anchors.left: parent.left; anchors.leftMargin: 28; anchors.verticalCenter: parent.verticalCenter
            height: 24; width: radLiveRow.implicitWidth + 16; radius: 12
            color: Qt.alpha("#090B12", 0.80); border.width: 1; border.color: Qt.alpha(views.wallpapers.settings.accentColor, 0.65)
            Row {
                id: radLiveRow; anchors.centerIn: parent; spacing: 6
                Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 7; height: 7; radius: 4; color: views.wallpapers.settings.accentColor }
                Text { anchors.verticalCenter: parent.verticalCenter; text: qsTr("LIVE WALLPAPER"); color: "#FFFFFF"; font: views.wallpapers.settings.popupMicroFont }
            }
        }

        // Opaque right-edge circular counter hub sitting flush on right border
        Item {
            id: radialHub
            z: 95
            x: radialStage.hubVisualX - width * 0.5
            y: radialStage.hubY - height * 0.5
            width: radialStage.hubRadius * 2
            height: radialStage.hubRadius * 2

            Rectangle {
                anchors.fill: parent
                radius: radialStage.hubRadius
                color: "#0A0E16"
                border.width: 1.5
                border.color: Qt.alpha("#FFFFFF", 0.20)
            }

            Shape {
                anchors.fill: parent
                preferredRendererType: Shape.CurveRenderer
                ShapePath {
                    fillColor: "transparent"
                    strokeColor: views.wallpapers.settings.accentColor
                    strokeWidth: 2.5
                    capStyle: ShapePath.RoundCap
                    PathAngleArc {
                        centerX: radialStage.hubRadius; centerY: radialStage.hubRadius
                        radiusX: radialStage.hubRadius - 2.5; radiusY: radialStage.hubRadius - 2.5
                        startAngle: 90
                        sweepAngle: {
                            const total = views.totalCount
                            if (total <= 0) return 0
                            const normScroll = ((radialStage.scrollPos % total) + total) % total
                            return Math.max(8, ((normScroll + 1) / total) * 180.0)
                        }
                    }
                }
            }

            Column {
                x: 9
                width: Math.max(40, (radialStage.width - radialHub.x) - 14)
                anchors.verticalCenter: parent.verticalCenter
                spacing: 1
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: views.safeIndex >= 0 ? String(views.safeIndex + 1).padStart(2, "0") : "00"
                    color: "#FFFFFF"
                    font.family: views.wallpapers.settings.popupTitleFont.family
                    font.pixelSize: 20
                    font.weight: 800
                    fontSizeMode: Text.HorizontalFit
                    minimumPixelSize: 13
                    maximumLineCount: 1
                }
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: views.radialSourceLabel
                    color: Qt.alpha("#FFFFFF", 0.68)
                    font.family: views.wallpapers.settings.popupMicroFont.family
                    font.pixelSize: 8
                    font.weight: 700
                    font.letterSpacing: 0.2
                    fontSizeMode: Text.HorizontalFit
                    minimumPixelSize: 5
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: `/ ${views.totalCount}`
                    color: views.wallpapers.settings.secondaryTextColor
                    font.family: views.wallpapers.settings.popupMicroFont.family
                    font.pixelSize: 10
                    font.weight: 600
                    fontSizeMode: Text.HorizontalFit
                    minimumPixelSize: 8
                    maximumLineCount: 1
                }
            }
        }
    }

    // ════════════════════════════════════════════════════════════════════════
    // 3) HEXAGON HONEYCOMB GRID ("hex" — smooth row-pooled camera + exact hex hit-test)
    // ════════════════════════════════════════════════════════════════════════
    Item {
        id: hexStage
        anchors.fill: parent
        visible: views.stageMounted && views.viewMode === "hex" && views.totalCount > 0
        clip: true

        readonly property real r: Math.max(74, Math.min(155, views.hexRadius))
        readonly property real hexW: Math.round(Math.sqrt(3) * r)
        readonly property real hexH: Math.round(2 * r)
        readonly property real gap: 8
        readonly property real stepX: hexW + gap
        readonly property real stepY: hexH * 0.75 + gap * 0.8660254
        readonly property int rows: Math.max(2, Math.min(4, Math.floor((height - 168) / stepY)))
        readonly property int cols: Math.max(3, Math.min(9, Math.floor((width - 120 - stepX * 0.5) / stepX)))
        readonly property int totalRows: Math.max(1, Math.ceil(views.totalCount / Math.max(1, cols)))
        readonly property int maxTopRow: Math.max(0, totalRows - rows)
        readonly property int targetTopRow: Math.max(0, Math.min(maxTopRow, Math.floor(views.safeIndex / Math.max(1, cols)) - Math.floor((rows - 1) * 0.5)))

        property real scrollRow: targetTopRow
        property bool _snapScroll: false
        property int hoveredIdx: -1
        readonly property int centerRow: Math.round(scrollRow) + Math.floor(rows / 2)
        readonly property int poolRows: rows + 3 // Full buffer row on BOTH top & bottom for even/odd rows!
        readonly property int poolSize: poolRows * cols

        readonly property real gridW: cols * stepX + stepX * 0.5
        readonly property real gridH: (rows - 1) * stepY + hexH
        readonly property real originX: Math.round((width - gridW) * 0.5)
        readonly property real originY: Math.round((height - gridH) * 0.5) - (views.hexArc ? 16 : 0)

        Behavior on scrollRow {
            enabled: !hexStage._snapScroll && hexStage.visible && views.activeVisible
            SpringAnimation { spring: 4.6; damping: 0.42; epsilon: 0.002 }
        }

        function syncRow(immediate: bool) {
            const t = targetTopRow
            if (immediate || !visible || !views.activeVisible) {
                _snapScroll = true; scrollRow = t; _snapScroll = false
                return
            }
            if (Math.abs(t - scrollRow) > 5) {
                _snapScroll = true
                scrollRow = t - Math.sign(t - scrollRow) * 2.5
                _snapScroll = false
            }
            scrollRow = t
        }

        onVisibleChanged: {
            hoveredIdx = -1
            if (visible)
                syncRow(true)
        }
        Connections {
            target: views
            function onSafeIndexChanged() { hexStage.syncRow(false) }
            function onItemsChanged() { hexStage.syncRow(true) }
            function onActiveVisibleChanged() { if (!views.activeVisible) hexStage.hoveredIdx = -1 }
        }

        function tileX(rowIdx: int, colIdx: int): real {
            return originX + colIdx * stepX + (rowIdx % 2 === 1 ? stepX * 0.5 : 0)
        }

        function tileY(rowIdx: int, colIdx: int): real {
            const tx = tileX(rowIdx, colIdx)
            const cx = tx + hexW * 0.5
            const normX = gridW > 1 ? Math.max(-1.0, Math.min(1.0, (cx - width * 0.5) / (gridW * 0.5))) : 0.0
            const arcOffset = views.hexArc ? (normX * normX * 32.0) : 0.0
            return originY + (rowIdx - scrollRow) * stepY + arcOffset
        }

        function hitTestHex(mx: real, my: real): int {
            const hw = hexW * 0.5
            const hh = hexH * 0.5
            const rStart = Math.max(0, Math.floor(scrollRow) - 1)
            const rEnd = Math.min(totalRows - 1, Math.ceil(scrollRow) + rows)
            for (let rIdx = rStart; rIdx <= rEnd; rIdx++) {
                const relRow = rIdx - scrollRow
                const ef = views.clamp01(1.0 - Math.max(0.0, -relRow, relRow - (rows - 1)) * 1.15)
                if (ef < 0.15)
                    continue
                for (let cIdx = 0; cIdx < cols; cIdx++) {
                    const idx = rIdx * cols + cIdx
                    if (idx < 0 || idx >= views.totalCount)
                        continue
                    const cx = tileX(rIdx, cIdx) + hw
                    const cy = tileY(rIdx, cIdx) + hh
                    const ax = Math.abs(mx - cx)
                    const ay = Math.abs(my - cy)
                    if (ax <= hw && ay <= hh && (ay / hh + ax / (2.0 * hw) <= 1.0))
                        return idx
                }
            }
            return -1
        }

        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: event => views.handleWheel(event, hexStage.cols)
        }

        Repeater {
            model: hexStage.visible ? hexStage.poolSize : 0

            delegate: Item {
                id: hexTile
                required property int index

                readonly property int colIdx: index % hexStage.cols
                readonly property int slotRow: Math.floor(index / hexStage.cols)
                readonly property int rowIdx: {
                    const P = hexStage.poolRows
                    const half = Math.floor(P / 2)
                    const cm = ((hexStage.centerRow % P) + P) % P
                    let d = ((slotRow - cm) % P + P) % P
                    if (d > half) d -= P
                    return hexStage.centerRow + d
                }
                readonly property int itemIdx: rowIdx * hexStage.cols + colIdx
                readonly property bool valid: rowIdx >= 0 && itemIdx >= 0 && itemIdx < views.totalCount
                readonly property var itemData: valid ? views.items[itemIdx] : null
                readonly property bool isSel: valid && itemIdx === views.safeIndex
                readonly property bool isHovered: valid && itemIdx === hexStage.hoveredIdx
                readonly property string aSrc: itemData ? views.itemAnimUrl(itemData) : ""
                readonly property real relRow: rowIdx - hexStage.scrollRow
                readonly property real edgeFade: views.clamp01(1.0 - Math.max(0.0, -relRow, relRow - (hexStage.rows - 1)) * 1.15)
                readonly property bool isGif: valid && isSel && aSrc !== ""
                readonly property string fSrc: itemData ? views.itemFastThumbUrl(itemData) : ""
                readonly property string hSrc: itemData ? views.itemThumbUrl(itemData) : ""

                x: Math.round(hexStage.tileX(rowIdx, colIdx))
                y: hexStage.tileY(rowIdx, colIdx)
                width: hexStage.hexW
                height: hexStage.hexH
                z: isSel ? 12 : (isHovered ? 6 : 1)
                scale: isSel ? 1.09 : (isHovered ? 1.04 : 1.0)
                opacity: valid ? edgeFade : 0.0
                visible: valid && opacity > 0.008
                Behavior on scale { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }

                Image {
                    id: hFast
                    visible: false
                    source: hexTile.fSrc
                    sourceSize: views.decodeSize(480, 480)
                    smooth: true; asynchronous: true; cache: true
                }
                Image {
                    id: hHi
                    visible: false
                    source: (hexTile.isSel && !views.animPaused && hexTile.hSrc !== "") ? hexTile.hSrc : ""
                    sourceSize: views.decodeSize(960, 540)
                    smooth: true; asynchronous: true; cache: true
                }

                Shape {
                    anchors.fill: parent
                    preferredRendererType: Shape.CurveRenderer
                    ShapePath {
                        strokeColor: "transparent"
                        fillColor: "#0C101A"
                        startX: hexTile.width * 0.5; startY: 1
                        PathLine { x: hexTile.width - 1; y: hexTile.height * 0.25 }
                        PathLine { x: hexTile.width - 1; y: hexTile.height * 0.75 }
                        PathLine { x: hexTile.width * 0.5; y: hexTile.height - 1 }
                        PathLine { x: 1; y: hexTile.height * 0.75 }
                        PathLine { x: 1; y: hexTile.height * 0.25 }
                        PathLine { x: hexTile.width * 0.5; y: 1 }
                    }
                }

                Shape {
                    anchors.fill: parent
                    opacity: hFast.status === Image.Ready ? 1.0 : 0.0
                    visible: opacity > 0.004
                    preferredRendererType: Shape.CurveRenderer
                    Behavior on opacity { enabled: !views.opening; NumberAnimation { duration: 75; easing.type: Easing.OutCubic } }
                    ShapePath {
                        strokeColor: "transparent"
                        fillItem: hFast
                        fillTransform: views.coverMatrix(hFast.implicitWidth, hFast.implicitHeight, hexTile.width, hexTile.height)
                        startX: hexTile.width * 0.5; startY: 1
                        PathLine { x: hexTile.width - 1; y: hexTile.height * 0.25 }
                        PathLine { x: hexTile.width - 1; y: hexTile.height * 0.75 }
                        PathLine { x: hexTile.width * 0.5; y: hexTile.height - 1 }
                        PathLine { x: 1; y: hexTile.height * 0.75 }
                        PathLine { x: 1; y: hexTile.height * 0.25 }
                        PathLine { x: hexTile.width * 0.5; y: 1 }
                    }
                }

                Shape {
                    anchors.fill: parent
                    opacity: (hHi.status === Image.Ready && hHi.source.toString() !== "") ? 1.0 : 0.0
                    visible: opacity > 0.004
                    preferredRendererType: Shape.CurveRenderer
                    Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                    ShapePath {
                        strokeColor: "transparent"
                        fillItem: hHi
                        fillTransform: views.coverMatrix(hHi.implicitWidth, hHi.implicitHeight, hexTile.width, hexTile.height)
                        startX: hexTile.width * 0.5; startY: 1
                        PathLine { x: hexTile.width - 1; y: hexTile.height * 0.25 }
                        PathLine { x: hexTile.width - 1; y: hexTile.height * 0.75 }
                        PathLine { x: hexTile.width * 0.5; y: hexTile.height - 1 }
                        PathLine { x: 1; y: hexTile.height * 0.75 }
                        PathLine { x: 1; y: hexTile.height * 0.25 }
                        PathLine { x: hexTile.width * 0.5; y: 1 }
                    }
                }

                Loader {
                    id: hAnimLoader
                    readonly property int tier: 1
                    readonly property bool stageOn: views.activeVisible && hexStage.visible && hexTile.isGif && hexTile.aSrc !== ""
                    readonly property bool waveHit: !views.animPaused && views.animWave >= tier
                    property bool animMounted: false
                    anchors.fill: parent
                    active: stageOn && animMounted
                    onStageOnChanged: animMounted = stageOn && waveHit
                    onWaveHitChanged: if (stageOn && waveHit && !animMounted) animMounted = true
                    Component.onCompleted: if (stageOn && waveHit) animMounted = true
                    sourceComponent: Item {
                        id: hAnimRoot
                        anchors.fill: parent

                        property string latchedSrc: ""
                        readonly property bool waveReady: !views.animPaused && views.animWave >= hAnimLoader.tier
                        function syncSrc() {
                            if (waveReady && latchedSrc !== hexTile.aSrc)
                                latchedSrc = hexTile.aSrc
                        }
                        Component.onCompleted: syncSrc()
                        onWaveReadyChanged: syncSrc()
                        Connections {
                            target: hexTile
                            function onASrcChanged() { hAnimRoot.syncSrc() }
                        }

                        readonly property bool animActive: views.activeVisible
                            && hexStage.visible
                            && waveReady
                            && latchedSrc !== ""
                            && latchedSrc === hexTile.aSrc

                        Item {
                            id: hAnimWrap
                            anchors.fill: parent
                            visible: false
                            layer.enabled: hAnimRoot.animActive
                            layer.smooth: true
                            layer.textureSize: Qt.size(
                                Math.min(720, Math.max(256, Math.round(hexTile.width * views.dpr))),
                                Math.min(720, Math.max(256, Math.round(hexTile.height * views.dpr)))
                            )
                            AnimatedImage {
                                id: hAnimImg
                                property bool hasAnimated: false
                                anchors.fill: parent
                                source: hAnimRoot.latchedSrc
                                fillMode: Image.PreserveAspectCrop
                                playing: hAnimRoot.animActive
                                smooth: true
                                asynchronous: true
                                cache: false
                                onSourceChanged: hasAnimated = false
                                onCurrentFrameChanged: if (currentFrame > 0) hasAnimated = true
                            }
                        }
                        Item {
                            id: hMaskWrap
                            anchors.fill: parent
                            visible: false
                            layer.enabled: hAnimRoot.animActive
                            layer.smooth: true
                            layer.textureSize: Qt.size(
                                Math.min(720, Math.max(256, Math.round(hexTile.width * views.dpr))),
                                Math.min(720, Math.max(256, Math.round(hexTile.height * views.dpr)))
                            )
                            Shape {
                                anchors.fill: parent
                                preferredRendererType: Shape.CurveRenderer
                                ShapePath {
                                    strokeColor: "transparent"
                                    fillColor: "#FFFFFF"
                                    startX: hexTile.width * 0.5; startY: 1
                                    PathLine { x: hexTile.width - 1; y: hexTile.height * 0.25 }
                                    PathLine { x: hexTile.width - 1; y: hexTile.height * 0.75 }
                                    PathLine { x: hexTile.width * 0.5; y: hexTile.height - 1 }
                                    PathLine { x: 1; y: hexTile.height * 0.75 }
                                    PathLine { x: 1; y: hexTile.height * 0.25 }
                                    PathLine { x: hexTile.width * 0.5; y: 1 }
                                }
                            }
                        }
                        MultiEffect {
                            anchors.fill: parent
                            source: hAnimWrap.layer.enabled ? hAnimWrap : null
                            maskEnabled: hMaskWrap.layer.enabled
                            maskSource: hMaskWrap.layer.enabled ? hMaskWrap : null
                            maskThresholdMin: 0.5
                            maskSpreadAtMin: 1.0
                            opacity: (hAnimRoot.animActive && hAnimImg.status === AnimatedImage.Ready && (hAnimImg.frameCount > 1 || hAnimImg.hasAnimated)) ? 1.0 : 0.0
                            visible: hAnimRoot.animActive && hAnimWrap.layer.enabled && hMaskWrap.layer.enabled && opacity > 0.004
                            Behavior on opacity { enabled: hAnimRoot.animActive; NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                        }
                    }
                }

                Shape {
                    anchors.fill: parent
                    preferredRendererType: Shape.CurveRenderer
                    ShapePath {
                        fillColor: Qt.rgba(0, 0, 0, hexTile.isSel ? 0.0 : (hexTile.isHovered ? 0.05 : 0.22))
                        strokeColor: hexTile.isSel
                            ? views.wallpapers.settings.accentColor
                            : (hexTile.isHovered ? Qt.alpha("#FFFFFF", 0.65) : Qt.alpha("#FFFFFF", 0.20))
                        strokeWidth: hexTile.isSel ? 2.8 : 1.1
                        Behavior on fillColor { ColorAnimation { duration: 160 } }
                        Behavior on strokeColor { ColorAnimation { duration: 160 } }
                        Behavior on strokeWidth { NumberAnimation { duration: 160 } }
                        startX: hexTile.width * 0.5; startY: 1
                        PathLine { x: hexTile.width - 1; y: hexTile.height * 0.25 }
                        PathLine { x: hexTile.width - 1; y: hexTile.height * 0.75 }
                        PathLine { x: hexTile.width * 0.5; y: hexTile.height - 1 }
                        PathLine { x: 1; y: hexTile.height * 0.75 }
                        PathLine { x: 1; y: hexTile.height * 0.25 }
                        PathLine { x: hexTile.width * 0.5; y: 1 }
                    }
                }
            }
        }

        MouseArea {
            anchors.fill: parent
            z: 25
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            cursorShape: hexStage.hoveredIdx >= 0 ? Qt.PointingHandCursor : Qt.ArrowCursor
            onPositionChanged: mouse => {
                const idx = hexStage.hitTestHex(mouse.x, mouse.y)
                if (idx !== hexStage.hoveredIdx) {
                    hexStage.hoveredIdx = idx
                    if (idx >= 0)
                        views.hoverIndex(idx)
                }
            }
            onExited: hexStage.hoveredIdx = -1
            onClicked: mouse => {
                const idx = hexStage.hitTestHex(mouse.x, mouse.y)
                if (idx < 0 || idx >= views.totalCount) {
                    views.backgroundClicked()
                    return
                }
                const it = views.items[idx]
                if (!it)
                    return
                if (mouse.button === Qt.RightButton) {
                    views.selectIndex(idx)
                    const pt = mapToGlobal(mouse.x, mouse.y)
                    views.openContextMenu(it, pt.x, pt.y)
                    return
                }
                if (idx === views.safeIndex)
                    views.activateItem(it)
                else
                    views.selectIndex(idx)
            }
        }
    }

    // ════════════════════════════════════════════════════════════════════════
    // 4) FLOATING WALL ("wall" — smooth vertical row-pooled 16:9 card grid)
    // ════════════════════════════════════════════════════════════════════════
    Item {
        id: wallStage
        anchors.fill: parent
        visible: views.stageMounted && views.viewMode === "wall" && views.totalCount > 0
        clip: true

        readonly property int cols: width >= 1700 ? 5 : (width >= 1200 ? 4 : 3)
        readonly property int rows: height >= 900 ? 3 : 2
        readonly property real gap: 14
        readonly property real availW: Math.min(width - 110, 1520)
        readonly property real cardW: Math.floor((availW - (cols - 1) * gap) / cols)
        readonly property real cardH: Math.round(cardW * 9 / 16)
        readonly property real gridW: cols * cardW + (cols - 1) * gap
        readonly property real gridH: rows * cardH + (rows - 1) * gap
        readonly property real originX: Math.round((width - gridW) * 0.5)
        readonly property real originY: Math.round((height - gridH) * 0.5) - 10

        readonly property int totalRows: Math.max(1, Math.ceil(views.totalCount / Math.max(1, cols)))
        readonly property int maxTopRow: Math.max(0, totalRows - rows)
        readonly property int targetTopRow: Math.max(0, Math.min(maxTopRow, Math.floor(views.safeIndex / Math.max(1, cols)) - Math.floor((rows - 1) * 0.5)))

        property real scrollRow: targetTopRow
        property bool _snapScroll: false
        readonly property int centerRow: Math.round(scrollRow) + Math.floor(rows / 2)
        readonly property int poolRows: rows + 3
        readonly property int poolSize: poolRows * cols

        Behavior on scrollRow {
            enabled: !wallStage._snapScroll && wallStage.visible && views.activeVisible
            SpringAnimation { spring: 4.6; damping: 0.42; epsilon: 0.002 }
        }

        function syncRow(immediate: bool) {
            const t = targetTopRow
            if (immediate || !visible || !views.activeVisible) {
                _snapScroll = true; scrollRow = t; _snapScroll = false
                return
            }
            if (Math.abs(t - scrollRow) > 5) {
                _snapScroll = true
                scrollRow = t - Math.sign(t - scrollRow) * 2.5
                _snapScroll = false
            }
            scrollRow = t
        }

        onVisibleChanged: if (visible) syncRow(true)
        Connections {
            target: views
            function onSafeIndexChanged() { wallStage.syncRow(false) }
            function onItemsChanged() { wallStage.syncRow(true) }
        }

        MouseArea { anchors.fill: parent; acceptedButtons: Qt.LeftButton | Qt.RightButton; onClicked: views.backgroundClicked() }
        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: event => views.handleWheel(event, wallStage.cols)
        }

        Repeater {
            model: wallStage.visible ? wallStage.poolSize : 0

            delegate: Item {
                id: wTile
                required property int index

                readonly property int colIdx: index % wallStage.cols
                readonly property int slotRow: Math.floor(index / wallStage.cols)
                readonly property int rowIdx: {
                    const P = wallStage.poolRows
                    const half = Math.floor(P / 2)
                    const cm = ((wallStage.centerRow % P) + P) % P
                    let d = ((slotRow - cm) % P + P) % P
                    if (d > half) d -= P
                    return wallStage.centerRow + d
                }
                readonly property int itemIdx: rowIdx * wallStage.cols + colIdx
                readonly property bool valid: rowIdx >= 0 && itemIdx >= 0 && itemIdx < views.totalCount
                readonly property var itemData: valid ? views.items[itemIdx] : null
                readonly property bool isSel: valid && itemIdx === views.safeIndex
                readonly property real relRow: rowIdx - wallStage.scrollRow
                readonly property real edgeFade: views.clamp01(1.0 - Math.max(0.0, -relRow, relRow - (wallStage.rows - 1)) * 1.15)

                x: Math.round(wallStage.originX + colIdx * (wallStage.cardW + wallStage.gap))
                y: wallStage.originY + relRow * (wallStage.cardH + wallStage.gap)
                width: wallStage.cardW
                height: wallStage.cardH
                z: isSel ? 12 : (wHover.containsMouse ? 6 : 1)
                scale: isSel ? 1.04 : (wHover.containsMouse ? 1.02 : 1.0)
                opacity: valid ? edgeFade : 0.0
                visible: valid && opacity > 0.01
                Behavior on scale { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }

                RoundedCardMedia {
                    anchors.fill: parent
                    itemData: wTile.itemData
                    focused: wTile.isSel
                    allowHiRes: !views.animPaused
                    allowAnim: wTile.valid && wTile.isSel
                    activeStage: wallStage.visible
                    animTier: 1
                    radius: 12
                    decodeW: 960
                    decodeH: 540
                    dimOpacity: wTile.isSel ? 0.0 : (wHover.containsMouse ? 0.04 : 0.16)
                    borderWidth: wTile.isSel ? 2.5 : 1.0
                    borderColor: wTile.isSel
                        ? views.wallpapers.settings.accentColor
                        : (wHover.containsMouse ? Qt.alpha("#FFFFFF", 0.55) : Qt.alpha("#FFFFFF", 0.18))
                }

                MouseArea {
                    id: wHover
                    anchors.fill: parent
                    enabled: wTile.opacity > 0.2
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    cursorShape: Qt.PointingHandCursor
                    onEntered: {
                        if (wTile.valid && wTile.itemIdx >= 0)
                            views.hoverIndex(wTile.itemIdx)
                    }
                    onClicked: mouse => {
                        if (!wTile.valid || !wTile.itemData)
                            return
                        if (mouse.button === Qt.RightButton) {
                            views.selectIndex(wTile.itemIdx)
                            const pt = mapToGlobal(mouse.x, mouse.y)
                            views.openContextMenu(wTile.itemData, pt.x, pt.y)
                            return
                        }
                        if (wTile.isSel)
                            views.activateItem(wTile.itemData)
                        else
                            views.selectIndex(wTile.itemIdx)
                    }
                }
            }
        }
    }

    // ════════════════════════════════════════════════════════════════════════
    // 5) TRUE VORONOI MOSAIC ("mosaic" — C1-smooth Sutherland-Hodgman Voronoi)
    // ════════════════════════════════════════════════════════════════════════
    Item {
        id: mosaicStage
        anchors.fill: parent
        visible: views.stageMounted && views.viewMode === "mosaic" && views.totalCount > 0
        clip: true

        property real scrollPos: Math.max(0, views.safeIndex)
        property bool _snapScroll: false
        property int hoveredIdx: -1
        readonly property int centerIdx: Math.round(scrollPos)

        Behavior on scrollPos {
            enabled: !mosaicStage._snapScroll && mosaicStage.visible && views.activeVisible
            SpringAnimation { spring: 4.5; damping: 0.42; epsilon: 0.002 }
        }

        function syncScroll(target: int, immediate: bool) {
            const t = Math.max(0, target)
            if (immediate || !visible || !views.activeVisible) {
                _snapScroll = true; scrollPos = t; _snapScroll = false
                return
            }
            if (Math.abs(t - scrollPos) > 7) {
                _snapScroll = true
                scrollPos = t - Math.sign(t - scrollPos) * 4
                _snapScroll = false
            }
            scrollPos = t
        }

        onVisibleChanged: {
            hoveredIdx = -1
            if (visible)
                syncScroll(views.safeIndex, true)
        }
        Connections {
            target: views
            function onSafeIndexChanged() { mosaicStage.syncScroll(views.safeIndex, false) }
            function onItemsChanged() { mosaicStage.syncScroll(views.safeIndex, true) }
            function onActiveVisibleChanged() { if (!views.activeVisible) mosaicStage.hoveredIdx = -1 }
        }

        readonly property real boxW: Math.min(width - 110, 1460)
        readonly property real boxH: Math.min(height - 170, 740)
        readonly property real boxX: Math.round((width - boxW) * 0.5)
        readonly property real boxY: Math.round((height - boxH) * 0.5) - 10
        readonly property int lanes: boxH >= 460 ? 3 : 2
        readonly property int poolSize: 15

        function hashUnit(n: int, salt: real): real {
            const v = Math.sin((n + 1) * 127.1 + salt * 311.7) * 43758.5453
            return v - Math.floor(v)
        }

        function clipHalfPlane(poly: var, nx: real, ny: real, c: real): var {
            const out = []
            const len = poly.length
            if (len < 3)
                return out
            for (let i = 0; i < len; i++) {
                const a = poly[i]
                const b = poly[(i + 1) % len]
                const da = a.x * nx + a.y * ny - c
                const db = b.x * nx + b.y * ny - c
                if (da >= 0)
                    out.push(a)
                if ((da >= 0) !== (db >= 0)) {
                    const denom = da - db
                    const t = Math.abs(denom) > 1e-6 ? (da / denom) : 0.5
                    out.push({ x: a.x + t * (b.x - a.x), y: a.y + t * (b.y - a.y) })
                }
            }
            return out
        }

        readonly property var voronoiLayout: {
            const total = views.totalCount
            const bw = boxW, bh = boxH
            if (!visible || total <= 0 || bw < 100 || bh < 100)
                return { map: ({}), seeds: [] }

            const P = poolSize
            const half = Math.floor(P / 2)
            const cIdx = centerIdx
            const L = lanes
            const colStep = bw / 4.2
            const rowStep = bh / L
            const camCol = scrollPos / L

            const rawSeeds = []
            let activeXSum = 0.0, activeYSum = 0.0, activeWSum = 0.0
            for (let d = -half; d <= half; d++) {
                const idx = cIdx + d
                if (idx < 0 || idx >= total)
                    continue
                const col = Math.floor(idx / L)
                const lane = idx % L
                const jx = (hashUnit(idx, 1.3) - 0.5) * colStep * 0.38
                const jy = (hashUnit(idx, 2.7) - 0.5) * rowStep * 0.34
                const stag = (lane % 2 === 1) ? colStep * 0.42 : 0.0
                let sx = bw * 0.5 + (col - camCol) * colStep + stag + jx
                let sy = (lane + 0.5) * rowStep + jy
                const f = views.focusWeight(idx - scrollPos)
                if (f > 0.001) {
                    sx += (bw * 0.5 - sx) * 0.45 * f
                    sy += (bh * 0.5 - sy) * 0.34 * f
                    activeXSum += sx * f
                    activeYSum += sy * f
                    activeWSum += f
                }
                rawSeeds.push({ idx: idx, x: sx, y: sy, focus: f })
            }

            const activeX = activeWSum > 0.001 ? (activeXSum / activeWSum) : (bw * 0.5)
            const activeY = activeWSum > 0.001 ? (activeYSum / activeWSum) : (bh * 0.5)
            const repelScale = Math.min(1.0, activeWSum)

            // C1-smooth continuous radial repulsion (zero snap discontinuity at f = 0.45!)
            const seeds = []
            for (let i = 0; i < rawSeeds.length; i++) {
                const s = rawSeeds[i]
                let x = s.x, y = s.y
                const nonFocus = 1.0 - s.focus
                if (repelScale > 0.001 && nonFocus > 0.001) {
                    const dx = x - activeX, dy = y - activeY
                    const dist = Math.hypot(dx, dy)
                    if (dist > 4.0) {
                        const push = 56.0 * repelScale * nonFocus * Math.exp(-(dist * dist) / (2.0 * 230.0 * 230.0))
                        x += (dx / dist) * push
                        y += (dy / dist) * push
                    }
                }
                y = Math.max(18, Math.min(bh - 18, y))
                seeds.push({ idx: s.idx, x: x, y: y, focus: s.focus })
            }

            const halfGap = 3.5
            const pad = 4.0
            const baseBox = [
                { x: pad, y: pad },
                { x: bw - pad, y: pad },
                { x: bw - pad, y: bh - pad },
                { x: pad, y: bh - pad }
            ]
            const map = ({})
            for (let i = 0; i < seeds.length; i++) {
                const si = seeds[i]
                let poly = baseBox
                for (let j = 0; j < seeds.length; j++) {
                    if (i === j)
                        continue
                    const sj = seeds[j]
                    const dx = si.x - sj.x
                    const dy = si.y - sj.y
                    const dist = Math.hypot(dx, dy)
                    if (dist < 1.0)
                        continue
                    const nx = dx / dist
                    const ny = dy / dist
                    const mx = 0.5 * (si.x + sj.x)
                    const my = 0.5 * (si.y + sj.y)
                    const c = mx * nx + my * ny + halfGap
                    poly = clipHalfPlane(poly, nx, ny, c)
                    if (poly.length < 3)
                        break
                }
                if (poly.length < 3)
                    continue
                let minX = 1e9, minY = 1e9, maxX = -1e9, maxY = -1e9
                for (let k = 0; k < poly.length; k++) {
                    if (poly[k].x < minX) minX = poly[k].x
                    if (poly[k].y < minY) minY = poly[k].y
                    if (poly[k].x > maxX) maxX = poly[k].x
                    if (poly[k].y > maxY) maxY = poly[k].y
                }
                const cw = Math.max(2, maxX - minX)
                const ch = Math.max(2, maxY - minY)
                if (cw < 16 || ch < 16)
                    continue
                const closedPts = []
                for (let k = 0; k < poly.length; k++)
                    closedPts.push(Qt.point(poly[k].x - minX, poly[k].y - minY))
                closedPts.push(Qt.point(poly[0].x - minX, poly[0].y - minY))
                map[si.idx] = {
                    minX: minX, minY: minY, w: cw, h: ch,
                    closedPts: closedPts,
                    sx: si.x, sy: si.y,
                    focus: si.focus
                }
            }
            return { map: map, seeds: seeds }
        }

        function hitTestVoronoi(mx: real, my: real): int {
            const lx = mx - boxX
            const ly = my - boxY
            if (lx < 0 || lx > boxW || ly < 0 || ly > boxH)
                return -1
            const layout = voronoiLayout
            const seeds = layout.seeds
            const map = layout.map
            let bestIdx = -1
            let bestD2 = 1e18
            for (let i = 0; i < seeds.length; i++) {
                const s = seeds[i]
                if (!map[s.idx])
                    continue
                const dx = lx - s.x
                const dy = ly - s.y
                const d2 = dx * dx + dy * dy
                if (d2 < bestD2) {
                    bestD2 = d2
                    bestIdx = s.idx
                }
            }
            return bestIdx
        }

        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: event => views.handleWheel(event, 1)
        }

        Repeater {
            model: mosaicStage.visible ? mosaicStage.poolSize : 0

            delegate: Item {
                id: mCell
                required property int index

                // Single atomic binding prevents QML binding-diamond index glitches when centerIdx steps!
                readonly property int itemIdx: {
                    const c = mosaicStage.centerIdx
                    const P = mosaicStage.poolSize
                    const half = Math.floor(P / 2)
                    const cm = ((c % P) + P) % P
                    let d = ((index - cm) % P + P) % P
                    if (d > half) d -= P
                    return c + d
                }
                readonly property bool valid: itemIdx >= 0 && itemIdx < views.totalCount
                readonly property var itemData: valid ? views.items[itemIdx] : null
                readonly property var cell: valid ? (mosaicStage.voronoiLayout.map[itemIdx] || null) : null
                readonly property var closedPts: cell ? cell.closedPts : []
                readonly property bool isSel: valid && itemIdx === views.safeIndex
                readonly property bool isHovered: valid && itemIdx === mosaicStage.hoveredIdx
                readonly property string aSrc: itemData ? views.itemAnimUrl(itemData) : ""
                readonly property bool isGif: valid && isSel && cell !== null && closedPts.length >= 4 && aSrc !== ""
                readonly property string fSrc: itemData ? views.itemFastThumbUrl(itemData) : ""
                readonly property string hSrc: itemData ? views.itemThumbUrl(itemData) : ""

                x: cell ? (mosaicStage.boxX + cell.minX) : 0
                y: cell ? (mosaicStage.boxY + cell.minY) : 0
                width: cell ? cell.w : 2
                height: cell ? cell.h : 2
                z: isSel ? 20 : (isHovered ? 12 : 2)
                visible: valid && cell !== null && closedPts.length >= 4

                Image {
                    id: mFast
                    visible: false
                    source: mCell.fSrc
                    sourceSize: views.decodeSize(960, 540)
                    smooth: true; asynchronous: true; cache: true
                }
                Image {
                    id: mHi
                    visible: false
                    source: (mCell.isSel && !views.animPaused && mCell.hSrc !== "") ? mCell.hSrc : ""
                    sourceSize: views.decodeSize(1600, 900)
                    smooth: true; asynchronous: true; cache: true
                }

                Shape {
                    anchors.fill: parent
                    preferredRendererType: Shape.CurveRenderer
                    ShapePath {
                        strokeColor: "transparent"
                        fillColor: "#0C101A"
                        startX: mCell.closedPts.length > 0 ? mCell.closedPts[0].x : 0
                        startY: mCell.closedPts.length > 0 ? mCell.closedPts[0].y : 0
                        PathPolyline { path: mCell.closedPts }
                    }
                }

                Shape {
                    anchors.fill: parent
                    opacity: mFast.status === Image.Ready ? 1.0 : 0.0
                    visible: opacity > 0.004
                    preferredRendererType: Shape.CurveRenderer
                    Behavior on opacity { enabled: !views.opening; NumberAnimation { duration: 75; easing.type: Easing.OutCubic } }
                    ShapePath {
                        strokeColor: "transparent"
                        fillItem: mFast
                        fillTransform: views.coverMatrix(mFast.implicitWidth, mFast.implicitHeight, mCell.width, mCell.height)
                        startX: mCell.closedPts.length > 0 ? mCell.closedPts[0].x : 0
                        startY: mCell.closedPts.length > 0 ? mCell.closedPts[0].y : 0
                        PathPolyline { path: mCell.closedPts }
                    }
                }

                Shape {
                    anchors.fill: parent
                    opacity: (mHi.status === Image.Ready && mHi.source.toString() !== "") ? 1.0 : 0.0
                    visible: opacity > 0.004
                    preferredRendererType: Shape.CurveRenderer
                    Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                    ShapePath {
                        strokeColor: "transparent"
                        fillItem: mHi
                        fillTransform: views.coverMatrix(mHi.implicitWidth, mHi.implicitHeight, mCell.width, mCell.height)
                        startX: mCell.closedPts.length > 0 ? mCell.closedPts[0].x : 0
                        startY: mCell.closedPts.length > 0 ? mCell.closedPts[0].y : 0
                        PathPolyline { path: mCell.closedPts }
                    }
                }

                Loader {
                    id: mAnimLoader
                    readonly property int tier: 1
                    readonly property bool stageOn: views.activeVisible && mosaicStage.visible && mCell.isGif && mCell.aSrc !== ""
                    readonly property bool waveHit: !views.animPaused && views.animWave >= tier
                    property bool animMounted: false
                    anchors.fill: parent
                    active: stageOn && animMounted
                    onStageOnChanged: animMounted = stageOn && waveHit
                    onWaveHitChanged: if (stageOn && waveHit && !animMounted) animMounted = true
                    Component.onCompleted: if (stageOn && waveHit) animMounted = true
                    sourceComponent: Item {
                        id: mAnimRoot
                        anchors.fill: parent

                        property string latchedSrc: ""
                        readonly property bool waveReady: !views.animPaused && views.animWave >= mAnimLoader.tier
                        function syncSrc() {
                            if (waveReady && latchedSrc !== mCell.aSrc)
                                latchedSrc = mCell.aSrc
                        }
                        Component.onCompleted: syncSrc()
                        onWaveReadyChanged: syncSrc()
                        Connections {
                            target: mCell
                            function onASrcChanged() { mAnimRoot.syncSrc() }
                        }

                        readonly property bool animActive: views.activeVisible
                            && mosaicStage.visible
                            && waveReady
                            && latchedSrc !== ""
                            && latchedSrc === mCell.aSrc

                        Item {
                            id: mAnimWrap
                            anchors.fill: parent
                            visible: false
                            layer.enabled: mAnimRoot.animActive
                            layer.smooth: true
                            layer.textureSize: Qt.size(
                                Math.min(1280, Math.max(320, Math.round(mCell.width * views.dpr))),
                                Math.min(720, Math.max(180, Math.round(mCell.height * views.dpr)))
                            )
                            AnimatedImage {
                                id: mAnimImg
                                property bool hasAnimated: false
                                anchors.fill: parent
                                source: mAnimRoot.latchedSrc
                                fillMode: Image.PreserveAspectCrop
                                playing: mAnimRoot.animActive
                                smooth: true
                                asynchronous: true
                                cache: false
                                onSourceChanged: hasAnimated = false
                                onCurrentFrameChanged: if (currentFrame > 0) hasAnimated = true
                            }
                        }
                        Item {
                            id: mMaskWrap
                            anchors.fill: parent
                            visible: false
                            layer.enabled: mAnimRoot.animActive
                            layer.smooth: true
                            layer.textureSize: Qt.size(
                                Math.min(1280, Math.max(256, Math.round(mCell.width * views.dpr))),
                                Math.min(720, Math.max(144, Math.round(mCell.height * views.dpr)))
                            )
                            Shape {
                                anchors.fill: parent
                                preferredRendererType: Shape.CurveRenderer
                                ShapePath {
                                    strokeColor: "transparent"
                                    fillColor: "#FFFFFF"
                                    startX: mCell.closedPts.length > 0 ? mCell.closedPts[0].x : 0
                                    startY: mCell.closedPts.length > 0 ? mCell.closedPts[0].y : 0
                                    PathPolyline { path: mCell.closedPts }
                                }
                            }
                        }
                        MultiEffect {
                            anchors.fill: parent
                            source: mAnimWrap.layer.enabled ? mAnimWrap : null
                            maskEnabled: mMaskWrap.layer.enabled
                            maskSource: mMaskWrap.layer.enabled ? mMaskWrap : null
                            maskThresholdMin: 0.5
                            maskSpreadAtMin: 1.0
                            opacity: (mAnimRoot.animActive && mAnimImg.status === AnimatedImage.Ready && (mAnimImg.frameCount > 1 || mAnimImg.hasAnimated)) ? 1.0 : 0.0
                            visible: mAnimRoot.animActive && mAnimWrap.layer.enabled && mMaskWrap.layer.enabled && opacity > 0.004
                            Behavior on opacity { enabled: mAnimRoot.animActive; NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                        }
                    }
                }

                Shape {
                    anchors.fill: parent
                    preferredRendererType: Shape.CurveRenderer
                    ShapePath {
                        fillColor: Qt.rgba(0, 0, 0, mCell.isSel ? 0.0 : (mCell.isHovered ? 0.05 : 0.24))
                        strokeColor: mCell.isSel
                            ? views.wallpapers.settings.accentColor
                            : (mCell.isHovered ? Qt.alpha("#FFFFFF", 0.68) : Qt.alpha("#FFFFFF", 0.22))
                        strokeWidth: mCell.isSel ? 2.6 : 1.1
                        Behavior on fillColor { ColorAnimation { duration: 160 } }
                        Behavior on strokeColor { ColorAnimation { duration: 160 } }
                        Behavior on strokeWidth { NumberAnimation { duration: 160 } }
                        startX: mCell.closedPts.length > 0 ? mCell.closedPts[0].x : 0
                        startY: mCell.closedPts.length > 0 ? mCell.closedPts[0].y : 0
                        PathPolyline { path: mCell.closedPts }
                    }
                }
            }
        }

        MouseArea {
            anchors.fill: parent
            z: 35
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            cursorShape: mosaicStage.hoveredIdx >= 0 ? Qt.PointingHandCursor : Qt.ArrowCursor
            onPositionChanged: mouse => {
                const idx = mosaicStage.hitTestVoronoi(mouse.x, mouse.y)
                if (idx !== mosaicStage.hoveredIdx) {
                    mosaicStage.hoveredIdx = idx
                    if (idx >= 0)
                        views.hoverIndex(idx)
                }
            }
            onExited: mosaicStage.hoveredIdx = -1
            onClicked: mouse => {
                const idx = mosaicStage.hitTestVoronoi(mouse.x, mouse.y)
                if (idx < 0 || idx >= views.totalCount) {
                    views.backgroundClicked()
                    return
                }
                const it = views.items[idx]
                if (!it)
                    return
                if (mouse.button === Qt.RightButton) {
                    views.selectIndex(idx)
                    const pt = mapToGlobal(mouse.x, mouse.y)
                    views.openContextMenu(it, pt.x, pt.y)
                    return
                }
                if (idx === views.safeIndex)
                    views.activateItem(it)
                else
                    views.selectIndex(idx)
            }
        }
    }

    // ════════════════════════════════════════════════════════════════════════
    // 6) 3D COVERFLOW ("coverflow" — cyclic pool + continuous tanh 3D perspective)
    // ════════════════════════════════════════════════════════════════════════
    Item {
        id: coverStage
        anchors.fill: parent
        visible: views.stageMounted && views.viewMode === "coverflow" && views.totalCount > 0
        clip: true

        property real scrollPos: Math.max(0, views.safeIndex)
        property bool _snapScroll: false
        readonly property int centerIdx: Math.round(scrollPos)
        readonly property int poolSize: 11

        Behavior on scrollPos {
            enabled: !coverStage._snapScroll && coverStage.visible && views.activeVisible
            SpringAnimation { spring: 4.8; damping: 0.42; epsilon: 0.002 }
        }

        function syncScroll(target: int, immediate: bool) {
            const t = Math.max(0, target)
            if (immediate || !visible || !views.activeVisible) {
                _snapScroll = true; scrollPos = t; _snapScroll = false
                return
            }
            if (Math.abs(t - scrollPos) > 7) {
                _snapScroll = true
                scrollPos = t - Math.sign(t - scrollPos) * 4
                _snapScroll = false
            }
            scrollPos = t
        }

        onVisibleChanged: if (visible) syncScroll(views.safeIndex, true)
        Connections {
            target: views
            function onSafeIndexChanged() { coverStage.syncScroll(views.safeIndex, false) }
            function onItemsChanged() { coverStage.syncScroll(views.safeIndex, true) }
        }

        readonly property real cardH: Math.max(250, Math.min(460, Math.round(height * 0.48)))
        readonly property real cardW: Math.round(cardH * 16 / 9)

        function cfOffsetX(u: real): real {
            const a = Math.abs(u)
            const sgn = u < 0 ? -1.0 : (u > 0 ? 1.0 : 0.0)
            const t = Math.min(1.0, a)
            return sgn * (a * cardW * 0.27 + cardW * 0.31 * t * (2.0 - t))
        }

        function cfAngle(u: real): real {
            return -48.0 * Math.tanh(u * 1.12)
        }

        MouseArea { anchors.fill: parent; acceptedButtons: Qt.LeftButton | Qt.RightButton; onClicked: views.backgroundClicked() }
        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: event => views.handleWheel(event, 1)
        }

        Repeater {
            model: coverStage.visible ? coverStage.poolSize : 0

            delegate: Item {
                id: cfCard
                required property int index

                // Single atomic binding prevents QML binding-diamond index glitches when centerIdx steps!
                readonly property int itemIdx: {
                    const c = coverStage.centerIdx
                    const P = coverStage.poolSize
                    const half = Math.floor(P / 2)
                    const cm = ((c % P) + P) % P
                    let d = ((index - cm) % P + P) % P
                    if (d > half) d -= P
                    return c + d
                }
                readonly property real relPos: itemIdx - coverStage.scrollPos
                readonly property bool valid: itemIdx >= 0 && itemIdx < views.totalCount
                readonly property var itemData: valid ? views.items[itemIdx] : null
                readonly property real focusAmt: views.focusWeight(relPos)
                readonly property bool isCenter: itemIdx === views.safeIndex
                readonly property bool allowHiRes: !views.animPaused && Math.abs(relPos) < 0.32
                readonly property bool isCur: itemData ? views.itemIsCurrent(itemData) : false
                property real hoverAmt: cfHover.containsMouse ? 1.0 : 0.0
                Behavior on hoverAmt { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }

                width: coverStage.cardW
                height: coverStage.cardH
                x: (coverStage.width - width) * 0.5 + coverStage.cfOffsetX(relPos)
                y: (coverStage.height - height) * 0.5 - hoverAmt * 10.0 * (1.0 - focusAmt)
                z: 100 - Math.round(Math.abs(relPos) * 20)
                scale: (0.74 + 0.26 * focusAmt - Math.min(0.14, Math.max(0.0, Math.abs(relPos) - 1.0) * 0.045))
                    * (1.0 + 0.03 * hoverAmt * (1.0 - focusAmt))
                opacity: valid
                    ? (views.clamp01(1.0 - Math.max(0.0, Math.abs(relPos) - 3.0) * 0.85)
                        * (0.48 + 0.52 * views.clamp01(1.0 - Math.abs(relPos) * 0.18)))
                    : 0.0
                visible: valid && opacity > 0.01

                transform: Rotation {
                    origin.x: cfCard.width * 0.5
                    origin.y: cfCard.height * 0.5
                    axis { x: 0; y: 1; z: 0 }
                    angle: coverStage.cfAngle(cfCard.relPos) * (1.0 - 0.14 * cfCard.hoverAmt * (1.0 - cfCard.focusAmt))
                }

                RoundedCardMedia {
                    anchors.fill: parent
                    itemData: cfCard.itemData
                    focused: cfCard.isCenter
                    allowHiRes: cfCard.allowHiRes
                    allowAnim: cfCard.valid && cfCard.isCenter
                    activeStage: coverStage.visible
                    animTier: 1
                    radius: 16
                    decodeW: 960
                    decodeH: 540
                    dimOpacity: Math.max(0.0, (1.0 - cfCard.focusAmt) * (0.28 - 0.18 * cfCard.hoverAmt))
                    borderWidth: 1.0 + 1.2 * cfCard.focusAmt
                    borderColor: cfCard.focusAmt > 0.55
                        ? (cfCard.isCur ? views.wallpapers.settings.accentColor : Qt.alpha("#FFFFFF", 0.92))
                        : (cfHover.containsMouse ? Qt.alpha("#FFFFFF", 0.60) : Qt.alpha("#FFFFFF", 0.20))
                }

                readonly property real badgeAlpha: views.clamp01((focusAmt - 0.62) / 0.34)
                Rectangle {
                    opacity: cfCard.badgeAlpha
                    visible: opacity > 0.01 && views.itemIsLiveWe(cfCard.itemData)
                    anchors.right: parent.right; anchors.rightMargin: 14
                    anchors.top: parent.top; anchors.topMargin: 12
                    height: 22; width: cfLiveRow.implicitWidth + 14; radius: 11
                    color: Qt.alpha("#090B12", 0.82); border.width: 1; border.color: Qt.alpha(views.wallpapers.settings.accentColor, 0.65)
                    Row {
                        id: cfLiveRow; anchors.centerIn: parent; spacing: 5
                        Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 6; height: 6; radius: 3; color: views.wallpapers.settings.accentColor }
                        Text { anchors.verticalCenter: parent.verticalCenter; text: qsTr("LIVE"); color: "#FFFFFF"; font: views.wallpapers.settings.popupMicroFont }
                    }
                }

                Rectangle {
                    opacity: cfCard.badgeAlpha
                    visible: opacity > 0.01 && cfCard.isCur
                    anchors.left: parent.left; anchors.leftMargin: 14
                    anchors.bottom: parent.bottom; anchors.bottomMargin: 12
                    height: 24; width: cfActTxt.implicitWidth + 16; radius: 7
                    color: views.wallpapers.settings.accentColor
                    Text { id: cfActTxt; anchors.centerIn: parent; text: qsTr("✓ Active"); color: views.wallpapers.settings.textOnAccentColor; font: views.wallpapers.settings.popupMicroFont }
                }

                MouseArea {
                    id: cfHover
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    cursorShape: Qt.PointingHandCursor
                    onEntered: {
                        if (cfCard.valid && cfCard.itemIdx >= 0)
                            views.hoverIndex(cfCard.itemIdx)
                    }
                    onClicked: mouse => {
                        if (!cfCard.valid || !cfCard.itemData)
                            return
                        if (mouse.button === Qt.RightButton) {
                            views.selectIndex(cfCard.itemIdx)
                            const pt = mapToGlobal(mouse.x, mouse.y)
                            views.openContextMenu(cfCard.itemData, pt.x, pt.y)
                            return
                        }
                        if (cfCard.isCenter)
                            views.activateItem(cfCard.itemData)
                        else
                            views.selectIndex(cfCard.itemIdx)
                    }
                }
            }
        }
    }

    // ════════════════════════════════════════════════════════════════════════
    // 7) DEPTH STACK ("depth" — skwd-wall logarithmic receding depth row + parallax)
    // ════════════════════════════════════════════════════════════════════════
    Item {
        id: depthStage
        anchors.fill: parent
        visible: views.stageMounted && views.viewMode === "depth" && views.totalCount > 0
        clip: true

        property real scrollPos: Math.max(0, views.safeIndex)
        property bool _snapScroll: false
        readonly property int centerIdx: Math.round(scrollPos)
        readonly property int poolSize: 11
        readonly property real visRadius: 4.0
        readonly property real falloff: 0.24

        Behavior on scrollPos {
            enabled: !depthStage._snapScroll && depthStage.visible && views.activeVisible
            SpringAnimation { spring: 4.8; damping: 0.42; epsilon: 0.002 }
        }

        function syncScroll(target: int, immediate: bool) {
            const t = Math.max(0, target)
            if (immediate || !visible || !views.activeVisible) {
                _snapScroll = true; scrollPos = t; _snapScroll = false
                return
            }
            if (Math.abs(t - scrollPos) > 7) {
                _snapScroll = true
                scrollPos = t - Math.sign(t - scrollPos) * 4
                _snapScroll = false
            }
            scrollPos = t
        }

        onVisibleChanged: if (visible) syncScroll(views.safeIndex, true)
        Connections {
            target: views
            function onSafeIndexChanged() { depthStage.syncScroll(views.safeIndex, false) }
            function onItemsChanged() { depthStage.syncScroll(views.safeIndex, true) }
        }

        function depthOffset(n: real): real {
            const a = Math.abs(n)
            if (a < 1e-5)
                return 0.0
            const sgn = n < 0 ? -1.0 : 1.0
            return sgn * Math.log(1.0 + falloff * a) / falloff
        }

        readonly property real rawCardH: Math.max(260, Math.min(480, Math.round(height * 0.50)))
        readonly property real rawCardW: Math.max(360, Math.min(Math.round(width * 0.44), Math.round(rawCardH * 1.48)))
        readonly property real rawSpacing: Math.round(rawCardW * 0.40)
        readonly property real naturalSpan: depthOffset(visRadius) * rawSpacing + rawCardW * 0.5
        readonly property real fitScale: Math.min(1.0, Math.max(1.0, width * 0.5 - 48.0) / Math.max(1.0, naturalSpan))
        readonly property real cardW: rawCardW * fitScale
        readonly property real cardH: rawCardH * fitScale
        readonly property real maxParallaxOff: Math.max(0.01, depthOffset(visRadius + 1.0))

        MouseArea { anchors.fill: parent; acceptedButtons: Qt.LeftButton | Qt.RightButton; onClicked: views.backgroundClicked() }
        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: event => views.handleWheel(event, 1)
        }

        Repeater {
            model: depthStage.visible ? depthStage.poolSize : 0

            delegate: Item {
                id: dCard
                required property int index

                readonly property int itemIdx: {
                    const c = depthStage.centerIdx
                    const P = depthStage.poolSize
                    const half = Math.floor(P / 2)
                    const cm = ((c % P) + P) % P
                    let d = ((index - cm) % P + P) % P
                    if (d > half) d -= P
                    return c + d
                }
                readonly property real relPos: itemIdx - depthStage.scrollPos
                readonly property bool valid: itemIdx >= 0 && itemIdx < views.totalCount
                readonly property var itemData: valid ? views.items[itemIdx] : null
                readonly property real focusAmt: views.focusWeight(relPos)
                readonly property bool isCenter: itemIdx === views.safeIndex
                readonly property bool allowHiRes: !views.animPaused && Math.abs(relPos) < 0.32
                readonly property bool isCur: itemData ? views.itemIsCurrent(itemData) : false
                readonly property real dScale: 1.0 / (1.0 + depthStage.falloff * Math.abs(relPos))
                readonly property real dOff: depthStage.depthOffset(relPos)
                readonly property real parallaxNorm: Math.max(-1.0, Math.min(1.0, dOff / depthStage.maxParallaxOff))
                readonly property real edgeT: views.clamp01(depthStage.visRadius + 1.0 - Math.abs(relPos))
                readonly property real edgeAlpha: edgeT * edgeT * (3.0 - 2.0 * edgeT)
                property real hoverAmt: dHover.containsMouse ? 1.0 : 0.0
                Behavior on hoverAmt { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }

                width: depthStage.cardW * dScale
                height: depthStage.cardH * dScale
                x: depthStage.width * 0.5 + dOff * depthStage.rawSpacing * depthStage.fitScale - width * 0.5
                y: (depthStage.height - height) * 0.5 - hoverAmt * 12.0 * (1.0 - focusAmt)
                z: 100 - Math.round(Math.abs(relPos) * 18) + (isCenter ? 10 : 0)
                scale: 1.0 + 0.03 * hoverAmt * (1.0 - focusAmt)
                opacity: valid ? edgeAlpha : 0.0
                visible: valid && opacity > 0.008

                RoundedCardMedia {
                    anchors.fill: parent
                    itemData: dCard.itemData
                    focused: dCard.isCenter
                    allowHiRes: dCard.allowHiRes
                    allowAnim: dCard.valid && dCard.isCenter
                    activeStage: depthStage.visible
                    animTier: 1
                    parallaxX: dCard.parallaxNorm
                    radius: views.sliceRoundCorners ? Math.max(4, Math.round(14 * dCard.dScale)) : 0
                    decodeW: 960
                    decodeH: 540
                    dimOpacity: Math.max(0.0, (1.0 - dCard.focusAmt) * (0.30 - 0.20 * dCard.hoverAmt))
                    borderWidth: 1.0 + 1.3 * dCard.focusAmt + 0.5 * dCard.hoverAmt * (1.0 - dCard.focusAmt)
                    borderColor: dCard.focusAmt > 0.55
                        ? (dCard.isCur ? views.wallpapers.settings.accentColor : Qt.alpha("#FFFFFF", 0.94))
                        : (dHover.containsMouse ? Qt.alpha("#FFFFFF", 0.65) : Qt.alpha("#FFFFFF", 0.20))
                }

                readonly property real badgeAlpha: views.clamp01((focusAmt - 0.62) / 0.34)
                Rectangle {
                    opacity: dCard.badgeAlpha
                    visible: opacity > 0.01 && views.itemBadgeText(dCard.itemData) !== ""
                    anchors.left: parent.left; anchors.leftMargin: 14
                    anchors.top: parent.top; anchors.topMargin: 12
                    height: 22; width: dBadgeTxt.implicitWidth + 14; radius: 7
                    color: Qt.alpha("#090B12", 0.82); border.width: 1; border.color: Qt.alpha("#FFFFFF", 0.16)
                    Text { id: dBadgeTxt; anchors.centerIn: parent; text: views.itemBadgeText(dCard.itemData); color: "#FFFFFF"; font: views.wallpapers.settings.popupMicroFont }
                }

                Rectangle {
                    opacity: dCard.badgeAlpha
                    visible: opacity > 0.01 && views.itemIsLiveWe(dCard.itemData)
                    anchors.right: parent.right; anchors.rightMargin: 14
                    anchors.top: parent.top; anchors.topMargin: 12
                    height: 22; width: dLiveRow.implicitWidth + 14; radius: 11
                    color: Qt.alpha("#090B12", 0.82); border.width: 1; border.color: Qt.alpha(views.wallpapers.settings.accentColor, 0.65)
                    Row {
                        id: dLiveRow; anchors.centerIn: parent; spacing: 5
                        Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 6; height: 6; radius: 3; color: views.wallpapers.settings.accentColor }
                        Text { anchors.verticalCenter: parent.verticalCenter; text: qsTr("LIVE"); color: "#FFFFFF"; font: views.wallpapers.settings.popupMicroFont }
                    }
                }

                Rectangle {
                    opacity: dCard.badgeAlpha
                    visible: opacity > 0.01 && dCard.isCur
                    anchors.left: parent.left; anchors.leftMargin: 14
                    anchors.bottom: parent.bottom; anchors.bottomMargin: 12
                    height: 24; width: dActTxt.implicitWidth + 16; radius: 7
                    color: views.wallpapers.settings.accentColor
                    Text { id: dActTxt; anchors.centerIn: parent; text: qsTr("✓ Active"); color: views.wallpapers.settings.textOnAccentColor; font: views.wallpapers.settings.popupMicroFont }
                }

                MouseArea {
                    id: dHover
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    cursorShape: Qt.PointingHandCursor
                    onEntered: {
                        if (dCard.valid && dCard.itemIdx >= 0)
                            views.hoverIndex(dCard.itemIdx)
                    }
                    onClicked: mouse => {
                        if (!dCard.valid || !dCard.itemData)
                            return
                        if (mouse.button === Qt.RightButton) {
                            views.selectIndex(dCard.itemIdx)
                            const pt = mapToGlobal(mouse.x, mouse.y)
                            views.openContextMenu(dCard.itemData, pt.x, pt.y)
                            return
                        }
                        if (dCard.isCenter)
                            views.activateItem(dCard.itemData)
                        else
                            views.selectIndex(dCard.itemIdx)
                    }
                }
            }
        }

    }

    // ════════════════════════════════════════════════════════════════════════
    // 8) CARD HAND ("hand" — skwd-wall fanned 3D playing-card arch + pointer tilt)
    // ════════════════════════════════════════════════════════════════════════
    Item {
        id: handStage
        anchors.fill: parent
        visible: views.stageMounted && views.viewMode === "hand" && views.totalCount > 0
        clip: true

        property real scrollPos: Math.max(0, views.safeIndex)
        property bool _snapScroll: false
        property int hoveredIdx: -1
        property real ptrX: 0.0
        property real ptrY: 0.0
        readonly property int centerIdx: Math.round(scrollPos)
        readonly property int poolSize: 9

        Behavior on scrollPos {
            enabled: !handStage._snapScroll && handStage.visible && views.activeVisible
            SpringAnimation { spring: 4.8; damping: 0.42; epsilon: 0.002 }
        }
        Behavior on ptrX {
            enabled: handStage.visible && views.activeVisible
            SpringAnimation { spring: 3.5; damping: 0.55; epsilon: 0.004 }
        }
        Behavior on ptrY {
            enabled: handStage.visible && views.activeVisible
            SpringAnimation { spring: 3.5; damping: 0.55; epsilon: 0.004 }
        }

        function syncScroll(target: int, immediate: bool) {
            const t = Math.max(0, target)
            if (immediate || !visible || !views.activeVisible) {
                _snapScroll = true; scrollPos = t; _snapScroll = false
                return
            }
            if (Math.abs(t - scrollPos) > 7) {
                _snapScroll = true
                scrollPos = t - Math.sign(t - scrollPos) * 4
                _snapScroll = false
            }
            scrollPos = t
        }

        onVisibleChanged: {
            hoveredIdx = -1
            ptrX = 0.0
            ptrY = 0.0
            if (visible)
                syncScroll(views.safeIndex, true)
        }
        Connections {
            target: views
            function onSafeIndexChanged() { handStage.syncScroll(views.safeIndex, false) }
            function onItemsChanged() { handStage.syncScroll(views.safeIndex, true) }
            function onActiveVisibleChanged() {
                if (!views.activeVisible) {
                    handStage.hoveredIdx = -1
                    handStage.ptrX = 0.0
                    handStage.ptrY = 0.0
                }
            }
        }

        readonly property real k: Math.max(0.55, Math.min(height / 900.0, width / 1440.0))
        readonly property real cardW: Math.round(230 * k)
        readonly property real cardH: Math.round(450 * k)
        readonly property real spread: Math.round(156 * k)
        readonly property real fanRoll: 8.5
        readonly property real fanAngle: 11.5
        readonly property real archPx: Math.round(28 * k)
        readonly property real baseY: Math.round(height * 0.48)
        readonly property real tiltRoll: ptrX * 2.2
        readonly property real tiltShiftX: ptrX * 16.0 * k
        readonly property real tiltShiftY: ptrY * 10.0 * k

        function cardMetrics(idx: int): var {
            const u = idx - scrollPos
            const f = views.focusWeight(u)
            const hAmt = (idx === hoveredIdx) ? 1.0 : 0.0
            const lift = f * 38.0 * k + hAmt * 26.0 * k * (1.0 - f)
            const cx = width * 0.5 + u * spread + tiltShiftX * (0.4 + 0.6 * f)
            const cy = baseY + Math.pow(Math.abs(u), 1.7) * archPx - lift + tiltShiftY * (0.4 + 0.6 * f)
            const roll = u * fanRoll * (1.0 - 0.65 * f - 0.30 * hAmt * (1.0 - f)) + tiltRoll
            const sc = (0.90 + 0.14 * f - Math.min(0.10, Math.abs(u) * 0.022)) * (1.0 + 0.04 * hAmt * (1.0 - f))
            const cz = 100 - Math.round(Math.abs(u) * 16) + Math.round(f * 35) + (idx === hoveredIdx ? 12 : 0)
            return { cx: cx, cy: cy, roll: roll, sc: sc, z: cz, u: u }
        }

        function hitTestHand(mx: real, my: real): int {
            const c = centerIdx
            const half = Math.floor(poolSize / 2)
            let bestIdx = -1
            let bestZ = -9999
            for (let d = -half; d <= half; d++) {
                const idx = c + d
                if (idx < 0 || idx >= views.totalCount)
                    continue
                const m = cardMetrics(idx)
                if (Math.abs(m.u) > 3.9)
                    continue
                const dx = mx - m.cx
                const dy = my - m.cy
                const rad = -m.roll * Math.PI / 180.0
                const cr = Math.cos(rad)
                const sr = Math.sin(rad)
                const lx = dx * cr - dy * sr
                const ly = dx * sr + dy * cr
                const hw = cardW * m.sc * 0.5
                const hh = cardH * m.sc * 0.5
                if (Math.abs(lx) <= hw && Math.abs(ly) <= hh && m.z > bestZ) {
                    bestZ = m.z
                    bestIdx = idx
                }
            }
            return bestIdx
        }

        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: event => views.handleWheel(event, 1)
        }

        Repeater {
            model: handStage.visible ? handStage.poolSize : 0

            delegate: Item {
                id: hCard
                required property int index

                readonly property int itemIdx: {
                    const c = handStage.centerIdx
                    const P = handStage.poolSize
                    const half = Math.floor(P / 2)
                    const cm = ((c % P) + P) % P
                    let d = ((index - cm) % P + P) % P
                    if (d > half) d -= P
                    return c + d
                }
                readonly property real relPos: itemIdx - handStage.scrollPos
                readonly property bool valid: itemIdx >= 0 && itemIdx < views.totalCount
                readonly property var itemData: valid ? views.items[itemIdx] : null
                readonly property real focusAmt: views.focusWeight(relPos)
                readonly property bool isCenter: itemIdx === views.safeIndex
                readonly property bool allowHiRes: !views.animPaused && Math.abs(relPos) < 0.32
                readonly property bool isCur: itemData ? views.itemIsCurrent(itemData) : false
                readonly property bool isHovered: valid && itemIdx === handStage.hoveredIdx
                property real hoverAmt: isHovered ? 1.0 : 0.0
                Behavior on hoverAmt { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }

                readonly property real lift: focusAmt * 38.0 * handStage.k + hoverAmt * 26.0 * handStage.k * (1.0 - focusAmt)
                readonly property real cx: handStage.width * 0.5 + relPos * handStage.spread + handStage.tiltShiftX * (0.4 + 0.6 * focusAmt)
                readonly property real cy: handStage.baseY + Math.pow(Math.abs(relPos), 1.7) * handStage.archPx - lift + handStage.tiltShiftY * (0.4 + 0.6 * focusAmt)
                readonly property real rollDeg: relPos * handStage.fanRoll * (1.0 - 0.65 * focusAmt - 0.30 * hoverAmt * (1.0 - focusAmt)) + handStage.tiltRoll
                readonly property real yawDeg: -relPos * handStage.fanAngle * (1.0 - 0.70 * focusAmt)
                readonly property real edgeT: views.clamp01(4.1 - Math.abs(relPos))
                readonly property real edgeAlpha: edgeT * edgeT * (3.0 - 2.0 * edgeT)

                width: handStage.cardW
                height: handStage.cardH
                x: cx - width * 0.5
                y: cy - height * 0.5
                z: 100 - Math.round(Math.abs(relPos) * 16) + Math.round(focusAmt * 35) + (isHovered ? 12 : 0)
                scale: (0.90 + 0.14 * focusAmt - Math.min(0.10, Math.abs(relPos) * 0.022)) * (1.0 + 0.04 * hoverAmt * (1.0 - focusAmt))
                opacity: valid ? edgeAlpha : 0.0
                visible: valid && opacity > 0.008

                transform: [
                    Rotation {
                        origin.x: hCard.width * 0.5
                        origin.y: hCard.height * 0.5
                        axis { x: 0; y: 1; z: 0 }
                        angle: hCard.yawDeg
                    },
                    Rotation {
                        origin.x: hCard.width * 0.5
                        origin.y: hCard.height * 0.5
                        axis { x: 0; y: 0; z: 1 }
                        angle: hCard.rollDeg
                    }
                ]

                RoundedCardMedia {
                    anchors.fill: parent
                    itemData: hCard.itemData
                    focused: hCard.isCenter
                    allowHiRes: hCard.allowHiRes
                    allowAnim: hCard.valid && hCard.isCenter
                    activeStage: handStage.visible
                    animTier: 1
                    radius: views.sliceRoundCorners ? 16 : 0
                    decodeW: 720
                    decodeH: 960
                    dimOpacity: Math.max(0.0, (1.0 - hCard.focusAmt) * (0.28 - 0.18 * hCard.hoverAmt))
                    borderWidth: 1.0 + 1.4 * hCard.focusAmt + 0.5 * hCard.hoverAmt * (1.0 - hCard.focusAmt)
                    borderColor: hCard.focusAmt > 0.55
                        ? (hCard.isCur ? views.wallpapers.settings.accentColor : Qt.alpha("#FFFFFF", 0.94))
                        : (hCard.isHovered ? Qt.alpha("#FFFFFF", 0.68) : Qt.alpha("#FFFFFF", 0.22))
                }

                readonly property real badgeAlpha: views.clamp01((focusAmt - 0.62) / 0.34)
                Rectangle {
                    opacity: hCard.badgeAlpha
                    visible: opacity > 0.01 && views.itemIsLiveWe(hCard.itemData)
                    anchors.right: parent.right; anchors.rightMargin: 10
                    anchors.top: parent.top; anchors.topMargin: 10
                    height: 22; width: hLiveRow.implicitWidth + 14; radius: 11
                    color: Qt.alpha("#090B12", 0.82); border.width: 1; border.color: Qt.alpha(views.wallpapers.settings.accentColor, 0.65)
                    Row {
                        id: hLiveRow; anchors.centerIn: parent; spacing: 5
                        Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 6; height: 6; radius: 3; color: views.wallpapers.settings.accentColor }
                        Text { anchors.verticalCenter: parent.verticalCenter; text: qsTr("LIVE"); color: "#FFFFFF"; font: views.wallpapers.settings.popupMicroFont }
                    }
                }

                Rectangle {
                    opacity: hCard.badgeAlpha
                    visible: opacity > 0.01 && hCard.isCur
                    anchors.left: parent.left; anchors.leftMargin: 10
                    anchors.bottom: parent.bottom; anchors.bottomMargin: 10
                    height: 24; width: hActTxt.implicitWidth + 16; radius: 7
                    color: views.wallpapers.settings.accentColor
                    Text { id: hActTxt; anchors.centerIn: parent; text: qsTr("✓ Active"); color: views.wallpapers.settings.textOnAccentColor; font: views.wallpapers.settings.popupMicroFont }
                }
            }
        }

        MouseArea {
            anchors.fill: parent
            z: 180
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            cursorShape: handStage.hoveredIdx >= 0 ? Qt.PointingHandCursor : Qt.ArrowCursor
            onPositionChanged: mouse => {
                handStage.ptrX = Math.max(-1.0, Math.min(1.0, (mouse.x / Math.max(1, width)) * 2.0 - 1.0))
                handStage.ptrY = Math.max(-1.0, Math.min(1.0, (mouse.y / Math.max(1, height)) * 2.0 - 1.0))
                const idx = handStage.hitTestHand(mouse.x, mouse.y)
                if (idx !== handStage.hoveredIdx) {
                    handStage.hoveredIdx = idx
                    if (idx >= 0)
                        views.hoverIndex(idx)
                }
            }
            onExited: {
                handStage.hoveredIdx = -1
                handStage.ptrX = 0.0
                handStage.ptrY = 0.0
            }
            onClicked: mouse => {
                const idx = handStage.hitTestHand(mouse.x, mouse.y)
                if (idx < 0 || idx >= views.totalCount) {
                    views.backgroundClicked()
                    return
                }
                const it = views.items[idx]
                if (!it)
                    return
                if (mouse.button === Qt.RightButton) {
                    views.selectIndex(idx)
                    const pt = mapToGlobal(mouse.x, mouse.y)
                    views.openContextMenu(it, pt.x, pt.y)
                    return
                }
                if (idx === views.safeIndex)
                    views.activateItem(it)
                else
                    views.selectIndex(idx)
            }
        }

    }

    // ════════════════════════════════════════════════════════════════════════
    // 9) SANDY STAGE ("sandy" — skwd-wall hero showcase above skewed thumbnail strip)
    // ════════════════════════════════════════════════════════════════════════
    Item {
        id: sandyStage
        anchors.fill: parent
        visible: views.stageMounted && views.viewMode === "sandy" && views.totalCount > 0
        clip: true

        property real scrollPos: Math.max(0, views.safeIndex)
        property bool _snapScroll: false
        property int hoveredIdx: -1
        property real swapProg: 1.0
        property string outgoingFastSrc: ""
        property string _lastHeroFastSrc: ""
        readonly property int centerIdx: Math.round(scrollPos)

        Behavior on scrollPos {
            enabled: !sandyStage._snapScroll && sandyStage.visible && views.activeVisible
            SpringAnimation { spring: 4.8; damping: 0.42; epsilon: 0.002 }
        }

        NumberAnimation {
            id: sandySwapAnim
            target: sandyStage
            property: "swapProg"
            from: 0.0
            to: 1.0
            duration: 240
            easing.type: Easing.OutCubic
        }

        function syncScroll(target: int, immediate: bool) {
            const t = Math.max(0, target)
            if (immediate || !visible || !views.activeVisible) {
                _snapScroll = true; scrollPos = t; _snapScroll = false
                const curSrc = views.activeItem ? views.itemFastThumbUrl(views.activeItem) : ""
                _lastHeroFastSrc = curSrc
                outgoingFastSrc = ""
                swapProg = 1.0
                return
            }
            if (Math.abs(t - scrollPos) > 7) {
                _snapScroll = true
                scrollPos = t - Math.sign(t - scrollPos) * 4
                _snapScroll = false
            }
            scrollPos = t
            const nextSrc = views.activeItem ? views.itemFastThumbUrl(views.activeItem) : ""
            if (nextSrc !== "" && _lastHeroFastSrc !== "" && nextSrc !== _lastHeroFastSrc) {
                outgoingFastSrc = _lastHeroFastSrc
                sandySwapAnim.restart()
            }
            _lastHeroFastSrc = nextSrc
        }

        onVisibleChanged: {
            hoveredIdx = -1
            if (visible)
                syncScroll(views.safeIndex, true)
        }
        Connections {
            target: views
            function onSafeIndexChanged() { sandyStage.syncScroll(views.safeIndex, false) }
            function onItemsChanged() { sandyStage.syncScroll(views.safeIndex, true) }
            function onActiveVisibleChanged() { if (!views.activeVisible) sandyStage.hoveredIdx = -1 }
        }

        readonly property real stripH: Math.max(76, Math.min(104, Math.round(height * 0.095)))
        readonly property real stripBottomY: height - 80
        readonly property real stripTopY: stripBottomY - stripH
        readonly property real skewPx: 18
        readonly property real thumbW: Math.round(stripH * 1.48)
        readonly property real stride: thumbW + 10
        readonly property int sideSlots: Math.max(5, Math.min(10, Math.ceil((width * 0.5) / Math.max(60, stride)) + 1))
        readonly property int poolSize: sideSlots * 2 + 3

        readonly property real heroAvailH: Math.max(200, stripTopY - 64)
        readonly property real heroMaxH: Math.min(Math.round(heroAvailH * 0.88), Math.round(height * 0.56), 580)
        readonly property real heroW: Math.min(Math.round(width * 0.72), Math.round(heroMaxH * 16 / 9))
        readonly property real heroH: Math.round(heroW * 9 / 16)
        readonly property real heroX: Math.round((width - heroW) * 0.5)
        readonly property real heroY: Math.round(30 + (stripTopY - 46 - heroH) * 0.5)

        function hitTestStrip(mx: real, my: real): int {
            if (my < stripTopY - 14 || my > stripBottomY + 12)
                return -1
            const c = centerIdx
            const half = Math.floor(poolSize / 2)
            let bestIdx = -1
            let bestZ = -1
            for (let d = -half; d <= half; d++) {
                const idx = c + d
                if (idx < 0 || idx >= views.totalCount)
                    continue
                const u = idx - scrollPos
                const cx = width * 0.5 + u * stride
                const isC = idx === views.safeIndex
                const isH = idx === hoveredIdx
                const sc = isH ? 1.12 : (isC ? 1.07 : 1.0)
                const cw = (thumbW + skewPx) * sc
                const ch = stripH * sc
                const lx = cx - cw * 0.5
                const ly = my - (stripTopY + stripH * 0.5 - ch * 0.5)
                if (ly < 0 || ly > ch)
                    continue
                const sk = skewPx * sc
                const xL = lx + sk * (1.0 - ly / ch)
                const xR = lx + cw - sk * (ly / ch)
                if (mx >= xL && mx <= xR) {
                    const cz = isH ? 30 : (isC ? 20 : 10)
                    if (cz > bestZ) {
                        bestZ = cz
                        bestIdx = idx
                    }
                }
            }
            return bestIdx
        }

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onClicked: views.backgroundClicked()
        }
        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: event => views.handleWheel(event, 1)
        }

        // Upper Centered 16:9 Hero Showcase (ONLY focused item plays live preview here!)
        Item {
            id: sandyHeroBox
            x: sandyStage.heroX
            y: sandyStage.heroY
            width: sandyStage.heroW
            height: sandyStage.heroH
            z: 20

            readonly property bool isCur: views.activeItem ? views.itemIsCurrent(views.activeItem) : false

            // Soft drop shadow beneath floating hero card
            Rectangle {
                anchors.centerIn: parent
                anchors.verticalCenterOffset: 10
                width: parent.width + 18
                height: parent.height + 18
                radius: views.sliceRoundCorners ? 22 : 6
                color: Qt.rgba(0, 0, 0, 0.42)
            }

            // Outgoing hero backdrop during swap dissolve (zero dark flash!)
            Image {
                id: sandyOutImg
                visible: false
                source: (sandyStage.swapProg < 0.995 && sandyStage.outgoingFastSrc !== "") ? sandyStage.outgoingFastSrc : ""
                sourceSize: views.decodeSize(1280, 720)
                smooth: true; asynchronous: true; cache: true
            }
            Shape {
                anchors.fill: parent
                visible: sandyStage.swapProg < 0.995 && sandyOutImg.status === Image.Ready
                opacity: 1.0 - sandyStage.swapProg
                preferredRendererType: Shape.CurveRenderer
                ShapePath {
                    strokeColor: "transparent"
                    fillItem: sandyOutImg
                    fillTransform: views.coverMatrix(sandyOutImg.implicitWidth, sandyOutImg.implicitHeight, sandyHeroBox.width, sandyHeroBox.height)
                    PathRectangle { width: sandyHeroBox.width; height: sandyHeroBox.height; radius: views.sliceRoundCorners ? 16 : 0 }
                }
            }

            RoundedCardMedia {
                id: sandyHeroMedia
                anchors.fill: parent
                itemData: views.activeItem
                focused: true
                allowHiRes: !views.animPaused
                allowAnim: views.activeItem !== null
                activeStage: sandyStage.visible
                animTier: 1
                radius: views.sliceRoundCorners ? 16 : 0
                decodeW: 1280
                decodeH: 720
                dimOpacity: 0.0
                borderWidth: 2.2
                borderColor: sandyHeroBox.isCur ? views.wallpapers.settings.accentColor : Qt.alpha("#FFFFFF", 0.92)
                opacity: 0.25 + 0.75 * sandyStage.swapProg
                scale: 0.975 + 0.025 * sandyStage.swapProg
            }

            // Subtle sand-grain accent sweep shimmer during hero swap
            Rectangle {
                anchors.fill: parent
                radius: views.sliceRoundCorners ? 16 : 0
                visible: sandyStage.swapProg > 0.01 && sandyStage.swapProg < 0.99
                opacity: Math.sin(sandyStage.swapProg * Math.PI) * 0.22
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: "transparent" }
                    GradientStop { position: Math.max(0.05, Math.min(0.95, sandyStage.swapProg)); color: views.wallpapers.settings.accentColor }
                    GradientStop { position: 1.0; color: "transparent" }
                }
            }

            Rectangle {
                visible: views.itemBadgeText(views.activeItem) !== ""
                anchors.left: parent.left; anchors.leftMargin: 14
                anchors.top: parent.top; anchors.topMargin: 12
                height: 22; width: sBadgeTxt.implicitWidth + 14; radius: 7
                color: Qt.alpha("#090B12", 0.82); border.width: 1; border.color: Qt.alpha("#FFFFFF", 0.16)
                Text { id: sBadgeTxt; anchors.centerIn: parent; text: views.itemBadgeText(views.activeItem); color: "#FFFFFF"; font: views.wallpapers.settings.popupMicroFont }
            }

            Rectangle {
                visible: views.itemIsLiveWe(views.activeItem)
                anchors.right: parent.right; anchors.rightMargin: 14
                anchors.top: parent.top; anchors.topMargin: 12
                height: 22; width: sLiveRow.implicitWidth + 14; radius: 11
                color: Qt.alpha("#090B12", 0.82); border.width: 1; border.color: Qt.alpha(views.wallpapers.settings.accentColor, 0.65)
                Row {
                    id: sLiveRow; anchors.centerIn: parent; spacing: 5
                    Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 6; height: 6; radius: 3; color: views.wallpapers.settings.accentColor }
                    Text { anchors.verticalCenter: parent.verticalCenter; text: qsTr("LIVE"); color: "#FFFFFF"; font: views.wallpapers.settings.popupMicroFont }
                }
            }

            Rectangle {
                visible: sandyHeroBox.isCur
                anchors.left: parent.left; anchors.leftMargin: 14
                anchors.bottom: parent.bottom; anchors.bottomMargin: 12
                height: 24; width: sActTxt.implicitWidth + 16; radius: 7
                color: views.wallpapers.settings.accentColor
                Text { id: sActTxt; anchors.centerIn: parent; text: qsTr("✓ Active"); color: views.wallpapers.settings.textOnAccentColor; font: views.wallpapers.settings.popupMicroFont }
            }

            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                cursorShape: Qt.PointingHandCursor
                onClicked: mouse => {
                    if (!views.activeItem)
                        return
                    if (mouse.button === Qt.RightButton) {
                        const pt = mapToGlobal(mouse.x, mouse.y)
                        views.openContextMenu(views.activeItem, pt.x, pt.y)
                        return
                    }
                    views.activateItem(views.activeItem)
                }
            }
        }

        // Bottom Skewed Parallelogram Thumbnail Strip (static fast thumbs only — zero AnimatedImage lag!)
        Repeater {
            model: sandyStage.visible ? sandyStage.poolSize : 0

            delegate: Item {
                id: sThumb
                required property int index

                readonly property int itemIdx: {
                    const c = sandyStage.centerIdx
                    const P = sandyStage.poolSize
                    const half = Math.floor(P / 2)
                    const cm = ((c % P) + P) % P
                    let d = ((index - cm) % P + P) % P
                    if (d > half) d -= P
                    return c + d
                }
                readonly property real relPos: itemIdx - sandyStage.scrollPos
                readonly property bool valid: itemIdx >= 0 && itemIdx < views.totalCount
                readonly property var itemData: valid ? views.items[itemIdx] : null
                readonly property bool isCenter: itemIdx === views.safeIndex
                readonly property bool isHovered: valid && itemIdx === sandyStage.hoveredIdx
                readonly property real cx: sandyStage.width * 0.5 + relPos * sandyStage.stride
                readonly property real edgeDist: Math.min(cx - 24, sandyStage.width - 24 - cx)
                readonly property real edgeFade: views.clamp01(edgeDist / Math.max(60, sandyStage.stride))
                readonly property string fSrc: itemData ? views.itemFastThumbUrl(itemData) : ""

                width: sandyStage.thumbW + sandyStage.skewPx
                height: sandyStage.stripH
                x: cx - width * 0.5
                y: sandyStage.stripTopY
                z: isHovered ? 35 : (isCenter ? 25 : 10)
                scale: isHovered ? 1.12 : (isCenter ? 1.07 : 1.0)
                opacity: valid ? edgeFade : 0.0
                visible: valid && opacity > 0.01
                Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

                Image {
                    id: sFast
                    visible: false
                    source: sThumb.fSrc
                    sourceSize: views.decodeSize(400, 225)
                    smooth: true; asynchronous: true; cache: true
                }

                Shape {
                    anchors.fill: parent
                    preferredRendererType: Shape.CurveRenderer
                    ShapePath {
                        strokeColor: "transparent"
                        fillColor: "#0C101A"
                        startX: sandyStage.skewPx + 1; startY: 1
                        PathLine { x: sThumb.width - 1; y: 1 }
                        PathLine { x: sThumb.width - sandyStage.skewPx - 1; y: sThumb.height - 1 }
                        PathLine { x: 1; y: sThumb.height - 1 }
                        PathLine { x: sandyStage.skewPx + 1; y: 1 }
                    }
                }

                Shape {
                    anchors.fill: parent
                    opacity: sFast.status === Image.Ready ? 1.0 : 0.0
                    visible: opacity > 0.004
                    preferredRendererType: Shape.CurveRenderer
                    Behavior on opacity { enabled: !views.opening; NumberAnimation { duration: 75; easing.type: Easing.OutCubic } }
                    ShapePath {
                        strokeColor: "transparent"
                        fillItem: sFast
                        fillTransform: views.coverMatrix(sFast.implicitWidth, sFast.implicitHeight, sThumb.width, sThumb.height)
                        startX: sandyStage.skewPx + 1; startY: 1
                        PathLine { x: sThumb.width - 1; y: 1 }
                        PathLine { x: sThumb.width - sandyStage.skewPx - 1; y: sThumb.height - 1 }
                        PathLine { x: 1; y: sThumb.height - 1 }
                        PathLine { x: sandyStage.skewPx + 1; y: 1 }
                    }
                }

                Shape {
                    anchors.fill: parent
                    preferredRendererType: Shape.CurveRenderer
                    ShapePath {
                        fillColor: Qt.rgba(0, 0, 0, sThumb.isCenter ? 0.0 : (sThumb.isHovered ? 0.04 : 0.24))
                        strokeColor: sThumb.isCenter
                            ? views.wallpapers.settings.accentColor
                            : (sThumb.isHovered ? Qt.alpha("#FFFFFF", 0.78) : Qt.alpha("#FFFFFF", 0.22))
                        strokeWidth: sThumb.isCenter ? 2.4 : (sThumb.isHovered ? 1.6 : 1.0)
                        startX: sandyStage.skewPx + 1; startY: 1
                        PathLine { x: sThumb.width - 1; y: 1 }
                        PathLine { x: sThumb.width - sandyStage.skewPx - 1; y: sThumb.height - 1 }
                        PathLine { x: 1; y: sThumb.height - 1 }
                        PathLine { x: sandyStage.skewPx + 1; y: 1 }
                    }
                }
            }
        }

        MouseArea {
            x: 0
            y: sandyStage.stripTopY - 14
            width: parent.width
            height: sandyStage.stripH + 26
            z: 60
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            cursorShape: sandyStage.hoveredIdx >= 0 ? Qt.PointingHandCursor : Qt.ArrowCursor
            onPositionChanged: mouse => {
                const idx = sandyStage.hitTestStrip(mouse.x, mouse.y + y)
                if (idx !== sandyStage.hoveredIdx) {
                    sandyStage.hoveredIdx = idx
                    if (idx >= 0)
                        views.hoverIndex(idx)
                }
            }
            onExited: sandyStage.hoveredIdx = -1
            onClicked: mouse => {
                const idx = sandyStage.hitTestStrip(mouse.x, mouse.y + y)
                if (idx < 0 || idx >= views.totalCount) {
                    views.backgroundClicked()
                    return
                }
                const it = views.items[idx]
                if (!it)
                    return
                if (mouse.button === Qt.RightButton) {
                    views.selectIndex(idx)
                    const pt = mapToGlobal(mouse.x, mouse.y)
                    views.openContextMenu(it, pt.x, pt.y)
                    return
                }
                if (idx === views.safeIndex)
                    views.activateItem(it)
                else
                    views.selectIndex(idx)
            }
        }
    }

    // ════════════════════════════════════════════════════════════════════════
    // 10) COLLECTION STACK ("collection" — skwd-wall tilted 3D vertical card stack)
    // ════════════════════════════════════════════════════════════════════════
    Item {
        id: collectionStage
        anchors.fill: parent
        visible: views.stageMounted && views.viewMode === "collection" && views.totalCount > 0
        clip: true

        property real scrollPos: Math.max(0, views.safeIndex)
        property bool _snapScroll: false
        readonly property int centerIdx: Math.round(scrollPos)
        readonly property int poolSize: 11
        readonly property real visRadius: 4.0

        Behavior on scrollPos {
            enabled: !collectionStage._snapScroll && collectionStage.visible && views.activeVisible
            SpringAnimation { spring: 4.8; damping: 0.42; epsilon: 0.002 }
        }

        function syncScroll(target: int, immediate: bool) {
            const t = Math.max(0, target)
            if (immediate || !visible || !views.activeVisible) {
                _snapScroll = true; scrollPos = t; _snapScroll = false
                return
            }
            if (Math.abs(t - scrollPos) > 7) {
                _snapScroll = true
                scrollPos = t - Math.sign(t - scrollPos) * 4
                _snapScroll = false
            }
            scrollPos = t
        }

        onVisibleChanged: if (visible) syncScroll(views.safeIndex, true)
        Connections {
            target: views
            function onSafeIndexChanged() { collectionStage.syncScroll(views.safeIndex, false) }
            function onItemsChanged() { collectionStage.syncScroll(views.safeIndex, true) }
        }

        readonly property real baseH: Math.max(220, Math.min(390, Math.round(height * 0.38)))
        readonly property real baseW: Math.min(Math.round(width * 0.56), Math.round(baseH * 16 / 9))
        readonly property real stepY: Math.round(baseH * 0.22)
        readonly property real centerY: Math.round(height * 0.47)
        readonly property real stackBottomY: Math.min(height - 68, Math.round(centerY + baseH * 0.42 + stepY * 2.2))

        MouseArea { anchors.fill: parent; acceptedButtons: Qt.LeftButton | Qt.RightButton; onClicked: views.backgroundClicked() }
        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: event => views.handleWheel(event, 1)
        }

        Repeater {
            model: collectionStage.visible ? collectionStage.poolSize : 0

            delegate: Item {
                id: colCard
                required property int index

                readonly property int itemIdx: {
                    const c = collectionStage.centerIdx
                    const P = collectionStage.poolSize
                    const half = Math.floor(P / 2)
                    const cm = ((c % P) + P) % P
                    let d = ((index - cm) % P + P) % P
                    if (d > half) d -= P
                    return c + d
                }
                readonly property real relPos: itemIdx - collectionStage.scrollPos
                readonly property bool valid: itemIdx >= 0 && itemIdx < views.totalCount
                readonly property var itemData: valid ? views.items[itemIdx] : null
                readonly property real focusAmt: views.focusWeight(relPos)
                readonly property bool isCenter: itemIdx === views.safeIndex
                readonly property bool allowHiRes: !views.animPaused && Math.abs(relPos) < 0.32
                readonly property bool isCur: itemData ? views.itemIsCurrent(itemData) : false
                property real hoverAmt: colHover.containsMouse ? 1.0 : 0.0
                Behavior on hoverAmt { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }

                readonly property real sgn: relPos < 0 ? -1.0 : (relPos > 0 ? 1.0 : 0.0)
                readonly property real spreadY: sgn * 0.5 * (1.0 - focusAmt) * collectionStage.baseH * 0.24
                readonly property real edgeT: views.clamp01(collectionStage.visRadius + 1.0 - Math.abs(relPos))
                readonly property real edgeAlpha: edgeT * edgeT * (3.0 - 2.0 * edgeT)
                readonly property real tiltX: -46.0 * (1.0 - 0.78 * focusAmt) + 10.0 * hoverAmt * (1.0 - focusAmt)

                width: collectionStage.baseW
                height: collectionStage.baseH
                x: (collectionStage.width - width) * 0.5
                y: collectionStage.centerY + relPos * collectionStage.stepY + spreadY - focusAmt * 16.0 - hoverAmt * 10.0 * (1.0 - focusAmt) - height * 0.5
                z: 50 + Math.round(relPos * 6) + Math.round(focusAmt * 50) + (colHover.containsMouse ? 5 : 0)
                scale: Math.max(0.62, Math.min(1.14, 1.0 + relPos * 0.055)) * (1.0 + 0.06 * focusAmt) * (1.0 + 0.025 * hoverAmt * (1.0 - focusAmt))
                opacity: valid ? edgeAlpha : 0.0
                visible: valid && opacity > 0.008

                transform: Rotation {
                    origin.x: colCard.width * 0.5
                    origin.y: colCard.height * 0.5
                    axis { x: 1; y: 0; z: 0 }
                    angle: colCard.tiltX
                }

                // Soft shadow ledge beneath each tilted card (matching skwd-wall Collection shadow)
                Rectangle {
                    anchors.fill: parent
                    anchors.topMargin: 8
                    anchors.bottomMargin: -8
                    radius: views.sliceRoundCorners ? 14 : 0
                    color: Qt.rgba(0, 0, 0, 0.30)
                }

                RoundedCardMedia {
                    anchors.fill: parent
                    itemData: colCard.itemData
                    focused: colCard.isCenter
                    allowHiRes: colCard.allowHiRes
                    allowAnim: colCard.valid && colCard.isCenter
                    activeStage: collectionStage.visible
                    animTier: 1
                    radius: views.sliceRoundCorners ? 14 : 0
                    decodeW: 960
                    decodeH: 540
                    dimOpacity: Math.max(0.0, (1.0 - colCard.focusAmt) * (Math.min(0.42, 0.14 + Math.max(0.0, -colCard.relPos) * 0.07) - 0.14 * colCard.hoverAmt))
                    borderWidth: 1.0 + 1.4 * colCard.focusAmt + 0.4 * colCard.hoverAmt * (1.0 - colCard.focusAmt)
                    borderColor: colCard.focusAmt > 0.55
                        ? (colCard.isCur ? views.wallpapers.settings.accentColor : Qt.alpha("#FFFFFF", 0.94))
                        : (colHover.containsMouse ? Qt.alpha("#FFFFFF", 0.65) : Qt.alpha("#FFFFFF", 0.20))
                }

                readonly property real badgeAlpha: views.clamp01((focusAmt - 0.62) / 0.34)
                Rectangle {
                    opacity: colCard.badgeAlpha
                    visible: opacity > 0.01 && views.itemBadgeText(colCard.itemData) !== ""
                    anchors.left: parent.left; anchors.leftMargin: 14
                    anchors.top: parent.top; anchors.topMargin: 12
                    height: 22; width: colBadgeTxt.implicitWidth + 14; radius: 7
                    color: Qt.alpha("#090B12", 0.82); border.width: 1; border.color: Qt.alpha("#FFFFFF", 0.16)
                    Text { id: colBadgeTxt; anchors.centerIn: parent; text: views.itemBadgeText(colCard.itemData); color: "#FFFFFF"; font: views.wallpapers.settings.popupMicroFont }
                }

                Rectangle {
                    opacity: colCard.badgeAlpha
                    visible: opacity > 0.01 && views.itemIsLiveWe(colCard.itemData)
                    anchors.right: parent.right; anchors.rightMargin: 14
                    anchors.top: parent.top; anchors.topMargin: 12
                    height: 22; width: colLiveRow.implicitWidth + 14; radius: 11
                    color: Qt.alpha("#090B12", 0.82); border.width: 1; border.color: Qt.alpha(views.wallpapers.settings.accentColor, 0.65)
                    Row {
                        id: colLiveRow; anchors.centerIn: parent; spacing: 5
                        Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 6; height: 6; radius: 3; color: views.wallpapers.settings.accentColor }
                        Text { anchors.verticalCenter: parent.verticalCenter; text: qsTr("LIVE"); color: "#FFFFFF"; font: views.wallpapers.settings.popupMicroFont }
                    }
                }

                Rectangle {
                    opacity: colCard.badgeAlpha
                    visible: opacity > 0.01 && colCard.isCur
                    anchors.left: parent.left; anchors.leftMargin: 14
                    anchors.bottom: parent.bottom; anchors.bottomMargin: 12
                    height: 24; width: colActTxt.implicitWidth + 16; radius: 7
                    color: views.wallpapers.settings.accentColor
                    Text { id: colActTxt; anchors.centerIn: parent; text: qsTr("✓ Active"); color: views.wallpapers.settings.textOnAccentColor; font: views.wallpapers.settings.popupMicroFont }
                }

                MouseArea {
                    id: colHover
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    cursorShape: Qt.PointingHandCursor
                    onEntered: {
                        if (colCard.valid && colCard.itemIdx >= 0)
                            views.hoverIndex(colCard.itemIdx)
                    }
                    onClicked: mouse => {
                        if (!colCard.valid || !colCard.itemData)
                            return
                        if (mouse.button === Qt.RightButton) {
                            views.selectIndex(colCard.itemIdx)
                            const pt = mapToGlobal(mouse.x, mouse.y)
                            views.openContextMenu(colCard.itemData, pt.x, pt.y)
                            return
                        }
                        if (colCard.isCenter)
                            views.activateItem(colCard.itemData)
                        else
                            views.selectIndex(colCard.itemIdx)
                    }
                }
            }
        }
    }

    // ═══════════════════════════════════════════════════════════════════════════
    // 12) 3D ORBITAL RING (INFINITE CYLINDRICAL 3D RING WITH POINTER TILT)
    // ═══════════════════════════════════════════════════════════════════════════
    Item {
        id: orbitStage
        anchors.fill: parent
        visible: views.viewMode === "orbit" && views.totalCount > 0 && views.stageMounted

        readonly property int poolSize: Math.min(11, Math.max(0, views.totalCount))
        readonly property int ringSlots: Math.max(5, Math.min(11, views.totalCount))
        property int targetScrollIdx: 0
        property real scrollPos: 0
        property bool _snapScroll: true
        readonly property int centerIdx: Math.round(scrollPos)

        Behavior on scrollPos {
            enabled: !orbitStage._snapScroll && orbitStage.visible && views.activeVisible
            SpringAnimation { spring: 4.8; damping: 0.42; epsilon: 0.002 }
        }

        function stepVirtualBy(delta: int) {
            targetScrollIdx += delta
            scrollPos = targetScrollIdx
        }

        function syncToSafe(immediate: bool) {
            const n = views.totalCount
            if (n <= 0) return
            const safe = Math.max(0, Math.min(n - 1, views.safeIndex))
            if (immediate || !visible || !views.activeVisible) {
                _snapScroll = true
                targetScrollIdx = safe
                scrollPos = safe
                _snapScroll = false
                return
            }
            const curMod = ((targetScrollIdx % n) + n) % n
            if (curMod === safe) return
            const posMod = ((scrollPos % n) + n) % n
            let diff = safe - posMod
            if (diff > n * 0.5) diff -= n
            else if (diff < -n * 0.5) diff += n
            targetScrollIdx = Math.round(scrollPos + diff)
            scrollPos = targetScrollIdx
        }

        onVisibleChanged: if (visible) syncToSafe(true)
        Connections {
            target: views
            function onSafeIndexChanged() { orbitStage.syncToSafe(false) }
            function onItemsChanged() { orbitStage.syncToSafe(true) }
        }

        readonly property real rawCardH: Math.max(210, Math.min(380, Math.round(height * 0.38)))
        readonly property real cardW: Math.min(Math.round(width * 0.42), Math.round(rawCardH * 16 / 9))
        readonly property real cardH: Math.round(cardW * 9 / 16)
        readonly property real rx: Math.min(width * 0.38, cardW * 1.42)
        readonly property real ry: Math.max(64, Math.min(136, height * 0.135))
        readonly property real centerY: height * 0.455
        readonly property real orbitBottomY: Math.min(height - 64, Math.round(centerY + ry + cardH * 0.50))

        MouseArea { anchors.fill: parent; acceptedButtons: Qt.LeftButton | Qt.RightButton; onClicked: views.backgroundClicked() }
        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: event => views.handleWheel(event, 1)
        }

        Repeater {
            model: orbitStage.visible ? orbitStage.poolSize : 0

            delegate: Item {
                id: orbCard
                required property int index

                readonly property int vIdx: {
                    const c = orbitStage.centerIdx
                    const P = Math.max(1, orbitStage.poolSize)
                    const half = Math.floor(P / 2)
                    const cm = ((c % P) + P) % P
                    let d = ((index - cm) % P + P) % P
                    if (d > half) d -= P
                    return c + d
                }
                readonly property int itemIdx: views.totalCount > 0 ? (((vIdx % views.totalCount) + views.totalCount) % views.totalCount) : -1
                readonly property real relPos: vIdx - orbitStage.scrollPos
                readonly property bool valid: itemIdx >= 0 && itemIdx < views.totalCount
                readonly property var itemData: valid ? views.items[itemIdx] : null
                readonly property real focusAmt: views.focusWeight(relPos)
                readonly property bool isCenter: itemIdx === views.safeIndex && Math.abs(relPos) < 0.65
                readonly property real theta: relPos * (2.0 * Math.PI / orbitStage.ringSlots)
                readonly property real sTh: Math.sin(theta)
                readonly property real cTh: Math.cos(theta)
                readonly property real depth01: (cTh + 1.0) * 0.5
                property real hoverAmt: orbHover.containsMouse ? 1.0 : 0.0
                Behavior on hoverAmt { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                readonly property bool isCur: itemData ? views.itemIsCurrent(itemData) : false

                width: orbitStage.cardW
                height: orbitStage.cardH
                x: orbitStage.width * 0.5 + sTh * orbitStage.rx - width * 0.5
                y: orbitStage.centerY + (cTh - 0.12) * orbitStage.ry - focusAmt * 20.0 - hoverAmt * 14.0 * (1.0 - focusAmt) - height * 0.5
                z: Math.round(100 + cTh * 60 + focusAmt * 30 + (orbHover.containsMouse ? 10 : 0))
                scale: (0.54 + 0.46 * depth01) * (1.0 + 0.09 * focusAmt) * (1.0 + 0.04 * hoverAmt * (1.0 - focusAmt))
                opacity: valid ? (0.28 + 0.72 * Math.pow(depth01, 0.75)) : 0.0
                visible: valid && opacity > 0.01

                transform: [
                    Rotation {
                        origin.x: orbCard.width * 0.5; origin.y: orbCard.height * 0.5
                        axis { x: 0; y: 1; z: 0 }
                        angle: -orbCard.sTh * 56.0 * (1.0 - 0.28 * orbCard.focusAmt)
                    },
                    Rotation {
                        origin.x: orbCard.width * 0.5; origin.y: orbCard.height * 0.5
                        axis { x: 0; y: 0; z: 1 }
                        angle: -orbCard.sTh * 4.2 * (1.0 - orbCard.focusAmt)
                    }
                ]

                RoundedCardMedia {
                    anchors.fill: parent
                    itemData: orbCard.itemData
                    focused: orbCard.isCenter
                    allowHiRes: !views.animPaused && Math.abs(orbCard.relPos) < 0.35
                    allowAnim: orbCard.valid && (orbCard.isCenter || (Math.abs(orbCard.relPos) <= 1.25 && orbCard.cTh > 0.2 && views.animWave >= 2))
                    activeStage: orbitStage.visible
                    animTier: orbCard.isCenter ? 1 : 2
                    radius: views.sliceRoundCorners ? 16 : 0
                    decodeW: 960; decodeH: 540
                    dimOpacity: Math.max(0.0, (1.0 - orbCard.focusAmt) * (0.42 * (1.0 - orbCard.depth01) + 0.14 - 0.18 * orbCard.hoverAmt))
                    borderWidth: 1.0 + 1.5 * orbCard.focusAmt + 0.4 * orbCard.hoverAmt * (1.0 - orbCard.focusAmt)
                    borderColor: orbCard.focusAmt > 0.55
                        ? (orbCard.isCur ? views.wallpapers.settings.accentColor : Qt.alpha("#FFFFFF", 0.94))
                        : (orbHover.containsMouse ? Qt.alpha("#FFFFFF", 0.72) : Qt.alpha("#FFFFFF", 0.22 * (0.4 + 0.6 * orbCard.depth01)))
                }

                MouseArea {
                    id: orbHover
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    cursorShape: Qt.PointingHandCursor
                    onEntered: if (orbCard.valid && orbCard.itemIdx >= 0) views.hoverIndex(orbCard.itemIdx)
                    onClicked: mouse => {
                        if (!orbCard.valid || !orbCard.itemData) return
                        if (mouse.button === Qt.RightButton) {
                            orbitStage.targetScrollIdx = orbCard.vIdx
                            orbitStage.scrollPos = orbCard.vIdx
                            views.selectIndex(orbCard.itemIdx)
                            const pt = mapToGlobal(mouse.x, mouse.y)
                            views.openContextMenu(orbCard.itemData, pt.x, pt.y)
                            return
                        }
                        if (orbCard.isCenter)
                            views.activateItem(orbCard.itemData)
                        else {
                            orbitStage.targetScrollIdx = orbCard.vIdx
                            orbitStage.scrollPos = orbCard.vIdx
                            views.selectIndex(orbCard.itemIdx)
                        }
                    }
                }
            }
        }
    }
}
