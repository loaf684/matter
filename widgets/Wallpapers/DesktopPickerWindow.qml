pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Yasb
import Yasb.Common

// Dedicated ZERO-BLUR transparent Desktop Quick Preview Window (right-edge hover & Ctrl+Alt+W)
Window {
    id: dWin

    required property var wallpapers
    required property var library
    required property string screenName
    required property rect screenArea
    property real reveal: 0
    property bool closing: false
    property bool autoPresent: true
    property double openedAt: 0
    property int selectedIndex: 0
    property int currentRev: 0
    property bool layoutDrawerOpen: false
    property int lastSelectIdx: -1
    property int lastSelectDir: 1

    Connections {
        target: dWin.library
        function onCurrentChanged() { dWin.currentRev++ }
    }

    readonly property string currentWallpaperNorm: {
        void currentRev
        void wallpapers.stateRev
        if (wallpapers.weActive && wallpapers.weActiveProjectPath !== "")
            return wallpapers.normalizePath(wallpapers.weActiveProjectPath)
        if (wallpapers.lastAppliedImagePath !== "")
            return wallpapers.normalizePath(wallpapers.lastAppliedImagePath)
        const idx = library.currentIndex(screenName)
        return idx >= 0 && idx < library.images.length ? wallpapers.normalizePath(library.images[idx].path) : ""
    }

    // Unified auto-feed combining Local Gallery + Installed WE + Favorites + Top 30 Hot Wallhaven + Top 30 Trending 7d WE
    readonly property var desktopItems: {
        void wallpapers.stateRev
        void wallpapers.galleryThumbCacheRev
        void wallpapers.hiddenMap
        void wallpapers.favoriteMap
        void wallpapers.favoriteCanonMap
        void wallpapers.favoriteWhMap
        void wallpapers.desktopSources
        void wallpapers.desktopWhHotItems
        void wallpapers.desktopWeTrendItems

        const hidden = wallpapers.hiddenMap || {}
        const picked = Array.isArray(wallpapers.desktopSources) ? wallpapers.desktopSources : []
        const srcs = picked.length > 0 ? picked : wallpapers.desktopSourceOptions
        const wantGallery = srcs.indexOf("gallery") >= 0
        const wantWe = srcs.indexOf("we") >= 0
        const wantFavs = srcs.indexOf("favorites") >= 0
        const wantWh = srcs.indexOf("wallhaven") >= 0
        const wantWeTrend = srcs.indexOf("we_workshop") >= 0

        const buildLocal = () => {
            const arr = []
            const imgs = library.images
            for (let i = 0; i < imgs.length; i++) {
                const img = imgs[i]
                const norm = wallpapers.normalizePath(img.path)
                if (hidden[norm] || hidden[wallpapers.canonicalFavKeyFromId(norm)])
                    continue
                arr.push({
                    kind: "static",
                    id: norm,
                    path: img.path,
                    previewPath: img.path,
                    fastThumbPath: wallpapers.galleryFastThumbForPath(img.path),
                    hdPreviewPath: wallpapers.galleryHdThumbForPath(img.path),
                    previewIsGif: false,
                    norm: norm,
                    title: wallpapers.stemOf(img),
                    openDir: wallpapers.folderDirOf(img.path)
                })
            }
            return arr
        }

        const buildWe = () => {
            const arr = []
            const raw = wallpapers.weItems || []
            for (let i = 0; i < raw.length; i++) {
                const w = raw[i]
                const wPath = w ? (w.projectPath || w.path || "") : ""
                if (!w || wPath === "" || w.builtin) continue
                const norm = wallpapers.normalizePath(wPath)
                if (hidden[norm] || hidden[wallpapers.canonicalFavKeyFromId(norm)])
                    continue
                const prev = String(w.previewPath || "")
                const animP = String(w.animPreviewPath || wallpapers.weAnimPreviewForDir(w.dir || ""))
                arr.push({
                    kind: "we",
                    id: norm,
                    norm: norm,
                    path: wPath,
                    previewPath: prev,
                    animPreviewPath: animP,
                    previewRev: Number(w.previewRev || 0),
                    previewIsGif: animP !== "",
                    title: w.title || "Wallpaper Engine",
                    weType: (w.type || "scene").toLowerCase(),
                    workshopId: w.workshopId || "",
                    dependency: w.dependency || "",
                    missingDependency: !!w.missingDependency,
                    openDir: w.dir || ""
                })
            }
            return arr
        }

        const filterHidden = list => {
            const out = []
            for (let i = 0; i < list.length; i++) {
                const it = list[i]
                if (!it) continue
                if (hidden[it.norm] || hidden[wallpapers.canonicalFavKeyForItem(it)])
                    continue
                out.push(it)
            }
            return out
        }

        const localArr = (wantGallery || wantFavs) ? buildLocal() : []
        const weArr = (wantWe || wantFavs) ? buildWe() : []
        const whHot = wantWh ? filterHidden(wallpapers.desktopWhHotItems || []) : []
        const weTrend = wantWeTrend ? filterHidden(wallpapers.desktopWeTrendItems || []) : []

        const favs = []
        if (wantFavs) {
            const seenF = {}
            const pushFav = (it, key) => {
                if (!it) return
                const k = String(key || wallpapers.canonicalFavKeyForItem(it) || it.id || it.norm || "").toLowerCase()
                if (k !== "" && seenF[k]) return
                if (k !== "") seenF[k] = true
                favs.push(it)
            }
            // Installed Wallpaper Engine favorites first (live HD preview)
            for (const it of weArr) {
                if (wallpapers.isFavoriteItem(it))
                    pushFav(it, wallpapers.canonicalFavKeyForItem(it) || it.norm)
            }
            // Wallhaven + unsubscribed Steam Workshop favorites from persisted snapshots
            const snaps = wallpapers.favoriteWhMap || {}
            for (const k in snaps) {
                const s = snaps[k]
                if (!s || !s.id || !wallpapers.isFavoriteItem(s))
                    continue
                const canon = wallpapers.canonicalFavKeyForItem(s)
                if (s.kind === "we_workshop") {
                    const wsId = String(s.wsId || "")
                    if (wsId === "") continue
                    const norm = "wews:" + wsId.toLowerCase()
                    if (hidden[norm] || hidden[canon]) continue
                    pushFav({
                        kind: "we_workshop",
                        id: "wews:" + wsId,
                        wsId: wsId,
                        norm: norm,
                        title: s.title || ("Workshop #" + wsId),
                        description: s.description || "",
                        thumbUrl: s.thumbUrl || s.fullUrl || "",
                        fullUrl: s.fullUrl || s.thumbUrl || "",
                        url: s.url || ("https://steamcommunity.com/sharedfiles/filedetails/?id=" + wsId),
                        weType: (s.weType || "scene").toLowerCase(),
                        resolution: s.resolution || "",
                        tags: Array.isArray(s.tags) ? s.tags : [],
                        previewIsGif: false
                    }, canon || norm)
                } else if (s.kind === "wallhaven") {
                    const norm = String(s.norm || ("wh:" + String(s.whId || "").toLowerCase()))
                    if (hidden[norm] || hidden[canon]) continue
                    pushFav(s, canon || norm)
                }
            }
            // Local Gallery favorites
            for (const it of localArr) {
                if (wallpapers.isFavoriteItem(it))
                    pushFav(it, wallpapers.canonicalFavKeyForItem(it) || it.norm)
            }
        }

        const out = []
        const seen = {}
        const push = list => {
            for (let i = 0; i < list.length; i++) {
                const it = list[i]
                if (!it) continue
                const k = String(wallpapers.canonicalFavKeyForItem(it) || it.id || "").toLowerCase()
                if (k !== "" && seen[k]) continue
                if (k !== "") seen[k] = true
                out.push(it)
            }
        }
        if (wantGallery) push(localArr)
        if (wantWe) push(weArr)
        push(favs)
        if (wantWh) push(whHot)
        if (wantWeTrend) push(weTrend)
        return out
    }

    readonly property int safeIndex: desktopItems.length > 0 ? Math.max(0, Math.min(desktopItems.length - 1, selectedIndex)) : -1
    readonly property var selectedItem: (safeIndex >= 0 && safeIndex < desktopItems.length) ? desktopItems[safeIndex] : null

    function prewarmDesktopIdx(idx: int) {
        if (idx < 0 || idx >= desktopItems.length) return
        const it = desktopItems[idx]
        if (it && (it.kind === "static" || it.kind === "we")) {
            wallpapers.scheduleSubjectPrewarm(
                wallpapers.subjectPreviewPathForItem(it),
                it.kind === "we",
                it.title || "",
                Array.isArray(it.tags) ? it.tags.join(",") : ""
            )
        }
    }

    function selectIdx(idx: int) {
        if (desktopItems.length === 0) return
        const clamped = Math.max(0, Math.min(desktopItems.length - 1, idx))
        if (lastSelectIdx >= 0 && clamped !== lastSelectIdx) {
            let delta = clamped - lastSelectIdx
            const n = desktopItems.length
            if (wallpapers.viewMode === "radial" && Math.abs(delta) > n * 0.5)
                delta = delta > 0 ? (delta - n) : (delta + n)
            lastSelectDir = delta >= 0 ? 1 : -1
        }
        lastSelectIdx = clamped
        selectedIndex = clamped
        desktopPrewarmTimer.restart()
    }

    function applyDesktopItem(item: var) {
        if (!item) return
        const targetScr = wallpapers.pickerTargetMonitor
        if (targetScr >= 0 && wallpapers.isMonitorLocked(targetScr)) {
            wallpapers.showToast(qsTr("Display %1 is locked — unlock it first").arg(targetScr + 1))
            return
        }
        if (item.kind === "static") {
            wallpapers.applyLocalStaticFile(item.path, targetScr, item.title || "", "")
        } else if (item.kind === "we") {
            wallpapers.applyWeWallpaper(item, targetScr)
        } else if (item.kind === "wallhaven") {
            const savedP = wallpapers.whSavedPath(item)
            const cachedP = wallpapers.whCachedPath(item)
            const localReady = (savedP !== "" && FileStore.exists(savedP)) || (cachedP !== "" && FileStore.exists(cachedP))
            wallpapers.downloadWallhaven(item, "set", targetScr)
            if (!localReady)
                wallpapers.showToast(qsTr("Downloading & applying wallpaper…"))
        } else if (item.kind === "we_workshop") {
            const inst = wallpapers.findInstalledWeByWorkshopId(item.wsId)
            if (inst) {
                wallpapers.applyWeWallpaper(inst, targetScr)
            } else {
                const st = wallpapers.weWorkshopState(item.wsId)
                if (!st.downloading && !st.downloadPending && st.busyAction === "") {
                    wallpapers.subscribeWeWorkshop(item.wsId, true)
                } else {
                    wallpapers.weWsAutoApplyId = String(item.wsId || "").trim()
                    wallpapers.addWeWsPollingId(item.wsId)
                    wallpapers.showToast(qsTr("Downloading — will apply automatically when ready…"))
                }
            }
        }
    }

    function syncSelectedToCurrent() {
        if (desktopItems.length <= 0 || currentWallpaperNorm === "")
            return
        for (let i = 0; i < desktopItems.length; i++) {
            const it = desktopItems[i]
            let match = it && it.norm === currentWallpaperNorm
            if (!match && it && it.kind === "wallhaven") {
                const sp = wallpapers.whSavedPath(it)
                if (sp !== "" && wallpapers.normalizePath(sp) === currentWallpaperNorm)
                    match = true
            }
            if (!match && it && it.kind === "we_workshop") {
                const inst = wallpapers.findInstalledWeByWorkshopId(it.wsId)
                const ip = inst ? (inst.projectPath || inst.path || "") : ""
                if (ip !== "" && wallpapers.normalizePath(ip) === currentWallpaperNorm)
                    match = true
            }
            if (match) {
                selectedIndex = i
                break
            }
        }
    }

    onDesktopItemsChanged: {
        if (!visible)
            syncSelectedToCurrent()
    }

    onCurrentWallpaperNormChanged: {
        if (!visible)
            syncSelectedToCurrent()
    }

    function present() {
        dFadeOut.stop()
        closing = false
        openedAt = Date.now()
        reveal = 0
        syncSelectedToCurrent()
        visible = true
        requestActivate()
        dKeyScope.forceActiveFocus()
        dFadeIn.restart()
        desktopPostOpenTimer.restart()
    }

    function dismiss() {
        if (closing || !visible) return
        desktopPrewarmTimer.stop()
        desktopPostOpenTimer.stop()
        dCtxMenu.open = false
        layoutDrawerOpen = false
        closing = true
        dFadeIn.stop()
        dFadeOut.start()
    }

    function dismissImmediate() {
        if (!visible) return
        desktopPrewarmTimer.stop()
        desktopPostOpenTimer.stop()
        dCtxMenu.open = false
        layoutDrawerOpen = false
        closing = false
        dFadeIn.stop()
        dFadeOut.stop()
        reveal = 0
        visible = false
    }

    title: "MatterDesktopPreview"
    flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.NoDropShadowWindowHint
    color: "transparent"
    x: screenArea.x
    y: screenArea.y
    width: screenArea.width
    height: screenArea.height

    Component.onCompleted: {
        if (autoPresent)
            present()
        else
            syncSelectedToCurrent()
    }
    Component.onDestruction: {
        desktopPrewarmTimer.stop()
        desktopPostOpenTimer.stop()
    }
    onVisibleChanged: {
        if (!visible) {
            desktopPrewarmTimer.stop()
            desktopPostOpenTimer.stop()
            wallpapers.drainPendingWeHdExtract()
        }
    }
    onActiveChanged: {
        if (visible && !closing && !active && Date.now() - openedAt > 360)
            dismiss()
    }

    // Run background live-host / subject-worker prewarm AFTER the 170ms open fade so Frame 1 stays hitch-free
    Timer {
        id: desktopPostOpenTimer
        interval: 210
        repeat: false
        onTriggered: {
            if (!dWin.visible || dWin.closing)
                return
            if (dWin.wallpapers.weInstalled && dWin.wallpapers.weRunning)
                dWin.wallpapers.ensureLiveHost(false)
            if (dWin.wallpapers.transitionPoolNeedsPrep(dWin.wallpapers.activeTransition, ""))
                dWin.wallpapers.ensureSubjectWorker(false)
            if (dWin.safeIndex >= 0)
                dWin.wallpapers.prewarmItemAndNeighbors(dWin.desktopItems, dWin.safeIndex, dWin.wallpapers.viewMode === "radial", dWin.lastSelectDir)
        }
    }

    Timer {
        id: desktopPrewarmTimer
        interval: 180
        repeat: false
        onTriggered: {
            if (dWin.visible && !dWin.closing && dWin.safeIndex >= 0)
                dWin.wallpapers.prewarmItemAndNeighbors(dWin.desktopItems, dWin.safeIndex, dWin.wallpapers.viewMode === "radial", dWin.lastSelectDir)
        }
    }

    NumberAnimation { id: dFadeIn; target: dWin; property: "reveal"; to: 1; duration: 170; easing.type: Easing.OutCubic }
    SequentialAnimation {
        id: dFadeOut
        NumberAnimation { target: dWin; property: "reveal"; to: 0; duration: 120; easing.type: Easing.InCubic }
        ScriptAction { script: { dWin.visible = false; dWin.closing = false } }
    }

    FocusScope {
        id: dKeyScope
        anchors.fill: parent
        focus: true
        opacity: dWin.reveal

        transform: Translate { y: (1 - dWin.reveal) * 14 }

        Keys.onEscapePressed: event => {
            if (event.isAutoRepeat) { event.accepted = true; return }
            if (dCtxMenu.open) { dCtxMenu.open = false; event.accepted = true; return }
            if (dWin.layoutDrawerOpen) { dWin.layoutDrawerOpen = false; event.accepted = true; return }
            dWin.dismiss()
            event.accepted = true
        }
        Keys.onReturnPressed: event => {
            if (event.isAutoRepeat) { event.accepted = true; return }
            if (!dWin.layoutDrawerOpen && dWin.selectedItem) dWin.applyDesktopItem(dWin.selectedItem)
            event.accepted = true
        }
        Keys.onEnterPressed: event => {
            if (event.isAutoRepeat) { event.accepted = true; return }
            if (!dWin.layoutDrawerOpen && dWin.selectedItem) dWin.applyDesktopItem(dWin.selectedItem)
            event.accepted = true
        }
        Keys.onPressed: event => {
            if (event.key === Qt.Key_Left || event.key === Qt.Key_Up) { pureDesktopViews.stepBy(-1); event.accepted = true }
            else if (event.key === Qt.Key_Right || event.key === Qt.Key_Down) { pureDesktopViews.stepBy(1); event.accepted = true }
            else if (event.key === Qt.Key_PageUp) { pureDesktopViews.stepBy(-5); event.accepted = true }
            else if (event.key === Qt.Key_PageDown) { pureDesktopViews.stepBy(5); event.accepted = true }
            else if (event.key === Qt.Key_Home) { dWin.selectIdx(0); event.accepted = true }
            else if (event.key === Qt.Key_End) { dWin.selectIdx(dWin.desktopItems.length - 1); event.accepted = true }
            else if (event.key === Qt.Key_F && dWin.selectedItem) {
                if (!event.isAutoRepeat) wallpapers.toggleFavoriteItem(dWin.selectedItem)
                event.accepted = true
            }
            else if (event.key === Qt.Key_L) {
                if (!event.isAutoRepeat) dWin.layoutDrawerOpen = !dWin.layoutDrawerOpen
                event.accepted = true
            }
        }

        Rectangle {
            anchors.fill: parent
            color: Qt.rgba(0, 0, 0, 0.01)
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                onClicked: dWin.dismiss()
            }
        }

        WallpaperViews {
            id: pureDesktopViews
            anchors.fill: parent
            wallpapers: dWin.wallpapers
            items: dWin.desktopItems
            selectedIndex: dWin.safeIndex
            viewMode: dWin.wallpapers.viewMode
            sliceSkew: dWin.wallpapers.sliceSkew
            sliceRoundCorners: dWin.wallpapers.sliceRoundCorners
            slicePreset: dWin.wallpapers.slicePreset
            hexRadius: dWin.wallpapers.hexRadius
            hexArc: dWin.wallpapers.hexArc
            currentWallpaperNorm: dWin.currentWallpaperNorm
            activeVisible: dWin.visible && !dWin.closing
            stageMounted: true
            opening: dWin.visible && !dWin.closing && dWin.reveal < 0.98
            desktopMode: true
            onSelectIndex: idx => dWin.selectIdx(idx)
            onHoverIndex: idx => dWin.prewarmDesktopIdx(idx)
            onActivateItem: item => dWin.applyDesktopItem(item)
            onOpenContextMenu: (item, sx, sy) => dCtxMenu.openFor(item, sx, sy)
            onBackgroundClicked: {
                if (dCtxMenu.open) dCtxMenu.open = false
                else if (dWin.layoutDrawerOpen) dWin.layoutDrawerOpen = false
                else dWin.dismiss()
            }
        }

        Item {
            id: dCtxMenu
            property bool open: false
            property var item: null
            property real menuX: 0
            property real menuY: 0

            anchors.fill: parent
            visible: open
            z: 30

            function openFor(it: var, sx: real, sy: real) {
                if (!it) return
                item = it
                const estW = 196
                const estH = (it.openDir ? 4 : 3) * 32 + 12
                const lx = sx - dWin.x
                const ly = sy - dWin.y
                menuX = Math.max(12, Math.min(dWin.width - estW - 12, lx))
                menuY = Math.max(12, Math.min(dWin.height - estH - 12, ly))
                open = true
            }

            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                onClicked: dCtxMenu.open = false
            }

            Rectangle {
                x: dCtxMenu.menuX
                y: dCtxMenu.menuY
                width: 196
                height: dCtxCol.implicitHeight + 12
                radius: 12
                color: Qt.alpha("#090C14", 0.94)
                border.width: 1
                border.color: Qt.alpha("#FFFFFF", 0.16)

                Column {
                    id: dCtxCol
                    anchors.fill: parent
                    anchors.margins: 6
                    spacing: 2

                    Rectangle {
                        width: parent.width; height: 30; radius: 7
                        color: dCtxApplyH.containsMouse ? Qt.alpha("#FFFFFF", 0.14) : "transparent"
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.left: parent.left; anchors.leftMargin: 10
                            text: qsTr("Apply Wallpaper")
                            color: "#FFFFFF"
                            font: dWin.wallpapers.settings.popupMicroFont
                        }
                        MouseArea {
                            id: dCtxApplyH
                            anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                const it = dCtxMenu.item
                                dCtxMenu.open = false
                                dWin.applyDesktopItem(it)
                            }
                        }
                    }

                    Rectangle {
                        readonly property bool favOn: {
                            void dWin.wallpapers.favoriteMap
                            void dWin.wallpapers.favoriteCanonMap
                            return dCtxMenu.item !== null && dWin.wallpapers.isFavoriteItem(dCtxMenu.item)
                        }
                        width: parent.width; height: 30; radius: 7
                        color: dCtxFavH.containsMouse ? Qt.alpha("#FFFFFF", 0.14) : "transparent"
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.left: parent.left; anchors.leftMargin: 10
                            text: parent.favOn ? qsTr("Remove Favorite") : qsTr("Add to Favorites")
                            color: parent.favOn ? "#FBBF24" : "#FFFFFF"
                            font: dWin.wallpapers.settings.popupMicroFont
                        }
                        MouseArea {
                            id: dCtxFavH
                            anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                const it = dCtxMenu.item
                                dCtxMenu.open = false
                                if (it) dWin.wallpapers.toggleFavoriteItem(it)
                            }
                        }
                    }

                    Rectangle {
                        width: parent.width; height: 30; radius: 7
                        color: dCtxMgrH.containsMouse ? Qt.alpha("#FFFFFF", 0.14) : "transparent"
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.left: parent.left; anchors.leftMargin: 10
                            text: qsTr("Open in Manager")
                            color: "#FFFFFF"
                            font: dWin.wallpapers.settings.popupMicroFont
                        }
                        MouseArea {
                            id: dCtxMgrH
                            anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                dCtxMenu.open = false
                                dWin.dismissImmediate()
                                dWin.wallpapers.openManagerWindow()
                            }
                        }
                    }

                    Rectangle {
                        visible: !!(dCtxMenu.item && dCtxMenu.item.openDir)
                        width: parent.width; height: 30; radius: 7
                        color: dCtxDirH.containsMouse ? Qt.alpha("#FFFFFF", 0.14) : "transparent"
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.left: parent.left; anchors.leftMargin: 10
                            text: qsTr("Open Folder")
                            color: "#FFFFFF"
                            font: dWin.wallpapers.settings.popupMicroFont
                        }
                        MouseArea {
                            id: dCtxDirH
                            anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                const dir = dCtxMenu.item ? (dCtxMenu.item.openDir || "") : ""
                                dCtxMenu.open = false
                                if (dir !== "") dWin.wallpapers.openInExplorer(dir)
                            }
                        }
                    }
                }
            }
        }

        Rectangle {
            visible: dWin.selectedItem !== null && dWin.desktopItems.length > 0
            anchors.horizontalCenter: parent.horizontalCenter
            y: Math.min(parent.height - height - 22, pureDesktopViews.stripBottomY + 18)
            height: 40
            width: Math.min(parent.width - 48, dBotRow.implicitWidth + 20)
            radius: 20
            color: Qt.alpha("#090C14", 0.84)
            border.width: 1
            border.color: Qt.alpha("#FFFFFF", 0.16)
            z: 15

            MouseArea { anchors.fill: parent; acceptedButtons: Qt.LeftButton | Qt.RightButton }

            Row {
                id: dBotRow
                anchors.centerIn: parent
                spacing: 10

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(implicitWidth, 300)
                    elide: Text.ElideRight
                    text: dWin.selectedItem ? (dWin.selectedItem.title || "") : ""
                    color: "#FFFFFF"
                    font: dWin.wallpapers.settings.popupSmallFont
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: {
                        const it = dWin.selectedItem
                        if (!it) return ""
                        const tag = it.kind === "we" ? "Wallpaper Engine"
                            : it.kind === "we_workshop" ? "WE Trending 7d"
                            : it.kind === "wallhaven" ? "Wallhaven Hot"
                            : "Gallery"
                        return `${tag}  ·  ${dWin.safeIndex + 1} / ${dWin.desktopItems.length}`
                    }
                    color: Qt.alpha("#FFFFFF", 0.62)
                    font: dWin.wallpapers.settings.popupMicroFont
                }

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 26; height: 26; radius: 13
                    readonly property bool favOn: {
                        void dWin.wallpapers.favoriteMap
                        void dWin.wallpapers.favoriteCanonMap
                        return dWin.selectedItem !== null && dWin.wallpapers.isFavoriteItem(dWin.selectedItem)
                    }
                    color: dBotFavH.containsMouse ? Qt.alpha("#FFFFFF", 0.16) : Qt.alpha("#FFFFFF", 0.08)
                    border.width: 1
                    border.color: favOn ? Qt.alpha("#FBBF24", 0.7) : Qt.alpha("#FFFFFF", 0.14)

                    Text {
                        anchors.centerIn: parent
                        text: dWin.wallpapers.theme.icons.star
                        color: parent.favOn ? "#FBBF24" : Qt.alpha("#FFFFFF", 0.85)
                        font.family: parent.favOn ? dWin.wallpapers.theme.iconFillFontFamily : dWin.wallpapers.theme.iconFontFamily
                        font.pixelSize: 13 + dWin.wallpapers.theme.iconSizeAdjust
                    }

                    MouseArea {
                        id: dBotFavH
                        anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: if (dWin.selectedItem) dWin.wallpapers.toggleFavoriteItem(dWin.selectedItem)
                    }
                }

                // Target Monitor Selector chip (All / Display 1 / Display 2… + Lock indicator)
                Rectangle {
                    id: dMonTargetChip
                    readonly property int monCount: Math.max(1, dWin.library.screenCount())
                    readonly property int curTarget: dWin.wallpapers.pickerTargetMonitor
                    readonly property bool curLocked: {
                        void dWin.wallpapers.lockedMonitors
                        return curTarget >= 0 ? dWin.wallpapers.isMonitorLocked(curTarget) : dWin.wallpapers.allMonitorsLocked()
                    }
                    anchors.verticalCenter: parent.verticalCenter
                    height: 26
                    width: dMonTargetRow.implicitWidth + 14
                    radius: 13
                    color: curLocked
                        ? Qt.alpha("#F59E0B", 0.24)
                        : (curTarget >= 0 ? Qt.alpha(dWin.wallpapers.settings.accentColor, 0.22) : (dMonH.containsMouse ? Qt.alpha("#FFFFFF", 0.16) : Qt.alpha("#FFFFFF", 0.08)))
                    border.width: 1
                    border.color: curLocked
                        ? Qt.alpha("#F59E0B", 0.65)
                        : (curTarget >= 0 ? Qt.alpha(dWin.wallpapers.settings.accentColor, 0.60) : Qt.alpha("#FFFFFF", 0.14))

                    Row {
                        id: dMonTargetRow
                        anchors.centerIn: parent
                        spacing: 4

                        Text {
                            visible: dMonTargetChip.curLocked
                            anchors.verticalCenter: parent.verticalCenter
                            text: dWin.wallpapers.theme.icons.lock
                            color: "#FBBF24"
                            font.family: dWin.wallpapers.theme.iconFontFamily
                            font.pixelSize: 11 + dWin.wallpapers.theme.iconSizeAdjust
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: dMonTargetChip.curTarget < 0
                                ? (dMonTargetChip.monCount > 1 ? qsTr("All (%1)").arg(dMonTargetChip.monCount) : qsTr("Display 1"))
                                : qsTr("Display %1").arg(dMonTargetChip.curTarget + 1)
                            color: dMonTargetChip.curLocked ? "#FDE68A" : "#FFFFFF"
                            font: dWin.wallpapers.settings.popupMicroFont
                        }
                    }

                    MouseArea {
                        id: dMonH
                        anchors.fill: parent
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: mouse => {
                            const cnt = dMonTargetChip.monCount
                            if (mouse.button === Qt.RightButton) {
                                const targetLock = dMonTargetChip.curTarget >= 0 ? dMonTargetChip.curTarget : 0
                                dWin.wallpapers.toggleMonitorLock(targetLock)
                                return
                            }
                            if (cnt <= 1) {
                                dWin.wallpapers.toggleMonitorLock(0)
                                return
                            }
                            let next = dWin.wallpapers.pickerTargetMonitor + 1
                            if (next >= cnt) next = -1
                            dWin.wallpapers.setPickerTargetMonitor(next)
                        }
                    }
                }

                // Live Layout Drawer toggle pill (shortcut: L)
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    height: 26
                    width: dLayRow.implicitWidth + 14
                    radius: 13
                    color: dWin.layoutDrawerOpen
                        ? dWin.wallpapers.settings.accentColor
                        : (dLayH.containsMouse ? Qt.alpha("#FFFFFF", 0.16) : Qt.alpha("#FFFFFF", 0.08))
                    border.width: dWin.layoutDrawerOpen ? 0 : 1
                    border.color: Qt.alpha("#FFFFFF", 0.14)

                    Row {
                        id: dLayRow
                        anchors.centerIn: parent
                        spacing: 4

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: dWin.wallpapers.theme.icons.grid
                            color: dWin.layoutDrawerOpen ? dWin.wallpapers.settings.textOnAccentColor : "#FFFFFF"
                            font.family: dWin.wallpapers.theme.iconFontFamily
                            font.pixelSize: 12 + dWin.wallpapers.theme.iconSizeAdjust
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: qsTr("Layout")
                            color: dWin.layoutDrawerOpen ? dWin.wallpapers.settings.textOnAccentColor : "#FFFFFF"
                            font: dWin.wallpapers.settings.popupMicroFont
                        }
                    }

                    MouseArea {
                        id: dLayH
                        anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: dWin.layoutDrawerOpen = !dWin.layoutDrawerOpen
                    }
                }
            }
        }

        // ── ON-PICKER PREVIEW LAYOUT DRAWER (toggled via Layout pill or L key) ──
        Rectangle {
            id: liveLayoutDrawer
            visible: dWin.layoutDrawerOpen
            anchors.right: parent.right
            anchors.rightMargin: 18
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 76
            width: Math.min(356, Math.max(304, parent.width * 0.25))
            height: Math.min(parent.height - 104, Math.max(220, drawerCol.implicitHeight + 76))
            radius: 16
            color: Qt.alpha("#090C14", 0.94)
            border.width: 1
            border.color: Qt.alpha("#FFFFFF", 0.18)
            z: 25
            clip: true

            MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onClicked: {} }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 14
                spacing: 10

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Text {
                        text: dWin.wallpapers.theme.icons.grid
                        color: dWin.wallpapers.settings.accentColor
                        font.family: dWin.wallpapers.theme.iconFontFamily
                        font.pixelSize: 15 + dWin.wallpapers.theme.iconSizeAdjust
                    }
                    Text {
                        Layout.fillWidth: true
                        text: qsTr("Preview Layout")
                        color: "#FFFFFF"
                        font: dWin.wallpapers.settings.popupTitleFont
                    }
                    Rectangle {
                        width: 24; height: 24; radius: 12
                        color: dlClsH.containsMouse ? Qt.alpha("#FFFFFF", 0.16) : Qt.alpha("#FFFFFF", 0.08)
                        Text { anchors.centerIn: parent; text: "×"; color: "#FFFFFF"; font.pixelSize: 14; font.weight: 700 }
                        MouseArea { id: dlClsH; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { dWin.layoutDrawerOpen = false; dKeyScope.forceActiveFocus() } }
                    }
                }

                Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Qt.alpha("#FFFFFF", 0.12) }

                Flickable {
                    id: drawerFlick
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    contentWidth: width
                    contentHeight: drawerCol.implicitHeight + 8
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds

                    ColumnLayout {
                        id: drawerCol
                        width: drawerFlick.width
                        spacing: 10

                        // 1. View Style (single canonical list of all 12 styles — zero duplicates)
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 6
                            Text { text: qsTr("VIEW STYLE"); color: Qt.alpha("#FFFFFF", 0.55); font.pixelSize: 10; font.weight: 700; font.letterSpacing: 0.8 }
                            Flow {
                                Layout.fillWidth: true
                                spacing: 5
                                Repeater {
                                    model: [
                                        { id: "slices", label: qsTr("Slices") },
                                        { id: "depth", label: qsTr("Depth") },
                                        { id: "hand", label: qsTr("Card Hand") },
                                        { id: "sandy", label: qsTr("Sandy") },
                                        { id: "collection", label: qsTr("Collection") },
                                        { id: "orbit", label: qsTr("Orbit") },
                                        { id: "hex", label: qsTr("Hex") },
                                        { id: "wall", label: qsTr("Wall") },
                                        { id: "carousel", label: qsTr("Carousel") },
                                        { id: "radial", label: qsTr("Radial") },
                                        { id: "mosaic", label: qsTr("Mosaic") },
                                        { id: "coverflow", label: qsTr("Coverflow") }
                                    ]
                                    delegate: Rectangle {
                                        id: vmChip
                                        required property var modelData
                                        readonly property bool on: dWin.wallpapers.viewMode === modelData.id
                                        height: 26; width: vmTxt.implicitWidth + 14; radius: 7
                                        color: on ? dWin.wallpapers.settings.accentColor : Qt.alpha("#FFFFFF", 0.08)
                                        border.width: on ? 0 : 1; border.color: Qt.alpha("#FFFFFF", 0.14)
                                        Text { id: vmTxt; anchors.centerIn: parent; text: vmChip.modelData.label; color: vmChip.on ? dWin.wallpapers.settings.textOnAccentColor : "#FFFFFF"; font: dWin.wallpapers.settings.popupMicroFont }
                                        MouseArea {
                                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                            onClicked: { dWin.wallpapers.viewMode = vmChip.modelData.id; dWin.wallpapers.saveFolders() }
                                        }
                                    }
                                }
                            }
                        }

                        // 2. Contextual Style Options
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 8
                            visible: dWin.wallpapers.viewMode === "slices" || dWin.wallpapers.viewMode === "carousel"
                                || dWin.wallpapers.viewMode === "hex" || dWin.wallpapers.viewMode === "depth"
                                || dWin.wallpapers.viewMode === "hand" || dWin.wallpapers.viewMode === "sandy"
                                || dWin.wallpapers.viewMode === "collection" || dWin.wallpapers.viewMode === "orbit"

                            Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Qt.alpha("#FFFFFF", 0.09) }
                            Text { text: qsTr("STYLE OPTIONS"); color: Qt.alpha("#FFFFFF", 0.55); font.pixelSize: 10; font.weight: 700; font.letterSpacing: 0.8 }

                            RowLayout {
                                visible: dWin.wallpapers.viewMode === "slices" || dWin.wallpapers.viewMode === "carousel"
                                Layout.fillWidth: true; spacing: 6
                                Text { Layout.fillWidth: true; text: qsTr("Size"); color: Qt.alpha("#FFFFFF", 0.82); font: dWin.wallpapers.settings.popupMicroFont }
                                Row {
                                    spacing: 4
                                    Repeater {
                                        model: ["XS", "S", "M", "L", "XL"]
                                        delegate: Rectangle {
                                            id: dsp; required property string modelData
                                            readonly property bool on: dWin.wallpapers.slicePreset === modelData
                                            height: 24; width: 34; radius: 6
                                            color: on ? dWin.wallpapers.settings.accentColor : Qt.alpha("#FFFFFF", 0.08)
                                            Text { anchors.centerIn: parent; text: dsp.modelData; color: dsp.on ? dWin.wallpapers.settings.textOnAccentColor : "#FFFFFF"; font: dWin.wallpapers.settings.popupMicroFont }
                                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { dWin.wallpapers.slicePreset = dsp.modelData; dWin.wallpapers.saveFolders() } }
                                        }
                                    }
                                }
                            }

                            RowLayout {
                                visible: dWin.wallpapers.viewMode === "slices"
                                Layout.fillWidth: true; spacing: 8
                                Text { text: qsTr("Skew"); color: Qt.alpha("#FFFFFF", 0.82); font: dWin.wallpapers.settings.popupMicroFont }
                                Slider {
                                    Layout.fillWidth: true; implicitHeight: 22; from: 8; to: 56; stepSize: 4
                                    value: dWin.wallpapers.sliceSkew
                                    onMoved: { dWin.wallpapers.sliceSkew = Math.round(value); dWin.wallpapers.saveFolders() }
                                }
                                Text { Layout.preferredWidth: 34; horizontalAlignment: Text.AlignRight; text: `${dWin.wallpapers.sliceSkew}px`; color: "#FFFFFF"; font: dWin.wallpapers.settings.popupMicroFont }
                            }

                            RowLayout {
                                visible: dWin.wallpapers.viewMode === "hex"
                                Layout.fillWidth: true; spacing: 8
                                Text { text: qsTr("Radius"); color: Qt.alpha("#FFFFFF", 0.82); font: dWin.wallpapers.settings.popupMicroFont }
                                Slider {
                                    Layout.fillWidth: true; implicitHeight: 22; from: 76; to: 150; stepSize: 4
                                    value: dWin.wallpapers.hexRadius
                                    onMoved: { dWin.wallpapers.hexRadius = Math.round(value); dWin.wallpapers.saveFolders() }
                                }
                                Text { Layout.preferredWidth: 38; horizontalAlignment: Text.AlignRight; text: `${dWin.wallpapers.hexRadius}px`; color: "#FFFFFF"; font: dWin.wallpapers.settings.popupMicroFont }
                            }

                            RowLayout {
                                visible: dWin.wallpapers.viewMode === "hex"
                                Layout.fillWidth: true; spacing: 8
                                Text { Layout.fillWidth: true; text: qsTr("Curved Arc"); color: Qt.alpha("#FFFFFF", 0.82); font: dWin.wallpapers.settings.popupMicroFont }
                                Rectangle {
                                    height: 24; width: 46; radius: 12
                                    color: dWin.wallpapers.hexArc ? dWin.wallpapers.settings.accentColor : Qt.alpha("#FFFFFF", 0.14)
                                    Text { anchors.centerIn: parent; text: dWin.wallpapers.hexArc ? qsTr("On") : qsTr("Off"); color: dWin.wallpapers.hexArc ? dWin.wallpapers.settings.textOnAccentColor : "#FFFFFF"; font: dWin.wallpapers.settings.popupMicroFont }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { dWin.wallpapers.hexArc = !dWin.wallpapers.hexArc; dWin.wallpapers.saveFolders() } }
                                }
                            }

                            RowLayout {
                                visible: dWin.wallpapers.viewMode === "carousel" || dWin.wallpapers.viewMode === "depth"
                                    || dWin.wallpapers.viewMode === "hand" || dWin.wallpapers.viewMode === "sandy"
                                    || dWin.wallpapers.viewMode === "collection" || dWin.wallpapers.viewMode === "orbit"
                                Layout.fillWidth: true; spacing: 8
                                Text { Layout.fillWidth: true; text: qsTr("Rounded Corners"); color: Qt.alpha("#FFFFFF", 0.82); font: dWin.wallpapers.settings.popupMicroFont }
                                Rectangle {
                                    height: 24; width: 46; radius: 12
                                    color: dWin.wallpapers.sliceRoundCorners ? dWin.wallpapers.settings.accentColor : Qt.alpha("#FFFFFF", 0.14)
                                    Text { anchors.centerIn: parent; text: dWin.wallpapers.sliceRoundCorners ? qsTr("On") : qsTr("Off"); color: dWin.wallpapers.sliceRoundCorners ? dWin.wallpapers.settings.textOnAccentColor : "#FFFFFF"; font: dWin.wallpapers.settings.popupMicroFont }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { dWin.wallpapers.sliceRoundCorners = !dWin.wallpapers.sliceRoundCorners; dWin.wallpapers.saveFolders() } }
                                }
                            }
                        }

                        // 3. Sources Quick Toggles
                        Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Qt.alpha("#FFFFFF", 0.09) }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 6
                            Text { text: qsTr("SOURCES"); color: Qt.alpha("#FFFFFF", 0.55); font.pixelSize: 10; font.weight: 700; font.letterSpacing: 0.8 }
                            Flow {
                                Layout.fillWidth: true
                                spacing: 5
                                Repeater {
                                    model: [
                                        { id: "we", label: qsTr("Installed WE") },
                                        { id: "favorites", label: qsTr("Favorites") },
                                        { id: "gallery", label: qsTr("Gallery") },
                                        { id: "wallhaven", label: qsTr("Wallhaven") },
                                        { id: "we_workshop", label: qsTr("Workshop") }
                                    ]
                                    delegate: Rectangle {
                                        id: dSrcC
                                        required property var modelData
                                        readonly property bool on: dWin.wallpapers.desktopSources.indexOf(modelData.id) >= 0
                                        height: 25; width: dSrcCTxt.implicitWidth + 14; radius: 7
                                        color: on ? Qt.alpha(dWin.wallpapers.settings.accentColor, 0.30) : Qt.alpha("#FFFFFF", 0.08)
                                        border.width: 1; border.color: on ? dWin.wallpapers.settings.accentColor : Qt.alpha("#FFFFFF", 0.14)
                                        Text { id: dSrcCTxt; anchors.centerIn: parent; text: dSrcC.modelData.label; color: "#FFFFFF"; font: dWin.wallpapers.settings.popupMicroFont }
                                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: dWin.wallpapers.toggleDesktopSource(dSrcC.modelData.id) }
                                    }
                                }
                            }
                        }

                        // 4. Target Display & Lock (tidy single-display vs multi-display rows)
                        Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Qt.alpha("#FFFFFF", 0.09) }
                        ColumnLayout {
                            id: dispSec
                            Layout.fillWidth: true
                            spacing: 6
                            readonly property int monCount: Math.max(1, dWin.library.screenCount())
                            Text { text: dispSec.monCount <= 1 ? qsTr("DISPLAY") : qsTr("TARGET DISPLAY"); color: Qt.alpha("#FFFFFF", 0.55); font.pixelSize: 10; font.weight: 700; font.letterSpacing: 0.8 }

                            RowLayout {
                                id: singleDispRow
                                visible: dispSec.monCount <= 1
                                Layout.fillWidth: true
                                spacing: 8
                                readonly property bool locked0: {
                                    void dWin.wallpapers.lockedMonitors
                                    return dWin.wallpapers.isMonitorLocked(0)
                                }
                                Text { Layout.fillWidth: true; text: qsTr("Display 1"); color: Qt.alpha("#FFFFFF", 0.84); font: dWin.wallpapers.settings.popupMicroFont }
                                Rectangle {
                                    height: 25; width: 76; radius: 7
                                    color: singleDispRow.locked0 ? Qt.alpha("#F59E0B", 0.26) : Qt.alpha("#FFFFFF", 0.08)
                                    border.width: 1; border.color: singleDispRow.locked0 ? Qt.alpha("#F59E0B", 0.68) : Qt.alpha("#FFFFFF", 0.14)
                                    Row {
                                        anchors.centerIn: parent; spacing: 4
                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: dWin.wallpapers.theme.icons.lock
                                            color: singleDispRow.locked0 ? "#FBBF24" : Qt.alpha("#FFFFFF", 0.68)
                                            font.family: dWin.wallpapers.theme.iconFontFamily
                                            font.pixelSize: 11 + dWin.wallpapers.theme.iconSizeAdjust
                                        }
                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: singleDispRow.locked0 ? qsTr("Locked") : qsTr("Lock")
                                            color: singleDispRow.locked0 ? "#FDE68A" : Qt.alpha("#FFFFFF", 0.80)
                                            font: dWin.wallpapers.settings.popupMicroFont
                                        }
                                    }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: dWin.wallpapers.toggleMonitorLock(0) }
                                }
                            }

                            ColumnLayout {
                                visible: dispSec.monCount > 1
                                Layout.fillWidth: true
                                spacing: 5

                                Rectangle {
                                    readonly property bool on: dWin.wallpapers.pickerTargetMonitor < 0
                                    height: 25; width: allMonTxt.implicitWidth + 14; radius: 7
                                    color: on ? dWin.wallpapers.settings.accentColor : Qt.alpha("#FFFFFF", 0.08)
                                    border.width: on ? 0 : 1; border.color: Qt.alpha("#FFFFFF", 0.14)
                                    Text { id: allMonTxt; anchors.centerIn: parent; text: qsTr("All Unlocked"); color: parent.on ? dWin.wallpapers.settings.textOnAccentColor : "#FFFFFF"; font: dWin.wallpapers.settings.popupMicroFont }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: dWin.wallpapers.setPickerTargetMonitor(-1) }
                                }

                                Repeater {
                                    model: dispSec.monCount
                                    delegate: RowLayout {
                                        id: monRowWrap
                                        required property int index
                                        readonly property bool on: dWin.wallpapers.pickerTargetMonitor === index
                                        readonly property bool locked: {
                                            void dWin.wallpapers.lockedMonitors
                                            return dWin.wallpapers.isMonitorLocked(index)
                                        }
                                        Layout.fillWidth: true
                                        spacing: 6

                                        Rectangle {
                                            Layout.fillWidth: true; Layout.preferredHeight: 25; radius: 7
                                            color: monRowWrap.on ? dWin.wallpapers.settings.accentColor : Qt.alpha("#FFFFFF", 0.08)
                                            border.width: monRowWrap.on ? 0 : 1; border.color: Qt.alpha("#FFFFFF", 0.14)
                                            Text { anchors.centerIn: parent; text: qsTr("Display %1").arg(monRowWrap.index + 1); color: monRowWrap.on ? dWin.wallpapers.settings.textOnAccentColor : "#FFFFFF"; font: dWin.wallpapers.settings.popupMicroFont }
                                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: dWin.wallpapers.setPickerTargetMonitor(monRowWrap.index) }
                                        }

                                        Rectangle {
                                            Layout.preferredWidth: 76; Layout.preferredHeight: 25; radius: 7
                                            color: monRowWrap.locked ? Qt.alpha("#F59E0B", 0.26) : Qt.alpha("#FFFFFF", 0.08)
                                            border.width: 1; border.color: monRowWrap.locked ? Qt.alpha("#F59E0B", 0.68) : Qt.alpha("#FFFFFF", 0.14)
                                            Row {
                                                anchors.centerIn: parent; spacing: 4
                                                Text {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: dWin.wallpapers.theme.icons.lock
                                                    color: monRowWrap.locked ? "#FBBF24" : Qt.alpha("#FFFFFF", 0.68)
                                                    font.family: dWin.wallpapers.theme.iconFontFamily
                                                    font.pixelSize: 11 + dWin.wallpapers.theme.iconSizeAdjust
                                                }
                                                Text {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: monRowWrap.locked ? qsTr("Locked") : qsTr("Lock")
                                                    color: monRowWrap.locked ? "#FDE68A" : Qt.alpha("#FFFFFF", 0.80)
                                                    font: dWin.wallpapers.settings.popupMicroFont
                                                }
                                            }
                                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: dWin.wallpapers.toggleMonitorLock(monRowWrap.index) }
                                        }
                                    }
                                }
                            }
                        }

                        // 5. Saved Custom Presets (user-saved only — zero built-in duplicates)
                        Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Qt.alpha("#FFFFFF", 0.09) }
                        ColumnLayout {
                            id: savedPresetsSec
                            Layout.fillWidth: true
                            spacing: 6
                            readonly property var userPresetList: {
                                void dWin.wallpapers.layoutPresetsRev
                                return (dWin.wallpapers.allLayoutPresets() || []).filter(p => p && !p.builtin)
                            }
                            Text { text: qsTr("SAVED PRESETS"); color: Qt.alpha("#FFFFFF", 0.55); font.pixelSize: 10; font.weight: 700; font.letterSpacing: 0.8 }
                            Flow {
                                visible: savedPresetsSec.userPresetList.length > 0
                                Layout.fillWidth: true
                                spacing: 5
                                Repeater {
                                    model: savedPresetsSec.userPresetList
                                    delegate: Rectangle {
                                        id: lpChip
                                        required property var modelData
                                        readonly property bool matches: modelData.viewMode === dWin.wallpapers.viewMode
                                            && modelData.slicePreset === dWin.wallpapers.slicePreset
                                            && modelData.sliceSkew === dWin.wallpapers.sliceSkew
                                            && modelData.sliceRoundCorners === dWin.wallpapers.sliceRoundCorners
                                            && modelData.hexRadius === dWin.wallpapers.hexRadius
                                            && modelData.hexArc === dWin.wallpapers.hexArc
                                        height: 25
                                        width: lpRow.implicitWidth + 14
                                        radius: 7
                                        color: matches
                                            ? dWin.wallpapers.settings.accentColor
                                            : (lpH.containsMouse ? Qt.alpha(dWin.wallpapers.settings.accentColor, 0.26) : Qt.alpha("#FFFFFF", 0.08))
                                        border.width: matches ? 0 : 1
                                        border.color: Qt.alpha(dWin.wallpapers.settings.accentColor, 0.45)

                                        Row {
                                            id: lpRow
                                            anchors.centerIn: parent
                                            spacing: 5
                                            Text { anchors.verticalCenter: parent.verticalCenter; text: lpChip.modelData.name; color: lpChip.matches ? dWin.wallpapers.settings.textOnAccentColor : "#FFFFFF"; font: dWin.wallpapers.settings.popupMicroFont }
                                            Text {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: "×"
                                                color: lpChip.matches ? dWin.wallpapers.settings.textOnAccentColor : Qt.alpha("#FF8A8A", 0.9)
                                                font.pixelSize: 12; font.weight: 700
                                                MouseArea {
                                                    anchors.fill: parent; anchors.margins: -3; cursorShape: Qt.PointingHandCursor
                                                    onClicked: dWin.wallpapers.deleteLayoutPreset(lpChip.modelData.id)
                                                }
                                            }
                                        }

                                        MouseArea {
                                            id: lpH; anchors.fill: parent; z: -1; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                            onClicked: dWin.wallpapers.applyLayoutPreset(lpChip.modelData)
                                        }
                                    }
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6
                                Rectangle {
                                    Layout.fillWidth: true; Layout.preferredHeight: 28; radius: 7
                                    color: Qt.alpha("#FFFFFF", 0.08)
                                    border.width: 1; border.color: presetNameIn.activeFocus ? dWin.wallpapers.settings.accentColor : Qt.alpha("#FFFFFF", 0.15)
                                    TextInput {
                                        id: presetNameIn
                                        anchors.fill: parent; anchors.leftMargin: 8; anchors.rightMargin: 8
                                        verticalAlignment: Text.AlignVCenter
                                        color: "#FFFFFF"; font: dWin.wallpapers.settings.popupMicroFont
                                        selectByMouse: true; clip: true
                                        Keys.onReturnPressed: {
                                            if (text.trim() !== "") {
                                                dWin.wallpapers.saveLayoutPreset(text.trim())
                                                text = ""
                                                dKeyScope.forceActiveFocus()
                                            }
                                        }
                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            visible: parent.text === ""
                                            text: qsTr("Save current settings…")
                                            color: Qt.alpha("#FFFFFF", 0.42)
                                            font: dWin.wallpapers.settings.popupMicroFont
                                        }
                                    }
                                }
                                Rectangle {
                                    Layout.preferredHeight: 28; Layout.preferredWidth: 54; radius: 7
                                    color: dWin.wallpapers.settings.accentColor
                                    Text { anchors.centerIn: parent; text: qsTr("Save"); color: dWin.wallpapers.settings.textOnAccentColor; font: dWin.wallpapers.settings.popupMicroFont }
                                    MouseArea {
                                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            const nm = presetNameIn.text.trim() || (dWin.wallpapers.viewMode + " " + dWin.wallpapers.slicePreset)
                                            dWin.wallpapers.saveLayoutPreset(nm)
                                            presetNameIn.text = ""
                                            dKeyScope.forceActiveFocus()
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        Rectangle {
            visible: dWin.wallpapers.whStatusToast !== ""
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            anchors.topMargin: 20
            height: 30
            width: dPrevToastTxt.implicitWidth + 24
            radius: 15
            color: Qt.alpha("#090C14", 0.88)
            border.width: 1
            border.color: Qt.alpha(dWin.wallpapers.settings.accentColor, 0.55)
            z: 20

            Text {
                id: dPrevToastTxt
                anchors.centerIn: parent
                text: dWin.wallpapers.whStatusToast
                color: dWin.wallpapers.settings.accentColor
                font: dWin.wallpapers.settings.popupMicroFont
            }
        }

        Rectangle {
            visible: dWin.desktopItems.length === 0
            anchors.centerIn: parent
            width: 280; height: 64; radius: 14
            color: Qt.alpha("#090C14", 0.86)
            border.width: 1; border.color: Qt.alpha("#FFFFFF", 0.16)

            Text {
                anchors.centerIn: parent
                text: (dWin.wallpapers.desktopWhHotLoading || dWin.wallpapers.desktopWeTrendLoading)
                    ? qsTr("Loading wallpapers…")
                    : qsTr("No wallpapers found")
                color: "#FFFFFF"
                font: dWin.wallpapers.settings.popupSmallFont
            }
        }
    }
}
