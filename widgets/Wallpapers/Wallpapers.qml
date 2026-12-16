pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs
import QtQuick.Effects
import QtQuick.Layouts
import QtQuick.Shapes
import Yasb
import Yasb.Bar
import Yasb.Common
import Yasb.Themes

Item {
    id: wallpapers

    component Settings: QtObject {
        required property Theme theme

        // Default folders searched for wallpapers, subfolders included; users can also add/remove folders in the picker
        property list<string> folders: ["C:\\MyFiles\\Images\\Wallpaper\\A", "C:\\MyFiles\\Images\\Wallpaper\\B"]
        // Transition before a wallpaper is set on every screen, one the Wallpapers service docs list, or "" for none
        property string transition: "sweep"
        // How long that transition plays, in milliseconds; 0 sets the wallpaper without one
        property int transitionDuration: 800
        // Commands run through cmd.exe, out of sight, once a wallpaper is set, after its transition. {image} becomes
        // the image's path, so 'matugen image "{image}"' themes the bar from it. A command still running from the last
        // wallpaper is not run again.
        property list<string> runAfter: ["wscript //B \"%YASB_CONFIG_HOME%\\themes\\matugen.vbs\" \"%YASB_CONFIG_HOME%\\themes\\matugen.ps1\" \"{image}\""]
        property string icon: theme.icons.wallpaper
        property int iconSize: theme.bar.iconFont.pixelSize + theme.iconSizeAdjust
        // Hotkey that opens the gallery, such as "alt+w", and its screen: active, cursor or primary
        property string hotkey: "ctrl+alt+w"
        property string hotkeyScreen: "active"

        // Picker overlay size (responsively clamped to the active screen)
        property int pickerWidth: 1020
        property int pickerHeight: 630
        property int cornerRadius: 10
        property int animationDuration: 150
        property color accentColor: theme.colors.accent
        property color textOnAccentColor: theme.colors.textOnAccent
        property color textColor: theme.colors.text
        property color secondaryTextColor: theme.colors.textSecondary
        property color tertiaryTextColor: theme.colors.textTertiary
        property color cardColor: theme.colors.card
        property color cardBorderColor: theme.colors.cardBorder
        property color dividerColor: theme.colors.divider
        property color hoverColor: theme.colors.hover
        property color selectedColor: theme.colors.selected
        property color favoriteColor: "#FFD166"

        property font iconFont
        iconFont.family: theme.iconFontFamily
        iconFont.weight: theme.bar.iconFont.weight
        iconFont.variableAxes: theme.bar.iconFont.variableAxes
        // A thumbnail still loading
        property color placeholderColor: Qt.alpha("#808080", 0.22)
        // Frosted-glass picker surface: matches the theme's popups
        property color popupColor: theme.popup.background
        property color popupBorderColor: theme.popup.border
        property real popupRadius: 14
        property font popupFont
        popupFont.family: theme.popup.font.family
        popupFont.pixelSize: 13
        popupFont.weight: theme.popup.font.weight
        popupFont.variableAxes: theme.popup.font.variableAxes
        property font popupSmallFont
        popupSmallFont.family: theme.popup.font.family
        popupSmallFont.pixelSize: 12
        popupSmallFont.weight: theme.popup.font.weight
        popupSmallFont.variableAxes: theme.popup.font.variableAxes
        property font popupTitleFont
        popupTitleFont.family: theme.popup.font.family
        popupTitleFont.pixelSize: 15
        popupTitleFont.weight: 750
        popupTitleFont.variableAxes: theme.popup.font.variableAxes
        // The right-click menu: its width, and a look that is the theme's unless set here
        property int menuWidth: 210
        property color menuColor: Qt.alpha(theme.menu.background, 0.92)
        property color menuBorderColor: theme.menu.border
        property color menuTextColor: theme.colors.text
        property real menuRadius: theme.menu.radius
        property font menuFont: theme.menu.font
        property int menuOpenDuration: theme.menu.openDuration
    }

    required property BarBase bar
    readonly property Theme theme: bar.theme
    readonly property Settings settings: Settings {
        theme: wallpapers.theme
    }

    readonly property bool dark: theme.dark
    // Held so the garbage collector doesn't destroy the open picker
    property Gallery opened: null
    // Persisted favorite wallpapers (normalized lowercase paths), user folders, and UI preferences
    property var favoriteMap: ({})
    property var addedFolders: []
    property var removedFolders: []
    property bool includeWeDefaults: false
    property bool showPreviewPane: true
    property bool compactGrid: false
    // "default", "favorites", or "name"
    property string sortMode: "default"

    // Wallpaper Engine live state & discovered catalog
    property bool weInstalled: false
    property bool weRunning: false
    property bool weActive: false
    property string weConfigPath: ""
    property string weWorkshopCachePath: ""
    property string weSubscriptionsPath: ""
    property string weActiveProjectPath: ""
    property string weActivePreviewPath: ""
    property int weWorkshopCount: 0
    property int weDefaultCount: 0
    property var weItems: []
    property bool weScanning: false
    property string lastSeenWeFile: ""
    property string lastSeenWeSubSig: ""
    property var pendingWeApply: null
    property int stateRev: 0

    readonly property DataFolder dataStore: DataFolder {}
    readonly property string favoritesPath: dataStore.file("favorites.json")
    readonly property string foldersPath: dataStore.file("folders.json")

    // Effective list of static image folders (settings.folders minus removed + user-added)
    readonly property var effectiveFolders: {
        const out = []
        const seen = {}
        const removed = {}
        for (const r of removedFolders) {
            const k = normalizePath(r)
            if (k !== "")
                removed[k] = true
        }
        const defaults = settings.folders || []
        for (let i = 0; i < defaults.length; i++) {
            const cleaned = cleanDirPath(defaults[i])
            const key = normalizePath(cleaned)
            if (key !== "" && !removed[key] && !seen[key]) {
                seen[key] = true
                out.push(cleaned)
            }
        }
        for (const a of addedFolders) {
            const cleaned = cleanDirPath(a)
            const key = normalizePath(cleaned)
            if (key !== "" && !seen[key]) {
                seen[key] = true
                out.push(cleaned)
            }
        }
        return out
    }

    // Disambiguated display names for each configured folder root
    readonly property var folderMetaList: {
        const list = effectiveFolders
        const leafCounts = {}
        const parsed = []
        for (const dir of list) {
            const norm = normalizePath(dir)
            const parts = dir.split("\\").filter(p => p !== "")
            const leaf = parts.length > 0 ? parts[parts.length - 1] : dir
            const parent = parts.length > 1 ? parts[parts.length - 2] : ""
            const lowerLeaf = leaf.toLowerCase()
            leafCounts[lowerLeaf] = (leafCounts[lowerLeaf] || 0) + 1
            parsed.push({ path: dir, norm: norm, leaf: leaf, parent: parent, lowerLeaf: lowerLeaf })
        }
        const out = []
        for (const entry of parsed) {
            const label = leafCounts[entry.lowerLeaf] > 1 && entry.parent !== ""
                ? `${entry.leaf} (${entry.parent})`
                : entry.leaf
            out.push({
                id: "folder:" + entry.norm,
                path: entry.path,
                norm: entry.norm,
                label: label
            })
        }
        return out
    }

    function toJsArray(val: var): var {
        if (!val)
            return []
        if (Array.isArray(val))
            return val
        if (typeof val.length === "number") {
            const out = []
            for (let i = 0; i < val.length; i++)
                out.push(val[i])
            return out
        }
        return []
    }

    function cleanDirPath(path: string): string {
        if (!path)
            return ""
        let p = String(path).trim().replace(/\//g, "\\")
        while (p.length > 3 && p.endsWith("\\"))
            p = p.slice(0, -1)
        return p
    }

    function normalizePath(path: string): string {
        if (!path)
            return ""
        return cleanDirPath(path).toLowerCase()
    }

    function urlToWindowsPath(urlVal: var): string {
        const s = String(urlVal || "")
        if (s === "")
            return ""
        let raw = s
        if (raw.startsWith("file:///"))
            raw = raw.slice(8)
        else if (raw.startsWith("file://"))
            raw = "//" + raw.slice(7)
        else if (raw.startsWith("file:/"))
            raw = raw.slice(6)
        try {
            raw = decodeURIComponent(raw)
        } catch (e) {}
        return cleanDirPath(raw)
    }

    function pathToFileUrl(path: string): string {
        if (!path)
            return ""
        const slashes = path.replace(/\\/g, "/")
        const prefix = slashes.startsWith("//") ? "file:" : "file:///"
        return prefix + encodeURI(slashes).replace(/#/g, "%23").replace(/\?/g, "%3F")
    }

    function folderDirOf(path: string): string {
        if (!path)
            return ""
        const norm = path.replace(/\//g, "\\")
        const idx = norm.lastIndexOf("\\")
        return idx > 0 ? norm.slice(0, idx) : norm
    }

    function stemOf(item: var): string {
        const raw = (item?.name || "").trim()
        if (raw !== "")
            return raw.replace(/\.[^.]+$/, "")
        const p = (item?.path || "").replace(/\//g, "\\")
        const base = p.slice(p.lastIndexOf("\\") + 1)
        return base.replace(/\.[^.]+$/, "")
    }

    function matchRootFolder(imagePath: string): var {
        const normImg = normalizePath(imagePath)
        let best = null
        let bestLen = -1
        for (const meta of folderMetaList) {
            const prefix = meta.norm.endsWith("\\") ? meta.norm : meta.norm + "\\"
            if (normImg === meta.norm || normImg.startsWith(prefix)) {
                if (meta.norm.length > bestLen) {
                    best = meta
                    bestLen = meta.norm.length
                }
            }
        }
        return best
    }

    function formatWeType(rawType: string): string {
        const t = (rawType || "").toLowerCase()
        if (t === "video")
            return qsTr("Video")
        if (t === "web")
            return qsTr("Web")
        if (t === "application")
            return qsTr("App")
        return qsTr("Scene")
    }

    function weTypeIcon(rawType: string): string {
        const t = (rawType || "").toLowerCase()
        if (t === "video")
            return theme.icons.video
        if (t === "web")
            return theme.icons.globe
        return theme.icons.scene
    }

    function isFavorite(id: string): bool {
        return !!favoriteMap[normalizePath(id)]
    }

    function loadFavorites() {
        try {
            const raw = FileStore.read(favoritesPath)
            if (!raw)
                return
            const list = JSON.parse(raw)
            if (!Array.isArray(list))
                return
            const map = {}
            for (const entry of list) {
                if (typeof entry === "string" && entry !== "")
                    map[normalizePath(entry)] = true
            }
            favoriteMap = map
        } catch (e) {}
    }

    function toggleFavorite(id: string) {
        const key = normalizePath(id)
        if (key === "")
            return
        const next = Object.assign({}, favoriteMap)
        if (next[key])
            delete next[key]
        else
            next[key] = true
        favoriteMap = next
        FileStore.write(favoritesPath, JSON.stringify(Object.keys(next)))
    }

    function loadFolders() {
        try {
            const raw = FileStore.read(foldersPath)
            if (!raw)
                return
            const parsed = JSON.parse(raw)
            if (!parsed || typeof parsed !== "object")
                return
            if (Array.isArray(parsed.added))
                addedFolders = parsed.added.filter(x => typeof x === "string" && x.trim() !== "").map(x => cleanDirPath(x))
            if (Array.isArray(parsed.removed))
                removedFolders = parsed.removed.filter(x => typeof x === "string" && x.trim() !== "").map(x => normalizePath(x))
            if (typeof parsed.includeWeDefaults === "boolean")
                includeWeDefaults = parsed.includeWeDefaults
        } catch (e) {}
    }

    function saveFolders() {
        FileStore.write(foldersPath, JSON.stringify({
            added: addedFolders,
            removed: removedFolders,
            includeWeDefaults: includeWeDefaults
        }))
    }

    function addFolder(rawPath: string): string {
        const cleaned = cleanDirPath(rawPath)
        const key = normalizePath(cleaned)
        if (key === "")
            return ""

        const nextRemoved = removedFolders.filter(r => normalizePath(r) !== key)
        let isDefault = false
        const defaults = settings.folders || []
        for (let i = 0; i < defaults.length; i++) {
            if (normalizePath(defaults[i]) === key) {
                isDefault = true
                break
            }
        }
        const nextAdded = addedFolders.slice()
        if (!isDefault && !nextAdded.some(a => normalizePath(a) === key))
            nextAdded.push(cleaned)

        removedFolders = nextRemoved
        addedFolders = nextAdded
        saveFolders()
        library.refresh()
        return "folder:" + key
    }

    function removeFolder(rawPath: string) {
        const key = normalizePath(rawPath)
        if (key === "")
            return

        let isDefault = false
        const defaults = settings.folders || []
        for (let i = 0; i < defaults.length; i++) {
            if (normalizePath(defaults[i]) === key) {
                isDefault = true
                break
            }
        }
        const nextAdded = addedFolders.filter(a => normalizePath(a) !== key)
        const nextRemoved = removedFolders.slice()
        if (isDefault && !nextRemoved.some(r => normalizePath(r) === key))
            nextRemoved.push(key)

        addedFolders = nextAdded
        removedFolders = nextRemoved
        saveFolders()
        library.refresh()
    }

    function restoreDefaultFolders() {
        if (removedFolders.length === 0)
            return
        removedFolders = []
        saveFolders()
        library.refresh()
    }

    function setIncludeWeDefaults(enabled: bool) {
        if (includeWeDefaults === enabled)
            return
        includeWeDefaults = enabled
        saveFolders()
    }

    function openInExplorer(dirPath: string) {
        if (!dirPath)
            return
        Qt.openUrlExternally(pathToFileUrl(dirPath))
    }

    function widgetFile(name: string): string {
        const url = Qt.resolvedUrl(name).toString()
        return urlToWindowsPath(url)
    }

    function themeFile(name: string): string {
        const url = Qt.resolvedUrl("../../themes/" + name).toString()
        return urlToWindowsPath(url)
    }

    function refreshThemePalette() {
        if (wallpapers.theme && typeof wallpapers.theme.reloadPalette === "function")
            wallpapers.theme.reloadPalette()
    }

    function syncCurrentPalette() {
        if (matugenSync.running)
            return
        const launcher = themeFile("matugen.vbs")
        const script = themeFile("matugen.ps1")
        if (launcher === "" || script === "")
            return
        matugenSync.command = ["wscript", "//B", launcher, script, "-SyncCurrent"]
        matugenSync.run()
    }

    function runMatugenForImage(imagePath: string) {
        if (!imagePath)
            return
        const launcher = themeFile("matugen.vbs")
        const script = themeFile("matugen.ps1")
        if (launcher === "" || script === "")
            return
        matugenApply.command = ["wscript", "//B", launcher, script, imagePath]
        matugenApply.run()
    }

    function scanWallpaperEngine() {
        if (weScanProc.running)
            return
        const script = widgetFile("wallpaper-engine.ps1")
        if (script === "")
            return
        weScanning = true
        weScanProc.command = ["powershell", "-NoProfile", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass", "-File", script, "-Scan"]
        weScanProc.run()
    }

    function applyWeWallpaper(item: var, screen: int) {
        if (!item || !item.path)
            return
        if (weApplyProc.running) {
            pendingWeApply = { item: item, screen: screen }
            return
        }
        const script = widgetFile("wallpaper-engine.ps1")
        if (script === "")
            return
        const args = [
            "powershell", "-NoProfile", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass",
            "-File", script,
            "-Apply", item.path,
            "-Monitor", `${screen}`,
            "-ScreenCount", `${Math.max(1, library.screenCount())}`,
            "-RunMatugen"
        ]
        if (item.previewPath)
            args.push("-Preview", item.previewPath)
        paletteSyncTimer.stop()
        // Optimistically reflect active state in UI while WE & Matugen run
        weRunning = true
        weActive = true
        weActiveProjectPath = item.path
        weActivePreviewPath = item.previewPath || ""
        stateRev++
        weApplyProc.command = args
        weApplyProc.run()
    }

    function closeWeWallpaper(screen: int, syncAfter: bool) {
        if (!weInstalled || (!weRunning && !weActive))
            return
        const script = widgetFile("wallpaper-engine.ps1")
        if (script === "")
            return
        weCloseProc.syncAfter = syncAfter
        weCloseProc.closedAll = screen < 0
        const args = [
            "powershell", "-NoProfile", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass",
            "-File", script,
            "-Close"
        ]
        if (screen >= 0)
            args.push("-Monitor", `${screen}`)
        if (screen < 0) {
            weActive = false
            weActiveProjectPath = ""
            weActivePreviewPath = ""
            stateRev++
        }
        weCloseProc.command = args
        weCloseProc.run()
    }

    function extractWeSelectedFile(rawConfig: string): string {
        if (!rawConfig)
            return ""
        const m = rawConfig.match(/"selectedwallpapers"\s*:\s*\{[\s\S]*?"file"\s*:\s*"([^"]+)"/)
        return m ? m[1] : ""
    }

    function readWeSubscriptionSig(): string {
        let sig = ""
        if (weWorkshopCachePath !== "") {
            const c = FileStore.read(weWorkshopCachePath)
            if (c)
                sig += "C:" + c.length + ":" + c.slice(0, 120) + ":" + c.slice(-80)
        }
        if (weSubscriptionsPath !== "") {
            const s = FileStore.read(weSubscriptionsPath)
            if (s)
                sig += "|S:" + s.length + ":" + s
        }
        return sig
    }

    function checkExternalWeChange() {
        if (!weInstalled || weApplyProc.running || weCloseProc.running || weScanProc.running)
            return
        let needScan = false
        let needPalette = false
        if (weConfigPath !== "") {
            const raw = FileStore.read(weConfigPath)
            if (raw) {
                const seen = extractWeSelectedFile(raw)
                if (seen !== "" && seen !== lastSeenWeFile) {
                    lastSeenWeFile = seen
                    needScan = true
                    needPalette = true
                }
            }
        }
        const subSig = readWeSubscriptionSig()
        if (subSig !== "" && subSig !== lastSeenWeSubSig) {
            lastSeenWeSubSig = subSig
            needScan = true
        }
        if (needScan)
            scanWallpaperEngine()
        if (needPalette)
            paletteSyncTimer.restart()
    }

    // A bar rebuild, such as for a new theme, replaces this widget; an open picker would outlive it, stuck on screen
    Component.onCompleted: {
        loadFavorites()
        loadFolders()
        scanWallpaperEngine()
        syncCurrentPalette()
    }
    Component.onDestruction: opened?.destroy()

    implicitWidth: label.width
    implicitHeight: label.height
    Accessible.role: Accessible.Button
    Accessible.name: qsTr("Wallpapers")
    Accessible.onPressAction: toggleGallery()

    function toggleGallery() {
        if (opened) {
            opened.dismiss()
            return
        }
        library.refresh()
        scanWallpaperEngine()
        const screen = wallpapers.Screen
        const w = Math.round(Math.min(settings.pickerWidth, Math.max(680, screen.width - 80)))
        const h = Math.round(Math.min(settings.pickerHeight, Math.max(460, screen.height - 120)))
        opened = gallery.createObject(null, {
            screenName: screen.name,
            area: Qt.rect(
                screen.virtualX + Math.round((screen.width - w) / 2),
                screen.virtualY + Math.round((screen.height - h) / 2),
                w,
                h
            )
        }) as Gallery
    }

    WallpaperLibrary {
        id: library

        folders: wallpapers.effectiveFolders
        transition: wallpapers.settings.transition
        transitionDuration: wallpapers.settings.transitionDuration
        onCurrentChanged: paletteSyncTimer.restart()
        onWallpaperSet: path => {
            paletteSyncTimer.stop()
            wallpapers.runMatugenForImage(path)
            for (let i = 0; i < runAfterCommands.count; i++) {
                const cmd = wallpapers.settings.runAfter[i]
                if (!cmd || cmd.includes("matugen.vbs"))
                    continue
                const process = runAfterCommands.objectAt(i) as Process
                process.command = cmd.split("{image}").join(path)
                process.run()
            }
        }
    }

    Timer {
        id: paletteSyncTimer

        interval: 600
        onTriggered: wallpapers.syncCurrentPalette()
    }

    // Detect external wallpaper switches made inside Wallpaper Engine's own UI
    Timer {
        id: weWatchTimer

        interval: 4000
        repeat: true
        running: wallpapers.weInstalled && wallpapers.weConfigPath !== ""
        onTriggered: wallpapers.checkExternalWeChange()
    }

    Process {
        id: matugenSync

        timeout: 15000
        onFinished: wallpapers.refreshThemePalette()
    }

    Process {
        id: matugenApply

        timeout: 15000
        onFinished: wallpapers.refreshThemePalette()
    }

    Process {
        id: weScanProc

        format: "json"
        timeout: 15000
        onFailed: {
            wallpapers.weScanning = false
            console.warn("wallpaper-engine.ps1 -Scan", weScanProc.error)
        }
        onFinished: {
            wallpapers.weScanning = false
            const d = weScanProc.data
            if (!d || typeof d !== "object")
                return
            wallpapers.weInstalled = !!d.installed
            wallpapers.weRunning = !!d.running
            wallpapers.weActive = !!d.active
            wallpapers.weConfigPath = d.configPath || ""
            wallpapers.weWorkshopCachePath = d.workshopCachePath || ""
            wallpapers.weSubscriptionsPath = d.subscriptionsPath || ""
            wallpapers.weActiveProjectPath = d.activeProjectPath || ""
            wallpapers.weActivePreviewPath = d.activePreviewPath || ""
            wallpapers.weWorkshopCount = d.workshopCount || 0
            wallpapers.weDefaultCount = d.defaultCount || 0
            wallpapers.weItems = wallpapers.toJsArray(d.items)
            wallpapers.stateRev++
            if (wallpapers.weConfigPath !== "")
                wallpapers.lastSeenWeFile = wallpapers.extractWeSelectedFile(FileStore.read(wallpapers.weConfigPath))
            wallpapers.lastSeenWeSubSig = wallpapers.readWeSubscriptionSig()
        }
    }

    Process {
        id: weApplyProc

        format: "json"
        timeout: 25000
        onFailed: {
            console.warn("wallpaper-engine.ps1 -Apply", weApplyProc.error)
            if (wallpapers.pendingWeApply) {
                const next = wallpapers.pendingWeApply
                wallpapers.pendingWeApply = null
                wallpapers.applyWeWallpaper(next.item, next.screen)
            }
        }
        onFinished: {
            const d = weApplyProc.data
            if (d && d.ok) {
                wallpapers.weRunning = true
                wallpapers.weActive = true
                if (d.activeProjectPath)
                    wallpapers.weActiveProjectPath = d.activeProjectPath
                if (d.previewPath)
                    wallpapers.weActivePreviewPath = d.previewPath
                wallpapers.stateRev++
                if (wallpapers.weConfigPath !== "")
                    wallpapers.lastSeenWeFile = wallpapers.extractWeSelectedFile(FileStore.read(wallpapers.weConfigPath))
                wallpapers.refreshThemePalette()
            }
            if (wallpapers.pendingWeApply) {
                const next = wallpapers.pendingWeApply
                wallpapers.pendingWeApply = null
                wallpapers.applyWeWallpaper(next.item, next.screen)
            }
        }
    }

    Process {
        id: weCloseProc

        property bool syncAfter: false
        property bool closedAll: true

        format: "json"
        timeout: 8000
        onFailed: console.warn("wallpaper-engine.ps1 -Close", weCloseProc.error)
        onFinished: {
            if (closedAll) {
                wallpapers.weActive = false
                wallpapers.weActiveProjectPath = ""
                wallpapers.weActivePreviewPath = ""
                wallpapers.stateRev++
            }
            if (syncAfter)
                wallpapers.syncCurrentPalette()
        }
    }

    Instantiator {
        id: runAfterCommands

        model: wallpapers.settings.runAfter

        // A process for each command in runAfter
        delegate: Process {
            onFinished: wallpapers.refreshThemePalette()
        }
    }

    Hotkey {
        keys: wallpapers.settings.hotkey
        screen: wallpapers.settings.hotkeyScreen
        onActivated: wallpapers.toggleGallery()
    }

    Text {
        id: label

        y: Math.round((parent.height - height) / 2)
        width: wallpapers.settings.iconSize
        height: wallpapers.settings.iconSize
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        text: wallpapers.settings.icon
        color: wallpapers.settings.textColor
        font.family: wallpapers.settings.iconFont.family
        font.weight: wallpapers.settings.iconFont.weight
        font.variableAxes: wallpapers.settings.iconFont.variableAxes
        font.pixelSize: wallpapers.settings.iconSize
    }

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor
        onClicked: mouse => {
            if (mouse.button === Qt.LeftButton) {
                wallpapers.toggleGallery()
            } else {
                if (wallpapers.weActive || wallpapers.weRunning)
                    wallpapers.closeWeWallpaper(-1, false)
                library.setRandomWallpaper()
            }
        }
    }

    Component {
        id: gallery

        Gallery {}
    }

    // Rounded, hardware-antialiased 16:9 thumbnail with true aspect-crop matrix
    // (never stretches 1:1 Wallpaper Engine previews or portrait wallpapers, and
    // uses zero offscreen FBO layers so rapid tab switching is crash-free & instant).
    component RoundedThumb: Item {
        id: thumb

        property string imagePath: ""
        property bool useLibraryThumb: true
        property real cornerRadius: wallpapers.settings.cornerRadius
        property int decodeWidth: 288
        property int decodeHeight: 162
        readonly property real dpr: Screen.devicePixelRatio || 1
        readonly property string fileUrl: wallpapers.pathToFileUrl(imagePath)
        readonly property real imgW: Math.max(1, picture.implicitWidth)
        readonly property real imgH: Math.max(1, picture.implicitHeight)
        readonly property real coverScale: Math.max(
            thumb.width * thumb.dpr / imgW,
            thumb.height * thumb.dpr / imgH
        )
        readonly property real offsetX: (thumb.width - (imgW / thumb.dpr) * coverScale) / 2
        readonly property real offsetY: (thumb.height - (imgH / thumb.dpr) * coverScale) / 2

        Rectangle {
            anchors.fill: parent
            radius: thumb.cornerRadius
            color: wallpapers.settings.placeholderColor
            visible: picture.status !== Image.Ready
        }

        WallpaperThumbnail {
            id: made

            path: thumb.useLibraryThumb ? thumb.imagePath : ""
            size: Qt.size(
                Math.max(16, Math.round(thumb.decodeWidth * thumb.dpr)),
                Math.max(16, Math.round(thumb.decodeHeight * thumb.dpr))
            )
        }

        Image {
            id: picture

            anchors.fill: parent
            visible: false
            source: thumb.useLibraryThumb ? made.source : thumb.fileUrl
            sourceSize: thumb.useLibraryThumb
                ? Qt.size(0, 0)
                : Qt.size(Math.round(thumb.decodeWidth * thumb.dpr), Math.round(thumb.decodeWidth * thumb.dpr))
            smooth: true
            asynchronous: true
        }

        Shape {
            anchors.fill: parent
            opacity: picture.status === Image.Ready ? 1 : 0
            visible: opacity > 0
            preferredRendererType: Shape.CurveRenderer

            Behavior on opacity {
                NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
            }

            ShapePath {
                strokeColor: "transparent"
                fillItem: picture
                fillTransform: Qt.matrix4x4(
                    thumb.coverScale, 0, 0, thumb.offsetX,
                    0, thumb.coverScale, 0, thumb.offsetY,
                    0, 0, 1, 0,
                    0, 0, 0, 1
                )

                PathRectangle {
                    width: thumb.width
                    height: thumb.height
                    radius: thumb.cornerRadius
                }
            }
        }
    }

    // Compact icon action button used in the picker toolbar
    component ToolIconButton: Rectangle {
        id: toolBtn

        property string glyph: ""
        property string tip: ""
        property bool active: false
        signal tapped

        width: 30
        height: 30
        radius: 8
        color: toolBtn.active ? Qt.alpha(wallpapers.settings.accentColor, 0.22)
            : toolHover.containsMouse ? wallpapers.settings.hoverColor : "transparent"
        border.width: toolBtn.active ? 1 : 0
        border.color: Qt.alpha(wallpapers.settings.accentColor, 0.35)

        Behavior on color {
            ColorAnimation { duration: 120; easing.type: Easing.OutCubic }
        }

        Text {
            anchors.centerIn: parent
            text: toolBtn.glyph
            color: toolBtn.active ? wallpapers.settings.accentColor
                : toolHover.containsMouse ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
            font.family: wallpapers.theme.iconFontFamily
            font.pixelSize: 15 + wallpapers.theme.iconSizeAdjust
        }

        MouseArea {
            id: toolHover

            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: toolBtn.tapped()
        }

        ToolTip.visible: toolBtn.tip !== "" && toolHover.containsMouse
        ToolTip.delay: 450
        ToolTip.text: toolBtn.tip
    }

    // Frosted-glass wallpaper picker: virtualized 16:9 grid + instant search + folder/WE/favorite
    // filters + Add Folder & Sources drawer + toggleable live 16:9 preview inspector.
    component Gallery: Window {
        id: window

        required property string screenName
        required property rect area
        property real reveal: 0
        property bool shown: false
        property bool closing: false
        property Window menu: null
        property bool pickingFolder: false
        property bool sourcesDrawerOpen: false

        property string searchQuery: ""
        // "__all__", "__fav__", "__we__", or "folder:<normalizedRoot>"
        property string activeFilter: "__all__"
        property string selectedId: ""
        property bool userSelected: false
        property int currentRev: 0
        property int screenCount: library.screenCount()

        readonly property string currentWallpaperNorm: {
            void currentRev
            void wallpapers.stateRev
            if (wallpapers.weActive && wallpapers.weActiveProjectPath !== "")
                return wallpapers.normalizePath(wallpapers.weActiveProjectPath)
            const idx = library.currentIndex(screenName)
            return idx >= 0 && idx < library.images.length ? wallpapers.normalizePath(library.images[idx].path) : ""
        }

        readonly property var allItems: {
            const out = []
            const favs = wallpapers.favoriteMap

            // 1. Static wallpapers from configured + user-added folders
            const imgs = library.images
            for (let i = 0; i < imgs.length; i++) {
                const img = imgs[i]
                const norm = wallpapers.normalizePath(img.path)
                const rootMeta = wallpapers.matchRootFolder(img.path)
                const folderLabel = rootMeta ? rootMeta.label : ""
                const folderKey = rootMeta ? rootMeta.id : ""
                const title = wallpapers.stemOf(img)
                out.push({
                    kind: "static",
                    id: norm,
                    path: img.path,
                    previewPath: img.path,
                    previewIsGif: false,
                    norm: norm,
                    name: img.name,
                    title: title,
                    folder: folderLabel,
                    folderKey: folderKey,
                    openDir: wallpapers.folderDirOf(img.path),
                    weType: "",
                    weSource: "",
                    builtin: false,
                    favorite: !!favs[norm],
                    searchBlob: (title + " " + folderLabel + " static image").toLowerCase()
                })
            }

            // 2. Installed Wallpaper Engine items (Workshop & My Projects; optional Built-in defaults)
            const showDefaults = wallpapers.includeWeDefaults
            const weList = wallpapers.weItems || []
            for (let i = 0; i < weList.length; i++) {
                const we = weList[i]
                if (!we || !we.projectPath || !we.previewPath)
                    continue
                if (we.builtin && !showDefaults)
                    continue
                const norm = wallpapers.normalizePath(we.projectPath)
                const title = we.title || "Wallpaper Engine"
                const tagText = wallpapers.toJsArray(we.tags).join(" ")
                out.push({
                    kind: "we",
                    id: norm,
                    path: we.projectPath,
                    previewPath: we.previewPath,
                    previewIsGif: !!we.previewIsGif,
                    norm: norm,
                    name: title,
                    title: title,
                    folder: "Wallpaper Engine",
                    folderKey: "__we__",
                    openDir: we.dir || wallpapers.folderDirOf(we.projectPath),
                    weType: we.type || "scene",
                    weSource: we.source || "workshop",
                    builtin: !!we.builtin,
                    favorite: !!favs[norm],
                    searchBlob: (title + " wallpaper engine live " + (we.type || "") + " " + (we.source || "") + " " + tagText).toLowerCase()
                })
            }

            return out
        }

        readonly property var folderImageCounts: {
            const counts = {}
            for (const item of allItems) {
                if (item.kind === "static" && item.folderKey !== "")
                    counts[item.folderKey] = (counts[item.folderKey] || 0) + 1
            }
            return counts
        }

        readonly property var filterTabs: {
            let favCount = 0
            let weCount = 0
            for (const item of allItems) {
                if (item.favorite)
                    favCount++
                if (item.kind === "we")
                    weCount++
            }
            const tabs = [{ id: "__all__", label: qsTr("All"), count: allItems.length, kind: "all" }]
            tabs.push({ id: "__fav__", label: qsTr("Favorites"), count: favCount, kind: "fav" })
            if (wallpapers.weInstalled)
                tabs.push({ id: "__we__", label: qsTr("Wallpaper Engine"), count: weCount, kind: "we" })
            for (const meta of wallpapers.folderMetaList) {
                tabs.push({
                    id: meta.id,
                    label: meta.label,
                    count: folderImageCounts[meta.id] || 0,
                    kind: "folder",
                    folderPath: meta.path
                })
            }
            return tabs
        }

        readonly property var filteredItems: {
            const q = searchQuery.trim().toLowerCase()
            const f = activeFilter
            const mode = wallpapers.sortMode
            const out = []
            for (const item of allItems) {
                if (f === "__fav__" && !item.favorite)
                    continue
                else if (f === "__we__" && item.kind !== "we")
                    continue
                else if (f.startsWith("folder:") && item.folderKey !== f)
                    continue
                if (q !== "" && !item.searchBlob.includes(q))
                    continue
                out.push(item)
            }
            if (mode === "favorites") {
                out.sort((a, b) => (b.favorite ? 1 : 0) - (a.favorite ? 1 : 0) || a.title.localeCompare(b.title))
            } else if (mode === "name") {
                out.sort((a, b) => a.title.localeCompare(b.title))
            }
            return out
        }

        readonly property int selectedIndex: {
            if (filteredItems.length === 0)
                return -1
            if (selectedId !== "") {
                const norm = wallpapers.normalizePath(selectedId)
                for (let i = 0; i < filteredItems.length; i++) {
                    if (filteredItems[i].norm === norm)
                        return i
                }
            }
            return 0
        }

        readonly property var selectedItem: selectedIndex >= 0 && selectedIndex < filteredItems.length
            ? filteredItems[selectedIndex] : null

        function selectIndex(idx: int) {
            if (filteredItems.length === 0)
                return
            userSelected = true
            const clamped = Math.max(0, Math.min(filteredItems.length - 1, idx))
            selectedId = filteredItems[clamped].id
            grid.positionViewAtIndex(clamped, GridView.Contain)
        }

        function syncSelectionToCurrent() {
            if (allItems.length === 0)
                return
            if (currentWallpaperNorm !== "") {
                for (let i = 0; i < filteredItems.length; i++) {
                    if (filteredItems[i].norm === currentWallpaperNorm) {
                        selectedId = filteredItems[i].id
                        grid.positionViewAtIndex(i, GridView.Center)
                        return
                    }
                }
            }
            if (filteredItems.length > 0 && selectedId === "")
                selectedId = filteredItems[0].id
        }

        function applyRandomFromFiltered() {
            const pool = filteredItems.length > 0 ? filteredItems : allItems
            if (pool.length === 0)
                return
            const candidates = pool.length > 1
                ? pool.filter(item => item.norm !== currentWallpaperNorm)
                : pool
            const pick = candidates[Math.floor(Math.random() * candidates.length)]
            if (pick) {
                selectedId = pick.id
                applyItem(pick, -1)
            }
        }

        function openAddFolderDialog() {
            pickingFolder = true
            if (wallpapers.effectiveFolders.length > 0) {
                const startDir = wallpapers.folderDirOf(wallpapers.effectiveFolders[0])
                if (startDir !== "")
                    folderDialog.currentFolder = wallpapers.pathToFileUrl(startDir)
            }
            folderDialog.open()
        }

        function openMenu(item: var, position: point) {
            if (!item)
                return
            menu?.close()
            const screen = surface.Screen
            menu = menuComponent.createObject(null, {
                item: item,
                screens: library.screenCount(),
                position: position,
                area: Qt.rect(screen.virtualX, screen.virtualY, screen.width, screen.height)
            })
        }

        function openFolderMenu(folderPath: string, folderId: string, position: point) {
            menu?.close()
            const screen = surface.Screen
            menu = folderMenuComponent.createObject(null, {
                folderPath: folderPath,
                folderId: folderId,
                position: position,
                area: Qt.rect(screen.virtualX, screen.virtualY, screen.width, screen.height)
            })
        }

        function dismiss() {
            if (closing)
                return
            closing = true
            fadeIn.stop()
            fadeOut.start()
        }

        function applyItem(item: var, screen: int) {
            if (!item || !item.path)
                return
            if (item.kind === "we") {
                wallpapers.applyWeWallpaper(item, screen)
                dismiss()
                return
            }
            // Static image: apply via YASB WallpaperLibrary and stop active Wallpaper Engine
            // overlay so the static wallpaper stays cleanly visible without WE reclaiming it.
            const ok = screen < 0 ? library.setWallpaper(item.path) : library.setWallpaperOn(item.path, screen)
            if (ok) {
                if (wallpapers.weActive || wallpapers.weRunning)
                    wallpapers.closeWeWallpaper(screen, false)
                dismiss()
            }
        }

        flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.NoDropShadowWindowHint
        color: "transparent"
        x: area.x
        y: area.y
        width: area.width
        height: area.height

        FolderDialog {
            id: folderDialog

            title: qsTr("Add Wallpaper Folder")
            onAccepted: {
                const chosen = wallpapers.urlToWindowsPath(selectedFolder)
                window.pickingFolder = false
                if (chosen !== "") {
                    const filterId = wallpapers.addFolder(chosen)
                    if (filterId !== "" && !window.sourcesDrawerOpen)
                        window.activeFilter = filterId
                }
                window.requestActivate()
                keyScope.forceActiveFocus()
            }
            onRejected: {
                window.pickingFolder = false
                window.requestActivate()
                keyScope.forceActiveFocus()
            }
        }

        Component.onCompleted: {
            visible = true
            requestActivate()
            syncSelectionToCurrent()
            keyScope.forceActiveFocus()
        }

        onFrameSwapped: {
            if (shown)
                return
            shown = true
            fadeIn.start()
        }

        onActiveChanged: {
            if (!active && !menu && !pickingFolder)
                dismiss()
        }

        onVisibleChanged: {
            if (visible)
                return
            wallpapers.opened = null
            destroy()
        }

        Component.onDestruction: menu?.destroy()

        Connections {
            target: library
            function onImagesChanged() {
                window.screenCount = library.screenCount()
                window.currentRev++
                if (!window.userSelected)
                    window.syncSelectionToCurrent()
            }
            function onCurrentChanged() {
                window.currentRev++
                if (!window.userSelected)
                    window.syncSelectionToCurrent()
            }
        }

        Connections {
            target: wallpapers
            function onStateRevChanged() {
                if (!window.userSelected)
                    window.syncSelectionToCurrent()
            }
        }

        Backdrop {
            bar: window.visible ? wallpapers.Window.window : null
            item: surface
        }

        NumberAnimation {
            id: fadeIn

            target: window
            property: "reveal"
            to: 1
            duration: wallpapers.settings.animationDuration
            easing.type: Easing.OutCubic
        }

        SequentialAnimation {
            id: fadeOut

            NumberAnimation {
                target: window
                property: "reveal"
                to: 0
                duration: Math.max(100, wallpapers.settings.animationDuration - 20)
                easing.type: Easing.InCubic
            }

            ScriptAction {
                script: window.close()
            }
        }

        Rectangle {
            id: surface

            anchors.fill: parent
            radius: wallpapers.settings.popupRadius
            color: wallpapers.settings.popupColor
            border.width: 1
            border.color: wallpapers.settings.popupBorderColor
            opacity: window.reveal
            scale: 0.96 + window.reveal * 0.04
            transformOrigin: Item.Center
            clip: true

            // Keyboard navigation root (active whenever search box is not focused)
            FocusScope {
                id: keyScope

                anchors.fill: parent
                focus: true

                Keys.onEscapePressed: {
                    if (window.sourcesDrawerOpen) {
                        window.sourcesDrawerOpen = false
                    } else if (window.searchQuery !== "") {
                        window.searchQuery = ""
                        searchInput.text = ""
                    } else {
                        window.dismiss()
                    }
                }
                Keys.onReturnPressed: if (!window.sourcesDrawerOpen && window.selectedItem) window.applyItem(window.selectedItem, -1)
                Keys.onEnterPressed: if (!window.sourcesDrawerOpen && window.selectedItem) window.applyItem(window.selectedItem, -1)
                Keys.onPressed: event => {
                    if (window.sourcesDrawerOpen)
                        return
                    if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_F) {
                        searchInput.forceActiveFocus()
                        searchInput.selectAll()
                        event.accepted = true
                        return
                    }
                    if (event.key === Qt.Key_Slash) {
                        searchInput.forceActiveFocus()
                        searchInput.selectAll()
                        event.accepted = true
                        return
                    }
                    const cols = Math.max(1, grid.columns)
                    const cur = Math.max(0, window.selectedIndex)
                    if (event.key === Qt.Key_Left) {
                        window.selectIndex(cur - 1)
                    } else if (event.key === Qt.Key_Right) {
                        window.selectIndex(cur + 1)
                    } else if (event.key === Qt.Key_Up) {
                        window.selectIndex(cur - cols)
                    } else if (event.key === Qt.Key_Down) {
                        window.selectIndex(cur + cols)
                    } else if (event.key === Qt.Key_PageUp) {
                        window.selectIndex(cur - cols * 3)
                    } else if (event.key === Qt.Key_PageDown) {
                        window.selectIndex(cur + cols * 3)
                    } else if (event.key === Qt.Key_Home) {
                        window.selectIndex(0)
                    } else if (event.key === Qt.Key_End) {
                        window.selectIndex(window.filteredItems.length - 1)
                    } else if (event.key === Qt.Key_R && !searchInput.activeFocus) {
                        window.applyRandomFromFiltered()
                    } else if (event.key === Qt.Key_F && !searchInput.activeFocus && window.selectedItem) {
                        wallpapers.toggleFavorite(window.selectedItem.id)
                    } else if (event.key === Qt.Key_P && !searchInput.activeFocus) {
                        wallpapers.showPreviewPane = !wallpapers.showPreviewPane
                    } else if (event.key === Qt.Key_G && !searchInput.activeFocus) {
                        wallpapers.compactGrid = !wallpapers.compactGrid
                    } else {
                        return
                    }
                    event.accepted = true
                }

                ColumnLayout {
                    anchors.fill: parent
                    spacing: 0

                    // ── Top Toolbar: Search + Source/Folder Filters + Actions ──
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 54
                        Layout.leftMargin: 14
                        Layout.rightMargin: 12
                        spacing: 10

                        // Search box
                        Rectangle {
                            Layout.preferredWidth: 200
                            Layout.preferredHeight: 32
                            radius: 9
                            color: wallpapers.dark ? Qt.alpha("#000000", 0.24) : Qt.alpha("#000000", 0.06)
                            border.width: 1
                            border.color: searchInput.activeFocus
                                ? wallpapers.settings.accentColor : wallpapers.settings.cardBorderColor

                            Behavior on border.color {
                                ColorAnimation { duration: 140; easing.type: Easing.OutCubic }
                            }

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 9
                                anchors.rightMargin: 6
                                spacing: 6

                                Text {
                                    text: wallpapers.theme.icons.search
                                    color: searchInput.activeFocus
                                        ? wallpapers.settings.accentColor : wallpapers.settings.tertiaryTextColor
                                    font.family: wallpapers.theme.iconFontFamily
                                    font.pixelSize: 13 + wallpapers.theme.iconSizeAdjust
                                }

                                TextInput {
                                    id: searchInput

                                    Layout.fillWidth: true
                                    verticalAlignment: TextInput.AlignVCenter
                                    color: wallpapers.settings.textColor
                                    selectionColor: Qt.alpha(wallpapers.settings.accentColor, 0.35)
                                    selectedTextColor: wallpapers.settings.textColor
                                    font: wallpapers.settings.popupSmallFont
                                    clip: true
                                    onTextEdited: window.searchQuery = text

                                    Text {
                                        anchors.fill: parent
                                        verticalAlignment: Text.AlignVCenter
                                        visible: searchInput.text === ""
                                        text: qsTr("Search wallpapers...")
                                        color: wallpapers.settings.tertiaryTextColor
                                        font: wallpapers.settings.popupSmallFont
                                    }

                                    Keys.onEscapePressed: {
                                        if (searchInput.text !== "") {
                                            searchInput.text = ""
                                            window.searchQuery = ""
                                        } else {
                                            window.dismiss()
                                        }
                                    }
                                    Keys.onDownPressed: {
                                        keyScope.forceActiveFocus()
                                        window.selectIndex(Math.max(0, window.selectedIndex))
                                    }
                                    Keys.onReturnPressed: {
                                        if (window.selectedItem)
                                            window.applyItem(window.selectedItem, -1)
                                    }
                                    Keys.onEnterPressed: {
                                        if (window.selectedItem)
                                            window.applyItem(window.selectedItem, -1)
                                    }
                                }

                                Rectangle {
                                    visible: searchInput.text !== ""
                                    Layout.preferredWidth: 18
                                    Layout.preferredHeight: 18
                                    radius: 9
                                    color: clearHover.containsMouse ? wallpapers.settings.hoverColor : "transparent"

                                    Text {
                                        anchors.centerIn: parent
                                        text: wallpapers.theme.icons.close
                                        color: wallpapers.settings.secondaryTextColor
                                        font.family: wallpapers.theme.iconFontFamily
                                        font.pixelSize: 11 + wallpapers.theme.iconSizeAdjust
                                    }

                                    MouseArea {
                                        id: clearHover

                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            searchInput.text = ""
                                            window.searchQuery = ""
                                            keyScope.forceActiveFocus()
                                        }
                                    }
                                }
                            }
                        }

                        // Filter strip: All, Favorites, Wallpaper Engine, Folders, and quick "+ Add folder"
                        Flickable {
                            id: filterFlick

                            Layout.fillWidth: true
                            Layout.preferredHeight: 30
                            contentWidth: filterRow.implicitWidth
                            contentHeight: height
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds

                            Row {
                                id: filterRow

                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 6

                                Repeater {
                                    model: window.filterTabs

                                    delegate: Rectangle {
                                        id: filterPill

                                        required property var modelData
                                        readonly property bool active: window.activeFilter === modelData.id

                                        width: pillContent.implicitWidth + 18
                                        height: 28
                                        radius: 8
                                        color: filterPill.active ? wallpapers.settings.accentColor
                                            : pillHover.containsMouse ? wallpapers.settings.hoverColor
                                            : wallpapers.settings.cardColor
                                        border.width: 1
                                        border.color: filterPill.active ? "transparent" : wallpapers.settings.cardBorderColor

                                        Behavior on color {
                                            ColorAnimation { duration: 140; easing.type: Easing.OutCubic }
                                        }

                                        Row {
                                            id: pillContent

                                            anchors.centerIn: parent
                                            spacing: 5

                                            Text {
                                                anchors.verticalCenter: parent.verticalCenter
                                                visible: filterPill.modelData.kind === "fav"
                                                text: wallpapers.theme.icons.star
                                                color: filterPill.active ? wallpapers.settings.textOnAccentColor : wallpapers.settings.favoriteColor
                                                font.family: wallpapers.theme.iconFillFontFamily
                                                font.pixelSize: 12 + wallpapers.theme.iconSizeAdjust
                                            }

                                            Text {
                                                anchors.verticalCenter: parent.verticalCenter
                                                visible: filterPill.modelData.kind === "we"
                                                text: wallpapers.theme.icons.live
                                                color: filterPill.active ? wallpapers.settings.textOnAccentColor : wallpapers.settings.accentColor
                                                font.family: wallpapers.theme.iconFillFontFamily
                                                font.pixelSize: 12 + wallpapers.theme.iconSizeAdjust
                                            }

                                            Text {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: filterPill.modelData.label
                                                color: filterPill.active ? wallpapers.settings.textOnAccentColor
                                                    : pillHover.containsMouse ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                font.family: wallpapers.settings.popupSmallFont.family
                                                font.pixelSize: 12
                                                font.weight: filterPill.active ? 750 : wallpapers.settings.popupSmallFont.weight
                                                font.variableAxes: wallpapers.settings.popupSmallFont.variableAxes
                                            }

                                            Text {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: String(filterPill.modelData.count)
                                                color: filterPill.active ? Qt.alpha(wallpapers.settings.textOnAccentColor, 0.78)
                                                    : wallpapers.settings.tertiaryTextColor
                                                font.family: wallpapers.settings.popupSmallFont.family
                                                font.pixelSize: 11
                                                font.weight: wallpapers.settings.popupSmallFont.weight
                                                font.variableAxes: wallpapers.settings.popupSmallFont.variableAxes
                                            }
                                        }

                                        MouseArea {
                                            id: pillHover

                                            anchors.fill: parent
                                            hoverEnabled: true
                                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: mouse => {
                                                if (mouse.button === Qt.RightButton && filterPill.modelData.kind === "folder") {
                                                    window.openFolderMenu(
                                                        filterPill.modelData.folderPath,
                                                        filterPill.modelData.id,
                                                        filterPill.mapToGlobal(mouse.x, mouse.y)
                                                    )
                                                    return
                                                }
                                                window.activeFilter = filterPill.modelData.id
                                                keyScope.forceActiveFocus()
                                            }
                                        }
                                    }
                                }

                                // Quick inline "+ Add" folder pill
                                Rectangle {
                                    id: addFolderPill

                                    width: addPillRow.implicitWidth + 14
                                    height: 28
                                    radius: 8
                                    color: addPillHover.containsMouse ? wallpapers.settings.hoverColor : "transparent"
                                    border.width: 1
                                    border.color: addPillHover.containsMouse
                                        ? wallpapers.settings.accentColor : wallpapers.settings.cardBorderColor

                                    Behavior on color {
                                        ColorAnimation { duration: 140; easing.type: Easing.OutCubic }
                                    }

                                    Row {
                                        id: addPillRow

                                        anchors.centerIn: parent
                                        spacing: 4

                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: wallpapers.theme.icons.add
                                            color: addPillHover.containsMouse
                                                ? wallpapers.settings.accentColor : wallpapers.settings.secondaryTextColor
                                            font.family: wallpapers.theme.iconFontFamily
                                            font.pixelSize: 13 + wallpapers.theme.iconSizeAdjust
                                        }

                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: qsTr("Add")
                                            color: addPillHover.containsMouse
                                                ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                            font.family: wallpapers.settings.popupSmallFont.family
                                            font.pixelSize: 12
                                            font.weight: wallpapers.settings.popupSmallFont.weight
                                            font.variableAxes: wallpapers.settings.popupSmallFont.variableAxes
                                        }
                                    }

                                    MouseArea {
                                        id: addPillHover

                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: window.openAddFolderDialog()
                                    }

                                    ToolTip.visible: addPillHover.containsMouse
                                    ToolTip.delay: 450
                                    ToolTip.text: qsTr("Add a wallpaper folder")
                                }
                            }
                        }

                        // Action buttons
                        Row {
                            spacing: 4

                            ToolIconButton {
                                glyph: wallpapers.theme.icons.shuffle
                                tip: qsTr("Random wallpaper (R)")
                                onTapped: window.applyRandomFromFiltered()
                            }

                            ToolIconButton {
                                glyph: wallpapers.theme.icons.sort
                                active: wallpapers.sortMode !== "default"
                                tip: wallpapers.sortMode === "favorites" ? qsTr("Sort: Favorites first (click for A–Z)")
                                    : wallpapers.sortMode === "name" ? qsTr("Sort: Name A–Z (click for default)")
                                    : qsTr("Sort: Default (click for Favorites first)")
                                onTapped: wallpapers.sortMode = wallpapers.sortMode === "default" ? "favorites"
                                    : wallpapers.sortMode === "favorites" ? "name" : "default"
                            }

                            ToolIconButton {
                                glyph: wallpapers.theme.icons.grid
                                active: wallpapers.compactGrid
                                tip: wallpapers.compactGrid ? qsTr("Standard grid size (G)") : qsTr("Compact grid — fit more on screen (G)")
                                onTapped: wallpapers.compactGrid = !wallpapers.compactGrid
                            }

                            ToolIconButton {
                                glyph: wallpapers.theme.icons.sidebar
                                active: wallpapers.showPreviewPane
                                tip: wallpapers.showPreviewPane ? qsTr("Hide preview pane (P)") : qsTr("Show preview pane (P)")
                                onTapped: wallpapers.showPreviewPane = !wallpapers.showPreviewPane
                            }

                            ToolIconButton {
                                glyph: wallpapers.theme.icons.folderPlus
                                active: window.sourcesDrawerOpen
                                tip: qsTr("Manage folders & Wallpaper Engine")
                                onTapped: window.sourcesDrawerOpen = !window.sourcesDrawerOpen
                            }

                            ToolIconButton {
                                glyph: wallpapers.theme.icons.refresh
                                tip: qsTr("Rescan folders & Wallpaper Engine")
                                onTapped: {
                                    library.refresh()
                                    wallpapers.scanWallpaperEngine()
                                }
                            }

                            ToolIconButton {
                                glyph: wallpapers.theme.icons.close
                                tip: qsTr("Close (Esc)")
                                onTapped: window.dismiss()
                            }
                        }
                    }

                    // Header divider
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 1
                        color: wallpapers.settings.dividerColor
                    }

                    // ── Body: Virtualized 16:9 Grid + Toggleable Live Preview Pane ──
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: 0

                        // Grid Pane
                        Item {
                            Layout.fillWidth: true
                            Layout.fillHeight: true

                            ColumnLayout {
                                anchors.fill: parent
                                spacing: 0

                                // Subtle Wallpaper Engine context bar when browsing Wallpaper Engine tab
                                Rectangle {
                                    visible: window.activeFilter === "__we__" && wallpapers.weInstalled && wallpapers.weDefaultCount > 0
                                    Layout.fillWidth: true
                                    Layout.leftMargin: 14
                                    Layout.rightMargin: 14
                                    Layout.topMargin: 10
                                    Layout.preferredHeight: 32
                                    radius: 8
                                    color: wallpapers.settings.cardColor
                                    border.width: 1
                                    border.color: wallpapers.settings.cardBorderColor

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 8
                                        spacing: 8

                                        Text {
                                            text: wallpapers.theme.icons.live
                                            color: wallpapers.settings.accentColor
                                            font.family: wallpapers.theme.iconFillFontFamily
                                            font.pixelSize: 13 + wallpapers.theme.iconSizeAdjust
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            text: wallpapers.weActive
                                                ? qsTr("Wallpaper Engine active · Matugen syncs from preview")
                                                : wallpapers.weRunning
                                                    ? qsTr("Wallpaper Engine ready · click Apply to activate")
                                                    : qsTr("Wallpaper Engine installed · auto-starts on apply")
                                            elide: Text.ElideRight
                                            color: wallpapers.settings.secondaryTextColor
                                            font.family: wallpapers.settings.popupSmallFont.family
                                            font.pixelSize: 11
                                            font.weight: wallpapers.settings.popupSmallFont.weight
                                            font.variableAxes: wallpapers.settings.popupSmallFont.variableAxes
                                        }

                                        Rectangle {
                                            Layout.preferredWidth: defaultsChipLabel.implicitWidth + 14
                                            Layout.preferredHeight: 22
                                            radius: 6
                                            color: wallpapers.includeWeDefaults
                                                ? Qt.alpha(wallpapers.settings.accentColor, 0.22)
                                                : defaultsChipHover.containsMouse ? wallpapers.settings.hoverColor : "transparent"
                                            border.width: 1
                                            border.color: wallpapers.includeWeDefaults
                                                ? Qt.alpha(wallpapers.settings.accentColor, 0.45) : wallpapers.settings.cardBorderColor

                                            Text {
                                                id: defaultsChipLabel

                                                anchors.centerIn: parent
                                                text: wallpapers.includeWeDefaults
                                                    ? qsTr("Built-in (%1) ✓").arg(wallpapers.weDefaultCount)
                                                    : qsTr("+ %1 built-in").arg(wallpapers.weDefaultCount)
                                                color: wallpapers.includeWeDefaults
                                                    ? wallpapers.settings.accentColor : wallpapers.settings.secondaryTextColor
                                                font.family: wallpapers.settings.popupSmallFont.family
                                                font.pixelSize: 11
                                                font.weight: 650
                                                font.variableAxes: wallpapers.settings.popupSmallFont.variableAxes
                                            }

                                            MouseArea {
                                                id: defaultsChipHover

                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: wallpapers.setIncludeWeDefaults(!wallpapers.includeWeDefaults)
                                            }
                                        }
                                    }
                                }

                                Item {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true

                                    GridView {
                                        id: grid

                                        readonly property int gap: wallpapers.compactGrid ? 8 : 10
                                        readonly property int targetTile: wallpapers.compactGrid ? 164 : 215
                                        readonly property int columns: Math.max(2, Math.floor((width + gap) / targetTile))

                                        anchors.fill: parent
                                        anchors.leftMargin: 14
                                        anchors.rightMargin: 4
                                        anchors.topMargin: 10
                                        anchors.bottomMargin: 12
                                        clip: true
                                        boundsBehavior: Flickable.StopAtBounds
                                        cellWidth: Math.floor((width - 4) / columns)
                                        cellHeight: Math.round((cellWidth - gap) * 9 / 16) + gap
                                        cacheBuffer: cellHeight * 3
                                        model: window.filteredItems
                                        ScrollBar.vertical: ScrollBar {
                                            id: gridScroll

                                            policy: ScrollBar.AsNeeded
                                            width: 6
                                            contentItem: Rectangle {
                                                implicitWidth: 6
                                                radius: 3
                                                visible: gridScroll.size < 0.995
                                                color: Qt.alpha(wallpapers.settings.textColor, gridScroll.pressed ? 0.55 : gridScroll.hovered ? 0.40 : 0.22)
                                            }
                                        }

                                        delegate: Item {
                                            id: cell

                                            required property var modelData
                                            required property int index

                                            readonly property bool selected: cell.index === window.selectedIndex
                                            readonly property bool active: cell.modelData.norm === window.currentWallpaperNorm && window.currentWallpaperNorm !== ""
                                            readonly property bool fav: cell.modelData.favorite
                                            readonly property bool isWe: cell.modelData.kind === "we"

                                            width: grid.cellWidth
                                            height: grid.cellHeight

                                            Item {
                                                id: card

                                                x: 0
                                                y: 0
                                                width: cell.width - grid.gap
                                                height: cell.height - grid.gap
                                                scale: cardHover.containsMouse ? 1.02 : 1.0

                                                Behavior on scale {
                                                    NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
                                                }

                                                RoundedThumb {
                                                    anchors.fill: parent
                                                    imagePath: cell.modelData.previewPath
                                                    useLibraryThumb: !cell.isWe
                                                    cornerRadius: wallpapers.settings.cornerRadius
                                                }

                                                // Bottom scrim & title shown on hover or selection
                                                Rectangle {
                                                    anchors.left: parent.left
                                                    anchors.right: parent.right
                                                    anchors.bottom: parent.bottom
                                                    height: 36
                                                    radius: wallpapers.settings.cornerRadius
                                                    opacity: cardHover.containsMouse || cell.selected ? 1 : 0

                                                    Behavior on opacity {
                                                        NumberAnimation { duration: 130; easing.type: Easing.OutCubic }
                                                    }

                                                    gradient: Gradient {
                                                        GradientStop { position: 0.0; color: "transparent" }
                                                        GradientStop { position: 1.0; color: Qt.alpha("#000000", 0.78) }
                                                    }

                                                    Text {
                                                        anchors.left: parent.left
                                                        anchors.right: parent.right
                                                        anchors.bottom: parent.bottom
                                                        anchors.leftMargin: 8
                                                        anchors.rightMargin: 8
                                                        anchors.bottomMargin: 6
                                                        text: cell.modelData.title
                                                        textFormat: Text.PlainText
                                                        elide: Text.ElideRight
                                                        color: "#FFFFFF"
                                                        font.family: wallpapers.settings.popupSmallFont.family
                                                        font.pixelSize: 11
                                                        font.weight: 650
                                                        font.variableAxes: wallpapers.settings.popupSmallFont.variableAxes
                                                    }
                                                }

                                                // Selection / hover border ring
                                                Rectangle {
                                                    anchors.fill: parent
                                                    radius: wallpapers.settings.cornerRadius
                                                    color: "transparent"
                                                    border.width: cell.selected ? 2 : 1
                                                    border.color: cell.selected ? wallpapers.settings.accentColor
                                                        : cardHover.containsMouse ? Qt.alpha("#FFFFFF", 0.45)
                                                        : Qt.alpha("#FFFFFF", 0.10)

                                                    Behavior on border.color {
                                                        ColorAnimation { duration: 120; easing.type: Easing.OutCubic }
                                                    }
                                                }

                                                // Active wallpaper badge (top-left)
                                                Rectangle {
                                                    visible: cell.active
                                                    anchors.left: parent.left
                                                    anchors.top: parent.top
                                                    anchors.margins: 7
                                                    width: activeRow.implicitWidth + 10
                                                    height: 20
                                                    radius: 6
                                                    color: wallpapers.settings.accentColor

                                                    Row {
                                                        id: activeRow

                                                        anchors.centerIn: parent
                                                        spacing: 3

                                                        Text {
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: cell.isWe ? wallpapers.theme.icons.live : wallpapers.theme.icons.check
                                                            color: wallpapers.settings.textOnAccentColor
                                                            font.family: cell.isWe ? wallpapers.theme.iconFillFontFamily : wallpapers.theme.iconFontFamily
                                                            font.pixelSize: 10 + wallpapers.theme.iconSizeAdjust
                                                        }

                                                        Text {
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: cell.isWe ? qsTr("Live") : qsTr("Active")
                                                            color: wallpapers.settings.textOnAccentColor
                                                            font.family: wallpapers.settings.popupSmallFont.family
                                                            font.pixelSize: 10
                                                            font.weight: 700
                                                        }
                                                    }
                                                }

                                                // Subtle Wallpaper Engine type badge (top-left when not active)
                                                Rectangle {
                                                    visible: cell.isWe && !cell.active
                                                    anchors.left: parent.left
                                                    anchors.top: parent.top
                                                    anchors.margins: 7
                                                    width: weBadgeRow.implicitWidth + 10
                                                    height: 20
                                                    radius: 6
                                                    color: Qt.alpha("#000000", 0.60)
                                                    border.width: 1
                                                    border.color: Qt.alpha("#FFFFFF", 0.16)

                                                    Row {
                                                        id: weBadgeRow

                                                        anchors.centerIn: parent
                                                        spacing: 3

                                                        Text {
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: wallpapers.weTypeIcon(cell.modelData.weType)
                                                            color: wallpapers.settings.accentColor
                                                            font.family: wallpapers.theme.iconFontFamily
                                                            font.pixelSize: 10 + wallpapers.theme.iconSizeAdjust
                                                        }

                                                        Text {
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: wallpapers.formatWeType(cell.modelData.weType)
                                                            color: "#FFFFFF"
                                                            font.family: wallpapers.settings.popupSmallFont.family
                                                            font.pixelSize: 10
                                                            font.weight: 650
                                                        }
                                                    }
                                                }

                                                // Card click / double-click / context-menu area
                                                MouseArea {
                                                    id: cardHover

                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: mouse => {
                                                        keyScope.forceActiveFocus()
                                                        window.userSelected = true
                                                        window.selectedId = cell.modelData.id
                                                        if (mouse.button === Qt.RightButton)
                                                            window.openMenu(cell.modelData, card.mapToGlobal(mouse.x, mouse.y))
                                                    }
                                                    onDoubleClicked: mouse => {
                                                        if (mouse.button === Qt.LeftButton)
                                                            window.applyItem(cell.modelData, -1)
                                                    }
                                                }

                                                // Favorite star toggle (top-right; visible when favorited or hovered)
                                                Rectangle {
                                                    anchors.right: parent.right
                                                    anchors.top: parent.top
                                                    anchors.margins: 6
                                                    width: 24
                                                    height: 24
                                                    radius: 7
                                                    opacity: cell.fav || cardHover.containsMouse || starHover.containsMouse ? 1 : 0
                                                    visible: opacity > 0
                                                    color: Qt.alpha("#000000", starHover.containsMouse ? 0.68 : 0.48)

                                                    Behavior on opacity {
                                                        NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
                                                    }

                                                    Text {
                                                        anchors.centerIn: parent
                                                        text: wallpapers.theme.icons.star
                                                        color: cell.fav ? wallpapers.settings.favoriteColor : "#FFFFFF"
                                                        font.family: cell.fav ? wallpapers.theme.iconFillFontFamily : wallpapers.theme.iconFontFamily
                                                        font.pixelSize: 13 + wallpapers.theme.iconSizeAdjust
                                                    }

                                                    MouseArea {
                                                        id: starHover

                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: wallpapers.toggleFavorite(cell.modelData.id)
                                                    }
                                                }
                                            }
                                        }
                                    }

                                    // Empty state
                                    Column {
                                        anchors.centerIn: parent
                                        visible: window.filteredItems.length === 0
                                        spacing: 10

                                        Text {
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            text: window.activeFilter === "__fav__" ? wallpapers.theme.icons.star
                                                : window.activeFilter === "__we__" ? wallpapers.theme.icons.live
                                                : wallpapers.theme.icons.wallpaper
                                            color: wallpapers.settings.tertiaryTextColor
                                            font.family: wallpapers.theme.iconFontFamily
                                            font.pixelSize: 28 + wallpapers.theme.iconSizeAdjust
                                        }

                                        Text {
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            text: (library.scanning || wallpapers.weScanning) ? qsTr("Scanning wallpapers...")
                                                : window.searchQuery !== "" ? qsTr("No wallpapers match \"%1\"").arg(window.searchQuery)
                                                : window.activeFilter === "__fav__" ? qsTr("No favorites yet — click ★ on any wallpaper")
                                                : window.activeFilter === "__we__" ? qsTr("No subscribed Wallpaper Engine wallpapers")
                                                : qsTr("No wallpapers found in this folder")
                                            color: wallpapers.settings.secondaryTextColor
                                            font: wallpapers.settings.popupFont
                                        }

                                        Rectangle {
                                            visible: window.searchQuery === "" && window.activeFilter !== "__fav__" && window.activeFilter !== "__we__"
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            width: emptyAddRow.implicitWidth + 20
                                            height: 30
                                            radius: 8
                                            color: emptyAddHover.containsMouse ? wallpapers.settings.hoverColor : wallpapers.settings.cardColor
                                            border.width: 1
                                            border.color: wallpapers.settings.cardBorderColor

                                            Row {
                                                id: emptyAddRow

                                                anchors.centerIn: parent
                                                spacing: 6

                                                Text {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: wallpapers.theme.icons.folderPlus
                                                    color: wallpapers.settings.accentColor
                                                    font.family: wallpapers.theme.iconFontFamily
                                                    font.pixelSize: 13 + wallpapers.theme.iconSizeAdjust
                                                }

                                                Text {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: qsTr("Add Folder")
                                                    color: wallpapers.settings.textColor
                                                    font: wallpapers.settings.popupSmallFont
                                                }
                                            }

                                            MouseArea {
                                                id: emptyAddHover

                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: window.openAddFolderDialog()
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // Vertical divider before preview pane
                        Rectangle {
                            visible: wallpapers.showPreviewPane
                            Layout.fillHeight: true
                            implicitWidth: 1
                            color: wallpapers.settings.dividerColor
                        }

                        // ── Right Live Preview & Actions Inspector ──
                        Item {
                            visible: wallpapers.showPreviewPane
                            Layout.preferredWidth: 316
                            Layout.fillHeight: true

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 14
                                spacing: 12
                                visible: window.selectedItem !== null

                                // Large sharp 16:9 preview (plays live GIF motion for Wallpaper Engine .gif previews)
                                Item {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: Math.round(width * 9 / 16)

                                    RoundedThumb {
                                        anchors.fill: parent
                                        visible: !heroGifLoader.active
                                        imagePath: heroGifLoader.active ? "" : (window.selectedItem?.previewPath ?? "")
                                        useLibraryThumb: (window.selectedItem?.kind ?? "static") !== "we"
                                        cornerRadius: 10
                                        decodeWidth: 480
                                        decodeHeight: 270
                                    }

                                    Loader {
                                        id: heroGifLoader

                                        anchors.fill: parent
                                        active: !!(window.selectedItem?.previewIsGif) && window.visible && !window.closing
                                        sourceComponent: Item {
                                            id: heroGifRoot

                                            readonly property string gifUrl: wallpapers.pathToFileUrl(window.selectedItem?.previewPath ?? "")

                                            Rectangle {
                                                anchors.fill: parent
                                                radius: 10
                                                color: wallpapers.settings.placeholderColor
                                                visible: heroAnimImg.status !== AnimatedImage.Ready
                                            }

                                            Item {
                                                id: heroGifMask

                                                anchors.fill: parent
                                                visible: false
                                                layer.enabled: true
                                                layer.smooth: true

                                                Rectangle {
                                                    anchors.fill: parent
                                                    radius: 10
                                                    color: "#FFFFFF"
                                                }
                                            }

                                            Item {
                                                anchors.fill: parent
                                                clip: true
                                                layer.enabled: true
                                                layer.smooth: true
                                                layer.effect: MultiEffect {
                                                    maskEnabled: true
                                                    maskSource: heroGifMask
                                                    maskThresholdMin: 0.5
                                                    maskSpreadAtMin: 1.0
                                                }

                                                AnimatedImage {
                                                    id: heroAnimImg

                                                    anchors.fill: parent
                                                    source: heroGifRoot.gifUrl
                                                    fillMode: Image.PreserveAspectCrop
                                                    smooth: true
                                                    asynchronous: true
                                                    cache: false
                                                    playing: window.visible && !window.closing
                                                }
                                            }
                                        }
                                    }

                                    Rectangle {
                                        anchors.fill: parent
                                        radius: 10
                                        color: "transparent"
                                        border.width: 1
                                        border.color: Qt.alpha("#FFFFFF", 0.14)
                                    }

                                    // Current desktop badge on hero preview
                                    Rectangle {
                                        visible: (window.selectedItem?.norm ?? "") === window.currentWallpaperNorm && window.currentWallpaperNorm !== ""
                                        anchors.left: parent.left
                                        anchors.top: parent.top
                                        anchors.margins: 8
                                        width: heroActiveRow.implicitWidth + 12
                                        height: 22
                                        radius: 7
                                        color: wallpapers.settings.accentColor

                                        Row {
                                            id: heroActiveRow

                                            anchors.centerIn: parent
                                            spacing: 4

                                            Text {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: (window.selectedItem?.kind === "we")
                                                    ? wallpapers.theme.icons.live : wallpapers.theme.icons.check
                                                color: wallpapers.settings.textOnAccentColor
                                                font.family: (window.selectedItem?.kind === "we")
                                                    ? wallpapers.theme.iconFillFontFamily : wallpapers.theme.iconFontFamily
                                                font.pixelSize: 11 + wallpapers.theme.iconSizeAdjust
                                            }

                                            Text {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: (window.selectedItem?.kind === "we") ? qsTr("Live Now") : qsTr("Current")
                                                color: wallpapers.settings.textOnAccentColor
                                                font.family: wallpapers.settings.popupSmallFont.family
                                                font.pixelSize: 11
                                                font.weight: 750
                                                font.variableAxes: wallpapers.settings.popupSmallFont.variableAxes
                                            }
                                        }
                                    }

                                    // Subtle animated indicator when playing a GIF preview
                                    Rectangle {
                                        visible: !!(window.selectedItem?.previewIsGif)
                                        anchors.right: parent.right
                                        anchors.bottom: parent.bottom
                                        anchors.margins: 8
                                        width: gifTag.implicitWidth + 10
                                        height: 18
                                        radius: 5
                                        color: Qt.alpha("#000000", 0.62)

                                        Text {
                                            id: gifTag

                                            anchors.centerIn: parent
                                            text: "GIF"
                                            color: "#FFFFFF"
                                            font.family: wallpapers.settings.popupSmallFont.family
                                            font.pixelSize: 9
                                            font.weight: 750
                                        }
                                    }
                                }

                                // Title & metadata chips
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Text {
                                        Layout.fillWidth: true
                                        text: window.selectedItem?.title ?? ""
                                        textFormat: Text.PlainText
                                        wrapMode: Text.WrapAnywhere
                                        maximumLineCount: 2
                                        elide: Text.ElideRight
                                        color: wallpapers.settings.textColor
                                        font: wallpapers.settings.popupTitleFont
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 6

                                        Rectangle {
                                            visible: (window.selectedItem?.folder ?? "") !== ""
                                            Layout.preferredWidth: Math.min(160, folderChipRow.implicitWidth + 14)
                                            Layout.preferredHeight: 22
                                            radius: 6
                                            color: wallpapers.settings.cardColor
                                            border.width: 1
                                            border.color: wallpapers.settings.cardBorderColor

                                            Row {
                                                id: folderChipRow

                                                anchors.centerIn: parent
                                                spacing: 5

                                                Text {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: (window.selectedItem?.kind === "we")
                                                        ? wallpapers.theme.icons.live : wallpapers.theme.icons.folder
                                                    color: (window.selectedItem?.kind === "we")
                                                        ? wallpapers.settings.accentColor : wallpapers.settings.tertiaryTextColor
                                                    font.family: (window.selectedItem?.kind === "we")
                                                        ? wallpapers.theme.iconFillFontFamily : wallpapers.theme.iconFontFamily
                                                    font.pixelSize: 11 + wallpapers.theme.iconSizeAdjust
                                                }

                                                Text {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    width: Math.min(implicitWidth, 122)
                                                    elide: Text.ElideRight
                                                    text: window.selectedItem?.folder ?? ""
                                                    color: wallpapers.settings.secondaryTextColor
                                                    font.family: wallpapers.settings.popupSmallFont.family
                                                    font.pixelSize: 11
                                                }
                                            }
                                        }

                                        // Wallpaper Engine type chip (Scene / Video / Web)
                                        Rectangle {
                                            visible: (window.selectedItem?.kind ?? "") === "we"
                                            Layout.preferredWidth: typeChipRow.implicitWidth + 12
                                            Layout.preferredHeight: 22
                                            radius: 6
                                            color: Qt.alpha(wallpapers.settings.accentColor, 0.14)
                                            border.width: 1
                                            border.color: Qt.alpha(wallpapers.settings.accentColor, 0.30)

                                            Row {
                                                id: typeChipRow

                                                anchors.centerIn: parent
                                                spacing: 4

                                                Text {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: wallpapers.weTypeIcon(window.selectedItem?.weType ?? "")
                                                    color: wallpapers.settings.accentColor
                                                    font.family: wallpapers.theme.iconFontFamily
                                                    font.pixelSize: 11 + wallpapers.theme.iconSizeAdjust
                                                }

                                                Text {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: wallpapers.formatWeType(window.selectedItem?.weType ?? "")
                                                    color: wallpapers.settings.accentColor
                                                    font.family: wallpapers.settings.popupSmallFont.family
                                                    font.pixelSize: 11
                                                    font.weight: 650
                                                }
                                            }
                                        }

                                        Item { Layout.fillWidth: true }

                                        Text {
                                            text: window.filteredItems.length > 0
                                                ? `${window.selectedIndex + 1} / ${window.filteredItems.length}` : ""
                                            color: wallpapers.settings.tertiaryTextColor
                                            font: wallpapers.settings.popupSmallFont
                                        }
                                    }
                                }

                                // Primary Apply button
                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 36
                                    radius: 9
                                    color: applyHover.containsMouse
                                        ? Qt.lighter(wallpapers.settings.accentColor, 1.07)
                                        : wallpapers.settings.accentColor

                                    Behavior on color {
                                        ColorAnimation { duration: 120; easing.type: Easing.OutCubic }
                                    }

                                    Row {
                                        anchors.centerIn: parent
                                        spacing: 6

                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: (window.selectedItem?.kind === "we")
                                                ? wallpapers.theme.icons.live : wallpapers.theme.icons.check
                                            color: wallpapers.settings.textOnAccentColor
                                            font.family: (window.selectedItem?.kind === "we")
                                                ? wallpapers.theme.iconFillFontFamily : wallpapers.theme.iconFontFamily
                                            font.pixelSize: 14 + wallpapers.theme.iconSizeAdjust
                                        }

                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: (window.selectedItem?.kind === "we")
                                                ? qsTr("Apply Live Wallpaper") : qsTr("Apply Wallpaper")
                                            color: wallpapers.settings.textOnAccentColor
                                            font.family: wallpapers.settings.popupFont.family
                                            font.pixelSize: 13
                                            font.weight: 750
                                            font.variableAxes: wallpapers.settings.popupFont.variableAxes
                                        }
                                    }

                                    MouseArea {
                                        id: applyHover

                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: window.applyItem(window.selectedItem, -1)
                                    }
                                }

                                // Secondary actions: Favorite + Reveal folder
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8

                                    Rectangle {
                                        readonly property bool fav: !!window.selectedItem?.favorite

                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 32
                                        radius: 8
                                        color: fav ? Qt.alpha(wallpapers.settings.favoriteColor, favBtnHover.containsMouse ? 0.22 : 0.14)
                                            : favBtnHover.containsMouse ? wallpapers.settings.hoverColor : wallpapers.settings.cardColor
                                        border.width: 1
                                        border.color: fav ? Qt.alpha(wallpapers.settings.favoriteColor, 0.35) : wallpapers.settings.cardBorderColor

                                        Behavior on color {
                                            ColorAnimation { duration: 120; easing.type: Easing.OutCubic }
                                        }

                                        Row {
                                            anchors.centerIn: parent
                                            spacing: 5

                                            Text {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: wallpapers.theme.icons.star
                                                color: parent.parent.fav ? wallpapers.settings.favoriteColor : wallpapers.settings.secondaryTextColor
                                                font.family: parent.parent.fav ? wallpapers.theme.iconFillFontFamily : wallpapers.theme.iconFontFamily
                                                font.pixelSize: 13 + wallpapers.theme.iconSizeAdjust
                                            }

                                            Text {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: parent.parent.fav ? qsTr("Favorited") : qsTr("Favorite")
                                                color: parent.parent.fav ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                font: wallpapers.settings.popupSmallFont
                                            }
                                        }

                                        MouseArea {
                                            id: favBtnHover

                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (window.selectedItem)
                                                    wallpapers.toggleFavorite(window.selectedItem.id)
                                            }
                                        }
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 32
                                        radius: 8
                                        color: folderBtnHover.containsMouse ? wallpapers.settings.hoverColor : wallpapers.settings.cardColor
                                        border.width: 1
                                        border.color: wallpapers.settings.cardBorderColor

                                        Behavior on color {
                                            ColorAnimation { duration: 120; easing.type: Easing.OutCubic }
                                        }

                                        Row {
                                            anchors.centerIn: parent
                                            spacing: 5

                                            Text {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: wallpapers.theme.icons.folderOpen
                                                color: folderBtnHover.containsMouse
                                                    ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                font.family: wallpapers.theme.iconFontFamily
                                                font.pixelSize: 13 + wallpapers.theme.iconSizeAdjust
                                            }

                                            Text {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: qsTr("Open Folder")
                                                color: folderBtnHover.containsMouse
                                                    ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                font: wallpapers.settings.popupSmallFont
                                            }
                                        }

                                        MouseArea {
                                            id: folderBtnHover

                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (window.selectedItem)
                                                    wallpapers.openInExplorer(window.selectedItem.openDir)
                                            }
                                        }
                                    }
                                }

                                // Per-screen apply buttons (multi-monitor setups)
                                ColumnLayout {
                                    visible: window.screenCount > 1
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Text {
                                        text: qsTr("Apply to one screen")
                                        color: wallpapers.settings.tertiaryTextColor
                                        font.family: wallpapers.settings.popupSmallFont.family
                                        font.pixelSize: 11
                                        font.weight: 600
                                    }

                                    Flow {
                                        Layout.fillWidth: true
                                        spacing: 6

                                        Repeater {
                                            model: window.screenCount

                                            delegate: Rectangle {
                                                id: screenPill

                                                required property int index

                                                width: screenLbl.implicitWidth + 16
                                                height: 26
                                                radius: 7
                                                color: screenHover.containsMouse ? wallpapers.settings.hoverColor : wallpapers.settings.cardColor
                                                border.width: 1
                                                border.color: wallpapers.settings.cardBorderColor

                                                Text {
                                                    id: screenLbl

                                                    anchors.centerIn: parent
                                                    text: qsTr("Screen %1").arg(screenPill.index + 1)
                                                    color: screenHover.containsMouse
                                                        ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                    font.family: wallpapers.settings.popupSmallFont.family
                                                    font.pixelSize: 11
                                                }

                                                MouseArea {
                                                    id: screenHover

                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: window.applyItem(window.selectedItem, screenPill.index)
                                                }
                                            }
                                        }
                                    }
                                }

                                Item { Layout.fillHeight: true }

                                // Compact keyboard legend (cleanly wrapped into two balanced lines)
                                Column {
                                    Layout.fillWidth: true
                                    spacing: 2

                                    Text {
                                        width: parent.width
                                        text: qsTr("Arrows navigate · Enter apply · / search")
                                        color: wallpapers.settings.tertiaryTextColor
                                        font.family: wallpapers.settings.popupSmallFont.family
                                        font.pixelSize: 11
                                    }

                                    Text {
                                        width: parent.width
                                        text: qsTr("F favorite · R random · G compact · P preview")
                                        color: wallpapers.settings.tertiaryTextColor
                                        font.family: wallpapers.settings.popupSmallFont.family
                                        font.pixelSize: 11
                                    }
                                }
                            }
                        }
                    }
                }

                // ── Sources & Folders Manager Overlay Sheet ──
                Rectangle {
                    id: sourcesScrim

                    anchors.fill: parent
                    anchors.topMargin: 55
                    color: Qt.alpha("#000000", 0.45)
                    opacity: window.sourcesDrawerOpen ? 1 : 0
                    visible: opacity > 0

                    Behavior on opacity {
                        NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                    }

                    MouseArea {
                        anchors.fill: parent
                        onClicked: window.sourcesDrawerOpen = false
                    }

                    Rectangle {
                        id: sourcesCard

                        anchors.top: parent.top
                        anchors.right: parent.right
                        anchors.topMargin: 12
                        anchors.rightMargin: 12
                        width: Math.min(430, parent.width - 24)
                        height: Math.min(sourcesCol.implicitHeight + 28, parent.height - 24)
                        radius: 12
                        color: wallpapers.dark ? Qt.rgba(0.09, 0.10, 0.13, 0.96) : Qt.rgba(0.97, 0.97, 0.98, 0.97)
                        border.width: 1
                        border.color: wallpapers.settings.popupBorderColor

                        // Absorb clicks so tapping inside the sheet doesn't close it
                        MouseArea {
                            anchors.fill: parent
                        }

                        ColumnLayout {
                            id: sourcesCol

                            anchors.fill: parent
                            anchors.margins: 14
                            spacing: 12

                            // Header
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                Text {
                                    text: wallpapers.theme.icons.folderPlus
                                    color: wallpapers.settings.accentColor
                                    font.family: wallpapers.theme.iconFontFamily
                                    font.pixelSize: 16 + wallpapers.theme.iconSizeAdjust
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: qsTr("Folders & Sources")
                                    color: wallpapers.settings.textColor
                                    font: wallpapers.settings.popupTitleFont
                                }

                                // Primary "+ Add Folder" button
                                Rectangle {
                                    Layout.preferredWidth: addFolderBtnRow.implicitWidth + 18
                                    Layout.preferredHeight: 28
                                    radius: 8
                                    color: addFolderBtnHover.containsMouse
                                        ? Qt.lighter(wallpapers.settings.accentColor, 1.07)
                                        : wallpapers.settings.accentColor

                                    Row {
                                        id: addFolderBtnRow

                                        anchors.centerIn: parent
                                        spacing: 4

                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: wallpapers.theme.icons.add
                                            color: wallpapers.settings.textOnAccentColor
                                            font.family: wallpapers.theme.iconFontFamily
                                            font.pixelSize: 13 + wallpapers.theme.iconSizeAdjust
                                        }

                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: qsTr("Add Folder")
                                            color: wallpapers.settings.textOnAccentColor
                                            font.family: wallpapers.settings.popupSmallFont.family
                                            font.pixelSize: 12
                                            font.weight: 750
                                            font.variableAxes: wallpapers.settings.popupSmallFont.variableAxes
                                        }
                                    }

                                    MouseArea {
                                        id: addFolderBtnHover

                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: window.openAddFolderDialog()
                                    }
                                }

                                ToolIconButton {
                                    width: 26
                                    height: 26
                                    glyph: wallpapers.theme.icons.close
                                    tip: qsTr("Close")
                                    onTapped: window.sourcesDrawerOpen = false
                                }
                            }

                            // Wallpaper Folders list
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 6

                                RowLayout {
                                    Layout.fillWidth: true

                                    Text {
                                        text: qsTr("Wallpaper Folders")
                                        color: wallpapers.settings.tertiaryTextColor
                                        font.family: wallpapers.settings.popupSmallFont.family
                                        font.pixelSize: 11
                                        font.weight: 700
                                    }

                                    Item { Layout.fillWidth: true }

                                    Text {
                                        visible: wallpapers.removedFolders.length > 0
                                        text: qsTr("Restore defaults")
                                        color: restoreHover.containsMouse ? wallpapers.settings.textColor : wallpapers.settings.accentColor
                                        font.family: wallpapers.settings.popupSmallFont.family
                                        font.pixelSize: 11
                                        font.weight: 650

                                        MouseArea {
                                            id: restoreHover

                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: wallpapers.restoreDefaultFolders()
                                        }
                                    }
                                }

                                Flickable {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: Math.min(200, Math.max(46, folderListCol.implicitHeight))
                                    contentWidth: width
                                    contentHeight: folderListCol.implicitHeight
                                    clip: true
                                    boundsBehavior: Flickable.StopAtBounds

                                    Column {
                                        id: folderListCol

                                        width: parent.width
                                        spacing: 6

                                        Repeater {
                                            model: wallpapers.folderMetaList

                                            delegate: Rectangle {
                                                id: folderRowCard

                                                required property var modelData
                                                readonly property int imgCount: window.folderImageCounts[modelData.id] || 0

                                                width: folderListCol.width
                                                height: 44
                                                radius: 9
                                                color: wallpapers.settings.cardColor
                                                border.width: 1
                                                border.color: wallpapers.settings.cardBorderColor

                                                RowLayout {
                                                    anchors.fill: parent
                                                    anchors.leftMargin: 10
                                                    anchors.rightMargin: 8
                                                    spacing: 8

                                                    Text {
                                                        text: wallpapers.theme.icons.folder
                                                        color: wallpapers.settings.accentColor
                                                        font.family: wallpapers.theme.iconFontFamily
                                                        font.pixelSize: 15 + wallpapers.theme.iconSizeAdjust
                                                    }

                                                    ColumnLayout {
                                                        Layout.fillWidth: true
                                                        spacing: 1

                                                        RowLayout {
                                                            Layout.fillWidth: true
                                                            spacing: 6

                                                            Text {
                                                                text: folderRowCard.modelData.label
                                                                color: wallpapers.settings.textColor
                                                                font.family: wallpapers.settings.popupSmallFont.family
                                                                font.pixelSize: 12
                                                                font.weight: 700
                                                                font.variableAxes: wallpapers.settings.popupSmallFont.variableAxes
                                                            }

                                                            Text {
                                                                text: qsTr("· %1").arg(folderRowCard.imgCount)
                                                                color: wallpapers.settings.tertiaryTextColor
                                                                font.family: wallpapers.settings.popupSmallFont.family
                                                                font.pixelSize: 11
                                                            }
                                                        }

                                                        Text {
                                                            Layout.fillWidth: true
                                                            text: folderRowCard.modelData.path
                                                            elide: Text.ElideMiddle
                                                            color: wallpapers.settings.tertiaryTextColor
                                                            font.family: wallpapers.settings.popupSmallFont.family
                                                            font.pixelSize: 10
                                                        }
                                                    }

                                                    ToolIconButton {
                                                        width: 26
                                                        height: 26
                                                        glyph: wallpapers.theme.icons.folderOpen
                                                        tip: qsTr("Open in Explorer")
                                                        onTapped: wallpapers.openInExplorer(folderRowCard.modelData.path)
                                                    }

                                                    ToolIconButton {
                                                        width: 26
                                                        height: 26
                                                        glyph: wallpapers.theme.icons.trash
                                                        tip: qsTr("Remove folder")
                                                        onTapped: {
                                                            if (window.activeFilter === folderRowCard.modelData.id)
                                                                window.activeFilter = "__all__"
                                                            wallpapers.removeFolder(folderRowCard.modelData.path)
                                                        }
                                                    }
                                                }
                                            }
                                        }

                                        Text {
                                            visible: wallpapers.folderMetaList.length === 0
                                            width: parent.width
                                            height: 40
                                            verticalAlignment: Text.AlignVCenter
                                            horizontalAlignment: Text.AlignHCenter
                                            text: qsTr("No image folders added yet")
                                            color: wallpapers.settings.tertiaryTextColor
                                            font: wallpapers.settings.popupSmallFont
                                        }
                                    }
                                }
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                implicitHeight: 1
                                color: wallpapers.settings.dividerColor
                            }

                            // Wallpaper Engine Integration card
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Text {
                                        text: qsTr("Wallpaper Engine")
                                        color: wallpapers.settings.tertiaryTextColor
                                        font.family: wallpapers.settings.popupSmallFont.family
                                        font.pixelSize: 11
                                        font.weight: 700
                                    }

                                    Item { Layout.fillWidth: true }

                                    Rectangle {
                                        width: 7
                                        height: 7
                                        radius: 3.5
                                        color: wallpapers.weActive ? wallpapers.theme.colors.success
                                            : wallpapers.weInstalled ? wallpapers.settings.accentColor
                                            : wallpapers.settings.tertiaryTextColor
                                    }

                                    Text {
                                        text: wallpapers.weActive ? qsTr("Live on Desktop")
                                            : wallpapers.weRunning ? qsTr("Running")
                                            : wallpapers.weInstalled ? qsTr("Installed")
                                            : qsTr("Not Detected")
                                        color: wallpapers.weActive ? wallpapers.theme.colors.success : wallpapers.settings.secondaryTextColor
                                        font.family: wallpapers.settings.popupSmallFont.family
                                        font.pixelSize: 11
                                        font.weight: 650
                                    }
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: weInfoCol.implicitHeight + 18
                                    radius: 9
                                    color: wallpapers.settings.cardColor
                                    border.width: 1
                                    border.color: wallpapers.settings.cardBorderColor

                                    ColumnLayout {
                                        id: weInfoCol

                                        anchors.fill: parent
                                        anchors.margins: 10
                                        spacing: 8

                                        Text {
                                            Layout.fillWidth: true
                                            wrapMode: Text.WordWrap
                                            text: wallpapers.weInstalled
                                                ? qsTr("Detected %1 Workshop/User and %2 built-in wallpapers. Applying updates Wallpaper Engine and syncs Matugen colors automatically.")
                                                    .arg(wallpapers.weWorkshopCount).arg(wallpapers.weDefaultCount)
                                                : qsTr("Install Wallpaper Engine via Steam to detect live wallpapers automatically.")
                                            color: wallpapers.settings.secondaryTextColor
                                            font.family: wallpapers.settings.popupSmallFont.family
                                            font.pixelSize: 11
                                        }

                                        RowLayout {
                                            visible: wallpapers.weInstalled
                                            Layout.fillWidth: true
                                            spacing: 8

                                            // Include built-in defaults toggle pill
                                            Rectangle {
                                                visible: wallpapers.weDefaultCount > 0
                                                Layout.preferredWidth: toggleDefRow.implicitWidth + 14
                                                Layout.preferredHeight: 28
                                                radius: 7
                                                color: wallpapers.includeWeDefaults
                                                    ? Qt.alpha(wallpapers.settings.accentColor, 0.20)
                                                    : toggleDefHover.containsMouse ? wallpapers.settings.hoverColor : "transparent"
                                                border.width: 1
                                                border.color: wallpapers.includeWeDefaults
                                                    ? Qt.alpha(wallpapers.settings.accentColor, 0.45) : wallpapers.settings.cardBorderColor

                                                Row {
                                                    id: toggleDefRow

                                                    anchors.centerIn: parent
                                                    spacing: 5

                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: wallpapers.theme.icons.check
                                                        visible: wallpapers.includeWeDefaults
                                                        color: wallpapers.settings.accentColor
                                                        font.family: wallpapers.theme.iconFontFamily
                                                        font.pixelSize: 12 + wallpapers.theme.iconSizeAdjust
                                                    }

                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: qsTr("Show %1 built-in").arg(wallpapers.weDefaultCount)
                                                        color: wallpapers.includeWeDefaults
                                                            ? wallpapers.settings.accentColor : wallpapers.settings.secondaryTextColor
                                                        font.family: wallpapers.settings.popupSmallFont.family
                                                        font.pixelSize: 11
                                                        font.weight: 650
                                                    }
                                                }

                                                MouseArea {
                                                    id: toggleDefHover

                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: wallpapers.setIncludeWeDefaults(!wallpapers.includeWeDefaults)
                                                }
                                            }

                                            Item { Layout.fillWidth: true }

                                            // Stop live wallpaper (returns to static desktop wallpaper + re-syncs Matugen)
                                            Rectangle {
                                                visible: wallpapers.weActive
                                                Layout.preferredWidth: stopWeRow.implicitWidth + 14
                                                Layout.preferredHeight: 28
                                                radius: 7
                                                color: stopWeHover.containsMouse
                                                    ? Qt.alpha(wallpapers.theme.colors.critical, 0.22)
                                                    : Qt.alpha(wallpapers.theme.colors.critical, 0.12)
                                                border.width: 1
                                                border.color: Qt.alpha(wallpapers.theme.colors.critical, 0.35)

                                                Row {
                                                    id: stopWeRow

                                                    anchors.centerIn: parent
                                                    spacing: 5

                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: wallpapers.theme.icons.stop
                                                        color: wallpapers.theme.colors.critical
                                                        font.family: wallpapers.theme.iconFontFamily
                                                        font.pixelSize: 12 + wallpapers.theme.iconSizeAdjust
                                                    }

                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: qsTr("Stop Live")
                                                        color: wallpapers.theme.colors.critical
                                                        font.family: wallpapers.settings.popupSmallFont.family
                                                        font.pixelSize: 11
                                                        font.weight: 700
                                                    }
                                                }

                                                MouseArea {
                                                    id: stopWeHover

                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: wallpapers.closeWeWallpaper(-1, true)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        // Context menu for wallpaper tiles
        Component {
            id: menuComponent

            Window {
                id: menuHost

                required property var item
                required property int screens
                required property point position
                required property rect area
                property bool done: false

                flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.NoDropShadowWindowHint
                color: "transparent"
                width: menu.width
                height: menu.implicitHeight
                x: Math.round(Math.max(area.x, Math.min(position.x, area.x + area.width - width)))
                y: Math.round(Math.max(area.y, Math.min(position.y, area.y + area.height - height)))

                Component.onCompleted: {
                    if (screens > 1) {
                        menu.addItem(separatorComponent.createObject(menu.contentItem))
                        for (let index = 0; index < screens; index++)
                            menu.addItem(screenItemComponent.createObject(menu.contentItem, { index: index }))
                    }
                    (menu.contentItem as ListView)?.forceLayout()
                    show()
                    requestActivate()
                    menu.open()
                }
                onActiveChanged: {
                    if (!active)
                        close()
                }
                onVisibleChanged: {
                    if (visible)
                        return
                    if (window.menu === menuHost)
                        window.menu = null
                    if (!done && !window.active && !window.pickingFolder)
                        window.dismiss()
                    destroy()
                }

                Component {
                    id: separatorComponent

                    MenuSeparator {}
                }

                Component {
                    id: screenItemComponent

                    MenuItem {
                        required property int index

                        text: qsTr("Set on screen %1").arg(index + 1)
                        onTriggered: window.applyItem(menuHost.item, index)
                    }
                }

                Menu {
                    id: menu

                    font: wallpapers.settings.menuFont
                    palette.active.text: wallpapers.settings.menuTextColor
                    palette.inactive.text: wallpapers.settings.menuTextColor
                    topInset: 0
                    leftInset: 0
                    rightInset: 0
                    bottomInset: 0
                    popupType: Popup.Item
                    enter: Transition {
                        NumberAnimation { property: "opacity"; from: 0; to: 1; duration: wallpapers.settings.menuOpenDuration; easing.type: Easing.OutCubic }
                    }
                    onClosed: {
                        if (menuHost.active) {
                            menuHost.done = true
                            window.requestActivate()
                        }
                        menuHost.close()
                    }

                    background: Rectangle {
                        implicitWidth: wallpapers.settings.menuWidth
                        radius: wallpapers.settings.menuRadius
                        color: wallpapers.settings.menuColor
                        border.color: wallpapers.settings.menuBorderColor
                    }

                    MenuItem {
                        text: menuHost.item?.kind === "we" ? qsTr("Apply live wallpaper") : qsTr("Set on all screens")
                        onTriggered: window.applyItem(menuHost.item, -1)
                    }

                    MenuItem {
                        text: wallpapers.isFavorite(menuHost.item?.id ?? "") ? qsTr("Remove from favorites") : qsTr("Add to favorites")
                        onTriggered: {
                            if (menuHost.item)
                                wallpapers.toggleFavorite(menuHost.item.id)
                        }
                    }

                    MenuItem {
                        text: qsTr("Open folder")
                        onTriggered: {
                            if (menuHost.item)
                                wallpapers.openInExplorer(menuHost.item.openDir)
                        }
                    }
                }
            }
        }

        // Context menu for right-clicking a folder filter pill
        Component {
            id: folderMenuComponent

            Window {
                id: fMenuHost

                required property string folderPath
                required property string folderId
                required property point position
                required property rect area
                property bool done: false

                flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.NoDropShadowWindowHint
                color: "transparent"
                width: fMenu.width
                height: fMenu.implicitHeight
                x: Math.round(Math.max(area.x, Math.min(position.x, area.x + area.width - width)))
                y: Math.round(Math.max(area.y, Math.min(position.y, area.y + area.height - height)))

                Component.onCompleted: {
                    (fMenu.contentItem as ListView)?.forceLayout()
                    show()
                    requestActivate()
                    fMenu.open()
                }
                onActiveChanged: {
                    if (!active)
                        close()
                }
                onVisibleChanged: {
                    if (visible)
                        return
                    if (window.menu === fMenuHost)
                        window.menu = null
                    if (!done && !window.active && !window.pickingFolder)
                        window.dismiss()
                    destroy()
                }

                Menu {
                    id: fMenu

                    font: wallpapers.settings.menuFont
                    palette.active.text: wallpapers.settings.menuTextColor
                    palette.inactive.text: wallpapers.settings.menuTextColor
                    topInset: 0
                    leftInset: 0
                    rightInset: 0
                    bottomInset: 0
                    popupType: Popup.Item
                    enter: Transition {
                        NumberAnimation { property: "opacity"; from: 0; to: 1; duration: wallpapers.settings.menuOpenDuration; easing.type: Easing.OutCubic }
                    }
                    onClosed: {
                        if (fMenuHost.active) {
                            fMenuHost.done = true
                            window.requestActivate()
                        }
                        fMenuHost.close()
                    }

                    background: Rectangle {
                        implicitWidth: 190
                        radius: wallpapers.settings.menuRadius
                        color: wallpapers.settings.menuColor
                        border.color: wallpapers.settings.menuBorderColor
                    }

                    MenuItem {
                        text: qsTr("Open folder")
                        onTriggered: wallpapers.openInExplorer(fMenuHost.folderPath)
                    }

                    MenuItem {
                        text: qsTr("Remove folder")
                        onTriggered: {
                            if (window.activeFilter === fMenuHost.folderId)
                                window.activeFilter = "__all__"
                            wallpapers.removeFolder(fMenuHost.folderPath)
                        }
                    }
                }
            }
        }
    }
}
