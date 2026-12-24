pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs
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

        // Default local folders searched for static wallpapers; users can add/remove folders in the UI
        property list<string> folders: ["C:\\MyFiles\\Images\\Wallpaper\\A", "C:\\MyFiles\\Images\\Wallpaper\\B"]
        // Default transition before a static wallpaper is set ("sweep", "zoom", "hyperspeed", or "")
        property string transition: "sweep"
        property int transitionDuration: 800
        // Commands run silently after a static wallpaper is set ({image} becomes the image path)
        property list<string> runAfter: ["wscript //B \"%YASB_CONFIG_HOME%\\themes\\matugen.vbs\" \"%YASB_CONFIG_HOME%\\themes\\matugen.ps1\" \"{image}\""]
        // Global toggle hotkey
        property string hotkey: "ctrl+alt+w"
        property string hotkeyScreen: "active"
        // Default hover delay (ms) on the right screen edge before opening the Wallpapers window
        property int hoverDelayMs: 1000
        // Optional fallback Wallhaven API key (personal keys are stored locally in DataFolder/wallhaven.json, never in git)
        property string wallhavenApiKey: ""

        property int pickerWidth: 1460
        property int pickerHeight: 920
        property int cornerRadius: 8
        property int animationDuration: 180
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

        property color placeholderColor: Qt.alpha("#808080", 0.20)
        // Rich Matter frosted-glass surface over DWM backdrop blur
        property color popupColor: theme.dark ? Qt.rgba(0.035, 0.04, 0.06, 0.78) : Qt.rgba(0.95, 0.96, 0.98, 0.86)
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
        property font popupMicroFont
        popupMicroFont.family: theme.popup.font.family
        popupMicroFont.pixelSize: 11
        popupMicroFont.weight: 600
        popupMicroFont.variableAxes: theme.popup.font.variableAxes
        property font popupTitleFont
        popupTitleFont.family: theme.popup.font.family
        popupTitleFont.pixelSize: 16
        popupTitleFont.weight: 750
        popupTitleFont.variableAxes: theme.popup.font.variableAxes
        property int menuWidth: 210
        property color menuColor: Qt.alpha(theme.menu.background, 0.94)
        property color menuBorderColor: theme.menu.border
        property color menuTextColor: theme.colors.text
        property real menuRadius: theme.menu.radius
        property font menuFont: theme.menu.font
    }

    required property BarBase bar
    readonly property Theme theme: bar.theme
    readonly property Settings settings: Settings {
        theme: wallpapers.theme
    }

    readonly property bool dark: theme.dark

    // Held so GC never destroys the open window or edge trigger (reused on reopen for instant exact scroll & zero thumbnail flicker)
    property Gallery opened: null
    readonly property bool galleryVisible: opened !== null && opened.visible && !opened.closing
    property EdgeTrigger edgeTrigger: null

    // Persisted local state (favorites across all sources, folders, hidden, styles, Wallhaven settings)
    property var favoriteMap: ({})
    property var favoriteWhMap: ({})
    property var favoriteCanonMap: ({})
    property var addedFolders: []
    property var removedFolders: []
    property bool includeWeDefaults: false
    property bool closePreviewOnApply: true
    property string sortMode: "default"
    property var localMtimeMap: ({})
    property int localMtimeRev: 0
    property string activeTransition: settings.transition
    property int activeTransitionDuration: settings.transitionDuration
    property int hoverDelayMs: settings.hoverDelayMs
    property int popupWidthPref: settings.pickerWidth
    property var hiddenItems: []
    property var hiddenMap: ({})

    // Wallhaven user settings (stored locally in DataFolder/wallhaven.json, outside git)
    property string whApiKey: settings.wallhavenApiKey
    property string whSaveFolder: ""
    property string whSorting: "favorites"
    property string whOrder: "desc"
    property string whTopRange: "1M"
    property string whCategories: "110"
    property string whPurity: "100"
    property string whAtleast: "3840x2160"
    property bool whExactRes: false
    property string whRatios: "landscape"
    property string whColor: ""
    property bool whAiFilter: false
    property string whQuery: ""
    property string whSeed: ""
    property var whItems: []
    property int whPage: 0
    property int whLastPage: 1
    property int whTotal: 0
    property bool whLoading: false
    property string whError: ""
    property int whRequestId: 0
    property string whLoadedSig: ""
    property var whDetailCache: ({})
    property int whDetailRev: 0
    property bool whDownloading: false
    property string whDownloadingId: ""
    property string whDownloadMode: ""
    property string whStatusToast: ""
    property int savedRev: 0
    // Batch queue state for multi-select actions (Wallhaven Save & Steam Workshop Subscribe/Unsubscribe)
    property var whBatchSaveQueue: []
    property int whBatchSaveTotal: 0
    property int whBatchSaveDone: 0
    property var weWsBatchQueue: []
    property string weWsBatchAction: ""
    property int weWsBatchTotal: 0
    property int weWsBatchDone: 0
    property var weWsMetaCache: ({})

    // Wallpaper Engine live state & discovered catalog
    property bool weInstalled: false
    property bool weRunning: false
    property bool weActive: false
    property bool weSteamRunning: false
    property bool wePaused: false
    property bool weMuted: false
    property string weDir: ""
    property string weExePath: ""
    property string weSteamBridgePath: ""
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
    property string weSeenActivePath: ""
    property bool weBootSettled: false
    property int weBootScanRetries: 0
    // Last wallpaper applied through this widget: "static" (intentWallpaperPath
    // is the image) or "we" (a project.json). Persisted because WE autostarts
    // at boot and re-grabs the desktop with its config-selected wallpaper,
    // silently replacing a static choice it knows nothing about.
    property string intentKind: ""
    property string intentWallpaperPath: ""
    property var weControlQueue: []
    property var pendingWeApply: null
    property int stateRev: 0

    // Wallpaper Engine Steam Workshop (Discover) state
    property string weSubTab: "installed" // "installed" | "workshop"
    property string weWsSort: "trend"
    property int weWsTrendDays: 7
    property string weWsQuery: ""
    property string weWsTypeMask: "1111" // 4-bit mask: Scene, Video, Web, Application
    property string weWsResolution: ""
    property var weWsGenresOff: []
    property string weWsAgeMask: "100" // 3-bit mask: Everyone, Questionable, Mature (like Wallhaven purity)
    property bool weWsApprovedOnly: false
    property bool weWsAudioOnly: false
    property bool weWsCustomizableOnly: false
    property var weWsItems: []
    property int weWsPage: 0
    property bool weWsHasMore: false
    property int weWsTotal: 0
    property bool weWsLoading: false
    property string weWsError: ""
    property int weWsReqId: 0
    property string weWsLoadedSig: ""
    property var weWsStateMap: ({})
    property int weWsStateRev: 0
    property var weWsPollingIds: []
    property string weWsAutoApplyId: ""
    property bool weClosePreviewAfterApply: false
    // Steam Workshop "Browse all by author (N)" state & cache
    property string weWsAuthorId: ""
    property string weWsAuthorName: ""
    property var weAuthorCache: ({})
    property int weAuthorRev: 0
    property var weAuthorPending: null
    // Favorite Wallpaper Engine Authors (persisted to DataFolder/favorite_authors.json)
    property var favoriteAuthors: []
    property var favoriteAuthorMap: ({})
    property int favoriteAuthorRev: 0
    // Favorite Wallhaven Uploaders (persisted to DataFolder/favorite_uploaders.json)
    property var favoriteUploaders: []
    property var favoriteUploaderMap: ({})
    property int favoriteUploaderRev: 0

    // Wallpaper Engine Per-Wallpaper Live Properties state
    property string wePropsProjectPath: ""
    property bool wePropsLoading: false
    property var wePropsCustom: []
    property var wePropsBuiltin: []
    property var wePropsValues: ({})
    property int wePropsRev: 0
    property var wePendingPropsPatch: ({})
    property var wePropsOverrides: ({})
    property string wePropsLoadedFor: ""
    property string wePropsPendingPath: ""

    // Wallpaper Engine Global Settings (config.json -> general.user)
    property var weGlobalSettings: ({
        fps: 60,
        playbackmaximized: "pause",
        playbackfullscreen: "pause",
        playbackfocus: "run",
        playbackonbattery: "pause",
        playbackaudio: "run",
        msaa: "none",
        postprocessing: "enabled",
        resolution: "full",
        reflection: true,
        videoaudiooutput: true,
        autostart: true
    })
    property bool weSavingGlobal: false

    // Remember last active tab, filters, scroll position & selection across openings
    property string lastTab: "we"
    readonly property var allMainTabIds: ["we", "wallhaven", "gallery", "booru", "pawchive", "favorites"]
    property var hiddenTabs: []

    function isTabHidden(tabId: string): bool {
        return (hiddenTabs || []).indexOf(tabId) >= 0
    }

    function firstVisibleTab(): string {
        for (let i = 0; i < allMainTabIds.length; i++) {
            if (!isTabHidden(allMainTabIds[i]))
                return allMainTabIds[i]
        }
        return "we"
    }

    function setTabVisible(tabId: string, show: bool) {
        const cur = Array.isArray(hiddenTabs) ? hiddenTabs.slice() : []
        const idx = cur.indexOf(tabId)
        if (show) {
            if (idx < 0)
                return
            cur.splice(idx, 1)
        } else {
            if (idx >= 0)
                return
            let visCount = 0
            for (let i = 0; i < allMainTabIds.length; i++) {
                if (cur.indexOf(allMainTabIds[i]) < 0)
                    visCount++
            }
            if (visCount <= 1) {
                showToast(qsTr("Keep at least one tab visible"))
                return
            }
            cur.push(tabId)
        }
        hiddenTabs = cur
        const fallback = firstVisibleTab()
        if (isTabHidden(lastTab))
            lastTab = fallback
        if (opened) {
            if (isTabHidden(opened.prevBrowseTab))
                opened.prevBrowseTab = fallback
            if (isTabHidden(opened.activeTab))
                opened.activeTab = fallback
        }
        saveWallhavenConfig()
    }

    function showAllTabs() {
        if (!hiddenTabs || hiddenTabs.length === 0)
            return
        hiddenTabs = []
        saveWallhavenConfig()
    }
    property string lastGalleryFilter: "__all__"
    property string lastWeTypeFilter: "1111"
    property string lastFavSourceFilter: "all"
    property var tabScrollY: ({})
    property var tabSelectedId: ({})

    signal resetTabScrollRequested(string tabKey)
    signal whQueryLoaded(string sig)
    signal weWsQueryLoaded(string sig)

    function tabStateKey(tab: string, weSub: string, whHidden: bool, galFilter: string): string {
        if (tab === "we")
            return "we:" + (weSub || "installed")
        if (tab === "wallhaven")
            return whHidden ? "wallhaven:hidden" : "wallhaven"
        if (tab === "gallery")
            return galFilter === "__hidden__" ? "gallery:hidden" : "gallery"
        return String(tab || "we")
    }

    function whQuerySig(): string {
        return [
            whSorting, whOrder, whSorting === "toplist" ? whTopRange : "",
            whCategories, whPurity, whAtleast, whExactRes ? "1" : "0",
            whRatios, whColor, whAiFilter ? "1" : "0", whQuery.trim()
        ].join("|")
    }

    function weWsQuerySig(): string {
        return [
            weWsAuthorId, weWsSort, weWsAuthorId === "" && weWsSort === "trend" ? weWsTrendDays : 0,
            weWsAuthorId === "" ? weWsQuery.trim() : "",
            weWsTypeMask, weWsResolution,
            (weWsGenresOff || []).slice().sort().join(","),
            weWsAgeMask,
            weWsApprovedOnly ? "1" : "0", weWsAudioOnly ? "1" : "0", weWsCustomizableOnly ? "1" : "0"
        ].join("|")
    }

    readonly property DataFolder dataStore: DataFolder {}
    readonly property string favoritesPath: dataStore.file("favorites.json")
    readonly property string favoriteAuthorsPath: dataStore.file("favorite_authors.json")
    readonly property string favoriteUploadersPath: dataStore.file("favorite_uploaders.json")
    readonly property string foldersPath: dataStore.file("folders.json")
    readonly property string wallhavenCfgPath: dataStore.file("wallhaven.json")
    readonly property string hiddenPath: dataStore.file("hidden.json")
    readonly property string wePlaybackStatePath: dataStore.file("we_playback_state.json")
    readonly property string lastIntentFilePath: dataStore.file("last_wallpaper_intent.json")
    readonly property string whCacheDir: dataStore.file("wallhaven_cache")
    readonly property string wePropsOverridesPath: dataStore.file("we_props_overrides.json")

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

    readonly property string effectiveSaveFolder: {
        if (whSaveFolder !== "")
            return cleanDirPath(whSaveFolder)
        if (effectiveFolders.length > 0)
            return effectiveFolders[0]
        return dataStore.file("saved")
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

    // Official Wallhaven 29-color filter palette
    readonly property var whColorPalette: [
        "660000", "990000", "cc0000", "cc3333", "ea4c88", "993399", "663399", "333399",
        "0066cc", "0099cc", "66cccc", "77cc33", "669900", "336600", "666600", "999900",
        "cccc33", "ffff00", "ffcc33", "ff9900", "ff6600", "cc6633", "996633", "663300",
        "000000", "999999", "cccccc", "ffffff", "424153"
    ]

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

    function formatNumber(n: real): string {
        const num = Math.round(Number(n) || 0)
        return String(num).replace(/\B(?=(\d{3})+(?!\d))/g, ",")
    }

    function formatBytes(bytes: real): string {
        const b = Number(bytes) || 0
        if (b <= 0)
            return ""
        if (b >= 1024 * 1024)
            return (b / (1024 * 1024)).toFixed(1) + " MB"
        return Math.round(b / 1024) + " KB"
    }

    function formatFileType(mime: string): string {
        const m = (mime || "").toLowerCase()
        if (m.includes("png"))
            return "PNG"
        if (m.includes("webp"))
            return "WEBP"
        if (m.includes("gif"))
            return "GIF"
        return "JPEG"
    }

    function extForFileType(mime: string, url: string): string {
        const m = (mime || "").toLowerCase()
        if (m.includes("png") || (url || "").toLowerCase().endsWith(".png"))
            return "png"
        if (m.includes("webp") || (url || "").toLowerCase().endsWith(".webp"))
            return "webp"
        return "jpg"
    }

    function capWord(s: string): string {
        if (!s)
            return ""
        return s.charAt(0).toUpperCase() + s.slice(1)
    }

    function whFileName(item: var): string {
        const id = item?.whId || item?.id || "wall"
        const ext = extForFileType(item?.fileType || "", item?.fullUrl || "")
        return `wallhaven-${id}.${ext}`
    }

    function whSavedPath(item: var): string {
        if (!item)
            return ""
        return effectiveSaveFolder + "\\" + whFileName(item)
    }

    function whCachedPath(item: var): string {
        if (!item)
            return ""
        return whCacheDir + "\\" + whFileName(item)
    }

    readonly property var whSavedPathSet: {
        void savedRev
        const set = {}
        const imgs = library.images || []
        for (let i = 0; i < imgs.length; i++) {
            const p = imgs[i]
            if (p) set[normalizePath(p)] = true
        }
        return set
    }
    readonly property bool whSaveFolderInLibrary: {
        const sf = normalizePath(effectiveSaveFolder)
        if (sf === "") return false
        for (let i = 0; i < folderMetaList.length; i++) {
            const norm = folderMetaList[i].norm
            if (sf === norm || sf.startsWith(norm + "\\"))
                return true
        }
        return false
    }
    property var _whSavedDiskCache: ({})
    property string _whSavedDiskCacheKey: ""

    function isWhSaved(item: var): bool {
        void savedRev
        if (!item || item.kind !== "wallhaven")
            return false
        const p = whSavedPath(item)
        if (p === "")
            return false
        const norm = normalizePath(p)
        if (whSavedPathSet[norm])
            return true
        if (whSaveFolderInLibrary)
            return false
        const key = `${savedRev}|${effectiveSaveFolder}`
        if (_whSavedDiskCacheKey !== key) {
            _whSavedDiskCacheKey = key
            _whSavedDiskCache = ({})
        }
        if (_whSavedDiskCache[norm] === undefined)
            _whSavedDiskCache[norm] = FileStore.exists(p)
        return !!_whSavedDiskCache[norm]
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

    function showToast(msg: string) {
        whStatusToast = msg
        toastClearTimer.restart()
    }

    // ── Persistence: Favorites, Folders, Hidden, Wallhaven Config ──

    function canonicalFavKeyFromId(rawId: string): string {
        const s = String(rawId || "").trim()
        if (s === "")
            return ""
        const low = s.toLowerCase()
        if (low.startsWith("wh:") || low.startsWith("wews:"))
            return low
        const mWh = s.match(/(?:^|[\\\/])wallhaven-([a-z0-9]{6})\.[a-z0-9]+$/i)
        if (mWh)
            return "wh:" + mWh[1].toLowerCase()
        const mWs = s.match(/[\\\/]431960[\\\/](\d{6,})[\\\/]project\.json$/i)
        if (mWs)
            return "wews:" + mWs[1]
        return normalizePath(s)
    }

    function canonicalFavKeyForItem(item: var): string {
        if (!item)
            return ""
        if (item.kind === "we_workshop" && (item.wsId || "") !== "")
            return "wews:" + String(item.wsId).trim().toLowerCase()
        if (item.kind === "we" && (item.workshopId || "") !== "")
            return "wews:" + String(item.workshopId).trim().toLowerCase()
        if (item.kind === "wallhaven" && (item.whId || "") !== "")
            return "wh:" + String(item.whId).trim().toLowerCase()
        return canonicalFavKeyFromId(item.id || item.path || "")
    }

    function buildFavoriteCanonMap(map: var): var {
        const canon = {}
        for (const k in map) {
            if (!map[k])
                continue
            canon[k] = true
            const c = canonicalFavKeyFromId(k)
            if (c !== "")
                canon[c] = true
        }
        return canon
    }

    function buildFavSnapshot(item: var, key: string): var {
        if (!item)
            return null
        if (item.kind === "wallhaven") {
            return {
                kind: "wallhaven",
                id: item.id,
                whId: item.whId || "",
                norm: key,
                title: item.title || item.resolution || item.whId || "",
                resolution: item.resolution || "",
                rawResolution: item.rawResolution || "",
                path: item.path || item.fullUrl || "",
                fullUrl: item.fullUrl || item.path || "",
                thumbUrl: item.thumbUrl || "",
                url: item.url || "",
                category: item.category || "General",
                purity: item.purity || "sfw",
                fileType: item.fileType || "image/jpeg",
                fileSize: item.fileSize || 0,
                favorites: item.favorites || 0,
                views: item.views || 0,
                createdAt: item.createdAt || "",
                colors: toJsArray(item.colors),
                previewIsGif: false
            }
        }
        if (item.kind === "we_workshop") {
            return {
                kind: "we_workshop",
                id: item.id,
                wsId: item.wsId || "",
                norm: key,
                title: item.title || "Workshop Wallpaper",
                description: item.description || "",
                resolution: item.resolution || "",
                path: item.fullUrl || item.previewUrl || "",
                fullUrl: item.fullUrl || item.previewUrl || "",
                thumbUrl: item.thumbUrl || item.previewUrl || "",
                url: item.url || ("https://steamcommunity.com/sharedfiles/filedetails/?id=" + (item.wsId || "")),
                weType: item.weType || "scene",
                rating: item.rating || "Everyone",
                fileSize: item.fileSize || 0,
                subscriptions: item.subscriptions || 0,
                favorites: item.favorites || 0,
                votesUp: item.votesUp || 0,
                votesDown: item.votesDown || 0,
                score: item.score || 0,
                authorSteamId: item.authorSteamId || "",
                authorName: item.authorName || "",
                tags: toJsArray(item.tags),
                folder: "Wallpaper Engine Workshop",
                previewIsGif: false
            }
        }
        return null
    }

    function isFavorite(id: string): bool {
        if (!id)
            return false
        const raw = String(id).toLowerCase()
        if (favoriteMap[raw] || favoriteCanonMap[raw])
            return true
        const norm = normalizePath(id)
        if (favoriteMap[norm] || favoriteCanonMap[norm])
            return true
        const canon = canonicalFavKeyFromId(id)
        return canon !== "" && !!favoriteCanonMap[canon]
    }

    function isFavoriteItem(item: var): bool {
        if (!item)
            return false
        if (item.id && isFavorite(item.id))
            return true
        const canon = canonicalFavKeyForItem(item)
        return canon !== "" && !!favoriteCanonMap[canon]
    }

    function loadFavorites() {
        try {
            const raw = FileStore.read(favoritesPath)
            if (!raw)
                return
            const parsed = JSON.parse(raw)
            const map = {}
            const whMap = {}
            const canonOwner = {}
            let hadDupes = false

            const claim = (key, snap) => {
                if (!key)
                    return
                const canon = canonicalFavKeyFromId(key)
                if (canon !== "" && canonOwner[canon] && canonOwner[canon] !== key) {
                    const prevKey = canonOwner[canon]
                    // Prefer wh:/wews: snapshot key over local path duplicate so unsubscribing/unsaving preserves the favorite
                    const newIsSnap = !!snap || key.startsWith("wh:") || key.startsWith("wews:")
                    const prevIsSnap = !!whMap[prevKey] || prevKey.startsWith("wh:") || prevKey.startsWith("wews:")
                    hadDupes = true
                    if (newIsSnap && !prevIsSnap) {
                        delete map[prevKey]
                        delete whMap[prevKey]
                        map[key] = true
                        if (snap)
                            whMap[key] = snap
                        canonOwner[canon] = key
                    }
                    return
                }
                map[key] = true
                if (snap)
                    whMap[key] = snap
                if (canon !== "")
                    canonOwner[canon] = key
            }

            if (Array.isArray(parsed)) {
                for (const entry of parsed) {
                    if (typeof entry === "string" && entry !== "")
                        claim(normalizePath(entry), null)
                }
            } else if (parsed && typeof parsed === "object") {
                // Load snapshots first so canonical remote entries win over path duplicates
                if (parsed.whSnapshots && typeof parsed.whSnapshots === "object") {
                    for (const k in parsed.whSnapshots) {
                        const s = parsed.whSnapshots[k]
                        if (s && s.id)
                            claim(String(k).toLowerCase(), s)
                    }
                }
                if (Array.isArray(parsed.ids)) {
                    for (const entry of parsed.ids) {
                        if (typeof entry === "string" && entry !== "") {
                            const key = (entry.startsWith("wh:") || entry.startsWith("wews:"))
                                ? entry.toLowerCase()
                                : normalizePath(entry)
                            claim(key, null)
                        }
                    }
                }
            }
            favoriteMap = map
            favoriteWhMap = whMap
            favoriteCanonMap = buildFavoriteCanonMap(map)
            if (hadDupes)
                saveFavorites()
        } catch (e) {}
    }

    function saveFavorites() {
        FileStore.write(favoritesPath, JSON.stringify({
            ids: Object.keys(favoriteMap),
            whSnapshots: favoriteWhMap
        }))
    }

    function removeFavoriteKeysByCanon(nextMap: var, nextWh: var, key: string, canon: string): bool {
        let removed = false
        for (const k of Object.keys(nextMap)) {
            if (k === key || (canon !== "" && canonicalFavKeyFromId(k) === canon)) {
                delete nextMap[k]
                delete nextWh[k]
                removed = true
            }
        }
        for (const k of Object.keys(nextWh)) {
            if (k === key || (canon !== "" && canonicalFavKeyFromId(k) === canon)) {
                delete nextWh[k]
                removed = true
            }
        }
        return removed
    }

    function toggleFavoriteItem(item: var) {
        if (!item || !item.id)
            return
        const isWh = item.kind === "wallhaven"
        const isWeWs = item.kind === "we_workshop"
        const key = (isWh || isWeWs) ? String(item.id).toLowerCase() : normalizePath(item.id)
        if (key === "")
            return
        const canon = canonicalFavKeyForItem(item)
        const nextMap = Object.assign({}, favoriteMap)
        const nextWh = Object.assign({}, favoriteWhMap)
        if (isFavoriteItem(item)) {
            removeFavoriteKeysByCanon(nextMap, nextWh, key, canon)
            showToast(qsTr("Removed from Favorites"))
        } else {
            removeFavoriteKeysByCanon(nextMap, nextWh, key, canon)
            nextMap[key] = true
            const snap = buildFavSnapshot(item, key)
            if (snap)
                nextWh[key] = snap
            showToast(qsTr("Added to Favorites"))
        }
        favoriteMap = nextMap
        favoriteWhMap = nextWh
        favoriteCanonMap = buildFavoriteCanonMap(nextMap)
        saveFavorites()
    }

    function batchFavoriteItems(items: var, addFlag: bool) {
        if (!items || items.length === 0)
            return
        const nextMap = Object.assign({}, favoriteMap)
        const nextWh = Object.assign({}, favoriteWhMap)
        const nextCanon = buildFavoriteCanonMap(nextMap)
        let changed = 0
        for (let i = 0; i < items.length; i++) {
            const item = items[i]
            if (!item || !item.id)
                continue
            const isWh = item.kind === "wallhaven"
            const isWeWs = item.kind === "we_workshop"
            const key = (isWh || isWeWs) ? String(item.id).toLowerCase() : normalizePath(item.id)
            if (key === "")
                continue
            const canon = canonicalFavKeyForItem(item)
            if (addFlag) {
                const already = !!nextMap[key] || (canon !== "" && !!nextCanon[canon])
                if (!already) {
                    changed++
                    nextMap[key] = true
                    nextCanon[key] = true
                    if (canon !== "")
                        nextCanon[canon] = true
                    const snap = buildFavSnapshot(item, key)
                    if (snap)
                        nextWh[key] = snap
                } else if ((isWh || isWeWs) && !nextWh[key]) {
                    // Upgrade local-only alias cleanly to snapshot entry without duplicating
                    removeFavoriteKeysByCanon(nextMap, nextWh, key, canon)
                    nextMap[key] = true
                    const snap = buildFavSnapshot(item, key)
                    if (snap)
                        nextWh[key] = snap
                }
            } else {
                if (removeFavoriteKeysByCanon(nextMap, nextWh, key, canon)) {
                    delete nextCanon[key]
                    if (canon !== "")
                        delete nextCanon[canon]
                    changed++
                }
            }
        }
        favoriteMap = nextMap
        favoriteWhMap = nextWh
        favoriteCanonMap = buildFavoriteCanonMap(nextMap)
        saveFavorites()
        showToast(addFlag
            ? qsTr("Added %1 wallpapers to Favorites").arg(changed || items.length)
            : qsTr("Removed %1 wallpapers from Favorites").arg(changed || items.length))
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
            if (typeof parsed.closePreviewOnApply === "boolean")
                closePreviewOnApply = parsed.closePreviewOnApply
            if (typeof parsed.transition === "string")
                activeTransition = parsed.transition
            if (typeof parsed.transitionDuration === "number")
                activeTransitionDuration = Math.max(0, Math.min(2000, Math.round(parsed.transitionDuration)))
        } catch (e) {}
    }

    function saveFolders() {
        FileStore.write(foldersPath, JSON.stringify({
            added: addedFolders,
            removed: removedFolders,
            includeWeDefaults: includeWeDefaults,
            closePreviewOnApply: closePreviewOnApply,
            transition: activeTransition,
            transitionDuration: activeTransitionDuration
        }))
    }

    function loadWallhavenConfig() {
        try {
            const raw = FileStore.read(wallhavenCfgPath)
            if (!raw)
                return
            const parsed = JSON.parse(raw)
            if (!parsed || typeof parsed !== "object")
                return
            if (typeof parsed.apiKey === "string")
                whApiKey = parsed.apiKey.trim()
            if (typeof parsed.saveFolder === "string")
                whSaveFolder = cleanDirPath(parsed.saveFolder)
            if (typeof parsed.hoverDelayMs === "number")
                hoverDelayMs = Math.max(0, Math.min(3000, Math.round(parsed.hoverDelayMs)))
            if (typeof parsed.popupWidthPref === "number")
                popupWidthPref = Math.max(1080, Math.min(2000, Math.round(parsed.popupWidthPref)))
            if (typeof parsed.weWsAgeMask === "string" && /^[01]{3}$/.test(parsed.weWsAgeMask) && parsed.weWsAgeMask !== "000")
                weWsAgeMask = parsed.weWsAgeMask
            if (typeof parsed.weWsTypeMask === "string" && /^[01]{4}$/.test(parsed.weWsTypeMask) && parsed.weWsTypeMask !== "0000")
                weWsTypeMask = parsed.weWsTypeMask
            if (Array.isArray(parsed.weWsGenresOff))
                weWsGenresOff = parsed.weWsGenresOff.filter(g => typeof g === "string" && g.trim() !== "")
            if (typeof parsed.sorting === "string" && parsed.sorting !== "")
                whSorting = parsed.sorting
            if (typeof parsed.order === "string" && (parsed.order === "desc" || parsed.order === "asc"))
                whOrder = parsed.order
            if (typeof parsed.topRange === "string" && parsed.topRange !== "")
                whTopRange = parsed.topRange
            if (typeof parsed.categories === "string" && /^[01]{3}$/.test(parsed.categories))
                whCategories = parsed.categories
            if (typeof parsed.purity === "string" && /^[01]{3}$/.test(parsed.purity))
                whPurity = parsed.purity
            if (typeof parsed.atleast === "string")
                whAtleast = parsed.atleast
            if (typeof parsed.exactRes === "boolean")
                whExactRes = parsed.exactRes
            if (typeof parsed.ratios === "string")
                whRatios = parsed.ratios
            if (typeof parsed.color === "string")
                whColor = parsed.color
            if (typeof parsed.aiFilter === "boolean")
                whAiFilter = parsed.aiFilter
            if (Array.isArray(parsed.hiddenTabs)) {
                const valid = parsed.hiddenTabs.filter(t => typeof t === "string" && allMainTabIds.indexOf(t) >= 0)
                if (valid.length < allMainTabIds.length)
                    hiddenTabs = valid
                else
                    hiddenTabs = []
                if (isTabHidden(lastTab))
                    lastTab = firstVisibleTab()
            }
        } catch (e) {}
    }

    function saveWallhavenConfig() {
        FileStore.write(wallhavenCfgPath, JSON.stringify({
            apiKey: whApiKey,
            saveFolder: whSaveFolder,
            hoverDelayMs: hoverDelayMs,
            popupWidthPref: popupWidthPref,
            weWsAgeMask: weWsAgeMask,
            weWsTypeMask: weWsTypeMask,
            weWsGenresOff: weWsGenresOff,
            sorting: whSorting,
            order: whOrder,
            topRange: whTopRange,
            categories: whCategories,
            purity: whPurity,
            atleast: whAtleast,
            exactRes: whExactRes,
            ratios: whRatios,
            color: whColor,
            aiFilter: whAiFilter,
            hiddenTabs: hiddenTabs
        }))
    }

    function loadHidden() {
        try {
            const raw = FileStore.read(hiddenPath)
            if (!raw)
                return
            const list = JSON.parse(raw)
            if (!Array.isArray(list))
                return
            const map = {}
            const valid = []
            for (const entry of list) {
                if (entry && typeof entry === "object" && entry.id) {
                    const k = String(entry.id).toLowerCase()
                    if (!map[k]) {
                        map[k] = true
                        valid.push(entry)
                    }
                }
            }
            hiddenItems = valid
            hiddenMap = buildHiddenMap(valid)
        } catch (e) {}
    }

    function saveHidden() {
        FileStore.write(hiddenPath, JSON.stringify(hiddenItems))
    }

    // Which source tab "owns" a hidden item: "wallhaven" | "we" | "gallery"
    function hiddenScopeOfItem(item: var): string {
        if (!item)
            return "gallery"
        const kind = String(item.kind || "")
        if (kind === "wallhaven")
            return "wallhaven"
        if (kind === "we" || kind === "we_workshop")
            return "we"
        if (kind === "static")
            return "gallery"
        if ((item.whId || "") !== "" || String(item.id || "").toLowerCase().startsWith("wh:"))
            return "wallhaven"
        if ((item.wsId || "") !== "" || (item.workshopId || "") !== "" || String(item.id || "").toLowerCase().startsWith("wews:"))
            return "we"
        return "gallery"
    }

    // Every key under which this item can be known (raw id, norm, canonical wh:/wews:, path-derived canonical).
    // Hiding any alias must hide all of them (e.g. installed WE path ≡ wews:<id>, saved wallhaven-*.jpg ≡ wh:<id>),
    // otherwise the snapshot resurfaces in Favorites under its canonical key.
    function hiddenAliasKeys(item: var): var {
        const seen = {}
        const out = []
        function add(v) {
            const k = String(v || "").trim().toLowerCase()
            if (k !== "" && !seen[k]) {
                seen[k] = true
                out.push(k)
            }
        }
        if (!item)
            return out
        add(item.id)
        add(item.norm)
        if (item.norm)
            add(normalizePath(item.norm))
        add(canonicalFavKeyForItem(item))
        add(canonicalFavKeyFromId(item.id || ""))
        add(canonicalFavKeyFromId(item.path || ""))
        if ((item.whId || "") !== "")
            add("wh:" + String(item.whId).trim().toLowerCase())
        const wsId = String(item.wsId || item.workshopId || "").trim()
        if (wsId !== "")
            add("wews:" + wsId.toLowerCase())
        return out
    }

    function buildHiddenMap(list: var): var {
        const map = {}
        const entries = list || []
        for (let i = 0; i < entries.length; i++) {
            const keys = hiddenAliasKeys(entries[i])
            for (let j = 0; j < keys.length; j++)
                map[keys[j]] = true
        }
        return map
    }

    function rebuildHiddenMap() {
        hiddenMap = buildHiddenMap(hiddenItems)
    }

    function isHiddenItem(item: var): bool {
        if (!item)
            return false
        const keys = hiddenAliasKeys(item)
        for (let i = 0; i < keys.length; i++) {
            if (hiddenMap[keys[i]])
                return true
        }
        return false
    }

    // WE -control mute/pause state is runtime-only (WE config.json keeps no muted flag),
    // so YASB persists its own mirror. The mirror is pushed back to WE on boot
    // scan settle and on every wallpaper switch (see scheduleWeRestore / -Muted);
    // without that, a WE autostart boots unmuted/unpaused while icons look right.
    function loadWePlaybackState() {
        try {
            const raw = FileStore.read(wePlaybackStatePath)
            if (!raw)
                return
            const parsed = JSON.parse(raw)
            if (parsed && typeof parsed === "object") {
                weMuted = !!parsed.muted
                wePaused = !!parsed.paused
            }
        } catch (e) {}
    }

    function saveWePlaybackState() {
        FileStore.write(wePlaybackStatePath, JSON.stringify({ muted: weMuted, paused: wePaused }))
    }

    function loadLastIntent() {
        try {
            const raw = FileStore.read(lastIntentFilePath)
            if (!raw)
                return
            const parsed = JSON.parse(raw)
            if (parsed && (parsed.kind === "static" || parsed.kind === "we")) {
                intentKind = parsed.kind
                intentWallpaperPath = parsed.path || ""
            }
        } catch (e) {}
    }

    function saveLastIntent(kind: string, path: string) {
        intentKind = kind || ""
        intentWallpaperPath = path || ""
        try {
            FileStore.write(lastIntentFilePath, JSON.stringify({ kind: intentKind, path: intentWallpaperPath }))
        } catch (e) {}
    }

    // Boot scans keep retrying while WE's own autostart may still be on its
    // way; a static intent gets a longer window because that autostart is
    // exactly what must be caught and undone.
    function bootMaxRetries(): int {
        return intentKind === "static" ? 6 : 3
    }

    // A WE autostart won the desktop over the user's static choice during
    // boot. Re-assert the static wallpaper so the boot ends on what the
    // user last picked, not black or whatever WE had selected.
    function enforceStaticIntentAtBoot() {
        if (intentKind !== "static")
            return
        if (intentWallpaperPath !== "" && FileStore.exists(intentWallpaperPath)) {
            // Stop WE first, then set the static straight (no transition):
            // the registry wallpaper is normally already this file, so the
            // desktop is correct the moment WE lets go — no blank phase.
            if (weActive || weRunning) {
                closeWeWallpaper(-1, false, true, intentWallpaperPath)
            } else {
                setStaticStraight(intentWallpaperPath)
                setWeAutostart(false)
            }
        } else {
            // Saved static file is gone: stop WE so the registry wallpaper
            // shows through, and forget the stale intent.
            saveLastIntent("", "")
            closeWeWallpaper(-1, false, true, "")
        }
    }

    // Earliest possible boot action for a static intent: stop any WE
    // autostart before the first full scan finishes. PS -Close retries
    // stop while WE's window is up (a loading WE ignores the first stop
    // as "reentrant"); the desktop then falls back to the registry
    // static underneath — straight, no transition, no blank.
    // (The WE service relaunches WE next boot regardless of the config
    // autostart flag, so this runs every boot. Never force-kill WE here:
    // that marks it faulty and it relaunches in -safe mode.)
    function stopWeForStaticBoot() {
        const script = widgetFile("wallpaper-engine.ps1")
        if (script === "" || weCloseProc.running)
            return
        weCloseProc.syncAfter = false
        weCloseProc.closedAll = true
        weCloseProc.autostartOffAfter = true
        weCloseProc.staticAfterClose = (intentWallpaperPath !== "" && FileStore.exists(intentWallpaperPath)) ? intentWallpaperPath : ""
        weCloseProc.command = [
            "powershell", "-NoProfile", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass",
            "-File", script, "-Close"
        ]
        weCloseProc.run()
    }

    function setStaticStraight(filePath: string) {
        if (!filePath || weStaticSetProc.running)
            return
        const script = widgetFile("wallpaper-engine.ps1")
        if (script === "")
            return
        weStaticSetProc.command = [
            "powershell", "-NoProfile", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass",
            "-File", script, "-SetStatic", filePath
        ]
        weStaticSetProc.run()
    }

    function setWeAutostart(on: bool) {
        if (weAutostartProc.running)
            return
        const script = widgetFile("wallpaper-engine.ps1")
        if (script === "")
            return
        weAutostartProc.command = [
            "powershell", "-NoProfile", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass",
            "-File", script, "-SetAutostart", on ? "true" : "false"
        ]
        weAutostartProc.run()
    }

    function hideItem(item: var) {
        if (!item || !item.id)
            return
        const key = String(item.id).toLowerCase()
        if (isHiddenItem(item))
            return
        const snap = {
            kind: item.kind,
            id: item.id,
            whId: item.whId || "",
            wsId: item.wsId || "",
            norm: item.norm || key,
            title: item.title || "",
            path: item.path || "",
            previewPath: item.previewPath || "",
            previewIsGif: !!item.previewIsGif,
            thumbUrl: item.thumbUrl || "",
            fullUrl: item.fullUrl || "",
            url: item.url || "",
            resolution: item.resolution || "",
            category: item.category || "",
            fileType: item.fileType || "",
            fileSize: item.fileSize || 0,
            favorites: item.favorites || 0,
            subscriptions: item.subscriptions || 0,
            views: item.views || 0,
            createdAt: item.createdAt || "",
            colors: toJsArray(item.colors),
            tags: toJsArray(item.tags),
            folder: item.folder || "",
            openDir: item.openDir || "",
            weType: item.weType || "",
            weSource: item.weSource || "",
            workshopId: item.workshopId || "",
            rating: item.rating || ""
        }
        hiddenItems = [snap].concat(hiddenItems)
        rebuildHiddenMap()
        saveHidden()
        showToast(qsTr("Hidden wallpaper"))
    }

    function unhideItem(id: string) {
        const key = String(id || "").toLowerCase()
        if (!hiddenMap[key])
            return
        hiddenItems = hiddenItems.filter(it => String(it.id || "").toLowerCase() !== key)
        rebuildHiddenMap()
        saveHidden()
        showToast(qsTr("Restored wallpaper"))
    }

    function restoreAllHidden() {
        if (hiddenItems.length === 0)
            return
        hiddenItems = []
        rebuildHiddenMap()
        saveHidden()
        showToast(qsTr("Restored all hidden wallpapers"))
    }

    function restoreHiddenScope(scope: string) {
        const s = String(scope || "").trim()
        if (s === "" || s === "all") {
            restoreAllHidden()
            return
        }
        const kept = []
        let restored = 0
        for (let i = 0; i < hiddenItems.length; i++) {
            if (hiddenScopeOfItem(hiddenItems[i]) === s)
                restored++
            else
                kept.push(hiddenItems[i])
        }
        if (restored === 0)
            return
        hiddenItems = kept
        rebuildHiddenMap()
        saveHidden()
        showToast(qsTr("Restored %1 hidden wallpapers").arg(restored))
    }

    function batchHideItems(items: var) {
        if (!items || items.length === 0)
            return
        const queuedKeys = {}
        const added = []
        for (let i = 0; i < items.length; i++) {
            const item = items[i]
            if (!item || !item.id)
                continue
            const key = String(item.id).toLowerCase()
            if (queuedKeys[key] || isHiddenItem(item))
                continue
            queuedKeys[key] = true
            added.push({
                kind: item.kind,
                id: item.id,
                whId: item.whId || "",
                wsId: item.wsId || "",
                norm: item.norm || key,
                title: item.title || "",
                path: item.path || "",
                previewPath: item.previewPath || "",
                previewIsGif: !!item.previewIsGif,
                thumbUrl: item.thumbUrl || "",
                fullUrl: item.fullUrl || "",
                url: item.url || "",
                resolution: item.resolution || "",
                category: item.category || "",
                fileType: item.fileType || "",
                fileSize: item.fileSize || 0,
                favorites: item.favorites || 0,
                subscriptions: item.subscriptions || 0,
                views: item.views || 0,
                createdAt: item.createdAt || "",
                colors: toJsArray(item.colors),
                tags: toJsArray(item.tags),
                folder: item.folder || "",
                openDir: item.openDir || "",
                weType: item.weType || "",
                weSource: item.weSource || "",
                workshopId: item.workshopId || "",
                rating: item.rating || ""
            })
        }
        if (added.length === 0)
            return
        hiddenItems = added.concat(hiddenItems)
        rebuildHiddenMap()
        saveHidden()
        showToast(qsTr("Hidden %1 wallpapers").arg(added.length))
    }

    function batchUnhideItems(items: var) {
        if (!items || items.length === 0)
            return
        const removeSet = {}
        let count = 0
        for (let i = 0; i < items.length; i++) {
            const k = String(items[i]?.id || "").toLowerCase()
            if (k !== "" && hiddenMap[k]) {
                removeSet[k] = true
                count++
            }
        }
        if (count === 0)
            return
        hiddenItems = hiddenItems.filter(it => !removeSet[String(it.id || "").toLowerCase()])
        rebuildHiddenMap()
        saveHidden()
        showToast(qsTr("Restored %1 wallpapers").arg(count))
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

    function setClosePreviewOnApply(enabled: bool) {
        if (closePreviewOnApply === enabled)
            return
        closePreviewOnApply = enabled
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

    // ── Wallhaven API v1 ──

    function whCategoryBit(index: int): bool {
        return whCategories.length === 3 && whCategories.charAt(index) === "1"
    }

    function toggleWhCategory(index: int) {
        const bits = [whCategoryBit(0), whCategoryBit(1), whCategoryBit(2)]
        bits[index] = !bits[index]
        // Keep at least one category enabled
        if (!bits[0] && !bits[1] && !bits[2])
            return
        whCategories = (bits[0] ? "1" : "0") + (bits[1] ? "1" : "0") + (bits[2] ? "1" : "0")
        saveWallhavenConfig()
        fetchWallhaven(1, false)
    }

    function whPurityBit(index: int): bool {
        return whPurity.length === 3 && whPurity.charAt(index) === "1"
    }

    function toggleWhPurity(index: int) {
        // NSFW (index 2) requires personal API key
        if (index === 2 && whApiKey === "")
            return
        const bits = [whPurityBit(0), whPurityBit(1), whPurityBit(2)]
        bits[index] = !bits[index]
        if (!bits[0] && !bits[1] && !bits[2])
            return
        whPurity = (bits[0] ? "1" : "0") + (bits[1] ? "1" : "0") + (bits[2] ? "1" : "0")
        saveWallhavenConfig()
        fetchWallhaven(1, false)
    }

    function whSortLabel(code: string): string {
        if (code === "relevance") return qsTr("Relevance")
        if (code === "toplist") return qsTr("Toplist")
        if (code === "hot") return qsTr("Hot")
        if (code === "date_added") return qsTr("Latest")
        if (code === "random") return qsTr("Random")
        if (code === "views") return qsTr("Views")
        return qsTr("Favs")
    }

    function whAtleastLabel(val: string): string {
        if (!val) return qsTr("Any res")
        const suffix = whExactRes ? "" : "+"
        if (val === "5120x2880") return "5K" + suffix
        if (val === "3840x2160") return "4K" + suffix
        if (val === "3440x1440") return "UW 1440p" + suffix
        if (val === "3840x1080") return "Dual 1080p" + suffix
        if (val === "2560x1440") return "1440p" + suffix
        if (val === "1920x1080") return "1080p" + suffix
        return val.replace("x", "×") + suffix
    }

    function whRatioLabel(val: string): string {
        if (!val) return qsTr("Any ratio")
        if (val === "landscape") return qsTr("All Wide")
        if (val === "portrait") return qsTr("All Portrait")
        if (val === "16x9,16x10") return qsTr("Wide 16:9/10")
        if (val === "21x9,32x9,48x9") return qsTr("Ultrawide")
        if (val === "1x1,3x2,4x3,5x4") return qsTr("Square / 4:3")
        return val.replace(/x/g, ":")
    }

    function whTopRangeLabel(val: string): string {
        if (val === "1d") return qsTr("1 Day")
        if (val === "3d") return qsTr("3 Days")
        if (val === "1w") return qsTr("1 Week")
        if (val === "1M") return qsTr("1 Month")
        if (val === "3M") return qsTr("3 Months")
        if (val === "6M") return qsTr("6 Months")
        if (val === "1y") return qsTr("1 Year")
        return val || "1M"
    }

    function classifyWhTagRole(category: string): string {
        const c = String(category || "").toLowerCase()
        if (c.includes("artist") || c.includes("photographer"))
            return "artist"
        if (c.includes("model") || c.includes("cosplay") || c.includes("celeb") || c.includes("actor") || c.includes("actress"))
            return "model"
        if (c.includes("character"))
            return "character"
        return "normal"
    }

    function whTagRoleRank(role: string): int {
        if (role === "artist") return 0
        if (role === "model") return 1
        if (role === "character") return 2
        return 3
    }

    function fetchWallhaven(page: int, append: bool) {
        const reqId = ++whRequestId
        const reqSig = whQuerySig()
        whLoading = true
        whError = ""
        if (!append) {
            whSeed = ""
            tabScrollY["wallhaven"] = 0
            tabSelectedId["wallhaven"] = ""
            resetTabScrollRequested("wallhaven")
        }
        const params = []
        if (whApiKey !== "")
            params.push("apikey=" + encodeURIComponent(whApiKey))
        if (whQuery.trim() !== "")
            params.push("q=" + encodeURIComponent(whQuery.trim()))
        params.push("sorting=" + encodeURIComponent(whSorting))
        params.push("order=" + encodeURIComponent(whOrder))
        if (whSorting === "toplist")
            params.push("topRange=" + encodeURIComponent(whTopRange || "1M"))
        params.push("categories=" + encodeURIComponent(whCategories))
        // Enforce SFW/Sketchy if API key is empty
        const effPurity = whApiKey === "" && whPurity.charAt(2) === "1"
            ? whPurity.slice(0, 2) + "0"
            : whPurity
        params.push("purity=" + encodeURIComponent(effPurity === "000" ? "100" : effPurity))
        if (whAtleast !== "")
            params.push((whExactRes ? "resolutions=" : "atleast=") + encodeURIComponent(whAtleast))
        if (whRatios !== "")
            params.push("ratios=" + encodeURIComponent(whRatios))
        if (whColor !== "")
            params.push("colors=" + encodeURIComponent(whColor.replace(/^#/, "")))
        if (whAiFilter)
            params.push("ai_art_filter=1")
        if (whSorting === "random" && append && whSeed !== "")
            params.push("seed=" + encodeURIComponent(whSeed))
        params.push("page=" + Math.max(1, page))

        const url = "https://wallhaven.cc/api/v1/search?" + params.join("&")
        const xhr = new XMLHttpRequest()
        xhr.open("GET", url)
        xhr.onreadystatechange = () => {
            if (xhr.readyState !== XMLHttpRequest.DONE)
                return
            if (reqId !== whRequestId)
                return
            whLoading = false
            if (xhr.status !== 200) {
                whError = xhr.status === 401
                    ? qsTr("Invalid Wallhaven API key — update it in Settings")
                    : xhr.status === 429
                        ? qsTr("Wallhaven rate limit hit — wait a moment and refresh")
                        : qsTr("Wallhaven request failed (HTTP %1)").arg(xhr.status)
                return
            }
            try {
                const parsed = JSON.parse(xhr.responseText)
                const rawList = Array.isArray(parsed.data) ? parsed.data : []
                const meta = parsed.meta || {}
                const mapped = []
                for (let i = 0; i < rawList.length; i++) {
                    const d = rawList[i]
                    if (!d || !d.id || !d.path)
                        continue
                    const resText = (d.resolution || "").replace("x", " × ")
                    const idStr = "wh:" + d.id
                    mapped.push({
                        kind: "wallhaven",
                        id: idStr,
                        whId: d.id,
                        norm: idStr.toLowerCase(),
                        title: resText !== "" ? resText : d.id,
                        resolution: resText,
                        rawResolution: d.resolution || "",
                        path: d.path,
                        fullUrl: d.path,
                        thumbUrl: (d.thumbs && (d.thumbs.large || d.thumbs.original || d.thumbs.small)) || d.path,
                        url: d.url || ("https://wallhaven.cc/w/" + d.id),
                        category: capWord(d.category || "general"),
                        purity: d.purity || "sfw",
                        fileType: d.file_type || "image/jpeg",
                        fileSize: d.file_size || 0,
                        favorites: d.favorites || 0,
                        views: d.views || 0,
                        createdAt: String(d.created_at || "").slice(0, 10),
                        colors: Array.isArray(d.colors) ? d.colors : [],
                        previewIsGif: false
                    })
                }
                if (append) {
                    const seen = {}
                    const merged = []
                    for (const existing of whItems) {
                        seen[existing.whId] = true
                        merged.push(existing)
                    }
                    for (const item of mapped) {
                        if (!seen[item.whId]) {
                            seen[item.whId] = true
                            merged.push(item)
                        }
                    }
                    whItems = merged
                } else {
                    whItems = mapped
                }
                whPage = meta.current_page || page
                whLastPage = meta.last_page || 1
                whTotal = meta.total || whItems.length
                if (meta.seed)
                    whSeed = String(meta.seed)
                whLoadedSig = reqSig
                whQueryLoaded(reqSig)
            } catch (e) {
                whError = qsTr("Could not parse Wallhaven response")
            }
        }
        xhr.send()
    }

    function fetchWallhavenDetail(whId: string) {
        if (!whId || whDetailCache[whId])
            return
        let url = "https://wallhaven.cc/api/v1/w/" + encodeURIComponent(whId)
        if (whApiKey !== "")
            url += "?apikey=" + encodeURIComponent(whApiKey)
        const xhr = new XMLHttpRequest()
        xhr.open("GET", url)
        xhr.onreadystatechange = () => {
            if (xhr.readyState !== XMLHttpRequest.DONE)
                return
            if (xhr.status !== 200)
                return
            try {
                const d = JSON.parse(xhr.responseText).data
                if (!d || !d.id)
                    return
                const tags = []
                if (Array.isArray(d.tags)) {
                    for (let i = 0; i < d.tags.length; i++) {
                        const t = d.tags[i]
                        if (t && t.name) {
                            const role = classifyWhTagRole(t.category || "")
                            tags.push({
                                id: t.id || 0,
                                name: String(t.name),
                                category: String(t.category || ""),
                                purity: String(t.purity || "sfw"),
                                role: role
                            })
                        }
                    }
                    // Always surface Artist -> Model -> Character tags first so they're never buried
                    tags.sort((a, b) => whTagRoleRank(a.role) - whTagRoleRank(b.role))
                }
                const next = Object.assign({}, whDetailCache)
                next[whId] = {
                    tags: tags.slice(0, 30),
                    uploader: d.uploader ? (d.uploader.username || "") : "",
                    colors: Array.isArray(d.colors) ? d.colors : []
                }
                whDetailCache = next
                whDetailRev++
            } catch (e) {}
        }
        xhr.send()
    }

    function lookupWeWsMeta(wsId: string): var {
        const id = String(wsId || "").trim()
        if (id === "")
            return { title: "", thumbUrl: "", fileSize: 0 }
        const cached = (weWsMetaCache || {})[id]
        if (cached)
            return cached
        for (let i = 0; i < (weWsItems ? weWsItems.length : 0); i++) {
            const it = weWsItems[i]
            if (it && String(it.wsId) === id)
                return { title: it.title || ("Workshop #" + id), thumbUrl: it.thumbUrl || it.fullUrl || "", fileSize: it.fileSize || 0 }
        }
        const snap = (favoriteWhMap || {})["wews:" + id]
        if (snap)
            return { title: snap.title || ("Workshop #" + id), thumbUrl: snap.thumbUrl || snap.fullUrl || "", fileSize: snap.fileSize || 0 }
        const inst = findInstalledWeByWorkshopId(id)
        if (inst)
            return { title: inst.title || ("Workshop #" + id), thumbUrl: inst.previewPath ? pathToFileUrl(inst.previewPath) : "", fileSize: 0 }
        return { title: "Workshop #" + id, thumbUrl: "", fileSize: 0 }
    }

    function cancelQueuedWeSubscribe(wsId: string) {
        const before = weWsBatchQueue.length
        weWsBatchQueue = weWsBatchQueue.filter(x => {
            const qId = typeof x === "string" ? x : String(x && x.id || "")
            const qAct = typeof x === "string" ? weWsBatchAction : String(x && x.action || "")
            return !(qId === wsId && qAct === "subscribe")
        })
        const removed = before - weWsBatchQueue.length
        if (removed > 0 && weWsBatchTotal > weWsBatchDone)
            weWsBatchTotal = Math.max(weWsBatchDone, weWsBatchTotal - removed)
    }

    function downloadWallhaven(item: var, mode: string, screen: int) {
        if (!item || item.kind !== "wallhaven" || !item.fullUrl)
            return
        if (whDownloadProc.running) {
            if (mode === "save")
                batchSaveWallhaven([item])
            return
        }
        const savedDest = whSavedPath(item)
        const cacheDest = whCachedPath(item)
        if (mode === "save" && FileStore.exists(savedDest)) {
            showToast(qsTr("Already saved"))
            return
        }
        if (mode === "set") {
            const existing = FileStore.exists(savedDest) ? savedDest
                : FileStore.exists(cacheDest) ? cacheDest : ""
            if (existing !== "") {
                applyLocalStaticFile(existing, screen)
                return
            }
        }
        const dest = mode === "save" ? savedDest : cacheDest
        whDownloading = true
        whDownloadingId = item.whId
        whDownloadMode = mode
        whDownloadProc.targetWhId = item.whId
        whDownloadProc.targetDest = dest
        whDownloadProc.targetMode = mode
        whDownloadProc.targetScreen = screen
        showToast(mode === "save" ? qsTr("Saving wallpaper…") : qsTr("Downloading wallpaper…"))
        whDownloadProc.command = ["curl.exe", "-fsSL", "--create-dirs", "-o", dest, item.fullUrl]
        whDownloadProc.run()
    }

    function batchSaveWallhaven(items: var) {
        const todo = []
        const queuedMap = {}
        for (let i = 0; i < whBatchSaveQueue.length; i++) {
            if (whBatchSaveQueue[i] && whBatchSaveQueue[i].whId)
                queuedMap[whBatchSaveQueue[i].whId] = true
        }
        if (whDownloading && whDownloadingId !== "")
            queuedMap[whDownloadingId] = true
        for (let i = 0; i < (items ? items.length : 0); i++) {
            const it = items[i]
            if (it && it.kind === "wallhaven" && it.fullUrl && !FileStore.exists(whSavedPath(it)) && !queuedMap[it.whId]) {
                queuedMap[it.whId] = true
                todo.push(it)
            }
        }
        if (todo.length === 0) {
            showToast(qsTr("All selected Wallhaven items are already saved or queued"))
            return
        }
        whBatchSaveQueue = whBatchSaveQueue.concat(todo)
        whBatchSaveTotal = whBatchSaveDone + whBatchSaveQueue.length + (whDownloading ? 1 : 0)
        if (!whDownloadProc.running)
            drainWhBatchSave()
        else
            showToast(qsTr("Queued %1 more Wallhaven saves").arg(todo.length))
    }

    function drainWhBatchSave() {
        if (whDownloadProc.running)
            return
        while (whBatchSaveQueue.length > 0) {
            const next = whBatchSaveQueue[0]
            whBatchSaveQueue = whBatchSaveQueue.slice(1)
            const dest = whSavedPath(next)
            if (FileStore.exists(dest)) {
                whBatchSaveDone++
                continue
            }
            whDownloading = true
            whDownloadingId = next.whId
            whDownloadMode = "save"
            whDownloadProc.targetWhId = next.whId
            whDownloadProc.targetDest = dest
            whDownloadProc.targetMode = "save"
            whDownloadProc.targetScreen = -1
            showToast(qsTr("Saving %1/%2 to Gallery…").arg(whBatchSaveDone + 1).arg(whBatchSaveTotal))
            whDownloadProc.command = ["curl.exe", "-fsSL", "--create-dirs", "-o", dest, next.fullUrl]
            whDownloadProc.run()
            return
        }
        if (whBatchSaveTotal > 0) {
            const done = whBatchSaveDone
            whBatchSaveTotal = 0
            whBatchSaveDone = 0
            savedRev++
            library.refresh()
            refreshLocalMtimes()
            showToast(qsTr("Saved %1 wallpapers to Gallery").arg(done))
        }
    }

    function batchWeWorkshopAction(ids: var, action: string) {
        const clean = []
        const seen = {}
        const queueBusy = weWsActionProc.running || weWsBatchQueue.length > 0
        for (let i = 0; i < weWsBatchQueue.length; i++) {
            const qItem = weWsBatchQueue[i]
            const qId = typeof qItem === "string" ? qItem : String(qItem.id || "")
            const qAct = typeof qItem === "string" ? weWsBatchAction : String(qItem.action || action)
            if (qId !== "" && qAct === action)
                seen[qId] = true
        }
        if (weWsActionProc.running && weWsActionProc.targetId && weWsActionProc.actionType === action)
            seen[weWsActionProc.targetId] = true

        for (let i = 0; i < (ids ? ids.length : 0); i++) {
            const id = String(ids[i] || "").trim()
            if (id !== "" && !seen[id]) {
                seen[id] = true
                clean.push({ id: id, action: action })
            }
        }
        if (clean.length === 0 || weSteamBridgePath === "")
            return
        if (action === "unsubscribe") {
            for (let i = 0; i < clean.length; i++)
                cancelQueuedWeSubscribe(clean[i].id)
        }
        if (queueBusy) {
            weWsBatchQueue = weWsBatchQueue.concat(clean)
            weWsBatchTotal = Math.max(weWsBatchTotal, weWsBatchDone + weWsBatchQueue.length + (weWsActionProc.running ? 1 : 0))
            showToast(action === "subscribe"
                ? qsTr("Added %1 to download queue").arg(clean.length)
                : qsTr("Queued %1 for unsubscribe").arg(clean.length))
            if (!weWsActionProc.running)
                drainWeWsBatch()
            return
        }
        weWsBatchQueue = clean
        weWsBatchAction = action
        weWsBatchTotal = clean.length
        weWsBatchDone = 0
        drainWeWsBatch()
    }

    function drainWeWsBatch() {
        if (weWsActionProc.running)
            return
        if (weWsBatchQueue.length === 0) {
            if (weWsBatchTotal > 0) {
                const act = weWsBatchAction
                const cnt = weWsBatchDone
                weWsBatchAction = ""
                weWsBatchTotal = 0
                weWsBatchDone = 0
                showToast(act === "subscribe"
                    ? qsTr("Subscribed to %1 Workshop wallpapers").arg(cnt)
                    : qsTr("Unsubscribed from %1 Workshop wallpapers").arg(cnt))
                weRescanDelayTimer.restart()
            }
            return
        }
        const entry = weWsBatchQueue[0]
        weWsBatchQueue = weWsBatchQueue.slice(1)
        const id = typeof entry === "string" ? entry : String(entry.id || "")
        const act = typeof entry === "string" ? weWsBatchAction : String(entry.action || weWsBatchAction || "subscribe")
        weWsBatchAction = act
        if (act === "unsubscribe") {
            if (weWsAutoApplyId === id)
                weWsAutoApplyId = ""
            removeWeWsPollingId(id)
            cancelQueuedWeSubscribe(id)
        }
        updateWeWsStateEntry(id, { busyAction: act })
        weWsActionProc.actionType = act
        weWsActionProc.targetId = id
        weWsActionProc.command = [weSteamBridgePath, "--we-dir", weDir, act, id]
        weWsActionProc.run()
        showToast(act === "subscribe"
            ? qsTr("Subscribing %1/%2…").arg(weWsBatchDone + 1).arg(weWsBatchTotal)
            : qsTr("Unsubscribing %1/%2…").arg(weWsBatchDone + 1).arg(weWsBatchTotal))
    }

    function pruneWallhavenCache(keepPath: string) {
        const dir = cleanDirPath(whCacheDir)
        if (dir === "")
            return
        const keep = keepPath ? cleanDirPath(keepPath) : ""
        // Delete every temporary Wallhaven download except keepPath (never touches Save folder or user data)
        const cmdLine = `if exist "${dir}\\*" for %F in ("${dir}\\*") do @if /I not "%~fF"=="${keep}" del /F /Q "%~fF"`
        whCacheCleanProc.command = ["cmd.exe", "/c", cmdLine]
        whCacheCleanProc.run()
    }

    function applyLocalStaticFile(filePath: string, screen: int): bool {
        if (!filePath)
            return false
        const ok = screen < 0 ? library.setWallpaper(filePath) : library.setWallpaperOn(filePath, screen)
        if (ok) {
            if (screen < 0) {
                // Remember the static choice and turn WE's own autostart
                // off, so the next boot cannot reclaim the desktop (the
                // autostart flip runs after -Close stops WE; see weCloseProc).
                saveLastIntent("static", filePath)
                if (weActive || weRunning)
                    closeWeWallpaper(screen, false, true, "")
                else
                    setWeAutostart(false)
            } else if (weActive || weRunning) {
                closeWeWallpaper(screen, false, false, "")
            }
            if (screen < 0) {
                const normFile = normalizePath(filePath)
                const normCache = normalizePath(whCacheDir) + "\\"
                pruneWallhavenCache(normFile.startsWith(normCache) ? filePath : "")
            }
            if (galleryVisible)
                opened.dismiss()
        }
        return ok
    }

    // ── Matugen & Wallpaper Engine ──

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

    property double lastWeScanMs: 0
    property double lastLocalMtimeMs: 0

    function scanWallpaperEngine() {
        if (weScanProc.running)
            return
        const script = widgetFile("wallpaper-engine.ps1")
        if (script === "")
            return
        lastWeScanMs = Date.now()
        weScanning = true
        weScanProc.command = ["powershell", "-NoProfile", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass", "-File", script, "-Scan"]
        weScanProc.run()
    }

    function refreshLocalMtimes() {
        if (localMtimeProc.running)
            return
        lastLocalMtimeMs = Date.now()
        const dirs = effectiveFolders || []
        if (dirs.length === 0) {
            localMtimeMap = ({})
            localMtimeRev++
            return
        }
        if (weSteamBridgePath !== "" && FileStore.exists(weSteamBridgePath)) {
            localMtimeProc.command = [weSteamBridgePath, "scan-mtimes", dirs.join("|")]
            localMtimeProc.run()
            return
        }
        const script = widgetFile("wallpaper-engine.ps1")
        if (script === "")
            return
        localMtimeProc.command = [
            "powershell", "-NoProfile", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass",
            "-File", script, "-ScanMtimes", dirs.join("|")
        ]
        localMtimeProc.run()
    }

    function applyWeWallpaper(item: var, screen: int) {
        if (!item || !item.path)
            return
        // Any WE apply (Installed tab, Workshop, Downloads panel) closes the
        // preview popup on success unless turned off in Settings. Assigned
        // (not just set) so toggling the setting mid-flight is honored.
        weClosePreviewAfterApply = closePreviewOnApply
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
        if (wePaused)
            args.push("-Paused")
        if (weMuted)
            args.push("-Muted")
        if (item.previewPath)
            args.push("-Preview", item.previewPath)
        paletteSyncTimer.stop()
        weRunning = true
        weActive = true
        weActiveProjectPath = item.path
        saveLastIntent("we", item.path)
        weActivePreviewPath = item.previewPath || ""
        stateRev++
        if (screen < 0)
            pruneWallhavenCache("")
        weApplyProc.command = args
        weApplyProc.run()
    }

    function closeWeWallpaper(screen: int, syncAfter: bool, autostartOffAfter: bool, staticAfterClose: string) {
        if (weCloseProc.running) {
            // A close is already in flight: fold the follow-ups into it
            // instead of replacing its command mid-run.
            if (autostartOffAfter)
                weCloseProc.autostartOffAfter = true
            if (staticAfterClose)
                weCloseProc.staticAfterClose = staticAfterClose
            return
        }
        if (!weInstalled || (!weRunning && !weActive))
            return
        const script = widgetFile("wallpaper-engine.ps1")
        if (script === "")
            return
        weCloseProc.syncAfter = syncAfter
        weCloseProc.closedAll = screen < 0
        weCloseProc.autostartOffAfter = !!autostartOffAfter
        weCloseProc.staticAfterClose = staticAfterClose || ""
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

    // ── Wallpaper Engine Playback, Workshop Browse/Subscribe & Live Properties ──

    function weSteamThumbUrl(url: string): string {
        const u = String(url || "").trim()
        if (u === "")
            return ""
        if (u.includes("?"))
            return u
        return u + "?imw=512&imh=288&ima=fit&impolicy=Letterbox&imcolor=%23000000&letterbox=false"
    }

    function weWorkshopState(wsId: string): var {
        void weWsStateRev
        void stateRev
        const id = String(wsId || "").trim()
        if (id === "")
            return { subscribed: false, installed: false, downloading: false, downloadPending: false, needsUpdate: false, progress: 0, bytesDownloaded: 0, bytesTotal: 0, installFolder: "", busyAction: "" }
        const st = weWsStateMap[id]
        if (st)
            return st
        // Fallback: check local scanned weItems
        const list = weItems || []
        for (let i = 0; i < list.length; i++) {
            if (String(list[i].workshopId || "") === id) {
                return {
                    subscribed: true,
                    installed: true,
                    downloading: false,
                    downloadPending: false,
                    needsUpdate: false,
                    progress: 1,
                    bytesDownloaded: 0,
                    bytesTotal: 0,
                    installFolder: list[i].dir || "",
                    busyAction: ""
                }
            }
        }
        return { subscribed: false, installed: false, downloading: false, downloadPending: false, needsUpdate: false, progress: 0, bytesDownloaded: 0, bytesTotal: 0, installFolder: "", busyAction: "" }
    }

    readonly property var weInstalledByWsId: {
        const map = {}
        const list = weItems || []
        for (let i = 0; i < list.length; i++) {
            const we = list[i]
            if (we && we.workshopId && we.projectPath) {
                const wid = String(we.workshopId).trim()
                if (wid !== "" && !map[wid]) {
                    map[wid] = {
                        kind: "we",
                        id: normalizePath(we.projectPath),
                        path: we.projectPath,
                        previewPath: we.previewPath || "",
                        title: we.title || "Wallpaper Engine",
                        weType: (we.type || "scene").toLowerCase(),
                        workshopId: wid
                    }
                }
            }
        }
        return map
    }

    function findInstalledWeByWorkshopId(wsId: string): var {
        const id = String(wsId || "").trim()
        if (id === "")
            return null
        const hit = weInstalledByWsId[id]
        if (hit)
            return hit
        const st = weWsStateMap[id]
        if (st && st.installed && st.installFolder) {
            const pj = cleanDirPath(st.installFolder) + "\\project.json"
            if (FileStore.exists(pj)) {
                return {
                    kind: "we",
                    id: normalizePath(pj),
                    path: pj,
                    previewPath: "",
                    title: "Wallpaper Engine",
                    weType: "scene",
                    workshopId: id
                }
            }
        }
        return null
    }

    function updateWeWsStateEntry(wsId: string, patch: var) {
        const id = String(wsId || "").trim()
        if (id === "")
            return
        const next = Object.assign({}, weWsStateMap)
        const prev = next[id] || { subscribed: false, installed: false, downloading: false, downloadPending: false, needsUpdate: false, progress: 0, bytesDownloaded: 0, bytesTotal: 0, installFolder: "", busyAction: "" }
        next[id] = Object.assign({}, prev, patch)
        weWsStateMap = next
        weWsStateRev++
    }

    function addWeWsPollingId(wsId: string) {
        const id = String(wsId || "").trim()
        if (id === "")
            return
        if (weWsPollingIds.indexOf(id) < 0)
            weWsPollingIds = weWsPollingIds.concat([id])
        if (!weWsPollTimer.running)
            weWsPollTimer.start()
    }

    function removeWeWsPollingId(wsId: string) {
        const id = String(wsId || "").trim()
        if (id === "")
            return
        const filtered = weWsPollingIds.filter(x => x !== id)
        weWsPollingIds = filtered
        if (filtered.length === 0)
            weWsPollTimer.stop()
    }

    function lookupWeAuthor(item: var): var {
        void weAuthorRev
        if (!item)
            return null
        const isWs = item.kind === "we_workshop"
        const isInstalledWs = item.kind === "we" && item.weSource === "workshop" && String(item.workshopId || "") !== ""
        if (!isWs && !isInstalledWs)
            return null
        const sid = String(item.authorSteamId || "").trim()
        const wid = String(isWs ? (item.wsId || "") : (item.workshopId || "")).trim()
        const cache = weAuthorCache || {}
        const bySid = sid !== "" ? cache["steam:" + sid] : null
        const byWid = wid !== "" ? cache["ws:" + wid] : null
        const hit = (bySid && bySid.authorCount >= 0) ? bySid : (byWid || bySid)
        if (hit) {
            return {
                authorSteamId: hit.authorSteamId || sid,
                authorName: hit.authorName || item.authorName || "",
                authorCount: typeof hit.authorCount === "number" ? hit.authorCount : -1,
                wsId: wid
            }
        }
        return {
            authorSteamId: sid,
            authorName: String(item.authorName || ""),
            authorCount: -1,
            wsId: wid
        }
    }

    function cacheWeAuthorEntry(sid: string, wid: string, name: string, count: int) {
        const cleanSid = String(sid || "").trim()
        const cleanWid = String(wid || "").trim()
        if (cleanSid === "" && cleanWid === "")
            return
        const next = Object.assign({}, weAuthorCache)
        const prev = (cleanSid !== "" ? next["steam:" + cleanSid] : null) || (cleanWid !== "" ? next["ws:" + cleanWid] : null) || {}
        const entry = {
            authorSteamId: cleanSid || prev.authorSteamId || "",
            authorName: (name && name !== "") ? name : (prev.authorName || ""),
            authorCount: count >= 0 ? count : (typeof prev.authorCount === "number" ? prev.authorCount : -1)
        }
        if (entry.authorSteamId !== "")
            next["steam:" + entry.authorSteamId] = entry
        if (cleanWid !== "")
            next["ws:" + cleanWid] = entry
        weAuthorCache = next
        weAuthorRev++
        if (entry.authorSteamId !== "" && favoriteAuthorMap[entry.authorSteamId])
            syncFavoriteAuthorMeta(entry.authorSteamId, entry.authorName, entry.authorCount)
    }

    function loadFavoriteAuthors() {
        const raw = FileStore.read(favoriteAuthorsPath)
        const list = []
        const map = {}
        if (raw && raw.trim() !== "") {
            try {
                const parsed = JSON.parse(raw)
                const arr = Array.isArray(parsed) ? parsed : (parsed && Array.isArray(parsed.authors) ? parsed.authors : [])
                for (let i = 0; i < arr.length; i++) {
                    const a = arr[i]
                    if (!a || !a.steamId)
                        continue
                    const sid = String(a.steamId).trim()
                    if (sid === "" || map[sid])
                        continue
                    map[sid] = true
                    list.push({
                        steamId: sid,
                        name: String(a.name || "").trim(),
                        count: typeof a.count === "number" ? a.count : -1,
                        addedAt: typeof a.addedAt === "number" ? a.addedAt : 0
                    })
                }
            } catch (e) {
                console.warn("favorite_authors.json parse error", e)
            }
        }
        favoriteAuthors = list
        favoriteAuthorMap = map
        favoriteAuthorRev++
    }

    function saveFavoriteAuthors() {
        FileStore.write(favoriteAuthorsPath, JSON.stringify({ authors: favoriteAuthors }, null, 2))
    }

    function isFavoriteAuthor(steamId: string): bool {
        void favoriteAuthorRev
        const sid = String(steamId || "").trim()
        return sid !== "" && !!favoriteAuthorMap[sid]
    }

    function syncFavoriteAuthorMeta(steamId: string, name: string, count: int) {
        const sid = String(steamId || "").trim()
        if (sid === "" || !favoriteAuthorMap[sid])
            return
        let changed = false
        const next = []
        for (let i = 0; i < favoriteAuthors.length; i++) {
            const a = favoriteAuthors[i]
            if (a.steamId === sid) {
                const newName = (name && name.trim() !== "") ? name.trim() : a.name
                const newCount = count >= 0 ? count : a.count
                if (newName !== a.name || newCount !== a.count) {
                    changed = true
                    next.push({ steamId: sid, name: newName, count: newCount, addedAt: a.addedAt })
                } else {
                    next.push(a)
                }
            } else {
                next.push(a)
            }
        }
        if (changed) {
            favoriteAuthors = next
            favoriteAuthorRev++
            saveFavoriteAuthors()
        }
    }

    function toggleFavoriteAuthor(steamId: string, name: string, count: int) {
        const sid = String(steamId || "").trim()
        if (sid === "")
            return
        const cached = (weAuthorCache || {})["steam:" + sid]
        const effName = (name && name.trim() !== "") ? name.trim() : (cached && cached.authorName ? cached.authorName : "")
        const effCount = count >= 0 ? count : (cached && typeof cached.authorCount === "number" ? cached.authorCount : -1)
        const nextMap = Object.assign({}, favoriteAuthorMap)
        let nextList
        if (nextMap[sid]) {
            delete nextMap[sid]
            nextList = favoriteAuthors.filter(a => a.steamId !== sid)
            showToast(qsTr("Removed %1 from Favorite Authors").arg(effName || sid))
        } else {
            nextMap[sid] = true
            nextList = [{
                steamId: sid,
                name: effName,
                count: effCount,
                addedAt: Date.now()
            }].concat(favoriteAuthors.filter(a => a.steamId !== sid))
            showToast(qsTr("Added %1 to Favorite Authors").arg(effName || sid))
        }
        favoriteAuthorMap = nextMap
        favoriteAuthors = nextList
        favoriteAuthorRev++
        saveFavoriteAuthors()
    }

    function removeFavoriteAuthor(steamId: string) {
        const sid = String(steamId || "").trim()
        if (sid === "" || !favoriteAuthorMap[sid])
            return
        const found = favoriteAuthors.find(a => a.steamId === sid)
        const nextMap = Object.assign({}, favoriteAuthorMap)
        delete nextMap[sid]
        favoriteAuthorMap = nextMap
        favoriteAuthors = favoriteAuthors.filter(a => a.steamId !== sid)
        favoriteAuthorRev++
        saveFavoriteAuthors()
        showToast(qsTr("Removed %1 from Favorite Authors").arg((found && found.name) ? found.name : sid))
    }

    // ── Favorite Wallhaven Uploaders ──

    function whUploaderKey(username: string): string {
        return String(username || "").trim().replace(/^@/, "").toLowerCase()
    }

    function whUploaderFromQuery(q: string): string {
        const m = String(q || "").trim().match(/^@([A-Za-z0-9_\-]+)$/)
        return m ? m[1] : ""
    }

    function loadFavoriteUploaders() {
        const raw = FileStore.read(favoriteUploadersPath)
        const list = []
        const map = {}
        if (raw && raw.trim() !== "") {
            try {
                const parsed = JSON.parse(raw)
                const arr = Array.isArray(parsed) ? parsed : (parsed && Array.isArray(parsed.uploaders) ? parsed.uploaders : [])
                for (let i = 0; i < arr.length; i++) {
                    const a = arr[i]
                    if (!a)
                        continue
                    const display = String(a.username || a.name || "").trim().replace(/^@/, "")
                    const key = whUploaderKey(display)
                    if (key === "" || map[key])
                        continue
                    map[key] = true
                    list.push({
                        key: key,
                        username: display,
                        count: typeof a.count === "number" ? a.count : -1,
                        addedAt: typeof a.addedAt === "number" ? a.addedAt : 0
                    })
                }
            } catch (e) {
                console.warn("favorite_uploaders.json parse error", e)
            }
        }
        favoriteUploaders = list
        favoriteUploaderMap = map
        favoriteUploaderRev++
    }

    function saveFavoriteUploaders() {
        FileStore.write(favoriteUploadersPath, JSON.stringify({ uploaders: favoriteUploaders }, null, 2))
    }

    function isFavoriteUploader(username: string): bool {
        void favoriteUploaderRev
        const key = whUploaderKey(username)
        return key !== "" && !!favoriteUploaderMap[key]
    }

    function whUploaderCount(username: string): int {
        void favoriteUploaderRev
        const key = whUploaderKey(username)
        for (let i = 0; i < favoriteUploaders.length; i++) {
            if (favoriteUploaders[i].key === key)
                return favoriteUploaders[i].count
        }
        return -1
    }

    function syncFavoriteUploaderMeta(username: string, count: int) {
        const key = whUploaderKey(username)
        if (key === "" || !favoriteUploaderMap[key] || count < 0)
            return
        let changed = false
        const next = []
        for (let i = 0; i < favoriteUploaders.length; i++) {
            const a = favoriteUploaders[i]
            if (a.key === key && a.count !== count) {
                changed = true
                next.push({ key: a.key, username: a.username, count: count, addedAt: a.addedAt })
            } else {
                next.push(a)
            }
        }
        if (changed) {
            favoriteUploaders = next
            favoriteUploaderRev++
            saveFavoriteUploaders()
        }
    }

    function toggleFavoriteUploader(username: string, count: int) {
        const display = String(username || "").trim().replace(/^@/, "")
        const key = whUploaderKey(display)
        if (key === "")
            return
        const nextMap = Object.assign({}, favoriteUploaderMap)
        let nextList
        if (nextMap[key]) {
            delete nextMap[key]
            nextList = favoriteUploaders.filter(a => a.key !== key)
            showToast(qsTr("Removed @%1 from Favorite Uploaders").arg(display))
        } else {
            const effCount = count
            nextMap[key] = true
            nextList = [{
                key: key,
                username: display,
                count: effCount,
                addedAt: Date.now()
            }].concat(favoriteUploaders.filter(a => a.key !== key))
            showToast(qsTr("Added @%1 to Favorite Uploaders").arg(display))
        }
        favoriteUploaderMap = nextMap
        favoriteUploaders = nextList
        favoriteUploaderRev++
        saveFavoriteUploaders()
        if (nextMap[key])
            fetchWhUploaderTotal(display)
    }

    function removeFavoriteUploader(username: string) {
        const key = whUploaderKey(username)
        if (key === "" || !favoriteUploaderMap[key])
            return
        const found = favoriteUploaders.find(a => a.key === key)
        const nextMap = Object.assign({}, favoriteUploaderMap)
        delete nextMap[key]
        favoriteUploaderMap = nextMap
        favoriteUploaders = favoriteUploaders.filter(a => a.key !== key)
        favoriteUploaderRev++
        saveFavoriteUploaders()
        showToast(qsTr("Removed @%1 from Favorite Uploaders").arg(found ? found.username : key))
    }

    function fetchWhUploaderTotal(username: string) {
        const display = String(username || "").trim().replace(/^@/, "")
        if (display === "")
            return
        let url = "https://wallhaven.cc/api/v1/search?q=" + encodeURIComponent("@" + display) + "&page=1"
        if (whApiKey !== "")
            url += "&apikey=" + encodeURIComponent(whApiKey)
        const xhr = new XMLHttpRequest()
        xhr.open("GET", url)
        xhr.onreadystatechange = () => {
            if (xhr.readyState !== XMLHttpRequest.DONE || xhr.status !== 200)
                return
            try {
                const parsed = JSON.parse(xhr.responseText)
                const total = parsed.meta && typeof parsed.meta.total === "number" ? parsed.meta.total : -1
                if (total >= 0)
                    syncFavoriteUploaderMeta(display, total)
            } catch (e) {}
        }
        xhr.send()
    }

    function whUploaderOf(item: var): string {
        void whDetailRev
        if (!item || item.kind !== "wallhaven" || !item.whId)
            return ""
        const d = whDetailCache[item.whId]
        return d ? (d.uploader || "") : ""
    }

    function fetchWeAuthorAndFavorite(wsId: string) {
        const wid = String(wsId || "").trim()
        if (wid === "")
            return
        const cache = weAuthorCache || {}
        const existing = cache["ws:" + wid]
        if (existing && existing.authorSteamId !== "") {
            toggleFavoriteAuthor(existing.authorSteamId, existing.authorName || "", typeof existing.authorCount === "number" ? existing.authorCount : -1)
            return
        }
        fetchWeAuthorInfo("", wid, false, true)
    }

    function fetchWeAuthorInfo(authorSteamId: string, wsId: string, autoBrowse: bool, autoFav = false) {
        const sid = String(authorSteamId || "").trim()
        const wid = String(wsId || "").trim()
        if ((sid === "" && wid === "") || !weInstalled || weSteamBridgePath === "" || !FileStore.exists(weSteamBridgePath))
            return
        const cache = weAuthorCache || {}
        const existing = (sid !== "" ? cache["steam:" + sid] : null) || (wid !== "" ? cache["ws:" + wid] : null)
        if (existing && existing.authorSteamId !== "" && existing.authorCount >= 0) {
            if (autoFav)
                toggleFavoriteAuthor(existing.authorSteamId, existing.authorName || "", existing.authorCount)
            if (autoBrowse && opened)
                opened.browseWeAuthor(existing.authorSteamId, existing.authorName)
            return
        }
        if (weAuthorInfoProc.running) {
            weAuthorPending = { sid: sid, wid: wid, autoBrowse: !!autoBrowse, autoFav: !!autoFav }
            return
        }
        const args = [weSteamBridgePath, "--we-dir", weDir, "author-info"]
        if (sid !== "")
            args.push("--author", sid)
        if (wid !== "")
            args.push("--ws-id", wid)
        weAuthorInfoProc.targetWid = wid
        weAuthorInfoProc.autoBrowse = !!autoBrowse
        weAuthorInfoProc.autoFav = !!autoFav
        weAuthorInfoProc.command = args
        weAuthorInfoProc.run()
    }

    // ── Wallpaper Engine Workshop Individual Filter Helpers (Age, Type, Genre/Tags) ──

    readonly property var weWsTypeNames: ["Scene", "Video", "Web", "Application"]

    function weWsAgeBit(index: int): bool {
        return weWsAgeMask.length === 3 && weWsAgeMask.charAt(index) === "1"
    }

    function toggleWeWsAge(index: int) {
        const bits = [weWsAgeBit(0), weWsAgeBit(1), weWsAgeBit(2)]
        bits[index] = !bits[index]
        if (!bits[0] && !bits[1] && !bits[2])
            return
        weWsAgeMask = (bits[0] ? "1" : "0") + (bits[1] ? "1" : "0") + (bits[2] ? "1" : "0")
        saveWallhavenConfig()
        fetchWeWorkshop(1, false)
    }

    function weWsTypeBit(index: int): bool {
        return weWsTypeMask.length === 4 && weWsTypeMask.charAt(index) === "1"
    }

    function toggleWeWsType(index: int) {
        const bits = [weWsTypeBit(0), weWsTypeBit(1), weWsTypeBit(2), weWsTypeBit(3)]
        bits[index] = !bits[index]
        if (!bits[0] && !bits[1] && !bits[2] && !bits[3])
            return
        weWsTypeMask = (bits[0] ? "1" : "0") + (bits[1] ? "1" : "0") + (bits[2] ? "1" : "0") + (bits[3] ? "1" : "0")
        saveWallhavenConfig()
        fetchWeWorkshop(1, false)
    }

    function setWeWsSingleType(typeName: string) {
        const idx = weWsTypeNames.indexOf(typeName)
        if (idx < 0)
            return
        const bits = [false, false, false, false]
        bits[idx] = true
        weWsTypeMask = (bits[0] ? "1" : "0") + (bits[1] ? "1" : "0") + (bits[2] ? "1" : "0") + (bits[3] ? "1" : "0")
        saveWallhavenConfig()
    }

    function resetWeWsTypes() {
        if (weWsTypeMask === "1111")
            return
        weWsTypeMask = "1111"
        saveWallhavenConfig()
        fetchWeWorkshop(1, false)
    }

    function weWsTypeSummary(): string {
        if (weWsTypeMask === "1111")
            return qsTr("Type")
        const active = []
        for (let i = 0; i < weWsTypeNames.length; i++) {
            if (weWsTypeBit(i))
                active.push(weWsTypeNames[i] === "Application" ? "App" : weWsTypeNames[i])
        }
        if (active.length === 1)
            return active[0]
        if (active.length === 2)
            return active[0] + " + " + active[1]
        return qsTr("%1 Types").arg(active.length)
    }

    function weWsGenreOn(tag: string): bool {
        const t = String(tag || "").trim()
        if (t === "")
            return true
        return (weWsGenresOff || []).indexOf(t) < 0
    }

    function toggleWeWsGenre(tag: string) {
        const t = String(tag || "").trim()
        if (t === "")
            return
        let offList = (weWsGenresOff || []).slice()
        const offIdx = offList.indexOf(t)
        if (offIdx >= 0)
            offList.splice(offIdx, 1)
        else
            offList.push(t)
        weWsGenresOff = offList
        saveWallhavenConfig()
        fetchWeWorkshop(1, false)
    }

    function clearWeWsGenres() {
        if ((weWsGenresOff || []).length === 0)
            return
        weWsGenresOff = []
        saveWallhavenConfig()
        fetchWeWorkshop(1, false)
    }

    function weWsGenreSummary(): string {
        const offList = weWsGenresOff || []
        if (offList.length === 0)
            return qsTr("Tags")
        if (offList.length === 1)
            return "−" + offList[0]
        return qsTr("Tags (−%1)").arg(offList.length)
    }

    function fetchWeWorkshop(page: int, append: bool) {
        if (!weInstalled) {
            weWsError = qsTr("Wallpaper Engine is not installed.")
            weWsLoading = false
            return
        }
        if (weSteamBridgePath === "" || !FileStore.exists(weSteamBridgePath)) {
            weWsError = qsTr("Steam Workshop bridge is preparing — click Refresh in a moment.")
            weWsLoading = false
            scanWallpaperEngine()
            return
        }

        if (weWsQueryProc.running) {
            weWsQueryProc.pendingFetch = { page: page, append: append }
            weWsLoading = true
            weWsError = ""
            return
        }
        weWsQueryProc.pendingFetch = null

        const reqId = ++weWsReqId
        weWsLoading = true
        weWsError = ""
        if (!append) {
            tabScrollY["we:workshop"] = 0
            tabSelectedId["we:workshop"] = ""
            resetTabScrollRequested("we:workshop")
        }

        const qTrim = String(weWsQuery || "").trim()
        // Direct Steam profile URL jump -> browse all by that author
        const profileMatch = qTrim.match(/steamcommunity\.com\/profiles\/(\d{17})/i)
        if (profileMatch) {
            weWsAuthorId = profileMatch[1]
            weWsAuthorName = ""
            weWsQuery = ""
        }
        // Direct Steam Workshop URL or numeric Workshop ID jump
        const urlMatch = weWsAuthorId === ""
            ? (qTrim.match(/filedetails\/\?id=(\d{6,})/i) || qTrim.match(/^(\d{7,12})$/))
            : null

        const args = [weSteamBridgePath, "--we-dir", weDir]
        if (urlMatch) {
            args.push("details", urlMatch[1])
            weWsQueryProc.appendMode = false
            weWsQueryProc.targetPage = 1
        } else {
            let effSort = weWsSort || "trend"
            if (weWsAuthorId !== "") {
                if (effSort !== "popular" && effSort !== "subscribed" && effSort !== "recent" && effSort !== "updated" && effSort !== "title")
                    effSort = "popular"
                args.push("query", "--author", weWsAuthorId, "--sort", effSort, "--page", `${Math.max(1, page)}`)
            } else {
                if (qTrim !== "" && effSort === "trend")
                    effSort = "search"
                args.push("query", "--sort", effSort, "--page", `${Math.max(1, page)}`)
                if (effSort === "trend")
                    args.push("--trend-days", `${weWsTrendDays}`)
                if (qTrim !== "")
                    args.push("--q", qTrim)
            }
            if (weWsTypeMask !== "1111") {
                const activeTypes = []
                for (let ti = 0; ti < weWsTypeNames.length; ti++) {
                    if (weWsTypeBit(ti))
                        activeTypes.push(weWsTypeNames[ti])
                }
                if (activeTypes.length === 1)
                    args.push("--req-tag", activeTypes[0])
                else if (activeTypes.length > 1 && activeTypes.length < 4)
                    args.push("--req-group", activeTypes.join("|"))
            }
            const gOff = weWsGenresOff || []
            for (let gi = 0; gi < gOff.length; gi++)
                args.push("--excl-tag", gOff[gi])
            if (weWsResolution !== "") {
                if (weWsResolution.includes("|"))
                    args.push("--req-group", weWsResolution)
                else
                    args.push("--req-tag", weWsResolution)
            }
            if (weWsApprovedOnly)
                args.push("--req-tag", "Approved")
            if (weWsAudioOnly)
                args.push("--req-tag", "Audio responsive")
            if (weWsCustomizableOnly)
                args.push("--req-tag", "Customizable")

            const ageE = weWsAgeBit(0)
            const ageQ = weWsAgeBit(1)
            const ageM = weWsAgeBit(2)
            if (ageE && ageQ && ageM) {
                // All ages enabled
            } else if (ageE && ageQ && !ageM) {
                args.push("--excl-tag", "Mature")
            } else if (ageE && !ageQ && ageM) {
                args.push("--excl-tag", "Questionable")
            } else if (ageE && !ageQ && !ageM) {
                args.push("--excl-tag", "Questionable", "--excl-tag", "Mature")
            } else if (!ageE && ageQ && !ageM) {
                args.push("--req-tag", "Questionable", "--excl-tag", "Mature")
            } else if (!ageE && !ageQ && ageM) {
                args.push("--req-tag", "Mature")
            } else if (!ageE && ageQ && ageM) {
                args.push("--req-group", "Questionable|Mature")
            }
            weWsQueryProc.appendMode = append
            weWsQueryProc.targetPage = Math.max(1, page)
        }

        weWsQueryProc.reqId = reqId
        weWsQueryProc.reqSig = weWsQuerySig()
        weWsQueryProc.command = args
        weWsQueryProc.run()
    }

    function subscribeWeWorkshop(wsId: string, autoApply: bool) {
        const id = String(wsId || "").trim()
        if (id === "" || weSteamBridgePath === "")
            return
        if (autoApply)
            weWsAutoApplyId = id
        if (weWsActionProc.running || weWsBatchQueue.length > 0) {
            // Queue cleanly instead of colliding with an in-flight Steam subscribe/unsubscribe call
            const alreadyQueued = (weWsActionProc.running && weWsActionProc.targetId === id && weWsActionProc.actionType === "subscribe")
                || weWsBatchQueue.some(q => (typeof q === "string" ? q : q.id) === id && (typeof q === "string" ? weWsBatchAction : q.action) === "subscribe")
            if (alreadyQueued)
                return
            weWsBatchQueue = weWsBatchQueue.concat([{ id: id, action: "subscribe" }])
            weWsBatchTotal = Math.max(weWsBatchTotal, weWsBatchDone + weWsBatchQueue.length + (weWsActionProc.running ? 1 : 0))
            showToast(qsTr("Queued for download (%1 in queue)").arg(weWsBatchQueue.length))
            if (!weWsActionProc.running)
                drainWeWsBatch()
            return
        }
        updateWeWsStateEntry(id, { busyAction: "subscribe" })
        weWsActionProc.actionType = "subscribe"
        weWsActionProc.targetId = id
        weWsActionProc.command = [weSteamBridgePath, "--we-dir", weDir, "subscribe", id]
        weWsActionProc.run()
        showToast(autoApply ? qsTr("Subscribing & downloading…") : qsTr("Subscribing on Steam…"))
    }

    function unsubscribeWeWorkshop(wsId: string) {
        const id = String(wsId || "").trim()
        if (id === "" || weSteamBridgePath === "")
            return
        if (weWsAutoApplyId === id)
            weWsAutoApplyId = ""
        removeWeWsPollingId(id)
        cancelQueuedWeSubscribe(id)
        if (weWsActionProc.running || weWsBatchQueue.length > 0) {
            const alreadyQueued = (weWsActionProc.running && weWsActionProc.targetId === id && weWsActionProc.actionType === "unsubscribe")
                || weWsBatchQueue.some(q => (typeof q === "string" ? q : q.id) === id && (typeof q === "string" ? weWsBatchAction : q.action) === "unsubscribe")
            if (alreadyQueued)
                return
            weWsBatchQueue = weWsBatchQueue.concat([{ id: id, action: "unsubscribe" }])
            weWsBatchTotal = Math.max(weWsBatchTotal, weWsBatchDone + weWsBatchQueue.length + (weWsActionProc.running ? 1 : 0))
            showToast(qsTr("Queued unsubscribe…"))
            if (!weWsActionProc.running)
                drainWeWsBatch()
            return
        }
        updateWeWsStateEntry(id, { busyAction: "unsubscribe" })
        weWsActionProc.actionType = "unsubscribe"
        weWsActionProc.targetId = id
        weWsActionProc.command = [weSteamBridgePath, "--we-dir", weDir, "unsubscribe", id]
        weWsActionProc.run()
        showToast(qsTr("Unsubscribing…"))
    }

    function pollWeWorkshopDownloads() {
        if (weWsPollingIds.length === 0 || weSteamBridgePath === "" || weWsStatusProc.running)
            return
        weWsStatusProc.command = [weSteamBridgePath, "--we-dir", weDir, "status", "--kick", weWsPollingIds.join(",")]
        weWsStatusProc.run()
    }

    function weSendControlRaw(cmd: string, silent: bool) {
        if (!weInstalled || !cmd)
            return
        weControlQueue.push({ cmd: cmd, silent: !!silent })
        wePumpControlQueue()
    }

    function wePumpControlQueue() {
        if (weControlProc.running || weControlQueue.length === 0)
            return
        const next = weControlQueue.shift()
        weControlProc.lastCmd = next.silent ? "" : next.cmd
        if (weSteamBridgePath !== "" && weExePath !== "" && FileStore.exists(weSteamBridgePath)) {
            weControlProc.command = [weSteamBridgePath, "--we-exe", weExePath, "control", next.cmd]
            weControlProc.run()
            return
        }
        const script = widgetFile("wallpaper-engine.ps1")
        if (script === "")
            return
        weControlProc.command = ["powershell", "-NoProfile", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass", "-File", script, "-Control", next.cmd]
        weControlProc.run()
    }

    function weSendControl(cmd: string) {
        if (!weInstalled || !cmd)
            return
        if (cmd === "pause") wePaused = true
        else if (cmd === "play") wePaused = false
        else if (cmd === "mute") weMuted = true
        else if (cmd === "unmute") weMuted = false
        saveWePlaybackState()
        weSendControlRaw(cmd, false)
    }

    // WE runtime state (mute/pause) dies with its process and its startup
    // property values come from its own config, ignoring YASB's overrides.
    // Push the persisted state back whenever a wallpaper becomes active
    // outside YASB's own apply path: first scan after boot (WE autostarts
    // first) and external switches seen by later scans.
    function scheduleWeRestore() {
        if (!weInstalled || !weActive || weActiveProjectPath === "")
            return
        weRestoreTimer.restorePath = weActiveProjectPath
        weRestoreTimer.attemptsLeft = 3
        weRestoreTimer.restart()
    }

    function weRestoreAttempt(restorePath: string) {
        if (!weInstalled || !weRunning || !weActive)
            return
        weSendControlRaw(wePaused ? "pause" : "play", true)
        weSendControlRaw(weMuted ? "mute" : "unmute", true)
        if (restorePath !== "" && restorePath === weActiveProjectPath) {
            const ov = wePropsOverrides[normalizePath(restorePath)]
            if (ov && Object.keys(ov).length > 0) {
                wePendingPropsPatch = Object.assign({}, ov, wePendingPropsPatch)
                flushWePendingProperties()
            }
        }
    }

    function weRgbToHex(rgbStr: string): string {
        const parts = String(rgbStr || "0 0 0").trim().split(/\s+/)
        const c = idx => {
            const v = parseFloat(parts[idx])
            const n = isNaN(v) ? 0 : Math.max(0, Math.min(255, Math.round((v <= 1.001 ? v * 255 : v))))
            const h = n.toString(16)
            return h.length < 2 ? "0" + h : h
        }
        return "#" + c(0) + c(1) + c(2)
    }

    function weHexToRgb(hexStr: string): string {
        const clean = String(hexStr || "").replace(/^#/, "").trim()
        if (!/^[0-9a-fA-F]{6}$/.test(clean))
            return ""
        const r = (parseInt(clean.slice(0, 2), 16) / 255.0).toFixed(4)
        const g = (parseInt(clean.slice(2, 4), 16) / 255.0).toFixed(4)
        const b = (parseInt(clean.slice(4, 6), 16) / 255.0).toFixed(4)
        return `${r} ${g} ${b}`
    }

    function weEvalCondition(condStr: string, vals: var): bool {
        const raw = String(condStr || "").trim()
        if (raw === "")
            return true
        try {
            const expr = raw.replace(/([A-Za-z0-9_]+)\.value/g, (_, key) => {
                const v = vals ? vals[key] : undefined
                return JSON.stringify(v === undefined ? false : v)
            })
            return !!Function('"use strict"; return (' + expr + ');')()
        } catch (e) {
            return true
        }
    }

    function weFetchProperties(projectPath: string) {
        const p = String(projectPath || "").trim()
        if (p === "" || !weInstalled) {
            wePropsPendingPath = ""
            wePropsProjectPath = ""
            wePropsCustom = []
            wePropsBuiltin = []
            wePropsValues = ({})
            wePropsLoading = false
            return
        }
        // Already loaded for this wallpaper: reopening the preview/drawer
        // must not reload (values stay live via weUpdateProperty/weResetProperties)
        if (p === wePropsLoadedFor && !wePropsLoading) {
            wePropsProjectPath = p
            return
        }
        // A fetch is already running: queue the latest path instead of
        // calling run() over it, which would drop both results and leave
        // wePropsLoading stuck on true ("Loading wallpaper properties…")
        if (wePropsLoadProc.running) {
            wePropsPendingPath = p
            wePropsProjectPath = p
            wePropsLoading = true
            return
        }
        const script = widgetFile("wallpaper-engine.ps1")
        if (script === "") {
            wePropsLoading = false
            return
        }
        wePropsProjectPath = p
        wePropsLoading = true
        wePropsLoadProc.targetPath = p
        wePropsLoadProc.command = ["powershell", "-NoProfile", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass", "-File", script, "-GetProperties", p]
        wePropsLoadProc.run()
    }

    function loadWePropsOverrides() {
        try {
            const raw = FileStore.read(wePropsOverridesPath)
            if (!raw)
                return
            const parsed = JSON.parse(raw)
            if (parsed && typeof parsed === "object" && !Array.isArray(parsed))
                wePropsOverrides = parsed
        } catch (e) {}
    }

    function saveWePropsOverrides() {
        try {
            FileStore.write(wePropsOverridesPath, JSON.stringify(wePropsOverrides))
        } catch (e) {}
    }

    function weUpdateProperty(key: string, val: var, immediate: bool) {
        if (!key)
            return
        const nextVals = Object.assign({}, wePropsValues)
        nextVals[key] = val
        wePropsValues = nextVals
        wePropsRev++

        // Persist per-wallpaper override locally so tweaks survive closing the UI & wallpaper switches
        const projKey = normalizePath(wePropsProjectPath)
        if (projKey !== "") {
            const nextOv = Object.assign({}, wePropsOverrides)
            const entry = Object.assign({}, nextOv[projKey] || {})
            entry[key] = val
            nextOv[projKey] = entry
            wePropsOverrides = nextOv
            saveWePropsOverrides()
        }

        const nextPatch = Object.assign({}, wePendingPropsPatch)
        nextPatch[key] = val
        wePendingPropsPatch = nextPatch

        if (immediate) {
            wePropsApplyTimer.stop()
            flushWePendingProperties()
        } else {
            wePropsApplyTimer.restart()
        }
    }

    function toBase64Utf8(str: string): string {
        const s = unescape(encodeURIComponent(String(str || "")))
        const chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
        let out = ""
        for (let i = 0; i < s.length; i += 3) {
            const b0 = s.charCodeAt(i) & 0xff
            const has1 = i + 1 < s.length
            const has2 = i + 2 < s.length
            const b1 = has1 ? (s.charCodeAt(i + 1) & 0xff) : 0
            const b2 = has2 ? (s.charCodeAt(i + 2) & 0xff) : 0
            const tri = (b0 << 16) | (b1 << 8) | b2
            out += chars[(tri >> 18) & 0x3f]
                + chars[(tri >> 12) & 0x3f]
                + (has1 ? chars[(tri >> 6) & 0x3f] : "=")
                + (has2 ? chars[tri & 0x3f] : "=")
        }
        return out
    }

    function flushWePendingProperties() {
        const keys = Object.keys(wePendingPropsPatch || {})
        if (keys.length === 0)
            return
        if (wePropsApplyProc.running) {
            wePropsApplyTimer.restart()
            return
        }
        const payload = "b64:" + toBase64Utf8(JSON.stringify(wePendingPropsPatch))
        wePendingPropsPatch = ({})
        if (weSteamBridgePath !== "" && weExePath !== "" && FileStore.exists(weSteamBridgePath)) {
            wePropsApplyProc.command = [weSteamBridgePath, "--we-exe", weExePath, "apply-props", payload]
            wePropsApplyProc.run()
            return
        }
        const script = widgetFile("wallpaper-engine.ps1")
        if (script === "")
            return
        wePropsApplyProc.command = [
            "powershell", "-NoProfile", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass",
            "-File", script, "-ApplyProperties", payload
        ]
        wePropsApplyProc.run()
    }

    function weResetProperties() {
        const nextVals = Object.assign({}, wePropsValues)
        const patch = {}
        const all = (wePropsCustom || []).concat(wePropsBuiltin || [])
        for (let i = 0; i < all.length; i++) {
            const p = all[i]
            if (!p || !p.key || p.type === "text")
                continue
            nextVals[p.key] = p.defaultValue
            patch[p.key] = p.defaultValue
        }
        wePropsValues = nextVals
        wePropsRev++
        const projKey = normalizePath(wePropsProjectPath)
        if (projKey !== "" && wePropsOverrides[projKey]) {
            const nextOv = Object.assign({}, wePropsOverrides)
            delete nextOv[projKey]
            wePropsOverrides = nextOv
            saveWePropsOverrides()
        }
        wePendingPropsPatch = Object.assign({}, wePendingPropsPatch, patch)
        flushWePendingProperties()
        showToast(qsTr("Reset wallpaper settings to defaults"))
    }

    function weSaveGlobalSettings(patch: var) {
        if (!weInstalled || weSavingGlobal)
            return
        const script = widgetFile("wallpaper-engine.ps1")
        if (script === "")
            return
        weSavingGlobal = true
        weGlobalSaveProc.command = [
            "powershell", "-NoProfile", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass",
            "-File", script, "-SetGlobalSettings", "b64:" + toBase64Utf8(JSON.stringify(patch))
        ]
        weGlobalSaveProc.run()
        showToast(qsTr("Applying Wallpaper Engine settings…"))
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

    // ── Lifecycle: hidden on bar, activated via right-edge 1s hover or Ctrl+Alt+W ──

    visible: false
    implicitWidth: 0
    implicitHeight: 0

    Component.onCompleted: {
        loadFavorites()
        loadFavoriteAuthors()
        loadFavoriteUploaders()
        loadFolders()
        loadWallhavenConfig()
        loadHidden()
        loadWePlaybackState()
        loadLastIntent()
        if (intentKind === "static")
            stopWeForStaticBoot()
        loadWePropsOverrides()
        scanWallpaperEngine()
        refreshLocalMtimes()
        syncCurrentPalette()
        Qt.callLater(createEdgeTrigger)
    }

    Component.onDestruction: {
        mediaCtrl.stopRelayNow()
        opened?.destroy()
        edgeTrigger?.destroy()
    }

    function createEdgeTrigger() {
        if (edgeTrigger)
            return
        const screen = wallpapers.Screen
        if (!screen || screen.width <= 0)
            return
        edgeTrigger = edgeTriggerComp.createObject(null, {
            targetScreen: screen
        }) as EdgeTrigger
    }

    function computeGalleryRect(screen: var): rect {
        const targetW = Math.max(1080, Math.min(2000, popupWidthPref || settings.pickerWidth))
        const w = Math.round(Math.min(targetW, Math.max(980, screen.width - 96)))
        const h = Math.round(Math.min(Math.max(760, Math.round(targetW * 0.64)), settings.pickerHeight, Math.max(620, screen.height - 76)))
        return Qt.rect(
            screen.virtualX + Math.round((screen.width - w) / 2),
            screen.virtualY + 32 + Math.max(10, Math.round((screen.height - 32 - h) / 2)),
            w,
            h
        )
    }

    function setPopupWidthPref(w: int) {
        popupWidthPref = Math.max(1080, Math.min(2000, w))
        saveWallhavenConfig()
        if (opened && wallpapers.Screen)
            opened.area = computeGalleryRect(wallpapers.Screen)
    }

    function openGallery() {
        if (galleryVisible)
            return
        library.refresh()
        scanWallpaperEngine()
        refreshLocalMtimes()
        if (lastTab === "hidden" || isTabHidden(lastTab))
            lastTab = firstVisibleTab()
        if (lastTab === "wallhaven" && whItems.length === 0 && !whLoading)
            fetchWallhaven(1, false)
        else if (lastTab === "booru" || lastTab === "pawchive")
            mediaCtrl.activateTab(lastTab)
        const screen = wallpapers.Screen
        const rect = computeGalleryRect(screen)
        if (opened) {
            opened.screenName = screen.name
            opened.area = rect
            opened.present()
            return
        }
        opened = gallery.createObject(null, {
            screenName: screen.name,
            area: rect
        }) as Gallery
    }

    function toggleGallery() {
        if (galleryVisible) {
            opened.dismiss()
            return
        }
        openGallery()
    }

    MediaController {
        id: mediaCtrl

        theme: wallpapers.theme
        hostVisible: wallpapers.galleryVisible
        wallpaperCacheDir: wallpapers.whCacheDir
        onApplyWallpaperRequested: path => {
            if (wallpapers.applyLocalStaticFile(path, -1)) {
                wallpapers.showToast(qsTr("Applied as desktop wallpaper"))
                mediaCtrl.showToastStyled(qsTr("✓ Applied as desktop wallpaper"), "success")
            } else {
                mediaCtrl.showToastStyled(qsTr("Failed to apply wallpaper"), "error")
            }
        }
    }

    WallpaperLibrary {
        id: library

        folders: wallpapers.effectiveFolders
        transition: wallpapers.activeTransition
        transitionDuration: wallpapers.activeTransitionDuration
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

    Timer {
        id: toastClearTimer

        interval: 2600
        onTriggered: wallpapers.whStatusToast = ""
    }

    // Detect external wallpaper switches or Steam Workshop subscription changes while viewing WE tab
    Timer {
        id: weWatchTimer

        interval: 4000
        repeat: true
        running: wallpapers.galleryVisible && wallpapers.weInstalled && wallpapers.weConfigPath !== ""
            && (!wallpapers.opened || wallpapers.opened.activeTab === "we")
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
        id: whCacheCleanProc

        timeout: 8000
    }

    Process {
        id: whDownloadProc

        property string targetWhId: ""
        property string targetDest: ""
        property string targetMode: ""
        property int targetScreen: -1

        timeout: 60000
        onFailed: {
            wallpapers.whDownloading = false
            wallpapers.whDownloadingId = ""
            wallpapers.whDownloadMode = ""
            if (wallpapers.whBatchSaveQueue.length > 0 || wallpapers.whBatchSaveTotal > 0) {
                wallpapers.whBatchSaveDone++
                wallpapers.drainWhBatchSave()
            } else {
                wallpapers.showToast(qsTr("Download failed"))
            }
        }
        onFinished: {
            const dest = targetDest
            const mode = targetMode
            const scr = targetScreen
            wallpapers.whDownloading = false
            wallpapers.whDownloadingId = ""
            wallpapers.whDownloadMode = ""
            if (!FileStore.exists(dest)) {
                if (wallpapers.whBatchSaveQueue.length > 0 || wallpapers.whBatchSaveTotal > 0) {
                    wallpapers.whBatchSaveDone++
                    wallpapers.drainWhBatchSave()
                } else {
                    wallpapers.showToast(qsTr("Download failed"))
                }
                return
            }
            if (mode === "save") {
                wallpapers.savedRev++
                if (wallpapers.whBatchSaveTotal > 0) {
                    wallpapers.whBatchSaveDone++
                    wallpapers.drainWhBatchSave()
                } else {
                    library.refresh()
                    wallpapers.refreshLocalMtimes()
                    wallpapers.showToast(qsTr("Saved to Gallery"))
                }
            } else {
                wallpapers.applyLocalStaticFile(dest, scr)
                if (wallpapers.whBatchSaveQueue.length > 0)
                    wallpapers.drainWhBatchSave()
            }
        }
    }

    Process {
        id: localMtimeProc

        format: "json"
        timeout: 10000
        onFinished: {
            const d = localMtimeProc.data
            if (d && d.ok && d.mtimes && typeof d.mtimes === "object") {
                wallpapers.localMtimeMap = d.mtimes
                wallpapers.localMtimeRev++
            }
        }
    }

    Process {
        id: weScanProc

        format: "json"
        timeout: 15000
        onFailed: {
            wallpapers.weScanning = false
            console.warn("wallpaper-engine.ps1 -Scan", weScanProc.error)
            if (!wallpapers.weBootSettled && wallpapers.weBootScanRetries < wallpapers.bootMaxRetries()) {
                wallpapers.weBootScanRetries++
                weBootRescanTimer.restart()
            }
        }
        onFinished: {
            wallpapers.weScanning = false
            const d = weScanProc.data
            if (!d || typeof d !== "object")
                return
            wallpapers.weInstalled = !!d.installed
            wallpapers.weRunning = !!d.running
            wallpapers.weActive = !!d.active
            wallpapers.weSteamRunning = !!d.steamRunning
            wallpapers.weDir = d.weDir || ""
            wallpapers.weExePath = d.exePath || ""
            wallpapers.weSteamBridgePath = d.steamBridgePath || ""
            wallpapers.weConfigPath = d.configPath || ""
            wallpapers.weWorkshopCachePath = d.workshopCachePath || ""
            wallpapers.weSubscriptionsPath = d.subscriptionsPath || ""
            wallpapers.weActiveProjectPath = d.activeProjectPath || ""
            wallpapers.weActivePreviewPath = d.activePreviewPath || ""
            wallpapers.weWorkshopCount = d.workshopCount || 0
            wallpapers.weDefaultCount = d.defaultCount || 0
            if (d.globalSettings && typeof d.globalSettings === "object")
                wallpapers.weGlobalSettings = Object.assign({}, wallpapers.weGlobalSettings, d.globalSettings)
            wallpapers.weItems = wallpapers.toJsArray(d.items)
            wallpapers.stateRev++
            if (wallpapers.weConfigPath !== "") {
                const seenNow = wallpapers.extractWeSelectedFile(FileStore.read(wallpapers.weConfigPath))
                if (wallpapers.lastSeenWeFile !== "" && seenNow !== "" && seenNow !== wallpapers.lastSeenWeFile)
                    paletteSyncTimer.restart()
                wallpapers.lastSeenWeFile = seenNow
            }
            wallpapers.lastSeenWeSubSig = wallpapers.readWeSubscriptionSig()
            // Boot/external-switch restore: push persisted mute/pause and
            // per-wallpaper overrides once WE is actually rendering (it may
            // autostart after YASB, hence bounded re-scans until it settles).
            if (!wallpapers.weBootSettled && wallpapers.intentKind === "static" && wallpapers.weActive) {
                // WE autostarted ahead of this scan and grabbed the desktop
                // over the user's last static choice: undo it instead of
                // restoring WE mute/pause onto a wallpaper that should not
                // be showing at all.
                wallpapers.weBootSettled = true
                wallpapers.weBootScanRetries = 0
                wallpapers.enforceStaticIntentAtBoot()
            } else if (wallpapers.weActive && wallpapers.weActiveProjectPath !== "") {
                const firstBootSettle = !wallpapers.weBootSettled
                wallpapers.weBootSettled = true
                wallpapers.weBootScanRetries = 0
                if (firstBootSettle && wallpapers.intentKind === "")
                    wallpapers.saveLastIntent("we", wallpapers.weActiveProjectPath)
                if (wallpapers.weActiveProjectPath !== wallpapers.weSeenActivePath) {
                    wallpapers.weSeenActivePath = wallpapers.weActiveProjectPath
                    wallpapers.scheduleWeRestore()
                }
            } else if (wallpapers.weInstalled && !wallpapers.weBootSettled && wallpapers.weBootScanRetries < wallpapers.bootMaxRetries()) {
                wallpapers.weBootScanRetries++
                weBootRescanTimer.restart()
            } else if (!wallpapers.weBootSettled) {
                // Boot retries exhausted with WE nowhere to be seen: settle
                // and, on first ever run, seed the intent from whatever
                // static wallpaper Windows currently has so later boots
                // enforce correctly.
                wallpapers.weBootSettled = true
                wallpapers.weBootScanRetries = 0
                if (wallpapers.intentKind === "") {
                    const scrName = wallpapers.Screen ? wallpapers.Screen.name : ""
                    const idx = library.currentIndex(scrName)
                    if (idx >= 0 && idx < library.images.length) {
                        wallpapers.saveLastIntent("static", library.images[idx].path)
                    } else {
                        // YASB core records the last static it set here; a
                        // Wallhaven cache file may not be in the gallery
                        // folders, so library.currentIndex can miss it.
                        const coreStatic = String(FileStore.read(wallpapers.dataStore.file("static_wallpaper.txt")) || "").trim()
                        if (coreStatic !== "" && FileStore.exists(coreStatic))
                            wallpapers.saveLastIntent("static", coreStatic)
                    }
                }
                // Retries exhausted with WE up but never active (tray-only
                // or an undetected loading window): still enforce a static
                // intent once, instead of settling with WE left running.
                if (wallpapers.intentKind === "static" && wallpapers.weRunning)
                    wallpapers.enforceStaticIntentAtBoot()
            }
            // Downloads-panel "Apply" on a just-finished download whose scan
            // was stale: consume the queued auto-apply once the item appears
            if (wallpapers.weWsAutoApplyId !== "") {
                const autoInst = wallpapers.findInstalledWeByWorkshopId(wallpapers.weWsAutoApplyId)
                if (autoInst) {
                    wallpapers.weWsAutoApplyId = ""
                    wallpapers.applyWeWallpaper(autoInst, -1)
                }
            }
            // If user opened Workshop sub-tab before bridge finished compiling, trigger fetch now
            if (wallpapers.weSubTab === "workshop" && wallpapers.weWsItems.length === 0 && !wallpapers.weWsLoading && wallpapers.weSteamBridgePath !== "" && wallpapers.galleryVisible)
                wallpapers.fetchWeWorkshop(1, false)
            if (wallpapers.weSteamBridgePath !== "" && wallpapers.opened && wallpapers.galleryVisible)
                wallpapers.opened.refreshSelectedAuthor()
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
            } else {
                wallpapers.weClosePreviewAfterApply = false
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
                if (d.activeProjectPath) {
                    wallpapers.weSeenActivePath = d.activeProjectPath
                    wallpapers.weBootSettled = true
                    wallpapers.weBootScanRetries = 0
                }
                wallpapers.refreshThemePalette()
                // Re-apply saved per-wallpaper Matter property overrides once WE finishes loading the scene
                if (d.activeProjectPath) {
                    const ov = wallpapers.wePropsOverrides[wallpapers.normalizePath(d.activeProjectPath)]
                    if (ov && Object.keys(ov).length > 0) {
                        weReapplyOverridesTimer.pendingOverrides = ov
                        weReapplyOverridesTimer.restart()
                    }
                }
            }
            if (wallpapers.pendingWeApply) {
                const next = wallpapers.pendingWeApply
                wallpapers.pendingWeApply = null
                wallpapers.applyWeWallpaper(next.item, next.screen)
            } else if (d && d.ok && wallpapers.weClosePreviewAfterApply) {
                // Download-finish auto-apply landed: close the preview popup
                wallpapers.weClosePreviewAfterApply = false
                wallpapers.opened?.dismiss()
            }
        }
    }

    Process {
        id: weCloseProc

        property bool syncAfter: false
        property bool closedAll: true
        property bool autostartOffAfter: false
        property string staticAfterClose: ""

        format: "json"
        timeout: 8000
        onFailed: {
            console.warn("wallpaper-engine.ps1 -Close", weCloseProc.error)
            if (autostartOffAfter) {
                autostartOffAfter = false
                wallpapers.setWeAutostart(false)
            }
            if (staticAfterClose !== "") {
                const p = staticAfterClose
                staticAfterClose = ""
                wallpapers.setStaticStraight(p)
            }
        }
        onFinished: {
            if (closedAll) {
                wallpapers.weActive = false
                wallpapers.weActiveProjectPath = ""
                wallpapers.weActivePreviewPath = ""
                wallpapers.stateRev++
            }
            if (syncAfter)
                wallpapers.syncCurrentPalette()
            if (autostartOffAfter) {
                autostartOffAfter = false
                wallpapers.setWeAutostart(false)
            }
            if (staticAfterClose !== "") {
                const p = staticAfterClose
                staticAfterClose = ""
                // Skip the straight-set when WE wasn't even running:
                // the registry static is already showing.
                const d = weCloseProc.data
                if (!d || d.closed !== false)
                    wallpapers.setStaticStraight(p)
            }
        }
    }

    Process {
        id: weAutostartProc

        format: "json"
        timeout: 20000
        onFailed: console.warn("wallpaper-engine.ps1 -SetAutostart", weAutostartProc.error)
        onFinished: {
            const d = weAutostartProc.data
            if (d && d.ok && d.settings && typeof d.settings.autostart !== "undefined")
                wallpapers.weGlobalSettings = Object.assign({}, wallpapers.weGlobalSettings, { autostart: !!d.settings.autostart })
            else if (d && !d.ok)
                console.warn("wallpaper-engine.ps1 -SetAutostart", d.error || "failed")
        }
    }

    Process {
        id: weStaticSetProc

        format: "json"
        timeout: 15000
        onFailed: console.warn("wallpaper-engine.ps1 -SetStatic", weStaticSetProc.error)
        onFinished: {
            const d = weStaticSetProc.data
            if (d && d.ok)
                wallpapers.syncCurrentPalette()
        }
    }

    Timer {
        id: weWsPollTimer

        interval: 1400
        repeat: true
        onTriggered: wallpapers.pollWeWorkshopDownloads()
    }

    Timer {
        id: wePropsApplyTimer

        interval: 65
        onTriggered: wallpapers.flushWePendingProperties()
    }

    Timer {
        id: weReapplyOverridesTimer

        property var pendingOverrides: null

        interval: 600
        onTriggered: {
            if (!pendingOverrides)
                return
            wallpapers.wePendingPropsPatch = Object.assign({}, pendingOverrides, wallpapers.wePendingPropsPatch)
            pendingOverrides = null
            wallpapers.flushWePendingProperties()
        }
    }

    // Re-sends persisted mute/pause + per-wallpaper property overrides to WE.
    // WE loads its own saved properties at startup, so boot (WE autostarts
    // first) and external wallpaper switches need YASB to push its state
    // again; attempts repeat because a still-loading scene can drop early
    // applyProperties calls.
    Timer {
        id: weRestoreTimer

        property string restorePath: ""
        property int attemptsLeft: 0

        interval: 1600
        repeat: true
        onTriggered: {
            if (attemptsLeft <= 0) {
                stop()
                return
            }
            attemptsLeft--
            wallpapers.weRestoreAttempt(restorePath)
            if (attemptsLeft <= 0)
                stop()
        }
    }

    Timer {
        id: weBootRescanTimer

        interval: 3500
        onTriggered: wallpapers.scanWallpaperEngine()
    }

    Process {
        id: weWsQueryProc

        property int reqId: 0
        property string reqSig: ""
        property bool appendMode: false
        property int targetPage: 1
        property var pendingFetch: null

        format: "json"
        timeout: 28000
        onFailed: {
            if (weWsQueryProc.pendingFetch !== null) {
                const pf = weWsQueryProc.pendingFetch
                weWsQueryProc.pendingFetch = null
                wallpapers.fetchWeWorkshop(pf.page, pf.append)
                return
            }
            if (reqId !== wallpapers.weWsReqId)
                return
            wallpapers.weWsLoading = false
            wallpapers.weWsError = qsTr("Steam Workshop query failed — ensure Steam is running.")
        }
        onFinished: {
            if (weWsQueryProc.pendingFetch !== null) {
                const pf = weWsQueryProc.pendingFetch
                weWsQueryProc.pendingFetch = null
                wallpapers.fetchWeWorkshop(pf.page, pf.append)
                return
            }
            if (reqId !== wallpapers.weWsReqId)
                return
            wallpapers.weWsLoading = false
            const d = weWsQueryProc.data
            if (!d || typeof d !== "object") {
                wallpapers.weWsError = qsTr("Empty response from Steam Workshop.")
                return
            }
            if (!d.ok) {
                wallpapers.weWsError = d.error || qsTr("Steam Workshop unavailable.")
                if (!appendMode)
                    wallpapers.weWsItems = []
                return
            }
            const rawList = wallpapers.toJsArray(d.items)
            const mapped = []
            const nextStateMap = Object.assign({}, wallpapers.weWsStateMap)
            const nextAuthorCache = Object.assign({}, wallpapers.weAuthorCache)
            let authorCacheDirty = false
            for (let i = 0; i < rawList.length; i++) {
                const it = rawList[i]
                if (!it || !it.id)
                    continue
                const wsId = String(it.id)
                const prevUrl = String(it.previewUrl || "")
                const itemObj = {
                    kind: "we_workshop",
                    id: "wews:" + wsId,
                    wsId: wsId,
                    norm: "wews:" + wsId,
                    title: it.title || ("Workshop #" + wsId),
                    description: it.description || "",
                    thumbUrl: wallpapers.weSteamThumbUrl(prevUrl),
                    fullUrl: prevUrl,
                    url: "https://steamcommunity.com/sharedfiles/filedetails/?id=" + wsId,
                    weType: (it.type || "scene").toLowerCase(),
                    rating: it.rating || "Everyone",
                    resolution: it.resolution || "",
                    tags: wallpapers.toJsArray(it.tags),
                    fileSize: it.fileSize || 0,
                    votesUp: it.votesUp || 0,
                    votesDown: it.votesDown || 0,
                    score: it.score || 0,
                    subscriptions: it.subscriptions || 0,
                    favorites: it.favorites || 0,
                    created: it.created || 0,
                    updated: it.updated || 0,
                    authorSteamId: it.authorSteamId || "",
                    authorName: it.authorName || "",
                    folder: "Wallpaper Engine Workshop",
                    previewIsGif: false
                }
                if (it.authorSteamId && it.authorName) {
                    const cleanSid = String(it.authorSteamId).trim()
                    const prevA = nextAuthorCache["steam:" + cleanSid] || nextAuthorCache["ws:" + wsId] || {}
                    const entry = {
                        authorSteamId: cleanSid,
                        authorName: String(it.authorName),
                        authorCount: typeof prevA.authorCount === "number" ? prevA.authorCount : -1
                    }
                    nextAuthorCache["steam:" + cleanSid] = entry
                    nextAuthorCache["ws:" + wsId] = entry
                    authorCacheDirty = true
                }
                wallpapers.weWsMetaCache[wsId] = {
                    title: itemObj.title,
                    thumbUrl: itemObj.thumbUrl || itemObj.fullUrl || "",
                    fileSize: itemObj.fileSize || 0,
                    authorName: itemObj.authorName || ""
                }
                mapped.push(itemObj)
                nextStateMap[wsId] = {
                    subscribed: !!it.subscribed,
                    installed: !!it.installed,
                    downloading: !!it.downloading,
                    downloadPending: !!it.downloadPending,
                    needsUpdate: !!it.needsUpdate,
                    progress: typeof it.progress === "number" ? it.progress : (it.installed ? 1 : 0),
                    bytesDownloaded: it.bytesDownloaded || 0,
                    bytesTotal: it.bytesTotal || 0,
                    installFolder: it.installFolder || "",
                    busyAction: ""
                }
                if (it.downloading || it.downloadPending) {
                    wallpapers.addWeWsPollingId(wsId)
                }
            }
            if (authorCacheDirty) {
                wallpapers.weAuthorCache = nextAuthorCache
                wallpapers.weAuthorRev++
            }
            wallpapers.weWsStateMap = nextStateMap
            wallpapers.weWsStateRev++
            wallpapers.weWsPage = d.page || targetPage
            wallpapers.weWsHasMore = !!d.hasMore
            wallpapers.weWsTotal = d.totalMatching || mapped.length
            if (d.authorSteamId) {
                if (d.authorName && String(d.authorName).trim() !== "")
                    wallpapers.weWsAuthorName = String(d.authorName).trim()
                wallpapers.cacheWeAuthorEntry(d.authorSteamId, "", d.authorName || wallpapers.weWsAuthorName, d.totalMatching || mapped.length)
            }
            if (appendMode) {
                const seen = {}
                const merged = []
                for (const ex of wallpapers.weWsItems) {
                    seen[ex.id] = true
                    merged.push(ex)
                }
                for (const nw of mapped) {
                    if (!seen[nw.id]) {
                        seen[nw.id] = true
                        merged.push(nw)
                    }
                }
                wallpapers.weWsItems = merged
            } else {
                wallpapers.weWsItems = mapped
            }
            wallpapers.weWsLoadedSig = reqSig
            wallpapers.weWsQueryLoaded(reqSig)
        }
    }

    Process {
        id: weAuthorInfoProc

        property string targetWid: ""
        property bool autoBrowse: false
        property bool autoFav: false

        format: "json"
        timeout: 15000
        onFailed: {
            const pend = wallpapers.weAuthorPending
            wallpapers.weAuthorPending = null
            if (pend)
                wallpapers.fetchWeAuthorInfo(pend.sid, pend.wid, pend.autoBrowse, !!pend.autoFav)
        }
        onFinished: {
            const d = weAuthorInfoProc.data
            if (d && d.ok && d.authorSteamId) {
                const cnt = typeof d.authorCount === "number" ? d.authorCount : -1
                wallpapers.cacheWeAuthorEntry(d.authorSteamId, d.wsId || targetWid, d.authorName || "", cnt)
                if (autoFav)
                    wallpapers.toggleFavoriteAuthor(d.authorSteamId, d.authorName || "", cnt)
                if (autoBrowse && wallpapers.opened)
                    wallpapers.opened.browseWeAuthor(d.authorSteamId, d.authorName || "")
            }
            const pend = wallpapers.weAuthorPending
            wallpapers.weAuthorPending = null
            if (pend)
                wallpapers.fetchWeAuthorInfo(pend.sid, pend.wid, pend.autoBrowse, !!pend.autoFav)
        }
    }

    Process {
        id: weWsActionProc

        property string actionType: ""
        property string targetId: ""

        format: "json"
        timeout: 22000
        onFailed: {
            wallpapers.updateWeWsStateEntry(targetId, { busyAction: "" })
            if (wallpapers.weWsBatchTotal > 0 || wallpapers.weWsBatchQueue.length > 0) {
                wallpapers.weWsBatchDone++
                wallpapers.drainWeWsBatch()
            } else {
                wallpapers.showToast(qsTr("Steam Workshop action failed — ensure Steam is running"))
            }
        }
        onFinished: {
            const d = weWsActionProc.data
            if (!d || !d.ok) {
                wallpapers.updateWeWsStateEntry(targetId, { busyAction: "" })
                if (wallpapers.weWsBatchTotal > 0 || wallpapers.weWsBatchQueue.length > 0) {
                    wallpapers.weWsBatchDone++
                    wallpapers.drainWeWsBatch()
                } else {
                    wallpapers.showToast((d && d.error) ? d.error : qsTr("Steam Workshop action failed"))
                }
                return
            }
            const id = String(d.id || targetId)
            const isReadyNow = !!d.installed && !d.needsUpdate && !d.downloading && !d.downloadPending
            wallpapers.updateWeWsStateEntry(id, {
                subscribed: !!d.subscribed,
                installed: !!d.installed,
                downloading: !!d.downloading,
                downloadPending: !!d.downloadPending,
                needsUpdate: !!d.needsUpdate,
                progress: typeof d.progress === "number" ? d.progress : (d.installed ? 1 : 0),
                bytesDownloaded: d.bytesDownloaded || 0,
                bytesTotal: d.bytesTotal || 0,
                installFolder: d.installFolder || "",
                busyAction: ""
            })
            if (wallpapers.weWsBatchTotal > 0 || wallpapers.weWsBatchQueue.length > 0) {
                if (actionType === "subscribe" && !isReadyNow)
                    wallpapers.addWeWsPollingId(id)
                wallpapers.weWsBatchDone++
                wallpapers.drainWeWsBatch()
                return
            }
            if (actionType === "subscribe") {
                if (isReadyNow) {
                    wallpapers.showToast(qsTr("Subscribed & ready"))
                    wallpapers.scanWallpaperEngine()
                    if (wallpapers.weWsAutoApplyId === id) {
                        const inst = wallpapers.findInstalledWeByWorkshopId(id)
                        if (inst) {
                            wallpapers.weWsAutoApplyId = ""
                            wallpapers.applyWeWallpaper(inst, -1)
                        }
                    }
                } else {
                    wallpapers.addWeWsPollingId(id)
                    wallpapers.showToast(qsTr("Subscribed — downloading via Steam…"))
                }
            } else if (actionType === "unsubscribe") {
                wallpapers.showToast(qsTr("Unsubscribed from Workshop"))
                // Delay slightly so Steam flushes subscriptions.vdf before rescan
                weRescanDelayTimer.restart()
            }
        }
    }

    Timer {
        id: weRescanDelayTimer

        interval: 650
        onTriggered: wallpapers.scanWallpaperEngine()
    }

    Process {
        id: weWsStatusProc

        format: "json"
        timeout: 12000
        onFinished: {
            const d = weWsStatusProc.data
            if (!d || !d.ok)
                return
            const list = wallpapers.toJsArray(d.items)
            const nextStateMap = Object.assign({}, wallpapers.weWsStateMap)
            let stateDirty = false
            let anyFinished = false
            let autoApplyTarget = ""
            for (let i = 0; i < list.length; i++) {
                const it = list[i]
                if (!it || !it.id)
                    continue
                const id = String(it.id)
                const ready = !!it.installed && !it.downloading && !it.downloadPending && !it.needsUpdate
                const prev = nextStateMap[id] || {}
                nextStateMap[id] = Object.assign({}, prev, {
                    subscribed: !!it.subscribed,
                    installed: !!it.installed,
                    downloading: !!it.downloading,
                    downloadPending: !!it.downloadPending,
                    needsUpdate: !!it.needsUpdate,
                    progress: typeof it.progress === "number" ? it.progress : (ready ? 1 : 0),
                    bytesDownloaded: it.bytesDownloaded || 0,
                    bytesTotal: it.bytesTotal || 0,
                    installFolder: it.installFolder || "",
                    busyAction: ""
                })
                stateDirty = true
                if (ready || !it.subscribed) {
                    wallpapers.removeWeWsPollingId(id)
                    if (ready) {
                        anyFinished = true
                        wallpapers.showToast(qsTr("Download complete — ready to apply!"))
                        if (wallpapers.weWsAutoApplyId === id)
                            autoApplyTarget = id
                    }
                }
            }
            if (stateDirty) {
                wallpapers.weWsStateMap = nextStateMap
                wallpapers.weWsStateRev++
            }
            if (autoApplyTarget !== "") {
                const inst = wallpapers.findInstalledWeByWorkshopId(autoApplyTarget)
                if (inst) {
                    wallpapers.weWsAutoApplyId = ""
                    wallpapers.applyWeWallpaper(inst, -1)
                }
            }
            if (anyFinished)
                wallpapers.scanWallpaperEngine()
        }
    }

    Process {
        id: wePropsLoadProc

        property string targetPath: ""

        format: "json"
        timeout: 10000
        onFailed: {
            if (wallpapers.wePropsLoadedFor === targetPath)
                wallpapers.wePropsLoadedFor = ""
            const pendingPath = wallpapers.wePropsPendingPath
            wallpapers.wePropsPendingPath = ""
            if (pendingPath !== "" && pendingPath !== targetPath) {
                wallpapers.weFetchProperties(pendingPath)
                return
            }
            if (targetPath === wallpapers.wePropsProjectPath)
                wallpapers.wePropsLoading = false
        }
        onFinished: {
            const finishedPath = targetPath
            const pendingPath = wallpapers.wePropsPendingPath
            wallpapers.wePropsPendingPath = ""
            if (pendingPath !== "" && pendingPath !== finishedPath) {
                wallpapers.weFetchProperties(pendingPath)
                return
            }
            if (finishedPath !== wallpapers.wePropsProjectPath) {
                wallpapers.wePropsLoading = false
                return
            }
            wallpapers.wePropsLoading = false
            const d = wePropsLoadProc.data
            if (!d || !d.ok) {
                if (wallpapers.wePropsLoadedFor === finishedPath)
                    wallpapers.wePropsLoadedFor = ""
                wallpapers.wePropsCustom = []
                wallpapers.wePropsBuiltin = []
                wallpapers.wePropsValues = ({})
                return
            }
            const custom = wallpapers.toJsArray(d.properties)
            const builtin = wallpapers.toJsArray(d.builtin)
            const vals = {}
            for (let i = 0; i < custom.length; i++) {
                if (custom[i] && custom[i].key)
                    vals[custom[i].key] = custom[i].value
            }
            for (let i = 0; i < builtin.length; i++) {
                if (builtin[i] && builtin[i].key)
                    vals[builtin[i].key] = builtin[i].value
            }
            const ov = wallpapers.wePropsOverrides[wallpapers.normalizePath(targetPath)]
            if (ov && typeof ov === "object") {
                for (const k in ov)
                    vals[k] = ov[k]
            }
            wallpapers.wePropsCustom = custom
            wallpapers.wePropsBuiltin = builtin
            wallpapers.wePropsValues = vals
            wallpapers.wePropsLoadedFor = finishedPath
            wallpapers.wePropsRev++
        }
    }

    Process {
        id: wePropsApplyProc

        format: "json"
        timeout: 10000
        onFinished: {
            if (Object.keys(wallpapers.wePendingPropsPatch || {}).length > 0)
                wallpapers.flushWePendingProperties()
        }
    }

    Process {
        id: weControlProc

        property string lastCmd: ""

        format: "json"
        timeout: 8000
        onFailed: {
            console.warn("wallpaper-engine.ps1 -Control", weControlProc.error)
            wallpapers.wePumpControlQueue()
        }
        onFinished: {
            if (lastCmd === "pause") wallpapers.showToast(qsTr("Wallpaper Engine paused"))
            else if (lastCmd === "play") wallpapers.showToast(qsTr("Wallpaper Engine resumed"))
            else if (lastCmd === "mute") wallpapers.showToast(qsTr("Wallpaper Engine muted"))
            else if (lastCmd === "unmute") wallpapers.showToast(qsTr("Wallpaper Engine unmuted"))
            else if (lastCmd === "openUI") wallpapers.showToast(qsTr("Opening Wallpaper Engine…"))
            wallpapers.wePumpControlQueue()
        }
    }

    Process {
        id: weGlobalSaveProc

        format: "json"
        timeout: 22000
        onFailed: {
            wallpapers.weSavingGlobal = false
            wallpapers.showToast(qsTr("Failed to save Wallpaper Engine settings"))
        }
        onFinished: {
            wallpapers.weSavingGlobal = false
            const d = weGlobalSaveProc.data
            if (d && d.ok) {
                if (d.settings && typeof d.settings === "object")
                    wallpapers.weGlobalSettings = Object.assign({}, wallpapers.weGlobalSettings, d.settings)
                wallpapers.showToast(d.restarted ? qsTr("Wallpaper Engine settings applied") : qsTr("Wallpaper Engine settings saved"))
                wallpapers.scanWallpaperEngine()
            } else {
                wallpapers.showToast((d && d.error) ? d.error : qsTr("Failed to save Wallpaper Engine settings"))
            }
        }
    }

    Instantiator {
        id: runAfterCommands

        model: wallpapers.settings.runAfter

        delegate: Process {
            onFinished: wallpapers.refreshThemePalette()
        }
    }

    Hotkey {
        keys: wallpapers.settings.hotkey
        screen: wallpapers.settings.hotkeyScreen
        onActivated: wallpapers.toggleGallery()
    }

    // ── Right-Edge 1-Second Hover Trigger Window ──
    Component {
        id: edgeTriggerComp

        EdgeTrigger {}
    }

    component EdgeTrigger: Window {
        id: triggerWin

        required property var targetScreen
        property real hoverProgress: 0
        property real indicatorY: height / 2

        flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.WindowDoesNotAcceptFocus | Qt.NoDropShadowWindowHint
        color: "transparent"
        x: targetScreen.virtualX + targetScreen.width - width
        y: targetScreen.virtualY + 48
        width: 8
        height: Math.max(200, targetScreen.height - 96)
        visible: wallpapers.hoverDelayMs > 0
            && !wallpapers.galleryVisible
            && (wallpapers.Window.window?.visible ?? true)

        onVisibleChanged: {
            if (!visible) {
                hoverOpenTimer.stop()
                chargeAnim.stop()
                hoverProgress = 0
            }
        }

        Timer {
            id: hoverOpenTimer

            interval: Math.max(200, wallpapers.hoverDelayMs)
            onTriggered: {
                triggerWin.hoverProgress = 0
                wallpapers.openGallery()
            }
        }

        NumberAnimation {
            id: chargeAnim

            target: triggerWin
            property: "hoverProgress"
            from: 0
            to: 1
            duration: Math.max(200, wallpapers.hoverDelayMs)
            easing.type: Easing.OutCubic
        }

        // Whisper-invisible 4px hit zone on the rightmost screen edge (alpha 0.01 ensures Win32 hover delivery)
        Rectangle {
            id: hitStrip

            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.right: parent.right
            width: 4
            color: Qt.rgba(0, 0, 0, 0.01)

            HoverHandler {
                id: edgeHover

                onHoveredChanged: {
                    if (hovered) {
                        triggerWin.indicatorY = Math.max(44, Math.min(triggerWin.height - 44, point.position.y))
                        hoverOpenTimer.restart()
                        chargeAnim.restart()
                    } else {
                        hoverOpenTimer.stop()
                        chargeAnim.stop()
                        triggerWin.hoverProgress = 0
                    }
                }
                onPointChanged: {
                    if (hovered)
                        triggerWin.indicatorY = Math.max(44, Math.min(triggerWin.height - 44, point.position.y))
                }
            }
        }

        // Sleek frosted pill that charges with the Matugen accent while hovering for 1 second
        Rectangle {
            anchors.right: parent.right
            anchors.rightMargin: 2
            y: triggerWin.indicatorY - height / 2
            width: 4
            height: 76
            radius: 2
            color: Qt.alpha("#FFFFFF", 0.24)
            opacity: edgeHover.hovered ? 1 : 0
            visible: opacity > 0
            clip: true

            Behavior on opacity {
                NumberAnimation { duration: 130; easing.type: Easing.OutCubic }
            }

            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width
                height: parent.height * triggerWin.hoverProgress
                radius: 2
                color: wallpapers.settings.accentColor
            }
        }
    }

    Component {
        id: gallery

        Gallery {}
    }

    // Zero-FBO hardware-antialiased 16:9 thumbnail (works for local paths, WE previews, and remote HTTPS URLs)
    component RoundedThumb: Item {
        id: thumb

        property string imagePath: ""
        property string imageUrl: ""
        property bool useLibraryThumb: true
        property real cornerRadius: wallpapers.settings.cornerRadius
        property int decodeWidth: 288
        property int decodeHeight: 162
        readonly property bool isRemote: imageUrl !== ""
        readonly property real dpr: Screen.devicePixelRatio || 1
        readonly property string fileUrl: isRemote ? imageUrl : wallpapers.pathToFileUrl(imagePath)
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

            path: (!thumb.isRemote && thumb.useLibraryThumb) ? thumb.imagePath : ""
            size: Qt.size(
                Math.max(16, Math.round(thumb.decodeWidth * thumb.dpr)),
                Math.max(16, Math.round(thumb.decodeHeight * thumb.dpr))
            )
        }

        Image {
            id: picture

            anchors.fill: parent
            visible: false
            source: (!thumb.isRemote && thumb.useLibraryThumb) ? made.source : thumb.fileUrl
            sourceSize: (thumb.isRemote || thumb.useLibraryThumb)
                ? Qt.size(0, 0)
                : Qt.size(Math.round(thumb.decodeWidth * thumb.dpr), Math.round(thumb.decodeWidth * thumb.dpr))
            cache: true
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

    component AccentSwitch: Item {
        id: sw

        property bool checked: false
        signal toggled(bool checked)

        implicitWidth: 38
        implicitHeight: 22

        Rectangle {
            anchors.fill: parent
            radius: height / 2
            color: sw.checked
                ? wallpapers.settings.accentColor
                : (swHover.containsMouse ? Qt.alpha(wallpapers.settings.textColor, 0.24) : Qt.alpha(wallpapers.settings.textColor, 0.16))
            border.width: 1
            border.color: sw.checked
                ? Qt.alpha(wallpapers.settings.accentColor, 0.75)
                : wallpapers.settings.cardBorderColor

            Behavior on color {
                ColorAnimation { duration: 140; easing.type: Easing.OutCubic }
            }

            Rectangle {
                width: 16
                height: 16
                radius: 8
                anchors.verticalCenter: parent.verticalCenter
                x: sw.checked ? parent.width - width - 3 : 3
                color: sw.checked ? wallpapers.settings.textOnAccentColor : "#FFFFFF"

                Behavior on x {
                    NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                }
            }
        }

        MouseArea {
            id: swHover

            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: sw.toggled(!sw.checked)
        }
    }

    component ToolIconButton: Rectangle {
        id: toolBtn

        property string glyph: ""
        property string tip: ""
        property bool active: false
        property bool filledWhenActive: false
        property color activeColor: wallpapers.settings.accentColor
        property int btnSize: 30
        signal tapped

        width: btnSize
        height: btnSize
        radius: 8
        color: toolBtn.active ? Qt.alpha(toolBtn.activeColor, 0.22)
            : toolHover.containsMouse ? wallpapers.settings.hoverColor : "transparent"
        border.width: toolBtn.active ? 1 : 0
        border.color: Qt.alpha(toolBtn.activeColor, 0.38)

        Behavior on color {
            ColorAnimation { duration: 120; easing.type: Easing.OutCubic }
        }

        Text {
            anchors.centerIn: parent
            text: toolBtn.glyph
            color: toolBtn.active ? toolBtn.activeColor
                : toolHover.containsMouse ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
            font.family: (toolBtn.active && toolBtn.filledWhenActive)
                ? wallpapers.theme.iconFillFontFamily
                : wallpapers.theme.iconFontFamily
            font.pixelSize: 15 + wallpapers.theme.iconSizeAdjust
            font.weight: wallpapers.theme.popup.iconFont.weight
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

    component ActionPill: Rectangle {
        id: aPill

        property string label: ""
        property string glyph: ""
        property bool primary: false
        property bool subtle: false
        property bool active: false
        property bool enabledBtn: true
        signal tapped

        implicitHeight: 32
        implicitWidth: aRow.implicitWidth + (label !== "" ? 24 : 18)
        radius: 8
        opacity: enabledBtn ? 1 : 0.48
        color: primary
            ? (aHover.containsMouse && enabledBtn ? Qt.lighter(wallpapers.settings.accentColor, 1.07) : wallpapers.settings.accentColor)
            : active
                ? Qt.alpha(wallpapers.settings.accentColor, aHover.containsMouse ? 0.30 : 0.22)
            : subtle
                ? (aHover.containsMouse && enabledBtn ? wallpapers.settings.hoverColor : "transparent")
                : (aHover.containsMouse && enabledBtn ? wallpapers.settings.hoverColor : wallpapers.settings.cardColor)
        border.width: primary || (subtle && !active) ? 0 : 1
        border.color: active ? Qt.alpha(wallpapers.settings.accentColor, 0.55) : wallpapers.settings.cardBorderColor

        Behavior on color {
            ColorAnimation { duration: 120; easing.type: Easing.OutCubic }
        }

        Row {
            id: aRow

            anchors.centerIn: parent
            spacing: 6

            Text {
                visible: aPill.glyph !== ""
                anchors.verticalCenter: parent.verticalCenter
                text: aPill.glyph
                color: aPill.primary ? wallpapers.settings.textOnAccentColor : wallpapers.settings.textColor
                font.family: wallpapers.theme.iconFontFamily
                font.pixelSize: 14 + wallpapers.theme.iconSizeAdjust
                font.weight: wallpapers.theme.popup.iconFont.weight
            }

            Text {
                visible: aPill.label !== ""
                anchors.verticalCenter: parent.verticalCenter
                text: aPill.label
                color: aPill.primary ? wallpapers.settings.textOnAccentColor : wallpapers.settings.textColor
                font.family: wallpapers.settings.popupSmallFont.family
                font.pixelSize: 12
                font.weight: aPill.primary ? 700 : 600
                font.variableAxes: wallpapers.settings.popupSmallFont.variableAxes
            }
        }

        MouseArea {
            id: aHover

            anchors.fill: parent
            enabled: aPill.enabledBtn
            hoverEnabled: true
            cursorShape: aPill.enabledBtn ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: aPill.tapped()
        }
    }

    component CtxRow: Rectangle {
        id: cr

        property string label: ""
        property string glyph: ""
        property bool danger: false
        signal chosen

        width: parent ? parent.width : 190
        height: 30
        radius: 6
        color: crHover.containsMouse ? wallpapers.settings.hoverColor : "transparent"

        Row {
            id: crRow

            anchors.verticalCenter: parent.verticalCenter
            anchors.left: parent.left
            anchors.leftMargin: 10
            anchors.right: parent.right
            anchors.rightMargin: 10
            spacing: 8

            Text {
                id: crGlyph

                anchors.verticalCenter: parent.verticalCenter
                text: cr.glyph
                color: cr.danger ? wallpapers.theme.colors.critical : wallpapers.settings.secondaryTextColor
                font.family: wallpapers.theme.iconFontFamily
                font.pixelSize: 13 + wallpapers.theme.iconSizeAdjust
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(0, crRow.width - crGlyph.implicitWidth - crRow.spacing)
                text: cr.label
                elide: Text.ElideRight
                color: cr.danger ? wallpapers.theme.colors.critical : wallpapers.settings.menuTextColor
                font: wallpapers.settings.menuFont
            }
        }

        MouseArea {
            id: crHover

            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: cr.chosen()
        }
    }

    // ── Main Frosted-Glass Matter Wallpapers Window ──
    component Gallery: Window {
        id: window

        required property string screenName
        required property rect area
        property real reveal: 0
        property bool shown: false
        property bool closing: false
        property double openedAt: 0
        property Window menu: null
        property double menuDismissedAt: 0
        property bool pickingFolder: false
        property string folderDialogMode: "add"
        property bool fullScreenPreview: false

        // Active top-level tab: "we", "wallhaven", "gallery", "booru", "pawchive", "favorites", or "styles" (Settings)
        property string activeTab: wallpapers.lastTab === "hidden" ? wallpapers.firstVisibleTab() : wallpapers.lastTab
        property string prevBrowseTab: (wallpapers.lastTab !== "styles" && wallpapers.lastTab !== "hidden") ? wallpapers.lastTab : wallpapers.firstVisibleTab()
        readonly property bool isMediaTab: activeTab === "booru" || activeTab === "pawchive"
        property string settingsSubTab: "general" // "general" | "we" | "accounts" | "storage"
        property string mediaLbSource: ""
        property int mediaLbIndex: -1
        // Gallery (Local Folders) filter: "__all__", "folder:<normalizedRoot>", or "__hidden__"
        property string galleryFilter: wallpapers.lastGalleryFilter === "__hidden__" ? "__all__" : wallpapers.lastGalleryFilter
        // Wallhaven hidden view toggle (per-tab Hidden inside Wallhaven)
        property bool whHiddenView: false
        // Wallpaper Engine type filter: "all", "scene", "video", "web"
        property string weTypeFilter: wallpapers.lastWeTypeFilter
        // Favorites source filter: "all", "wallhaven", "static", "we"
        property string favSourceFilter: wallpapers.lastFavSourceFilter
        property string gallerySearch: ""
        property string weSearch: ""
        property string weHiddenSearch: ""
        property string whHiddenSearch: ""
        property string favSearch: ""
        readonly property bool inHiddenView: (activeTab === "we" && wallpapers.weSubTab === "hidden")
            || (activeTab === "wallhaven" && whHiddenView)
            || (activeTab === "gallery" && galleryFilter === "__hidden__")

        // Active dropdown inside Wallhaven / Workshop filter row: "", "purity", "res", "ratio", "color", "we_type", "we_res", "we_genre", "we_rating", "we_days"
        property string openDropdown: ""
        // Per-wallpaper live settings drawer inside left inspector
        property bool weSettingsOpen: false
        property string weColorPickerKey: ""
        // Favorite Authors quick strip state (collapsed by default — never auto-shows favorites)
        property bool favAuthorsCollapsed: true
        property bool favAuthorsHintOpen: false
        // Favorite Wallhaven Uploaders quick strip state (collapsed by default)
        property bool whFavUploadersCollapsed: true
        property bool whFavUploadersHintOpen: false
        // Saved pre-profile snapshots so closing an Author / Uploader profile returns cleanly to the previous page
        property var preAuthorNavSnapshot: null
        property var preUploaderNavSnapshot: null

        property string selectedId: ""
        property bool userSelected: false
        property int currentRev: 0
        property int screenCount: library.screenCount()
        // Persistent scroll & incremental GridView ListModel state (prevents scroll jump on load more / close-reopen)
        property string lastTabKey: wallpapers.tabStateKey(activeTab, wallpapers.weSubTab, whHiddenView, galleryFilter)
        property bool restoringScroll: false
        property real pendingRestoreScrollY: -1
        property int activeItemsRev: 0
        // Browser-style Back / Forward navigation history (Mouse Back/Forward, Alt+Left/Right)
        property var navHistory: []
        property int navIndex: -1
        property bool navRestoring: false
        readonly property string navLocKey: {
            if (activeTab === "styles")
                return "styles"
            if (activeTab === "we") {
                if (wallpapers.weSubTab === "workshop") {
                    return "we:workshop|" + wallpapers.weWsAuthorId
                        + "|" + wallpapers.weWsSort
                        + "|" + (wallpapers.weWsAuthorId === "" && wallpapers.weWsSort === "trend" ? wallpapers.weWsTrendDays : 0)
                        + "|" + wallpapers.weWsQuery.trim()
                        + "|" + wallpapers.weWsTypeMask
                        + "|" + wallpapers.weWsResolution
                        + "|" + (wallpapers.weWsGenresOff || []).slice().sort().join(",")
                        + "|" + wallpapers.weWsAgeMask
                        + "|" + (wallpapers.weWsApprovedOnly ? "1" : "0")
                        + (wallpapers.weWsAudioOnly ? "1" : "0")
                        + (wallpapers.weWsCustomizableOnly ? "1" : "0")
                }
                if (wallpapers.weSubTab === "hidden")
                    return "we:hidden|" + weHiddenSearch.trim()
                return "we:installed|" + weTypeFilter + "|" + weSearch.trim()
            }
            if (activeTab === "wallhaven") {
                if (whHiddenView)
                    return "wallhaven:hidden|" + whHiddenSearch.trim()
                return "wallhaven|" + wallpapers.whSorting
                    + "|" + wallpapers.whOrder
                    + "|" + (wallpapers.whSorting === "toplist" ? wallpapers.whTopRange : "")
                    + "|" + wallpapers.whCategories
                    + "|" + wallpapers.whPurity
                    + "|" + wallpapers.whAtleast
                    + "|" + (wallpapers.whExactRes ? "1" : "0")
                    + "|" + wallpapers.whRatios
                    + "|" + wallpapers.whColor
                    + "|" + (wallpapers.whAiFilter ? "1" : "0")
                    + "|" + wallpapers.whQuery.trim()
            }
            if (activeTab === "gallery")
                return "gallery|" + galleryFilter + "|" + wallpapers.sortMode + "|" + gallerySearch.trim()
            if (activeTab === "booru")
                return "booru|" + mediaCtrl.dbSubTab
                    + "|" + (mediaCtrl.dbActivePool ? mediaCtrl.dbActivePool.id : "")
                    + "|" + mediaCtrl.dbActiveArtist
                    + "|" + mediaCtrl.dbQuery.trim()
            if (activeTab === "pawchive")
                return "pawchive|" + mediaCtrl.pwSubTab
                    + "|" + (mediaCtrl.pwProfile ? mediaCtrl.pwProfile.key : "")
                    + "|" + mediaCtrl.pwActiveTag
                    + "|" + mediaCtrl.pwQuery.trim()
            if (activeTab === "favorites")
                return "favorites|" + favSourceFilter + "|" + favSearch.trim()
            return activeTab
        }
        readonly property var emptyItemStub: ({
            kind: "", id: "", norm: "", title: "", path: "", previewPath: "",
            thumbUrl: "", fullUrl: "", wsId: "", whId: "", weType: "", weSource: "",
            workshopId: "", previewIsGif: false
        })

        onSelectedIdChanged: {
            if (!navRestoring && selectedId !== "" && navIndex >= 0 && navIndex < navHistory.length) {
                const cur = navHistory[navIndex]
                if (cur && cur.locKey === navLocKey)
                    cur.selectedId = selectedId
            }
        }
        onNavLocKeyChanged: {
            if (!shown || navRestoring)
                return
            const typingLocal = searchInput.activeFocus && (
                activeTab === "gallery"
                || activeTab === "favorites"
                || inHiddenView
                || (activeTab === "we" && (wallpapers.weSubTab === "installed" || wallpapers.weWsAuthorId !== ""))
            )
            navCommitTimer.interval = typingLocal ? 650 : 16
            navCommitTimer.restart()
        }
        onGalleryFilterChanged: {
            if (galleryFilter !== "__hidden__")
                wallpapers.lastGalleryFilter = galleryFilter
            if (!navRestoring && shown && activeTab === "gallery")
                resetCurrentTabScroll()
        }
        onWeTypeFilterChanged: {
            wallpapers.lastWeTypeFilter = weTypeFilter
            if (!navRestoring && shown && activeTab === "we" && wallpapers.weSubTab === "installed")
                resetCurrentTabScroll()
        }
        onFavSourceFilterChanged: {
            wallpapers.lastFavSourceFilter = favSourceFilter
            if (!navRestoring && shown && activeTab === "favorites")
                resetCurrentTabScroll()
        }
        onGallerySearchChanged: if (!navRestoring && shown && activeTab === "gallery") resetCurrentTabScroll()
        onWeSearchChanged: if (!navRestoring && shown && activeTab === "we" && wallpapers.weSubTab === "installed") resetCurrentTabScroll()
        onWeHiddenSearchChanged: if (!navRestoring && shown && activeTab === "we" && wallpapers.weSubTab === "hidden") resetCurrentTabScroll()
        onWhHiddenSearchChanged: if (!navRestoring && shown && activeTab === "wallhaven" && whHiddenView) resetCurrentTabScroll()
        onFavSearchChanged: if (!navRestoring && shown && activeTab === "favorites") resetCurrentTabScroll()
        // Cap decoded preview dimensions to physical window bounds (avoids Qt's 256 MB QImageIOHandler limit on 8K+ images)
        readonly property int previewMaxDim: Math.min(3840, Math.max(2048, Math.round(Math.max(area.width, area.height) * (Screen.devicePixelRatio || 1))))

        readonly property string currentWallpaperNorm: {
            void currentRev
            void wallpapers.stateRev
            if (wallpapers.weActive && wallpapers.weActiveProjectPath !== "")
                return wallpapers.normalizePath(wallpapers.weActiveProjectPath)
            const idx = library.currentIndex(screenName)
            return idx >= 0 && idx < library.images.length ? wallpapers.normalizePath(library.images[idx].path) : ""
        }

        // 1. Local static images from configured & custom folders (for Gallery tab)
        readonly property var localGalleryItems: {
            void wallpapers.localMtimeRev
            const out = []
            const hidden = wallpapers.hiddenMap
            const mtimes = wallpapers.localMtimeMap || {}
            const imgs = library.images
            for (let i = 0; i < imgs.length; i++) {
                const img = imgs[i]
                const norm = wallpapers.normalizePath(img.path)
                if (hidden[norm] || hidden[wallpapers.canonicalFavKeyFromId(norm)])
                    continue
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
                    modified: mtimes[norm] || 0,
                    weType: "",
                    weSource: "",
                    tags: [],
                    builtin: false,
                    searchBlob: (title + " " + folderLabel + " " + img.name).toLowerCase()
                })
            }
            return out
        }

        // 2. Installed Wallpaper Engine items (dedicated Wallpaper Engine tab)
        readonly property var allWeItems: {
            void wallpapers.weWsStateRev
            const out = []
            const hidden = wallpapers.hiddenMap
            const showDefaults = wallpapers.includeWeDefaults
            const weList = wallpapers.weItems || []
            for (let i = 0; i < weList.length; i++) {
                const we = weList[i]
                if (!we || !we.projectPath || !we.previewPath)
                    continue
                if (we.builtin && !showDefaults)
                    continue
                const norm = wallpapers.normalizePath(we.projectPath)
                const wsWid = String(we.workshopId || "").trim()
                const weCanon = wsWid !== "" ? ("wews:" + wsWid.toLowerCase()) : wallpapers.canonicalFavKeyFromId(norm)
                if (hidden[norm] || hidden[weCanon])
                    continue
                const title = we.title || "Wallpaper Engine"
                const tagList = wallpapers.toJsArray(we.tags)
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
                    weType: (we.type || "scene").toLowerCase(),
                    weSource: we.source || "workshop",
                    workshopId: we.workshopId || "",
                    propertyCount: we.propertyCount || 0,
                    supportsAudioProcessing: !!we.supportsAudioProcessing,
                    tags: tagList,
                    builtin: !!we.builtin,
                    searchBlob: (title + " wallpaper engine live " + (we.type || "") + " " + (we.source || "") + " " + (we.workshopId || "") + " " + tagList.join(" ")).toLowerCase()
                })
            }
            // In-flight Workshop downloads appear here immediately with a
            // live progress indicator instead of only after the post-download
            // scan finishes installing them. Placeholders (path === "") are
            // replaced by the real scanned item once the scan lands.
            const installedWs = {}
            for (let i = 0; i < out.length; i++) {
                if (out[i].workshopId)
                    installedWs[String(out[i].workshopId)] = true
            }
            const stateMap = wallpapers.weWsStateMap || {}
            const candIds = {}
            const pollIds = wallpapers.weWsPollingIds || []
            for (let i = 0; i < pollIds.length; i++)
                candIds[String(pollIds[i])] = true
            for (const cid in stateMap) {
                const cst = stateMap[cid]
                if (cst && (cst.downloading || cst.downloadPending || cst.busyAction === "subscribe"))
                    candIds[cid] = true
            }
            const placeholders = []
            for (const cid in candIds) {
                if (installedWs[cid] || hidden["wews:" + cid.toLowerCase()])
                    continue
                const cst = stateMap[cid]
                if (!cst || !(cst.downloading || cst.downloadPending || cst.busyAction === "subscribe"))
                    continue
                const meta = (wallpapers.weWsMetaCache || {})[cid] || null
                let wsItem = null
                const wsList = wallpapers.weWsItems || []
                for (let i = 0; i < wsList.length; i++) {
                    if (wsList[i] && String(wsList[i].wsId || wsList[i].id || "") === cid) {
                        wsItem = wsList[i]
                        break
                    }
                }
                const pTitle = (meta && meta.title) || (wsItem && wsItem.title) || qsTr("Downloading…")
                const pThumb = (wsItem && wsItem.thumbUrl) || (meta && meta.thumbUrl) || ""
                const pType = String((wsItem && (wsItem.weType || wsItem.type)) || "scene").toLowerCase()
                const pId = "wews:" + cid.toLowerCase()
                placeholders.push({
                    kind: "we",
                    id: pId,
                    path: "",
                    previewPath: "",
                    previewIsGif: false,
                    thumbUrl: pThumb,
                    norm: pId,
                    name: pTitle,
                    title: pTitle,
                    folder: "Wallpaper Engine",
                    folderKey: "__we__",
                    openDir: "",
                    weType: pType,
                    weSource: "workshop",
                    workshopId: cid,
                    propertyCount: 0,
                    supportsAudioProcessing: false,
                    tags: [],
                    builtin: false,
                    downloadingPlaceholder: true,
                    searchBlob: (pTitle + " wallpaper engine live " + pType + " workshop " + cid).toLowerCase()
                })
            }
            return placeholders.concat(out)
        }

        // 3. Unified Favorites across Wallhaven + Local Gallery + Wallpaper Engine (canonical dedupe)
        readonly property var allFavoriteItems: {
            void wallpapers.favoriteMap
            void wallpapers.favoriteCanonMap
            const out = []
            const seen = {}
            const seenCanon = {}
            const hidden = wallpapers.hiddenMap

            const tryPush = (item, key, canon) => {
                if (!item || !key || seen[key] || hidden[key])
                    return
                if (canon !== "" && (seenCanon[canon] || hidden[canon]))
                    return
                seen[key] = true
                if (canon !== "")
                    seenCanon[canon] = true
                out.push(item)
            }

            // Installed Wallpaper Engine favorites first (live animated preview + Settings; dedupes against wews: snapshots)
            const weList = wallpapers.weItems || []
            for (let i = 0; i < weList.length; i++) {
                const we = weList[i]
                if (!we || !we.projectPath || !we.previewPath)
                    continue
                const norm = wallpapers.normalizePath(we.projectPath)
                const wid = String(we.workshopId || "").trim()
                const canon = wid !== "" ? ("wews:" + wid.toLowerCase()) : wallpapers.canonicalFavKeyFromId(norm)
                if (!wallpapers.isFavorite(norm) && !(canon !== "" && wallpapers.isFavorite(canon)))
                    continue
                const title = we.title || "Wallpaper Engine"
                tryPush({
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
                    weType: (we.type || "scene").toLowerCase(),
                    weSource: we.source || "workshop",
                    workshopId: wid,
                    propertyCount: we.propertyCount || 0,
                    supportsAudioProcessing: !!we.supportsAudioProcessing,
                    tags: wallpapers.toJsArray(we.tags),
                    builtin: !!we.builtin
                }, norm, canon)
            }

            // Wallhaven & unsubscribed Steam Workshop favorites (from persisted snapshots)
            const whSnaps = wallpapers.favoriteWhMap || {}
            for (const k in whSnaps) {
                const it = whSnaps[k]
                if (!it || !it.id)
                    continue
                const key = String(it.id).toLowerCase()
                if (!wallpapers.isFavoriteItem(it))
                    continue
                tryPush(it, key, wallpapers.canonicalFavKeyForItem(it))
            }

            // Catch any currently loaded Wallhaven item marked favorite without a snapshot
            for (const item of wallpapers.whItems) {
                const key = String(item.id).toLowerCase()
                if (!wallpapers.isFavoriteItem(item))
                    continue
                tryPush(item, key, wallpapers.canonicalFavKeyForItem(item))
            }

            // Local Gallery favorites (dedupes against saved Wallhaven wallhaven-<id>.* copies)
            for (const item of localGalleryItems) {
                if (!wallpapers.isFavoriteItem(item))
                    continue
                tryPush(item, item.norm, wallpapers.canonicalFavKeyForItem(item))
            }
            return out
        }

        readonly property var folderImageCounts: {
            const counts = {}
            for (const item of localGalleryItems) {
                if (item.folderKey !== "")
                    counts[item.folderKey] = (counts[item.folderKey] || 0) + 1
            }
            return counts
        }

        readonly property var galleryFilterTabs: {
            const tabs = [{ id: "__all__", label: qsTr("All Folders"), count: localGalleryItems.length, kind: "all" }]
            for (const meta of wallpapers.folderMetaList) {
                tabs.push({
                    id: meta.id,
                    label: meta.label,
                    count: folderImageCounts[meta.id] || 0,
                    kind: "folder",
                    folderPath: meta.path
                })
            }
            tabs.push({
                id: "__hidden__",
                label: qsTr("Hidden"),
                count: galleryHiddenItems.length,
                kind: "hidden"
            })
            return tabs
        }

        readonly property var visibleWallhavenItems: {
            const hidden = wallpapers.hiddenMap
            const out = []
            for (const item of wallpapers.whItems) {
                if (!hidden[item.norm])
                    out.push(item)
            }
            return out
        }

        readonly property var visibleWeWorkshopItems: {
            const hidden = wallpapers.hiddenMap
            const q = wallpapers.weWsAuthorId !== "" ? wallpapers.weWsQuery.trim().toLowerCase() : ""
            const out = []
            for (const item of wallpapers.weWsItems) {
                if (hidden[item.norm])
                    continue
                if (q !== "") {
                    const blob = ((item.title || "") + " " + (item.weType || "") + " " + (item.resolution || "") + " " + (item.tags ? item.tags.join(" ") : "")).toLowerCase()
                    if (!blob.includes(q))
                        continue
                }
                out.push(item)
            }
            return out
        }

        readonly property var filteredGalleryItems: {
            const q = gallerySearch.trim().toLowerCase()
            const f = galleryFilter
            const mode = wallpapers.sortMode
            const out = []
            for (const item of localGalleryItems) {
                if (f.startsWith("folder:") && item.folderKey !== f)
                    continue
                if (q !== "" && !item.searchBlob.includes(q))
                    continue
                out.push(item)
            }
            if (mode === "name")
                out.sort((a, b) => a.title.localeCompare(b.title))
            else if (mode === "newest")
                out.sort((a, b) => (b.modified - a.modified) || a.title.localeCompare(b.title))
            return out
        }

        function weInstalledTypeBit(index: int): bool {
            const tf = String(weTypeFilter || "1111")
            if (tf === "all")
                return true
            if (tf.length === 4 && /^[01]{4}$/.test(tf))
                return tf.charAt(index) === "1"
            const map = ["scene", "video", "web", "application"]
            return tf === map[index]
        }

        function toggleWeInstalledType(index: int) {
            const bits = [weInstalledTypeBit(0), weInstalledTypeBit(1), weInstalledTypeBit(2), weInstalledTypeBit(3)]
            bits[index] = !bits[index]
            if (!bits[0] && !bits[1] && !bits[2] && !bits[3])
                return
            weTypeFilter = (bits[0] ? "1" : "0") + (bits[1] ? "1" : "0") + (bits[2] ? "1" : "0") + (bits[3] ? "1" : "0")
            selectedId = ""
        }

        readonly property var filteredWeItems: {
            const q = weSearch.trim().toLowerCase()
            const tf = String(weTypeFilter || "1111")
            const allowAll = (tf === "all" || tf === "1111")
            const isMask = tf.length === 4 && /^[01]{4}$/.test(tf)
            const typeIdx = { scene: 0, video: 1, web: 2, application: 3 }
            const out = []
            for (const item of allWeItems) {
                if (!allowAll) {
                    if (isMask) {
                        const idx = typeIdx[item.weType]
                        if (idx !== undefined && tf.charAt(idx) !== "1")
                            continue
                    } else if (item.weType !== tf) {
                        continue
                    }
                }
                if (q !== "" && !item.searchBlob.includes(q))
                    continue
                out.push(item)
            }
            return out
        }

        readonly property var filteredFavoriteItems: {
            const q = favSearch.trim().toLowerCase()
            const sf = favSourceFilter
            const out = []
            for (const item of allFavoriteItems) {
                if (sf === "we") {
                    if (item.kind !== "we" && item.kind !== "we_workshop")
                        continue
                } else if (sf !== "all" && item.kind !== sf) {
                    continue
                }
                if (q !== "") {
                    const blob = ((item.title || "") + " " + (item.category || "") + " " + (item.folder || "") + " " + (item.weType || "")).toLowerCase()
                    if (!blob.includes(q))
                        continue
                }
                out.push(item)
            }
            return out
        }

        readonly property var weHiddenItems: wallpapers.hiddenItems.filter(it => wallpapers.hiddenScopeOfItem(it) === "we")
        readonly property var whHiddenItems: wallpapers.hiddenItems.filter(it => wallpapers.hiddenScopeOfItem(it) === "wallhaven")
        readonly property var galleryHiddenItems: wallpapers.hiddenItems.filter(it => wallpapers.hiddenScopeOfItem(it) === "gallery")

        function filterHiddenList(list: var, rawQ: string): var {
            const q = String(rawQ || "").trim().toLowerCase()
            if (q === "")
                return list
            return list.filter(it => ((it.title || "") + " " + (it.category || "") + " " + (it.folder || "") + " " + (it.weType || "")).toLowerCase().includes(q))
        }

        readonly property var filteredWeHiddenItems: filterHiddenList(weHiddenItems, weHiddenSearch)
        readonly property var filteredWhHiddenItems: filterHiddenList(whHiddenItems, whHiddenSearch)
        readonly property var filteredGalleryHiddenItems: filterHiddenList(galleryHiddenItems, gallerySearch)

        // Active items list driving the right grid & left hero preview
        readonly property var activeItems: {
            if (activeTab === "wallhaven")
                return whHiddenView ? filteredWhHiddenItems : visibleWallhavenItems
            if (activeTab === "gallery")
                return galleryFilter === "__hidden__" ? filteredGalleryHiddenItems : filteredGalleryItems
            if (activeTab === "we") {
                if (wallpapers.weSubTab === "workshop")
                    return visibleWeWorkshopItems
                if (wallpapers.weSubTab === "hidden")
                    return filteredWeHiddenItems
                return filteredWeItems
            }
            if (activeTab === "favorites")
                return filteredFavoriteItems
            return []
        }

        readonly property var activeItemById: {
            const map = {}
            const list = activeItems
            for (let i = 0; i < list.length; i++) {
                const it = list[i]
                if (it && it.id)
                    map[String(it.id).toLowerCase()] = it
            }
            return map
        }

        onActiveItemsChanged: syncGridModel(false)

        function saveTabState(tabKey: string) {
            if (!tabKey || tabKey === "styles" || tabKey === "booru" || tabKey === "pawchive" || restoringScroll)
                return
            if (thumbGrid.count > 0 || thumbGrid.contentY > 0)
                wallpapers.tabScrollY[tabKey] = Math.max(0, thumbGrid.contentY)
            if (selectedId !== "")
                wallpapers.tabSelectedId[tabKey] = selectedId
        }

        function resetCurrentTabScroll() {
            const k = wallpapers.tabStateKey(activeTab, wallpapers.weSubTab, whHiddenView, galleryFilter)
            if (k !== "" && k !== "styles") {
                wallpapers.tabScrollY[k] = 0
                wallpapers.tabSelectedId[k] = ""
            }
            pendingRestoreScrollY = -1
            restoringScroll = true
            thumbGrid.contentY = 0
            Qt.callLater(() => {
                if (pendingRestoreScrollY < 0)
                    restoringScroll = false
            })
        }

        function scheduleScrollRestore(targetY: real) {
            pendingRestoreScrollY = Math.max(0, targetY)
            restoringScroll = true
            Qt.callLater(applyPendingScrollRestore)
            scrollRestoreTimer.restart()
        }

        function applyPendingScrollRestore() {
            if (pendingRestoreScrollY < 0) {
                restoringScroll = false
                scrollRestoreTimer.stop()
                return
            }
            if (activeTab === "styles") {
                pendingRestoreScrollY = -1
                restoringScroll = false
                scrollRestoreTimer.stop()
                return
            }
            if (!shown || thumbGrid.width <= 100 || thumbGrid.height <= 100 || thumbGrid.cellHeight <= 20) {
                if (!scrollRestoreTimer.running)
                    scrollRestoreTimer.restart()
                return
            }
            if (gridModel.count === 0) {
                if (!wallpapers.whLoading && !wallpapers.weWsLoading) {
                    pendingRestoreScrollY = -1
                    restoringScroll = false
                    scrollRestoreTimer.stop()
                }
                return
            }
            // Wait until GridView finishes polishing contentHeight for all rows so we never prematurely clamp
            const expectedRows = Math.ceil(gridModel.count / Math.max(1, thumbGrid.cols))
            const expectedContentH = expectedRows * thumbGrid.cellHeight
            if (thumbGrid.contentHeight < expectedContentH - 4) {
                if (!scrollRestoreTimer.running)
                    scrollRestoreTimer.restart()
                return
            }
            const maxY = Math.max(0, thumbGrid.contentHeight - thumbGrid.height)
            const clamped = Math.max(0, Math.min(maxY, pendingRestoreScrollY))
            thumbGrid.contentY = clamped
            if (pendingRestoreScrollY <= maxY + 1 || (!wallpapers.whLoading && !wallpapers.weWsLoading)) {
                pendingRestoreScrollY = -1
                scrollRestoreTimer.stop()
                Qt.callLater(() => {
                    if (pendingRestoreScrollY < 0)
                        restoringScroll = false
                })
            }
        }

        function restoreTabSelection(tabKey: string): bool {
            const savedSel = wallpapers.tabSelectedId[tabKey] || ""
            const savedY = wallpapers.tabScrollY[tabKey]
            let restored = false
            const byId = activeItemById
            if (savedSel !== "" && byId && byId[savedSel.toLowerCase()]) {
                selectedId = savedSel
                userSelected = true
                restored = true
            }
            if (savedY !== undefined) {
                userSelected = true
                scheduleScrollRestore(savedY)
                restored = true
            }
            return restored
        }

        function syncGridModel(forceReset: bool) {
            const curKey = wallpapers.tabStateKey(activeTab, wallpapers.weSubTab, whHiddenView, galleryFilter)
            const tabChanged = (curKey !== lastTabKey)
            if (tabChanged) {
                if (!navRestoring)
                    saveTabState(lastTabKey)
                lastTabKey = curKey
                forceReset = true
                if (!navRestoring) {
                    const savedY = wallpapers.tabScrollY[curKey]
                    pendingRestoreScrollY = savedY !== undefined ? Math.max(0, savedY) : 0
                }
            }
            if (navRestoring)
                forceReset = true

            const list = activeItems
            const newLen = list.length
            const oldLen = gridModel.count
            activeItemsRev++

            // Fast path 1: identical ID sequence (metadata/favorite update, rescan with same items) -> zero model churn
            if (!forceReset && oldLen === newLen) {
                let same = true
                for (let i = 0; i < newLen; i++) {
                    if (gridModel.get(i).itemId !== String(list[i].id || "").toLowerCase()) {
                        same = false
                        break
                    }
                }
                if (same)
                    return
            }

            // Fast path 2: in-order insertions / pagination append (Wallhaven & Workshop load more, newly saved/downloaded items)
            if (!forceReset && newLen > oldLen && oldLen > 0) {
                let i = 0
                const insertions = []
                for (let j = 0; j < newLen; j++) {
                    const nid = String(list[j].id || "").toLowerCase()
                    if (i < oldLen && gridModel.get(i).itemId === nid) {
                        i++
                    } else {
                        insertions.push({ idx: j, id: nid })
                    }
                }
                if (i === oldLen) {
                    const savedY = thumbGrid.contentY
                    const hadPrepends = insertions.length > 0 && insertions[0].idx < oldLen
                    for (let k = 0; k < insertions.length; k++)
                        gridModel.insert(insertions[k].idx, { itemId: insertions[k].id })
                    if (hadPrepends && savedY > 0)
                        scheduleScrollRestore(savedY)
                    return
                }
            }

            // Fast path 3: in-order removals (Hide, Unfavorite inside Favorites, Unsubscribe inside Installed)
            if (!forceReset && newLen < oldLen && newLen > 0) {
                let j = 0
                const toRemove = []
                for (let i = 0; i < oldLen; i++) {
                    const oldId = gridModel.get(i).itemId
                    if (j < newLen && oldId === String(list[j].id || "").toLowerCase()) {
                        j++
                    } else {
                        toRemove.push(i)
                    }
                }
                if (j === newLen) {
                    for (let k = toRemove.length - 1; k >= 0; k--)
                        gridModel.remove(toRemove[k], 1)
                    return
                }
            }

            // Full rebuild (tab switch, fresh query/filter/sort, or empty <-> populated)
            const preserveY = (!forceReset && oldLen > 0 && newLen > 0 && pendingRestoreScrollY < 0)
                ? Math.max(0, thumbGrid.contentY) : -1
            restoringScroll = true
            gridModel.clear()
            for (let i = 0; i < newLen; i++)
                gridModel.append({ itemId: String(list[i].id || "").toLowerCase() })
            if (pendingRestoreScrollY >= 0) {
                applyPendingScrollRestore()
                scrollRestoreTimer.restart()
            } else if (preserveY > 0) {
                scheduleScrollRestore(preserveY)
            } else {
                thumbGrid.contentY = 0
                Qt.callLater(() => {
                    if (pendingRestoreScrollY < 0)
                        restoringScroll = false
                })
            }
        }

        readonly property int selectedIndex: {
            if (activeItems.length === 0)
                return -1
            if (selectedId !== "") {
                const target = selectedId.toLowerCase()
                for (let i = 0; i < activeItems.length; i++) {
                    if (String(activeItems[i].id || "").toLowerCase() === target)
                        return i
                }
            }
            return 0
        }

        readonly property var selectedItem: selectedIndex >= 0 && selectedIndex < activeItems.length
            ? activeItems[selectedIndex] : null

        readonly property var selectedWhDetail: {
            void wallpapers.whDetailRev
            if (!selectedItem || selectedItem.kind !== "wallhaven")
                return null
            return wallpapers.whDetailCache[selectedItem.whId] || null
        }

        readonly property var selectedWeWsState: {
            void wallpapers.weWsStateRev
            void wallpapers.stateRev
            if (!selectedItem || (selectedItem.kind !== "we_workshop" && !(selectedItem.kind === "we" && (selectedItem.path || "") === "")))
                return null
            return wallpapers.weWorkshopState(selectedItem.kind === "we_workshop" ? selectedItem.wsId : selectedItem.workshopId)
        }

        readonly property string selectedWeProjectPath: {
            void wallpapers.weWsStateRev
            void wallpapers.stateRev
            if (!selectedItem)
                return ""
            if (selectedItem.kind === "we")
                return selectedItem.path || ""
            if (selectedItem.kind === "we_workshop") {
                const inst = wallpapers.findInstalledWeByWorkshopId(selectedItem.wsId)
                return inst ? (inst.path || "") : ""
            }
            return ""
        }

        readonly property bool selectedIsCurrent: {
            if (!selectedItem)
                return false
            if (selectedItem.kind === "wallhaven") {
                const savedP = wallpapers.normalizePath(wallpapers.whSavedPath(selectedItem))
                const cacheP = wallpapers.normalizePath(wallpapers.whCachedPath(selectedItem))
                return currentWallpaperNorm !== "" && (currentWallpaperNorm === savedP || currentWallpaperNorm === cacheP)
            }
            if (selectedItem.kind === "we_workshop") {
                const p = selectedWeProjectPath
                return p !== "" && currentWallpaperNorm !== "" && wallpapers.normalizePath(p) === currentWallpaperNorm
            }
            return selectedItem.norm !== "" && selectedItem.norm === currentWallpaperNorm
        }

        readonly property var selectedWeAuthor: {
            void wallpapers.weAuthorRev
            return wallpapers.lookupWeAuthor(selectedItem)
        }

        onSelectedItemChanged: {
            weColorPickerKey = ""
            if (selectedItem && selectedItem.kind === "wallhaven") {
                if (!wallpapers.whDetailCache[selectedItem.whId])
                    whDetailTimer.restart()
            } else {
                whDetailTimer.stop()
            }
            if (selectedWeAuthor !== null && selectedWeAuthor.authorCount < 0
                && (selectedWeAuthor.authorSteamId !== "" || selectedWeAuthor.wsId !== "")) {
                weAuthorTimer.restart()
            } else {
                weAuthorTimer.stop()
            }
            if (weSettingsOpen) {
                if (selectedWeProjectPath !== "") {
                    wePropsTimer.restart()
                } else {
                    weSettingsOpen = false
                }
            }
        }

        function browseWeAuthor(steamId: string, authorName: string) {
            const sid = String(steamId || "").trim()
            if (sid === "")
                return
            // Capture the exact pre-author view once when entering author mode from a non-author page
            if (wallpapers.weWsAuthorId === "") {
                if (navCommitTimer.running)
                    commitNavSnapshot()
                preAuthorNavSnapshot = captureNavState()
            }
            openDropdown = ""
            fullScreenPreview = false
            weSettingsOpen = false
            weColorPickerKey = ""
            clearMultiSelect()
            wallpapers.weWsAuthorId = sid
            if (authorName && authorName !== "")
                wallpapers.weWsAuthorName = authorName
            else {
                const cached = (wallpapers.weAuthorCache || {})["steam:" + sid]
                wallpapers.weWsAuthorName = cached ? (cached.authorName || "") : ""
            }
            wallpapers.weWsQuery = ""
            if (wallpapers.weWsSort !== "popular" && wallpapers.weWsSort !== "subscribed" && wallpapers.weWsSort !== "recent" && wallpapers.weWsSort !== "updated" && wallpapers.weWsSort !== "title")
                wallpapers.weWsSort = "popular"
            if (activeTab !== "we")
                activeTab = "we"
            if (wallpapers.weSubTab !== "workshop")
                switchWeSubTabEx("workshop", true, true)
            searchInput.text = ""
            selectedId = ""
            wallpapers.fetchWeWorkshop(1, false)
            wallpapers.showToast(qsTr("Author: %1").arg(wallpapers.weWsAuthorName || sid))
        }

        function clearWeAuthor() {
            if (wallpapers.weWsAuthorId === "")
                return
            openDropdown = ""
            clearMultiSelect()
            wallpapers.weWsReqId++
            wallpapers.weWsLoading = false
            wallpapers.weWsError = ""
            // Restore the exact page/tab/scroll/cached results from before opening the author profile (no reset!)
            if (preAuthorNavSnapshot !== null) {
                const snap = preAuthorNavSnapshot
                preAuthorNavSnapshot = null
                if (snap.tab !== "we" || snap.weSubTab !== "workshop") {
                    wallpapers.weWsAuthorId = ""
                    wallpapers.weWsAuthorName = ""
                    wallpapers.weWsQuery = snap.weWsQuery || ""
                    wallpapers.weWsSort = (snap.weWsSort && snap.weWsSort !== "title") ? snap.weWsSort : "trend"
                    wallpapers.weSubTab = snap.weSubTab || "installed"
                    wallpapers.weWsItems = []
                    wallpapers.weWsLoadedSig = ""
                    wallpapers.weWsTotal = 0
                    wallpapers.weWsPage = 1
                    wallpapers.weWsHasMore = false
                }
                applyNavSnapshot(snap)
                commitNavSnapshot()
                return
            }
            // Fallback if no pre-author snapshot exists (e.g. restored directly into an author view)
            wallpapers.weWsAuthorId = ""
            wallpapers.weWsAuthorName = ""
            wallpapers.weWsQuery = ""
            if (wallpapers.weWsSort === "title")
                wallpapers.weWsSort = "trend"
            selectedId = ""
            wallpapers.fetchWeWorkshop(1, false)
        }

        readonly property string whBrowsingUploader: wallpapers.whUploaderFromQuery(wallpapers.whQuery)

        function browseWhUploader(username: string) {
            const name = String(username || "").trim().replace(/^@/, "")
            if (name === "")
                return
            if (whBrowsingUploader === "") {
                if (navCommitTimer.running)
                    commitNavSnapshot()
                preUploaderNavSnapshot = captureNavState()
            }
            openDropdown = ""
            fullScreenPreview = false
            whHiddenView = false
            clearMultiSelect()
            searchWallhavenQuery("@" + name)
            if (wallpapers.isFavoriteUploader(name))
                wallpapers.fetchWhUploaderTotal(name)
            wallpapers.showToast(qsTr("Uploader: @%1").arg(name))
        }

        function clearWhUploader() {
            if (wallpapers.whUploaderFromQuery(wallpapers.whQuery) === "")
                return
            openDropdown = ""
            clearMultiSelect()
            wallpapers.whRequestId++
            wallpapers.whLoading = false
            wallpapers.whError = ""
            if (preUploaderNavSnapshot !== null) {
                const snap = preUploaderNavSnapshot
                preUploaderNavSnapshot = null
                if (snap.tab !== "wallhaven") {
                    const prevQ = snap.whQuery || ""
                    wallpapers.whQuery = wallpapers.whUploaderFromQuery(prevQ) === "" ? prevQ : ""
                    wallpapers.whItems = []
                    wallpapers.whLoadedSig = ""
                    wallpapers.whTotal = 0
                    wallpapers.whPage = 1
                    wallpapers.whLastPage = 1
                }
                applyNavSnapshot(snap)
                commitNavSnapshot()
                return
            }
            wallpapers.whQuery = ""
            searchInput.text = ""
            selectedId = ""
            wallpapers.fetchWallhaven(1, false)
        }

        function setWhHiddenView(on: bool) {
            if (whHiddenView === on)
                return
            if (navCommitTimer.running)
                commitNavSnapshot()
            saveTabState(lastTabKey)
            whHiddenView = on
            openDropdown = ""
            selectedId = ""
            clearMultiSelect()
            const newKey = wallpapers.tabStateKey(activeTab, wallpapers.weSubTab, whHiddenView, galleryFilter)
            restoreTabSelection(newKey)
            searchInput.text = on ? whHiddenSearch : wallpapers.whQuery
            if (!on && (wallpapers.whItems.length === 0 || wallpapers.whLoadedSig !== wallpapers.whQuerySig()) && !wallpapers.whLoading)
                wallpapers.fetchWallhaven(1, false)
        }

        property bool multiSelectMode: false
        property var multiSelectedMap: ({})
        property int multiSelectedRev: 0
        property int lastAnchorIndex: -1

        readonly property var multiSelectedItems: {
            void multiSelectedRev
            const list = activeItems
            const sel = []
            for (let i = 0; i < list.length; i++) {
                const it = list[i]
                if (it && it.id && multiSelectedMap[String(it.id).toLowerCase()])
                    sel.push(it)
            }
            return sel
        }

        readonly property int multiSelectedCount: multiSelectedItems.length

        readonly property var multiSelectedSummary: {
            void wallpapers.favoriteMap
            void wallpapers.savedRev
            void wallpapers.weWsStateRev
            void wallpapers.stateRev
            const items = multiSelectedItems
            let favCount = 0
            const whUnsaved = []
            const wsUnsubIds = []
            const wsSubIds = []
            const seenUnsub = {}
            const seenSub = {}
            for (let i = 0; i < items.length; i++) {
                const it = items[i]
                if (!it)
                    continue
                if (wallpapers.isFavoriteItem(it))
                    favCount++
                if (it.kind === "wallhaven" && it.fullUrl && !wallpapers.isWhSaved(it))
                    whUnsaved.push(it)
                if (it.kind === "we_workshop" && it.wsId) {
                    const st = wallpapers.weWorkshopState(it.wsId)
                    if (st.subscribed) {
                        if (!seenSub[it.wsId]) {
                            seenSub[it.wsId] = true
                            wsSubIds.push(it.wsId)
                        }
                    } else if (!seenUnsub[it.wsId]) {
                        seenUnsub[it.wsId] = true
                        wsUnsubIds.push(it.wsId)
                    }
                } else if (it.kind === "we" && it.weSource === "workshop" && (it.workshopId || "") !== "") {
                    const wid = String(it.workshopId)
                    if (!seenSub[wid]) {
                        seenSub[wid] = true
                        wsSubIds.push(wid)
                    }
                }
            }
            return {
                favCount: favCount,
                allFav: items.length > 0 && favCount === items.length,
                whUnsaved: whUnsaved,
                wsUnsubIds: wsUnsubIds,
                wsSubIds: wsSubIds
            }
        }

        function isMultiSelected(id: string): bool {
            const k = String(id || "").toLowerCase()
            return k !== "" && !!multiSelectedMap[k]
        }

        function clearMultiSelect() {
            const hadAny = multiSelectMode || Object.keys(multiSelectedMap).length > 0
            multiSelectMode = false
            multiSelectedMap = ({})
            lastAnchorIndex = -1
            if (hadAny)
                multiSelectedRev++
        }

        function toggleMultiSelectId(id: string) {
            const k = String(id || "").toLowerCase()
            if (k === "")
                return
            const next = Object.assign({}, multiSelectedMap)
            if (next[k]) {
                delete next[k]
            } else {
                next[k] = true
                multiSelectMode = true
            }
            multiSelectedMap = next
            multiSelectedRev++
            if (Object.keys(next).length === 0)
                multiSelectMode = false
        }

        function toggleMultiSelectIndex(idx: int) {
            if (idx < 0 || idx >= activeItems.length)
                return
            const it = activeItems[idx]
            if (!it || !it.id)
                return
            lastAnchorIndex = idx
            toggleMultiSelectId(it.id)
        }

        function selectRangeTo(idx: int) {
            if (activeItems.length === 0 || idx < 0 || idx >= activeItems.length)
                return
            const anchor = lastAnchorIndex >= 0 && lastAnchorIndex < activeItems.length
                ? lastAnchorIndex
                : (selectedIndex >= 0 ? selectedIndex : idx)
            const lo = Math.min(anchor, idx)
            const hi = Math.max(anchor, idx)
            const next = Object.assign({}, multiSelectedMap)
            for (let i = lo; i <= hi; i++) {
                const it = activeItems[i]
                if (it && it.id)
                    next[String(it.id).toLowerCase()] = true
            }
            multiSelectedMap = next
            multiSelectMode = true
            multiSelectedRev++
        }

        function selectAllVisible() {
            if (activeItems.length === 0)
                return
            const next = {}
            for (let i = 0; i < activeItems.length; i++) {
                const it = activeItems[i]
                if (it && it.id)
                    next[String(it.id).toLowerCase()] = true
            }
            multiSelectedMap = next
            multiSelectMode = true
            multiSelectedRev++
        }

        function switchWeSubTab(sub: string) {
            switchWeSubTabEx(sub, false, false)
        }

        function switchWeSubTabEx(sub: string, preserveAuthor: bool, skipFetch: bool) {
            const clearingAuthorOnWs = sub === "workshop" && !preserveAuthor && wallpapers.weWsAuthorId !== ""
            if (wallpapers.weSubTab === sub && !clearingAuthorOnWs)
                return
            if (navCommitTimer.running)
                commitNavSnapshot()
            saveTabState(lastTabKey)
            wallpapers.weSubTab = sub
            if (!preserveAuthor && wallpapers.weWsAuthorId !== "") {
                wallpapers.weWsAuthorId = ""
                wallpapers.weWsAuthorName = ""
                wallpapers.weWsQuery = ""
                preAuthorNavSnapshot = null
                if (wallpapers.weWsSort === "title")
                    wallpapers.weWsSort = "trend"
            }
            openDropdown = ""
            selectedId = ""
            weSettingsOpen = false
            weColorPickerKey = ""
            clearMultiSelect()
            const newKey = wallpapers.tabStateKey(activeTab, sub, whHiddenView, galleryFilter)
            const hadSaved = clearingAuthorOnWs ? false : restoreTabSelection(newKey)
            if (sub === "workshop") {
                searchInput.text = wallpapers.weWsQuery
                if (!skipFetch && (clearingAuthorOnWs || wallpapers.weWsLoadedSig !== wallpapers.weWsQuerySig() || (wallpapers.weWsItems.length === 0 && !wallpapers.weWsLoading)))
                    wallpapers.fetchWeWorkshop(1, false)
            } else if (sub === "hidden") {
                searchInput.text = weHiddenSearch
            } else {
                searchInput.text = weSearch
                if (!hadSaved)
                    syncSelectionToCurrent()
            }
        }

        function toggleWeSettingsDrawer() {
            const p = selectedWeProjectPath
            if (p === "")
                return
            if (weSettingsOpen) {
                weSettingsOpen = false
                weColorPickerKey = ""
                return
            }
            weSettingsOpen = true
            weColorPickerKey = ""
            wallpapers.weFetchProperties(p)
        }

        onActiveTabChanged: {
            if (navRestoring)
                return
            saveTabState(lastTabKey)
            wallpapers.lastTab = activeTab
            if (activeTab !== "styles")
                prevBrowseTab = activeTab
            openDropdown = ""
            closeContextMenu()
            fullScreenPreview = false
            mediaLightbox.open = false
            mediaLightbox.stopVideo()
            dbAcTimer.stop()
            mediaCtrl.dbAutocomplete = []
            weSettingsOpen = false
            weColorPickerKey = ""
            selectedId = ""
            clearMultiSelect()
            const newKey = wallpapers.tabStateKey(activeTab, wallpapers.weSubTab, whHiddenView, galleryFilter)
            const hadSaved = (activeTab !== "styles" && !isMediaTab) ? restoreTabSelection(newKey) : false
            if (activeTab === "wallhaven") {
                searchInput.text = whHiddenView ? whHiddenSearch : wallpapers.whQuery
                if (!whHiddenView && (wallpapers.whItems.length === 0 || wallpapers.whLoadedSig !== wallpapers.whQuerySig()) && !wallpapers.whLoading)
                    wallpapers.fetchWallhaven(1, false)
            } else if (activeTab === "gallery") {
                searchInput.text = gallerySearch
                library.refresh()
                if (Date.now() - wallpapers.lastLocalMtimeMs > 15000)
                    wallpapers.refreshLocalMtimes()
                if (!hadSaved && galleryFilter !== "__hidden__")
                    syncSelectionToCurrent()
            } else if (activeTab === "we") {
                if (wallpapers.weSubTab === "workshop") {
                    searchInput.text = wallpapers.weWsQuery
                    if ((wallpapers.weWsItems.length === 0 || wallpapers.weWsLoadedSig !== wallpapers.weWsQuerySig()) && !wallpapers.weWsLoading)
                        wallpapers.fetchWeWorkshop(1, false)
                } else if (wallpapers.weSubTab === "hidden") {
                    searchInput.text = weHiddenSearch
                } else {
                    searchInput.text = weSearch
                    if (Date.now() - wallpapers.lastWeScanMs > 15000)
                        wallpapers.scanWallpaperEngine()
                    if (!hadSaved)
                        syncSelectionToCurrent()
                }
            } else if (activeTab === "booru") {
                searchInput.text = mediaCtrl.dbQuery
                mediaCtrl.activateTab("booru")
            } else if (activeTab === "pawchive") {
                searchInput.text = mediaCtrl.pwProfile !== null ? mediaCtrl.pwProfileQuery : mediaCtrl.pwQuery
                mediaCtrl.activateTab("pawchive")
            } else if (activeTab === "favorites") {
                searchInput.text = favSearch
            }
        }

        function selectIndex(idx: int) {
            if (activeItems.length === 0)
                return
            userSelected = true
            const clamped = Math.max(0, Math.min(activeItems.length - 1, idx))
            selectedId = activeItems[clamped].id
            if (lastTabKey !== "" && lastTabKey !== "styles")
                wallpapers.tabSelectedId[lastTabKey] = selectedId
            thumbGrid.positionViewAtIndex(clamped, GridView.Contain)
            // Auto-paginate Wallhaven or Steam Workshop when arrow-keying near the end
            if (activeTab === "wallhaven" && !whHiddenView && clamped >= activeItems.length - 6
                && !wallpapers.whLoading && wallpapers.whPage < wallpapers.whLastPage) {
                wallpapers.fetchWallhaven(wallpapers.whPage + 1, true)
            } else if (activeTab === "we" && wallpapers.weSubTab === "workshop"
                && clamped >= activeItems.length - 8
                && !wallpapers.weWsLoading && wallpapers.weWsHasMore) {
                wallpapers.fetchWeWorkshop(wallpapers.weWsPage + 1, true)
            }
        }

        function syncSelectionToCurrent() {
            const list = (activeTab === "gallery" && galleryFilter !== "__hidden__") ? filteredGalleryItems
                : (activeTab === "we" && wallpapers.weSubTab === "installed") ? filteredWeItems : []
            if (list.length === 0)
                return
            const curKey = wallpapers.tabStateKey(activeTab, wallpapers.weSubTab, whHiddenView, galleryFilter)
            const hasSavedScroll = wallpapers.tabScrollY[curKey] !== undefined
            if (currentWallpaperNorm !== "") {
                for (let i = 0; i < list.length; i++) {
                    if (list[i].norm === currentWallpaperNorm) {
                        selectedId = list[i].id
                        if (!hasSavedScroll)
                            thumbGrid.positionViewAtIndex(i, GridView.Center)
                        return
                    }
                }
            }
            if (selectedId === "")
                selectedId = list[0].id
        }

        function applyItem(item: var, screen: int) {
            if (!item)
                return
            if (item.kind === "wallhaven") {
                wallpapers.downloadWallhaven(item, "set", screen)
                return
            }
            if (item.kind === "we") {
                wallpapers.applyWeWallpaper(item, screen)
                if (weSettingsOpen && item.path)
                    wallpapers.weFetchProperties(item.path)
                return
            }
            if (item.kind === "we_workshop") {
                const inst = wallpapers.findInstalledWeByWorkshopId(item.wsId)
                if (inst) {
                    wallpapers.applyWeWallpaper(inst, screen)
                } else {
                    const st = wallpapers.weWorkshopState(item.wsId)
                    if (!st.downloading && !st.downloadPending && st.busyAction === "")
                        wallpapers.subscribeWeWorkshop(item.wsId, true)
                }
                return
            }
            wallpapers.applyLocalStaticFile(item.path, screen)
        }

        function applyRandomFromActive() {
            const pool = activeItems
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

        function searchWallhavenQuery(q: string) {
            let cleaned = String(q || "").trim()
            const urlMatch = cleaned.match(/wallhaven\.cc\/w\/([a-z0-9]{6})/i)
            if (urlMatch)
                cleaned = "like:" + urlMatch[1]
            whHiddenView = false
            activeTab = "wallhaven"
            wallpapers.whQuery = cleaned
            searchInput.text = cleaned
            selectedId = ""
            wallpapers.fetchWallhaven(1, false)
        }

        function searchWallhavenTag(tag: var) {
            if (!tag)
                return
            const tid = tag.id || 0
            const q = tid > 0 ? ("id:" + tid) : String(tag.name || "")
            if (q === "")
                return
            searchWallhavenQuery(q)
            if (tid > 0 && tag.name)
                wallpapers.showToast(qsTr("Tag: %1 (id:%2)").arg(tag.name).arg(tid))
        }

        function openAddFolderDialog(mode: string) {
            folderDialogMode = mode || "add"
            pickingFolder = true
            folderDialog.title = folderDialogMode === "saveDir"
                ? qsTr("Choose Wallhaven Save Folder")
                : folderDialogMode === "mediaDlDir"
                    ? qsTr("Choose Booru & Pawchive Download Folder")
                    : qsTr("Add Wallpaper Folder")
            const startDir = folderDialogMode === "mediaDlDir"
                ? mediaCtrl.effectiveDownloadDir()
                : (wallpapers.effectiveFolders.length > 0 ? wallpapers.folderDirOf(wallpapers.effectiveFolders[0]) : "")
            if (startDir !== "")
                folderDialog.currentFolder = wallpapers.pathToFileUrl(startDir)
            folderDialog.open()
        }

        function openSettingsSection(sec: string) {
            const target = (sec && sec !== "" && sec !== "media") ? sec : (sec === "media" ? "accounts" : "general")
            settingsSubTab = target
            activeTab = "styles"
            if (typeof settingsFlick !== "undefined" && settingsFlick)
                settingsFlick.contentY = 0
            if (target === "accounts" || target === "storage") {
                mediaCtrl.ensureBridge(() => {
                    if (!mediaCtrl.statusSyncedOnce) {
                        mediaCtrl.statusSyncedOnce = true
                        mediaCtrl.pwSyncStatus()
                        mediaCtrl.dbSyncStatus()
                    }
                })
            }
            keyScope.forceActiveFocus()
        }

        function openMediaSettings(sec: string) {
            openSettingsSection(sec || "accounts")
        }

        function openBooruPost(post: var) {
            if (!post)
                return
            const list = booruView.visiblePosts
            mediaLbSource = "danbooru"
            mediaLbIndex = list.findIndex(x => x && String(x.id) === String(post.id))
            mediaCtrl.dbOpenPost(post)
            mediaLightbox.source = "danbooru"
            mediaLightbox.open = true
            keyScope.forceActiveFocus()
        }

        function openPawchivePost(post: var) {
            if (!post)
                return
            const list = pawchiveView.activePostList
            mediaLbSource = "pawchive"
            mediaLbIndex = list.findIndex(x => x && x.key === post.key)
            mediaCtrl.pwOpenPost(post.service, post.user, post.id, post)
            mediaLightbox.source = "pawchive"
            mediaLightbox.open = true
            keyScope.forceActiveFocus()
        }

        function stepMediaLightboxPost(delta: int) {
            if (mediaLbSource === "pawchive") {
                const list = pawchiveView.activePostList
                if (list.length === 0)
                    return
                const next = (mediaLbIndex + delta + list.length) % list.length
                mediaLbIndex = next
                const p = list[next]
                mediaCtrl.pwOpenPost(p.service, p.user, p.id, p)
            } else if (mediaLbSource === "danbooru") {
                const list = booruView.visiblePosts
                if (list.length === 0)
                    return
                const next = (mediaLbIndex + delta + list.length) % list.length
                mediaLbIndex = next
                mediaCtrl.dbOpenPost(list[next])
            }
        }

        function runMediaSearch(rawText: string) {
            const q = String(rawText || "").trim()
            mediaCtrl.dbAutocomplete = []
            if (activeTab === "pawchive") {
                if (mediaCtrl.pwProfile !== null) {
                    mediaCtrl.pwProfileQuery = q
                    mediaCtrl.pwFetchCreatorPosts(0, false)
                } else {
                    mediaCtrl.pwQuery = q
                    if (mediaCtrl.pwSubTab === "creators") {
                        mediaCtrl.pwFetchCreators(1, false, false)
                    } else if (mediaCtrl.pwSubTab === "tags") {
                        mediaCtrl.pwFetchTags(q)
                    } else if (q === "" && mediaCtrl.pwSubTab === "popular") {
                        mediaCtrl.pwFetchPopular(0, false)
                    } else {
                        mediaCtrl.pwSubTab = "posts"
                        mediaCtrl.pwFetchPosts(0, false)
                    }
                }
            } else if (activeTab === "booru") {
                mediaCtrl.dbQuery = q
                if (mediaCtrl.dbSubTab === "pools") {
                    mediaCtrl.dbFetchPools(q, 1, false)
                } else if (mediaCtrl.dbSubTab === "artists") {
                    mediaCtrl.dbFetchArtists(q, 1, false)
                } else {
                    if (mediaCtrl.dbSubTab === "popular" || mediaCtrl.dbSubTab === "hidden")
                        mediaCtrl.dbSubTab = "posts"
                    mediaCtrl.dbFetchPosts(1, false)
                }
            }
        }

        function applyBooruTag(tag: string, mode: string) {
            const t = String(tag || "").trim()
            if (t === "")
                return
            let nextQ = ""
            if (mode === "exclude")
                nextQ = (mediaCtrl.dbQuery.trim() + " -" + t).trim()
            else if (mode === "add")
                nextQ = (mediaCtrl.dbQuery.trim() + " " + t).trim()
            else
                nextQ = t
            activeTab = "booru"
            mediaCtrl.dbSubTab = "posts"
            mediaCtrl.dbActivePool = null
            mediaCtrl.dbActiveArtist = ""
            mediaCtrl.dbQuery = nextQ
            searchInput.text = nextQ
            mediaCtrl.dbFetchPosts(1, false)
        }

        function insertBooruAutocomplete(val: string) {
            const raw = searchInput.text
            const parts = raw.split(/\s+/)
            if (parts.length <= 1) {
                searchInput.text = val + " "
            } else {
                parts[parts.length - 1] = val
                searchInput.text = parts.join(" ") + " "
            }
            mediaCtrl.dbAutocomplete = []
            searchInput.forceActiveFocus()
        }

        function closeContextMenu(): bool {
            if (!menu)
                return false
            menu.close()
            menuDismissedAt = Date.now()
            return true
        }

        function openItemMenu(item: var, position: point) {
            if (!item)
                return
            if (item.kind === "wallhaven" && item.whId && !wallpapers.whDetailCache[item.whId])
                wallpapers.fetchWallhavenDetail(item.whId)
            menu?.close()
            const screen = surface.Screen
            menu = itemMenuComponent.createObject(null, {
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

        function refreshSelectedAuthor() {
            const a = selectedWeAuthor
            if (a && a.authorCount < 0 && (a.authorSteamId !== "" || a.wsId !== ""))
                weAuthorTimer.restart()
        }

        function present() {
            fadeOut.stop()
            closing = false
            openedAt = Date.now()
            reveal = 0
            if (isMediaTab) {
                mediaCtrl.cancelRelayStop()
                mediaCtrl.ensureRelay()
            }
            visible = true
            requestActivate()
            keyScope.forceActiveFocus()
            fadeIn.restart()
            outsideClickTimer.restart()
            refreshSelectedAuthor()
        }

        function captureNavState(): var {
            const curWeSub = wallpapers.weSubTab
            const wsSig = wallpapers.weWsQuerySig()
            const whSig = wallpapers.whQuerySig()
            return {
                locKey: navLocKey,
                tab: activeTab,
                weSubTab: curWeSub,
                selectedId: selectedId,
                scrollY: (activeTab !== "styles" && !isMediaTab) ? Math.max(0, thumbGrid.contentY) : 0,
                weTypeFilter: weTypeFilter,
                weSearch: weSearch,
                weWsAuthorId: wallpapers.weWsAuthorId,
                weWsAuthorName: wallpapers.weWsAuthorName,
                weWsSort: wallpapers.weWsSort,
                weWsTrendDays: wallpapers.weWsTrendDays,
                weWsQuery: wallpapers.weWsQuery,
                weWsTypeMask: wallpapers.weWsTypeMask,
                weWsResolution: wallpapers.weWsResolution,
                weWsGenresOff: (wallpapers.weWsGenresOff || []).slice(),
                weWsAgeMask: wallpapers.weWsAgeMask,
                weWsApprovedOnly: wallpapers.weWsApprovedOnly,
                weWsAudioOnly: wallpapers.weWsAudioOnly,
                weWsCustomizableOnly: wallpapers.weWsCustomizableOnly,
                wsCache: (activeTab === "we" && curWeSub === "workshop"
                    && wallpapers.weWsLoadedSig === wsSig && wallpapers.weWsItems.length > 0)
                    ? {
                        sig: wsSig,
                        items: wallpapers.weWsItems.slice(),
                        page: wallpapers.weWsPage,
                        hasMore: wallpapers.weWsHasMore,
                        total: wallpapers.weWsTotal
                    } : null,
                whSorting: wallpapers.whSorting,
                whOrder: wallpapers.whOrder,
                whTopRange: wallpapers.whTopRange,
                whCategories: wallpapers.whCategories,
                whPurity: wallpapers.whPurity,
                whAtleast: wallpapers.whAtleast,
                whExactRes: wallpapers.whExactRes,
                whRatios: wallpapers.whRatios,
                whColor: wallpapers.whColor,
                whAiFilter: wallpapers.whAiFilter,
                whQuery: wallpapers.whQuery,
                whCache: (activeTab === "wallhaven"
                    && wallpapers.whLoadedSig === whSig && wallpapers.whItems.length > 0)
                    ? {
                        sig: whSig,
                        items: wallpapers.whItems.slice(),
                        page: wallpapers.whPage,
                        lastPage: wallpapers.whLastPage,
                        total: wallpapers.whTotal,
                        seed: wallpapers.whSeed
                    } : null,
                galleryFilter: galleryFilter,
                gallerySearch: gallerySearch,
                sortMode: wallpapers.sortMode,
                favSourceFilter: favSourceFilter,
                favSearch: favSearch,
                whHiddenView: whHiddenView,
                whHiddenSearch: whHiddenSearch,
                weHiddenSearch: weHiddenSearch,
                dbSubTab: mediaCtrl.dbSubTab,
                dbQuery: mediaCtrl.dbQuery,
                pwSubTab: mediaCtrl.pwSubTab,
                pwQuery: mediaCtrl.pwQuery,
                pwActiveTag: mediaCtrl.pwActiveTag,
                pwProfileKey: mediaCtrl.pwProfile ? mediaCtrl.pwProfile.key : "",
                pwProfileName: mediaCtrl.pwProfile ? (mediaCtrl.pwProfile.name || mediaCtrl.pwProfile.id || "") : ""
            }
        }

        function commitNavSnapshot() {
            navCommitTimer.stop()
            if (navRestoring)
                return
            const snap = captureNavState()
            if (navIndex >= 0 && navIndex < navHistory.length && navHistory[navIndex].locKey === snap.locKey) {
                const cur = navHistory[navIndex]
                if (snap.wsCache) cur.wsCache = snap.wsCache
                if (snap.whCache) cur.whCache = snap.whCache
                if (snap.weWsAuthorName !== "") cur.weWsAuthorName = snap.weWsAuthorName
                return
            }
            const next = navHistory.slice(0, navIndex + 1)
            next.push(snap)
            const maxEntries = 40
            if (next.length > maxEntries)
                next.splice(0, next.length - maxEntries)
            const keepCacheFrom = Math.max(0, next.length - 12)
            for (let i = 0; i < keepCacheFrom; i++) {
                if (next[i]) {
                    next[i].wsCache = null
                    next[i].whCache = null
                }
            }
            navHistory = next
            navIndex = next.length - 1
        }

        function stampCurrentNavCache(kind: string, sig: string) {
            if (navIndex < 0 || navIndex >= navHistory.length)
                return
            const cur = navHistory[navIndex]
            if (!cur || cur.locKey !== navLocKey)
                return
            if (kind === "ws" && cur.tab === "we" && cur.weSubTab === "workshop" && sig === wallpapers.weWsQuerySig()) {
                cur.wsCache = wallpapers.weWsItems.length > 0 ? {
                    sig: sig,
                    items: wallpapers.weWsItems.slice(),
                    page: wallpapers.weWsPage,
                    hasMore: wallpapers.weWsHasMore,
                    total: wallpapers.weWsTotal
                } : null
                if (wallpapers.weWsAuthorName !== "")
                    cur.weWsAuthorName = wallpapers.weWsAuthorName
            } else if (kind === "wh" && cur.tab === "wallhaven" && sig === wallpapers.whQuerySig()) {
                cur.whCache = wallpapers.whItems.length > 0 ? {
                    sig: sig,
                    items: wallpapers.whItems.slice(),
                    page: wallpapers.whPage,
                    lastPage: wallpapers.whLastPage,
                    total: wallpapers.whTotal,
                    seed: wallpapers.whSeed
                } : null
            }
        }

        function applyNavSnapshot(snap: var) {
            if (!snap)
                return
            navRestoring = true
            navCommitTimer.stop()
            whSearchDebounce.stop()
            weWsSearchDebounce.stop()
            menu?.close()
            openDropdown = ""
            fullScreenPreview = false
            mediaLightbox.open = false
            mediaLightbox.stopVideo()
            dbAcTimer.stop()
            mediaCtrl.dbAutocomplete = []
            weSettingsOpen = false
            weColorPickerKey = ""
            clearMultiSelect()

            const snapIsMedia = snap.tab === "booru" || snap.tab === "pawchive"
            const targetY = (snap.tab !== "styles" && !snapIsMedia) ? Math.max(0, snap.scrollY || 0) : 0
            pendingRestoreScrollY = targetY
            restoringScroll = true

            let needWhFetch = false
            let needWsFetch = false

            if ((snap.tab !== "we" || snap.weSubTab !== "workshop")
                && wallpapers.weWsAuthorId !== "" && (snap.weWsAuthorId || "") === "") {
                wallpapers.weWsReqId++
                wallpapers.weWsLoading = false
                wallpapers.weWsError = ""
                wallpapers.weWsAuthorId = ""
                wallpapers.weWsAuthorName = ""
                wallpapers.weWsQuery = snap.weWsQuery || ""
                wallpapers.weWsSort = (snap.weWsSort && snap.weWsSort !== "title") ? snap.weWsSort : "trend"
                if (snap.tab !== "we")
                    wallpapers.weSubTab = snap.weSubTab || "installed"
                wallpapers.weWsItems = []
                wallpapers.weWsLoadedSig = ""
                wallpapers.weWsTotal = 0
                wallpapers.weWsPage = 1
                wallpapers.weWsHasMore = false
            }
            if (snap.tab !== "wallhaven"
                && wallpapers.whUploaderFromQuery(wallpapers.whQuery) !== ""
                && wallpapers.whUploaderFromQuery(snap.whQuery || "") === "") {
                wallpapers.whRequestId++
                wallpapers.whLoading = false
                wallpapers.whError = ""
                wallpapers.whQuery = snap.whQuery || ""
                wallpapers.whItems = []
                wallpapers.whLoadedSig = ""
                wallpapers.whTotal = 0
                wallpapers.whPage = 1
                wallpapers.whLastPage = 1
            }

            if (snap.tab === "we") {
                wallpapers.weSubTab = snap.weSubTab || "installed"
                if (wallpapers.weSubTab === "workshop") {
                    wallpapers.weWsAuthorId = snap.weWsAuthorId || ""
                    wallpapers.weWsAuthorName = snap.weWsAuthorName || ""
                    wallpapers.weWsSort = snap.weWsSort || "trend"
                    wallpapers.weWsTrendDays = snap.weWsTrendDays || 7
                    wallpapers.weWsQuery = snap.weWsQuery || ""
                    wallpapers.weWsTypeMask = snap.weWsTypeMask || "1111"
                    wallpapers.weWsResolution = snap.weWsResolution || ""
                    wallpapers.weWsGenresOff = Array.isArray(snap.weWsGenresOff) ? snap.weWsGenresOff.slice() : []
                    wallpapers.weWsAgeMask = snap.weWsAgeMask || "100"
                    wallpapers.weWsApprovedOnly = !!snap.weWsApprovedOnly
                    wallpapers.weWsAudioOnly = !!snap.weWsAudioOnly
                    wallpapers.weWsCustomizableOnly = !!snap.weWsCustomizableOnly
                    const targetSig = wallpapers.weWsQuerySig()
                    if (wallpapers.weWsLoadedSig === targetSig && wallpapers.weWsItems.length > 0) {
                        wallpapers.weWsReqId++
                        wallpapers.weWsLoading = false
                        wallpapers.weWsError = ""
                    } else if (snap.wsCache && snap.wsCache.sig === targetSig && snap.wsCache.items && snap.wsCache.items.length > 0) {
                        wallpapers.weWsReqId++
                        wallpapers.weWsLoading = false
                        wallpapers.weWsError = ""
                        wallpapers.weWsItems = snap.wsCache.items.slice()
                        wallpapers.weWsPage = snap.wsCache.page || 1
                        wallpapers.weWsHasMore = !!snap.wsCache.hasMore
                        wallpapers.weWsTotal = snap.wsCache.total || snap.wsCache.items.length
                        wallpapers.weWsLoadedSig = targetSig
                    } else {
                        needWsFetch = true
                    }
                } else if (wallpapers.weSubTab === "hidden") {
                    weHiddenSearch = snap.weHiddenSearch || ""
                } else {
                    weTypeFilter = snap.weTypeFilter || "all"
                    weSearch = snap.weSearch || ""
                }
            } else if (snap.tab === "wallhaven") {
                whHiddenView = !!snap.whHiddenView
                whHiddenSearch = snap.whHiddenSearch || ""
                const whChanged = wallpapers.whSorting !== snap.whSorting
                    || wallpapers.whOrder !== snap.whOrder
                    || wallpapers.whTopRange !== snap.whTopRange
                    || wallpapers.whCategories !== snap.whCategories
                    || wallpapers.whPurity !== snap.whPurity
                    || wallpapers.whAtleast !== snap.whAtleast
                    || wallpapers.whExactRes !== !!snap.whExactRes
                    || wallpapers.whRatios !== snap.whRatios
                    || wallpapers.whColor !== snap.whColor
                    || wallpapers.whAiFilter !== !!snap.whAiFilter
                wallpapers.whSorting = snap.whSorting || "favorites"
                wallpapers.whOrder = snap.whOrder || "desc"
                wallpapers.whTopRange = snap.whTopRange || "1M"
                wallpapers.whCategories = snap.whCategories || "110"
                wallpapers.whPurity = snap.whPurity || "100"
                wallpapers.whAtleast = snap.whAtleast || ""
                wallpapers.whExactRes = !!snap.whExactRes
                wallpapers.whRatios = snap.whRatios || ""
                wallpapers.whColor = snap.whColor || ""
                wallpapers.whAiFilter = !!snap.whAiFilter
                wallpapers.whQuery = snap.whQuery || ""
                if (whChanged)
                    wallpapers.saveWallhavenConfig()
                if (!whHiddenView) {
                    const targetSig = wallpapers.whQuerySig()
                    if (wallpapers.whLoadedSig === targetSig && wallpapers.whItems.length > 0) {
                        wallpapers.whRequestId++
                        wallpapers.whLoading = false
                        wallpapers.whError = ""
                    } else if (snap.whCache && snap.whCache.sig === targetSig && snap.whCache.items && snap.whCache.items.length > 0) {
                        wallpapers.whRequestId++
                        wallpapers.whLoading = false
                        wallpapers.whError = ""
                        wallpapers.whItems = snap.whCache.items.slice()
                        wallpapers.whPage = snap.whCache.page || 1
                        wallpapers.whLastPage = snap.whCache.lastPage || 1
                        wallpapers.whTotal = snap.whCache.total || snap.whCache.items.length
                        wallpapers.whSeed = snap.whCache.seed || ""
                        wallpapers.whLoadedSig = targetSig
                    } else {
                        needWhFetch = true
                    }
                }
            } else if (snap.tab === "gallery") {
                galleryFilter = snap.galleryFilter || "__all__"
                gallerySearch = snap.gallerySearch || ""
                wallpapers.sortMode = snap.sortMode || "default"
            } else if (snap.tab === "booru") {
                mediaCtrl.dbSubTab = snap.dbSubTab || "posts"
                mediaCtrl.dbQuery = snap.dbQuery || ""
            } else if (snap.tab === "pawchive") {
                mediaCtrl.pwSubTab = snap.pwSubTab || "popular"
                mediaCtrl.pwQuery = snap.pwQuery || ""
                mediaCtrl.pwActiveTag = snap.pwActiveTag || ""
                if ((!snap.pwProfileKey || snap.pwProfileKey === "") && mediaCtrl.pwProfile !== null)
                    mediaCtrl.pwCloseCreator()
            } else if (snap.tab === "favorites") {
                favSourceFilter = snap.favSourceFilter || "all"
                favSearch = snap.favSearch || ""
            }

            activeTab = snap.tab
            wallpapers.lastTab = snap.tab
            if (snap.tab !== "styles")
                prevBrowseTab = snap.tab

            if (snap.tab === "wallhaven")
                searchInput.text = whHiddenView ? whHiddenSearch : wallpapers.whQuery
            else if (snap.tab === "gallery")
                searchInput.text = gallerySearch
            else if (snap.tab === "we")
                searchInput.text = wallpapers.weSubTab === "workshop" ? wallpapers.weWsQuery
                    : wallpapers.weSubTab === "hidden" ? weHiddenSearch : weSearch
            else if (snap.tab === "booru")
                searchInput.text = mediaCtrl.dbQuery
            else if (snap.tab === "pawchive")
                searchInput.text = mediaCtrl.pwProfile !== null ? mediaCtrl.pwProfileQuery : mediaCtrl.pwQuery
            else if (snap.tab === "favorites")
                searchInput.text = favSearch

            const newKey = wallpapers.tabStateKey(activeTab, wallpapers.weSubTab, whHiddenView, galleryFilter)
            lastTabKey = newKey
            if (newKey !== "" && newKey !== "styles" && !snapIsMedia) {
                wallpapers.tabScrollY[newKey] = targetY
                wallpapers.tabSelectedId[newKey] = snap.selectedId || ""
            }

            selectedId = snap.selectedId || ""
            userSelected = selectedId !== "" || targetY > 0

            syncGridModel(true)
            if (activeTab !== "styles" && !snapIsMedia)
                scheduleScrollRestore(targetY)
            else {
                pendingRestoreScrollY = -1
                restoringScroll = false
            }

            if (needWhFetch)
                wallpapers.fetchWallhaven(1, false)
            else if (needWsFetch)
                wallpapers.fetchWeWorkshop(1, false)
            else if (snap.tab === "gallery")
                library.refresh()
            else if (snapIsMedia)
                mediaCtrl.activateTab(snap.tab)

            navRestoring = false
        }

        function navigateBack() {
            if (mediaLightbox.open) {
                mediaLightbox.open = false
                return
            }
            if (fullScreenPreview) {
                fullScreenPreview = false
                return
            }
            if (navCommitTimer.running)
                commitNavSnapshot()
            if (navIndex <= 0 || navHistory.length === 0)
                return
            navIndex = navIndex - 1
            applyNavSnapshot(navHistory[navIndex])
        }

        function navigateForward() {
            if (fullScreenPreview || mediaLightbox.open)
                return
            if (navCommitTimer.running)
                commitNavSnapshot()
            if (navIndex < 0 || navIndex >= navHistory.length - 1)
                return
            navIndex = navIndex + 1
            applyNavSnapshot(navHistory[navIndex])
        }

        function dismiss() {
            if (closing || !visible)
                return
            if (navCommitTimer.running)
                commitNavSnapshot()
            saveTabState(lastTabKey)
            closing = true
            openDropdown = ""
            closeContextMenu()
            fullScreenPreview = false
            mediaLightbox.stopVideo()
            dbAcTimer.stop()
            mediaCtrl.dbAutocomplete = []
            mediaCtrl.scheduleRelayStop()
            clearMultiSelect()
            outsideClickTimer.stop()
            whDetailTimer.stop()
            weAuthorTimer.stop()
            wePropsTimer.stop()
            whSearchDebounce.stop()
            weWsSearchDebounce.stop()
            fadeIn.stop()
            fadeOut.start()
        }

        function startOutsideClickWatch() {
            if (closing || !visible || wallpapers.weSteamBridgePath === "" || outsideClickProc.running)
                return
            outsideClickProc.command = [wallpapers.weSteamBridgePath, "watch-outside", "MatterWallpapersManager"]
            outsideClickProc.run()
        }

        title: "MatterWallpapersManager"
        flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.NoDropShadowWindowHint
        color: "transparent"
        x: area.x
        y: area.y
        width: area.width
        height: area.height

        ListModel {
            id: gridModel
        }

        Timer {
            id: scrollRestoreTimer

            interval: 24
            repeat: false
            onTriggered: window.applyPendingScrollRestore()
        }

        Timer {
            id: navCommitTimer

            interval: 16
            repeat: false
            onTriggered: window.commitNavSnapshot()
        }

        Timer {
            id: outsideClickTimer

            interval: 120
            onTriggered: window.startOutsideClickWatch()
        }

        Process {
            id: outsideClickProc

            format: "json"
            timeout: 3600000
            onFinished: {
                if (window.closing || !window.visible)
                    return
                const d = outsideClickProc.data
                if (d && d.outside) {
                    if (window.menu) {
                        // Any outside click dismisses the context menu first
                        // (previously swallowed here, leaving it stuck open
                        // because the popup never loses activation)
                        window.closeContextMenu()
                        outsideClickTimer.restart()
                        return
                    }
                    if (!window.pickingFolder) {
                        window.dismiss()
                        return
                    }
                    // Native FolderDialog was active; keep watching
                    outsideClickTimer.restart()
                    return
                }
                if (d && d.reason !== "closed" && window.visible && !window.closing)
                    outsideClickTimer.restart()
            }
        }

        Timer {
            id: whDetailTimer

            interval: 160
            onTriggered: {
                if (window.selectedItem && window.selectedItem.kind === "wallhaven")
                    wallpapers.fetchWallhavenDetail(window.selectedItem.whId)
            }
        }

        Timer {
            id: weAuthorTimer

            interval: 140
            onTriggered: {
                const a = window.selectedWeAuthor
                if (a && a.authorCount < 0 && (a.authorSteamId !== "" || a.wsId !== ""))
                    wallpapers.fetchWeAuthorInfo(a.authorSteamId, a.wsId, false)
            }
        }

        Timer {
            id: whSearchDebounce

            interval: 480
            onTriggered: {
                if (window.activeTab === "wallhaven" && !window.whHiddenView) {
                    wallpapers.whQuery = searchInput.text.trim()
                    window.selectedId = ""
                    wallpapers.fetchWallhaven(1, false)
                }
            }
        }

        Timer {
            id: weWsSearchDebounce

            interval: 520
            onTriggered: {
                if (window.activeTab === "we" && wallpapers.weSubTab === "workshop") {
                    wallpapers.weWsQuery = searchInput.text.trim()
                    window.selectedId = ""
                    wallpapers.fetchWeWorkshop(1, false)
                }
            }
        }

        Timer {
            id: wePropsTimer

            interval: 120
            onTriggered: {
                if (window.weSettingsOpen && window.selectedWeProjectPath !== "")
                    wallpapers.weFetchProperties(window.selectedWeProjectPath)
            }
        }

        Timer {
            id: dbAcTimer

            interval: 260
            onTriggered: {
                if (window.activeTab !== "booru")
                    return
                const parts = searchInput.text.trim().split(/\s+/)
                const last = parts.length > 0 ? parts[parts.length - 1] : ""
                if (last.length >= 2 && !last.startsWith("-"))
                    mediaCtrl.dbFetchAutocomplete(last)
                else
                    mediaCtrl.dbAutocomplete = []
            }
        }

        FolderDialog {
            id: folderDialog

            title: qsTr("Add Wallpaper Folder")
            onAccepted: {
                const chosen = wallpapers.urlToWindowsPath(selectedFolder)
                window.pickingFolder = false
                if (chosen !== "") {
                    if (window.folderDialogMode === "saveDir") {
                        wallpapers.whSaveFolder = chosen
                        wallpapers.saveWallhavenConfig()
                        wallpapers.addFolder(chosen)
                        wallpapers.showToast(qsTr("Updated save folder"))
                    } else if (window.folderDialogMode === "mediaDlDir") {
                        mediaCtrl.downloadDir = chosen
                        mediaCtrl.saveState()
                        mediaCtrl.showToast(qsTr("Updated media download folder"))
                    } else {
                        const filterId = wallpapers.addFolder(chosen)
                        if (filterId !== "" && window.activeTab === "gallery")
                            window.galleryFilter = filterId
                    }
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

        FileDialog {
            id: hashFileDialog

            title: qsTr("Choose File to Lookup by SHA-256 on Pawchive")
            onAccepted: {
                window.pickingFolder = false
                const p = wallpapers.urlToWindowsPath(selectedFile)
                if (p !== "") {
                    mediaCtrl.pwHashLookup("", p)
                    mediaCtrl.showToast(qsTr("Hashing & searching file on Pawchive…"))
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
            openedAt = Date.now()
            visible = true
            requestActivate()
            lastTabKey = wallpapers.tabStateKey(activeTab, wallpapers.weSubTab, whHiddenView, galleryFilter)
            const hadSaved = (activeTab !== "styles" && !isMediaTab) ? restoreTabSelection(lastTabKey) : false
            syncGridModel(true)
            if (activeTab === "wallhaven") {
                searchInput.text = whHiddenView ? whHiddenSearch : wallpapers.whQuery
            } else if (activeTab === "gallery") {
                searchInput.text = gallerySearch
                if (!hadSaved && galleryFilter !== "__hidden__")
                    syncSelectionToCurrent()
            } else if (activeTab === "we") {
                if (wallpapers.weSubTab === "workshop") {
                    searchInput.text = wallpapers.weWsQuery
                    if (wallpapers.weWsItems.length === 0 && !wallpapers.weWsLoading)
                        wallpapers.fetchWeWorkshop(1, false)
                } else if (wallpapers.weSubTab === "hidden") {
                    searchInput.text = weHiddenSearch
                } else {
                    searchInput.text = weSearch
                    if (!hadSaved)
                        syncSelectionToCurrent()
                }
            } else if (activeTab === "booru") {
                searchInput.text = mediaCtrl.dbQuery
                mediaCtrl.activateTab("booru")
            } else if (activeTab === "pawchive") {
                searchInput.text = mediaCtrl.pwProfile !== null ? mediaCtrl.pwProfileQuery : mediaCtrl.pwQuery
                mediaCtrl.activateTab("pawchive")
            } else if (activeTab === "favorites") {
                searchInput.text = favSearch
            }
            if (selectedWeAuthor !== null && selectedWeAuthor.authorCount < 0
                && (selectedWeAuthor.authorSteamId !== "" || selectedWeAuthor.wsId !== ""))
                weAuthorTimer.restart()
            navHistory = [captureNavState()]
            navIndex = 0
            keyScope.forceActiveFocus()
            outsideClickTimer.start()
        }

        onFrameSwapped: {
            if (shown)
                return
            shown = true
            fadeIn.start()
            if (pendingRestoreScrollY >= 0)
                applyPendingScrollRestore()
        }

        onActiveChanged: {
            if (visible && !closing && !active && !menu && !pickingFolder && Date.now() - openedAt > 420)
                dismiss()
        }

        onVisibleChanged: {
            if (visible)
                return
            closing = false
            mediaLightbox.stopVideo()
            menu?.close()
        }

        Component.onDestruction: {
            saveTabState(lastTabKey)
            scrollRestoreTimer.stop()
            navCommitTimer.stop()
            outsideClickTimer.stop()
            dbAcTimer.stop()
            mediaLightbox.stopVideo()
            menu?.destroy()
        }

        Connections {
            target: mediaCtrl
            function onLightboxRequested(src, item) {
                if (src === "pawchive") {
                    window.mediaLbSource = "pawchive"
                    window.mediaLbIndex = -1
                    mediaLightbox.source = "pawchive"
                    mediaLightbox.open = true
                }
            }
            function onPwQueryChanged() {
                if (window.activeTab === "pawchive" && mediaCtrl.pwProfile === null && !searchInput.activeFocus)
                    searchInput.text = mediaCtrl.pwQuery || ""
            }
            function onPwProfileChanged() {
                if (window.activeTab === "pawchive" && !searchInput.activeFocus)
                    searchInput.text = mediaCtrl.pwProfile !== null ? (mediaCtrl.pwProfileQuery || "") : (mediaCtrl.pwQuery || "")
            }
            function onDbQueryChanged() {
                if (window.activeTab === "booru" && !searchInput.activeFocus)
                    searchInput.text = mediaCtrl.dbQuery || ""
            }
        }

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
            function onSortModeChanged() {
                if (!window.navRestoring && window.shown && window.activeTab === "gallery")
                    window.resetCurrentTabScroll()
            }
            function onResetTabScrollRequested(tabKey) {
                if (window.lastTabKey === tabKey)
                    window.resetCurrentTabScroll()
            }
            function onWhQueryLoaded(sig) {
                window.stampCurrentNavCache("wh", sig)
            }
            function onWeWsQueryLoaded(sig) {
                window.stampCurrentNavCache("ws", sig)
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
            onFinished: {
                if (window.visible && !window.closing && mediaLightbox.open && mediaLightbox.isPlayableMedia)
                    mediaLightbox.syncVideoPlayback()
            }
        }

        SequentialAnimation {
            id: fadeOut

            NumberAnimation {
                target: window
                property: "reveal"
                to: 0
                duration: Math.max(100, wallpapers.settings.animationDuration - 30)
                easing.type: Easing.InCubic
            }

            ScriptAction {
                script: window.visible = false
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
            scale: 0.985 + window.reveal * 0.015
            transformOrigin: Item.Center
            clip: true

            transform: Translate {
                y: (1 - window.reveal) * 14
            }

            FocusScope {
                id: keyScope

                anchors.fill: parent
                focus: true

                // Bottom click catcher: any press on non-clickable surface
                // (empty grid space, gaps, labels) dismisses an open menu;
                // interactive items above consume their own presses first
                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                    onPressed: window.closeContextMenu()
                }

                Keys.onEscapePressed: {
                    if (mediaLightbox.open) {
                        mediaLightbox.open = false
                    } else if (mediaCtrl.dbAutocomplete.length > 0) {
                        mediaCtrl.dbAutocomplete = []
                    } else if (window.menu) {
                        window.closeContextMenu()
                    } else if (window.fullScreenPreview) {
                        window.fullScreenPreview = false
                    } else if (window.openDropdown !== "") {
                        window.openDropdown = ""
                    } else if (window.weSettingsOpen) {
                        window.weSettingsOpen = false
                        window.weColorPickerKey = ""
                    } else if (window.multiSelectMode || window.multiSelectedCount > 0) {
                        window.clearMultiSelect()
                    } else if (searchInput.text !== "") {
                        searchInput.text = ""
                        if (window.isMediaTab) {
                            window.runMediaSearch("")
                        } else if (window.activeTab === "wallhaven") {
                            if (window.whHiddenView) {
                                window.whHiddenSearch = ""
                            } else {
                                wallpapers.whQuery = ""
                                wallpapers.fetchWallhaven(1, false)
                            }
                        } else if (window.activeTab === "gallery") {
                            window.gallerySearch = ""
                        } else if (window.activeTab === "we") {
                            if (wallpapers.weSubTab === "workshop") {
                                wallpapers.weWsQuery = ""
                                if (wallpapers.weWsAuthorId === "")
                                    wallpapers.fetchWeWorkshop(1, false)
                            } else if (wallpapers.weSubTab === "hidden") {
                                window.weHiddenSearch = ""
                            } else {
                                window.weSearch = ""
                            }
                        } else if (window.activeTab === "favorites") {
                            window.favSearch = ""
                        }
                    } else if (window.activeTab === "pawchive" && mediaCtrl.pwProfile !== null) {
                        mediaCtrl.pwCloseCreator()
                    } else if (window.activeTab === "booru" && mediaCtrl.dbActivePool !== null) {
                        booruView.closePool()
                    } else if (window.activeTab === "booru" && mediaCtrl.dbActiveArtist !== "") {
                        booruView.closeArtist()
                    } else if (window.activeTab === "styles") {
                        window.activeTab = window.prevBrowseTab
                    } else if (window.activeTab === "wallhaven" && window.whHiddenView) {
                        window.setWhHiddenView(false)
                    } else if (window.activeTab === "wallhaven" && window.whBrowsingUploader !== "") {
                        window.clearWhUploader()
                    } else if (window.activeTab === "we" && wallpapers.weSubTab === "workshop" && wallpapers.weWsAuthorId !== "") {
                        window.clearWeAuthor()
                    } else {
                        window.dismiss()
                    }
                }
                Keys.onReturnPressed: {
                    if (window.activeTab !== "styles" && !window.isMediaTab && !mediaLightbox.open && window.selectedItem)
                        window.applyItem(window.selectedItem, -1)
                }
                Keys.onEnterPressed: {
                    if (window.activeTab !== "styles" && !window.isMediaTab && !mediaLightbox.open && window.selectedItem)
                        window.applyItem(window.selectedItem, -1)
                }
                Keys.onPressed: event => {
                    if (mediaLightbox.open) {
                        if (event.key === Qt.Key_Space && mediaLightbox.isPlayableMedia) { mediaLightbox.toggleVideoPlay(); event.accepted = true }
                        else if (event.key === Qt.Key_M && mediaLightbox.isPlayableMedia) { mediaLightbox.toggleVideoMute(); event.accepted = true }
                        else if (event.key === Qt.Key_J && mediaLightbox.isPlayableMedia) { mediaLightbox.seekVideoBy(-5); event.accepted = true }
                        else if (event.key === Qt.Key_L && mediaLightbox.isPlayableMedia) { mediaLightbox.seekVideoBy(5); event.accepted = true }
                        else if (event.key === Qt.Key_Left) { mediaLightbox.stepMedia(-1); event.accepted = true }
                        else if (event.key === Qt.Key_Right) { mediaLightbox.stepMedia(1); event.accepted = true }
                        else if (event.key === Qt.Key_Plus || event.key === Qt.Key_Equal) { mediaLightbox.setZoom(mediaLightbox.zoomLevel + 0.25); event.accepted = true }
                        else if (event.key === Qt.Key_Minus) { mediaLightbox.setZoom(mediaLightbox.zoomLevel - 0.25); event.accepted = true }
                        else if (event.key === Qt.Key_0) { mediaLightbox.setZoom(1.0); event.accepted = true }
                        return
                    }
                    if (event.key === Qt.Key_Back || ((event.modifiers & Qt.AltModifier) && event.key === Qt.Key_Left)) {
                        window.navigateBack()
                        event.accepted = true
                        return
                    }
                    if (event.key === Qt.Key_Forward || ((event.modifiers & Qt.AltModifier) && event.key === Qt.Key_Right)) {
                        window.navigateForward()
                        event.accepted = true
                        return
                    }
                    if (window.activeTab === "styles")
                        return
                    if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_F) {
                        searchInput.forceActiveFocus()
                        searchInput.selectAll()
                        event.accepted = true
                        return
                    }
                    if (event.key === Qt.Key_Slash && !searchInput.activeFocus) {
                        searchInput.forceActiveFocus()
                        searchInput.selectAll()
                        event.accepted = true
                        return
                    }
                    if (window.isMediaTab)
                        return
                    if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_A && !searchInput.activeFocus) {
                        window.selectAllVisible()
                        event.accepted = true
                        return
                    }
                    if (event.key === Qt.Key_Space && window.selectedItem) {
                        if (window.closeContextMenu())
                            return
                        window.fullScreenPreview = !window.fullScreenPreview
                        event.accepted = true
                        return
                    }
                    if (event.key === Qt.Key_S) {
                        if (window.multiSelectedCount > 0 && window.multiSelectedSummary.whUnsaved.length > 0) {
                            wallpapers.batchSaveWallhaven(window.multiSelectedSummary.whUnsaved)
                            window.clearMultiSelect()
                            event.accepted = true
                            return
                        }
                        if (window.selectedItem && window.selectedItem.kind === "wallhaven") {
                            wallpapers.downloadWallhaven(window.selectedItem, "save", -1)
                            event.accepted = true
                            return
                        }
                    }
                    if (event.key === Qt.Key_F && !window.inHiddenView) {
                        if (window.multiSelectedCount > 0) {
                            const addFav = !(window.activeTab === "favorites" || window.multiSelectedSummary.allFav)
                            wallpapers.batchFavoriteItems(window.multiSelectedItems, addFav)
                            if (!addFav && window.activeTab === "favorites")
                                window.clearMultiSelect()
                            event.accepted = true
                            return
                        }
                        if (window.selectedItem) {
                            wallpapers.toggleFavoriteItem(window.selectedItem)
                            event.accepted = true
                            return
                        }
                    }
                    const cols = thumbGrid.cols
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
                        window.selectIndex(window.activeItems.length - 1)
                    } else {
                        return
                    }
                    event.accepted = true
                }

                ColumnLayout {
                    anchors.fill: parent
                    spacing: 0

                    // ── TOP HEADER BAR ──
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 50
                        color: "transparent"

                        RowLayout {
                            anchors.fill: parent
                            spacing: 0

                            // Left header group (above Hero Preview): Title + Main Navigation Tabs
                            RowLayout {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                Layout.fillHeight: true
                                Layout.leftMargin: 14
                                Layout.rightMargin: 8
                                spacing: 10

                                Text {
                                    text: qsTr("Wallpapers")
                                    color: wallpapers.settings.textColor
                                    font: wallpapers.settings.popupTitleFont
                                }

                                // Main Navigation Tabs: Wallpaper Engine | Wallhaven | Gallery | Booru | Pawchive | Favorites
                                Rectangle {
                                    Layout.preferredHeight: 32
                                    Layout.preferredWidth: mainTabRow.implicitWidth + 6
                                    radius: 9
                                    color: wallpapers.dark ? Qt.alpha("#000000", 0.28) : Qt.alpha("#000000", 0.05)
                                    border.width: 1
                                    border.color: wallpapers.settings.cardBorderColor

                                    Row {
                                        id: mainTabRow

                                        anchors.centerIn: parent
                                        spacing: 2

                                        Repeater {
                                            model: [
                                                { id: "we", label: qsTr("Wallpaper Engine"), icon: "" },
                                                { id: "wallhaven", label: qsTr("Wallhaven"), icon: "" },
                                                { id: "gallery", label: qsTr("Gallery"), icon: "" },
                                                { id: "booru", label: qsTr("Booru"), icon: "" },
                                                { id: "pawchive", label: qsTr("Pawchive"), icon: "" },
                                                { id: "favorites", label: qsTr("Favorites"), icon: "star" }
                                            ].filter(t => wallpapers.hiddenTabs.indexOf(t.id) < 0)

                                            delegate: Rectangle {
                                                id: mTab

                                                required property var modelData
                                                readonly property bool selected: window.activeTab === modelData.id
                                                readonly property int badgeCount: modelData.id === "favorites" ? window.allFavoriteItems.length : 0

                                                height: 26
                                                width: mTabRow.implicitWidth + 14
                                                radius: 7
                                                color: selected ? wallpapers.settings.selectedColor
                                                    : mTabHover.containsMouse ? wallpapers.settings.hoverColor : "transparent"

                                                Behavior on color {
                                                    ColorAnimation { duration: 120; easing.type: Easing.OutCubic }
                                                }

                                                Row {
                                                    id: mTabRow

                                                    anchors.centerIn: parent
                                                    spacing: 5

                                                    Text {
                                                        visible: mTab.modelData.icon !== ""
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: mTab.modelData.icon === "star" ? wallpapers.theme.icons.star : wallpapers.theme.icons.live
                                                        color: mTab.modelData.icon === "star" ? wallpapers.settings.favoriteColor
                                                            : wallpapers.weActive ? wallpapers.settings.accentColor : wallpapers.settings.secondaryTextColor
                                                        font.family: wallpapers.theme.iconFillFontFamily
                                                        font.pixelSize: 11 + wallpapers.theme.iconSizeAdjust
                                                    }

                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: mTab.modelData.label
                                                        color: mTab.selected ? wallpapers.settings.textColor
                                                            : mTabHover.containsMouse ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                        font.family: wallpapers.settings.popupSmallFont.family
                                                        font.pixelSize: 12
                                                        font.weight: mTab.selected ? 700 : 600
                                                        font.variableAxes: wallpapers.settings.popupSmallFont.variableAxes
                                                    }

                                                    Text {
                                                        visible: mTab.badgeCount > 0
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: `${mTab.badgeCount}`
                                                        color: wallpapers.settings.tertiaryTextColor
                                                        font: wallpapers.settings.popupMicroFont
                                                    }
                                                }

                                                MouseArea {
                                                    id: mTabHover

                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: {
                                                        if (window.activeTab === mTab.modelData.id) {
                                                            if (mTab.modelData.id === "wallhaven") {
                                                                if (window.whHiddenView)
                                                                    window.setWhHiddenView(false)
                                                                else if (window.whBrowsingUploader !== "")
                                                                    window.clearWhUploader()
                                                            } else if (mTab.modelData.id === "we") {
                                                                if (wallpapers.weWsAuthorId !== "")
                                                                    window.switchWeSubTab("workshop")
                                                            } else if (mTab.modelData.id === "gallery" && window.galleryFilter === "__hidden__") {
                                                                window.galleryFilter = "__all__"
                                                            }
                                                        } else {
                                                            window.activeTab = mTab.modelData.id
                                                        }
                                                        keyScope.forceActiveFocus()
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }

                                Item { Layout.fillWidth: true }
                            }

                            // Right header group: Search + Contextual Controls + Settings
                            Item {
                                id: rightHeaderBox

                                Layout.preferredWidth: Math.max(360, Math.min(720, Math.round(surface.width * 0.42)))
                                Layout.fillHeight: true

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 8
                                    anchors.rightMargin: 12
                                    spacing: 8

                                // Search input
                                Rectangle {
                                    id: searchFrame

                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 130
                                    Layout.preferredHeight: 32
                                    radius: 8
                                    visible: window.activeTab !== "styles"
                                    color: wallpapers.dark ? Qt.alpha("#000000", 0.28) : Qt.alpha("#000000", 0.05)
                                    border.width: 1
                                    border.color: searchInput.activeFocus
                                        ? Qt.alpha(wallpapers.settings.accentColor, 0.7)
                                        : wallpapers.settings.cardBorderColor

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 8
                                        spacing: 6

                                        Text {
                                            text: wallpapers.theme.icons.search
                                            color: searchInput.activeFocus ? wallpapers.settings.accentColor : wallpapers.settings.tertiaryTextColor
                                            font.family: wallpapers.theme.iconFontFamily
                                            font.pixelSize: 13 + wallpapers.theme.iconSizeAdjust
                                        }

                                        TextInput {
                                            id: searchInput

                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 0
                                            color: wallpapers.settings.textColor
                                            selectionColor: Qt.alpha(wallpapers.settings.accentColor, 0.35)
                                            selectedTextColor: wallpapers.settings.textColor
                                            font: wallpapers.settings.popupSmallFont
                                            clip: true
                                            selectByMouse: true
                                            onActiveFocusChanged: if (activeFocus)
                                                window.closeContextMenu()
                                            onTextEdited: {
                                                if (window.activeTab === "booru") {
                                                    dbAcTimer.restart()
                                                } else if (window.activeTab === "wallhaven") {
                                                    if (window.whHiddenView)
                                                        window.whHiddenSearch = text
                                                    else
                                                        whSearchDebounce.restart()
                                                } else if (window.activeTab === "gallery") {
                                                    window.gallerySearch = text
                                                } else if (window.activeTab === "we") {
                                                    if (wallpapers.weSubTab === "workshop") {
                                                        if (wallpapers.weWsAuthorId !== "")
                                                            wallpapers.weWsQuery = text
                                                        else
                                                            weWsSearchDebounce.restart()
                                                    } else if (wallpapers.weSubTab === "hidden") {
                                                        window.weHiddenSearch = text
                                                    } else {
                                                        window.weSearch = text
                                                    }
                                                } else if (window.activeTab === "favorites") {
                                                    window.favSearch = text
                                                }
                                            }
                                            Keys.onReturnPressed: {
                                                if (window.isMediaTab) {
                                                    dbAcTimer.stop()
                                                    window.runMediaSearch(text)
                                                } else if (window.activeTab === "wallhaven" && !window.whHiddenView) {
                                                    whSearchDebounce.stop()
                                                    wallpapers.whQuery = text.trim()
                                                    window.selectedId = ""
                                                    wallpapers.fetchWallhaven(1, false)
                                                } else if (window.activeTab === "we" && wallpapers.weSubTab === "workshop") {
                                                    weWsSearchDebounce.stop()
                                                    wallpapers.weWsQuery = text.trim()
                                                    if (wallpapers.weWsAuthorId === "" || /steamcommunity\.com\/profiles\/\d{17}/i.test(text)) {
                                                        window.selectedId = ""
                                                        wallpapers.fetchWeWorkshop(1, false)
                                                    }
                                                }
                                                keyScope.forceActiveFocus()
                                            }
                                            Keys.onPressed: event => {
                                                if (event.key === Qt.Key_Back || ((event.modifiers & Qt.AltModifier) && event.key === Qt.Key_Left)) {
                                                    window.navigateBack()
                                                    keyScope.forceActiveFocus()
                                                    event.accepted = true
                                                    return
                                                }
                                                if (event.key === Qt.Key_Forward || ((event.modifiers & Qt.AltModifier) && event.key === Qt.Key_Right)) {
                                                    window.navigateForward()
                                                    keyScope.forceActiveFocus()
                                                    event.accepted = true
                                                    return
                                                }
                                            }
                                            Keys.onEscapePressed: {
                                                if (text !== "") {
                                                    text = ""
                                                    if (window.isMediaTab) {
                                                        window.runMediaSearch("")
                                                    } else if (window.activeTab === "wallhaven") {
                                                        if (window.whHiddenView) {
                                                            window.whHiddenSearch = ""
                                                        } else {
                                                            wallpapers.whQuery = ""
                                                            wallpapers.fetchWallhaven(1, false)
                                                        }
                                                    } else if (window.activeTab === "gallery") {
                                                        window.gallerySearch = ""
                                                    } else if (window.activeTab === "we") {
                                                        if (wallpapers.weSubTab === "workshop") {
                                                            wallpapers.weWsQuery = ""
                                                            if (wallpapers.weWsAuthorId === "")
                                                                wallpapers.fetchWeWorkshop(1, false)
                                                        } else if (wallpapers.weSubTab === "hidden") {
                                                            window.weHiddenSearch = ""
                                                        } else {
                                                            window.weSearch = ""
                                                        }
                                                    } else if (window.activeTab === "favorites") {
                                                        window.favSearch = ""
                                                    }
                                                }
                                                keyScope.forceActiveFocus()
                                            }

                                            Text {
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.verticalCenter: parent.verticalCenter
                                                elide: Text.ElideRight
                                                visible: searchInput.text === ""
                                                text: {
                                                    if (window.activeTab === "booru") {
                                                        if (mediaCtrl.dbSubTab === "pools") return qsTr("Search Booru pools…")
                                                        if (mediaCtrl.dbSubTab === "artists") return qsTr("Search Booru artists…")
                                                        return qsTr("Search Booru tags (e.g. 1girl landscape)…")
                                                    }
                                                    if (window.activeTab === "pawchive") {
                                                        if (mediaCtrl.pwProfile !== null) return qsTr("Search creator posts…")
                                                        if (mediaCtrl.pwSubTab === "creators") return qsTr("Search Pawchive creators…")
                                                        if (mediaCtrl.pwSubTab === "tags") return qsTr("Filter Pawchive tags…")
                                                        return qsTr("Search Pawchive posts (3+ chars)…")
                                                    }
                                                    if (window.activeTab === "wallhaven")
                                                        return window.whHiddenView ? qsTr("Search hidden Wallhaven…") : qsTr("Search wallhaven")
                                                    if (window.activeTab === "gallery")
                                                        return window.galleryFilter === "__hidden__" ? qsTr("Search hidden Gallery…") : qsTr("Search local folders…")
                                                    if (window.activeTab === "we") {
                                                        if (wallpapers.weSubTab === "hidden")
                                                            return qsTr("Search hidden Wallpaper Engine…")
                                                        return wallpapers.weSubTab === "workshop"
                                                            ? (wallpapers.weWsAuthorId !== ""
                                                                ? qsTr("Filter %1's wallpapers…").arg(wallpapers.weWsAuthorName || qsTr("author"))
                                                                : qsTr("Search Steam Workshop or paste ID / profile URL…"))
                                                            : qsTr("Search installed Wallpaper Engine…")
                                                    }
                                                    if (window.activeTab === "favorites") return qsTr("Search all favorites…")
                                                    return qsTr("Search…")
                                                }
                                                color: wallpapers.settings.tertiaryTextColor
                                                font: wallpapers.settings.popupSmallFont
                                            }
                                        }

                                        Text {
                                            visible: searchInput.text !== ""
                                            text: wallpapers.theme.icons.close
                                            color: clearSearchHover.containsMouse ? wallpapers.settings.textColor : wallpapers.settings.tertiaryTextColor
                                            font.family: wallpapers.theme.iconFontFamily
                                            font.pixelSize: 12 + wallpapers.theme.iconSizeAdjust

                                            MouseArea {
                                                id: clearSearchHover

                                                anchors.fill: parent
                                                anchors.margins: -4
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    searchInput.text = ""
                                                    if (window.isMediaTab) {
                                                        window.runMediaSearch("")
                                                    } else if (window.activeTab === "wallhaven") {
                                                        if (window.whHiddenView) {
                                                            window.whHiddenSearch = ""
                                                        } else {
                                                            wallpapers.whQuery = ""
                                                            wallpapers.fetchWallhaven(1, false)
                                                        }
                                                    } else if (window.activeTab === "gallery") {
                                                        window.gallerySearch = ""
                                                    } else if (window.activeTab === "we") {
                                                        if (wallpapers.weSubTab === "workshop") {
                                                            wallpapers.weWsQuery = ""
                                                            if (wallpapers.weWsAuthorId === "")
                                                                wallpapers.fetchWeWorkshop(1, false)
                                                        } else if (wallpapers.weSubTab === "hidden") {
                                                            window.weHiddenSearch = ""
                                                        } else {
                                                            window.weSearch = ""
                                                        }
                                                    } else if (window.activeTab === "favorites") {
                                                        window.favSearch = ""
                                                    }
                                                    keyScope.forceActiveFocus()
                                                }
                                            }
                                        }
                                    }
                                }

                                // Spacer when search bar is hidden in Settings
                                Item {
                                    visible: window.activeTab === "styles"
                                    Layout.fillWidth: true
                                }

                                // Account status chip when on Booru / Pawchive
                                Rectangle {
                                    id: mediaAccChip

                                    readonly property bool signedIn: window.activeTab === "pawchive" ? mediaCtrl.pwLoggedIn : mediaCtrl.dbLoggedIn
                                    readonly property string acctName: window.activeTab === "pawchive" ? mediaCtrl.pwUsername : mediaCtrl.dbUsername

                                    visible: window.isMediaTab
                                    Layout.preferredHeight: 28
                                    Layout.preferredWidth: Math.min(132, mediaAccRow.implicitWidth + 14)
                                    Layout.maximumWidth: 132
                                    radius: 7
                                    clip: true
                                    color: mediaAccHover.containsMouse ? wallpapers.settings.hoverColor : wallpapers.settings.cardColor
                                    border.width: 1
                                    border.color: mediaAccChip.signedIn ? Qt.alpha(mediaCtrl.settings.successColor, 0.45) : wallpapers.settings.cardBorderColor

                                    RowLayout {
                                        id: mediaAccRow
                                        anchors.fill: parent
                                        anchors.leftMargin: 7
                                        anchors.rightMargin: 7
                                        spacing: 5
                                        Rectangle {
                                            Layout.alignment: Qt.AlignVCenter
                                            Layout.preferredWidth: 6
                                            Layout.preferredHeight: 6
                                            radius: 3
                                            color: mediaAccChip.signedIn ? mediaCtrl.settings.successColor : wallpapers.settings.tertiaryTextColor
                                        }
                                        Text {
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 0
                                            elide: Text.ElideRight
                                            text: mediaAccChip.signedIn ? mediaAccChip.acctName : qsTr("Sign in")
                                            color: wallpapers.settings.textColor
                                            font: wallpapers.settings.popupMicroFont
                                        }
                                    }

                                    MouseArea {
                                        id: mediaAccHover
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: window.openSettingsSection("accounts")
                                    }
                                }

                                // Select sits left of the Settings gear icon on Wallpaper tabs
                                ActionPill {
                                    visible: window.activeTab !== "styles" && !window.isMediaTab
                                    implicitHeight: 28
                                    subtle: true
                                    active: window.multiSelectMode || window.multiSelectedCount > 0
                                    label: window.multiSelectedCount > 0
                                        ? qsTr("%1 selected").arg(window.multiSelectedCount)
                                        : qsTr("Select")
                                    onTapped: {
                                        window.openDropdown = ""
                                        if (window.multiSelectMode || window.multiSelectedCount > 0)
                                            window.clearMultiSelect()
                                        else
                                            window.multiSelectMode = true
                                        keyScope.forceActiveFocus()
                                    }
                                }

                                ToolIconButton {
                                    glyph: wallpapers.theme.icons.settings
                                    active: window.activeTab === "styles"
                                    filledWhenActive: true
                                    tip: window.activeTab === "styles" ? qsTr("Back") : qsTr("Settings")
                                    onTapped: {
                                        if (window.activeTab === "styles") {
                                            window.activeTab = window.prevBrowseTab
                                            keyScope.forceActiveFocus()
                                        } else {
                                            const sec = window.activeTab === "we" ? "we"
                                                : window.activeTab === "gallery" ? "storage"
                                                : window.isMediaTab ? "accounts"
                                                : "general"
                                            window.openSettingsSection(sec)
                                        }
                                    }
                                }
                                }
                            }
                        }

                        Rectangle {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            height: 1
                            color: wallpapers.settings.dividerColor
                        }
                    }

                    // ── BODY: SPLIT WORKSPACE | BOORU | PAWCHIVE | SETTINGS ──
                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true

                        // 1) SPLIT WORKSPACE (Wallpaper Engine / Wallhaven / Gallery / Favorites / Hidden)
                        RowLayout {
                            anchors.fill: parent
                            visible: window.activeTab !== "styles" && !window.isMediaTab
                            spacing: 0

                            // ── LEFT HERO PREVIEW + METADATA & ACTION INSPECTOR (~56%) ──
                            Item {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                Layout.fillHeight: true
                                clip: true

                                ColumnLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 14
                                    anchors.rightMargin: 12
                                    anchors.topMargin: 12
                                    anchors.bottomMargin: 12
                                    spacing: 12

                                    // Hero Stage
                                    Rectangle {
                                        id: heroStage

                                        readonly property bool stageHovered: heroPointerHover.hovered
                                            || heroHover.containsMouse
                                            || heroFsMouse.containsMouse

                                        Layout.fillWidth: true
                                        Layout.fillHeight: true
                                        radius: 10
                                        color: wallpapers.dark ? Qt.alpha("#000000", 0.36) : Qt.alpha("#000000", 0.06)
                                        clip: true

                                        HoverHandler {
                                            id: heroPointerHover
                                        }

                                        // Inset container so hero preview imagery never overlaps the 1px border edge
                                        Item {
                                            id: heroMediaWrap
                                            readonly property bool heroActive: window.visible
                                                && !window.fullScreenPreview
                                                && window.activeTab !== "styles"
                                                && !window.isMediaTab
                                            anchors.fill: parent
                                            anchors.margins: 3

                                            // Remote (Wallhaven & Steam Workshop) instant thumbnail base (hides once full-res loads)
                                            Image {
                                                id: heroWhThumb

                                                anchors.fill: parent
                                                visible: heroMediaWrap.heroActive
                                                    && window.selectedItem !== null
                                                    && (window.selectedItem.kind === "wallhaven" || window.selectedItem.kind === "we_workshop")
                                                    && heroWhFull.status !== Image.Ready
                                                source: (heroMediaWrap.heroActive && window.selectedItem !== null && (window.selectedItem.kind === "wallhaven" || window.selectedItem.kind === "we_workshop"))
                                                    ? (window.selectedItem.thumbUrl || "") : ""
                                                fillMode: Image.PreserveAspectFit
                                                smooth: true
                                                asynchronous: true
                                                cache: true
                                            }

                                            // Remote full-resolution crisp progressive upgrade (true aspect ratio, uncropped)
                                            Image {
                                                id: heroWhFull

                                                anchors.fill: parent
                                                visible: heroMediaWrap.heroActive && window.selectedItem !== null && (window.selectedItem.kind === "wallhaven" || window.selectedItem.kind === "we_workshop")
                                                source: visible ? (window.selectedItem.fullUrl || "") : ""
                                                sourceSize: Qt.size(window.previewMaxDim, window.previewMaxDim)
                                                fillMode: Image.PreserveAspectFit
                                                smooth: true
                                                asynchronous: true
                                                cache: true
                                                opacity: status === Image.Ready ? 1 : 0

                                                Behavior on opacity {
                                                    NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                                                }
                                            }

                                            // Local Static & Wallpaper Engine static preview (true aspect ratio, uncropped)
                                            Image {
                                                id: heroLocalImg

                                                anchors.fill: parent
                                                visible: heroMediaWrap.heroActive
                                                    && window.selectedItem !== null
                                                    && window.selectedItem.kind !== "wallhaven"
                                                    && window.selectedItem.kind !== "we_workshop"
                                                    && !window.selectedItem.previewIsGif
                                                source: visible ? wallpapers.pathToFileUrl(window.selectedItem.previewPath || window.selectedItem.path) : ""
                                                sourceSize: Qt.size(window.previewMaxDim, window.previewMaxDim)
                                                fillMode: Image.PreserveAspectFit
                                                smooth: true
                                                asynchronous: true
                                            }

                                            // Isolated animated GIF loader for Wallpaper Engine live previews (true aspect ratio, uncropped)
                                            Loader {
                                                anchors.fill: parent
                                                active: heroMediaWrap.heroActive && window.selectedItem !== null && !!window.selectedItem.previewIsGif
                                                sourceComponent: AnimatedImage {
                                                    anchors.fill: parent
                                                    source: window.selectedItem ? wallpapers.pathToFileUrl(window.selectedItem.previewPath || "") : ""
                                                    fillMode: Image.PreserveAspectFit
                                                    playing: true
                                                    smooth: true
                                                    asynchronous: true
                                                }
                                            }
                                        }

                                        // Crisp top-layer border overlay so preview imagery never overlaps the frame edge
                                        Rectangle {
                                            anchors.fill: parent
                                            z: 10
                                            radius: 10
                                            color: "transparent"
                                            border.width: 1
                                            border.color: wallpapers.settings.cardBorderColor
                                        }

                                        // Empty state inside hero
                                        Column {
                                            anchors.centerIn: parent
                                            visible: window.selectedItem === null
                                            spacing: 8

                                            Text {
                                                anchors.horizontalCenter: parent.horizontalCenter
                                                text: wallpapers.theme.icons.wallpaper
                                                color: wallpapers.settings.tertiaryTextColor
                                                font.family: wallpapers.theme.iconFontFamily
                                                font.pixelSize: 34 + wallpapers.theme.iconSizeAdjust
                                            }

                                            Text {
                                                anchors.horizontalCenter: parent.horizontalCenter
                                                text: window.inHiddenView
                                                    ? qsTr("No hidden wallpapers — right-click any wallpaper and choose Hide to filter it out without deleting files")
                                                    : window.activeTab === "wallhaven"
                                                        ? (wallpapers.whLoading ? qsTr("Loading Wallhaven…")
                                                            : wallpapers.whError !== "" ? wallpapers.whError : qsTr("No wallpapers match your filters"))
                                                        : window.activeTab === "we"
                                                            ? (wallpapers.weScanning ? qsTr("Scanning Wallpaper Engine…")
                                                                : !wallpapers.weInstalled ? qsTr("Wallpaper Engine not detected")
                                                                : wallpapers.weSubTab === "workshop"
                                                                    ? (wallpapers.weWsLoading ? qsTr("Loading Steam Workshop…")
                                                                        : wallpapers.weWsError !== "" ? wallpapers.weWsError : qsTr("No Steam Workshop wallpapers match your filters"))
                                                                    : qsTr("No subscribed Wallpaper Engine items — switch to Workshop to browse & subscribe"))
                                                        : window.activeTab === "favorites"
                                                            ? qsTr("No favorites yet — click ★ or press F on any Wallhaven, Gallery, or Wallpaper Engine item")
                                                        : qsTr("No local wallpapers found — click + Add to pick a folder")
                                                color: wallpapers.settings.secondaryTextColor
                                                font: wallpapers.settings.popupFont
                                                horizontalAlignment: Text.AlignHCenter
                                                wrapMode: Text.WordWrap
                                                width: Math.min(460, heroStage.width - 48)
                                            }
                                        }

                                        // Click hero to enter fullscreen preview
                                        MouseArea {
                                            id: heroHover

                                            anchors.fill: parent
                                            hoverEnabled: true
                                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                                            enabled: window.selectedItem !== null
                                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                            onClicked: mouse => {
                                                if (window.closeContextMenu() || Date.now() - window.menuDismissedAt < 400)
                                                    return
                                                if (mouse.button === Qt.RightButton)
                                                    return
                                                window.openDropdown = ""
                                                window.fullScreenPreview = true
                                            }
                                        }

                                        // Bottom download progress bar overlay on hero while Steam downloads Workshop item
                                        Rectangle {
                                            readonly property bool dlActive: window.selectedWeWsState !== null
                                                && (window.selectedWeWsState.downloading || window.selectedWeWsState.downloadPending || window.selectedWeWsState.busyAction === "subscribe")

                                            visible: dlActive
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.bottom: parent.bottom
                                            anchors.leftMargin: 1
                                            anchors.rightMargin: 1
                                            anchors.bottomMargin: 1
                                            height: 30
                                            topLeftRadius: 0
                                            topRightRadius: 0
                                            bottomLeftRadius: 9
                                            bottomRightRadius: 9
                                            color: Qt.alpha("#0B0D14", 0.80)
                                            z: 3

                                            Rectangle {
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.top: parent.top
                                                height: 3
                                                color: Qt.alpha("#FFFFFF", 0.12)

                                                Rectangle {
                                                    anchors.left: parent.left
                                                    anchors.top: parent.top
                                                    anchors.bottom: parent.bottom
                                                    width: parent.width * Math.max(0.05, Math.min(1, window.selectedWeWsState ? (window.selectedWeWsState.progress || 0) : 0))
                                                    color: wallpapers.settings.accentColor

                                                    Behavior on width {
                                                        NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
                                                    }
                                                }
                                            }

                                            Text {
                                                anchors.centerIn: parent
                                                anchors.verticalCenterOffset: 1
                                                color: "#FFFFFF"
                                                font: wallpapers.settings.popupMicroFont
                                                text: {
                                                    const st = window.selectedWeWsState
                                                    if (!st) return ""
                                                    if (st.busyAction === "subscribe") return qsTr("Subscribing via Steam…")
                                                    if (st.bytesTotal > 0) {
                                                        const pct = Math.round((st.progress || 0) * 100)
                                                        return qsTr("Downloading from Steam Workshop · %1% (%2 / %3)")
                                                            .arg(pct)
                                                            .arg(wallpapers.formatBytes(st.bytesDownloaded))
                                                            .arg(wallpapers.formatBytes(st.bytesTotal))
                                                    }
                                                    return st.downloadPending ? qsTr("Queued in Steam downloads…") : qsTr("Downloading from Steam Workshop…")
                                                }
                                            }
                                        }

                                        // Subtle HD loading chip while full-res Wallhaven downloads into preview
                                        Rectangle {
                                            visible: window.selectedItem !== null
                                                && window.selectedItem.kind === "wallhaven"
                                                && heroWhFull.status === Image.Loading
                                            anchors.right: parent.right
                                            anchors.bottom: parent.bottom
                                            anchors.margins: 10
                                            height: 24
                                            width: hdLoadText.implicitWidth + 16
                                            radius: 12
                                            color: Qt.alpha("#0B0D14", 0.72)
                                            border.width: 1
                                            border.color: Qt.alpha("#FFFFFF", 0.14)

                                            Text {
                                                id: hdLoadText

                                                anchors.centerIn: parent
                                                text: qsTr("Loading full resolution…")
                                                color: "#FFFFFF"
                                                font: wallpapers.settings.popupMicroFont
                                            }
                                        }

                                        // Top-right Fullscreen action button on hover
                                        Row {
                                            anchors.right: parent.right
                                            anchors.top: parent.top
                                            anchors.margins: 10
                                            spacing: 6
                                            z: 3
                                            visible: window.selectedItem !== null

                                            // Fullscreen expand button on hover
                                            Rectangle {
                                                opacity: heroStage.stageHovered ? 0.96 : 0
                                                width: 30
                                                height: 30
                                                radius: 8
                                                color: heroFsMouse.containsMouse
                                                    ? Qt.alpha("#0B0D14", 0.88)
                                                    : Qt.alpha("#0B0D14", 0.72)
                                                border.width: 1
                                                border.color: Qt.alpha("#FFFFFF", heroFsMouse.containsMouse ? 0.34 : 0.16)
                                                scale: heroFsMouse.pressed ? 0.92 : (heroFsMouse.containsMouse ? 1.06 : 1.0)

                                                Behavior on opacity {
                                                    NumberAnimation { duration: 130; easing.type: Easing.OutCubic }
                                                }
                                                Behavior on scale {
                                                    NumberAnimation { duration: 110; easing.type: Easing.OutCubic }
                                                }

                                                Text {
                                                    anchors.centerIn: parent
                                                    text: wallpapers.theme.icons.fullscreen
                                                    color: "#FFFFFF"
                                                    font.family: wallpapers.theme.iconFontFamily
                                                    font.pixelSize: 15 + wallpapers.theme.iconSizeAdjust
                                                }

                                                MouseArea {
                                                    id: heroFsMouse

                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    enabled: heroPointerHover.hovered
                                                    preventStealing: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: mouse => {
                                                        mouse.accepted = true
                                                        if (window.closeContextMenu() || Date.now() - window.menuDismissedAt < 400)
                                                            return
                                                        window.openDropdown = ""
                                                        window.fullScreenPreview = true
                                                    }
                                                }

                                                ToolTip.visible: heroFsMouse.containsMouse
                                                ToolTip.delay: 350
                                                ToolTip.text: qsTr("Full screen (Space)")
                                            }
                                        }
                                    }

                                    // ── INSPECTOR METADATA & ACTION BAR ──
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        visible: window.selectedItem !== null
                                        spacing: 8

                                        // Row 1: Title + Status Badge on left | Action Buttons on right
                                        RowLayout {
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 0
                                            spacing: 8

                                            ColumnLayout {
                                                Layout.fillWidth: true
                                                Layout.minimumWidth: 0
                                                spacing: 4

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    Layout.minimumWidth: 0
                                                    spacing: 8

                                                    Text {
                                                        Layout.fillWidth: true
                                                        Layout.minimumWidth: 0
                                                        text: {
                                                            const it = window.selectedItem
                                                            if (!it) return ""
                                                            if (it.kind === "wallhaven")
                                                                return it.resolution || it.whId
                                                            return it.title || it.name || ""
                                                        }
                                                        color: wallpapers.settings.textColor
                                                        font.family: wallpapers.settings.popupTitleFont.family
                                                        font.pixelSize: 16
                                                        font.weight: 750
                                                        font.variableAxes: wallpapers.settings.popupTitleFont.variableAxes
                                                        elide: Text.ElideRight
                                                    }

                                                    // Active wallpaper indicator pill (static wallpapers only; WE already shows "Live Now" on its primary button)
                                                    Rectangle {
                                                        visible: window.selectedIsCurrent
                                                            && window.selectedItem?.kind !== "we"
                                                            && window.selectedItem?.kind !== "we_workshop"
                                                        Layout.preferredHeight: 20
                                                        Layout.preferredWidth: activeBadgeText.implicitWidth + 14
                                                        radius: 10
                                                        color: Qt.alpha(wallpapers.settings.accentColor, 0.22)
                                                        border.width: 1
                                                        border.color: Qt.alpha(wallpapers.settings.accentColor, 0.45)

                                                        Text {
                                                            id: activeBadgeText

                                                            anchors.centerIn: parent
                                                            text: qsTr("✓ Active")
                                                            color: wallpapers.settings.accentColor
                                                            font: wallpapers.settings.popupMicroFont
                                                        }
                                                    }
                                                }

                                                // Subtitle metadata line + clickable Author / @uploader pills (shrinks & elides cleanly!)
                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    Layout.minimumWidth: 0
                                                    spacing: 7

                                                    Text {
                                                        Layout.fillWidth: true
                                                        Layout.maximumWidth: implicitWidth
                                                        Layout.minimumWidth: 0
                                                        elide: Text.ElideRight
                                                        color: wallpapers.settings.secondaryTextColor
                                                        font: wallpapers.settings.popupSmallFont
                                                        text: {
                                                            const it = window.selectedItem
                                                            if (!it) return ""
                                                            if (it.kind === "wallhaven") {
                                                                const parts = []
                                                                if (it.category) parts.push(it.category)
                                                                const fmt = wallpapers.formatFileType(it.fileType)
                                                                const sz = wallpapers.formatBytes(it.fileSize)
                                                                if (sz) parts.push(`${fmt} ${sz}`)
                                                                if (it.favorites > 0) parts.push(`${wallpapers.formatNumber(it.favorites)} favorites`)
                                                                if (it.views > 0) parts.push(`${wallpapers.formatNumber(it.views)} views`)
                                                                if (it.createdAt) parts.push(it.createdAt)
                                                                return parts.join("  ·  ")
                                                            }
                                                            if (it.kind === "we_workshop") {
                                                                const parts = []
                                                                parts.push(wallpapers.formatWeType(it.weType))
                                                                if (it.resolution) parts.push(it.resolution)
                                                                const sz = wallpapers.formatBytes(it.fileSize)
                                                                if (sz) parts.push(sz)
                                                                if (it.subscriptions > 0) parts.push(`${wallpapers.formatNumber(it.subscriptions)} subs`)
                                                                if (it.score > 0) parts.push(`${Math.round(it.score * 100)}% positive`)
                                                                if (it.rating) parts.push(it.rating)
                                                                return parts.join("  ·  ")
                                                            }
                                                            if (it.kind === "we") {
                                                                const src = it.builtin ? qsTr("Built-in") : it.weSource === "myprojects" ? qsTr("My Projects") : qsTr("Workshop")
                                                                const pCnt = it.propertyCount > 0 ? `  ·  ${it.propertyCount} settings` : ""
                                                                return `Wallpaper Engine  ·  ${wallpapers.formatWeType(it.weType)}  ·  ${src}${pCnt}`
                                                            }
                                                            const dims = heroLocalImg.implicitWidth > 0
                                                                ? `${heroLocalImg.implicitWidth} × ${heroLocalImg.implicitHeight}` : ""
                                                            const parts = []
                                                            if (dims) parts.push(dims)
                                                            if (it.folder) parts.push(it.folder)
                                                            if (it.name) parts.push(it.name)
                                                            return parts.join("  ·  ")
                                                        }
                                                    }

                                                    // Clickable "Browse all by <author> (N)" pill for Wallpaper Engine Workshop & Installed Workshop items
                                                    Rectangle {
                                                        id: weAuthorPill

                                                        readonly property var auth: window.selectedWeAuthor
                                                        readonly property bool ready: auth !== null && auth.authorSteamId !== ""
                                                        readonly property bool browsingThis: ready && wallpapers.weWsAuthorId === auth.authorSteamId
                                                        readonly property bool isFavAuth: ready && wallpapers.isFavoriteAuthor(auth.authorSteamId)

                                                        visible: auth !== null && (auth.authorSteamId !== "" || auth.wsId !== "")
                                                        Layout.preferredHeight: 22
                                                        Layout.preferredWidth: Math.min(185, weAuthRow.implicitWidth + 14)
                                                        Layout.maximumWidth: 185
                                                        radius: 11
                                                        clip: true
                                                        color: browsingThis
                                                            ? Qt.alpha(wallpapers.settings.accentColor, 0.24)
                                                            : weAuthMouse.containsMouse
                                                                ? Qt.alpha(wallpapers.settings.accentColor, 0.16)
                                                                : isFavAuth
                                                                    ? Qt.alpha(wallpapers.settings.favoriteColor, 0.10)
                                                                    : wallpapers.settings.cardColor
                                                        border.width: 1
                                                        border.color: (browsingThis || weAuthMouse.containsMouse)
                                                            ? Qt.alpha(wallpapers.settings.accentColor, 0.55)
                                                            : isFavAuth
                                                                ? Qt.alpha(wallpapers.settings.favoriteColor, 0.48)
                                                                : wallpapers.settings.cardBorderColor

                                                        Behavior on color {
                                                            ColorAnimation { duration: 110 }
                                                        }

                                                        RowLayout {
                                                            id: weAuthRow

                                                            anchors.fill: parent
                                                            anchors.leftMargin: 7
                                                            anchors.rightMargin: 7
                                                            spacing: 5

                                                            Text {
                                                                Layout.alignment: Qt.AlignVCenter
                                                                text: wallpapers.theme.icons.profile
                                                                color: (weAuthorPill.browsingThis || weAuthMouse.containsMouse)
                                                                    ? wallpapers.settings.accentColor
                                                                    : weAuthorPill.isFavAuth
                                                                        ? wallpapers.settings.favoriteColor
                                                                        : wallpapers.settings.secondaryTextColor
                                                                font.family: wallpapers.theme.iconFontFamily
                                                                font.pixelSize: 12 + wallpapers.theme.iconSizeAdjust
                                                            }

                                                            Text {
                                                                Layout.fillWidth: true
                                                                Layout.minimumWidth: 0
                                                                Layout.alignment: Qt.AlignVCenter
                                                                elide: Text.ElideRight
                                                                text: {
                                                                    const a = weAuthorPill.auth
                                                                    if (!a) return ""
                                                                    const nm = a.authorName || ""
                                                                    const cnt = a.authorCount
                                                                    if (nm !== "" && cnt > 0) return `${nm} · ${wallpapers.formatNumber(cnt)}`
                                                                    if (nm !== "") return nm
                                                                    if (cnt > 0) return wallpapers.formatNumber(cnt)
                                                                    return qsTr("Author…")
                                                                }
                                                                color: (weAuthorPill.browsingThis || weAuthMouse.containsMouse || weAuthorPill.isFavAuth)
                                                                    ? wallpapers.settings.textColor
                                                                    : wallpapers.settings.secondaryTextColor
                                                                font.family: wallpapers.settings.popupMicroFont.family
                                                                font.pixelSize: 11
                                                                font.weight: 650
                                                                font.variableAxes: wallpapers.settings.popupMicroFont.variableAxes
                                                            }
                                                        }

                                                        MouseArea {
                                                            id: weAuthMouse

                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: {
                                                                const a = weAuthorPill.auth
                                                                if (!a) return
                                                                if (a.authorSteamId !== "")
                                                                    window.browseWeAuthor(a.authorSteamId, a.authorName)
                                                                else if (a.wsId !== "")
                                                                    wallpapers.fetchWeAuthorInfo("", a.wsId, true)
                                                            }
                                                        }

                                                        ToolTip.visible: weAuthMouse.containsMouse
                                                        ToolTip.delay: 260
                                                        ToolTip.text: {
                                                            const a = weAuthorPill.auth
                                                            if (!a) return ""
                                                            const nm = a.authorName || qsTr("author")
                                                            return a.authorCount > 0
                                                                ? qsTr("Browse all by %1 (%2)").arg(nm).arg(wallpapers.formatNumber(a.authorCount))
                                                                : qsTr("Browse all by %1").arg(nm)
                                                        }
                                                    }

                                                    // Favorite Author quick star toggle right beside the author pill
                                                    Rectangle {
                                                        id: weAuthorFavBtn

                                                        readonly property var auth: window.selectedWeAuthor
                                                        readonly property bool isFav: auth !== null && auth.authorSteamId !== "" && wallpapers.isFavoriteAuthor(auth.authorSteamId)

                                                        visible: weAuthorPill.visible
                                                        Layout.preferredWidth: 22
                                                        Layout.preferredHeight: 22
                                                        radius: 11
                                                        color: isFav
                                                            ? Qt.alpha(wallpapers.settings.favoriteColor, 0.22)
                                                            : weAuthFavMouse.containsMouse
                                                                ? wallpapers.settings.hoverColor
                                                                : wallpapers.settings.cardColor
                                                        border.width: 1
                                                        border.color: isFav
                                                            ? Qt.alpha(wallpapers.settings.favoriteColor, 0.58)
                                                            : weAuthFavMouse.containsMouse
                                                                ? Qt.alpha(wallpapers.settings.favoriteColor, 0.40)
                                                                : wallpapers.settings.cardBorderColor

                                                        Behavior on color {
                                                            ColorAnimation { duration: 110 }
                                                        }

                                                        Text {
                                                            anchors.centerIn: parent
                                                            text: wallpapers.theme.icons.star
                                                            color: (weAuthorFavBtn.isFav || weAuthFavMouse.containsMouse)
                                                                ? wallpapers.settings.favoriteColor
                                                                : wallpapers.settings.tertiaryTextColor
                                                            font.family: weAuthorFavBtn.isFav ? wallpapers.theme.iconFillFontFamily : wallpapers.theme.iconFontFamily
                                                            font.pixelSize: 11 + wallpapers.theme.iconSizeAdjust
                                                        }

                                                        MouseArea {
                                                            id: weAuthFavMouse

                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: {
                                                                const a = weAuthorFavBtn.auth
                                                                if (!a) return
                                                                if (a.authorSteamId !== "")
                                                                    wallpapers.toggleFavoriteAuthor(a.authorSteamId, a.authorName || "", a.authorCount)
                                                                else if (a.wsId !== "")
                                                                    wallpapers.fetchWeAuthorAndFavorite(a.wsId)
                                                            }
                                                        }

                                                        ToolTip.visible: weAuthFavMouse.containsMouse
                                                        ToolTip.delay: 260
                                                        ToolTip.text: {
                                                            const a = weAuthorFavBtn.auth
                                                            const nm = (a && a.authorName) ? a.authorName : qsTr("author")
                                                            return weAuthorFavBtn.isFav
                                                                ? qsTr("Remove %1 from Favorite Authors").arg(nm)
                                                                : qsTr("Add %1 to Favorite Authors").arg(nm)
                                                        }
                                                    }

                                                    // Clickable Wallhaven @uploader link -> searches @username
                                                    Text {
                                                        visible: window.selectedItem !== null
                                                            && window.selectedItem.kind === "wallhaven"
                                                            && window.selectedWhDetail !== null
                                                            && (window.selectedWhDetail.uploader || "") !== ""
                                                        Layout.alignment: Qt.AlignVCenter
                                                        Layout.maximumWidth: 150
                                                        elide: Text.ElideRight
                                                        text: window.selectedWhDetail ? ("@" + window.selectedWhDetail.uploader) : ""
                                                        color: uploaderHover.containsMouse ? wallpapers.settings.accentColor : wallpapers.settings.tertiaryTextColor
                                                        font.family: wallpapers.settings.popupSmallFont.family
                                                        font.pixelSize: 12
                                                        font.weight: 650
                                                        font.variableAxes: wallpapers.settings.popupSmallFont.variableAxes

                                                        MouseArea {
                                                            id: uploaderHover

                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: {
                                                                if (window.selectedWhDetail?.uploader)
                                                                    window.browseWhUploader(window.selectedWhDetail.uploader)
                                                            }
                                                        }
                                                    }

                                                    // Favorite Uploader quick star toggle beside the @uploader link
                                                    Rectangle {
                                                        id: whUploaderFavBtn

                                                        readonly property string uname: window.selectedWhDetail ? (window.selectedWhDetail.uploader || "") : ""
                                                        readonly property bool isFav: uname !== "" && wallpapers.isFavoriteUploader(uname)

                                                        visible: window.selectedItem !== null
                                                            && window.selectedItem.kind === "wallhaven"
                                                            && uname !== ""
                                                        Layout.alignment: Qt.AlignVCenter
                                                        Layout.preferredWidth: 20
                                                        Layout.preferredHeight: 20
                                                        radius: 10
                                                        color: isFav
                                                            ? Qt.alpha(wallpapers.settings.favoriteColor, 0.22)
                                                            : whUploaderFavMouse.containsMouse
                                                                ? wallpapers.settings.hoverColor
                                                                : wallpapers.settings.cardColor
                                                        border.width: 1
                                                        border.color: isFav
                                                            ? Qt.alpha(wallpapers.settings.favoriteColor, 0.58)
                                                            : whUploaderFavMouse.containsMouse
                                                                ? Qt.alpha(wallpapers.settings.favoriteColor, 0.40)
                                                                : wallpapers.settings.cardBorderColor

                                                        Behavior on color {
                                                            ColorAnimation { duration: 110 }
                                                        }

                                                        Text {
                                                            anchors.centerIn: parent
                                                            text: wallpapers.theme.icons.star
                                                            color: (whUploaderFavBtn.isFav || whUploaderFavMouse.containsMouse)
                                                                ? wallpapers.settings.favoriteColor
                                                                : wallpapers.settings.tertiaryTextColor
                                                            font.family: whUploaderFavBtn.isFav ? wallpapers.theme.iconFillFontFamily : wallpapers.theme.iconFontFamily
                                                            font.pixelSize: 10 + wallpapers.theme.iconSizeAdjust
                                                        }

                                                        MouseArea {
                                                            id: whUploaderFavMouse

                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: wallpapers.toggleFavoriteUploader(whUploaderFavBtn.uname, -1)
                                                        }

                                                        ToolTip.visible: whUploaderFavMouse.containsMouse
                                                        ToolTip.delay: 260
                                                        ToolTip.text: whUploaderFavBtn.isFav
                                                            ? qsTr("Remove @%1 from Favorite Uploaders").arg(whUploaderFavBtn.uname)
                                                            : qsTr("Add @%1 to Favorite Uploaders").arg(whUploaderFavBtn.uname)
                                                    }

                                                    Item { Layout.fillWidth: true }
                                                }
                                            }

                                            // ── Action Buttons (Wallhaven / Gallery / Hidden) ──
                                            Row {
                                                Layout.alignment: Qt.AlignVCenter
                                                spacing: 6

                                                // Wallhaven or Steam Workshop: Open external web page
                                                ToolIconButton {
                                                    visible: window.selectedItem !== null && (window.selectedItem.kind === "wallhaven" || window.selectedItem.kind === "we_workshop")
                                                    btnSize: 32
                                                    glyph: wallpapers.theme.icons.globe
                                                    tip: window.selectedItem?.kind === "we_workshop" ? qsTr("Open on Steam Workshop") : qsTr("Open on wallhaven.cc")
                                                    onTapped: if (window.selectedItem?.url) Qt.openUrlExternally(window.selectedItem.url)
                                                }

                                                // Local / Wallpaper Engine: Open folder in Explorer
                                                ToolIconButton {
                                                    visible: window.selectedItem !== null && window.selectedItem.kind !== "wallhaven" && window.selectedItem.kind !== "we_workshop" && (window.selectedItem.openDir || "") !== ""
                                                    btnSize: 32
                                                    glyph: wallpapers.theme.icons.folderOpen
                                                    tip: qsTr("Open folder in Explorer")
                                                    onTapped: if (window.selectedItem) wallpapers.openInExplorer(window.selectedItem.openDir)
                                                }

                                                // Wallpaper Engine (Installed or Installed Workshop): Live Settings toggle
                                                ActionPill {
                                                    visible: window.selectedWeProjectPath !== "" && !window.inHiddenView
                                                    glyph: wallpapers.theme.icons.controlCenter
                                                    label: qsTr("Settings")
                                                    active: window.weSettingsOpen
                                                    onTapped: window.toggleWeSettingsDrawer()
                                                }

                                                // Wallpaper Engine Workshop: Unsubscribe button (installed Workshop item or subscribed Discover item)
                                                ActionPill {
                                                    readonly property string unsubWsId: {
                                                        if (!window.selectedItem) return ""
                                                        if (window.selectedItem.kind === "we" && window.selectedItem.weSource === "workshop")
                                                            return window.selectedItem.workshopId || ""
                                                        if (window.selectedItem.kind === "we_workshop" && window.selectedWeWsState && window.selectedWeWsState.subscribed)
                                                            return window.selectedItem.wsId || ""
                                                        return ""
                                                    }
                                                    readonly property bool busyUnsub: window.selectedWeWsState !== null && window.selectedWeWsState.busyAction === "unsubscribe"

                                                    visible: unsubWsId !== "" && !window.inHiddenView
                                                    glyph: wallpapers.theme.icons.trash
                                                    label: busyUnsub ? qsTr("Removing…") : qsTr("Unsubscribe")
                                                    enabledBtn: !busyUnsub
                                                    onTapped: wallpapers.unsubscribeWeWorkshop(unsubWsId)
                                                }

                                                // Wallpaper Engine Workshop: Subscribe only (background download)
                                                ActionPill {
                                                    visible: window.selectedItem !== null
                                                        && window.selectedItem.kind === "we_workshop"
                                                        && !window.inHiddenView
                                                        && window.selectedWeWsState !== null
                                                        && !window.selectedWeWsState.subscribed
                                                        && window.selectedWeWsState.busyAction === ""
                                                    glyph: wallpapers.theme.icons.download
                                                    label: qsTr("Subscribe")
                                                    onTapped: if (window.selectedItem) wallpapers.subscribeWeWorkshop(window.selectedItem.wsId, false)
                                                }

                                                // Wallhaven: More like this
                                                ActionPill {
                                                    visible: window.selectedItem !== null && window.selectedItem.kind === "wallhaven" && !window.inHiddenView
                                                    label: qsTr("More like this")
                                                    onTapped: if (window.selectedItem) window.searchWallhavenQuery("like:" + window.selectedItem.whId)
                                                }

                                                // Wallhaven: Save to Gallery folder
                                                ActionPill {
                                                    visible: window.selectedItem !== null && window.selectedItem.kind === "wallhaven" && !window.inHiddenView
                                                    readonly property bool alreadySaved: window.selectedItem ? wallpapers.isWhSaved(window.selectedItem) : false
                                                    readonly property bool busySave: wallpapers.whDownloading
                                                        && wallpapers.whDownloadMode === "save"
                                                        && window.selectedItem !== null
                                                        && wallpapers.whDownloadingId === window.selectedItem.whId
                                                    label: busySave ? qsTr("Saving…") : alreadySaved ? qsTr("Saved") : qsTr("Save")
                                                    glyph: alreadySaved ? wallpapers.theme.icons.check : ""
                                                    enabledBtn: !busySave
                                                    onTapped: if (window.selectedItem) wallpapers.downloadWallhaven(window.selectedItem, "save", -1)
                                                }

                                                // Hidden view: Restore button
                                                ActionPill {
                                                    visible: window.inHiddenView && window.selectedItem !== null
                                                    primary: true
                                                    label: qsTr("Restore")
                                                    glyph: wallpapers.theme.icons.eye
                                                    onTapped: if (window.selectedItem) wallpapers.unhideItem(window.selectedItem.id)
                                                }

                                                // Primary Apply / Subscribe & Apply / Set wallpaper button
                                                ActionPill {
                                                    visible: window.selectedItem !== null && !window.inHiddenView
                                                    primary: true
                                                    readonly property bool busyWhSet: wallpapers.whDownloading
                                                        && wallpapers.whDownloadMode === "set"
                                                        && window.selectedItem !== null
                                                        && window.selectedItem.kind === "wallhaven"
                                                        && wallpapers.whDownloadingId === window.selectedItem.whId
                                                    readonly property bool busyWeDl: window.selectedItem !== null
                                                        && window.selectedItem.kind === "we_workshop"
                                                        && window.selectedWeWsState !== null
                                                        && (window.selectedWeWsState.downloading || window.selectedWeWsState.downloadPending || window.selectedWeWsState.busyAction !== "")
                                                    label: {
                                                        if (busyWhSet) return qsTr("Downloading…")
                                                        if (window.selectedItem?.kind === "we_workshop") {
                                                            const st = window.selectedWeWsState
                                                            if (st && st.busyAction === "subscribe") return qsTr("Subscribing…")
                                                            if (st && (st.downloading || st.downloadPending)) {
                                                                const pct = Math.round((st.progress || 0) * 100)
                                                                return pct > 0 ? qsTr("Downloading %1%").arg(pct) : qsTr("Downloading…")
                                                            }
                                                            if (window.selectedWeProjectPath !== "")
                                                                return window.selectedIsCurrent ? qsTr("Live Now") : qsTr("Apply Live")
                                                            return qsTr("Subscribe & Apply")
                                                        }
                                                        if (window.selectedItem?.kind === "we")
                                                            return window.selectedIsCurrent ? qsTr("Live Now") : qsTr("Apply Live")
                                                        return qsTr("Set wallpaper")
                                                    }
                                                    enabledBtn: !busyWhSet && !busyWeDl
                                                    onTapped: if (window.selectedItem) window.applyItem(window.selectedItem, -1)
                                                }
                                            }
                                        }

                                        // Row 2: Color Swatches + Clickable Tag Pills (Wallhaven & WE tags)
                                        Flickable {
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 26
                                            visible: swatchTagRow.implicitWidth > 0
                                            contentWidth: swatchTagRow.implicitWidth
                                            contentHeight: height
                                            clip: true
                                            boundsBehavior: Flickable.StopAtBounds

                                            Row {
                                                id: swatchTagRow

                                                height: parent.height
                                                spacing: 6

                                                // Wallhaven palette color swatches (click to filter by color!)
                                                Repeater {
                                                    model: window.selectedItem && window.selectedItem.kind === "wallhaven"
                                                        ? wallpapers.toJsArray(window.selectedItem.colors) : []

                                                    delegate: Rectangle {
                                                        id: palSwatch

                                                        required property var modelData
                                                        readonly property string hexClean: String(modelData || "").replace(/^#/, "").toLowerCase()
                                                        readonly property bool activeColor: wallpapers.whColor.toLowerCase() === hexClean

                                                        anchors.verticalCenter: parent.verticalCenter
                                                        width: 20
                                                        height: 20
                                                        radius: 5
                                                        color: String(modelData || "#424153")
                                                        border.width: activeColor ? 2 : 1
                                                        border.color: activeColor ? wallpapers.settings.accentColor : Qt.alpha("#FFFFFF", 0.24)

                                                        MouseArea {
                                                            id: palSwatchMouse

                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: {
                                                                wallpapers.whColor = palSwatch.activeColor ? "" : palSwatch.hexClean
                                                                wallpapers.saveWallhavenConfig()
                                                                window.activeTab = "wallhaven"
                                                                window.selectedId = ""
                                                                wallpapers.fetchWallhaven(1, false)
                                                            }
                                                        }

                                                        ToolTip.visible: palSwatchMouse.containsMouse
                                                        ToolTip.delay: 350
                                                        ToolTip.text: qsTr("Filter by %1").arg(String(palSwatch.modelData || ""))
                                                    }
                                                }

                                                Item {
                                                    visible: window.selectedItem !== null
                                                        && window.selectedItem.kind === "wallhaven"
                                                        && wallpapers.toJsArray(window.selectedItem.colors).length > 0
                                                    width: 4
                                                    height: 1
                                                }

                                                // Clickable tag pills (Wallhaven tags highlighted by Artist / Model / Character -> click searches id:<tagId>)
                                                Repeater {
                                                    model: {
                                                        if (!window.selectedItem)
                                                            return []
                                                        if (window.selectedItem.kind === "wallhaven")
                                                            return window.selectedWhDetail ? window.selectedWhDetail.tags : []
                                                        if (window.selectedItem.kind === "we" || window.selectedItem.kind === "we_workshop")
                                                            return wallpapers.toJsArray(window.selectedItem.tags)
                                                        return []
                                                    }

                                                    delegate: Rectangle {
                                                        id: tagPill

                                                        required property var modelData
                                                        readonly property bool isObj: typeof modelData === "object" && modelData !== null
                                                        readonly property string tagName: isObj ? String(modelData.name || "") : String(modelData || "")
                                                        readonly property int tagId: isObj ? (modelData.id || 0) : 0
                                                        readonly property string tagRole: isObj ? String(modelData.role || "normal") : "normal"
                                                        readonly property string tagCat: isObj ? String(modelData.category || "") : ""
                                                        readonly property color roleTone: tagRole === "artist" ? "#C084FC"
                                                            : tagRole === "model" ? "#FB7185"
                                                            : tagRole === "character" ? "#38BDF8"
                                                            : "transparent"
                                                        readonly property bool highlighted: tagRole !== "normal"

                                                        anchors.verticalCenter: parent.verticalCenter
                                                        height: 23
                                                        width: tagInnerRow.implicitWidth + 14
                                                        radius: 6
                                                        color: highlighted
                                                            ? Qt.alpha(roleTone, tagHover.containsMouse ? 0.30 : 0.18)
                                                            : (tagHover.containsMouse ? wallpapers.settings.hoverColor : wallpapers.settings.cardColor)
                                                        border.width: 1
                                                        border.color: highlighted
                                                            ? Qt.alpha(roleTone, tagHover.containsMouse ? 0.78 : 0.52)
                                                            : wallpapers.settings.cardBorderColor

                                                        Row {
                                                            id: tagInnerRow

                                                            anchors.centerIn: parent
                                                            spacing: 5

                                                            Rectangle {
                                                                visible: tagPill.highlighted
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                width: 6
                                                                height: 6
                                                                radius: 3
                                                                color: tagPill.roleTone
                                                            }

                                                            Text {
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                text: tagPill.tagName
                                                                color: tagPill.tagRole === "artist" ? "#F3E8FF"
                                                                    : tagPill.tagRole === "model" ? "#FFE4E6"
                                                                    : tagPill.tagRole === "character" ? "#E0F2FE"
                                                                    : (tagHover.containsMouse ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor)
                                                                font.family: wallpapers.settings.popupMicroFont.family
                                                                font.pixelSize: 11
                                                                font.weight: tagPill.highlighted ? 700 : 600
                                                                font.variableAxes: wallpapers.settings.popupMicroFont.variableAxes
                                                            }
                                                        }

                                                        MouseArea {
                                                            id: tagHover

                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: {
                                                                if (window.selectedItem?.kind === "wallhaven") {
                                                                    window.searchWallhavenTag(tagPill.isObj ? tagPill.modelData : { id: 0, name: tagPill.tagName })
                                                                } else if (window.selectedItem?.kind === "we_workshop") {
                                                                    const tn = tagPill.tagName
                                                                    window.activeTab = "we"
                                                                    window.switchWeSubTabEx("workshop", false, true)
                                                                    window.selectedId = ""
                                                                    if (tn === "Scene" || tn === "Video" || tn === "Web" || tn === "Application") {
                                                                        wallpapers.setWeWsSingleType(tn)
                                                                    } else if (tn === "Approved") {
                                                                        wallpapers.weWsApprovedOnly = !wallpapers.weWsApprovedOnly
                                                                    } else if (tn === "Audio responsive") {
                                                                        wallpapers.weWsAudioOnly = !wallpapers.weWsAudioOnly
                                                                    } else if (tn === "Customizable") {
                                                                        wallpapers.weWsCustomizableOnly = !wallpapers.weWsCustomizableOnly
                                                                    } else if (tn.includes(" x ") || tn === "Dynamic resolution") {
                                                                        wallpapers.weWsResolution = (wallpapers.weWsResolution === tn ? "" : tn)
                                                                    } else if (tn === "Everyone" || tn === "Questionable" || tn === "Mature") {
                                                                        const aIdx = tn === "Everyone" ? 0 : tn === "Questionable" ? 1 : 2
                                                                        wallpapers.toggleWeWsAge(aIdx)
                                                                        wallpapers.showToast(qsTr("Workshop filter: %1").arg(tn))
                                                                        return
                                                                    } else if (tn !== "Wallpaper") {
                                                                        if (!wallpapers.weWsGenreOn(tn)) {
                                                                            wallpapers.weWsGenresOff = (wallpapers.weWsGenresOff || []).filter(g => g !== tn)
                                                                            wallpapers.saveConfig()
                                                                        }
                                                                        wallpapers.weWsQuery = tn
                                                                        searchInput.text = tn
                                                                    }
                                                                    wallpapers.fetchWeWorkshop(1, false)
                                                                    wallpapers.showToast(qsTr("Workshop filter: %1").arg(tn))
                                                                } else {
                                                                    window.activeTab = "we"
                                                                    window.switchWeSubTab("installed")
                                                                    window.weSearch = tagPill.tagName
                                                                    searchInput.text = tagPill.tagName
                                                                }
                                                            }
                                                        }

                                                        ToolTip.visible: tagHover.containsMouse && tagPill.isObj
                                                        ToolTip.delay: 350
                                                        ToolTip.text: {
                                                            const roleLabel = tagPill.tagRole === "artist" ? qsTr("Artist")
                                                                : tagPill.tagRole === "model" ? qsTr("Model")
                                                                : tagPill.tagRole === "character" ? qsTr("Character")
                                                                : (tagPill.tagCat !== "" ? tagPill.tagCat : qsTr("Tag"))
                                                            return tagPill.tagId > 0
                                                                ? `${roleLabel} · id:${tagPill.tagId}`
                                                                : roleLabel
                                                        }
                                                    }
                                                }
                                            }
                                        }

                                        // Row 3: Live Per-Wallpaper Settings Drawer (Wallpaper Engine custom & built-in properties)
                                        Rectangle {
                                            id: wePropsDrawer

                                            visible: window.weSettingsOpen && window.selectedWeProjectPath !== ""
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: visible
                                                ? Math.min(Math.min(430, Math.round(surface.height * 0.38)), Math.max(140, wePropsContent.implicitHeight + 56))
                                                : 0
                                            radius: 10
                                            color: wallpapers.dark ? Qt.alpha("#0B0D14", 0.62) : Qt.alpha("#FFFFFF", 0.72)
                                            border.width: 1
                                            border.color: Qt.alpha(wallpapers.settings.accentColor, 0.30)
                                            clip: true

                                            ColumnLayout {
                                                anchors.fill: parent
                                                anchors.margins: 10
                                                spacing: 8

                                                // Drawer Header
                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 8

                                                    Text {
                                                        text: wallpapers.theme.icons.controlCenter
                                                        color: wallpapers.settings.accentColor
                                                        font.family: wallpapers.theme.iconFontFamily
                                                        font.pixelSize: 14 + wallpapers.theme.iconSizeAdjust
                                                    }

                                                    Text {
                                                        text: qsTr("Wallpaper Settings")
                                                        color: wallpapers.settings.textColor
                                                        font.family: wallpapers.settings.popupSmallFont.family
                                                        font.pixelSize: 12
                                                        font.weight: 700
                                                        font.variableAxes: wallpapers.settings.popupSmallFont.variableAxes
                                                    }

                                                    // Live vs Not Active status pill
                                                    Rectangle {
                                                        Layout.preferredHeight: 20
                                                        Layout.preferredWidth: liveHintTxt.implicitWidth + 14
                                                        radius: 10
                                                        color: window.selectedIsCurrent
                                                            ? Qt.alpha("#6CCB5F", 0.16)
                                                            : Qt.alpha(wallpapers.settings.accentColor, 0.18)
                                                        border.width: 1
                                                        border.color: window.selectedIsCurrent
                                                            ? Qt.alpha("#6CCB5F", 0.42)
                                                            : Qt.alpha(wallpapers.settings.accentColor, 0.45)

                                                        Text {
                                                            id: liveHintTxt

                                                            anchors.centerIn: parent
                                                            text: window.selectedIsCurrent
                                                                ? qsTr("● Live on desktop")
                                                                : qsTr("Apply to preview live")
                                                            color: window.selectedIsCurrent ? "#86EFAC" : wallpapers.settings.accentColor
                                                            font: wallpapers.settings.popupMicroFont
                                                        }

                                                        MouseArea {
                                                            anchors.fill: parent
                                                            enabled: !window.selectedIsCurrent
                                                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                                            onClicked: if (window.selectedItem) window.applyItem(window.selectedItem, -1)
                                                        }
                                                    }

                                                    Item { Layout.fillWidth: true }

                                                    ActionPill {
                                                        implicitHeight: 24
                                                        subtle: true
                                                        label: qsTr("Reset defaults")
                                                        onTapped: wallpapers.weResetProperties()
                                                    }

                                                    ToolIconButton {
                                                        btnSize: 24
                                                        glyph: wallpapers.theme.icons.close
                                                        tip: qsTr("Close settings")
                                                        onTapped: {
                                                            window.weSettingsOpen = false
                                                            window.weColorPickerKey = ""
                                                        }
                                                    }
                                                }

                                                Rectangle {
                                                    Layout.fillWidth: true
                                                    Layout.preferredHeight: 1
                                                    color: wallpapers.settings.dividerColor
                                                }

                                                // Scrollable Property Controls
                                                Flickable {
                                                    id: wePropsFlick

                                                    Layout.fillWidth: true
                                                    Layout.fillHeight: true
                                                    contentWidth: width
                                                    contentHeight: wePropsContent.implicitHeight
                                                    flickableDirection: Flickable.VerticalFlick
                                                    clip: true
                                                    boundsBehavior: Flickable.StopAtBounds
                                                    interactive: contentHeight > height

                                                    ScrollBar.vertical: MatterScrollBar {
                                                        thumbColor: wallpapers.settings.textColor
                                                        accentColor: wallpapers.settings.accentColor
                                                    }

                                                    ColumnLayout {
                                                        id: wePropsContent

                                                        width: wePropsFlick.width - 14
                                                        spacing: 8

                                                        Text {
                                                            visible: wallpapers.wePropsLoading
                                                            text: qsTr("Loading wallpaper properties…")
                                                            color: wallpapers.settings.secondaryTextColor
                                                            font: wallpapers.settings.popupSmallFont
                                                        }

                                                        // Custom project.json properties + built-in Playback & Display properties
                                                        Repeater {
                                                            model: {
                                                                if (wallpapers.wePropsLoading)
                                                                    return []
                                                                const out = []
                                                                const custom = wallpapers.wePropsCustom || []
                                                                const builtin = wallpapers.wePropsBuiltin || []
                                                                for (let i = 0; i < custom.length; i++) {
                                                                    if (custom[i])
                                                                        out.push(custom[i])
                                                                }
                                                                if (builtin.length > 0) {
                                                                    out.push({ key: "__builtin_hdr__", type: "text", label: qsTr("Playback & Display"), builtin: true })
                                                                    for (let j = 0; j < builtin.length; j++)
                                                                        out.push(builtin[j])
                                                                }
                                                                return out
                                                            }

                                                            delegate: ColumnLayout {
                                                                id: propItem

                                                                required property var modelData
                                                                readonly property string pKey: String(modelData.key || "")
                                                                readonly property string pType: String(modelData.type || "")
                                                                readonly property var curVal: {
                                                                    void wallpapers.wePropsRev
                                                                    const v = wallpapers.wePropsValues[pKey]
                                                                    return v !== undefined ? v : modelData.value
                                                                }

                                                                visible: {
                                                                    if (!propItem.modelData.condition)
                                                                        return true
                                                                    void wallpapers.wePropsRev
                                                                    return wallpapers.weEvalCondition(propItem.modelData.condition, wallpapers.wePropsValues || {})
                                                                }
                                                                Layout.fillWidth: true
                                                                spacing: 4

                                                                // 1) Section Header / Text Info
                                                                Text {
                                                                    visible: propItem.pType === "text"
                                                                    Layout.fillWidth: true
                                                                    Layout.topMargin: propItem.pKey === "__builtin_hdr__" ? 4 : 0
                                                                    text: propItem.modelData.label || ""
                                                                    color: wallpapers.settings.tertiaryTextColor
                                                                    font.family: wallpapers.settings.popupMicroFont.family
                                                                    font.pixelSize: 11
                                                                    font.weight: 700
                                                                    font.variableAxes: wallpapers.settings.popupMicroFont.variableAxes
                                                                    wrapMode: Text.WordWrap
                                                                }

                                                                // 2) Boolean Switch
                                                                RowLayout {
                                                                    visible: propItem.pType === "bool"
                                                                    Layout.fillWidth: true
                                                                    spacing: 8

                                                                    Text {
                                                                        Layout.fillWidth: true
                                                                        text: propItem.modelData.label || propItem.pKey
                                                                        color: wallpapers.settings.textColor
                                                                        font: wallpapers.settings.popupSmallFont
                                                                        elide: Text.ElideRight
                                                                    }

                                                                    AccentSwitch {
                                                                        checked: !!propItem.curVal
                                                                        onToggled: nextVal => wallpapers.weUpdateProperty(propItem.pKey, nextVal, true)
                                                                    }
                                                                }

                                                                // 3) Numeric Slider
                                                                RowLayout {
                                                                    visible: propItem.pType === "slider"
                                                                    Layout.fillWidth: true
                                                                    spacing: 10

                                                                    Text {
                                                                        Layout.preferredWidth: 155
                                                                        text: propItem.modelData.label || propItem.pKey
                                                                        color: wallpapers.settings.textColor
                                                                        font: wallpapers.settings.popupSmallFont
                                                                        elide: Text.ElideRight
                                                                    }

                                                                    Slider {
                                                                        id: propSlider

                                                                        readonly property int prec: propItem.modelData.precision !== undefined ? propItem.modelData.precision : 0

                                                                        Layout.fillWidth: true
                                                                        implicitHeight: 22
                                                                        live: true
                                                                        from: propItem.modelData.min !== undefined ? Number(propItem.modelData.min) : 0
                                                                        to: propItem.modelData.max !== undefined ? Number(propItem.modelData.max) : 100
                                                                        stepSize: propItem.modelData.step !== undefined && Number(propItem.modelData.step) > 0 ? Number(propItem.modelData.step) : 1
                                                                        value: {
                                                                            const n = Number(propItem.curVal)
                                                                            return isNaN(n) ? from : Math.max(from, Math.min(to, n))
                                                                        }
                                                                        onMoved: {
                                                                            const rounded = prec > 0 ? Number(value.toFixed(prec)) : Math.round(value)
                                                                            wallpapers.weUpdateProperty(propItem.pKey, rounded, false)
                                                                        }

                                                                        background: Rectangle {
                                                                            x: propSlider.leftPadding
                                                                            y: propSlider.topPadding + propSlider.availableHeight / 2 - height / 2
                                                                            width: propSlider.availableWidth
                                                                            height: 4
                                                                            radius: 2
                                                                            color: Qt.alpha(wallpapers.settings.textColor, 0.14)

                                                                            Rectangle {
                                                                                width: Math.max(0, propSlider.visualPosition * parent.width)
                                                                                height: parent.height
                                                                                radius: 2
                                                                                color: wallpapers.settings.accentColor
                                                                            }
                                                                        }

                                                                        handle: Rectangle {
                                                                            x: propSlider.leftPadding + propSlider.visualPosition * (propSlider.availableWidth - width)
                                                                            y: propSlider.topPadding + propSlider.availableHeight / 2 - height / 2
                                                                            width: 13
                                                                            height: 13
                                                                            radius: 6.5
                                                                            scale: propSlider.pressed ? 1.15 : propSlider.hovered ? 1.06 : 1.0
                                                                            color: "#FFFFFF"
                                                                            border.width: propSlider.pressed ? 2 : 1
                                                                            border.color: propSlider.pressed ? wallpapers.settings.accentColor : Qt.alpha("#000000", 0.25)
                                                                        }
                                                                    }

                                                                    Text {
                                                                        Layout.preferredWidth: 46
                                                                        horizontalAlignment: Text.AlignRight
                                                                        text: propSlider.prec > 0
                                                                            ? Number(propSlider.value).toFixed(propSlider.prec)
                                                                            : `${Math.round(propSlider.value)}`
                                                                        color: wallpapers.settings.secondaryTextColor
                                                                        font: wallpapers.settings.popupMicroFont
                                                                    }
                                                                }

                                                                // 4) Color Property (Swatch + Expandable Preset Picker & Hex Input)
                                                                ColumnLayout {
                                                                    visible: propItem.pType === "color"
                                                                    Layout.fillWidth: true
                                                                    spacing: 6

                                                                    readonly property bool expanded: window.weColorPickerKey === propItem.pKey

                                                                    RowLayout {
                                                                        Layout.fillWidth: true
                                                                        spacing: 8

                                                                        Text {
                                                                            Layout.fillWidth: true
                                                                            text: propItem.modelData.label || propItem.pKey
                                                                            color: wallpapers.settings.textColor
                                                                            font: wallpapers.settings.popupSmallFont
                                                                            elide: Text.ElideRight
                                                                        }

                                                                        Rectangle {
                                                                            Layout.preferredHeight: 24
                                                                            Layout.preferredWidth: colBtnRow.implicitWidth + 14
                                                                            radius: 6
                                                                            color: wallpapers.settings.cardColor
                                                                            border.width: 1
                                                                            border.color: parent.parent.expanded ? wallpapers.settings.accentColor : wallpapers.settings.cardBorderColor

                                                                            Row {
                                                                                id: colBtnRow

                                                                                anchors.centerIn: parent
                                                                                spacing: 6

                                                                                Rectangle {
                                                                                    anchors.verticalCenter: parent.verticalCenter
                                                                                    width: 14
                                                                                    height: 14
                                                                                    radius: 4
                                                                                    color: propItem.pType === "color" ? wallpapers.weRgbToHex(String(propItem.curVal || "0 0 0")) : "#000000"
                                                                                    border.width: 1
                                                                                    border.color: Qt.alpha("#FFFFFF", 0.35)
                                                                                }

                                                                                Text {
                                                                                    anchors.verticalCenter: parent.verticalCenter
                                                                                    text: propItem.pType === "color" ? wallpapers.weRgbToHex(String(propItem.curVal || "0 0 0")).toUpperCase() : ""
                                                                                    color: wallpapers.settings.secondaryTextColor
                                                                                    font: wallpapers.settings.popupMicroFont
                                                                                }
                                                                            }

                                                                            MouseArea {
                                                                                anchors.fill: parent
                                                                                cursorShape: Qt.PointingHandCursor
                                                                                onClicked: window.weColorPickerKey = (window.weColorPickerKey === propItem.pKey ? "" : propItem.pKey)
                                                                            }
                                                                        }
                                                                    }

                                                                    RowLayout {
                                                                        visible: parent.expanded
                                                                        Layout.fillWidth: true
                                                                        spacing: 6

                                                                        Flow {
                                                                            Layout.fillWidth: true
                                                                            spacing: 5

                                                                            Repeater {
                                                                                model: [
                                                                                    String(wallpapers.settings.accentColor),
                                                                                    "#FFFFFF", "#111318", "#EF4444", "#F97316",
                                                                                    "#FACC15", "#22C55E", "#06B6D4", "#3B82F6",
                                                                                    "#8B5CF6", "#EC4899"
                                                                                ]

                                                                                delegate: Rectangle {
                                                                                    id: weSw

                                                                                    required property var modelData

                                                                                    width: 20
                                                                                    height: 20
                                                                                    radius: 5
                                                                                    color: String(modelData)
                                                                                    border.width: 1
                                                                                    border.color: Qt.alpha("#FFFFFF", 0.32)

                                                                                    MouseArea {
                                                                                        anchors.fill: parent
                                                                                        cursorShape: Qt.PointingHandCursor
                                                                                        onClicked: {
                                                                                            const rgb = wallpapers.weHexToRgb(String(weSw.modelData))
                                                                                            if (rgb !== "")
                                                                                                wallpapers.weUpdateProperty(propItem.pKey, rgb, true)
                                                                                        }
                                                                                    }
                                                                                }
                                                                            }
                                                                        }

                                                                        Rectangle {
                                                                            Layout.preferredWidth: 82
                                                                            Layout.preferredHeight: 24
                                                                            radius: 5
                                                                            color: wallpapers.dark ? Qt.alpha("#000000", 0.35) : Qt.alpha("#000000", 0.06)
                                                                            border.width: 1
                                                                            border.color: wallpapers.settings.cardBorderColor

                                                                            TextInput {
                                                                                anchors.fill: parent
                                                                                anchors.leftMargin: 6
                                                                                anchors.rightMargin: 6
                                                                                verticalAlignment: Text.AlignVCenter
                                                                                text: propItem.pType === "color" ? wallpapers.weRgbToHex(String(propItem.curVal || "0 0 0")) : ""
                                                                                color: wallpapers.settings.textColor
                                                                                font: wallpapers.settings.popupMicroFont
                                                                                selectByMouse: true
                                                                                onEditingFinished: {
                                                                                    const rgb = wallpapers.weHexToRgb(text)
                                                                                    if (rgb !== "")
                                                                                        wallpapers.weUpdateProperty(propItem.pKey, rgb, true)
                                                                                }
                                                                            }
                                                                        }
                                                                    }
                                                                }

                                                                // 5) Combo / Dropdown Option Pills
                                                                ColumnLayout {
                                                                    visible: propItem.pType === "combo"
                                                                    Layout.fillWidth: true
                                                                    spacing: 4

                                                                    Text {
                                                                        text: propItem.modelData.label || propItem.pKey
                                                                        color: wallpapers.settings.textColor
                                                                        font: wallpapers.settings.popupSmallFont
                                                                    }

                                                                    Flow {
                                                                        Layout.fillWidth: true
                                                                        spacing: 5

                                                                        Repeater {
                                                                            model: propItem.pType === "combo" ? wallpapers.toJsArray(propItem.modelData.options) : []

                                                                            delegate: Rectangle {
                                                                                id: cmbOpt

                                                                                required property var modelData
                                                                                readonly property bool on: String(propItem.curVal) === String(modelData.value)

                                                                                height: 23
                                                                                width: cmbTxt.implicitWidth + 14
                                                                                radius: 6
                                                                                color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.24)
                                                                                    : cmbHover.containsMouse ? wallpapers.settings.hoverColor : wallpapers.settings.cardColor
                                                                                border.width: 1
                                                                                border.color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.5) : wallpapers.settings.cardBorderColor

                                                                                Text {
                                                                                    id: cmbTxt

                                                                                    anchors.centerIn: parent
                                                                                    text: String(cmbOpt.modelData.label || cmbOpt.modelData.value || "")
                                                                                    color: cmbOpt.on ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                                                    font: wallpapers.settings.popupMicroFont
                                                                                }

                                                                                MouseArea {
                                                                                    id: cmbHover

                                                                                    anchors.fill: parent
                                                                                    hoverEnabled: true
                                                                                    cursorShape: Qt.PointingHandCursor
                                                                                    onClicked: wallpapers.weUpdateProperty(propItem.pKey, String(cmbOpt.modelData.value), true)
                                                                                }
                                                                            }
                                                                        }
                                                                    }
                                                                }

                                                                // 6) Text / File Input
                                                                RowLayout {
                                                                    visible: propItem.pType === "textinput" || propItem.pType === "file"
                                                                    Layout.fillWidth: true
                                                                    spacing: 8

                                                                    Text {
                                                                        Layout.preferredWidth: 140
                                                                        text: propItem.modelData.label || propItem.pKey
                                                                        color: wallpapers.settings.textColor
                                                                        font: wallpapers.settings.popupSmallFont
                                                                        elide: Text.ElideRight
                                                                    }

                                                                    Rectangle {
                                                                        Layout.fillWidth: true
                                                                        Layout.preferredHeight: 26
                                                                        radius: 6
                                                                        color: wallpapers.dark ? Qt.alpha("#000000", 0.30) : Qt.alpha("#000000", 0.05)
                                                                        border.width: 1
                                                                        border.color: wallpapers.settings.cardBorderColor

                                                                        TextInput {
                                                                            anchors.fill: parent
                                                                            anchors.leftMargin: 8
                                                                            anchors.rightMargin: 8
                                                                            verticalAlignment: Text.AlignVCenter
                                                                            text: String(propItem.curVal || "")
                                                                            color: wallpapers.settings.textColor
                                                                            font: wallpapers.settings.popupMicroFont
                                                                            clip: true
                                                                            selectByMouse: true
                                                                            onEditingFinished: wallpapers.weUpdateProperty(propItem.pKey, text, true)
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
                            }

                            // Subtle vertical divider between Left Hero and Right Browser
                            Rectangle {
                                Layout.fillHeight: true
                                Layout.preferredWidth: 1
                                color: wallpapers.settings.dividerColor
                            }

                            // ── RIGHT BROWSER COLUMN: FILTERS + RESPONSIVE GRID (~44%) ──
                            Item {
                                id: rightCol

                                Layout.preferredWidth: Math.max(460, Math.min(760, Math.round(surface.width * 0.44)))
                                Layout.minimumWidth: 420
                                Layout.fillHeight: true
                                clip: true

                                ColumnLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    anchors.topMargin: 10
                                    anchors.bottomMargin: 8
                                    spacing: 8

                                    // ── WALLHAVEN SORT & FILTER BARS ──
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        visible: window.activeTab === "wallhaven"
                                        spacing: 7

                                        // Wallhaven Hidden view header
                                        RowLayout {
                                            Layout.fillWidth: true
                                            visible: window.whHiddenView
                                            spacing: 8

                                            ActionPill {
                                                implicitHeight: 26
                                                subtle: true
                                                label: qsTr("← Browse")
                                                onTapped: window.setWhHiddenView(false)
                                            }

                                            Text {
                                                text: wallpapers.theme.icons.eyeOff
                                                color: wallpapers.settings.accentColor
                                                font.family: wallpapers.theme.iconFontFamily
                                                font.pixelSize: 13 + wallpapers.theme.iconSizeAdjust
                                            }

                                            Text {
                                                text: qsTr("%1 hidden Wallhaven").arg(window.filteredWhHiddenItems.length)
                                                color: wallpapers.settings.secondaryTextColor
                                                font: wallpapers.settings.popupSmallFont
                                            }

                                            Item { Layout.fillWidth: true }

                                            ActionPill {
                                                visible: window.whHiddenItems.length > 0
                                                implicitHeight: 26
                                                label: qsTr("Restore all")
                                                onTapped: wallpapers.restoreHiddenScope("wallhaven")
                                            }
                                        }

                                        // Active "Browse all by @<uploader> (N)" banner
                                        Rectangle {
                                            visible: !window.whHiddenView && window.whBrowsingUploader !== ""
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 30
                                            radius: 8
                                            color: Qt.alpha(wallpapers.settings.accentColor, wallpapers.dark ? 0.16 : 0.12)
                                            border.width: 1
                                            border.color: Qt.alpha(wallpapers.settings.accentColor, 0.42)

                                            RowLayout {
                                                anchors.fill: parent
                                                anchors.leftMargin: 10
                                                anchors.rightMargin: 6
                                                spacing: 7

                                                Text {
                                                    text: wallpapers.theme.icons.profile
                                                    color: wallpapers.settings.accentColor
                                                    font.family: wallpapers.theme.iconFontFamily
                                                    font.pixelSize: 14 + wallpapers.theme.iconSizeAdjust
                                                }

                                                Text {
                                                    Layout.fillWidth: true
                                                    elide: Text.ElideRight
                                                    text: {
                                                        if (wallpapers.whLoading)
                                                            return qsTr("Loading wallpapers by @%1…").arg(window.whBrowsingUploader)
                                                        const stored = wallpapers.isFavoriteUploader(window.whBrowsingUploader) ? wallpapers.whUploaderCount(window.whBrowsingUploader) : -1
                                                        const cnt = stored > 0 ? stored : wallpapers.whTotal
                                                        return qsTr("Browse all by @%1 (%2)").arg(window.whBrowsingUploader).arg(wallpapers.formatNumber(cnt))
                                                    }
                                                    color: wallpapers.settings.textColor
                                                    font.family: wallpapers.settings.popupSmallFont.family
                                                    font.pixelSize: 12
                                                    font.weight: 700
                                                    font.variableAxes: wallpapers.settings.popupSmallFont.variableAxes
                                                }

                                                // Favorite / Unfavorite Uploader button inside active Uploader Banner
                                                Rectangle {
                                                    id: whBannerFavBtn

                                                    readonly property bool isFav: window.whBrowsingUploader !== "" && wallpapers.isFavoriteUploader(window.whBrowsingUploader)

                                                    Layout.preferredHeight: 22
                                                    Layout.preferredWidth: whBannerFavRow.implicitWidth + 14
                                                    radius: 6
                                                    color: isFav
                                                        ? Qt.alpha(wallpapers.settings.favoriteColor, 0.24)
                                                        : whBannerFavMouse.containsMouse
                                                            ? wallpapers.settings.hoverColor
                                                            : Qt.alpha("#000000", wallpapers.dark ? 0.22 : 0.05)
                                                    border.width: 1
                                                    border.color: isFav
                                                        ? Qt.alpha(wallpapers.settings.favoriteColor, 0.60)
                                                        : wallpapers.settings.cardBorderColor

                                                    Row {
                                                        id: whBannerFavRow

                                                        anchors.centerIn: parent
                                                        spacing: 4

                                                        Text {
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: wallpapers.theme.icons.star
                                                            color: (whBannerFavBtn.isFav || whBannerFavMouse.containsMouse)
                                                                ? wallpapers.settings.favoriteColor
                                                                : wallpapers.settings.secondaryTextColor
                                                            font.family: whBannerFavBtn.isFav ? wallpapers.theme.iconFillFontFamily : wallpapers.theme.iconFontFamily
                                                            font.pixelSize: 11 + wallpapers.theme.iconSizeAdjust
                                                        }

                                                        Text {
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: whBannerFavBtn.isFav ? qsTr("Favorited") : qsTr("Favorite")
                                                            color: whBannerFavBtn.isFav ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                            font.family: wallpapers.settings.popupMicroFont.family
                                                            font.pixelSize: 11
                                                            font.weight: whBannerFavBtn.isFav ? 700 : 600
                                                            font.variableAxes: wallpapers.settings.popupMicroFont.variableAxes
                                                        }
                                                    }

                                                    MouseArea {
                                                        id: whBannerFavMouse

                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: wallpapers.toggleFavoriteUploader(window.whBrowsingUploader, -1)
                                                    }

                                                    ToolTip.visible: whBannerFavMouse.containsMouse
                                                    ToolTip.delay: 300
                                                    ToolTip.text: whBannerFavBtn.isFav
                                                        ? qsTr("Remove from Favorite Uploaders")
                                                        : qsTr("Pin uploader to Favorite Uploaders")
                                                }

                                                ToolIconButton {
                                                    btnSize: 24
                                                    glyph: wallpapers.theme.icons.globe
                                                    tip: qsTr("Open uploader's Wallhaven profile")
                                                    onTapped: Qt.openUrlExternally(`https://wallhaven.cc/user/${encodeURIComponent(window.whBrowsingUploader)}/uploads`)
                                                }

                                                ActionPill {
                                                    implicitHeight: 22
                                                    subtle: true
                                                    glyph: wallpapers.theme.icons.close
                                                    label: qsTr("Close")
                                                    onTapped: window.clearWhUploader()
                                                }
                                            }
                                        }

                                        // Row 1: 7 Sort Tabs (Relevance | Toplist | Hot | Latest | Random | Views | Favs)
                                        RowLayout {
                                            Layout.fillWidth: true
                                            visible: !window.whHiddenView
                                            spacing: 3

                                            Repeater {
                                                model: [
                                                    { id: "relevance", label: qsTr("Relevance") },
                                                    { id: "toplist", label: qsTr("Toplist") },
                                                    { id: "hot", label: qsTr("Hot") },
                                                    { id: "date_added", label: qsTr("Latest") },
                                                    { id: "random", label: qsTr("Random") },
                                                    { id: "views", label: qsTr("Views") },
                                                    { id: "favorites", label: qsTr("Favs") }
                                                ]

                                                delegate: Rectangle {
                                                    id: sortBtn

                                                    required property var modelData
                                                    readonly property bool active: wallpapers.whSorting === modelData.id

                                                    Layout.fillWidth: true
                                                    Layout.preferredHeight: 26
                                                    radius: 6
                                                    color: active ? Qt.alpha(wallpapers.settings.accentColor, 0.24)
                                                        : sortHover.containsMouse ? wallpapers.settings.hoverColor : "transparent"
                                                    border.width: active ? 1 : 0
                                                    border.color: Qt.alpha(wallpapers.settings.accentColor, 0.45)

                                                    Text {
                                                        anchors.centerIn: parent
                                                        text: sortBtn.modelData.label
                                                        color: sortBtn.active ? wallpapers.settings.textColor
                                                            : sortHover.containsMouse ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                        font.family: wallpapers.settings.popupMicroFont.family
                                                        font.pixelSize: 11
                                                        font.weight: sortBtn.active ? 700 : 600
                                                        font.variableAxes: wallpapers.settings.popupMicroFont.variableAxes
                                                    }

                                                    MouseArea {
                                                        id: sortHover

                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: {
                                                            window.openDropdown = ""
                                                            wallpapers.whSorting = sortBtn.modelData.id
                                                            wallpapers.saveWallhavenConfig()
                                                            window.selectedId = ""
                                                            wallpapers.fetchWallhaven(1, false)
                                                        }
                                                    }
                                                }
                                            }

                                            // Order direction toggle (desc / asc)
                                            Rectangle {
                                                Layout.preferredWidth: 26
                                                Layout.preferredHeight: 26
                                                radius: 6
                                                color: ordHover.containsMouse ? wallpapers.settings.hoverColor : "transparent"

                                                Text {
                                                    anchors.centerIn: parent
                                                    text: wallpapers.whOrder === "desc" ? wallpapers.theme.icons.chevronDown : wallpapers.theme.icons.chevronUp
                                                    color: wallpapers.settings.secondaryTextColor
                                                    font.family: wallpapers.theme.iconFontFamily
                                                    font.pixelSize: 13 + wallpapers.theme.iconSizeAdjust
                                                }

                                                MouseArea {
                                                    id: ordHover

                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: {
                                                        wallpapers.whOrder = wallpapers.whOrder === "desc" ? "asc" : "desc"
                                                        wallpapers.saveWallhavenConfig()
                                                        window.selectedId = ""
                                                        wallpapers.fetchWallhaven(1, false)
                                                    }
                                                }

                                                ToolTip.visible: ordHover.containsMouse
                                                ToolTip.delay: 400
                                                ToolTip.text: wallpapers.whOrder === "desc" ? qsTr("Descending (click for ascending)") : qsTr("Ascending (click for descending)")
                                            }
                                        }

                                        // Row 2: Categories + Purity + TopRange (when Toplist) + Res + Ratio + Color + AI Filter + Count
                                        Flow {
                                            Layout.fillWidth: true
                                            visible: !window.whHiddenView
                                            spacing: 4

                                            // General / Anime / People multi-select pill group
                                            Rectangle {
                                                height: 24
                                                width: catRow.implicitWidth + 4
                                                radius: 6
                                                color: wallpapers.dark ? Qt.alpha("#000000", 0.26) : Qt.alpha("#000000", 0.05)
                                                border.width: 1
                                                border.color: wallpapers.settings.cardBorderColor

                                                Row {
                                                    id: catRow

                                                    anchors.centerIn: parent
                                                    spacing: 1

                                                    Repeater {
                                                        model: [
                                                            { idx: 0, label: qsTr("General") },
                                                            { idx: 1, label: qsTr("Anime") },
                                                            { idx: 2, label: qsTr("People") }
                                                        ]

                                                        delegate: Rectangle {
                                                            id: catPill

                                                            required property var modelData
                                                            readonly property bool on: wallpapers.whCategoryBit(modelData.idx)

                                                            height: 20
                                                            width: catTxt.implicitWidth + 10
                                                            radius: 4
                                                            color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.26)
                                                                : catHover.containsMouse ? wallpapers.settings.hoverColor : "transparent"

                                                            Text {
                                                                id: catTxt

                                                                anchors.centerIn: parent
                                                                text: catPill.modelData.label
                                                                color: catPill.on ? wallpapers.settings.textColor : wallpapers.settings.tertiaryTextColor
                                                                font: wallpapers.settings.popupMicroFont
                                                            }

                                                            MouseArea {
                                                                id: catHover

                                                                anchors.fill: parent
                                                                hoverEnabled: true
                                                                cursorShape: Qt.PointingHandCursor
                                                                onClicked: {
                                                                    window.openDropdown = ""
                                                                    wallpapers.toggleWhCategory(catPill.modelData.idx)
                                                                }
                                                            }
                                                        }
                                                    }
                                                }
                                            }

                                            // Purity dropdown pill
                                            Rectangle {
                                                height: 24
                                                width: purRow.implicitWidth + 12
                                                radius: 6
                                                color: window.openDropdown === "purity" ? wallpapers.settings.selectedColor
                                                    : purHover.containsMouse ? wallpapers.settings.hoverColor : "transparent"
                                                border.width: window.openDropdown === "purity" ? 1 : 0
                                                border.color: wallpapers.settings.cardBorderColor

                                                Row {
                                                    id: purRow

                                                    anchors.centerIn: parent
                                                    spacing: 3

                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: {
                                                            const p = wallpapers.whPurity
                                                            if (p === "100") return "SFW"
                                                            if (p === "110") return "SFW+"
                                                            if (p === "111") return "All"
                                                            if (p === "001") return "NSFW"
                                                            if (p === "010") return "Sketchy"
                                                            return "Purity"
                                                        }
                                                        color: wallpapers.whPurity === "100" ? wallpapers.settings.secondaryTextColor : wallpapers.settings.accentColor
                                                        font: wallpapers.settings.popupMicroFont
                                                    }

                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: wallpapers.theme.icons.chevronDown
                                                        color: wallpapers.settings.tertiaryTextColor
                                                        font.family: wallpapers.theme.iconFontFamily
                                                        font.pixelSize: 11 + wallpapers.theme.iconSizeAdjust
                                                    }
                                                }

                                                MouseArea {
                                                    id: purHover

                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: window.openDropdown = window.openDropdown === "purity" ? "" : "purity"
                                                }
                                            }

                                            // Toplist time range pill (visible when sorting === "toplist")
                                            Rectangle {
                                                visible: wallpapers.whSorting === "toplist"
                                                height: 24
                                                width: trRow.implicitWidth + 12
                                                radius: 6
                                                color: window.openDropdown === "topRange" ? wallpapers.settings.selectedColor
                                                    : trHover.containsMouse ? wallpapers.settings.hoverColor : "transparent"
                                                border.width: window.openDropdown === "topRange" ? 1 : 0
                                                border.color: wallpapers.settings.cardBorderColor

                                                Row {
                                                    id: trRow

                                                    anchors.centerIn: parent
                                                    spacing: 3

                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: wallpapers.whTopRangeLabel(wallpapers.whTopRange)
                                                        color: wallpapers.settings.accentColor
                                                        font: wallpapers.settings.popupMicroFont
                                                    }

                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: wallpapers.theme.icons.chevronDown
                                                        color: wallpapers.settings.tertiaryTextColor
                                                        font.family: wallpapers.theme.iconFontFamily
                                                        font.pixelSize: 11 + wallpapers.theme.iconSizeAdjust
                                                    }
                                                }

                                                MouseArea {
                                                    id: trHover

                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: window.openDropdown = window.openDropdown === "topRange" ? "" : "topRange"
                                                }
                                            }

                                            // Resolution dropdown pill (4K+ / 1440p+ / 1080p+ / Any)
                                            Rectangle {
                                                height: 24
                                                width: resRow.implicitWidth + 12
                                                radius: 6
                                                color: window.openDropdown === "res" ? wallpapers.settings.selectedColor
                                                    : resHover.containsMouse ? wallpapers.settings.hoverColor : "transparent"
                                                border.width: window.openDropdown === "res" ? 1 : 0
                                                border.color: wallpapers.settings.cardBorderColor

                                                Row {
                                                    id: resRow

                                                    anchors.centerIn: parent
                                                    spacing: 3

                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: wallpapers.whAtleastLabel(wallpapers.whAtleast)
                                                        color: wallpapers.settings.secondaryTextColor
                                                        font: wallpapers.settings.popupMicroFont
                                                    }

                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: wallpapers.theme.icons.chevronDown
                                                        color: wallpapers.settings.tertiaryTextColor
                                                        font.family: wallpapers.theme.iconFontFamily
                                                        font.pixelSize: 11 + wallpapers.theme.iconSizeAdjust
                                                    }
                                                }

                                                MouseArea {
                                                    id: resHover

                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: window.openDropdown = window.openDropdown === "res" ? "" : "res"
                                                }
                                            }

                                            // Ratio dropdown pill (16:9 / 21:9 / etc.)
                                            Rectangle {
                                                height: 24
                                                width: ratRow.implicitWidth + 12
                                                radius: 6
                                                color: window.openDropdown === "ratio" ? wallpapers.settings.selectedColor
                                                    : ratHover.containsMouse ? wallpapers.settings.hoverColor : "transparent"
                                                border.width: window.openDropdown === "ratio" ? 1 : 0
                                                border.color: wallpapers.settings.cardBorderColor

                                                Row {
                                                    id: ratRow

                                                    anchors.centerIn: parent
                                                    spacing: 3

                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: wallpapers.whRatioLabel(wallpapers.whRatios)
                                                        color: wallpapers.settings.secondaryTextColor
                                                        font: wallpapers.settings.popupMicroFont
                                                    }

                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: wallpapers.theme.icons.chevronDown
                                                        color: wallpapers.settings.tertiaryTextColor
                                                        font.family: wallpapers.theme.iconFontFamily
                                                        font.pixelSize: 11 + wallpapers.theme.iconSizeAdjust
                                                    }
                                                }

                                                MouseArea {
                                                    id: ratHover

                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: window.openDropdown = window.openDropdown === "ratio" ? "" : "ratio"
                                                }
                                            }

                                            // Color dropdown pill
                                            Rectangle {
                                                height: 24
                                                width: colRow.implicitWidth + 12
                                                radius: 6
                                                color: window.openDropdown === "color" ? wallpapers.settings.selectedColor
                                                    : colHover.containsMouse ? wallpapers.settings.hoverColor : "transparent"
                                                border.width: window.openDropdown === "color" ? 1 : 0
                                                border.color: wallpapers.settings.cardBorderColor

                                                Row {
                                                    id: colRow

                                                    anchors.centerIn: parent
                                                    spacing: 4

                                                    Rectangle {
                                                        visible: wallpapers.whColor !== ""
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        width: 10
                                                        height: 10
                                                        radius: 3
                                                        color: wallpapers.whColor !== "" ? ("#" + wallpapers.whColor) : "transparent"
                                                        border.width: 1
                                                        border.color: Qt.alpha("#FFFFFF", 0.35)
                                                    }

                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: wallpapers.whColor !== "" ? ("#" + wallpapers.whColor) : qsTr("Color")
                                                        color: wallpapers.settings.secondaryTextColor
                                                        font: wallpapers.settings.popupMicroFont
                                                    }

                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: wallpapers.theme.icons.chevronDown
                                                        color: wallpapers.settings.tertiaryTextColor
                                                        font.family: wallpapers.theme.iconFontFamily
                                                        font.pixelSize: 11 + wallpapers.theme.iconSizeAdjust
                                                    }
                                                }

                                                MouseArea {
                                                    id: colHover

                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: window.openDropdown = window.openDropdown === "color" ? "" : "color"
                                                }
                                            }

                                            // AI Art filter toggle pill (hide/show AI-generated art)
                                            Rectangle {
                                                height: 24
                                                width: aiTxt.implicitWidth + 12
                                                radius: 6
                                                color: wallpapers.whAiFilter ? Qt.alpha(wallpapers.settings.accentColor, 0.24)
                                                    : aiHover.containsMouse ? wallpapers.settings.hoverColor : "transparent"
                                                border.width: wallpapers.whAiFilter ? 1 : 0
                                                border.color: Qt.alpha(wallpapers.settings.accentColor, 0.45)

                                                Text {
                                                    id: aiTxt

                                                    anchors.centerIn: parent
                                                    text: wallpapers.whAiFilter ? qsTr("No AI") : qsTr("AI")
                                                    color: wallpapers.whAiFilter ? wallpapers.settings.textColor : wallpapers.settings.tertiaryTextColor
                                                    font: wallpapers.settings.popupMicroFont
                                                }

                                                MouseArea {
                                                    id: aiHover

                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: {
                                                        wallpapers.whAiFilter = !wallpapers.whAiFilter
                                                        wallpapers.saveWallhavenConfig()
                                                        window.selectedId = ""
                                                        wallpapers.fetchWallhaven(1, false)
                                                    }
                                                }

                                                ToolTip.visible: aiHover.containsMouse
                                                ToolTip.delay: 350
                                                ToolTip.text: wallpapers.whAiFilter ? qsTr("AI art filtered out (click to include)") : qsTr("Click to filter out AI-generated art")
                                            }

                                            // Favorite Uploaders toggle pill
                                            Rectangle {
                                                id: whFavUpToggle

                                                readonly property int upCount: {
                                                    void wallpapers.favoriteUploaderRev
                                                    return wallpapers.favoriteUploaders.length
                                                }
                                                readonly property bool openState: (upCount > 0 && !window.whFavUploadersCollapsed) || (upCount === 0 && window.whFavUploadersHintOpen)

                                                height: 24
                                                width: whFavUpBtnRow.implicitWidth + 12
                                                radius: 6
                                                color: openState
                                                    ? Qt.alpha(wallpapers.settings.favoriteColor, wallpapers.dark ? 0.16 : 0.14)
                                                    : whFavUpBtnHover.containsMouse
                                                        ? wallpapers.settings.hoverColor
                                                        : "transparent"
                                                border.width: 1
                                                border.color: openState
                                                    ? Qt.alpha(wallpapers.settings.favoriteColor, 0.45)
                                                    : wallpapers.settings.cardBorderColor

                                                Row {
                                                    id: whFavUpBtnRow

                                                    anchors.centerIn: parent
                                                    spacing: 4

                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: wallpapers.theme.icons.star
                                                        color: wallpapers.settings.favoriteColor
                                                        font.family: whFavUpToggle.upCount > 0 ? wallpapers.theme.iconFillFontFamily : wallpapers.theme.iconFontFamily
                                                        font.pixelSize: 11 + wallpapers.theme.iconSizeAdjust
                                                    }

                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: qsTr("Uploaders")
                                                        color: whFavUpToggle.openState ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                        font.family: wallpapers.settings.popupMicroFont.family
                                                        font.pixelSize: 11
                                                        font.weight: whFavUpToggle.openState ? 700 : 600
                                                        font.variableAxes: wallpapers.settings.popupMicroFont.variableAxes
                                                    }

                                                    Text {
                                                        visible: whFavUpToggle.upCount > 0
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: `${whFavUpToggle.upCount}`
                                                        color: wallpapers.settings.favoriteColor
                                                        font: wallpapers.settings.popupMicroFont
                                                    }
                                                }

                                                MouseArea {
                                                    id: whFavUpBtnHover

                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: {
                                                        if (wallpapers.favoriteUploaders.length > 0)
                                                            window.whFavUploadersCollapsed = !window.whFavUploadersCollapsed
                                                        else
                                                            window.whFavUploadersHintOpen = !window.whFavUploadersHintOpen
                                                    }
                                                }

                                                ToolTip.visible: whFavUpBtnHover.containsMouse
                                                ToolTip.delay: 300
                                                ToolTip.text: qsTr("Favorite Wallhaven uploaders")
                                            }

                                            // Hidden Wallhaven items pill
                                            Rectangle {
                                                id: whHidToggle

                                                readonly property int hidCount: window.whHiddenItems.length

                                                height: 24
                                                width: whHidBtnRow.implicitWidth + 12
                                                radius: 6
                                                color: whHidBtnHover.containsMouse ? wallpapers.settings.hoverColor : "transparent"
                                                border.width: 1
                                                border.color: wallpapers.settings.cardBorderColor

                                                Row {
                                                    id: whHidBtnRow

                                                    anchors.centerIn: parent
                                                    spacing: 4

                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: wallpapers.theme.icons.eyeOff
                                                        color: wallpapers.settings.secondaryTextColor
                                                        font.family: wallpapers.theme.iconFontFamily
                                                        font.pixelSize: 11 + wallpapers.theme.iconSizeAdjust
                                                    }

                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: qsTr("Hidden")
                                                        color: wallpapers.settings.secondaryTextColor
                                                        font.family: wallpapers.settings.popupMicroFont.family
                                                        font.pixelSize: 11
                                                        font.weight: 600
                                                        font.variableAxes: wallpapers.settings.popupMicroFont.variableAxes
                                                    }

                                                    Text {
                                                        visible: whHidToggle.hidCount > 0
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: `${whHidToggle.hidCount}`
                                                        color: wallpapers.settings.tertiaryTextColor
                                                        font: wallpapers.settings.popupMicroFont
                                                    }
                                                }

                                                MouseArea {
                                                    id: whHidBtnHover

                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: window.setWhHiddenView(true)
                                                }

                                                ToolTip.visible: whHidBtnHover.containsMouse
                                                ToolTip.delay: 300
                                                ToolTip.text: qsTr("View hidden Wallhaven wallpapers")
                                            }

                                            Text {
                                                height: 24
                                                verticalAlignment: Text.AlignVCenter
                                                leftPadding: 4
                                                text: wallpapers.whLoading && wallpapers.whItems.length === 0
                                                    ? qsTr("Loading…")
                                                    : `${wallpapers.formatNumber(wallpapers.whTotal)}`
                                                color: wallpapers.settings.tertiaryTextColor
                                                font: wallpapers.settings.popupMicroFont
                                            }
                                        }

                                        // ── FAVORITE UPLOADERS QUICK CHIP STRIP ──
                                        Item {
                                            id: whFavUpStrip

                                            readonly property int upCount: {
                                                void wallpapers.favoriteUploaderRev
                                                return wallpapers.favoriteUploaders.length
                                            }

                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 26
                                            visible: !window.whHiddenView && ((upCount > 0 && !window.whFavUploadersCollapsed) || (upCount === 0 && window.whFavUploadersHintOpen))

                                            Text {
                                                visible: whFavUpStrip.upCount === 0
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: qsTr("No favorite uploaders yet — click ★ next to any @uploader to pin them here.")
                                                color: wallpapers.settings.tertiaryTextColor
                                                font: wallpapers.settings.popupMicroFont
                                            }

                                            Flickable {
                                                visible: whFavUpStrip.upCount > 0
                                                anchors.fill: parent
                                                contentWidth: whFavUpChipRow.implicitWidth
                                                contentHeight: height
                                                clip: true
                                                boundsBehavior: Flickable.StopAtBounds

                                                Row {
                                                    id: whFavUpChipRow

                                                    height: parent.height
                                                    spacing: 5

                                                    Repeater {
                                                        model: {
                                                            void wallpapers.favoriteUploaderRev
                                                            return wallpapers.favoriteUploaders
                                                        }

                                                        delegate: Rectangle {
                                                            id: favUpChip

                                                            required property var modelData
                                                            readonly property bool activeUp: window.whBrowsingUploader.toLowerCase() === String(favUpChip.modelData.username || "").toLowerCase()
                                                            readonly property bool chipHovered: favUpChipMouse.containsMouse || favUpRmMouse.containsMouse

                                                            anchors.verticalCenter: parent.verticalCenter
                                                            height: 24
                                                            width: favUpChipInner.implicitWidth + 14
                                                            radius: 12
                                                            color: activeUp
                                                                ? Qt.alpha(wallpapers.settings.accentColor, 0.26)
                                                                : chipHovered
                                                                    ? Qt.alpha(wallpapers.settings.favoriteColor, 0.16)
                                                                    : Qt.alpha(wallpapers.settings.favoriteColor, wallpapers.dark ? 0.09 : 0.08)
                                                            border.width: 1
                                                            border.color: activeUp
                                                                ? Qt.alpha(wallpapers.settings.accentColor, 0.62)
                                                                : chipHovered
                                                                    ? Qt.alpha(wallpapers.settings.favoriteColor, 0.55)
                                                                    : Qt.alpha(wallpapers.settings.favoriteColor, 0.28)

                                                            Behavior on color {
                                                                ColorAnimation { duration: 110 }
                                                            }

                                                            Row {
                                                                id: favUpChipInner

                                                                anchors.centerIn: parent
                                                                spacing: 5

                                                                Text {
                                                                    anchors.verticalCenter: parent.verticalCenter
                                                                    text: wallpapers.theme.icons.star
                                                                    color: favUpChip.activeUp ? wallpapers.settings.accentColor : wallpapers.settings.favoriteColor
                                                                    font.family: wallpapers.theme.iconFillFontFamily
                                                                    font.pixelSize: 10 + wallpapers.theme.iconSizeAdjust
                                                                }

                                                                Text {
                                                                    anchors.verticalCenter: parent.verticalCenter
                                                                    text: {
                                                                        const nm = "@" + (favUpChip.modelData.username || favUpChip.modelData.key || "")
                                                                        return favUpChip.modelData.count > 0
                                                                            ? `${nm} · ${wallpapers.formatNumber(favUpChip.modelData.count)}`
                                                                            : nm
                                                                    }
                                                                    color: wallpapers.settings.textColor
                                                                    font.family: wallpapers.settings.popupMicroFont.family
                                                                    font.pixelSize: 11
                                                                    font.weight: favUpChip.activeUp ? 700 : 600
                                                                    font.variableAxes: wallpapers.settings.popupMicroFont.variableAxes
                                                                }

                                                                Item {
                                                                    anchors.verticalCenter: parent.verticalCenter
                                                                    width: 13
                                                                    height: 13

                                                                    Text {
                                                                        anchors.centerIn: parent
                                                                        text: wallpapers.theme.icons.close
                                                                        color: favUpRmMouse.containsMouse ? wallpapers.theme.colors.critical : wallpapers.settings.tertiaryTextColor
                                                                        opacity: favUpChip.chipHovered ? 1.0 : 0.45
                                                                        font.family: wallpapers.theme.iconFontFamily
                                                                        font.pixelSize: 10 + wallpapers.theme.iconSizeAdjust
                                                                    }

                                                                    MouseArea {
                                                                        id: favUpRmMouse

                                                                        anchors.fill: parent
                                                                        anchors.margins: -3
                                                                        hoverEnabled: true
                                                                        cursorShape: Qt.PointingHandCursor
                                                                        z: 2
                                                                        onClicked: wallpapers.removeFavoriteUploader(favUpChip.modelData.username)
                                                                    }
                                                                }
                                                            }

                                                            MouseArea {
                                                                id: favUpChipMouse

                                                                anchors.fill: parent
                                                                anchors.rightMargin: 18
                                                                hoverEnabled: true
                                                                cursorShape: Qt.PointingHandCursor
                                                                onClicked: window.browseWhUploader(favUpChip.modelData.username)
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }

                                        // Inline expandable filter dropdown drawer (clean, never steals window focus!)
                                        Rectangle {
                                            Layout.fillWidth: true
                                            visible: !window.whHiddenView && (window.openDropdown === "purity" || window.openDropdown === "topRange"
                                                || window.openDropdown === "res" || window.openDropdown === "ratio"
                                                || window.openDropdown === "color")
                                            implicitHeight: dropContent.implicitHeight + 16
                                            radius: 9
                                            color: wallpapers.dark ? Qt.alpha("#090B12", 0.92) : Qt.alpha("#FFFFFF", 0.92)
                                            border.width: 1
                                            border.color: wallpapers.settings.cardBorderColor

                                            ColumnLayout {
                                                id: dropContent

                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.top: parent.top
                                                anchors.margins: 8
                                                spacing: 6

                                                // Purity selector
                                                Row {
                                                    visible: window.openDropdown === "purity"
                                                    spacing: 6

                                                    Repeater {
                                                        model: [
                                                            { idx: 0, label: qsTr("SFW"), tone: "#6CCB5F" },
                                                            { idx: 1, label: qsTr("Sketchy"), tone: "#FFD166" },
                                                            { idx: 2, label: qsTr("NSFW"), tone: "#FF6464" }
                                                        ]

                                                        delegate: Rectangle {
                                                            id: pOpt

                                                            required property var modelData
                                                            readonly property bool locked: modelData.idx === 2 && wallpapers.whApiKey === ""
                                                            readonly property bool on: !locked && wallpapers.whPurityBit(modelData.idx)

                                                            height: 26
                                                            width: pOptTxt.implicitWidth + 18
                                                            radius: 7
                                                            opacity: locked ? 0.4 : 1
                                                            color: on ? Qt.alpha(modelData.tone, 0.24)
                                                                : pOptHover.containsMouse && !locked ? wallpapers.settings.hoverColor : wallpapers.settings.cardColor
                                                            border.width: 1
                                                            border.color: on ? Qt.alpha(modelData.tone, 0.6) : wallpapers.settings.cardBorderColor

                                                            Text {
                                                                id: pOptTxt

                                                                anchors.centerIn: parent
                                                                text: pOpt.locked ? `${pOpt.modelData.label} (API key)` : pOpt.modelData.label
                                                                color: pOpt.on ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                                font: wallpapers.settings.popupMicroFont
                                                            }

                                                            MouseArea {
                                                                id: pOptHover

                                                                anchors.fill: parent
                                                                enabled: !pOpt.locked
                                                                hoverEnabled: true
                                                                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                                                onClicked: wallpapers.toggleWhPurity(pOpt.modelData.idx)
                                                            }
                                                        }
                                                    }
                                                }

                                                // Toplist range selector
                                                Flow {
                                                    Layout.fillWidth: true
                                                    visible: window.openDropdown === "topRange"
                                                    spacing: 6

                                                    Repeater {
                                                        model: [
                                                            { val: "1d", label: qsTr("Last Day") },
                                                            { val: "3d", label: qsTr("Last 3 Days") },
                                                            { val: "1w", label: qsTr("Last Week") },
                                                            { val: "1M", label: qsTr("Last Month") },
                                                            { val: "3M", label: qsTr("Last 3 Months") },
                                                            { val: "6M", label: qsTr("Last 6 Months") },
                                                            { val: "1y", label: qsTr("Last Year") }
                                                        ]

                                                        delegate: Rectangle {
                                                            id: rngOpt

                                                            required property var modelData
                                                            readonly property bool on: wallpapers.whTopRange === modelData.val

                                                            height: 26
                                                            width: rngOptTxt.implicitWidth + 16
                                                            radius: 7
                                                            color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.24)
                                                                : rngHover.containsMouse ? wallpapers.settings.hoverColor : wallpapers.settings.cardColor
                                                            border.width: 1
                                                            border.color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.5) : wallpapers.settings.cardBorderColor

                                                            Text {
                                                                id: rngOptTxt

                                                                anchors.centerIn: parent
                                                                text: rngOpt.modelData.label
                                                                color: rngOpt.on ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                                font: wallpapers.settings.popupMicroFont
                                                            }

                                                            MouseArea {
                                                                id: rngHover

                                                                anchors.fill: parent
                                                                hoverEnabled: true
                                                                cursorShape: Qt.PointingHandCursor
                                                                onClicked: {
                                                                    wallpapers.whTopRange = rngOpt.modelData.val
                                                                    wallpapers.saveWallhavenConfig()
                                                                    window.openDropdown = ""
                                                                    window.selectedId = ""
                                                                    wallpapers.fetchWallhaven(1, false)
                                                                }
                                                            }
                                                        }
                                                    }
                                                }

                                                // Resolution selector (At least / Exact + full Wallhaven resolutions)
                                                ColumnLayout {
                                                    Layout.fillWidth: true
                                                    visible: window.openDropdown === "res"
                                                    spacing: 6

                                                    Row {
                                                        spacing: 6

                                                        Repeater {
                                                            model: [
                                                                { exact: false, label: qsTr("At least") },
                                                                { exact: true, label: qsTr("Exact match") }
                                                            ]

                                                            delegate: Rectangle {
                                                                id: resModeOpt

                                                                required property var modelData
                                                                readonly property bool on: wallpapers.whExactRes === modelData.exact

                                                                height: 22
                                                                width: resModeTxt.implicitWidth + 14
                                                                radius: 6
                                                                color: on ? wallpapers.settings.selectedColor : "transparent"
                                                                border.width: 1
                                                                border.color: on ? wallpapers.settings.cardBorderColor : "transparent"

                                                                Text {
                                                                    id: resModeTxt

                                                                    anchors.centerIn: parent
                                                                    text: resModeOpt.modelData.label
                                                                    color: resModeOpt.on ? wallpapers.settings.textColor : wallpapers.settings.tertiaryTextColor
                                                                    font: wallpapers.settings.popupMicroFont
                                                                }

                                                                MouseArea {
                                                                    anchors.fill: parent
                                                                    cursorShape: Qt.PointingHandCursor
                                                                    onClicked: {
                                                                        wallpapers.whExactRes = resModeOpt.modelData.exact
                                                                        wallpapers.saveWallhavenConfig()
                                                                        if (wallpapers.whAtleast !== "") {
                                                                            window.selectedId = ""
                                                                            wallpapers.fetchWallhaven(1, false)
                                                                        }
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }

                                                    Flow {
                                                        Layout.fillWidth: true
                                                        spacing: 6

                                                        Repeater {
                                                            model: [
                                                                { val: "", label: qsTr("Any res") },
                                                                { val: "1920x1080", label: "1920×1080 (1080p)" },
                                                                { val: "2560x1440", label: "2560×1440 (1440p)" },
                                                                { val: "3440x1440", label: "3440×1440 (UW)" },
                                                                { val: "3840x1080", label: "3840×1080 (Dual)" },
                                                                { val: "3840x2160", label: "3840×2160 (4K)" },
                                                                { val: "5120x2880", label: "5120×2880 (5K)" }
                                                            ]

                                                            delegate: Rectangle {
                                                                id: rOpt

                                                                required property var modelData
                                                                readonly property bool on: wallpapers.whAtleast === modelData.val

                                                                height: 26
                                                                width: rOptTxt.implicitWidth + 16
                                                                radius: 7
                                                                color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.24)
                                                                    : rOptHover.containsMouse ? wallpapers.settings.hoverColor : wallpapers.settings.cardColor
                                                                border.width: 1
                                                                border.color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.5) : wallpapers.settings.cardBorderColor

                                                                Text {
                                                                    id: rOptTxt

                                                                    anchors.centerIn: parent
                                                                    text: rOpt.modelData.label
                                                                    color: rOpt.on ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                                    font: wallpapers.settings.popupMicroFont
                                                                }

                                                                MouseArea {
                                                                    id: rOptHover

                                                                    anchors.fill: parent
                                                                    hoverEnabled: true
                                                                    cursorShape: Qt.PointingHandCursor
                                                                    onClicked: {
                                                                        wallpapers.whAtleast = rOpt.modelData.val
                                                                        wallpapers.saveWallhavenConfig()
                                                                        window.openDropdown = ""
                                                                        window.selectedId = ""
                                                                        wallpapers.fetchWallhaven(1, false)
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }
                                                }

                                                // Complete Wallhaven Ratio selector (All Wide, All Portrait, grouped wide/ultrawide + all exact ratios)
                                                ColumnLayout {
                                                    Layout.fillWidth: true
                                                    visible: window.openDropdown === "ratio"
                                                    spacing: 6

                                                    Flow {
                                                        Layout.fillWidth: true
                                                        spacing: 5

                                                        Repeater {
                                                            model: [
                                                                { val: "", label: qsTr("Any ratio") },
                                                                { val: "landscape", label: qsTr("All Wide") },
                                                                { val: "16x9,16x10", label: qsTr("Wide (16:9, 16:10)") },
                                                                { val: "21x9,32x9,48x9", label: qsTr("Ultrawide") },
                                                                { val: "portrait", label: qsTr("All Portrait") },
                                                                { val: "1x1,3x2,4x3,5x4", label: qsTr("Square / Classic") }
                                                            ]

                                                            delegate: Rectangle {
                                                                id: ratGrpOpt

                                                                required property var modelData
                                                                readonly property bool on: wallpapers.whRatios === modelData.val

                                                                height: 26
                                                                width: ratGrpTxt.implicitWidth + 14
                                                                radius: 7
                                                                color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.26)
                                                                    : ratGrpHover.containsMouse ? wallpapers.settings.hoverColor : wallpapers.settings.cardColor
                                                                border.width: 1
                                                                border.color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.55) : wallpapers.settings.cardBorderColor

                                                                Text {
                                                                    id: ratGrpTxt

                                                                    anchors.centerIn: parent
                                                                    text: ratGrpOpt.modelData.label
                                                                    color: ratGrpOpt.on ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                                    font.family: wallpapers.settings.popupMicroFont.family
                                                                    font.pixelSize: 11
                                                                    font.weight: ratGrpOpt.on ? 700 : 600
                                                                    font.variableAxes: wallpapers.settings.popupMicroFont.variableAxes
                                                                }

                                                                MouseArea {
                                                                    id: ratGrpHover

                                                                    anchors.fill: parent
                                                                    hoverEnabled: true
                                                                    cursorShape: Qt.PointingHandCursor
                                                                    onClicked: {
                                                                        wallpapers.whRatios = ratGrpOpt.modelData.val
                                                                        wallpapers.saveWallhavenConfig()
                                                                        window.openDropdown = ""
                                                                        window.selectedId = ""
                                                                        wallpapers.fetchWallhaven(1, false)
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }

                                                    Flow {
                                                        Layout.fillWidth: true
                                                        spacing: 5

                                                        Repeater {
                                                            model: [
                                                                { val: "16x9", label: "16:9" },
                                                                { val: "16x10", label: "16:10" },
                                                                { val: "21x9", label: "21:9" },
                                                                { val: "32x9", label: "32:9" },
                                                                { val: "48x9", label: "48:9" },
                                                                { val: "9x16", label: "9:16" },
                                                                { val: "10x16", label: "10:16" },
                                                                { val: "9x18", label: "9:18" },
                                                                { val: "1x1", label: "1:1" },
                                                                { val: "3x2", label: "3:2" },
                                                                { val: "4x3", label: "4:3" },
                                                                { val: "5x4", label: "5:4" }
                                                            ]

                                                            delegate: Rectangle {
                                                                id: ratOpt

                                                                required property var modelData
                                                                readonly property bool on: wallpapers.whRatios === modelData.val

                                                                height: 24
                                                                width: ratOptTxt.implicitWidth + 14
                                                                radius: 6
                                                                color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.24)
                                                                    : ratOptHover.containsMouse ? wallpapers.settings.hoverColor : wallpapers.settings.cardColor
                                                                border.width: 1
                                                                border.color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.5) : wallpapers.settings.cardBorderColor

                                                                Text {
                                                                    id: ratOptTxt

                                                                    anchors.centerIn: parent
                                                                    text: ratOpt.modelData.label
                                                                    color: ratOpt.on ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                                    font: wallpapers.settings.popupMicroFont
                                                                }

                                                                MouseArea {
                                                                    id: ratOptHover

                                                                    anchors.fill: parent
                                                                    hoverEnabled: true
                                                                    cursorShape: Qt.PointingHandCursor
                                                                    onClicked: {
                                                                        wallpapers.whRatios = ratOpt.modelData.val
                                                                        wallpapers.saveWallhavenConfig()
                                                                        window.openDropdown = ""
                                                                        window.selectedId = ""
                                                                        wallpapers.fetchWallhaven(1, false)
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }
                                                }

                                                // Official Wallhaven 29-color swatch grid
                                                Flow {
                                                    Layout.fillWidth: true
                                                    visible: window.openDropdown === "color"
                                                    spacing: 5

                                                    Rectangle {
                                                        height: 22
                                                        width: anyColTxt.implicitWidth + 14
                                                        radius: 5
                                                        color: wallpapers.whColor === "" ? Qt.alpha(wallpapers.settings.accentColor, 0.24) : wallpapers.settings.cardColor
                                                        border.width: 1
                                                        border.color: wallpapers.whColor === "" ? wallpapers.settings.accentColor : wallpapers.settings.cardBorderColor

                                                        Text {
                                                            id: anyColTxt

                                                            anchors.centerIn: parent
                                                            text: qsTr("Any")
                                                            color: wallpapers.settings.textColor
                                                            font: wallpapers.settings.popupMicroFont
                                                        }

                                                        MouseArea {
                                                            anchors.fill: parent
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: {
                                                                wallpapers.whColor = ""
                                                                wallpapers.saveWallhavenConfig()
                                                                window.openDropdown = ""
                                                                window.selectedId = ""
                                                                wallpapers.fetchWallhaven(1, false)
                                                            }
                                                        }
                                                    }

                                                    Repeater {
                                                        model: wallpapers.whColorPalette

                                                        delegate: Rectangle {
                                                            id: cOpt

                                                            required property var modelData
                                                            readonly property string hex: String(modelData)
                                                            readonly property bool on: wallpapers.whColor.toLowerCase() === hex

                                                            width: 22
                                                            height: 22
                                                            radius: 5
                                                            color: "#" + hex
                                                            border.width: on ? 2 : 1
                                                            border.color: on ? "#FFFFFF" : Qt.alpha("#FFFFFF", 0.22)

                                                            MouseArea {
                                                                anchors.fill: parent
                                                                cursorShape: Qt.PointingHandCursor
                                                                onClicked: {
                                                                    wallpapers.whColor = cOpt.hex
                                                                    wallpapers.saveWallhavenConfig()
                                                                    window.openDropdown = ""
                                                                    window.selectedId = ""
                                                                    wallpapers.fetchWallhaven(1, false)
                                                                }
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }

                                    // ── GALLERY FILTER & FOLDER BARS (Focused Local Folders & Saved Library) ──
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        visible: window.activeTab === "gallery"
                                        spacing: 7

                                        Flickable {
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 28
                                            contentWidth: galPillRow.implicitWidth
                                            contentHeight: height
                                            clip: true
                                            boundsBehavior: Flickable.StopAtBounds

                                            Row {
                                                id: galPillRow

                                                height: parent.height
                                                spacing: 5

                                                Repeater {
                                                    model: window.galleryFilterTabs

                                                    delegate: Rectangle {
                                                        id: gPill

                                                        required property var modelData
                                                        readonly property bool active: window.galleryFilter === modelData.id

                                                        anchors.verticalCenter: parent.verticalCenter
                                                        height: 26
                                                        width: gPillInner.implicitWidth + 16
                                                        radius: 7
                                                        color: active ? Qt.alpha(wallpapers.settings.accentColor, 0.24)
                                                            : gPillHover.containsMouse ? wallpapers.settings.hoverColor : wallpapers.settings.cardColor
                                                        border.width: 1
                                                        border.color: active ? Qt.alpha(wallpapers.settings.accentColor, 0.5) : wallpapers.settings.cardBorderColor

                                                        Row {
                                                            id: gPillInner

                                                            anchors.centerIn: parent
                                                            spacing: 5

                                                            Text {
                                                                visible: gPill.modelData.kind === "folder" || gPill.modelData.kind === "hidden"
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                text: gPill.modelData.kind === "hidden" ? wallpapers.theme.icons.eyeOff : wallpapers.theme.icons.folder
                                                                color: gPill.active ? wallpapers.settings.accentColor : wallpapers.settings.secondaryTextColor
                                                                font.family: wallpapers.theme.iconFontFamily
                                                                font.pixelSize: 11 + wallpapers.theme.iconSizeAdjust
                                                            }

                                                            Text {
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                text: gPill.modelData.label
                                                                color: gPill.active ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                                font.family: wallpapers.settings.popupMicroFont.family
                                                                font.pixelSize: 11
                                                                font.weight: gPill.active ? 700 : 600
                                                                font.variableAxes: wallpapers.settings.popupMicroFont.variableAxes
                                                            }

                                                            Text {
                                                                visible: gPill.modelData.kind !== "hidden" || gPill.modelData.count > 0
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                text: `${gPill.modelData.count}`
                                                                color: wallpapers.settings.tertiaryTextColor
                                                                font: wallpapers.settings.popupMicroFont
                                                            }
                                                        }

                                                        MouseArea {
                                                            id: gPillHover

                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                                                            cursorShape: Qt.PointingHandCursor
                                                            onPressed: window.closeContextMenu()
                                                            onClicked: mouse => {
                                                                if (mouse.button === Qt.RightButton && gPill.modelData.kind === "folder") {
                                                                    if (Date.now() - window.menuDismissedAt < 400)
                                                                        return
                                                                    const pt = gPill.mapToGlobal(mouse.x, mouse.y)
                                                                    window.openFolderMenu(gPill.modelData.folderPath, gPill.modelData.id, pt)
                                                                    return
                                                                }
                                                                window.galleryFilter = gPill.modelData.id
                                                                window.selectedId = ""
                                                            }
                                                        }
                                                    }
                                                }

                                                // + Add Folder button
                                                Rectangle {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    height: 26
                                                    width: addFolderRow.implicitWidth + 14
                                                    radius: 7
                                                    color: addFolderHover.containsMouse ? wallpapers.settings.hoverColor : "transparent"
                                                    border.width: 1
                                                    border.color: wallpapers.settings.cardBorderColor

                                                    Row {
                                                        id: addFolderRow

                                                        anchors.centerIn: parent
                                                        spacing: 4

                                                        Text {
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: wallpapers.theme.icons.add
                                                            color: wallpapers.settings.accentColor
                                                            font.family: wallpapers.theme.iconFontFamily
                                                            font.pixelSize: 12 + wallpapers.theme.iconSizeAdjust
                                                        }

                                                        Text {
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: qsTr("Add Folder")
                                                            color: wallpapers.settings.secondaryTextColor
                                                            font: wallpapers.settings.popupMicroFont
                                                        }
                                                    }

                                                    MouseArea {
                                                        id: addFolderHover

                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: window.openAddFolderDialog("add")
                                                    }
                                                }
                                            }
                                        }

                                        // Local Library actions: Sort + Random Shuffle + Open Save Folder + count
                                        RowLayout {
                                            Layout.fillWidth: true
                                            visible: window.galleryFilter !== "__hidden__"
                                            spacing: 5

                                            Repeater {
                                                model: [
                                                    { id: "default", label: qsTr("Default") },
                                                    { id: "newest", label: qsTr("Newest") },
                                                    { id: "name", label: qsTr("A–Z") }
                                                ]

                                                delegate: Rectangle {
                                                    id: gSort

                                                    required property var modelData
                                                    readonly property bool on: wallpapers.sortMode === modelData.id

                                                    Layout.preferredHeight: 22
                                                    Layout.preferredWidth: gSortTxt.implicitWidth + 12
                                                    radius: 5
                                                    color: on ? wallpapers.settings.selectedColor
                                                        : gSortHover.containsMouse ? wallpapers.settings.hoverColor : "transparent"

                                                    Text {
                                                        id: gSortTxt

                                                        anchors.centerIn: parent
                                                        text: gSort.modelData.label
                                                        color: gSort.on ? wallpapers.settings.textColor : wallpapers.settings.tertiaryTextColor
                                                        font: wallpapers.settings.popupMicroFont
                                                    }

                                                    MouseArea {
                                                        id: gSortHover

                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: wallpapers.sortMode = gSort.modelData.id
                                                    }
                                                }
                                            }

                                            // Shuffle / Random local wallpaper
                                            Rectangle {
                                                Layout.preferredHeight: 22
                                                Layout.preferredWidth: randRow.implicitWidth + 12
                                                radius: 5
                                                color: randHover.containsMouse ? wallpapers.settings.hoverColor : wallpapers.settings.cardColor
                                                border.width: 1
                                                border.color: wallpapers.settings.cardBorderColor

                                                Row {
                                                    id: randRow

                                                    anchors.centerIn: parent
                                                    spacing: 4

                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: wallpapers.theme.icons.shuffle
                                                        color: wallpapers.settings.accentColor
                                                        font.family: wallpapers.theme.iconFontFamily
                                                        font.pixelSize: 11 + wallpapers.theme.iconSizeAdjust
                                                    }

                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: qsTr("Random")
                                                        color: wallpapers.settings.secondaryTextColor
                                                        font: wallpapers.settings.popupMicroFont
                                                    }
                                                }

                                                MouseArea {
                                                    id: randHover

                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: window.applyRandomFromActive()
                                                }
                                            }

                                            Item { Layout.fillWidth: true }

                                            Text {
                                                text: qsTr("%1 local").arg(window.filteredGalleryItems.length)
                                                color: wallpapers.settings.tertiaryTextColor
                                                font: wallpapers.settings.popupMicroFont
                                            }
                                        }

                                        // Gallery Hidden actions row
                                        RowLayout {
                                            Layout.fillWidth: true
                                            visible: window.galleryFilter === "__hidden__"
                                            spacing: 8

                                            Text {
                                                text: qsTr("%1 hidden local wallpapers · Not deleted from disk").arg(window.filteredGalleryHiddenItems.length)
                                                color: wallpapers.settings.tertiaryTextColor
                                                font: wallpapers.settings.popupMicroFont
                                            }

                                            Item { Layout.fillWidth: true }

                                            ActionPill {
                                                visible: window.galleryHiddenItems.length > 0
                                                implicitHeight: 24
                                                label: qsTr("Restore all")
                                                onTapped: wallpapers.restoreHiddenScope("gallery")
                                            }
                                        }
                                    }

                                    // ── DEDICATED WALLPAPER ENGINE TAB HEADER (Installed + Steam Workshop Discover) ──
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        visible: window.activeTab === "we"
                                        spacing: 7

                                        // Row 0: Installed | Workshop sub-switcher + Quick Playback Controls
                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 6

                                            Rectangle {
                                                Layout.preferredHeight: 28
                                                Layout.preferredWidth: weSubRow.implicitWidth + 6
                                                radius: 8
                                                color: wallpapers.dark ? Qt.alpha("#000000", 0.30) : Qt.alpha("#000000", 0.05)
                                                border.width: 1
                                                border.color: wallpapers.settings.cardBorderColor

                                                Row {
                                                    id: weSubRow

                                                    anchors.centerIn: parent
                                                    spacing: 2

                                                    Repeater {
                                                        model: [
                                                            { id: "installed", label: qsTr("Installed"), count: window.allWeItems.length },
                                                            { id: "workshop", label: qsTr("Workshop"), count: -1 },
                                                            { id: "hidden", label: qsTr("Hidden"), count: window.weHiddenItems.length }
                                                        ]

                                                        delegate: Rectangle {
                                                            id: weSubBtn

                                                            required property var modelData
                                                            readonly property bool on: wallpapers.weSubTab === modelData.id

                                                            height: 22
                                                            width: weSubBtnRow.implicitWidth + 16
                                                            radius: 6
                                                            color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.28)
                                                                : weSubHover.containsMouse ? wallpapers.settings.hoverColor : "transparent"

                                                            Row {
                                                                id: weSubBtnRow

                                                                anchors.centerIn: parent
                                                                spacing: 5

                                                                Text {
                                                                    anchors.verticalCenter: parent.verticalCenter
                                                                    text: weSubBtn.modelData.id === "workshop"
                                                                        ? wallpapers.theme.icons.globe
                                                                        : weSubBtn.modelData.id === "hidden"
                                                                            ? wallpapers.theme.icons.eyeOff
                                                                            : wallpapers.theme.icons.live
                                                                    color: weSubBtn.on ? wallpapers.settings.accentColor : wallpapers.settings.secondaryTextColor
                                                                    font.family: weSubBtn.modelData.id === "installed" ? wallpapers.theme.iconFillFontFamily : wallpapers.theme.iconFontFamily
                                                                    font.pixelSize: 11 + wallpapers.theme.iconSizeAdjust
                                                                }

                                                                Text {
                                                                    anchors.verticalCenter: parent.verticalCenter
                                                                    text: weSubBtn.modelData.label
                                                                    color: weSubBtn.on ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                                    font.family: wallpapers.settings.popupMicroFont.family
                                                                    font.pixelSize: 11
                                                                    font.weight: weSubBtn.on ? 700 : 600
                                                                    font.variableAxes: wallpapers.settings.popupMicroFont.variableAxes
                                                                }

                                                                Text {
                                                                    visible: weSubBtn.modelData.id === "hidden" ? weSubBtn.modelData.count > 0 : weSubBtn.modelData.count >= 0
                                                                    anchors.verticalCenter: parent.verticalCenter
                                                                    text: `${weSubBtn.modelData.count}`
                                                                    color: wallpapers.settings.tertiaryTextColor
                                                                    font: wallpapers.settings.popupMicroFont
                                                                }
                                                            }

                                                            MouseArea {
                                                                id: weSubHover

                                                                anchors.fill: parent
                                                                hoverEnabled: true
                                                                cursorShape: Qt.PointingHandCursor
                                                                onClicked: window.switchWeSubTab(weSubBtn.modelData.id)
                                                            }
                                                        }
                                                    }
                                                }
                                            }

                                            // Favorite Authors toggle pill right beside Installed | Workshop
                                            Rectangle {
                                                id: weFavAuthToggle

                                                readonly property int authCount: {
                                                    void wallpapers.favoriteAuthorRev
                                                    return wallpapers.favoriteAuthors.length
                                                }
                                                readonly property bool openState: (authCount > 0 && !window.favAuthorsCollapsed) || (authCount === 0 && window.favAuthorsHintOpen)

                                                Layout.preferredHeight: 28
                                                Layout.preferredWidth: weFavAuthBtnRow.implicitWidth + 14
                                                radius: 8
                                                color: openState
                                                    ? Qt.alpha(wallpapers.settings.favoriteColor, wallpapers.dark ? 0.16 : 0.14)
                                                    : weFavAuthBtnHover.containsMouse
                                                        ? wallpapers.settings.hoverColor
                                                        : wallpapers.settings.cardColor
                                                border.width: 1
                                                border.color: openState
                                                    ? Qt.alpha(wallpapers.settings.favoriteColor, 0.45)
                                                    : wallpapers.settings.cardBorderColor

                                                Row {
                                                    id: weFavAuthBtnRow

                                                    anchors.centerIn: parent
                                                    spacing: 5

                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: wallpapers.theme.icons.star
                                                        color: wallpapers.settings.favoriteColor
                                                        font.family: weFavAuthToggle.authCount > 0 ? wallpapers.theme.iconFillFontFamily : wallpapers.theme.iconFontFamily
                                                        font.pixelSize: 11 + wallpapers.theme.iconSizeAdjust
                                                    }

                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: qsTr("Authors")
                                                        color: weFavAuthToggle.openState ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                        font.family: wallpapers.settings.popupMicroFont.family
                                                        font.pixelSize: 11
                                                        font.weight: weFavAuthToggle.openState ? 700 : 600
                                                        font.variableAxes: wallpapers.settings.popupMicroFont.variableAxes
                                                    }

                                                    Text {
                                                        visible: weFavAuthToggle.authCount > 0
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: `${weFavAuthToggle.authCount}`
                                                        color: wallpapers.settings.favoriteColor
                                                        font: wallpapers.settings.popupMicroFont
                                                    }
                                                }

                                                MouseArea {
                                                    id: weFavAuthBtnHover

                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: {
                                                        if (wallpapers.favoriteAuthors.length > 0)
                                                            window.favAuthorsCollapsed = !window.favAuthorsCollapsed
                                                        else
                                                            window.favAuthorsHintOpen = !window.favAuthorsHintOpen
                                                    }
                                                }

                                                ToolTip.visible: weFavAuthBtnHover.containsMouse
                                                ToolTip.delay: 300
                                                ToolTip.text: qsTr("Favorite Wallpaper Engine authors")
                                            }

                                            Item { Layout.fillWidth: true }

                                            // Quick Playback Controls (Play/Pause, Mute/Unmute, Stop Live, Open Native WE)
                                            ToolIconButton {
                                                visible: wallpapers.weInstalled && wallpapers.weActive
                                                btnSize: 26
                                                active: wallpapers.wePaused
                                                glyph: wallpapers.wePaused ? wallpapers.theme.icons.play : wallpapers.theme.icons.pause
                                                tip: wallpapers.wePaused ? qsTr("Resume Wallpaper Engine") : qsTr("Pause Wallpaper Engine")
                                                onTapped: wallpapers.weSendControl(wallpapers.wePaused ? "play" : "pause")
                                            }

                                            ToolIconButton {
                                                visible: wallpapers.weInstalled && wallpapers.weActive
                                                btnSize: 26
                                                active: wallpapers.weMuted
                                                glyph: wallpapers.weMuted ? wallpapers.theme.icons.volumeMuted : wallpapers.theme.icons.volume2
                                                tip: wallpapers.weMuted ? qsTr("Unmute Wallpaper Engine") : qsTr("Mute Wallpaper Engine")
                                                onTapped: wallpapers.weSendControl(wallpapers.weMuted ? "unmute" : "mute")
                                            }

                                            ToolIconButton {
                                                visible: wallpapers.weInstalled && wallpapers.weActive
                                                btnSize: 26
                                                activeColor: wallpapers.theme.colors.critical
                                                glyph: wallpapers.theme.icons.stop
                                                tip: qsTr("Stop live wallpaper")
                                                onTapped: wallpapers.closeWeWallpaper(-1, true, false, "")
                                            }

                                            ToolIconButton {
                                                visible: wallpapers.weInstalled
                                                btnSize: 26
                                                glyph: wallpapers.theme.icons.externalLink
                                                tip: qsTr("Open native Wallpaper Engine")
                                                onTapped: wallpapers.weSendControl("openUI")
                                            }
                                        }

                                        // ── FAVORITE AUTHORS QUICK CHIP STRIP (accessible from both Installed & Workshop) ──
                                        Item {
                                            id: weFavAuthStrip

                                            readonly property int authCount: {
                                                void wallpapers.favoriteAuthorRev
                                                return wallpapers.favoriteAuthors.length
                                            }

                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 26
                                            visible: (authCount > 0 && !window.favAuthorsCollapsed) || (authCount === 0 && window.favAuthorsHintOpen)

                                            Text {
                                                visible: weFavAuthStrip.authCount === 0
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: qsTr("No favorite authors yet — click ★ next to any creator to pin them here.")
                                                color: wallpapers.settings.tertiaryTextColor
                                                font: wallpapers.settings.popupMicroFont
                                            }

                                            Flickable {
                                                visible: weFavAuthStrip.authCount > 0
                                                anchors.fill: parent
                                                contentWidth: weFavAuthChipRow.implicitWidth
                                                contentHeight: height
                                                clip: true
                                                boundsBehavior: Flickable.StopAtBounds

                                                Row {
                                                    id: weFavAuthChipRow

                                                    height: parent.height
                                                    spacing: 5

                                                    Repeater {
                                                        model: {
                                                            void wallpapers.favoriteAuthorRev
                                                            return wallpapers.favoriteAuthors
                                                        }

                                                        delegate: Rectangle {
                                                            id: favAuthChip

                                                            required property var modelData
                                                            readonly property bool activeAuth: window.activeTab === "we"
                                                                && wallpapers.weSubTab === "workshop"
                                                                && wallpapers.weWsAuthorId === modelData.steamId
                                                            readonly property bool chipHovered: favAuthChipMouse.containsMouse || favAuthRmMouse.containsMouse

                                                            anchors.verticalCenter: parent.verticalCenter
                                                            height: 24
                                                            width: favAuthChipInner.implicitWidth + 14
                                                            radius: 12
                                                            color: activeAuth
                                                                ? Qt.alpha(wallpapers.settings.accentColor, 0.26)
                                                                : chipHovered
                                                                    ? Qt.alpha(wallpapers.settings.favoriteColor, 0.16)
                                                                    : Qt.alpha(wallpapers.settings.favoriteColor, wallpapers.dark ? 0.09 : 0.08)
                                                            border.width: 1
                                                            border.color: activeAuth
                                                                ? Qt.alpha(wallpapers.settings.accentColor, 0.62)
                                                                : chipHovered
                                                                    ? Qt.alpha(wallpapers.settings.favoriteColor, 0.55)
                                                                    : Qt.alpha(wallpapers.settings.favoriteColor, 0.28)

                                                            Behavior on color {
                                                                ColorAnimation { duration: 110 }
                                                            }

                                                            Row {
                                                                id: favAuthChipInner

                                                                anchors.centerIn: parent
                                                                spacing: 5

                                                                Text {
                                                                    anchors.verticalCenter: parent.verticalCenter
                                                                    text: wallpapers.theme.icons.star
                                                                    color: favAuthChip.activeAuth ? wallpapers.settings.accentColor : wallpapers.settings.favoriteColor
                                                                    font.family: wallpapers.theme.iconFillFontFamily
                                                                    font.pixelSize: 10 + wallpapers.theme.iconSizeAdjust
                                                                }

                                                                Text {
                                                                    anchors.verticalCenter: parent.verticalCenter
                                                                    text: {
                                                                        const nm = favAuthChip.modelData.name || favAuthChip.modelData.steamId
                                                                        return favAuthChip.modelData.count > 0
                                                                            ? `${nm} · ${wallpapers.formatNumber(favAuthChip.modelData.count)}`
                                                                            : nm
                                                                    }
                                                                    color: wallpapers.settings.textColor
                                                                    font.family: wallpapers.settings.popupMicroFont.family
                                                                    font.pixelSize: 11
                                                                    font.weight: favAuthChip.activeAuth ? 700 : 600
                                                                    font.variableAxes: wallpapers.settings.popupMicroFont.variableAxes
                                                                }

                                                                Item {
                                                                    anchors.verticalCenter: parent.verticalCenter
                                                                    width: 13
                                                                    height: 13

                                                                    Text {
                                                                        anchors.centerIn: parent
                                                                        text: wallpapers.theme.icons.close
                                                                        color: favAuthRmMouse.containsMouse ? wallpapers.theme.colors.critical : wallpapers.settings.tertiaryTextColor
                                                                        opacity: favAuthChip.chipHovered ? 1.0 : 0.45
                                                                        font.family: wallpapers.theme.iconFontFamily
                                                                        font.pixelSize: 10 + wallpapers.theme.iconSizeAdjust
                                                                    }

                                                                    MouseArea {
                                                                        id: favAuthRmMouse

                                                                        anchors.fill: parent
                                                                        anchors.margins: -3
                                                                        hoverEnabled: true
                                                                        cursorShape: Qt.PointingHandCursor
                                                                        z: 2
                                                                        onClicked: wallpapers.removeFavoriteAuthor(favAuthChip.modelData.steamId)
                                                                    }
                                                                }
                                                            }

                                                            MouseArea {
                                                                id: favAuthChipMouse

                                                                anchors.fill: parent
                                                                anchors.rightMargin: 18
                                                                hoverEnabled: true
                                                                cursorShape: Qt.PointingHandCursor
                                                                onClicked: window.browseWeAuthor(favAuthChip.modelData.steamId, favAuthChip.modelData.name || "")
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }

                                        // ── HIDDEN SUB-TAB HEADER (Wallpaper Engine) ──
                                        RowLayout {
                                            Layout.fillWidth: true
                                            visible: wallpapers.weSubTab === "hidden"
                                            spacing: 8

                                            Text {
                                                text: qsTr("%1 hidden Wallpaper Engine wallpapers · Not deleted from disk").arg(window.filteredWeHiddenItems.length)
                                                color: wallpapers.settings.tertiaryTextColor
                                                font: wallpapers.settings.popupMicroFont
                                            }

                                            Item { Layout.fillWidth: true }

                                            ActionPill {
                                                visible: window.weHiddenItems.length > 0
                                                implicitHeight: 24
                                                label: qsTr("Restore all")
                                                onTapped: wallpapers.restoreHiddenScope("we")
                                            }
                                        }

                                        // ── INSTALLED SUB-TAB FILTERS ──
                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            visible: wallpapers.weSubTab === "installed"
                                            spacing: 6

                                            RowLayout {
                                                Layout.fillWidth: true
                                                spacing: 5

                                                // Individual ON/OFF Installed Type toggles (like Wallhaven categories)
                                                Rectangle {
                                                    Layout.preferredHeight: 24
                                                    Layout.preferredWidth: weInstTypeRow.implicitWidth + 4
                                                    radius: 6
                                                    color: wallpapers.dark ? Qt.alpha("#000000", 0.26) : Qt.alpha("#000000", 0.05)
                                                    border.width: 1
                                                    border.color: wallpapers.settings.cardBorderColor

                                                    Row {
                                                        id: weInstTypeRow

                                                        anchors.centerIn: parent
                                                        spacing: 1

                                                        Repeater {
                                                            model: [
                                                                { idx: 0, label: qsTr("Scene") },
                                                                { idx: 1, label: qsTr("Video") },
                                                                { idx: 2, label: qsTr("Web") },
                                                                { idx: 3, label: qsTr("App") }
                                                            ]

                                                            delegate: Rectangle {
                                                                id: weTabPill

                                                                required property var modelData
                                                                readonly property bool on: window.weInstalledTypeBit(modelData.idx)

                                                                height: 20
                                                                width: weTabTxt.implicitWidth + 10
                                                                radius: 4
                                                                color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.26)
                                                                    : weTabHover.containsMouse ? wallpapers.settings.hoverColor : "transparent"

                                                                Text {
                                                                    id: weTabTxt

                                                                    anchors.centerIn: parent
                                                                    text: weTabPill.modelData.label
                                                                    color: weTabPill.on ? wallpapers.settings.textColor : wallpapers.settings.tertiaryTextColor
                                                                    font.family: wallpapers.settings.popupMicroFont.family
                                                                    font.pixelSize: 11
                                                                    font.weight: weTabPill.on ? 700 : 600
                                                                    font.variableAxes: wallpapers.settings.popupMicroFont.variableAxes
                                                                }

                                                                MouseArea {
                                                                    id: weTabHover

                                                                    anchors.fill: parent
                                                                    hoverEnabled: true
                                                                    cursorShape: Qt.PointingHandCursor
                                                                    onClicked: window.toggleWeInstalledType(weTabPill.modelData.idx)
                                                                }
                                                            }
                                                        }
                                                    }
                                                }

                                                // Opt-in Wallpaper Engine built-in toggle
                                                Rectangle {
                                                    visible: wallpapers.weDefaultCount > 0
                                                    Layout.preferredHeight: 24
                                                    Layout.preferredWidth: weDefTxt.implicitWidth + 14
                                                    radius: 6
                                                    color: wallpapers.includeWeDefaults ? Qt.alpha(wallpapers.settings.accentColor, 0.24)
                                                        : weDefHover.containsMouse ? wallpapers.settings.hoverColor : wallpapers.settings.cardColor
                                                    border.width: 1
                                                    border.color: wallpapers.includeWeDefaults ? Qt.alpha(wallpapers.settings.accentColor, 0.45) : wallpapers.settings.cardBorderColor

                                                    Text {
                                                        id: weDefTxt

                                                        anchors.centerIn: parent
                                                        text: wallpapers.includeWeDefaults
                                                            ? qsTr("Built-in on")
                                                            : qsTr("+ %1 built-in").arg(wallpapers.weDefaultCount)
                                                        color: wallpapers.includeWeDefaults ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                        font: wallpapers.settings.popupMicroFont
                                                    }

                                                    MouseArea {
                                                        id: weDefHover

                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: wallpapers.setIncludeWeDefaults(!wallpapers.includeWeDefaults)
                                                    }
                                                }

                                                Item { Layout.fillWidth: true }

                                                ToolIconButton {
                                                    btnSize: 24
                                                    visible: window.filteredWeItems.length > 1
                                                    glyph: wallpapers.theme.icons.shuffle
                                                    tip: qsTr("Apply random Wallpaper Engine item")
                                                    onTapped: window.applyRandomFromActive()
                                                }

                                                Text {
                                                    text: wallpapers.weScanning ? qsTr("Scanning…") : qsTr("%1 live").arg(window.filteredWeItems.length)
                                                    color: wallpapers.settings.tertiaryTextColor
                                                    font: wallpapers.settings.popupMicroFont
                                                }
                                            }
                                        }

                                        // ── STEAM WORKSHOP (DISCOVER) SUB-TAB SORT & FILTERS ──
                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            visible: wallpapers.weSubTab === "workshop"
                                            spacing: 6

                                            // Active "Browse all by <author> (N)" banner
                                            Rectangle {
                                                visible: wallpapers.weWsAuthorId !== ""
                                                Layout.fillWidth: true
                                                Layout.preferredHeight: 30
                                                radius: 8
                                                color: Qt.alpha(wallpapers.settings.accentColor, wallpapers.dark ? 0.16 : 0.12)
                                                border.width: 1
                                                border.color: Qt.alpha(wallpapers.settings.accentColor, 0.42)

                                                RowLayout {
                                                    anchors.fill: parent
                                                    anchors.leftMargin: 10
                                                    anchors.rightMargin: 6
                                                    spacing: 7

                                                    Text {
                                                        text: wallpapers.theme.icons.profile
                                                        color: wallpapers.settings.accentColor
                                                        font.family: wallpapers.theme.iconFontFamily
                                                        font.pixelSize: 14 + wallpapers.theme.iconSizeAdjust
                                                    }

                                                    Text {
                                                        Layout.fillWidth: true
                                                        elide: Text.ElideRight
                                                        text: wallpapers.weWsLoading
                                                            ? qsTr("Loading wallpapers by %1…").arg(wallpapers.weWsAuthorName || wallpapers.weWsAuthorId)
                                                            : qsTr("Browse all by %1 (%2)").arg(wallpapers.weWsAuthorName || wallpapers.weWsAuthorId).arg(wallpapers.formatNumber(wallpapers.weWsTotal))
                                                        color: wallpapers.settings.textColor
                                                        font.family: wallpapers.settings.popupSmallFont.family
                                                        font.pixelSize: 12
                                                        font.weight: 700
                                                        font.variableAxes: wallpapers.settings.popupSmallFont.variableAxes
                                                    }

                                                    // Favorite / Unfavorite Author button inside active Author Banner
                                                    Rectangle {
                                                        id: bannerFavAuthBtn

                                                        readonly property bool isFav: wallpapers.weWsAuthorId !== "" && wallpapers.isFavoriteAuthor(wallpapers.weWsAuthorId)

                                                        Layout.preferredHeight: 22
                                                        Layout.preferredWidth: bannerFavRow.implicitWidth + 14
                                                        radius: 6
                                                        color: isFav
                                                            ? Qt.alpha(wallpapers.settings.favoriteColor, 0.24)
                                                            : bannerFavMouse.containsMouse
                                                                ? wallpapers.settings.hoverColor
                                                                : Qt.alpha("#000000", wallpapers.dark ? 0.22 : 0.05)
                                                        border.width: 1
                                                        border.color: isFav
                                                            ? Qt.alpha(wallpapers.settings.favoriteColor, 0.60)
                                                            : wallpapers.settings.cardBorderColor

                                                        Row {
                                                            id: bannerFavRow

                                                            anchors.centerIn: parent
                                                            spacing: 4

                                                            Text {
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                text: wallpapers.theme.icons.star
                                                                color: (bannerFavAuthBtn.isFav || bannerFavMouse.containsMouse)
                                                                    ? wallpapers.settings.favoriteColor
                                                                    : wallpapers.settings.secondaryTextColor
                                                                font.family: bannerFavAuthBtn.isFav ? wallpapers.theme.iconFillFontFamily : wallpapers.theme.iconFontFamily
                                                                font.pixelSize: 11 + wallpapers.theme.iconSizeAdjust
                                                            }

                                                            Text {
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                text: bannerFavAuthBtn.isFav ? qsTr("Favorited") : qsTr("Favorite")
                                                                color: bannerFavAuthBtn.isFav ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                                font.family: wallpapers.settings.popupMicroFont.family
                                                                font.pixelSize: 11
                                                                font.weight: bannerFavAuthBtn.isFav ? 700 : 600
                                                                font.variableAxes: wallpapers.settings.popupMicroFont.variableAxes
                                                            }
                                                        }

                                                        MouseArea {
                                                            id: bannerFavMouse

                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: wallpapers.toggleFavoriteAuthor(
                                                                wallpapers.weWsAuthorId,
                                                                wallpapers.weWsAuthorName,
                                                                wallpapers.weWsTotal > 0 ? wallpapers.weWsTotal : -1
                                                            )
                                                        }

                                                        ToolTip.visible: bannerFavMouse.containsMouse
                                                        ToolTip.delay: 300
                                                        ToolTip.text: bannerFavAuthBtn.isFav
                                                            ? qsTr("Remove from Favorite Authors")
                                                            : qsTr("Pin author to Favorite Authors")
                                                    }

                                                    ToolIconButton {
                                                        btnSize: 24
                                                        glyph: wallpapers.theme.icons.globe
                                                        tip: qsTr("Open author's Steam Workshop profile")
                                                        onTapped: Qt.openUrlExternally(`https://steamcommunity.com/profiles/${wallpapers.weWsAuthorId}/myworkshopfiles/?appid=431960`)
                                                    }

                                                    ActionPill {
                                                        implicitHeight: 22
                                                        subtle: true
                                                        glyph: wallpapers.theme.icons.close
                                                        label: qsTr("Close")
                                                        onTapped: window.clearWeAuthor()
                                                    }
                                                }
                                            }

                                            // Row 1: Steam Workshop Sort Tabs (includes Most Sub inside Author Profile!)
                                            RowLayout {
                                                Layout.fillWidth: true
                                                spacing: 3

                                                Repeater {
                                                    model: wallpapers.weWsAuthorId !== ""
                                                        ? [
                                                            { id: "popular", label: qsTr("Popular") },
                                                            { id: "subscribed", label: qsTr("Most Sub") },
                                                            { id: "recent", label: qsTr("Recent") },
                                                            { id: "updated", label: qsTr("Updated") },
                                                            { id: "title", label: qsTr("A–Z") }
                                                        ]
                                                        : [
                                                            { id: "trend", label: qsTr("Trending") },
                                                            { id: "popular", label: qsTr("Popular") },
                                                            { id: "subscribed", label: qsTr("Most Sub") },
                                                            { id: "recent", label: qsTr("Recent") },
                                                            { id: "updated", label: qsTr("Updated") },
                                                            { id: "votes", label: qsTr("Votes") }
                                                        ]

                                                    delegate: Rectangle {
                                                        id: wsSortBtn

                                                        required property var modelData
                                                        readonly property bool on: wallpapers.weWsSort === modelData.id

                                                        Layout.fillWidth: true
                                                        Layout.preferredHeight: 24
                                                        radius: 6
                                                        color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.24)
                                                            : wsSortHover.containsMouse ? wallpapers.settings.hoverColor : "transparent"
                                                        border.width: on ? 1 : 0
                                                        border.color: Qt.alpha(wallpapers.settings.accentColor, 0.45)

                                                        Text {
                                                            anchors.centerIn: parent
                                                            text: wsSortBtn.modelData.label
                                                            color: wsSortBtn.on ? wallpapers.settings.textColor
                                                                : wsSortHover.containsMouse ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                            font.family: wallpapers.settings.popupMicroFont.family
                                                            font.pixelSize: 11
                                                            font.weight: wsSortBtn.on ? 700 : 600
                                                            font.variableAxes: wallpapers.settings.popupMicroFont.variableAxes
                                                        }

                                                        MouseArea {
                                                            id: wsSortHover

                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: {
                                                                window.openDropdown = ""
                                                                wallpapers.weWsSort = wsSortBtn.modelData.id
                                                                window.selectedId = ""
                                                                wallpapers.fetchWeWorkshop(1, false)
                                                            }
                                                        }
                                                    }
                                                }

                                                // Trending timeframe chip (when on Trending)
                                                Rectangle {
                                                    visible: wallpapers.weWsAuthorId === "" && wallpapers.weWsSort === "trend"
                                                    Layout.preferredHeight: 24
                                                    Layout.preferredWidth: wsDaysTxt.implicitWidth + 14
                                                    radius: 6
                                                    color: window.openDropdown === "we_days" ? Qt.alpha(wallpapers.settings.accentColor, 0.24) : wallpapers.settings.cardColor
                                                    border.width: 1
                                                    border.color: window.openDropdown === "we_days" ? Qt.alpha(wallpapers.settings.accentColor, 0.5) : wallpapers.settings.cardBorderColor

                                                    Text {
                                                        id: wsDaysTxt

                                                        anchors.centerIn: parent
                                                        text: wallpapers.weWsTrendDays === 1 ? "1d"
                                                            : wallpapers.weWsTrendDays === 7 ? "7d"
                                                            : wallpapers.weWsTrendDays === 30 ? "1m"
                                                            : wallpapers.weWsTrendDays === 90 ? "3m" : "1y"
                                                        color: wallpapers.settings.textColor
                                                        font: wallpapers.settings.popupMicroFont
                                                    }

                                                    MouseArea {
                                                        anchors.fill: parent
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: window.openDropdown = (window.openDropdown === "we_days" ? "" : "we_days")
                                                    }
                                                }
                                            }

                                            // Row 2: Workshop Filter Dropdowns (Type, Res, Genre, Rating) + Quick Toggles
                                            Flow {
                                                Layout.fillWidth: true
                                                spacing: 5

                                                // Type multi-toggle dropdown trigger
                                                Rectangle {
                                                    height: 24
                                                    width: wsTypeRow.implicitWidth + 14
                                                    radius: 6
                                                    color: (window.openDropdown === "we_type" || wallpapers.weWsTypeMask !== "1111")
                                                        ? Qt.alpha(wallpapers.settings.accentColor, 0.22) : wallpapers.settings.cardColor
                                                    border.width: 1
                                                    border.color: (window.openDropdown === "we_type" || wallpapers.weWsTypeMask !== "1111")
                                                        ? Qt.alpha(wallpapers.settings.accentColor, 0.5) : wallpapers.settings.cardBorderColor

                                                    Row {
                                                        id: wsTypeRow
                                                        anchors.centerIn: parent
                                                        spacing: 4
                                                        Text {
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: wallpapers.weWsTypeSummary()
                                                            color: wallpapers.settings.textColor
                                                            font: wallpapers.settings.popupMicroFont
                                                        }
                                                        Text {
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: wallpapers.theme.icons.chevronDown
                                                            color: wallpapers.settings.tertiaryTextColor
                                                            font.family: wallpapers.theme.iconFontFamily
                                                            font.pixelSize: 10 + wallpapers.theme.iconSizeAdjust
                                                        }
                                                    }

                                                    MouseArea {
                                                        anchors.fill: parent
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: window.openDropdown = (window.openDropdown === "we_type" ? "" : "we_type")
                                                    }
                                                }

                                                // Resolution dropdown trigger
                                                Rectangle {
                                                    height: 24
                                                    width: wsResRow.implicitWidth + 14
                                                    radius: 6
                                                    color: (window.openDropdown === "we_res" || wallpapers.weWsResolution !== "")
                                                        ? Qt.alpha(wallpapers.settings.accentColor, 0.22) : wallpapers.settings.cardColor
                                                    border.width: 1
                                                    border.color: (window.openDropdown === "we_res" || wallpapers.weWsResolution !== "")
                                                        ? Qt.alpha(wallpapers.settings.accentColor, 0.5) : wallpapers.settings.cardBorderColor

                                                    Row {
                                                        id: wsResRow
                                                        anchors.centerIn: parent
                                                        spacing: 4
                                                        Text {
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: {
                                                                const r = wallpapers.weWsResolution
                                                                if (r === "") return qsTr("Resolution")
                                                                if (r === "1920 x 1080") return "1080p"
                                                                if (r === "2560 x 1440") return "1440p"
                                                                if (r === "3840 x 2160") return "4K"
                                                                if (r === "Dynamic resolution") return "Dynamic"
                                                                if (r.includes("3440")) return "Ultrawide"
                                                                if (r.includes("Portrait")) return "Portrait"
                                                                return r
                                                            }
                                                            color: wallpapers.settings.textColor
                                                            font: wallpapers.settings.popupMicroFont
                                                        }
                                                        Text {
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: wallpapers.theme.icons.chevronDown
                                                            color: wallpapers.settings.tertiaryTextColor
                                                            font.family: wallpapers.theme.iconFontFamily
                                                            font.pixelSize: 10 + wallpapers.theme.iconSizeAdjust
                                                        }
                                                    }

                                                    MouseArea {
                                                        anchors.fill: parent
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: window.openDropdown = (window.openDropdown === "we_res" ? "" : "we_res")
                                                    }
                                                }

                                                // Genre / Tags multi-toggle dropdown trigger (All ON by default; click to hide unwanted tags)
                                                Rectangle {
                                                    readonly property bool hasTags: (wallpapers.weWsGenresOff || []).length > 0

                                                    height: 24
                                                    width: wsGenRow.implicitWidth + 14
                                                    radius: 6
                                                    color: (window.openDropdown === "we_genre" || hasTags)
                                                        ? Qt.alpha(wallpapers.settings.accentColor, 0.22) : wallpapers.settings.cardColor
                                                    border.width: 1
                                                    border.color: (window.openDropdown === "we_genre" || hasTags)
                                                        ? Qt.alpha(wallpapers.settings.accentColor, 0.5) : wallpapers.settings.cardBorderColor

                                                    Row {
                                                        id: wsGenRow
                                                        anchors.centerIn: parent
                                                        spacing: 4
                                                        Text {
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: wallpapers.weWsGenreSummary()
                                                            color: wallpapers.settings.textColor
                                                            font: wallpapers.settings.popupMicroFont
                                                        }
                                                        Text {
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: wallpapers.theme.icons.chevronDown
                                                            color: wallpapers.settings.tertiaryTextColor
                                                            font.family: wallpapers.theme.iconFontFamily
                                                            font.pixelSize: 10 + wallpapers.theme.iconSizeAdjust
                                                        }
                                                    }

                                                    MouseArea {
                                                        anchors.fill: parent
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: window.openDropdown = (window.openDropdown === "we_genre" ? "" : "we_genre")
                                                    }
                                                }

                                                // Individual Age Rating toggles (SFW / Q / 18+ — turn on & off individually like Wallhaven Purity!)
                                                Rectangle {
                                                    height: 24
                                                    width: wsAgeRow.implicitWidth + 4
                                                    radius: 6
                                                    color: wallpapers.dark ? Qt.alpha("#000000", 0.26) : Qt.alpha("#000000", 0.05)
                                                    border.width: 1
                                                    border.color: wallpapers.settings.cardBorderColor

                                                    Row {
                                                        id: wsAgeRow

                                                        anchors.centerIn: parent
                                                        spacing: 1

                                                        Repeater {
                                                            model: [
                                                                { idx: 0, label: qsTr("SFW"), tip: qsTr("Everyone (SFW) — click to toggle"), tone: "#6CCB5F" },
                                                                { idx: 1, label: qsTr("Q"), tip: qsTr("Questionable — click to toggle"), tone: "#FFD166" },
                                                                { idx: 2, label: qsTr("18+"), tip: qsTr("Mature (18+) — click to toggle"), tone: "#FF6464" }
                                                            ]

                                                            delegate: Rectangle {
                                                                id: wsAgePill

                                                                required property var modelData
                                                                readonly property bool on: wallpapers.weWsAgeBit(modelData.idx)

                                                                height: 20
                                                                width: wsAgeTxt.implicitWidth + 10
                                                                radius: 4
                                                                color: on ? Qt.alpha(modelData.tone, 0.28)
                                                                    : wsAgeH.containsMouse ? wallpapers.settings.hoverColor : "transparent"
                                                                border.width: on ? 1 : 0
                                                                border.color: Qt.alpha(modelData.tone, 0.62)

                                                                Text {
                                                                    id: wsAgeTxt

                                                                    anchors.centerIn: parent
                                                                    text: wsAgePill.modelData.label
                                                                    color: wsAgePill.on ? wallpapers.settings.textColor : wallpapers.settings.tertiaryTextColor
                                                                    font.family: wallpapers.settings.popupMicroFont.family
                                                                    font.pixelSize: 11
                                                                    font.weight: wsAgePill.on ? 700 : 600
                                                                    font.variableAxes: wallpapers.settings.popupMicroFont.variableAxes
                                                                }

                                                                MouseArea {
                                                                    id: wsAgeH

                                                                    anchors.fill: parent
                                                                    hoverEnabled: true
                                                                    cursorShape: Qt.PointingHandCursor
                                                                    onClicked: {
                                                                        window.openDropdown = ""
                                                                        window.selectedId = ""
                                                                        wallpapers.toggleWeWsAge(wsAgePill.modelData.idx)
                                                                    }
                                                                }

                                                                ToolTip.visible: wsAgeH.containsMouse
                                                                ToolTip.delay: 320
                                                                ToolTip.text: wsAgePill.modelData.tip
                                                            }
                                                        }
                                                    }
                                                }

                                                // Quick toggle: Approved
                                                Rectangle {
                                                    height: 24
                                                    width: wsAppTxt.implicitWidth + 12
                                                    radius: 6
                                                    color: wallpapers.weWsApprovedOnly ? Qt.alpha("#6CCB5F", 0.22) : wallpapers.settings.cardColor
                                                    border.width: 1
                                                    border.color: wallpapers.weWsApprovedOnly ? Qt.alpha("#6CCB5F", 0.55) : wallpapers.settings.cardBorderColor

                                                    Text {
                                                        id: wsAppTxt
                                                        anchors.centerIn: parent
                                                        text: qsTr("Approved")
                                                        color: wallpapers.weWsApprovedOnly ? "#86EFAC" : wallpapers.settings.secondaryTextColor
                                                        font: wallpapers.settings.popupMicroFont
                                                    }

                                                    MouseArea {
                                                        anchors.fill: parent
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: {
                                                            wallpapers.weWsApprovedOnly = !wallpapers.weWsApprovedOnly
                                                            window.selectedId = ""
                                                            wallpapers.fetchWeWorkshop(1, false)
                                                        }
                                                    }
                                                }

                                                // Quick toggle: Audio responsive
                                                Rectangle {
                                                    height: 24
                                                    width: wsAudTxt.implicitWidth + 12
                                                    radius: 6
                                                    color: wallpapers.weWsAudioOnly ? Qt.alpha(wallpapers.settings.accentColor, 0.24) : wallpapers.settings.cardColor
                                                    border.width: 1
                                                    border.color: wallpapers.weWsAudioOnly ? Qt.alpha(wallpapers.settings.accentColor, 0.55) : wallpapers.settings.cardBorderColor

                                                    Text {
                                                        id: wsAudTxt
                                                        anchors.centerIn: parent
                                                        text: qsTr("Audio")
                                                        color: wallpapers.weWsAudioOnly ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                        font: wallpapers.settings.popupMicroFont
                                                    }

                                                    MouseArea {
                                                        anchors.fill: parent
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: {
                                                            wallpapers.weWsAudioOnly = !wallpapers.weWsAudioOnly
                                                            window.selectedId = ""
                                                            wallpapers.fetchWeWorkshop(1, false)
                                                        }
                                                    }
                                                }

                                                // Quick toggle: Customizable
                                                Rectangle {
                                                    height: 24
                                                    width: wsCustTxt.implicitWidth + 12
                                                    radius: 6
                                                    color: wallpapers.weWsCustomizableOnly ? Qt.alpha(wallpapers.settings.accentColor, 0.24) : wallpapers.settings.cardColor
                                                    border.width: 1
                                                    border.color: wallpapers.weWsCustomizableOnly ? Qt.alpha(wallpapers.settings.accentColor, 0.55) : wallpapers.settings.cardBorderColor

                                                    Text {
                                                        id: wsCustTxt
                                                        anchors.centerIn: parent
                                                        text: qsTr("Custom")
                                                        color: wallpapers.weWsCustomizableOnly ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                        font: wallpapers.settings.popupMicroFont
                                                    }

                                                    MouseArea {
                                                        anchors.fill: parent
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: {
                                                            wallpapers.weWsCustomizableOnly = !wallpapers.weWsCustomizableOnly
                                                            window.selectedId = ""
                                                            wallpapers.fetchWeWorkshop(1, false)
                                                        }
                                                    }
                                                }

                                                // Total results counter
                                                Text {
                                                    height: 24
                                                    verticalAlignment: Text.AlignVCenter
                                                    leftPadding: 4
                                                    text: wallpapers.weWsLoading ? qsTr("Loading…")
                                                        : wallpapers.weWsTotal > 0 ? qsTr("%1 items").arg(wallpapers.formatNumber(wallpapers.weWsTotal)) : ""
                                                    color: wallpapers.settings.tertiaryTextColor
                                                    font: wallpapers.settings.popupMicroFont
                                                }
                                            }

                                            // Active hidden genre tag chips (1-click to turn back ON)
                                            Flow {
                                                Layout.fillWidth: true
                                                visible: (wallpapers.weWsGenresOff || []).length > 0
                                                spacing: 4

                                                Repeater {
                                                    model: wallpapers.weWsGenresOff || []

                                                    delegate: Rectangle {
                                                        id: actTagOff

                                                        required property var modelData

                                                        height: 20
                                                        width: actTagOffRow.implicitWidth + 10
                                                        radius: 10
                                                        color: Qt.alpha("#FF6464", 0.20)
                                                        border.width: 1
                                                        border.color: Qt.alpha("#FF6464", 0.55)

                                                        Row {
                                                            id: actTagOffRow
                                                            anchors.centerIn: parent
                                                            spacing: 4
                                                            Text {
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                text: "−" + String(actTagOff.modelData)
                                                                color: "#FCA5A5"
                                                                font: wallpapers.settings.popupMicroFont
                                                            }
                                                            Text {
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                text: wallpapers.theme.icons.close
                                                                color: "#FCA5A5"
                                                                font.family: wallpapers.theme.iconFontFamily
                                                                font.pixelSize: 9 + wallpapers.theme.iconSizeAdjust
                                                            }
                                                        }

                                                        MouseArea {
                                                            anchors.fill: parent
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: {
                                                                window.selectedId = ""
                                                                wallpapers.toggleWeWsGenre(String(actTagOff.modelData))
                                                            }
                                                        }
                                                    }
                                                }
                                            }

                                            // Inline Workshop Filter Dropdown Popover
                                            Rectangle {
                                                Layout.fillWidth: true
                                                visible: window.openDropdown === "we_type"
                                                    || window.openDropdown === "we_res"
                                                    || window.openDropdown === "we_genre"
                                                    || window.openDropdown === "we_days"
                                                implicitHeight: wsDropCol.implicitHeight + 16
                                                radius: 8
                                                color: wallpapers.dark ? Qt.alpha("#0B0D14", 0.90) : Qt.alpha("#FFFFFF", 0.94)
                                                border.width: 1
                                                border.color: wallpapers.settings.cardBorderColor

                                                ColumnLayout {
                                                    id: wsDropCol

                                                    anchors.left: parent.left
                                                    anchors.right: parent.right
                                                    anchors.top: parent.top
                                                    anchors.margins: 8
                                                    spacing: 6

                                                    // Trending range options
                                                    Flow {
                                                        Layout.fillWidth: true
                                                        visible: window.openDropdown === "we_days"
                                                        spacing: 5

                                                        Repeater {
                                                            model: [
                                                                { val: 1, label: qsTr("Today (1d)") },
                                                                { val: 7, label: qsTr("This Week (7d)") },
                                                                { val: 30, label: qsTr("This Month (30d)") },
                                                                { val: 90, label: qsTr("3 Months") },
                                                                { val: 365, label: qsTr("1 Year") }
                                                            ]

                                                            delegate: Rectangle {
                                                                id: wsDayOpt

                                                                required property var modelData
                                                                readonly property bool on: wallpapers.weWsTrendDays === modelData.val

                                                                height: 24
                                                                width: wsDayOptTxt.implicitWidth + 14
                                                                radius: 6
                                                                color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.24)
                                                                    : wsDayOptH.containsMouse ? wallpapers.settings.hoverColor : wallpapers.settings.cardColor
                                                                border.width: 1
                                                                border.color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.5) : wallpapers.settings.cardBorderColor

                                                                Text {
                                                                    id: wsDayOptTxt
                                                                    anchors.centerIn: parent
                                                                    text: wsDayOpt.modelData.label
                                                                    color: wsDayOpt.on ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                                    font: wallpapers.settings.popupMicroFont
                                                                }

                                                                MouseArea {
                                                                    id: wsDayOptH
                                                                    anchors.fill: parent
                                                                    hoverEnabled: true
                                                                    cursorShape: Qt.PointingHandCursor
                                                                    onClicked: {
                                                                        wallpapers.weWsTrendDays = wsDayOpt.modelData.val
                                                                        window.openDropdown = ""
                                                                        window.selectedId = ""
                                                                        wallpapers.fetchWeWorkshop(1, false)
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }

                                                    // Type individual ON/OFF toggles
                                                    Flow {
                                                        Layout.fillWidth: true
                                                        visible: window.openDropdown === "we_type"
                                                        spacing: 5

                                                        Rectangle {
                                                            height: 24
                                                            width: wsTypAllTxt.implicitWidth + 14
                                                            radius: 6
                                                            color: wallpapers.weWsTypeMask === "1111" ? Qt.alpha(wallpapers.settings.accentColor, 0.24)
                                                                : wsTypAllH.containsMouse ? wallpapers.settings.hoverColor : wallpapers.settings.cardColor
                                                            border.width: 1
                                                            border.color: wallpapers.weWsTypeMask === "1111" ? Qt.alpha(wallpapers.settings.accentColor, 0.5) : wallpapers.settings.cardBorderColor

                                                            Text {
                                                                id: wsTypAllTxt
                                                                anchors.centerIn: parent
                                                                text: qsTr("All On")
                                                                color: wallpapers.weWsTypeMask === "1111" ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                                font: wallpapers.settings.popupMicroFont
                                                            }

                                                            MouseArea {
                                                                id: wsTypAllH
                                                                anchors.fill: parent
                                                                hoverEnabled: true
                                                                cursorShape: Qt.PointingHandCursor
                                                                onClicked: {
                                                                    window.selectedId = ""
                                                                    wallpapers.resetWeWsTypes()
                                                                }
                                                            }
                                                        }

                                                        Repeater {
                                                            model: [
                                                                { idx: 0, label: qsTr("Scene") },
                                                                { idx: 1, label: qsTr("Video") },
                                                                { idx: 2, label: qsTr("Web") },
                                                                { idx: 3, label: qsTr("Application") }
                                                            ]

                                                            delegate: Rectangle {
                                                                id: wsTypOpt

                                                                required property var modelData
                                                                readonly property bool on: wallpapers.weWsTypeBit(modelData.idx)

                                                                height: 24
                                                                width: wsTypTxt.implicitWidth + 14
                                                                radius: 6
                                                                color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.24)
                                                                    : wsTypH.containsMouse ? wallpapers.settings.hoverColor : wallpapers.settings.cardColor
                                                                border.width: 1
                                                                border.color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.55) : wallpapers.settings.cardBorderColor

                                                                Text {
                                                                    id: wsTypTxt
                                                                    anchors.centerIn: parent
                                                                    text: (wsTypOpt.on ? "✓ " : "") + wsTypOpt.modelData.label
                                                                    color: wsTypOpt.on ? wallpapers.settings.textColor : wallpapers.settings.tertiaryTextColor
                                                                    font: wallpapers.settings.popupMicroFont
                                                                }

                                                                MouseArea {
                                                                    id: wsTypH
                                                                    anchors.fill: parent
                                                                    hoverEnabled: true
                                                                    cursorShape: Qt.PointingHandCursor
                                                                    onClicked: {
                                                                        window.selectedId = ""
                                                                        wallpapers.toggleWeWsType(wsTypOpt.modelData.idx)
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }

                                                    // Resolution options
                                                    Flow {
                                                        Layout.fillWidth: true
                                                        visible: window.openDropdown === "we_res"
                                                        spacing: 5

                                                        Repeater {
                                                            model: [
                                                                { val: "", label: qsTr("Any") },
                                                                { val: "1920 x 1080", label: "1080p (1920×1080)" },
                                                                { val: "2560 x 1440", label: "1440p (2560×1440)" },
                                                                { val: "3840 x 2160", label: "4K (3840×2160)" },
                                                                { val: "3440 x 1440|2560 x 1080|3840 x 1080", label: qsTr("Ultrawide") },
                                                                { val: "Dynamic resolution", label: qsTr("Dynamic") },
                                                                { val: "Portrait 1080 x 1920|Portrait 1440 x 2560", label: qsTr("Portrait") }
                                                            ]

                                                            delegate: Rectangle {
                                                                id: wsResOpt

                                                                required property var modelData
                                                                readonly property bool on: wallpapers.weWsResolution === modelData.val

                                                                height: 24
                                                                width: wsResOptTxt.implicitWidth + 14
                                                                radius: 6
                                                                color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.24)
                                                                    : wsResOptH.containsMouse ? wallpapers.settings.hoverColor : wallpapers.settings.cardColor
                                                                border.width: 1
                                                                border.color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.5) : wallpapers.settings.cardBorderColor

                                                                Text {
                                                                    id: wsResOptTxt
                                                                    anchors.centerIn: parent
                                                                    text: wsResOpt.modelData.label
                                                                    color: wsResOpt.on ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                                    font: wallpapers.settings.popupMicroFont
                                                                }

                                                                MouseArea {
                                                                    id: wsResOptH
                                                                    anchors.fill: parent
                                                                    hoverEnabled: true
                                                                    cursorShape: Qt.PointingHandCursor
                                                                    onClicked: {
                                                                        wallpapers.weWsResolution = wsResOpt.modelData.val
                                                                        window.openDropdown = ""
                                                                        window.selectedId = ""
                                                                        wallpapers.fetchWeWorkshop(1, false)
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }

                                                    // Genre / Tag toggles: ALL ON by default — click any tag you don't want to hide it!
                                                    ColumnLayout {
                                                        Layout.fillWidth: true
                                                        visible: window.openDropdown === "we_genre"
                                                        spacing: 6

                                                        RowLayout {
                                                            Layout.fillWidth: true
                                                            spacing: 6

                                                            Text {
                                                                Layout.fillWidth: true
                                                                text: qsTr("All tags on · Click a tag to hide it")
                                                                color: wallpapers.settings.tertiaryTextColor
                                                                font: wallpapers.settings.popupMicroFont
                                                            }

                                                            Rectangle {
                                                                visible: (wallpapers.weWsGenresOff || []).length > 0
                                                                Layout.preferredHeight: 20
                                                                Layout.preferredWidth: wsGenClrTxt.implicitWidth + 12
                                                                radius: 5
                                                                color: wsGenClrH.containsMouse ? wallpapers.settings.hoverColor : wallpapers.settings.cardColor
                                                                border.width: 1
                                                                border.color: wallpapers.settings.cardBorderColor

                                                                Text {
                                                                    id: wsGenClrTxt
                                                                    anchors.centerIn: parent
                                                                    text: qsTr("All On")
                                                                    color: wallpapers.settings.textColor
                                                                    font: wallpapers.settings.popupMicroFont
                                                                }

                                                                MouseArea {
                                                                    id: wsGenClrH
                                                                    anchors.fill: parent
                                                                    hoverEnabled: true
                                                                    cursorShape: Qt.PointingHandCursor
                                                                    onClicked: {
                                                                        window.selectedId = ""
                                                                        wallpapers.clearWeWsGenres()
                                                                    }
                                                                }
                                                            }
                                                        }

                                                        Flow {
                                                            Layout.fillWidth: true
                                                            spacing: 5

                                                            Repeater {
                                                                model: [
                                                                    "Anime", "Abstract", "Cyberpunk", "Fantasy", "Game",
                                                                    "Landscape", "Nature", "Music", "Relaxing", "Sci-Fi",
                                                                    "Minimalist", "Space", "Pixel art", "Retro", "CGI",
                                                                    "Vehicle", "Technology", "Girls", "Guys", "Animal",
                                                                    "Cartoon", "Memes", "MMD", "Television"
                                                                ]

                                                                delegate: Rectangle {
                                                                    id: wsGenOpt

                                                                    required property var modelData
                                                                    readonly property string tagStr: String(modelData)
                                                                    readonly property bool on: wallpapers.weWsGenreOn(tagStr)

                                                                    height: 24
                                                                    width: wsGenOptTxt.implicitWidth + 14
                                                                    radius: 6
                                                                    color: on ? Qt.alpha(wallpapers.settings.accentColor, wsGenOptH.containsMouse ? 0.32 : 0.24)
                                                                        : wsGenOptH.containsMouse ? wallpapers.settings.hoverColor : "transparent"
                                                                    border.width: 1
                                                                    border.color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.55)
                                                                        : wallpapers.settings.cardBorderColor
                                                                    opacity: on ? 1.0 : 0.62

                                                                    Text {
                                                                        id: wsGenOptTxt
                                                                        anchors.centerIn: parent
                                                                        text: wsGenOpt.tagStr
                                                                        color: wsGenOpt.on ? wallpapers.settings.textColor : wallpapers.settings.tertiaryTextColor
                                                                        font.family: wallpapers.settings.popupMicroFont.family
                                                                        font.pixelSize: 11
                                                                        font.weight: wsGenOpt.on ? 650 : 500
                                                                        font.strikeout: !wsGenOpt.on
                                                                        font.variableAxes: wallpapers.settings.popupMicroFont.variableAxes
                                                                    }

                                                                    MouseArea {
                                                                        id: wsGenOptH
                                                                        anchors.fill: parent
                                                                        hoverEnabled: true
                                                                        cursorShape: Qt.PointingHandCursor
                                                                        onClicked: {
                                                                            window.selectedId = ""
                                                                            wallpapers.toggleWeWsGenre(wsGenOpt.tagStr)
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

                                    // ── UNIFIED FAVORITES TAB HEADER (Wallhaven + Local + Wallpaper Engine) ──
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        visible: window.activeTab === "favorites"
                                        spacing: 7

                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 5

                                            Repeater {
                                                model: [
                                                    { id: "all", label: qsTr("All") },
                                                    { id: "we", label: qsTr("Wallpaper Engine") },
                                                    { id: "wallhaven", label: qsTr("Wallhaven") },
                                                    { id: "static", label: qsTr("Gallery") }
                                                ]

                                                delegate: Rectangle {
                                                    id: favPill

                                                    required property var modelData
                                                    readonly property bool on: window.favSourceFilter === modelData.id

                                                    Layout.preferredHeight: 26
                                                    Layout.preferredWidth: favPillTxt.implicitWidth + 16
                                                    radius: 7
                                                    color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.24)
                                                        : favPillHover.containsMouse ? wallpapers.settings.hoverColor : wallpapers.settings.cardColor
                                                    border.width: 1
                                                    border.color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.5) : wallpapers.settings.cardBorderColor

                                                    Text {
                                                        id: favPillTxt

                                                        anchors.centerIn: parent
                                                        text: favPill.modelData.label
                                                        color: favPill.on ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                        font.family: wallpapers.settings.popupMicroFont.family
                                                        font.pixelSize: 11
                                                        font.weight: favPill.on ? 700 : 600
                                                        font.variableAxes: wallpapers.settings.popupMicroFont.variableAxes
                                                    }

                                                    MouseArea {
                                                        id: favPillHover

                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: {
                                                            window.favSourceFilter = favPill.modelData.id
                                                            window.selectedId = ""
                                                        }
                                                    }
                                                }
                                            }

                                            Item { Layout.fillWidth: true }

                                            ToolIconButton {
                                                btnSize: 24
                                                visible: window.filteredFavoriteItems.length > 0
                                                glyph: wallpapers.theme.icons.shuffle
                                                tip: qsTr("Apply random favorite")
                                                onTapped: window.applyRandomFromActive()
                                            }

                                            Text {
                                                text: qsTr("%1 saved").arg(window.filteredFavoriteItems.length)
                                                color: wallpapers.settings.tertiaryTextColor
                                                font: wallpapers.settings.popupMicroFont
                                            }
                                        }

                                        // Pinned Favorite Wallpaper Engine Authors inside Favorites tab
                                        Flickable {
                                            readonly property int authCount: {
                                                void wallpapers.favoriteAuthorRev
                                                return wallpapers.favoriteAuthors.length
                                            }

                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 26
                                            visible: authCount > 0 && (window.favSourceFilter === "all" || window.favSourceFilter === "we")
                                            contentWidth: favTabAuthRow.implicitWidth
                                            contentHeight: height
                                            clip: true
                                            boundsBehavior: Flickable.StopAtBounds

                                            Row {
                                                id: favTabAuthRow

                                                height: parent.height
                                                spacing: 5

                                                Text {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: qsTr("Authors:")
                                                    color: wallpapers.settings.tertiaryTextColor
                                                    font: wallpapers.settings.popupMicroFont
                                                }

                                                Repeater {
                                                    model: {
                                                        void wallpapers.favoriteAuthorRev
                                                        return wallpapers.favoriteAuthors
                                                    }

                                                    delegate: Rectangle {
                                                        id: favTabAuthChip

                                                        required property var modelData

                                                        anchors.verticalCenter: parent.verticalCenter
                                                        height: 24
                                                        width: favTabAuthInner.implicitWidth + 14
                                                        radius: 12
                                                        color: favTabAuthMouse.containsMouse
                                                            ? Qt.alpha(wallpapers.settings.favoriteColor, 0.20)
                                                            : Qt.alpha(wallpapers.settings.favoriteColor, wallpapers.dark ? 0.10 : 0.08)
                                                        border.width: 1
                                                        border.color: favTabAuthMouse.containsMouse
                                                            ? Qt.alpha(wallpapers.settings.favoriteColor, 0.58)
                                                            : Qt.alpha(wallpapers.settings.favoriteColor, 0.30)

                                                        Row {
                                                            id: favTabAuthInner

                                                            anchors.centerIn: parent
                                                            spacing: 5

                                                            Text {
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                text: wallpapers.theme.icons.star
                                                                color: wallpapers.settings.favoriteColor
                                                                font.family: wallpapers.theme.iconFillFontFamily
                                                                font.pixelSize: 10 + wallpapers.theme.iconSizeAdjust
                                                            }

                                                            Text {
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                text: {
                                                                    const nm = favTabAuthChip.modelData.name || favTabAuthChip.modelData.steamId
                                                                    return favTabAuthChip.modelData.count > 0
                                                                        ? `${nm} · ${wallpapers.formatNumber(favTabAuthChip.modelData.count)}`
                                                                        : nm
                                                                }
                                                                color: wallpapers.settings.textColor
                                                                font: wallpapers.settings.popupMicroFont
                                                            }
                                                        }

                                                        MouseArea {
                                                            id: favTabAuthMouse

                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: window.browseWeAuthor(favTabAuthChip.modelData.steamId, favTabAuthChip.modelData.name || "")
                                                        }
                                                    }
                                                }
                                            }
                                        }

                                        // Pinned Favorite Wallhaven Uploaders inside Favorites tab
                                        Flickable {
                                            readonly property int upCount: {
                                                void wallpapers.favoriteUploaderRev
                                                return wallpapers.favoriteUploaders.length
                                            }

                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 26
                                            visible: upCount > 0 && (window.favSourceFilter === "all" || window.favSourceFilter === "wallhaven")
                                            contentWidth: favTabUpRow.implicitWidth
                                            contentHeight: height
                                            clip: true
                                            boundsBehavior: Flickable.StopAtBounds

                                            Row {
                                                id: favTabUpRow

                                                height: parent.height
                                                spacing: 5

                                                Text {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: qsTr("Uploaders:")
                                                    color: wallpapers.settings.tertiaryTextColor
                                                    font: wallpapers.settings.popupMicroFont
                                                }

                                                Repeater {
                                                    model: {
                                                        void wallpapers.favoriteUploaderRev
                                                        return wallpapers.favoriteUploaders
                                                    }

                                                    delegate: Rectangle {
                                                        id: favTabUpChip

                                                        required property var modelData

                                                        anchors.verticalCenter: parent.verticalCenter
                                                        height: 24
                                                        width: favTabUpInner.implicitWidth + 14
                                                        radius: 12
                                                        color: favTabUpMouse.containsMouse
                                                            ? Qt.alpha(wallpapers.settings.favoriteColor, 0.20)
                                                            : Qt.alpha(wallpapers.settings.favoriteColor, wallpapers.dark ? 0.10 : 0.08)
                                                        border.width: 1
                                                        border.color: favTabUpMouse.containsMouse
                                                            ? Qt.alpha(wallpapers.settings.favoriteColor, 0.58)
                                                            : Qt.alpha(wallpapers.settings.favoriteColor, 0.30)

                                                        Row {
                                                            id: favTabUpInner

                                                            anchors.centerIn: parent
                                                            spacing: 5

                                                            Text {
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                text: wallpapers.theme.icons.star
                                                                color: wallpapers.settings.favoriteColor
                                                                font.family: wallpapers.theme.iconFillFontFamily
                                                                font.pixelSize: 10 + wallpapers.theme.iconSizeAdjust
                                                            }

                                                            Text {
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                text: {
                                                                    const nm = "@" + (favTabUpChip.modelData.username || favTabUpChip.modelData.key || "")
                                                                    return favTabUpChip.modelData.count > 0
                                                                        ? `${nm} · ${wallpapers.formatNumber(favTabUpChip.modelData.count)}`
                                                                        : nm
                                                                }
                                                                color: wallpapers.settings.textColor
                                                                font: wallpapers.settings.popupMicroFont
                                                            }
                                                        }

                                                        MouseArea {
                                                            id: favTabUpMouse

                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: window.browseWhUploader(favTabUpChip.modelData.username)
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }

                                    // ── INLINE MULTI-SELECT BULK ACTION BAR ──
                                    Rectangle {
                                        id: bulkActionBar

                                        visible: window.activeTab !== "styles" && (window.multiSelectMode || window.multiSelectedCount > 0)
                                        Layout.fillWidth: true
                                        implicitHeight: bulkRow.implicitHeight + 12
                                        radius: 10
                                        color: Qt.alpha(wallpapers.settings.accentColor, wallpapers.dark ? 0.14 : 0.10)
                                        border.width: 1
                                        border.color: Qt.alpha(wallpapers.settings.accentColor, 0.36)

                                        RowLayout {
                                            id: bulkRow

                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.verticalCenter: parent.verticalCenter
                                            anchors.leftMargin: 10
                                            anchors.rightMargin: 8
                                            spacing: 8

                                            Text {
                                                text: window.multiSelectedCount > 0
                                                    ? qsTr("%1 selected").arg(window.multiSelectedCount)
                                                    : qsTr("Click cards to select")
                                                color: wallpapers.settings.textColor
                                                font.family: wallpapers.settings.popupSmallFont.family
                                                font.pixelSize: 12
                                                font.weight: 700
                                                font.variableAxes: wallpapers.settings.popupSmallFont.variableAxes
                                            }

                                            ActionPill {
                                                implicitHeight: 24
                                                subtle: true
                                                label: window.multiSelectedCount > 0 && window.multiSelectedCount === window.activeItems.length
                                                    ? qsTr("Clear")
                                                    : qsTr("All (%1)").arg(window.activeItems.length)
                                                enabledBtn: window.activeItems.length > 0
                                                onTapped: {
                                                    if (window.multiSelectedCount > 0 && window.multiSelectedCount === window.activeItems.length)
                                                        window.clearMultiSelect()
                                                    else
                                                        window.selectAllVisible()
                                                }
                                            }

                                            Flow {
                                                Layout.fillWidth: true
                                                spacing: 5

                                                ActionPill {
                                                    visible: window.multiSelectedCount > 0 && !window.inHiddenView
                                                    implicitHeight: 26
                                                    glyph: wallpapers.theme.icons.star
                                                    label: (window.activeTab === "favorites" || window.multiSelectedSummary.allFav)
                                                        ? qsTr("Unfavorite")
                                                        : qsTr("Favorite")
                                                    onTapped: {
                                                        const addFav = !(window.activeTab === "favorites" || window.multiSelectedSummary.allFav)
                                                        wallpapers.batchFavoriteItems(window.multiSelectedItems, addFav)
                                                        if (!addFav && window.activeTab === "favorites")
                                                            window.clearMultiSelect()
                                                    }
                                                }

                                                ActionPill {
                                                    visible: !window.inHiddenView && window.multiSelectedSummary.whUnsaved.length > 0
                                                    implicitHeight: 26
                                                    primary: window.activeTab === "wallhaven"
                                                    glyph: wallpapers.theme.icons.download
                                                    label: qsTr("Save (%1)").arg(window.multiSelectedSummary.whUnsaved.length)
                                                    onTapped: {
                                                        wallpapers.batchSaveWallhaven(window.multiSelectedSummary.whUnsaved)
                                                        window.clearMultiSelect()
                                                    }
                                                }

                                                ActionPill {
                                                    visible: !window.inHiddenView && window.multiSelectedSummary.wsUnsubIds.length > 0
                                                    implicitHeight: 26
                                                    primary: window.activeTab === "we" && wallpapers.weSubTab === "workshop"
                                                    glyph: wallpapers.theme.icons.download
                                                    label: qsTr("Subscribe (%1)").arg(window.multiSelectedSummary.wsUnsubIds.length)
                                                    onTapped: {
                                                        wallpapers.batchWeWorkshopAction(window.multiSelectedSummary.wsUnsubIds, "subscribe")
                                                        window.clearMultiSelect()
                                                    }
                                                }

                                                ActionPill {
                                                    visible: !window.inHiddenView && window.multiSelectedSummary.wsSubIds.length > 0
                                                    implicitHeight: 26
                                                    glyph: wallpapers.theme.icons.trash
                                                    label: qsTr("Unsubscribe (%1)").arg(window.multiSelectedSummary.wsSubIds.length)
                                                    onTapped: {
                                                        wallpapers.batchWeWorkshopAction(window.multiSelectedSummary.wsSubIds, "unsubscribe")
                                                        window.clearMultiSelect()
                                                    }
                                                }

                                                ActionPill {
                                                    visible: window.multiSelectedCount > 0 && !window.inHiddenView
                                                    implicitHeight: 26
                                                    glyph: wallpapers.theme.icons.eyeOff
                                                    label: qsTr("Hide")
                                                    onTapped: {
                                                        wallpapers.batchHideItems(window.multiSelectedItems)
                                                        window.clearMultiSelect()
                                                    }
                                                }

                                                ActionPill {
                                                    visible: window.multiSelectedCount > 0 && window.inHiddenView
                                                    implicitHeight: 26
                                                    primary: true
                                                    glyph: wallpapers.theme.icons.eye
                                                    label: qsTr("Restore")
                                                    onTapped: {
                                                        wallpapers.batchUnhideItems(window.multiSelectedItems)
                                                        window.clearMultiSelect()
                                                    }
                                                }
                                            }

                                            ToolIconButton {
                                                btnSize: 24
                                                glyph: wallpapers.theme.icons.close
                                                tip: qsTr("Exit multi-select (Esc)")
                                                onTapped: window.clearMultiSelect()
                                            }
                                        }
                                    }

                                    // ── RESPONSIVE VIRTUALIZED THUMBNAIL GRID ──
                                    GridView {
                                        id: thumbGrid

                                        readonly property int cols: width >= 660 ? 5 : width >= 460 ? 4 : 3
                                        readonly property int gap: 6

                                        Layout.fillWidth: true
                                        Layout.fillHeight: true
                                        clip: true
                                        cellWidth: Math.floor((width - 14) / cols)
                                        cellHeight: Math.round((cellWidth - gap) * 9 / 16) + gap
                                        boundsBehavior: Flickable.StopAtBounds
                                        cacheBuffer: cellHeight * 4
                                        model: gridModel

                                        onWidthChanged: if (window.pendingRestoreScrollY >= 0) window.applyPendingScrollRestore()
                                        onHeightChanged: if (window.pendingRestoreScrollY >= 0) window.applyPendingScrollRestore()
                                        onContentHeightChanged: if (window.pendingRestoreScrollY >= 0) window.applyPendingScrollRestore()

                                        onContentYChanged: {
                                            if (window.restoringScroll)
                                                return
                                            if (!window.closing && window.shown && !window.navRestoring && window.activeTab !== "styles" && count > 0) {
                                                const sy = Math.max(0, contentY)
                                                wallpapers.tabScrollY[window.lastTabKey] = sy
                                                if (window.navIndex >= 0 && window.navIndex < window.navHistory.length) {
                                                    const cur = window.navHistory[window.navIndex]
                                                    if (cur && cur.locKey === window.navLocKey)
                                                        cur.scrollY = sy
                                                }
                                                if (contentY > 2)
                                                    window.userSelected = true
                                            }
                                            if (!window.shown)
                                                return
                                            if (window.activeTab === "wallhaven"
                                                && !window.whHiddenView
                                                && !wallpapers.whLoading
                                                && wallpapers.whPage > 0
                                                && wallpapers.whPage < wallpapers.whLastPage
                                                && contentHeight > height
                                                && contentY + height >= contentHeight - cellHeight * 2.5) {
                                                wallpapers.fetchWallhaven(wallpapers.whPage + 1, true)
                                            } else if (window.activeTab === "we"
                                                && wallpapers.weSubTab === "workshop"
                                                && !wallpapers.weWsLoading
                                                && wallpapers.weWsPage > 0
                                                && wallpapers.weWsHasMore
                                                && contentHeight > height
                                                && contentY + height >= contentHeight - cellHeight * 2.5) {
                                                wallpapers.fetchWeWorkshop(wallpapers.weWsPage + 1, true)
                                            }
                                        }

                                        ScrollBar.vertical: MatterScrollBar {
                                            id: gridScroll
                                            thumbColor: wallpapers.settings.textColor
                                            accentColor: wallpapers.settings.accentColor
                                        }

                                        footer: Item {
                                            readonly property bool whMore: window.activeTab === "wallhaven" && !window.whHiddenView && (wallpapers.whLoading || wallpapers.whPage < wallpapers.whLastPage)
                                            readonly property bool wsMore: window.activeTab === "we" && wallpapers.weSubTab === "workshop" && (wallpapers.weWsLoading || wallpapers.weWsHasMore)

                                            width: thumbGrid.width - 14
                                            height: (whMore || wsMore) ? 40 : 6

                                            ActionPill {
                                                anchors.centerIn: parent
                                                visible: parent.whMore || parent.wsMore
                                                implicitHeight: 28
                                                label: (parent.whMore ? wallpapers.whLoading : wallpapers.weWsLoading)
                                                    ? qsTr("Loading more…") : qsTr("Load more")
                                                enabledBtn: parent.whMore ? !wallpapers.whLoading : !wallpapers.weWsLoading
                                                onTapped: {
                                                    if (parent.whMore)
                                                        wallpapers.fetchWallhaven(wallpapers.whPage + 1, true)
                                                    else if (parent.wsMore)
                                                        wallpapers.fetchWeWorkshop(wallpapers.weWsPage + 1, true)
                                                }
                                            }
                                        }

                                        delegate: Item {
                                            id: cardCell

                                            required property int index
                                            required property string itemId
                                            readonly property var itemData: {
                                                void window.activeItemsRev
                                                const byId = window.activeItemById
                                                return (byId && byId[itemId]) || window.emptyItemStub
                                            }
                                            readonly property bool selected: index === window.selectedIndex
                                            readonly property bool isWe: itemData.kind === "we"
                                            readonly property bool isWeWs: itemData.kind === "we_workshop"
                                            readonly property bool isWh: itemData.kind === "wallhaven"
                                            readonly property var wsState: (isWeWs || (isWe && String(itemData.workshopId || "") !== "")) ? wallpapers.weWorkshopState(isWeWs ? itemData.wsId : itemData.workshopId) : null
                                            readonly property bool isCurrent: {
                                                if (isWh) {
                                                    const sp = wallpapers.normalizePath(wallpapers.whSavedPath(itemData))
                                                    const cp = wallpapers.normalizePath(wallpapers.whCachedPath(itemData))
                                                    return window.currentWallpaperNorm !== "" && (window.currentWallpaperNorm === sp || window.currentWallpaperNorm === cp)
                                                }
                                                if (isWeWs) {
                                                    const inst = wallpapers.findInstalledWeByWorkshopId(itemData.wsId)
                                                    return inst !== null && window.currentWallpaperNorm !== "" && wallpapers.normalizePath(inst.path) === window.currentWallpaperNorm
                                                }
                                                return itemData.norm !== "" && itemData.norm === window.currentWallpaperNorm
                                            }
                                            readonly property bool isFav: {
                                                void wallpapers.favoriteMap
                                                void wallpapers.favoriteCanonMap
                                                return wallpapers.isFavoriteItem(itemData)
                                            }
                                            readonly property bool isMultiSel: {
                                                void window.multiSelectedRev
                                                return window.isMultiSelected(itemData.id)
                                            }
                                            readonly property bool wsDownloading: wsState !== null
                                                && (wsState.downloading || wsState.downloadPending || wsState.busyAction === "subscribe")
                                            readonly property bool hovered: cardPointerHover.hovered || cardHover.containsMouse || cardFavMouse.containsMouse || cardCheckMouse.containsMouse

                                            width: thumbGrid.cellWidth
                                            height: thumbGrid.cellHeight

                                            Rectangle {
                                                id: cardFrame

                                                readonly property int borderW: (cardCell.isMultiSel || cardCell.selected) ? 2 : cardCell.hovered ? 1 : 0

                                                anchors.fill: parent
                                                anchors.rightMargin: thumbGrid.gap
                                                anchors.bottomMargin: thumbGrid.gap
                                                radius: wallpapers.settings.cornerRadius
                                                color: wallpapers.settings.placeholderColor

                                                HoverHandler {
                                                    id: cardPointerHover
                                                }

                                                RoundedThumb {
                                                    anchors.fill: parent
                                                    imageUrl: (cardCell.isWh || cardCell.isWeWs || (cardCell.isWe && (cardCell.itemData.path || "") === "")) ? (cardCell.itemData.thumbUrl || "") : ""
                                                    imagePath: (cardCell.isWh || cardCell.isWeWs || (cardCell.isWe && (cardCell.itemData.path || "") === "")) ? "" : (cardCell.itemData.previewPath || cardCell.itemData.path || "")
                                                    useLibraryThumb: !cardCell.isWh && !cardCell.isWe && !cardCell.isWeWs
                                                    cornerRadius: wallpapers.settings.cornerRadius
                                                }

                                                // Selection / Multi-select / Hover border overlay
                                                Rectangle {
                                                    anchors.fill: parent
                                                    z: 2
                                                    radius: wallpapers.settings.cornerRadius
                                                    color: cardCell.isMultiSel
                                                        ? Qt.alpha(wallpapers.settings.accentColor, 0.18)
                                                        : "transparent"
                                                    border.width: cardFrame.borderW
                                                    border.color: cardCell.isMultiSel
                                                        ? wallpapers.settings.accentColor
                                                        : cardCell.selected
                                                            ? (window.multiSelectedCount > 0 ? Qt.alpha("#FFFFFF", 0.72) : wallpapers.settings.accentColor)
                                                            : Qt.alpha("#FFFFFF", 0.42)
                                                }

                                                // Wallpaper Engine / Workshop type chip
                                                Rectangle {
                                                    visible: cardCell.isWe || cardCell.isWeWs
                                                    anchors.left: parent.left
                                                    anchors.top: parent.top
                                                    anchors.margins: 4
                                                    height: 15
                                                    width: weChipTxt.implicitWidth + 8
                                                    radius: 4
                                                    color: Qt.alpha("#0B0D14", 0.76)

                                                    Text {
                                                        id: weChipTxt

                                                        anchors.centerIn: parent
                                                        text: wallpapers.formatWeType(cardCell.itemData.weType)
                                                        color: wallpapers.settings.accentColor
                                                        font.family: wallpapers.settings.popupMicroFont.family
                                                        font.pixelSize: 9
                                                        font.weight: 700
                                                        font.variableAxes: wallpapers.settings.popupMicroFont.variableAxes
                                                    }
                                                }

                                                // Active check badge
                                                Rectangle {
                                                    visible: cardCell.isCurrent
                                                    anchors.right: parent.right
                                                    anchors.top: parent.top
                                                    anchors.rightMargin: 4
                                                    anchors.topMargin: 5
                                                    width: 18
                                                    height: 18
                                                    radius: 9
                                                    color: wallpapers.settings.accentColor

                                                    Text {
                                                        anchors.centerIn: parent
                                                        text: wallpapers.theme.icons.check
                                                        color: wallpapers.settings.textOnAccentColor
                                                        font.family: wallpapers.theme.iconFontFamily
                                                        font.pixelSize: 10 + wallpapers.theme.iconSizeAdjust
                                                    }
                                                }

                                                // Saved / Subscribed dot indicator on Wallhaven & Steam Workshop cards
                                                Rectangle {
                                                    visible: !cardCell.isCurrent && (
                                                        (cardCell.isWh && wallpapers.isWhSaved(cardCell.itemData))
                                                        || (cardCell.isWeWs && cardCell.wsState !== null && cardCell.wsState.subscribed && !cardCell.wsState.downloading && !cardCell.wsState.downloadPending)
                                                    )
                                                    anchors.right: parent.right
                                                    anchors.bottom: parent.bottom
                                                    anchors.margins: 5
                                                    width: 16
                                                    height: 16
                                                    radius: 8
                                                    color: Qt.alpha("#0B0D14", 0.76)

                                                    Text {
                                                        anchors.centerIn: parent
                                                        text: wallpapers.theme.icons.check
                                                        color: "#6CCB5F"
                                                        font.family: wallpapers.theme.iconFontFamily
                                                        font.pixelSize: 10 + wallpapers.theme.iconSizeAdjust
                                                    }
                                                }

                                                // Live download progress bar on Workshop & Installed cards while Steam downloads
                                                Rectangle {
                                                    visible: cardCell.wsDownloading
                                                    anchors.left: parent.left
                                                    anchors.right: parent.right
                                                    anchors.bottom: parent.bottom
                                                    anchors.leftMargin: cardFrame.borderW
                                                    anchors.rightMargin: cardFrame.borderW
                                                    anchors.bottomMargin: cardFrame.borderW
                                                    height: 20
                                                    topLeftRadius: 0
                                                    topRightRadius: 0
                                                    bottomLeftRadius: Math.max(0, wallpapers.settings.cornerRadius - cardFrame.borderW)
                                                    bottomRightRadius: Math.max(0, wallpapers.settings.cornerRadius - cardFrame.borderW)
                                                    color: Qt.alpha("#0B0D14", 0.84)
                                                    z: 1

                                                    Rectangle {
                                                        anchors.left: parent.left
                                                        anchors.right: parent.right
                                                        anchors.top: parent.top
                                                        height: 2
                                                        color: Qt.alpha("#FFFFFF", 0.14)

                                                        Rectangle {
                                                            anchors.left: parent.left
                                                            anchors.top: parent.top
                                                            anchors.bottom: parent.bottom
                                                            width: parent.width * Math.max(0.08, Math.min(1, cardCell.wsState ? (cardCell.wsState.progress || 0) : 0))
                                                            color: wallpapers.settings.accentColor

                                                            Behavior on width {
                                                                NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
                                                            }
                                                        }
                                                    }

                                                    Text {
                                                        anchors.centerIn: parent
                                                        anchors.verticalCenterOffset: 1
                                                        text: cardCell.wsState && cardCell.wsState.bytesTotal > 0
                                                            ? `${Math.round((cardCell.wsState.progress || 0) * 100)}%`
                                                            : qsTr("Downloading…")
                                                        color: "#FFFFFF"
                                                        font.family: wallpapers.settings.popupMicroFont.family
                                                        font.pixelSize: 9
                                                        font.weight: 700
                                                    }
                                                }

                                                MouseArea {
                                                    id: cardHover

                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                                                    cursorShape: Qt.PointingHandCursor
                                                    // Close any open menu on PRESS: while the Popup window is up, Qt delivers
                                                    // mouse coords to this window skewed by (mainWinPos - menuPos), which would
                                                    // teleport a newly opened menu. Closing at press makes release coords correct.
                                                    onPressed: window.closeContextMenu()
                                                    onClicked: mouse => {
                                                        window.closeContextMenu()
                                                        window.openDropdown = ""
                                                        keyScope.forceActiveFocus()
                                                        if (mouse.button === Qt.RightButton) {
                                                            if (Date.now() - window.menuDismissedAt < 400)
                                                                return
                                                            window.selectIndex(cardCell.index)
                                                            const pt = cardFrame.mapToGlobal(mouse.x, mouse.y)
                                                            window.openItemMenu(cardCell.itemData, pt)
                                                            return
                                                        }
                                                        if (mouse.modifiers & Qt.ShiftModifier) {
                                                            window.selectRangeTo(cardCell.index)
                                                            window.selectIndex(cardCell.index)
                                                        } else if ((mouse.modifiers & Qt.ControlModifier) || window.multiSelectMode) {
                                                            window.toggleMultiSelectIndex(cardCell.index)
                                                            window.selectIndex(cardCell.index)
                                                        } else {
                                                            if (window.multiSelectedCount > 0)
                                                                window.clearMultiSelect()
                                                            window.selectIndex(cardCell.index)
                                                            window.lastAnchorIndex = cardCell.index
                                                        }
                                                    }
                                                    onDoubleClicked: mouse => {
                                                        if (mouse.button === Qt.LeftButton && !window.multiSelectMode
                                                            && !(mouse.modifiers & (Qt.ControlModifier | Qt.ShiftModifier)))
                                                            window.applyItem(cardCell.itemData, -1)
                                                    }
                                                }

                                                // Interactive Multi-select checkbox circle (bottom-left: visible on hover, in select mode, or when checked)
                                                Rectangle {
                                                    id: cardCheckBtn

                                                    opacity: cardCell.isMultiSel ? 1
                                                        : window.multiSelectMode ? (cardCell.hovered ? 0.96 : 0.72)
                                                        : cardCell.hovered ? 0.90 : 0
                                                    visible: opacity > 0
                                                    anchors.left: parent.left
                                                    anchors.bottom: parent.bottom
                                                    anchors.leftMargin: 5
                                                    anchors.bottomMargin: cardCell.wsDownloading ? (24 + cardFrame.borderW) : 5
                                                    width: 20
                                                    height: 20
                                                    radius: 10
                                                    z: 3
                                                    color: cardCell.isMultiSel
                                                        ? wallpapers.settings.accentColor
                                                        : (cardCheckMouse.containsMouse ? Qt.alpha("#0B0D14", 0.88) : Qt.alpha("#0B0D14", 0.62))
                                                    border.width: cardCell.isMultiSel ? 0 : 1.5
                                                    border.color: cardCheckMouse.containsMouse
                                                        ? wallpapers.settings.accentColor
                                                        : Qt.alpha("#FFFFFF", 0.78)
                                                    scale: cardCheckMouse.pressed ? 0.88 : (cardCheckMouse.containsMouse ? 1.10 : 1.0)

                                                    Behavior on opacity {
                                                        NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
                                                    }
                                                    Behavior on scale {
                                                        NumberAnimation { duration: 110; easing.type: Easing.OutCubic }
                                                    }
                                                    Behavior on color {
                                                        ColorAnimation { duration: 100 }
                                                    }

                                                    Text {
                                                        visible: cardCell.isMultiSel
                                                        anchors.centerIn: parent
                                                        text: wallpapers.theme.icons.check
                                                        color: wallpapers.settings.textOnAccentColor
                                                        font.family: wallpapers.theme.iconFontFamily
                                                        font.pixelSize: 11 + wallpapers.theme.iconSizeAdjust
                                                    }

                                                    MouseArea {
                                                        id: cardCheckMouse

                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        enabled: cardCell.isMultiSel || window.multiSelectMode || cardPointerHover.hovered
                                                        preventStealing: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: mouse => {
                                                            mouse.accepted = true
                                                            window.openDropdown = ""
                                                            keyScope.forceActiveFocus()
                                                            if (mouse.modifiers & Qt.ShiftModifier)
                                                                window.selectRangeTo(cardCell.index)
                                                            else
                                                                window.toggleMultiSelectIndex(cardCell.index)
                                                            window.selectIndex(cardCell.index)
                                                        }
                                                        onDoubleClicked: mouse => {
                                                            mouse.accepted = true
                                                        }
                                                    }
                                                }

                                                // Interactive Favorite star button (always visible when favorited; fades in on card hover)
                                                Rectangle {
                                                    id: cardFavBtn

                                                    opacity: cardCell.isFav ? 1 : (cardCell.hovered ? 0.96 : 0)
                                                    visible: !window.inHiddenView && opacity > 0
                                                    anchors.right: parent.right
                                                    anchors.top: parent.top
                                                    anchors.topMargin: 4
                                                    anchors.rightMargin: cardCell.isCurrent ? 25 : 4
                                                    width: 21
                                                    height: 21
                                                    radius: 10.5
                                                    z: 3
                                                    color: cardFavMouse.containsMouse
                                                        ? Qt.alpha("#0B0D14", 0.90)
                                                        : (cardCell.isFav
                                                            ? Qt.alpha("#0B0D14", cardCell.hovered ? 0.80 : 0.64)
                                                            : Qt.alpha("#0B0D14", 0.68))
                                                    border.width: 1
                                                    border.color: cardCell.isFav
                                                        ? Qt.alpha(wallpapers.settings.favoriteColor, cardFavMouse.containsMouse ? 0.82 : 0.44)
                                                        : Qt.alpha("#FFFFFF", cardFavMouse.containsMouse ? 0.38 : 0.16)
                                                    scale: cardFavMouse.pressed ? 0.88 : (cardFavMouse.containsMouse ? 1.10 : 1.0)

                                                    Behavior on opacity {
                                                        NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
                                                    }
                                                    Behavior on scale {
                                                        NumberAnimation { duration: 110; easing.type: Easing.OutCubic }
                                                    }
                                                    Behavior on color {
                                                        ColorAnimation { duration: 100 }
                                                    }

                                                    Text {
                                                        anchors.centerIn: parent
                                                        text: wallpapers.theme.icons.star
                                                        color: cardCell.isFav
                                                            ? wallpapers.settings.favoriteColor
                                                            : (cardFavMouse.containsMouse ? Qt.lighter(wallpapers.settings.favoriteColor, 1.15) : "#FFFFFF")
                                                        font.family: cardCell.isFav
                                                            ? wallpapers.theme.iconFillFontFamily
                                                            : wallpapers.theme.iconFontFamily
                                                        font.pixelSize: 13 + wallpapers.theme.iconSizeAdjust
                                                    }

                                                    MouseArea {
                                                        id: cardFavMouse

                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        enabled: cardCell.isFav || cardPointerHover.hovered
                                                        preventStealing: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: mouse => {
                                                            mouse.accepted = true
                                                            window.openDropdown = ""
                                                            wallpapers.toggleFavoriteItem(cardCell.itemData)
                                                        }
                                                        onDoubleClicked: mouse => {
                                                            mouse.accepted = true
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // 2) BOORU (DANBOORU) & PAWCHIVE FULL-WIDTH WORKSPACES
                        Column {
                            anchors.centerIn: parent
                            visible: window.isMediaTab && (mediaCtrl.bridgeBuilding || (mediaCtrl.bridgeError !== "" && mediaCtrl.bridgePath === ""))
                            spacing: 8
                            z: 5

                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: mediaCtrl.bridgeBuilding ? qsTr("Preparing Booru & Pawchive media bridge…") : mediaCtrl.bridgeError
                                color: wallpapers.settings.secondaryTextColor
                                font: wallpapers.settings.popupSmallFont
                            }
                        }

                        DanbooruView {
                            id: booruView
                            anchors.fill: parent
                            visible: window.activeTab === "booru"
                            media: mediaCtrl
                            onOpenPostLightbox: post => window.openBooruPost(post)
                            onOpenSettingsRequested: sec => window.openMediaSettings(sec)
                            onSearchTagRequested: tag => window.applyBooruTag(tag, "replace")
                        }

                        PawchiveView {
                            id: pawchiveView
                            anchors.fill: parent
                            visible: window.activeTab === "pawchive"
                            media: mediaCtrl
                            onOpenPostLightbox: post => window.openPawchivePost(post)
                            onOpenSettingsRequested: sec => window.openMediaSettings(sec)
                            onPickHashFileRequested: {
                                window.pickingFolder = true
                                hashFileDialog.open()
                            }
                        }

                        // Live Booru Tag Autocomplete Dropdown anchored under search bar
                        Rectangle {
                            visible: window.activeTab === "booru" && mediaCtrl.dbAutocomplete.length > 0
                            x: Math.max(12, Math.min(parent.width - width - 12, rightHeaderBox.x + searchFrame.x + 8))
                            y: 2
                            width: Math.min(360, Math.max(240, searchFrame.width))
                            height: Math.min(260, booruAcCol.implicitHeight + 10)
                            radius: 9
                            z: 15
                            color: wallpapers.dark ? Qt.rgba(0.05, 0.06, 0.10, 0.96) : Qt.rgba(0.98, 0.98, 1.0, 0.96)
                            border.width: 1
                            border.color: wallpapers.settings.cardBorderColor
                            clip: true

                            Flickable {
                                anchors.fill: parent
                                anchors.margins: 5
                                contentWidth: width
                                contentHeight: booruAcCol.implicitHeight
                                clip: true

                                ColumnLayout {
                                    id: booruAcCol
                                    width: parent.width
                                    spacing: 2

                                    Repeater {
                                        model: mediaCtrl.dbAutocomplete
                                        delegate: Rectangle {
                                            id: booruAcRow
                                            required property var modelData
                                            readonly property color catColor: {
                                                const c = Number(modelData.category)
                                                if (c === 1) return "#F87171"
                                                if (c === 3) return "#C084FC"
                                                if (c === 4) return "#4ADE80"
                                                if (c === 5) return "#FBBF24"
                                                return "#60A5FA"
                                            }
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 26
                                            radius: 6
                                            color: booruAcHover.containsMouse ? wallpapers.settings.hoverColor : "transparent"

                                            RowLayout {
                                                anchors.fill: parent
                                                anchors.leftMargin: 8
                                                anchors.rightMargin: 8
                                                spacing: 6
                                                Text {
                                                    Layout.fillWidth: true
                                                    Layout.minimumWidth: 0
                                                    elide: Text.ElideRight
                                                    text: booruAcRow.modelData.label || booruAcRow.modelData.value
                                                    color: booruAcRow.catColor
                                                    font: wallpapers.settings.popupMicroFont
                                                }
                                                Text {
                                                    text: mediaCtrl.formatNumber(booruAcRow.modelData.postCount)
                                                    color: wallpapers.settings.tertiaryTextColor
                                                    font: wallpapers.settings.popupMicroFont
                                                }
                                            }

                                            MouseArea {
                                                id: booruAcHover
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: window.insertBooruAutocomplete(booruAcRow.modelData.value)
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // 3) SETTINGS VIEW (Sidebar + Organized Category Panes)
                        RowLayout {
                            anchors.fill: parent
                            visible: window.activeTab === "styles"
                            spacing: 0

                            // ── LEFT SETTINGS SIDEBAR ──
                            Rectangle {
                                Layout.preferredWidth: 232
                                Layout.fillHeight: true
                                color: wallpapers.dark ? Qt.alpha("#000000", 0.22) : Qt.alpha("#000000", 0.03)

                                Rectangle {
                                    anchors.top: parent.top
                                    anchors.bottom: parent.bottom
                                    anchors.right: parent.right
                                    width: 1
                                    color: wallpapers.settings.dividerColor
                                }

                                ColumnLayout {
                                    anchors.fill: parent
                                    anchors.margins: 12
                                    spacing: 6

                                    Text {
                                        Layout.leftMargin: 8
                                        Layout.topMargin: 2
                                        Layout.bottomMargin: 4
                                        text: qsTr("SETTINGS")
                                        color: wallpapers.settings.tertiaryTextColor
                                        font.family: wallpapers.settings.popupMicroFont.family
                                        font.pixelSize: 10
                                        font.weight: 700
                                        font.letterSpacing: 1.0
                                    }

                                    Repeater {
                                        model: [
                                            {
                                                id: "general",
                                                title: qsTr("General & Theme"),
                                                sub: qsTr("Matugen · Tabs · Transitions"),
                                                icon: "palette",
                                                fillIcon: false,
                                                dot: ""
                                            },
                                            {
                                                id: "we",
                                                title: qsTr("Wallpaper Engine"),
                                                sub: !wallpapers.weInstalled
                                                    ? qsTr("Not installed")
                                                    : wallpapers.weActive
                                                        ? qsTr("✦ Live now")
                                                        : qsTr("%1 items").arg(wallpapers.weWorkshopCount),
                                                icon: "live",
                                                fillIcon: true,
                                                dot: weGlobalCard.hasDraftChanges ? "warn" : (wallpapers.weActive ? "accent" : "")
                                            },
                                            {
                                                id: "accounts",
                                                title: qsTr("Accounts"),
                                                sub: qsTr("%1 of 3 connected").arg(
                                                    (wallpapers.whApiKey !== "" ? 1 : 0)
                                                    + (mediaCtrl.dbLoggedIn ? 1 : 0)
                                                    + (mediaCtrl.pwLoggedIn ? 1 : 0)),
                                                icon: "profile",
                                                fillIcon: false,
                                                dot: (wallpapers.whApiKey !== "" || mediaCtrl.dbLoggedIn || mediaCtrl.pwLoggedIn) ? "ok" : ""
                                            },
                                            {
                                                id: "storage",
                                                title: qsTr("Folders & Storage"),
                                                sub: qsTr("%1 folders · Downloads").arg(wallpapers.folderMetaList.length),
                                                icon: "folder",
                                                fillIcon: false,
                                                dot: ""
                                            }
                                        ]

                                        delegate: Rectangle {
                                            id: setNavItem

                                            required property var modelData
                                            readonly property bool on: window.settingsSubTab === modelData.id

                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 50
                                            radius: 10
                                            color: on ? wallpapers.settings.selectedColor
                                                : setNavHover.containsMouse ? wallpapers.settings.hoverColor : "transparent"
                                            border.width: on ? 1 : 0
                                            border.color: wallpapers.settings.cardBorderColor

                                            // Active left accent indicator
                                            Rectangle {
                                                visible: setNavItem.on
                                                anchors.left: parent.left
                                                anchors.leftMargin: 3
                                                anchors.verticalCenter: parent.verticalCenter
                                                width: 3
                                                height: 22
                                                radius: 1.5
                                                color: wallpapers.settings.accentColor
                                            }

                                            RowLayout {
                                                anchors.fill: parent
                                                anchors.leftMargin: 13
                                                anchors.rightMargin: 10
                                                spacing: 10

                                                Text {
                                                    text: setNavItem.modelData.icon === "palette" ? wallpapers.theme.icons.palette
                                                        : setNavItem.modelData.icon === "live" ? wallpapers.theme.icons.live
                                                        : setNavItem.modelData.icon === "profile" ? wallpapers.theme.icons.profile
                                                        : setNavItem.modelData.icon === "globe" ? wallpapers.theme.icons.globe
                                                        : wallpapers.theme.icons.folder
                                                    color: setNavItem.on ? wallpapers.settings.accentColor : wallpapers.settings.secondaryTextColor
                                                    font.family: setNavItem.modelData.fillIcon ? wallpapers.theme.iconFillFontFamily : wallpapers.theme.iconFontFamily
                                                    font.pixelSize: 16 + wallpapers.theme.iconSizeAdjust
                                                }

                                                ColumnLayout {
                                                    Layout.fillWidth: true
                                                    Layout.minimumWidth: 0
                                                    spacing: 1

                                                    Text {
                                                        Layout.fillWidth: true
                                                        elide: Text.ElideRight
                                                        text: setNavItem.modelData.title
                                                        color: setNavItem.on ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                        font.family: wallpapers.settings.popupSmallFont.family
                                                        font.pixelSize: 13
                                                        font.weight: setNavItem.on ? 700 : 600
                                                        font.variableAxes: wallpapers.settings.popupSmallFont.variableAxes
                                                    }

                                                    Text {
                                                        Layout.fillWidth: true
                                                        elide: Text.ElideRight
                                                        text: setNavItem.modelData.sub
                                                        color: wallpapers.settings.tertiaryTextColor
                                                        font: wallpapers.settings.popupMicroFont
                                                    }
                                                }

                                                Rectangle {
                                                    visible: setNavItem.modelData.dot !== ""
                                                    Layout.preferredWidth: 7
                                                    Layout.preferredHeight: 7
                                                    radius: 3.5
                                                    color: setNavItem.modelData.dot === "ok" ? "#6CCB5F"
                                                        : setNavItem.modelData.dot === "warn" ? "#F7B500"
                                                        : wallpapers.settings.accentColor
                                                }
                                            }

                                            MouseArea {
                                                id: setNavHover
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: window.openSettingsSection(setNavItem.modelData.id)
                                            }
                                        }
                                    }

                                    Item { Layout.fillHeight: true }

                                    // Compact local-storage privacy note
                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: privTxt.implicitHeight + 16
                                        radius: 9
                                        color: wallpapers.dark ? Qt.alpha("#FFFFFF", 0.03) : Qt.alpha("#000000", 0.03)
                                        border.width: 1
                                        border.color: wallpapers.settings.dividerColor

                                        Text {
                                            id: privTxt
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.top: parent.top
                                            anchors.margins: 8
                                            wrapMode: Text.WordWrap
                                            text: qsTr("All API keys, accounts, and caches stay locally in AppData.")
                                            color: wallpapers.settings.tertiaryTextColor
                                            font: wallpapers.settings.popupMicroFont
                                        }
                                    }
                                }
                            }

                            // ── RIGHT SETTINGS CONTENT PANE ──
                            Flickable {
                                id: settingsFlick

                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                Layout.fillHeight: true
                                contentWidth: width
                                contentHeight: settingsBodyCol.implicitHeight + 36
                                clip: true
                                boundsBehavior: Flickable.StopAtBounds

                                ScrollBar.vertical: MatterScrollBar {
                                    thumbColor: wallpapers.settings.textColor
                                    accentColor: wallpapers.settings.accentColor
                                }

                                ColumnLayout {
                                    id: settingsBodyCol

                                    x: 22
                                    y: 18
                                    width: Math.min(900, Math.max(360, settingsFlick.width - 48))
                                    spacing: 14

                                    // Active Section Header
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 3

                                        Text {
                                            text: window.settingsSubTab === "general" ? qsTr("General & Theme")
                                                : window.settingsSubTab === "we" ? qsTr("Wallpaper Engine")
                                                : window.settingsSubTab === "accounts" ? qsTr("Accounts & API Keys")
                                                : qsTr("Folders & Storage")
                                            color: wallpapers.settings.textColor
                                            font.family: wallpapers.settings.popupTitleFont.family
                                            font.pixelSize: 18
                                            font.weight: 700
                                            font.variableAxes: wallpapers.settings.popupTitleFont.variableAxes
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            wrapMode: Text.WordWrap
                                            text: window.settingsSubTab === "general"
                                                ? qsTr("Matugen dynamic color palette, wallpaper transitions, edge hover trigger, and window size.")
                                                : window.settingsSubTab === "we"
                                                    ? qsTr("Live wallpaper library, frame-rate cap, graphics quality, and automatic pause rules.")
                                                    : window.settingsSubTab === "accounts"
                                                        ? qsTr("Manage your Wallhaven API key, Danbooru account, and Pawchive login in one place.")
                                                        : qsTr("Local Gallery folders, Wallhaven & media download paths, and temporary cache cleanup.")
                                            color: wallpapers.settings.secondaryTextColor
                                            font: wallpapers.settings.popupSmallFont
                                        }
                                    }

                                    // ═══════════════════════════════════════════════════
                                    // 1) GENERAL & THEME
                                    // ═══════════════════════════════════════════════════
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        visible: window.settingsSubTab === "general"
                                        spacing: 12

                                        // Live Matugen Palette Card
                                        Rectangle {
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 206
                                            radius: 12
                                            color: wallpapers.settings.cardColor
                                            border.width: 1
                                            border.color: wallpapers.settings.cardBorderColor

                                            ColumnLayout {
                                                anchors.fill: parent
                                                anchors.margins: 14
                                                spacing: 10

                                                RowLayout {
                                                    Layout.fillWidth: true

                                                    ColumnLayout {
                                                        Layout.fillWidth: true
                                                        spacing: 2

                                                        Text {
                                                            text: qsTr("Matugen Dynamic Palette")
                                                            color: wallpapers.settings.textColor
                                                            font: wallpapers.settings.popupTitleFont
                                                        }

                                                        Text {
                                                            text: wallpapers.weActive
                                                                ? qsTr("Synced from active Wallpaper Engine live wallpaper")
                                                                : qsTr("Extracted automatically whenever you apply a static, Wallhaven, or live wallpaper")
                                                            color: wallpapers.settings.secondaryTextColor
                                                            font: wallpapers.settings.popupSmallFont
                                                            elide: Text.ElideRight
                                                            Layout.fillWidth: true
                                                        }
                                                    }

                                                    ActionPill {
                                                        label: qsTr("Sync Matugen")
                                                        glyph: wallpapers.theme.icons.palette
                                                        primary: true
                                                        onTapped: {
                                                            wallpapers.syncCurrentPalette()
                                                            wallpapers.showToast(qsTr("Syncing Matugen palette…"))
                                                        }
                                                    }
                                                }

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    Layout.fillHeight: true
                                                    spacing: 10

                                                    Repeater {
                                                        model: [
                                                            { label: qsTr("Accent"), col: wallpapers.theme.colors.accent },
                                                            { label: qsTr("On Accent"), col: wallpapers.theme.colors.textOnAccent },
                                                            { label: qsTr("Container"), col: wallpapers.theme.dynamicAccentContainer !== "" ? wallpapers.theme.dynamicAccentContainer : wallpapers.theme.colors.selected },
                                                            { label: qsTr("Surface"), col: wallpapers.theme.colors.background },
                                                            { label: qsTr("Text"), col: wallpapers.theme.colors.text }
                                                        ]

                                                        delegate: Rectangle {
                                                            id: tokCard

                                                            required property var modelData

                                                            Layout.fillWidth: true
                                                            Layout.fillHeight: true
                                                            radius: 10
                                                            color: wallpapers.dark ? Qt.alpha("#000000", 0.24) : Qt.alpha("#000000", 0.04)
                                                            border.width: 1
                                                            border.color: wallpapers.settings.cardBorderColor

                                                            ColumnLayout {
                                                                anchors.fill: parent
                                                                anchors.margins: 8
                                                                spacing: 6

                                                                Rectangle {
                                                                    Layout.fillWidth: true
                                                                    Layout.fillHeight: true
                                                                    radius: 7
                                                                    color: tokCard.modelData.col
                                                                    border.width: 1
                                                                    border.color: Qt.alpha("#FFFFFF", 0.16)
                                                                }

                                                                Text {
                                                                    text: tokCard.modelData.label
                                                                    color: wallpapers.settings.textColor
                                                                    font: wallpapers.settings.popupMicroFont
                                                                }

                                                                Text {
                                                                    text: String(tokCard.modelData.col).toUpperCase()
                                                                    color: wallpapers.settings.tertiaryTextColor
                                                                    font: wallpapers.settings.popupMicroFont
                                                                }
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }

                                        // Visible Tabs Card
                                        Rectangle {
                                            Layout.fillWidth: true
                                            implicitHeight: visTabsCol.implicitHeight + 28
                                            radius: 12
                                            color: wallpapers.settings.cardColor
                                            border.width: 1
                                            border.color: wallpapers.settings.cardBorderColor

                                            ColumnLayout {
                                                id: visTabsCol
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.top: parent.top
                                                anchors.margins: 14
                                                spacing: 10

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 8

                                                    ColumnLayout {
                                                        Layout.fillWidth: true
                                                        spacing: 2

                                                        Text {
                                                            text: qsTr("Visible Tabs")
                                                            color: wallpapers.settings.textColor
                                                            font: wallpapers.settings.popupTitleFont
                                                        }

                                                        Text {
                                                            Layout.fillWidth: true
                                                            wrapMode: Text.WordWrap
                                                            text: qsTr("Choose which tabs appear in the top bar. At least one tab must remain visible.")
                                                            color: wallpapers.settings.secondaryTextColor
                                                            font: wallpapers.settings.popupMicroFont
                                                        }
                                                    }

                                                    ActionPill {
                                                        visible: wallpapers.hiddenTabs.length > 0
                                                        implicitHeight: 26
                                                        label: qsTr("Show All")
                                                        onTapped: wallpapers.showAllTabs()
                                                    }
                                                }

                                                GridLayout {
                                                    Layout.fillWidth: true
                                                    columns: 2
                                                    columnSpacing: 10
                                                    rowSpacing: 8

                                                    Repeater {
                                                        model: [
                                                            { id: "we", label: qsTr("Wallpaper Engine"), desc: qsTr("Live wallpapers & Workshop") },
                                                            { id: "wallhaven", label: qsTr("Wallhaven"), desc: qsTr("Online static wallpapers") },
                                                            { id: "gallery", label: qsTr("Gallery"), desc: qsTr("Local wallpaper folders") },
                                                            { id: "booru", label: qsTr("Booru"), desc: qsTr("Danbooru / Safebooru browser") },
                                                            { id: "pawchive", label: qsTr("Pawchive"), desc: qsTr("Creators & media archive") },
                                                            { id: "favorites", label: qsTr("Favorites"), desc: qsTr("Starred wallpapers across tabs") }
                                                        ]

                                                        delegate: Rectangle {
                                                            id: tabVisTile

                                                            required property var modelData
                                                            readonly property bool shown: wallpapers.hiddenTabs.indexOf(modelData.id) < 0

                                                            Layout.fillWidth: true
                                                            Layout.preferredHeight: 48
                                                            radius: 9
                                                            color: wallpapers.dark ? Qt.alpha("#000000", 0.22) : Qt.alpha("#000000", 0.04)
                                                            border.width: 1
                                                            border.color: shown ? wallpapers.settings.cardBorderColor : wallpapers.settings.dividerColor
                                                            opacity: shown ? 1.0 : 0.65

                                                            RowLayout {
                                                                anchors.fill: parent
                                                                anchors.leftMargin: 10
                                                                anchors.rightMargin: 10
                                                                spacing: 8

                                                                ColumnLayout {
                                                                    Layout.fillWidth: true
                                                                    Layout.minimumWidth: 0
                                                                    spacing: 1

                                                                    Text {
                                                                        Layout.fillWidth: true
                                                                        elide: Text.ElideRight
                                                                        text: tabVisTile.modelData.label
                                                                        color: wallpapers.settings.textColor
                                                                        font: wallpapers.settings.popupSmallFont
                                                                    }

                                                                    Text {
                                                                        Layout.fillWidth: true
                                                                        elide: Text.ElideRight
                                                                        text: tabVisTile.modelData.desc
                                                                        color: wallpapers.settings.tertiaryTextColor
                                                                        font: wallpapers.settings.popupMicroFont
                                                                    }
                                                                }

                                                                AccentSwitch {
                                                                    checked: tabVisTile.shown
                                                                    onToggled: nextVal => wallpapers.setTabVisible(tabVisTile.modelData.id, nextVal)
                                                                }
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }

                                        // Transitions & Preview Behavior Card
                                        Rectangle {
                                            Layout.fillWidth: true
                                            implicitHeight: trCardCol.implicitHeight + 28
                                            radius: 12
                                            color: wallpapers.settings.cardColor
                                            border.width: 1
                                            border.color: wallpapers.settings.cardBorderColor

                                            ColumnLayout {
                                                id: trCardCol
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.top: parent.top
                                                anchors.margins: 14
                                                spacing: 12

                                                Text {
                                                    text: qsTr("Transitions & Apply Behavior")
                                                    color: wallpapers.settings.textColor
                                                    font: wallpapers.settings.popupTitleFont
                                                }

                                                ColumnLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 6

                                                    Text {
                                                        text: qsTr("Static wallpaper transition")
                                                        color: wallpapers.settings.secondaryTextColor
                                                        font: wallpapers.settings.popupSmallFont
                                                    }

                                                    Row {
                                                        spacing: 6

                                                        Repeater {
                                                            model: [
                                                                { id: "sweep", label: qsTr("Sweep") },
                                                                { id: "zoom", label: qsTr("Zoom") },
                                                                { id: "hyperspeed", label: qsTr("Hyperspeed") },
                                                                { id: "", label: qsTr("None") }
                                                            ]

                                                            delegate: Rectangle {
                                                                id: trOpt

                                                                required property var modelData
                                                                readonly property bool on: wallpapers.activeTransition === modelData.id

                                                                height: 30
                                                                width: trOptTxt.implicitWidth + 22
                                                                radius: 8
                                                                color: on ? wallpapers.settings.accentColor
                                                                    : trOptHover.containsMouse ? wallpapers.settings.hoverColor : wallpapers.settings.cardColor
                                                                border.width: on ? 0 : 1
                                                                border.color: wallpapers.settings.cardBorderColor

                                                                Text {
                                                                    id: trOptTxt
                                                                    anchors.centerIn: parent
                                                                    text: trOpt.modelData.label
                                                                    color: trOpt.on ? wallpapers.settings.textOnAccentColor : wallpapers.settings.textColor
                                                                    font: wallpapers.settings.popupSmallFont
                                                                }

                                                                MouseArea {
                                                                    id: trOptHover
                                                                    anchors.fill: parent
                                                                    hoverEnabled: true
                                                                    cursorShape: Qt.PointingHandCursor
                                                                    onClicked: {
                                                                        wallpapers.activeTransition = trOpt.modelData.id
                                                                        wallpapers.saveFolders()
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }
                                                }

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 10

                                                    Text {
                                                        text: qsTr("Transition duration")
                                                        color: wallpapers.settings.secondaryTextColor
                                                        font: wallpapers.settings.popupSmallFont
                                                    }

                                                    Slider {
                                                        id: durSlider

                                                        Layout.fillWidth: true
                                                        implicitHeight: 24
                                                        from: 0
                                                        to: 1400
                                                        stepSize: 100
                                                        value: wallpapers.activeTransitionDuration
                                                        onMoved: {
                                                            wallpapers.activeTransitionDuration = Math.round(value)
                                                            wallpapers.saveFolders()
                                                        }

                                                        background: Rectangle {
                                                            x: durSlider.leftPadding
                                                            y: durSlider.topPadding + durSlider.availableHeight / 2 - height / 2
                                                            width: durSlider.availableWidth
                                                            height: 5
                                                            radius: 2.5
                                                            color: Qt.alpha(wallpapers.settings.textColor, 0.14)

                                                            Rectangle {
                                                                width: Math.max(0, durSlider.visualPosition * parent.width)
                                                                height: parent.height
                                                                radius: 2.5
                                                                color: wallpapers.settings.accentColor
                                                            }
                                                        }

                                                        handle: Rectangle {
                                                            x: durSlider.leftPadding + durSlider.visualPosition * (durSlider.availableWidth - width)
                                                            y: durSlider.topPadding + durSlider.availableHeight / 2 - height / 2
                                                            width: 14
                                                            height: 14
                                                            radius: 7
                                                            scale: durSlider.pressed ? 1.15 : durSlider.hovered ? 1.08 : 1.0
                                                            color: "#FFFFFF"
                                                            border.width: durSlider.pressed ? 2 : 1
                                                            border.color: durSlider.pressed ? wallpapers.settings.accentColor : Qt.alpha("#000000", 0.25)

                                                            Behavior on scale {
                                                                NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
                                                            }
                                                        }
                                                    }

                                                    Text {
                                                        Layout.preferredWidth: 52
                                                        horizontalAlignment: Text.AlignRight
                                                        text: `${wallpapers.activeTransitionDuration} ms`
                                                        color: wallpapers.settings.textColor
                                                        font: wallpapers.settings.popupSmallFont
                                                    }
                                                }

                                                Rectangle {
                                                    Layout.fillWidth: true
                                                    Layout.preferredHeight: 1
                                                    color: wallpapers.settings.dividerColor
                                                }

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 10

                                                    ColumnLayout {
                                                        Layout.fillWidth: true
                                                        spacing: 1
                                                        Text {
                                                            text: qsTr("Close preview after applying wallpaper")
                                                            color: wallpapers.settings.textColor
                                                            font: wallpapers.settings.popupSmallFont
                                                        }
                                                        Text {
                                                            text: qsTr("Automatically exits full-screen preview once a wallpaper is applied.")
                                                            color: wallpapers.settings.tertiaryTextColor
                                                            font: wallpapers.settings.popupMicroFont
                                                        }
                                                    }

                                                    AccentSwitch {
                                                        checked: wallpapers.closePreviewOnApply
                                                        onToggled: nextVal => wallpapers.setClosePreviewOnApply(nextVal)
                                                    }
                                                }
                                            }
                                        }

                                        // Window & Edge Trigger Card
                                        Rectangle {
                                            Layout.fillWidth: true
                                            implicitHeight: winTrigCol.implicitHeight + 28
                                            radius: 12
                                            color: wallpapers.settings.cardColor
                                            border.width: 1
                                            border.color: wallpapers.settings.cardBorderColor

                                            ColumnLayout {
                                                id: winTrigCol
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.top: parent.top
                                                anchors.margins: 14
                                                spacing: 12

                                                Text {
                                                    text: qsTr("Window & Right-Edge Trigger")
                                                    color: wallpapers.settings.textColor
                                                    font: wallpapers.settings.popupTitleFont
                                                }

                                                ColumnLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 6

                                                    Text {
                                                        text: qsTr("Right-edge hover trigger delay (hotkey Ctrl+Alt+W always works)")
                                                        color: wallpapers.settings.secondaryTextColor
                                                        font: wallpapers.settings.popupSmallFont
                                                    }

                                                    Row {
                                                        spacing: 6

                                                        Repeater {
                                                            model: [
                                                                { ms: 500, label: "0.5s" },
                                                                { ms: 1000, label: "1.0s" },
                                                                { ms: 1500, label: "1.5s" },
                                                                { ms: 0, label: qsTr("Off") }
                                                            ]

                                                            delegate: Rectangle {
                                                                id: hdOpt

                                                                required property var modelData
                                                                readonly property bool on: wallpapers.hoverDelayMs === modelData.ms

                                                                height: 30
                                                                width: hdOptTxt.implicitWidth + 22
                                                                radius: 8
                                                                color: on ? wallpapers.settings.accentColor
                                                                    : hdOptHover.containsMouse ? wallpapers.settings.hoverColor : wallpapers.settings.cardColor
                                                                border.width: on ? 0 : 1
                                                                border.color: wallpapers.settings.cardBorderColor

                                                                Text {
                                                                    id: hdOptTxt
                                                                    anchors.centerIn: parent
                                                                    text: hdOpt.modelData.label
                                                                    color: hdOpt.on ? wallpapers.settings.textOnAccentColor : wallpapers.settings.textColor
                                                                    font: wallpapers.settings.popupSmallFont
                                                                }

                                                                MouseArea {
                                                                    id: hdOptHover
                                                                    anchors.fill: parent
                                                                    hoverEnabled: true
                                                                    cursorShape: Qt.PointingHandCursor
                                                                    onClicked: {
                                                                        wallpapers.hoverDelayMs = hdOpt.modelData.ms
                                                                        wallpapers.saveWallhavenConfig()
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }
                                                }

                                                ColumnLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 6

                                                    Text {
                                                        text: qsTr("Popup width")
                                                        color: wallpapers.settings.secondaryTextColor
                                                        font: wallpapers.settings.popupSmallFont
                                                    }

                                                    Row {
                                                        spacing: 6

                                                        Repeater {
                                                            model: [
                                                                { w: 1220, label: qsTr("Compact") },
                                                                { w: 1460, label: qsTr("Balanced") },
                                                                { w: 1740, label: qsTr("Wide") }
                                                            ]

                                                            delegate: Rectangle {
                                                                id: pwOpt

                                                                required property var modelData
                                                                readonly property bool on: wallpapers.popupWidthPref === modelData.w

                                                                height: 30
                                                                width: pwOptTxt.implicitWidth + 22
                                                                radius: 8
                                                                color: on ? wallpapers.settings.accentColor
                                                                    : pwOptHover.containsMouse ? wallpapers.settings.hoverColor : wallpapers.settings.cardColor
                                                                border.width: on ? 0 : 1
                                                                border.color: wallpapers.settings.cardBorderColor

                                                                Text {
                                                                    id: pwOptTxt
                                                                    anchors.centerIn: parent
                                                                    text: pwOpt.modelData.label
                                                                    color: pwOpt.on ? wallpapers.settings.textOnAccentColor : wallpapers.settings.textColor
                                                                    font: wallpapers.settings.popupSmallFont
                                                                }

                                                                MouseArea {
                                                                    id: pwOptHover
                                                                    anchors.fill: parent
                                                                    hoverEnabled: true
                                                                    cursorShape: Qt.PointingHandCursor
                                                                    onClicked: wallpapers.setPopupWidthPref(pwOpt.modelData.w)
                                                                }
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }

                                    // ═══════════════════════════════════════════════════
                                    // 2) WALLPAPER ENGINE
                                    // ═══════════════════════════════════════════════════
                                    ColumnLayout {
                                        id: weGlobalCard

                                        property int draftFps: wallpapers.weGlobalSettings.fps || 60
                                        property string draftMax: wallpapers.weGlobalSettings.playbackmaximized || "pause"
                                        property string draftFull: wallpapers.weGlobalSettings.playbackfullscreen || "pause"
                                        property string draftFocus: wallpapers.weGlobalSettings.playbackfocus || "run"
                                        property string draftBat: wallpapers.weGlobalSettings.playbackonbattery || "pause"
                                        property string draftMsaa: wallpapers.weGlobalSettings.msaa || "none"
                                        property string draftPost: wallpapers.weGlobalSettings.postprocessing || "enabled"
                                        property string draftRes: wallpapers.weGlobalSettings.resolution || "full"
                                        property bool draftRefl: wallpapers.weGlobalSettings.reflection !== false
                                        property bool draftAudio: wallpapers.weGlobalSettings.videoaudiooutput !== false
                                        property bool draftAuto: wallpapers.weGlobalSettings.autostart !== false

                                        readonly property bool hasDraftChanges: draftFps !== (wallpapers.weGlobalSettings.fps || 60)
                                            || draftMax !== (wallpapers.weGlobalSettings.playbackmaximized || "pause")
                                            || draftFull !== (wallpapers.weGlobalSettings.playbackfullscreen || "pause")
                                            || draftFocus !== (wallpapers.weGlobalSettings.playbackfocus || "run")
                                            || draftBat !== (wallpapers.weGlobalSettings.playbackonbattery || "pause")
                                            || draftMsaa !== (wallpapers.weGlobalSettings.msaa || "none")
                                            || draftPost !== (wallpapers.weGlobalSettings.postprocessing || "enabled")
                                            || draftRes !== (wallpapers.weGlobalSettings.resolution || "full")
                                            || draftRefl !== (wallpapers.weGlobalSettings.reflection !== false)
                                            || draftAudio !== (wallpapers.weGlobalSettings.videoaudiooutput !== false)
                                            || draftAuto !== (wallpapers.weGlobalSettings.autostart !== false)

                                        Connections {
                                            target: wallpapers
                                            function onWeGlobalSettingsChanged() {
                                                const g = wallpapers.weGlobalSettings || {}
                                                weGlobalCard.draftFps = g.fps || 60
                                                weGlobalCard.draftMax = g.playbackmaximized || "pause"
                                                weGlobalCard.draftFull = g.playbackfullscreen || "pause"
                                                weGlobalCard.draftFocus = g.playbackfocus || "run"
                                                weGlobalCard.draftBat = g.playbackonbattery || "pause"
                                                weGlobalCard.draftMsaa = g.msaa || "none"
                                                weGlobalCard.draftPost = g.postprocessing || "enabled"
                                                weGlobalCard.draftRes = g.resolution || "full"
                                                weGlobalCard.draftRefl = g.reflection !== false
                                                weGlobalCard.draftAudio = g.videoaudiooutput !== false
                                                weGlobalCard.draftAuto = g.autostart !== false
                                            }
                                        }

                                        Layout.fillWidth: true
                                        visible: window.settingsSubTab === "we"
                                        spacing: 12

                                        // Status & Library Card
                                        Rectangle {
                                            Layout.fillWidth: true
                                            implicitHeight: weStatCol.implicitHeight + 28
                                            radius: 12
                                            color: wallpapers.settings.cardColor
                                            border.width: 1
                                            border.color: wallpapers.settings.cardBorderColor

                                            ColumnLayout {
                                                id: weStatCol
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.top: parent.top
                                                anchors.margins: 14
                                                spacing: 10

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 8

                                                    Text {
                                                        text: wallpapers.theme.icons.live
                                                        color: wallpapers.settings.accentColor
                                                        font.family: wallpapers.theme.iconFillFontFamily
                                                        font.pixelSize: 16 + wallpapers.theme.iconSizeAdjust
                                                    }

                                                    Text {
                                                        Layout.fillWidth: true
                                                        text: qsTr("Status & Library")
                                                        color: wallpapers.settings.textColor
                                                        font: wallpapers.settings.popupTitleFont
                                                    }

                                                    Rectangle {
                                                        Layout.preferredHeight: 22
                                                        Layout.preferredWidth: weBadgeTxt.implicitWidth + 14
                                                        radius: 11
                                                        color: wallpapers.weActive
                                                            ? Qt.alpha(wallpapers.settings.accentColor, 0.20)
                                                            : (wallpapers.dark ? Qt.alpha("#FFFFFF", 0.06) : Qt.alpha("#000000", 0.05))
                                                        border.width: 1
                                                        border.color: wallpapers.weActive
                                                            ? Qt.alpha(wallpapers.settings.accentColor, 0.5)
                                                            : wallpapers.settings.cardBorderColor
                                                        Text {
                                                            id: weBadgeTxt
                                                            anchors.centerIn: parent
                                                            text: !wallpapers.weInstalled ? qsTr("Not found")
                                                                : wallpapers.weActive ? qsTr("✦ Live")
                                                                : wallpapers.weRunning ? qsTr("Running")
                                                                : qsTr("Installed")
                                                            color: wallpapers.weActive ? wallpapers.settings.accentColor : wallpapers.settings.secondaryTextColor
                                                            font: wallpapers.settings.popupMicroFont
                                                        }
                                                    }
                                                }

                                                Text {
                                                    Layout.fillWidth: true
                                                    wrapMode: Text.WordWrap
                                                    text: wallpapers.weInstalled
                                                        ? qsTr("%1 subscribed Workshop/local items · %2 built-in presets · Steam Workshop %3. Matugen syncs live.")
                                                            .arg(wallpapers.weWorkshopCount)
                                                            .arg(wallpapers.weDefaultCount)
                                                            .arg(wallpapers.weSteamRunning ? qsTr("connected") : qsTr("(start Steam to browse)"))
                                                        : qsTr("Install Wallpaper Engine via Steam to detect and apply Scene, Video, and Web wallpapers with live Matugen syncing.")
                                                    color: wallpapers.settings.secondaryTextColor
                                                    font: wallpapers.settings.popupMicroFont
                                                }

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    visible: wallpapers.weInstalled
                                                    spacing: 8

                                                    Text {
                                                        Layout.fillWidth: true
                                                        text: qsTr("Show built-in wallpapers")
                                                        color: wallpapers.settings.textColor
                                                        font: wallpapers.settings.popupSmallFont
                                                    }

                                                    AccentSwitch {
                                                        checked: wallpapers.includeWeDefaults
                                                        onToggled: nextVal => wallpapers.setIncludeWeDefaults(nextVal)
                                                    }
                                                }

                                                Flow {
                                                    Layout.fillWidth: true
                                                    visible: wallpapers.weInstalled
                                                    spacing: 8

                                                    ActionPill {
                                                        visible: weGlobalCard.hasDraftChanges || wallpapers.weSavingGlobal
                                                        primary: true
                                                        implicitHeight: 28
                                                        label: wallpapers.weSavingGlobal ? qsTr("Applying…") : qsTr("Save & Restart WE")
                                                        glyph: wallpapers.theme.icons.check
                                                        enabledBtn: !wallpapers.weSavingGlobal
                                                        onTapped: wallpapers.weSaveGlobalSettings({
                                                            fps: weGlobalCard.draftFps,
                                                            playbackmaximized: weGlobalCard.draftMax,
                                                            playbackfullscreen: weGlobalCard.draftFull,
                                                            playbackfocus: weGlobalCard.draftFocus,
                                                            playbackonbattery: weGlobalCard.draftBat,
                                                            msaa: weGlobalCard.draftMsaa,
                                                            postprocessing: weGlobalCard.draftPost,
                                                            resolution: weGlobalCard.draftRes,
                                                            reflection: weGlobalCard.draftRefl,
                                                            videoaudiooutput: weGlobalCard.draftAudio,
                                                            autostart: weGlobalCard.draftAuto
                                                        })
                                                    }

                                                    ActionPill {
                                                        visible: wallpapers.weActive
                                                        implicitHeight: 28
                                                        label: qsTr("Stop Live")
                                                        glyph: wallpapers.theme.icons.stop
                                                        onTapped: wallpapers.closeWeWallpaper(-1, true, false, "")
                                                    }

                                                    ActionPill {
                                                        implicitHeight: 28
                                                        label: qsTr("Open Wallpaper Engine")
                                                        glyph: wallpapers.theme.icons.externalLink
                                                        onTapped: wallpapers.weSendControl("openUI")
                                                    }
                                                }
                                            }
                                        }

                                        // Performance & Graphics Card
                                        Rectangle {
                                            Layout.fillWidth: true
                                            visible: wallpapers.weInstalled
                                            implicitHeight: wePerfCol.implicitHeight + 28
                                            radius: 12
                                            color: wallpapers.settings.cardColor
                                            border.width: 1
                                            border.color: wallpapers.settings.cardBorderColor

                                            ColumnLayout {
                                                id: wePerfCol
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.top: parent.top
                                                anchors.margins: 14
                                                spacing: 10

                                                Text {
                                                    text: qsTr("Performance & Graphics")
                                                    color: wallpapers.settings.textColor
                                                    font: wallpapers.settings.popupTitleFont
                                                }

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 8

                                                    Text {
                                                        Layout.preferredWidth: 130
                                                        text: qsTr("FPS Limit")
                                                        color: wallpapers.settings.secondaryTextColor
                                                        font: wallpapers.settings.popupSmallFont
                                                    }

                                                    Flow {
                                                        Layout.fillWidth: true
                                                        spacing: 6

                                                        Repeater {
                                                            model: [15, 30, 60, 90, 120, 144]

                                                            delegate: Rectangle {
                                                                id: fpsOpt
                                                                required property var modelData
                                                                readonly property bool on: weGlobalCard.draftFps === Number(modelData)
                                                                height: 26
                                                                width: fpsTxt.implicitWidth + 16
                                                                radius: 6
                                                                color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.24) : wallpapers.settings.hoverColor
                                                                border.width: 1
                                                                border.color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.55) : wallpapers.settings.cardBorderColor

                                                                Text {
                                                                    id: fpsTxt
                                                                    anchors.centerIn: parent
                                                                    text: `${fpsOpt.modelData}`
                                                                    color: fpsOpt.on ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                                    font: wallpapers.settings.popupMicroFont
                                                                }

                                                                MouseArea {
                                                                    anchors.fill: parent
                                                                    cursorShape: Qt.PointingHandCursor
                                                                    onClicked: weGlobalCard.draftFps = Number(fpsOpt.modelData)
                                                                }
                                                            }
                                                        }
                                                    }
                                                }

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 8

                                                    Text {
                                                        Layout.preferredWidth: 130
                                                        text: qsTr("Anti-Aliasing")
                                                        color: wallpapers.settings.secondaryTextColor
                                                        font: wallpapers.settings.popupSmallFont
                                                    }

                                                    Row {
                                                        spacing: 6

                                                        Repeater {
                                                            model: [
                                                                { val: "none", label: qsTr("Off") },
                                                                { val: "x2", label: "2×" },
                                                                { val: "x4", label: "4×" },
                                                                { val: "x8", label: "8×" }
                                                            ]

                                                            delegate: Rectangle {
                                                                id: msaaOpt
                                                                required property var modelData
                                                                readonly property bool on: weGlobalCard.draftMsaa === modelData.val
                                                                height: 26
                                                                width: msaaTxt.implicitWidth + 16
                                                                radius: 6
                                                                color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.24) : wallpapers.settings.hoverColor
                                                                border.width: 1
                                                                border.color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.55) : wallpapers.settings.cardBorderColor
                                                                Text {
                                                                    id: msaaTxt
                                                                    anchors.centerIn: parent
                                                                    text: msaaOpt.modelData.label
                                                                    color: msaaOpt.on ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                                    font: wallpapers.settings.popupMicroFont
                                                                }
                                                                MouseArea {
                                                                    anchors.fill: parent
                                                                    cursorShape: Qt.PointingHandCursor
                                                                    onClicked: weGlobalCard.draftMsaa = msaaOpt.modelData.val
                                                                }
                                                            }
                                                        }
                                                    }
                                                }

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 8

                                                    Text {
                                                        Layout.preferredWidth: 130
                                                        text: qsTr("Post-Processing")
                                                        color: wallpapers.settings.secondaryTextColor
                                                        font: wallpapers.settings.popupSmallFont
                                                    }

                                                    Row {
                                                        spacing: 6

                                                        Repeater {
                                                            model: [
                                                                { val: "disabled", label: qsTr("Off") },
                                                                { val: "enabled", label: qsTr("On") },
                                                                { val: "ultra", label: qsTr("Ultra") }
                                                            ]

                                                            delegate: Rectangle {
                                                                id: ppOpt
                                                                required property var modelData
                                                                readonly property bool on: weGlobalCard.draftPost === modelData.val
                                                                height: 26
                                                                width: ppTxt.implicitWidth + 16
                                                                radius: 6
                                                                color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.24) : wallpapers.settings.hoverColor
                                                                border.width: 1
                                                                border.color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.55) : wallpapers.settings.cardBorderColor
                                                                Text {
                                                                    id: ppTxt
                                                                    anchors.centerIn: parent
                                                                    text: ppOpt.modelData.label
                                                                    color: ppOpt.on ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                                    font: wallpapers.settings.popupMicroFont
                                                                }
                                                                MouseArea {
                                                                    anchors.fill: parent
                                                                    cursorShape: Qt.PointingHandCursor
                                                                    onClicked: weGlobalCard.draftPost = ppOpt.modelData.val
                                                                }
                                                            }
                                                        }
                                                    }
                                                }

                                                Flow {
                                                    Layout.fillWidth: true
                                                    Layout.topMargin: 2
                                                    spacing: 8

                                                    Repeater {
                                                        model: [
                                                            { key: "audio", label: qsTr("Audio Output") },
                                                            { key: "refl", label: qsTr("Reflections") },
                                                            { key: "res", label: qsTr("Full Resolution") },
                                                            { key: "auto", label: qsTr("Autostart") }
                                                        ]

                                                        delegate: Rectangle {
                                                            id: globTog
                                                            required property var modelData
                                                            readonly property bool on: modelData.key === "audio" ? weGlobalCard.draftAudio
                                                                : modelData.key === "refl" ? weGlobalCard.draftRefl
                                                                : modelData.key === "res" ? (weGlobalCard.draftRes === "full")
                                                                : weGlobalCard.draftAuto
                                                            height: 28
                                                            width: globTogTxt.implicitWidth + 18
                                                            radius: 7
                                                            color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.22) : wallpapers.settings.hoverColor
                                                            border.width: 1
                                                            border.color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.52) : wallpapers.settings.cardBorderColor
                                                            Text {
                                                                id: globTogTxt
                                                                anchors.centerIn: parent
                                                                text: (globTog.on ? "✓ " : "") + globTog.modelData.label
                                                                color: globTog.on ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                                font: wallpapers.settings.popupMicroFont
                                                            }
                                                            MouseArea {
                                                                anchors.fill: parent
                                                                cursorShape: Qt.PointingHandCursor
                                                                onClicked: {
                                                                    if (globTog.modelData.key === "audio") weGlobalCard.draftAudio = !weGlobalCard.draftAudio
                                                                    else if (globTog.modelData.key === "refl") weGlobalCard.draftRefl = !weGlobalCard.draftRefl
                                                                    else if (globTog.modelData.key === "res") weGlobalCard.draftRes = (weGlobalCard.draftRes === "full" ? "half" : "full")
                                                                    else weGlobalCard.draftAuto = !weGlobalCard.draftAuto
                                                                }
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }

                                        // Playback Pause Rules Card
                                        Rectangle {
                                            Layout.fillWidth: true
                                            visible: wallpapers.weInstalled
                                            implicitHeight: wePauseCol.implicitHeight + 28
                                            radius: 12
                                            color: wallpapers.settings.cardColor
                                            border.width: 1
                                            border.color: wallpapers.settings.cardBorderColor

                                            ColumnLayout {
                                                id: wePauseCol
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.top: parent.top
                                                anchors.margins: 14
                                                spacing: 10

                                                Text {
                                                    text: qsTr("Playback Pause Rules")
                                                    color: wallpapers.settings.textColor
                                                    font: wallpapers.settings.popupTitleFont
                                                }

                                                Repeater {
                                                    model: [
                                                        { key: "max", label: qsTr("App Maximized") },
                                                        { key: "full", label: qsTr("App Fullscreen") },
                                                        { key: "focus", label: qsTr("Other App Focused") },
                                                        { key: "bat", label: qsTr("On Battery") }
                                                    ]

                                                    delegate: RowLayout {
                                                        id: pauseRow

                                                        required property var modelData
                                                        readonly property string curVal: modelData.key === "max" ? weGlobalCard.draftMax
                                                            : modelData.key === "full" ? weGlobalCard.draftFull
                                                            : modelData.key === "focus" ? weGlobalCard.draftFocus
                                                            : weGlobalCard.draftBat

                                                        Layout.fillWidth: true
                                                        spacing: 8

                                                        Text {
                                                            Layout.preferredWidth: 130
                                                            text: pauseRow.modelData.label
                                                            color: wallpapers.settings.secondaryTextColor
                                                            font: wallpapers.settings.popupSmallFont
                                                        }

                                                        Row {
                                                            spacing: 6

                                                            Repeater {
                                                                model: [
                                                                    { val: "run", label: qsTr("Keep Running") },
                                                                    { val: "pause", label: qsTr("Pause") },
                                                                    { val: "stop", label: qsTr("Stop") }
                                                                ]

                                                                delegate: Rectangle {
                                                                    id: prOpt

                                                                    required property var modelData
                                                                    readonly property bool on: pauseRow.curVal === modelData.val

                                                                    height: 26
                                                                    width: prTxt.implicitWidth + 16
                                                                    radius: 6
                                                                    color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.24) : wallpapers.settings.hoverColor
                                                                    border.width: 1
                                                                    border.color: on ? Qt.alpha(wallpapers.settings.accentColor, 0.55) : wallpapers.settings.cardBorderColor

                                                                    Text {
                                                                        id: prTxt
                                                                        anchors.centerIn: parent
                                                                        text: prOpt.modelData.label
                                                                        color: prOpt.on ? wallpapers.settings.textColor : wallpapers.settings.secondaryTextColor
                                                                        font: wallpapers.settings.popupMicroFont
                                                                    }

                                                                    MouseArea {
                                                                        anchors.fill: parent
                                                                        cursorShape: Qt.PointingHandCursor
                                                                        onClicked: {
                                                                            if (pauseRow.modelData.key === "max") weGlobalCard.draftMax = prOpt.modelData.val
                                                                            else if (pauseRow.modelData.key === "full") weGlobalCard.draftFull = prOpt.modelData.val
                                                                            else if (pauseRow.modelData.key === "focus") weGlobalCard.draftFocus = prOpt.modelData.val
                                                                            else weGlobalCard.draftBat = prOpt.modelData.val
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

                                    // ═══════════════════════════════════════════════════
                                    // 3) ACCOUNTS & API KEYS
                                    // ═══════════════════════════════════════════════════
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        visible: window.settingsSubTab === "accounts"
                                        spacing: 12

                                        // Wallhaven API Key Card
                                        Rectangle {
                                            Layout.fillWidth: true
                                            implicitHeight: whCardCol.implicitHeight + 28
                                            radius: 12
                                            color: wallpapers.settings.cardColor
                                            border.width: 1
                                            border.color: wallpapers.settings.cardBorderColor

                                            ColumnLayout {
                                                id: whCardCol

                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.top: parent.top
                                                anchors.margins: 14
                                                spacing: 10

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 8

                                                    Text {
                                                        text: wallpapers.theme.icons.key
                                                        color: wallpapers.settings.accentColor
                                                        font.family: wallpapers.theme.iconFontFamily
                                                        font.pixelSize: 16 + wallpapers.theme.iconSizeAdjust
                                                    }

                                                    Text {
                                                        Layout.fillWidth: true
                                                        text: qsTr("Wallhaven API Key")
                                                        color: wallpapers.settings.textColor
                                                        font: wallpapers.settings.popupTitleFont
                                                    }

                                                    Rectangle {
                                                        Layout.preferredHeight: 22
                                                        Layout.preferredWidth: whConnTxt.implicitWidth + 14
                                                        radius: 11
                                                        color: wallpapers.whApiKey !== ""
                                                            ? Qt.alpha("#6CCB5F", 0.16)
                                                            : (wallpapers.dark ? Qt.alpha("#FFFFFF", 0.06) : Qt.alpha("#000000", 0.05))
                                                        border.width: 1
                                                        border.color: wallpapers.whApiKey !== ""
                                                            ? Qt.alpha("#6CCB5F", 0.45)
                                                            : wallpapers.settings.cardBorderColor
                                                        Text {
                                                            id: whConnTxt
                                                            anchors.centerIn: parent
                                                            text: wallpapers.whApiKey !== "" ? qsTr("● Connected") : qsTr("No key")
                                                            color: wallpapers.whApiKey !== "" ? "#6CCB5F" : wallpapers.settings.tertiaryTextColor
                                                            font: wallpapers.settings.popupMicroFont
                                                        }
                                                    }
                                                }

                                                Text {
                                                    Layout.fillWidth: true
                                                    wrapMode: Text.WordWrap
                                                    text: qsTr("Stored locally in AppData (never committed to GitHub). Unlocks NSFW purity and higher API rate limits.")
                                                    color: wallpapers.settings.secondaryTextColor
                                                    font: wallpapers.settings.popupMicroFont
                                                }

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 6

                                                    Rectangle {
                                                        Layout.fillWidth: true
                                                        Layout.preferredHeight: 32
                                                        radius: 8
                                                        color: wallpapers.dark ? Qt.alpha("#000000", 0.3) : Qt.alpha("#000000", 0.05)
                                                        border.width: 1
                                                        border.color: apiKeyInput.activeFocus ? wallpapers.settings.accentColor : wallpapers.settings.cardBorderColor

                                                        TextInput {
                                                            id: apiKeyInput

                                                            property bool revealed: false

                                                            anchors.fill: parent
                                                            anchors.leftMargin: 10
                                                            anchors.rightMargin: 10
                                                            verticalAlignment: Text.AlignVCenter
                                                            color: wallpapers.settings.textColor
                                                            font: wallpapers.settings.popupSmallFont
                                                            echoMode: revealed ? TextInput.Normal : TextInput.Password
                                                            text: wallpapers.whApiKey
                                                            selectByMouse: true
                                                            clip: true

                                                            Connections {
                                                                target: wallpapers
                                                                function onWhApiKeyChanged() {
                                                                    if (!apiKeyInput.activeFocus)
                                                                        apiKeyInput.text = wallpapers.whApiKey
                                                                }
                                                            }

                                                            Text {
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                visible: parent.text === ""
                                                                text: qsTr("Paste your wallhaven.cc API key")
                                                                color: wallpapers.settings.tertiaryTextColor
                                                                font: wallpapers.settings.popupSmallFont
                                                            }
                                                        }
                                                    }

                                                    ToolIconButton {
                                                        btnSize: 32
                                                        glyph: apiKeyInput.revealed ? wallpapers.theme.icons.eyeOff : wallpapers.theme.icons.eye
                                                        tip: apiKeyInput.revealed ? qsTr("Hide API key") : qsTr("Show API key")
                                                        onTapped: apiKeyInput.revealed = !apiKeyInput.revealed
                                                    }

                                                    ActionPill {
                                                        primary: true
                                                        label: qsTr("Save")
                                                        onTapped: {
                                                            wallpapers.whApiKey = apiKeyInput.text.trim()
                                                            wallpapers.saveWallhavenConfig()
                                                            wallpapers.fetchWallhaven(1, false)
                                                            wallpapers.showToast(qsTr("Saved Wallhaven API key"))
                                                        }
                                                    }
                                                }
                                            }
                                        }

                                        // Booru + Pawchive Account Cards
                                        MediaSettingsView {
                                            Layout.fillWidth: true
                                            media: mediaCtrl
                                        }
                                    }

                                    // ═══════════════════════════════════════════════════
                                    // 4) FOLDERS & STORAGE
                                    // ═══════════════════════════════════════════════════
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        visible: window.settingsSubTab === "storage"
                                        spacing: 12

                                        // Local Wallpaper Folders Card
                                        Rectangle {
                                            Layout.fillWidth: true
                                            implicitHeight: fldCardCol.implicitHeight + 28
                                            radius: 12
                                            color: wallpapers.settings.cardColor
                                            border.width: 1
                                            border.color: wallpapers.settings.cardBorderColor

                                            ColumnLayout {
                                                id: fldCardCol

                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.top: parent.top
                                                anchors.margins: 14
                                                spacing: 10

                                                RowLayout {
                                                    Layout.fillWidth: true

                                                    Text {
                                                        Layout.fillWidth: true
                                                        text: qsTr("Local Wallpaper Folders")
                                                        color: wallpapers.settings.textColor
                                                        font: wallpapers.settings.popupTitleFont
                                                    }

                                                    ActionPill {
                                                        implicitHeight: 28
                                                        label: qsTr("Add Folder")
                                                        glyph: wallpapers.theme.icons.add
                                                        onTapped: window.openAddFolderDialog("add")
                                                    }
                                                }

                                                Repeater {
                                                    model: wallpapers.folderMetaList

                                                    delegate: Rectangle {
                                                        id: fldRow

                                                        required property var modelData

                                                        Layout.fillWidth: true
                                                        Layout.preferredHeight: 46
                                                        radius: 8
                                                        color: wallpapers.dark ? Qt.alpha("#000000", 0.22) : Qt.alpha("#000000", 0.04)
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
                                                                font.pixelSize: 16 + wallpapers.theme.iconSizeAdjust
                                                            }

                                                            ColumnLayout {
                                                                Layout.fillWidth: true
                                                                spacing: 0

                                                                Text {
                                                                    text: `${fldRow.modelData.label} (${window.folderImageCounts[fldRow.modelData.id] || 0})`
                                                                    color: wallpapers.settings.textColor
                                                                    font: wallpapers.settings.popupSmallFont
                                                                }

                                                                Text {
                                                                    Layout.fillWidth: true
                                                                    text: fldRow.modelData.path
                                                                    color: wallpapers.settings.tertiaryTextColor
                                                                    font: wallpapers.settings.popupMicroFont
                                                                    elide: Text.ElideMiddle
                                                                }
                                                            }

                                                            ToolIconButton {
                                                                btnSize: 26
                                                                glyph: wallpapers.theme.icons.folderOpen
                                                                tip: qsTr("Open in Explorer")
                                                                onTapped: wallpapers.openInExplorer(fldRow.modelData.path)
                                                            }

                                                            ToolIconButton {
                                                                btnSize: 26
                                                                glyph: wallpapers.theme.icons.trash
                                                                tip: qsTr("Remove folder")
                                                                onTapped: wallpapers.removeFolder(fldRow.modelData.path)
                                                            }
                                                        }
                                                    }
                                                }

                                                ActionPill {
                                                    visible: wallpapers.removedFolders.length > 0
                                                    implicitHeight: 26
                                                    label: qsTr("Restore default folders")
                                                    onTapped: wallpapers.restoreDefaultFolders()
                                                }
                                            }
                                        }

                                        // Save & Download Destinations Card
                                        Rectangle {
                                            Layout.fillWidth: true
                                            implicitHeight: dstCardCol.implicitHeight + 28
                                            radius: 12
                                            color: wallpapers.settings.cardColor
                                            border.width: 1
                                            border.color: wallpapers.settings.cardBorderColor

                                            ColumnLayout {
                                                id: dstCardCol
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.top: parent.top
                                                anchors.margins: 14
                                                spacing: 12

                                                Text {
                                                    text: qsTr("Save & Download Destinations")
                                                    color: wallpapers.settings.textColor
                                                    font: wallpapers.settings.popupTitleFont
                                                }

                                                // Wallhaven save destination
                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 8

                                                    ColumnLayout {
                                                        Layout.fillWidth: true
                                                        Layout.minimumWidth: 0
                                                        spacing: 2

                                                        Text {
                                                            text: qsTr("Wallhaven Save Folder")
                                                            color: wallpapers.settings.tertiaryTextColor
                                                            font: wallpapers.settings.popupMicroFont
                                                        }

                                                        Text {
                                                            Layout.fillWidth: true
                                                            text: wallpapers.effectiveSaveFolder
                                                            color: wallpapers.settings.textColor
                                                            font: wallpapers.settings.popupSmallFont
                                                            elide: Text.ElideMiddle
                                                        }
                                                    }

                                                    ActionPill {
                                                        implicitHeight: 28
                                                        label: qsTr("Choose…")
                                                        onTapped: window.openAddFolderDialog("saveDir")
                                                    }

                                                    ActionPill {
                                                        implicitHeight: 28
                                                        label: qsTr("Open")
                                                        onTapped: wallpapers.openInExplorer(wallpapers.effectiveSaveFolder)
                                                    }
                                                }

                                                Rectangle {
                                                    Layout.fillWidth: true
                                                    Layout.preferredHeight: 1
                                                    color: wallpapers.settings.dividerColor
                                                }

                                                // Booru & Pawchive download folder
                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 8

                                                    ColumnLayout {
                                                        Layout.fillWidth: true
                                                        Layout.minimumWidth: 0
                                                        spacing: 2

                                                        Text {
                                                            text: qsTr("Booru & Pawchive Download Folder")
                                                            color: wallpapers.settings.tertiaryTextColor
                                                            font: wallpapers.settings.popupMicroFont
                                                        }

                                                        Text {
                                                            Layout.fillWidth: true
                                                            text: mediaCtrl.effectiveDownloadDir()
                                                            color: wallpapers.settings.textColor
                                                            font: wallpapers.settings.popupSmallFont
                                                            elide: Text.ElideMiddle
                                                        }
                                                    }

                                                    ActionPill {
                                                        implicitHeight: 28
                                                        label: qsTr("Choose…")
                                                        onTapped: window.openAddFolderDialog("mediaDlDir")
                                                    }

                                                    ActionPill {
                                                        implicitHeight: 28
                                                        label: qsTr("Open")
                                                        onTapped: mediaCtrl.openFolder(mediaCtrl.effectiveDownloadDir())
                                                    }
                                                }
                                            }
                                        }

                                        // Cache Management Card
                                        Rectangle {
                                            Layout.fillWidth: true
                                            implicitHeight: cacheCardCol.implicitHeight + 28
                                            radius: 12
                                            color: wallpapers.settings.cardColor
                                            border.width: 1
                                            border.color: wallpapers.settings.cardBorderColor

                                            RowLayout {
                                                id: cacheCardCol
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.top: parent.top
                                                anchors.margins: 14
                                                spacing: 12

                                                ColumnLayout {
                                                    Layout.fillWidth: true
                                                    Layout.minimumWidth: 0
                                                    spacing: 2

                                                    Text {
                                                        text: qsTr("Temporary Wallpaper Cache")
                                                        color: wallpapers.settings.textColor
                                                        font: wallpapers.settings.popupTitleFont
                                                    }

                                                    Text {
                                                        Layout.fillWidth: true
                                                        wrapMode: Text.WordWrap
                                                        text: qsTr("Auto-cleans temporary Set Wallpaper cache for Wallhaven, Booru & Pawchive (keeps only the active file).")
                                                        color: wallpapers.settings.secondaryTextColor
                                                        font: wallpapers.settings.popupMicroFont
                                                    }
                                                }

                                                ActionPill {
                                                    implicitHeight: 28
                                                    label: qsTr("Clear Cache")
                                                    glyph: wallpapers.theme.icons.trash
                                                    onTapped: {
                                                        wallpapers.pruneWallhavenCache("")
                                                        wallpapers.showToast(qsTr("Cleared temporary wallpaper cache"))
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // ── BOTTOM FOOTER BAR (rounded bottom corners inset inside surface border) ──
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.leftMargin: 1
                        Layout.rightMargin: 1
                        Layout.bottomMargin: 1
                        Layout.preferredHeight: 30
                        bottomLeftRadius: wallpapers.settings.popupRadius - 1
                        bottomRightRadius: wallpapers.settings.popupRadius - 1
                        color: wallpapers.dark ? Qt.alpha("#000000", 0.24) : Qt.alpha("#000000", 0.04)

                        Rectangle {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            height: 1
                            color: wallpapers.settings.dividerColor
                        }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 16
                            anchors.rightMargin: 16
                            spacing: 12

                            Text {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                elide: Text.ElideRight
                                text: {
                                    if (mediaCtrl.statusToast !== "")
                                        return mediaCtrl.statusToast
                                    if (wallpapers.whStatusToast !== "")
                                        return wallpapers.whStatusToast
                                    if (window.activeTab === "booru")
                                        return `${mediaCtrl.dbBaseUrl.replace(/^https?:\/\//, "")}${mediaCtrl.dbAutoDns ? " · Auto DNS" : ""}${mediaCtrl.dbLoggedIn ? " · @" + mediaCtrl.dbUsername : ""}`
                                    if (window.activeTab === "pawchive")
                                        return `pawchive.pw · ${mediaCtrl.pwLoggedIn ? "@" + mediaCtrl.pwUsername : "guest"}`
                                    if (window.activeTab === "wallhaven") {
                                        if (window.whHiddenView)
                                            return qsTr("Wallhaven · %1 hidden (not deleted from disk)").arg(window.whHiddenItems.length)
                                        return `${wallpapers.whSortLabel(wallpapers.whSorting)} · wallhaven.cc`
                                    }
                                    if (window.activeTab === "gallery") {
                                        if (window.galleryFilter === "__hidden__")
                                            return qsTr("Gallery · %1 hidden (not deleted from disk)").arg(window.galleryHiddenItems.length)
                                        return qsTr("Gallery · %1 local wallpapers").arg(window.localGalleryItems.length)
                                    }
                                    if (window.activeTab === "we") {
                                        if (wallpapers.weSubTab === "hidden")
                                            return qsTr("Wallpaper Engine · %1 hidden (not deleted from disk)").arg(window.weHiddenItems.length)
                                        if (wallpapers.weSubTab === "workshop") {
                                            if (wallpapers.weWsAuthorId !== "")
                                                return qsTr("Steam Workshop · Author: %1 · %2 wallpapers").arg(wallpapers.weWsAuthorName || wallpapers.weWsAuthorId).arg(wallpapers.formatNumber(wallpapers.weWsTotal))
                                            return qsTr("Steam Workshop · App 431960 · %1 results").arg(wallpapers.formatNumber(wallpapers.weWsTotal))
                                        }
                                        return wallpapers.weActive
                                            ? qsTr("Wallpaper Engine · Live Now")
                                            : qsTr("Wallpaper Engine · %1 live wallpapers").arg(window.allWeItems.length)
                                    }
                                    if (window.activeTab === "favorites")
                                        return qsTr("Favorites · %1 across Wallhaven, Gallery & Wallpaper Engine").arg(window.allFavoriteItems.length)
                                    if (window.settingsSubTab === "we")
                                        return qsTr("Settings · Wallpaper Engine performance, graphics & pause rules")
                                    if (window.settingsSubTab === "accounts")
                                        return qsTr("Settings · Wallhaven, Danbooru & Pawchive accounts")
                                    if (window.settingsSubTab === "storage")
                                        return qsTr("Settings · Local folders, download paths & cache")
                                    return qsTr("Settings · Matugen theme, transitions & window")
                                }
                                color: {
                                    if (mediaCtrl.statusToast !== "") {
                                        if (mediaCtrl.statusToastTone === "success")
                                            return mediaCtrl.settings.successColor
                                        if (mediaCtrl.statusToastTone === "error")
                                            return mediaCtrl.settings.criticalColor
                                        return wallpapers.settings.accentColor
                                    }
                                    return wallpapers.whStatusToast !== "" ? wallpapers.settings.accentColor : wallpapers.settings.tertiaryTextColor
                                }
                                font: wallpapers.settings.popupMicroFont
                            }

                            Row {
                                spacing: 12

                                Repeater {
                                    model: window.isMediaTab ? [
                                        { key: "Ctrl+F", desc: qsTr("search") },
                                        { key: "Mouse 4/5", desc: qsTr("back/fwd") },
                                        { key: "Space", desc: qsTr("play") },
                                        { key: "←/→", desc: qsTr("step") },
                                        { key: "Esc", desc: qsTr("close") }
                                    ] : [
                                        { key: "Arrows", desc: qsTr("browse") },
                                        { key: "Mouse 4/5", desc: qsTr("back/fwd") },
                                        { key: "Enter", desc: qsTr("set") },
                                        { key: "Ctrl+Click", desc: qsTr("multi") },
                                        { key: "F", desc: qsTr("fav") },
                                        { key: "S", desc: qsTr("save") },
                                        { key: "Space", desc: qsTr("full screen") },
                                        { key: "Esc", desc: qsTr("close") }
                                    ]

                                    delegate: Row {
                                        required property var modelData

                                        spacing: 4

                                        Text {
                                            text: modelData.key
                                            color: wallpapers.settings.secondaryTextColor
                                            font.family: wallpapers.settings.popupMicroFont.family
                                            font.pixelSize: 11
                                            font.weight: 700
                                            font.variableAxes: wallpapers.settings.popupMicroFont.variableAxes
                                        }

                                        Text {
                                            text: modelData.desc
                                            color: wallpapers.settings.tertiaryTextColor
                                            font: wallpapers.settings.popupMicroFont
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // ── FULL-SCREEN LIGHTBOX OVERLAY (Space) ──
                Rectangle {
                    anchors.fill: parent
                    radius: wallpapers.settings.popupRadius
                    color: Qt.alpha("#06070B", 0.94)
                    visible: window.fullScreenPreview && window.selectedItem !== null
                    z: 20

                    Image {
                        anchors.fill: parent
                        anchors.margins: 24
                        visible: window.fullScreenPreview && window.selectedItem !== null && !window.selectedItem.previewIsGif
                        source: !visible ? ""
                            : (window.selectedItem.kind === "wallhaven" || window.selectedItem.kind === "we_workshop")
                                ? (window.selectedItem.fullUrl || window.selectedItem.thumbUrl || "")
                                : wallpapers.pathToFileUrl(window.selectedItem.previewPath || window.selectedItem.path)
                        sourceSize: Qt.size(window.previewMaxDim, window.previewMaxDim)
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                        asynchronous: true
                    }

                    Loader {
                        anchors.fill: parent
                        anchors.margins: 24
                        active: window.visible && window.fullScreenPreview && window.selectedItem !== null && !!window.selectedItem.previewIsGif
                        sourceComponent: AnimatedImage {
                            anchors.fill: parent
                            source: window.selectedItem ? wallpapers.pathToFileUrl(window.selectedItem.previewPath || "") : ""
                            fillMode: Image.PreserveAspectFit
                            playing: true
                            smooth: true
                            asynchronous: true
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (window.closeContextMenu() || Date.now() - window.menuDismissedAt < 400)
                                return
                            window.fullScreenPreview = false
                        }
                    }

                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 18
                        height: 28
                        width: fsCaption.implicitWidth + 24
                        radius: 14
                        color: Qt.alpha("#0B0D14", 0.80)
                        border.width: 1
                        border.color: Qt.alpha("#FFFFFF", 0.16)

                        Text {
                            id: fsCaption

                            anchors.centerIn: parent
                            text: window.selectedItem
                                ? `${window.selectedItem.title}  ·  ${qsTr("← / → browse · Enter set · Space / Esc exit")}`
                                : ""
                            color: "#FFFFFF"
                            font: wallpapers.settings.popupMicroFont
                        }
                    }
                }

                // ── BOORU & PAWCHIVE FULL-POST LIGHTBOX OVERLAY ──
                MediaLightbox {
                    id: mediaLightbox
                    anchors.fill: parent
                    anchors.margins: 1
                    z: 25
                    media: mediaCtrl
                    ownerWindowTitle: window.title
                    onCloseRequested: {
                        mediaLightbox.open = false
                        keyScope.forceActiveFocus()
                    }
                    onNavigatePost: delta => window.stepMediaLightboxPost(delta)
                    onSearchDanbooruTag: (tag, mode) => {
                        mediaLightbox.open = false
                        window.applyBooruTag(tag, mode)
                    }
                    onOpenDanbooruPool: (poolId, poolName) => {
                        mediaLightbox.open = false
                        window.activeTab = "booru"
                        booruView.openPool({ id: poolId, name: poolName })
                    }
                    onOpenPawchiveCreator: (svc, cid, nm) => {
                        mediaLightbox.open = false
                        window.activeTab = "pawchive"
                        mediaCtrl.pwOpenCreator(svc, cid, nm)
                    }
                    onSearchPawchiveTag: tag => {
                        mediaLightbox.open = false
                        window.activeTab = "pawchive"
                        mediaCtrl.pwCloseCreator()
                        mediaCtrl.pwSubTab = "posts"
                        mediaCtrl.pwActiveTag = tag
                        mediaCtrl.pwFetchPosts(0, false)
                    }
                }

                // ── GLOBAL MOUSE BACK (XButton1) & FORWARD (XButton2) HANDLER ──
                // Sits above all content & lightbox while remaining completely transparent to Left/Right/Middle, Hover, Wheel, and Cursor
                Item {
                    anchors.fill: parent
                    z: 50

                    TapHandler {
                        acceptedButtons: Qt.BackButton | Qt.ForwardButton
                        gesturePolicy: TapHandler.ReleaseWithinBounds
                        dragThreshold: 9999
                        onTapped: (eventPoint, button) => {
                            if (button === Qt.BackButton)
                                window.navigateBack()
                            else if (button === Qt.ForwardButton)
                                window.navigateForward()
                            keyScope.forceActiveFocus()
                        }
                    }

                }
            }
        }

        // ── RIGHT-CLICK ITEM CONTEXT MENU ──
        Component {
            id: itemMenuComponent

            Window {
                id: ctxMenu

                required property var item
                required property int screens
                required property point position
                required property rect area

                flags: Qt.Popup | Qt.FramelessWindowHint | Qt.NoDropShadowWindowHint
                color: "transparent"
                width: Math.max(wallpapers.settings.menuWidth, 252)
                height: ctxCol.implicitHeight + 12
                x: Math.min(Math.max(position.x, area.x + 6), area.x + area.width - width - 6)
                y: Math.min(Math.max(position.y, area.y + 6), area.y + area.height - height - 6)

                Component.onCompleted: {
                    visible = true
                    requestActivate()
                }
                onActiveChanged: if (!active) close()
                Shortcut {
                    sequence: "Escape"
                    context: Qt.WindowShortcut
                    onActivated: ctxMenu.close()
                }
                onVisibleChanged: {
                    if (visible) return
                    if (window.menu === ctxMenu)
                        window.menu = null
                    if (window.visible && !window.closing)
                        keyScope.forceActiveFocus()
                    destroy()
                }

                Rectangle {
                    anchors.fill: parent
                    radius: wallpapers.settings.menuRadius
                    color: wallpapers.settings.menuColor
                    border.width: 1
                    border.color: wallpapers.settings.menuBorderColor

                    // Clicks on menu padding/gaps (not on a row) dismiss the menu
                    MouseArea {
                        anchors.fill: parent
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        onClicked: ctxMenu.close()
                    }

                    Column {
                        id: ctxCol

                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 6
                        spacing: 2

                        CtxRow {
                            label: ctxMenu.item.kind === "we" ? qsTr("Apply Live Wallpaper")
                                : ctxMenu.item.kind === "we_workshop"
                                    ? (wallpapers.findInstalledWeByWorkshopId(ctxMenu.item.wsId) !== null ? qsTr("Apply Live Wallpaper") : qsTr("Subscribe & Apply"))
                                : qsTr("Set Wallpaper")
                            glyph: wallpapers.theme.icons.check
                            onChosen: {
                                ctxMenu.close()
                                window.applyItem(ctxMenu.item, -1)
                            }
                        }

                        CtxRow {
                            visible: ctxMenu.item.kind === "we_workshop" && !wallpapers.weWorkshopState(ctxMenu.item.wsId).subscribed
                            label: qsTr("Subscribe on Steam")
                            glyph: wallpapers.theme.icons.download
                            onChosen: {
                                ctxMenu.close()
                                wallpapers.subscribeWeWorkshop(ctxMenu.item.wsId, false)
                            }
                        }

                        CtxRow {
                            visible: (ctxMenu.item.kind === "we" && ctxMenu.item.weSource === "workshop" && (ctxMenu.item.workshopId || "") !== "")
                                || (ctxMenu.item.kind === "we_workshop" && wallpapers.weWorkshopState(ctxMenu.item.wsId).subscribed)
                            label: qsTr("Unsubscribe")
                            glyph: wallpapers.theme.icons.trash
                            danger: true
                            onChosen: {
                                ctxMenu.close()
                                const wid = ctxMenu.item.kind === "we_workshop" ? ctxMenu.item.wsId : ctxMenu.item.workshopId
                                wallpapers.unsubscribeWeWorkshop(wid)
                            }
                        }

                        CtxRow {
                            visible: ctxMenu.item.kind === "we" || (ctxMenu.item.kind === "we_workshop" && wallpapers.findInstalledWeByWorkshopId(ctxMenu.item.wsId) !== null)
                            label: qsTr("Wallpaper Settings")
                            glyph: wallpapers.theme.icons.controlCenter
                            onChosen: {
                                ctxMenu.close()
                                window.selectedId = ctxMenu.item.id
                                if (!window.weSettingsOpen)
                                    window.toggleWeSettingsDrawer()
                            }
                        }

                        CtxRow {
                            readonly property var ctxAuthor: wallpapers.lookupWeAuthor(ctxMenu.item)
                            visible: ctxAuthor !== null && (ctxAuthor.authorSteamId !== "" || ctxAuthor.wsId !== "")
                            label: {
                                const a = ctxAuthor
                                if (!a) return ""
                                if (a.authorName !== "" && a.authorCount > 0)
                                    return qsTr("Browse all by %1 (%2)").arg(a.authorName).arg(wallpapers.formatNumber(a.authorCount))
                                if (a.authorName !== "")
                                    return qsTr("Browse all by %1").arg(a.authorName)
                                return qsTr("Browse all by Author")
                            }
                            glyph: wallpapers.theme.icons.profile
                            onChosen: {
                                const a = ctxAuthor
                                ctxMenu.close()
                                if (!a) return
                                if (a.authorSteamId !== "")
                                    window.browseWeAuthor(a.authorSteamId, a.authorName)
                                else if (a.wsId !== "")
                                    wallpapers.fetchWeAuthorInfo("", a.wsId, true)
                            }
                        }

                        CtxRow {
                            readonly property var ctxFavAuth: wallpapers.lookupWeAuthor(ctxMenu.item)
                            readonly property bool isFavAuth: ctxFavAuth !== null && ctxFavAuth.authorSteamId !== "" && wallpapers.isFavoriteAuthor(ctxFavAuth.authorSteamId)
                            visible: ctxFavAuth !== null && (ctxFavAuth.authorSteamId !== "" || ctxFavAuth.wsId !== "")
                            label: {
                                const a = ctxFavAuth
                                const nm = (a && a.authorName) ? a.authorName : qsTr("Author")
                                return isFavAuth ? qsTr("Unfavorite Author %1").arg(nm) : qsTr("Favorite Author %1").arg(nm)
                            }
                            glyph: wallpapers.theme.icons.star
                            onChosen: {
                                const a = ctxFavAuth
                                ctxMenu.close()
                                if (!a) return
                                if (a.authorSteamId !== "")
                                    wallpapers.toggleFavoriteAuthor(a.authorSteamId, a.authorName || "", a.authorCount)
                                else if (a.wsId !== "")
                                    wallpapers.fetchWeAuthorAndFavorite(a.wsId)
                            }
                        }

                        CtxRow {
                            visible: ctxMenu.item.kind === "we_workshop"
                            label: qsTr("Open on Steam Workshop")
                            glyph: wallpapers.theme.icons.globe
                            onChosen: {
                                ctxMenu.close()
                                if (ctxMenu.item.url) Qt.openUrlExternally(ctxMenu.item.url)
                            }
                        }

                        Repeater {
                            model: ctxMenu.screens > 1 ? ctxMenu.screens : 0

                            delegate: CtxRow {
                                required property int index

                                label: qsTr("Set on Display %1").arg(index + 1)
                                glyph: wallpapers.theme.icons.wallpaper
                                onChosen: {
                                    ctxMenu.close()
                                    window.applyItem(ctxMenu.item, index)
                                }
                            }
                        }

                        CtxRow {
                            readonly property string ctxUp: wallpapers.whUploaderOf(ctxMenu.item)
                            visible: ctxUp !== ""
                            label: {
                                const cnt = wallpapers.whUploaderCount(ctxUp)
                                return cnt > 0
                                    ? qsTr("Browse all by @%1 (%2)").arg(ctxUp).arg(wallpapers.formatNumber(cnt))
                                    : qsTr("Browse all by @%1").arg(ctxUp)
                            }
                            glyph: wallpapers.theme.icons.profile
                            onChosen: {
                                const u = ctxUp
                                ctxMenu.close()
                                if (u !== "")
                                    window.browseWhUploader(u)
                            }
                        }

                        CtxRow {
                            readonly property string ctxUpFav: wallpapers.whUploaderOf(ctxMenu.item)
                            readonly property bool isFavUp: ctxUpFav !== "" && wallpapers.isFavoriteUploader(ctxUpFav)
                            visible: ctxUpFav !== ""
                            label: isFavUp ? qsTr("Unfavorite Uploader @%1").arg(ctxUpFav) : qsTr("Favorite Uploader @%1").arg(ctxUpFav)
                            glyph: wallpapers.theme.icons.star
                            onChosen: {
                                const u = ctxUpFav
                                ctxMenu.close()
                                if (u !== "")
                                    wallpapers.toggleFavoriteUploader(u, -1)
                            }
                        }

                        CtxRow {
                            visible: ctxMenu.item.kind === "wallhaven"
                            label: qsTr("Save to Gallery")
                            glyph: wallpapers.theme.icons.download
                            onChosen: {
                                ctxMenu.close()
                                wallpapers.downloadWallhaven(ctxMenu.item, "save", -1)
                            }
                        }

                        CtxRow {
                            visible: ctxMenu.item.kind === "wallhaven"
                            label: qsTr("More like this")
                            glyph: wallpapers.theme.icons.search
                            onChosen: {
                                ctxMenu.close()
                                window.searchWallhavenQuery("like:" + ctxMenu.item.whId)
                            }
                        }

                        CtxRow {
                            visible: ctxMenu.item.kind === "wallhaven"
                            label: qsTr("Open on wallhaven.cc")
                            glyph: wallpapers.theme.icons.globe
                            onChosen: {
                                ctxMenu.close()
                                if (ctxMenu.item.url) Qt.openUrlExternally(ctxMenu.item.url)
                            }
                        }

                        CtxRow {
                            visible: !window.inHiddenView
                            label: wallpapers.isFavoriteItem(ctxMenu.item) ? qsTr("Remove Favorite") : qsTr("Add to Favorites")
                            glyph: wallpapers.theme.icons.star
                            onChosen: {
                                ctxMenu.close()
                                wallpapers.toggleFavoriteItem(ctxMenu.item)
                            }
                        }

                        CtxRow {
                            visible: ctxMenu.item.kind !== "wallhaven" && ctxMenu.item.kind !== "we_workshop" && (ctxMenu.item.openDir || "") !== ""
                            label: qsTr("Open in Explorer")
                            glyph: wallpapers.theme.icons.folderOpen
                            onChosen: {
                                ctxMenu.close()
                                wallpapers.openInExplorer(ctxMenu.item.openDir)
                            }
                        }

                        CtxRow {
                            label: window.isMultiSelected(ctxMenu.item.id) ? qsTr("Deselect") : qsTr("Select Multiple")
                            glyph: wallpapers.theme.icons.check
                            onChosen: {
                                ctxMenu.close()
                                window.toggleMultiSelectId(ctxMenu.item.id)
                            }
                        }

                        CtxRow {
                            label: window.inHiddenView ? qsTr("Restore Wallpaper") : qsTr("Hide Wallpaper")
                            glyph: window.inHiddenView ? wallpapers.theme.icons.eye : wallpapers.theme.icons.eyeOff
                            onChosen: {
                                ctxMenu.close()
                                if (window.inHiddenView)
                                    wallpapers.unhideItem(ctxMenu.item.id)
                                else
                                    wallpapers.hideItem(ctxMenu.item)
                            }
                        }
                    }
                }
            }
        }

        // ── RIGHT-CLICK FOLDER PILL CONTEXT MENU ──
        Component {
            id: folderMenuComponent

            Window {
                id: fldMenu

                required property string folderPath
                required property string folderId
                required property point position
                required property rect area

                flags: Qt.Popup | Qt.FramelessWindowHint | Qt.NoDropShadowWindowHint
                color: "transparent"
                width: 196
                height: fldCtxCol.implicitHeight + 12
                x: Math.min(Math.max(position.x, area.x + 6), area.x + area.width - width - 6)
                y: Math.min(Math.max(position.y, area.y + 6), area.y + area.height - height - 6)

                Component.onCompleted: {
                    visible = true
                    requestActivate()
                }
                onActiveChanged: if (!active) close()
                Shortcut {
                    sequence: "Escape"
                    context: Qt.WindowShortcut
                    onActivated: fldMenu.close()
                }
                onVisibleChanged: {
                    if (visible) return
                    if (window.menu === fldMenu)
                        window.menu = null
                    if (window.visible && !window.closing)
                        keyScope.forceActiveFocus()
                    destroy()
                }

                Rectangle {
                    anchors.fill: parent
                    radius: wallpapers.settings.menuRadius
                    color: wallpapers.settings.menuColor
                    border.width: 1
                    border.color: wallpapers.settings.menuBorderColor

                    // Clicks on menu padding/gaps (not on a row) dismiss the menu
                    MouseArea {
                        anchors.fill: parent
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        onClicked: fldMenu.close()
                    }

                    Column {
                        id: fldCtxCol

                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 6
                        spacing: 2

                        Rectangle {
                            width: fldCtxCol.width
                            height: 30
                            radius: 6
                            color: openDirHover.containsMouse ? wallpapers.settings.hoverColor : "transparent"

                            Row {
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                anchors.leftMargin: 10
                                spacing: 8

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: wallpapers.theme.icons.folderOpen
                                    color: wallpapers.settings.secondaryTextColor
                                    font.family: wallpapers.theme.iconFontFamily
                                    font.pixelSize: 13 + wallpapers.theme.iconSizeAdjust
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: qsTr("Open in Explorer")
                                    color: wallpapers.settings.menuTextColor
                                    font: wallpapers.settings.menuFont
                                }
                            }

                            MouseArea {
                                id: openDirHover

                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    fldMenu.close()
                                    wallpapers.openInExplorer(fldMenu.folderPath)
                                }
                            }
                        }

                        Rectangle {
                            width: fldCtxCol.width
                            height: 30
                            radius: 6
                            color: rmDirHover.containsMouse ? wallpapers.settings.hoverColor : "transparent"

                            Row {
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                anchors.leftMargin: 10
                                spacing: 8

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: wallpapers.theme.icons.trash
                                    color: wallpapers.theme.colors.critical
                                    font.family: wallpapers.theme.iconFontFamily
                                    font.pixelSize: 13 + wallpapers.theme.iconSizeAdjust
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: qsTr("Remove Folder")
                                    color: wallpapers.theme.colors.critical
                                    font: wallpapers.settings.menuFont
                                }
                            }

                            MouseArea {
                                id: rmDirHover

                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    fldMenu.close()
                                    if (window.galleryFilter === fldMenu.folderId)
                                        window.galleryFilter = "__all__"
                                    wallpapers.removeFolder(fldMenu.folderPath)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
