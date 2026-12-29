pragma ComponentBehavior: Bound

import QtQuick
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
    property double openedAt: 0
    property int selectedIndex: 0
    property int currentRev: 0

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
        void wallpapers.localMtimeRev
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

        const localArr = buildLocal()
        const weArr = buildWe()
        const whHot = filterHidden(wallpapers.desktopWhHotItems || [])
        const weTrend = filterHidden(wallpapers.desktopWeTrendItems || [])

        const favs = []
        if (srcs.indexOf("favorites") >= 0) {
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
        if (srcs.indexOf("gallery") >= 0) push(localArr)
        if (srcs.indexOf("we") >= 0) push(weArr)
        push(favs)
        if (srcs.indexOf("wallhaven") >= 0) push(whHot)
        if (srcs.indexOf("we_workshop") >= 0) push(weTrend)
        return out
    }

    readonly property int safeIndex: desktopItems.length > 0 ? Math.max(0, Math.min(desktopItems.length - 1, selectedIndex)) : -1
    readonly property var selectedItem: (safeIndex >= 0 && safeIndex < desktopItems.length) ? desktopItems[safeIndex] : null

    onSelectedItemChanged: {
        desktopLiveRectTimer.stop()
        const normSel = (selectedItem && selectedItem.kind === "we" && selectedItem.path)
            ? wallpapers.normalizePath(selectedItem.path)
            : ""
        if (wallpapers.livePreviewOwner === "desktop" && wallpapers.livePreviewProjectPath !== normSel)
            wallpapers.hideLiveWePreview("desktop", false)
        if (visible && !closing && reveal >= 0.92 && pureDesktopViews.focusedGeomReady)
            desktopLiveSyncTimer.restart()
        else
            desktopLiveSyncTimer.stop()
    }

    function syncDesktopLivePreview(rectOnly: bool) {
        const canShow = visible && !closing && reveal >= 0.92 && !dCtxMenu.open
            && selectedItem !== null && selectedItem.kind === "we"
            && String(selectedItem.path || "") !== ""
            && wallpapers.weInstalled && wallpapers.weRunning
        if (!canShow) {
            wallpapers.hideLiveWePreview("desktop", false)
            return
        }
        const geom = pureDesktopViews.computeFocusedLiveGeom()
        if (!geom || geom.w < 32 || geom.h < 32) {
            wallpapers.hideLiveWePreview("desktop", false)
            return
        }
        geom.anchorTitle = "MatterDesktopPreview"
        const normProj = wallpapers.normalizePath(selectedItem.path)
        if (rectOnly) {
            if (wallpapers.livePreviewOwner === "desktop" && wallpapers.livePreviewProjectPath === normProj)
                wallpapers.updateLiveWeRect("desktop", geom)
            return
        }
        wallpapers.showLiveWePreview("desktop", selectedItem, geom)
    }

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
        selectedIndex = clamped
        desktopPrewarmTimer.restart()
    }

    function applyDesktopItem(item: var) {
        if (!item) return
        if (item.kind === "static") {
            wallpapers.applyLocalStaticFile(item.path, -1, item.title || "", "")
        } else if (item.kind === "we") {
            wallpapers.applyWeWallpaper(item, -1)
        } else if (item.kind === "wallhaven") {
            const savedP = wallpapers.whSavedPath(item)
            const cachedP = wallpapers.whCachedPath(item)
            const localReady = (savedP !== "" && FileStore.exists(savedP)) || (cachedP !== "" && FileStore.exists(cachedP))
            wallpapers.downloadWallhaven(item, "set", -1)
            if (!localReady)
                wallpapers.showToast(qsTr("Downloading & applying wallpaper…"))
        } else if (item.kind === "we_workshop") {
            const inst = wallpapers.findInstalledWeByWorkshopId(item.wsId)
            if (inst) {
                wallpapers.applyWeWallpaper(inst, -1)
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

    function present() {
        dFadeOut.stop()
        closing = false
        openedAt = Date.now()
        reveal = 0
        if (desktopItems.length > 0 && currentWallpaperNorm !== "") {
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
        if (wallpapers.weInstalled && wallpapers.weRunning)
            wallpapers.ensureLiveHost(false)
        if (wallpapers.isFancyTransition(wallpapers.activeTransition))
            wallpapers.ensureSubjectWorker(false)
        wallpapers.prewarmItemAndNeighbors(desktopItems, safeIndex, wallpapers.viewMode === "radial")
        visible = true
        requestActivate()
        dKeyScope.forceActiveFocus()
        dFadeIn.restart()
        desktopLiveSyncTimer.restart()
    }

    function dismiss() {
        if (closing || !visible) return
        desktopLiveSyncTimer.stop()
        desktopLiveRectTimer.stop()
        desktopPrewarmTimer.stop()
        dFocusRecoverTimer.stop()
        wallpapers.hideLiveWePreview("desktop", false)
        dCtxMenu.open = false
        closing = true
        dFadeIn.stop()
        dFadeOut.start()
    }

    function dismissImmediate() {
        if (!visible) return
        desktopLiveSyncTimer.stop()
        desktopLiveRectTimer.stop()
        desktopPrewarmTimer.stop()
        dFocusRecoverTimer.stop()
        wallpapers.hideLiveWePreview("desktop", false)
        dCtxMenu.open = false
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

    Component.onCompleted: present()
    Component.onDestruction: {
        desktopLiveSyncTimer.stop()
        desktopLiveRectTimer.stop()
        desktopPrewarmTimer.stop()
        dFocusRecoverTimer.stop()
        wallpapers.hideLiveWePreview("desktop", false)
    }
    onRevealChanged: if (reveal >= 0.92 && visible && !closing) desktopLiveSyncTimer.restart()
    onVisibleChanged: {
        if (!visible) {
            desktopLiveSyncTimer.stop()
            desktopLiveRectTimer.stop()
            desktopPrewarmTimer.stop()
            dFocusRecoverTimer.stop()
            wallpapers.hideLiveWePreview("desktop", false)
            wallpapers.drainPendingWeHdExtract()
        }
    }
    onActiveChanged: {
        if (visible && !closing && active && reveal >= 0.92) {
            desktopLiveSyncTimer.restart()
            return
        }
        if (visible && !closing && !active && Date.now() - openedAt > 360) {
            if (Date.now() < wallpapers.livePreviewSwitchingUntil)
                dFocusRecoverTimer.restart()
            else
                dismiss()
        }
    }

    Timer {
        id: desktopLiveSyncTimer
        interval: 280
        repeat: false
        onTriggered: dWin.syncDesktopLivePreview(false)
    }

    Timer {
        id: desktopLiveRectTimer
        interval: 33
        repeat: false
        onTriggered: dWin.syncDesktopLivePreview(true)
    }

    Timer {
        id: desktopPrewarmTimer
        interval: 180
        repeat: false
        onTriggered: {
            if (dWin.visible && !dWin.closing && dWin.safeIndex >= 0)
                dWin.wallpapers.prewarmItemAndNeighbors(dWin.desktopItems, dWin.safeIndex, dWin.wallpapers.viewMode === "radial")
        }
    }

    Timer {
        id: dFocusRecoverTimer
        interval: 130
        repeat: false
        onTriggered: {
            if (dWin.visible && !dWin.closing && !dWin.active) {
                if (Date.now() < dWin.wallpapers.livePreviewSwitchingUntil + 220)
                    dWin.requestActivate()
                else
                    dWin.dismiss()
            }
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

        Keys.onEscapePressed: dWin.dismiss()
        Keys.onReturnPressed: if (dWin.selectedItem) dWin.applyDesktopItem(dWin.selectedItem)
        Keys.onEnterPressed: if (dWin.selectedItem) dWin.applyDesktopItem(dWin.selectedItem)
        Keys.onPressed: event => {
            if (event.key === Qt.Key_Left || event.key === Qt.Key_Up) { pureDesktopViews.stepBy(-1); event.accepted = true }
            else if (event.key === Qt.Key_Right || event.key === Qt.Key_Down) { pureDesktopViews.stepBy(1); event.accepted = true }
            else if (event.key === Qt.Key_PageUp) { pureDesktopViews.stepBy(-5); event.accepted = true }
            else if (event.key === Qt.Key_PageDown) { pureDesktopViews.stepBy(5); event.accepted = true }
            else if (event.key === Qt.Key_Home) { dWin.selectIdx(0); event.accepted = true }
            else if (event.key === Qt.Key_End) { dWin.selectIdx(dWin.desktopItems.length - 1); event.accepted = true }
            else if (event.key === Qt.Key_F && dWin.selectedItem) { wallpapers.toggleFavoriteItem(dWin.selectedItem); event.accepted = true }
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
            stageMounted: dWin.visible
            desktopMode: true
            onSelectIndex: idx => dWin.selectIdx(idx)
            onHoverIndex: idx => dWin.prewarmDesktopIdx(idx)
            onActivateItem: item => dWin.applyDesktopItem(item)
            onOpenContextMenu: (item, sx, sy) => dCtxMenu.openFor(item, sx, sy)
            onFocusedGeomReadyChanged: {
                if (!dWin.visible || dWin.closing || dWin.reveal < 0.92)
                    return
                if (pureDesktopViews.focusedGeomReady)
                    desktopLiveSyncTimer.restart()
                else {
                    desktopLiveSyncTimer.stop()
                    dWin.wallpapers.hideLiveWePreview("desktop", false)
                }
            }
            onLiveGeomTick: {
                if (dWin.visible && !dWin.closing && dWin.reveal >= 0.92 && pureDesktopViews.focusedGeomReady) {
                    if (!desktopLiveRectTimer.running)
                        desktopLiveRectTimer.start()
                }
            }
            onBackgroundClicked: {
                if (dCtxMenu.open) dCtxMenu.open = false
                else dWin.dismiss()
            }
        }

        Item {
            id: dCtxMenu
            property bool open: false
            property var item: null
            property real menuX: 0
            property real menuY: 0
            onOpenChanged: {
                if (open) wallpapers.hideLiveWePreview("desktop", false)
                else desktopLiveSyncTimer.restart()
            }

            anchors.fill: parent
            visible: open
            z: 30

            function openFor(it: var, sx: real, sy: real) {
                if (!it) return
                item = it
                const estW = 196
                const estH = (it.openDir ? 4 : 3) * 32 + 12
                menuX = Math.max(12, Math.min(dWin.width - estW - 12, sx))
                menuY = Math.max(12, Math.min(dWin.height - estH - 12, sy))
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
