pragma ComponentBehavior: Bound

import QtQuick
import Yasb
import Yasb.Common
import Yasb.Themes

// Embedded controller for Booru (Danbooru) and Pawchive (pawchive.pw) inside Wallpapers.
// The native C# bridge and loopback media relay stay completely idle until the user opens
// the Booru or Pawchive tab, and auto-stop shortly after the Wallpapers window closes.
Item {
    id: media

    component Settings: QtObject {
        required property Theme theme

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
        property color successColor: theme.colors.success
        property color criticalColor: theme.colors.critical
        property color popupColor: theme.dark ? Qt.rgba(0.035, 0.04, 0.06, 0.82) : Qt.rgba(0.95, 0.96, 0.98, 0.88)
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
        popupTitleFont.pixelSize: 15
        popupTitleFont.weight: 750
        popupTitleFont.variableAxes: theme.popup.font.variableAxes
    }

    required property Theme theme
    property bool hostVisible: false
    readonly property Settings settings: Settings { theme: media.theme }
    readonly property bool dark: theme.dark

    implicitWidth: 0
    implicitHeight: 0
    visible: false

    // Native C# bridge path & on-demand loopback media relay (Auto DoH + clean UA + MFPlay video/audio)
    property string bridgePath: ""
    property bool bridgeBuilding: false
    property string bridgeError: ""
    property var pendingAfterBridge: []
    property int relayPort: 0
    property string relayToken: ""
    property int relayRev: 0
    property bool statusSyncedOnce: false

    // Preserve %LOCALAPPDATA%\YASB\data\MediaBrowser\state.json so existing hidden lists,
    // blacklist, download folder, and preferences stay intact seamlessly.
    readonly property string statePath: {
        const p = FileStore.resolve("%LOCALAPPDATA%\\YASB\\data\\MediaBrowser\\state.json")
        return p && p !== "" ? p : ""
    }

    property string activeSource: "danbooru" // "pawchive" | "danbooru"
    property string downloadDir: ""
    property string wallpaperCacheDir: ""
    property string statusToast: ""
    property string statusToastTone: "info" // "info" | "success" | "error"

    // ── Pawchive State ──
    property bool pwLoggedIn: false
    property string pwUsername: ""
    property bool pwAuthBusy: false
    property string pwAuthError: ""
    property string pwSubTab: "popular" // "posts" | "popular" | "creators" | "tags" | "favorites" | "hidden"
    property string pwLoadedFeedTab: "" // tracks whether pwItems holds "posts" or "popular"
    property int pwFeedResetRev: 0
    property string pwFavSubTab: "creators" // "creators" | "posts"
    property string pwQuery: ""
    property string pwActiveTag: ""
    property string pwServiceFilter: "" // "" | "patreon" | "fanbox" | "subscribestar"
    property string pwPopPeriod: "recent" // "recent" | "day" | "week" | "month"
    property string pwPopDate: ""
    property string pwPopResolvedDate: ""
    property string pwPopPrevDate: ""
    property string pwPopNextDate: ""
    property string pwPopLabel: ""
    property string pwCreatorSort: "favorited" // "favorited" | "updated" | "indexed" | "name" | "service"
    property string pwCreatorOrder: "desc"
    property var pwItems: []
    property int pwOffset: 0
    property bool pwHasMore: false
    property bool pwLoading: false
    property string pwError: ""
    property var pwCreators: []
    property int pwCreatorsPage: 1
    property int pwCreatorsTotal: 0
    property bool pwCreatorsHasMore: false
    property bool pwCreatorsLoading: false
    property var pwTags: []
    property bool pwTagsLoading: false
    // Pawchive Account Favorites (synced with pawchive.pw account)
    property var pwFavCreators: []
    property var pwFavCreatorMap: ({})
    property var pwFavPosts: []
    property var pwFavPostMap: ({})
    property int pwFavRev: 0
    // Pawchive Hidden Creators (persisted locally: [{key, id, service, name, iconUrl}])
    property var pwHiddenCreators: []
    property var pwHiddenCreatorMap: ({})
    property int pwHiddenRev: 0
    // Pawchive Active Creator Profile
    property var pwProfile: null
    property var pwProfileTags: []
    property var pwProfileLinks: []
    property var pwProfileAnnouncements: []
    property var pwProfileFancards: []
    property var pwProfilePosts: []
    property int pwProfileOffset: 0
    property bool pwProfileHasMore: false
    property string pwProfileQuery: ""
    property string pwProfileTag: ""
    property string pwProfileSubTab: "posts" // "posts" | "announcements" | "links" | "fancards"
    property bool pwProfileLoading: false
    property var pwFavQueue: []
    property bool pwFavBusy: false
    property var dbFavQueue: []
    property bool dbFavBusy: false
    property var dbVoteQueue: []
    property bool dbVoteBusy: false
    // Pawchive Hash Lookup results
    property var pwHashResults: []
    property string pwHashSearched: ""
    property bool pwHashLoading: false
    // Pawchive Post Detail for Lightbox
    property var pwDetailPost: null
    property bool pwDetailLoading: false
    property int pwReqId: 0
    property int pwDetailReqId: 0
    property var pwReqMeta: ({})
    property var pwPendingFeed: null
    property var pwPendingCreators: null
    property var pwPendingTags: null
    property var pwPendingProfile: null
    property var pwPendingProfilePosts: null

    // ── Booru (Danbooru) State ──
    property bool dbLoggedIn: false
    property string dbUsername: ""
    property string dbLevelString: ""
    property int dbFavCountTotal: 0
    property string dbBaseUrl: "https://danbooru.donmai.us"
    property string dbProxy: ""
    property bool dbAutoDns: true
    property bool dbAuthBusy: false
    property string dbAuthError: ""
    property string dbSubTab: "posts" // "posts" | "popular" | "pools" | "artists" | "favorites" | "hidden"
    property string dbQuery: ""
    property string dbRatingMask: "1100" // 4-bit: g, s, q, e
    property string dbSort: "rank" // "newest" | "score" | "favcount" | "rank" | "upvotes" | "random" | "landscape" | "portrait" | "filesize"
    property string dbMediaFilter: "all" // "all" | "image" | "gif" | "video"
    property string dbPopKind: "popular" // "popular" | "curated" | "viewed"
    property string dbPopScale: "day" // "day" | "week" | "month"
    property string dbPopDate: ""
    property var dbItems: []
    property int dbPage: 1
    property bool dbHasMore: false
    property bool dbLoading: false
    property string dbError: ""
    property int dbFeedResetRev: 0
    property var dbPools: []
    property int dbPoolsPage: 1
    property bool dbPoolsHasMore: false
    property bool dbPoolsLoading: false
    property var dbActivePool: null // { id, name, postCount }
    property var dbArtists: []
    property int dbArtistsPage: 1
    property bool dbArtistsHasMore: false
    property bool dbArtistsLoading: false
    property string dbActiveArtist: ""
    property var dbFavGroups: []
    property string dbActiveFavGroupId: ""
    property var dbSavedSearches: []
    property var dbAutocomplete: []
    // Booru Account & Local Favorites / Votes / Blacklist / Hidden Artists
    property var dbFavPostMap: ({})
    property var dbVotedMap: ({})
    property var dbFavArtists: []
    property var dbHiddenArtists: []
    property var dbHiddenArtistMap: ({})
    property bool dbBlacklistEnabled: true
    property string dbAccountBlacklist: ""
    property string dbLocalBlacklist: ""
    property int dbStateRev: 0
    // Booru Post Detail & Wiki
    property var dbDetailPost: null
    property bool dbDetailLoading: false
    property var dbWikiData: null
    property bool dbWikiLoading: false
    property int dbReqId: 0
    property int dbDetailReqId: 0
    property string dbDetailTargetId: ""
    property string dbDetailPendingId: ""
    property int dbDetailPendingReqId: 0
    property string pwDetailTargetKey: ""
    property var pwDetailPending: null
    property var dbReqMeta: ({})
    property var dbPendingFeed: null
    property var dbPendingPools: null
    property var dbPendingArtists: null

    // Download / Wallpaper status & multi-attachment batch queue
    property bool downloadingFile: false
    property var dlQueue: []
    property string dlActiveUrl: ""
    property bool dlActiveIsWallpaper: false
    property string dlActiveBatchKey: ""
    property var dlBatchFailed: ({})
    property int dlStateRev: 0

    signal lightboxRequested(string source, var item)
    signal applyWallpaperRequested(string filePath)
    signal downloadCompleted(string url, bool ok, bool isWallpaper, string batchKey)
    signal downloadBatchCompleted(string batchKey, bool ok)

    // ── Helpers ──

    function toJsArray(val: var): var {
        if (!val)
            return []
        const out = []
        if (Array.isArray(val)) {
            for (let i = 0; i < val.length; i++)
                out.push(val[i])
            return out
        }
        if (typeof val.length === "number") {
            for (let i = 0; i < val.length; i++)
                out.push(val[i])
            return out
        }
        return out
    }

    function clonePlain(obj: var): var {
        if (!obj || typeof obj !== "object")
            return obj
        try {
            return JSON.parse(JSON.stringify(obj))
        } catch (e) {
            const copy = {}
            const keys = Object.keys(obj)
            for (let i = 0; i < keys.length; i++)
                copy[keys[i]] = obj[keys[i]]
            return copy
        }
    }

    function cloneItems(rawList: var): var {
        const arr = toJsArray(rawList)
        const out = []
        for (let i = 0; i < arr.length; i++) {
            if (arr[i])
                out.push(clonePlain(arr[i]))
        }
        return out
    }

    function toBase64Utf8(str: string): string {
        const s = String(str || "")
        if (s === "")
            return ""
        const utf8 = unescape(encodeURIComponent(s))
        const chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
        let out = ""
        for (let i = 0; i < utf8.length; i += 3) {
            const c1 = utf8.charCodeAt(i)
            const has2 = (i + 1) < utf8.length
            const has3 = (i + 2) < utf8.length
            const c2 = has2 ? utf8.charCodeAt(i + 1) : 0
            const c3 = has3 ? utf8.charCodeAt(i + 2) : 0
            const n = (c1 << 16) | (c2 << 8) | c3
            out += chars[(n >> 18) & 63]
                + chars[(n >> 12) & 63]
                + (has2 ? chars[(n >> 6) & 63] : "=")
                + (has3 ? chars[n & 63] : "=")
        }
        return "b64:" + out
    }

    function toBase64UrlUtf8(str: string): string {
        const b = toBase64Utf8(str)
        if (!b || !b.startsWith("b64:"))
            return ""
        return b.substring(4).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "")
    }

    function urlNeedsRelay(rawUrl: string): bool {
        const s = String(rawUrl || "").trim()
        if (!s || (!s.startsWith("https://") && !s.startsWith("http://")))
            return false
        const m = s.match(/^https?:\/\/([^\/:?#]+)/i)
        if (!m || !m[1])
            return false
        const host = m[1].toLowerCase()
        if (host === "127.0.0.1" || host === "localhost")
            return false
        if (/^n\d+\.pawchive\.pw$/.test(host))
            return true
        if (host === "donmai.us" || host.endsWith(".donmai.us")
            || host === "aibooru.online" || host.endsWith(".aibooru.online")
            || host === "gelbooru.com" || host.endsWith(".gelbooru.com")
            || host === "yande.re" || host.endsWith(".yande.re")
            || host === "konachan.com" || host.endsWith(".konachan.com"))
            return true
        const baseM = String(dbBaseUrl || "").match(/^https?:\/\/([^\/:?#]+)/i)
        if (baseM && baseM[1] && host === baseM[1].toLowerCase())
            return true
        return false
    }

    function mediaUrl(rawUrl: string): string {
        void relayRev
        const s = String(rawUrl || "").trim()
        if (s === "")
            return ""
        if (!urlNeedsRelay(s))
            return s
        if (relayPort <= 0 || relayToken === "")
            return ""
        return "http://127.0.0.1:" + relayPort + "/img?t=" + relayToken + "&u=" + toBase64UrlUtf8(s)
    }

    function ensureRelay() {
        relayIdleStopTimer.stop()
        if (relayPort > 0 && relayToken !== "")
            return
        ensureBridge(() => {
            if (relayStartProc.running)
                return
            relayStartProc.command = [bridgePath, "relay-start"]
            relayStartProc.run()
        })
    }

    function scheduleRelayStop() {
        if (relayPort > 0)
            relayIdleStopTimer.restart()
    }

    function cancelRelayStop() {
        relayIdleStopTimer.stop()
    }

    function stopRelayNow() {
        relayIdleStopTimer.stop()
        if (bridgePath === "" || relayPort <= 0) {
            relayPort = 0
            relayToken = ""
            relayRev++
            return
        }
        relayPort = 0
        relayToken = ""
        relayRev++
        if (!relayStopProc.running) {
            relayStopProc.command = [bridgePath, "relay-stop"]
            relayStopProc.run()
        }
    }

    // Lazily initializes bridge, relay, account status, and initial feed when entering Booru / Pawchive
    function activateTab(tab: string) {
        activeSource = (tab === "pawchive") ? "pawchive" : "danbooru"
        cancelRelayStop()
        ensureBridge(() => {
            ensureRelay()
            if (!statusSyncedOnce) {
                statusSyncedOnce = true
                pwSyncStatus()
                dbSyncStatus()
            }
            if (tab === "booru") {
                if (dbSubTab === "popular" && dbItems.length === 0 && !dbLoading) dbFetchPopular()
                else if (dbSubTab === "pools" && dbPools.length === 0 && !dbPoolsLoading) dbFetchPools(dbQuery, 1, false)
                else if (dbSubTab === "artists" && dbArtists.length === 0 && !dbArtistsLoading) dbFetchArtists(dbQuery, 1, false)
                else if (dbSubTab === "posts" && dbItems.length === 0 && !dbLoading) dbFetchPosts(1, false)
            } else if (tab === "pawchive") {
                if (pwSubTab === "creators" && pwCreators.length === 0 && !pwCreatorsLoading) pwFetchCreators(1, false, false)
                else if (pwSubTab === "tags" && pwTags.length === 0 && !pwTagsLoading) pwFetchTags(pwQuery)
                else if (pwSubTab === "posts" && pwItems.length === 0 && !pwLoading) pwFetchPosts(0, false)
                else if (pwSubTab === "popular" && pwItems.length === 0 && !pwLoading) pwFetchPopular(0, false)
            }
        })
    }

    function widgetFile(name: string): string {
        const url = Qt.resolvedUrl(name).toString()
        return decodeURIComponent(url.replace(/^file:\/{2,3}/, "").replace(/\//g, "\\"))
    }

    function effectiveDownloadDir(): string {
        if (downloadDir !== "")
            return downloadDir
        const pics = FileStore.resolve("%USERPROFILE%\\Pictures\\MatterMedia")
        return pics || FileStore.resolve("%LOCALAPPDATA%\\YASB\\data\\MediaBrowser\\downloads")
    }

    function effectiveWallpaperCacheDir(): string {
        if (wallpaperCacheDir !== "")
            return wallpaperCacheDir
        const fallback = FileStore.resolve("%LOCALAPPDATA%\\YASB\\data\\Wallpapers\\wallhaven_cache")
        return fallback || effectiveDownloadDir()
    }

    function showToast(msg: string) {
        showToastStyled(msg, "info")
    }

    function showToastStyled(msg: string, tone: string) {
        statusToast = msg
        statusToastTone = tone || "info"
        toastTimer.interval = (statusToastTone === "success" || statusToastTone === "error") ? 4200 : 3000
        toastTimer.restart()
    }

    function formatNumber(n: real): string {
        const num = Number(n) || 0
        if (num >= 1000000) return (num / 1000000).toFixed(1) + "M"
        if (num >= 1000) return (num / 1000).toFixed(1) + "K"
        return `${Math.round(num)}`
    }

    function formatBytes(bytes: real): string {
        const b = Number(bytes) || 0
        if (b <= 0) return ""
        if (b >= 1048576) return (b / 1048576).toFixed(1) + " MB"
        if (b >= 1024) return Math.round(b / 1024) + " KB"
        return `${Math.round(b)} B`
    }

    function formatDateShort(iso: string): string {
        const s = String(iso || "").trim()
        if (s.length >= 10)
            return s.substring(0, 10)
        return s
    }

    function formatServiceLabel(svc: string): string {
        const s = String(svc || "").toLowerCase()
        if (s === "patreon") return "Patreon"
        if (s === "fanbox") return "Fanbox"
        if (s === "subscribestar") return "SubscribeStar"
        if (s === "gumroad") return "Gumroad"
        if (s === "fantia") return "Fantia"
        return s ? (s.charAt(0).toUpperCase() + s.slice(1)) : ""
    }

    function serviceColor(svc: string): color {
        const s = String(svc || "").toLowerCase()
        if (s === "patreon") return "#FF424D"
        if (s === "fanbox") return "#38BDF8"
        if (s === "subscribestar") return "#34D399"
        return settings.accentColor
    }

    function openExternal(url: string) {
        if (url && url !== "")
            Qt.openUrlExternally(url)
    }

    function openFolder(dirPath: string) {
        if (!dirPath)
            return
        explorerProc.command = ["explorer.exe", dirPath]
        explorerProc.run()
    }

    // ── Persistence ──

    function rebuildHiddenMaps() {
        const pm = {}
        for (const c of (pwHiddenCreators || [])) {
            if (c && c.key)
                pm[String(c.key).toLowerCase()] = true
        }
        pwHiddenCreatorMap = pm
        pwHiddenRev++

        const dm = {}
        for (const a of (dbHiddenArtists || [])) {
            const k = String(a || "").trim().toLowerCase()
            if (k !== "")
                dm[k] = true
        }
        dbHiddenArtistMap = dm
        dbStateRev++
    }

    function rebuildPwFavMaps() {
        const cm = {}
        for (const c of (pwFavCreators || [])) {
            if (c && c.key)
                cm[String(c.key).toLowerCase()] = true
        }
        pwFavCreatorMap = cm
        const pm = {}
        for (const p of (pwFavPosts || [])) {
            if (p && p.key)
                pm[String(p.key).toLowerCase()] = true
        }
        pwFavPostMap = pm
        pwFavRev++
    }

    function loadState() {
        try {
            if (statePath === "")
                return
            const raw = FileStore.read(statePath)
            if (!raw)
                return
            const d = JSON.parse(raw)
            if (!d || typeof d !== "object")
                return
            if (d.activeSource === "pawchive" || d.activeSource === "danbooru")
                activeSource = d.activeSource
            if (typeof d.downloadDir === "string")
                downloadDir = d.downloadDir.trim()
            if (Array.isArray(d.pwHiddenCreators))
                pwHiddenCreators = d.pwHiddenCreators
            if (Array.isArray(d.dbHiddenArtists))
                dbHiddenArtists = d.dbHiddenArtists
            if (Array.isArray(d.dbFavArtists))
                dbFavArtists = d.dbFavArtists
            if (typeof d.dbBlacklistEnabled === "boolean")
                dbBlacklistEnabled = d.dbBlacklistEnabled
            if (typeof d.dbLocalBlacklist === "string")
                dbLocalBlacklist = d.dbLocalBlacklist
            if (typeof d.dbRatingMask === "string" && /^[01]{4}$/.test(d.dbRatingMask) && d.dbRatingMask !== "0000")
                dbRatingMask = d.dbRatingMask
            const allowedSorts = ["newest", "score", "favcount", "rank", "upvotes", "random", "landscape", "portrait", "filesize"]
            if (typeof d.dbSort === "string" && allowedSorts.indexOf(d.dbSort) >= 0)
                dbSort = d.dbSort
            rebuildHiddenMaps()
        } catch (e) {}
    }

    function saveState() {
        try {
            if (statePath === "")
                return
            FileStore.write(statePath, JSON.stringify({
                activeSource: activeSource,
                downloadDir: downloadDir,
                pwHiddenCreators: pwHiddenCreators,
                dbHiddenArtists: dbHiddenArtists,
                dbFavArtists: dbFavArtists,
                dbBlacklistEnabled: dbBlacklistEnabled,
                dbLocalBlacklist: dbLocalBlacklist,
                dbRatingMask: dbRatingMask,
                dbSort: dbSort
            }, null, 2))
        } catch (e) {}
    }

    // ── Bridge Bootstrap ──

    function ensureBridge(callback: var) {
        if (bridgePath !== "" && FileStore.exists(bridgePath)) {
            if (typeof callback === "function")
                callback()
            return
        }
        if (typeof callback === "function")
            pendingAfterBridge.push(callback)
        if (bridgeBuilding || ensureBridgeProc.running)
            return
        bridgeBuilding = true
        bridgeError = ""
        ensureBridgeProc.command = [
            "powershell", "-NoProfile", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass",
            "-File", widgetFile("ensure-bridge.ps1")
        ]
        ensureBridgeProc.run()
    }

    // ── Pawchive Actions ──

    function pwHiddenCsv(): string {
        const keys = []
        for (const c of (pwHiddenCreators || [])) {
            if (c && c.key)
                keys.push(String(c.key).toLowerCase())
        }
        return keys.join(",")
    }

    function pwIsCreatorFav(service: string, id: string): bool {
        void pwFavRev
        const k = (String(service || "") + ":" + String(id || "")).toLowerCase()
        return !!pwFavCreatorMap[k]
    }

    function pwIsPostFav(service: string, user: string, postId: string): bool {
        void pwFavRev
        const k = (String(service || "") + ":" + String(user || "") + ":" + String(postId || "")).toLowerCase()
        return !!pwFavPostMap[k]
    }

    function pwHideCreator(service: string, id: string, name: string, iconUrl: string) {
        const svc = String(service || "").toLowerCase().trim()
        const cid = String(id || "").trim()
        if (svc === "" || cid === "")
            return
        const key = svc + ":" + cid
        if (pwHiddenCreatorMap[key])
            return
        const entry = {
            key: key,
            service: svc,
            id: cid,
            name: (name && name !== "") ? name : cid,
            iconUrl: iconUrl || ("https://pawchive.pw/icons/" + svc + "/" + cid)
        }
        pwHiddenCreators = [entry].concat(pwHiddenCreators || [])
        rebuildHiddenMaps()
        saveState()
        pwItems = (pwItems || []).filter(p => String(p.creatorKey || "").toLowerCase() !== key)
        pwCreators = (pwCreators || []).filter(c => String(c.key || "").toLowerCase() !== key)
        pwHashResults = (pwHashResults || []).filter(p => String(p.creatorKey || "").toLowerCase() !== key)
        showToast(qsTr("Hidden creator %1").arg(entry.name))
    }

    function pwUnhideCreator(key: string) {
        const k = String(key || "").toLowerCase()
        pwHiddenCreators = (pwHiddenCreators || []).filter(c => String(c.key || "").toLowerCase() !== k)
        rebuildHiddenMaps()
        saveState()
        showToast(qsTr("Restored creator"))
    }

    function pwUnhideAllCreators() {
        pwHiddenCreators = []
        rebuildHiddenMaps()
        saveState()
        showToast(qsTr("Restored all hidden creators"))
    }

    function pwSyncStatus() {
        ensureBridge(() => {
            if (pwStatusProc.running)
                return
            pwStatusProc.command = [bridgePath, "pw-status"]
            pwStatusProc.run()
        })
    }

    function pwLogin(username: string, password: string, cookie: string) {
        ensureBridge(() => {
            pwAuthBusy = true
            pwAuthError = ""
            const args = [bridgePath, "pw-login"]
            if (cookie && cookie.trim() !== "") {
                args.push("--cookie", toBase64Utf8(cookie.trim()))
            } else {
                args.push("--username", toBase64Utf8(username.trim()))
                args.push("--password", toBase64Utf8(password))
            }
            pwLoginProc.command = args
            pwLoginProc.run()
        })
    }

    function pwLogout() {
        ensureBridge(() => {
            pwLogoutProc.command = [bridgePath, "pw-logout"]
            pwLogoutProc.run()
        })
    }

    function drainPwFavQueue() {
        if (pwFavBusy || pwFavOpProc.running || pwFavQueue.length === 0)
            return
        const job = pwFavQueue[0]
        pwFavQueue = pwFavQueue.slice(1)
        pwFavBusy = true
        ensureBridge(() => {
            pwFavOpProc.opKind = job.kind
            pwFavOpProc.opService = job.service
            pwFavOpProc.opCreatorId = job.creatorId
            pwFavOpProc.opPostId = job.postId || ""
            pwFavOpProc.opName = job.name || job.creatorId
            pwFavOpProc.opPostObj = job.postObj || null
            if (job.kind === "creator")
                pwFavOpProc.command = [bridgePath, "pw-fav-creator", "--service", job.service, "--id", job.creatorId, "--action", job.action]
            else
                pwFavOpProc.command = [bridgePath, "pw-fav-post", "--service", job.service, "--id", job.creatorId, "--post-id", job.postId, "--action", job.action]
            pwFavOpProc.run()
        })
    }

    function pwToggleFavCreator(service: string, id: string, name: string) {
        const svc = String(service || "").toLowerCase().trim()
        const cid = String(id || "").trim()
        if (svc === "" || cid === "")
            return
        if (!pwLoggedIn) {
            showToast(qsTr("Sign in to Pawchive in Settings to sync favorite creators"))
            return
        }
        const action = pwIsCreatorFav(svc, cid) ? "remove" : "add"
        pwFavQueue = pwFavQueue.concat([{ kind: "creator", service: svc, creatorId: cid, name: name || cid, action: action }])
        drainPwFavQueue()
    }

    function pwToggleFavPost(post: var) {
        if (!post || !post.id || !post.service || !post.user)
            return
        if (!pwLoggedIn) {
            showToast(qsTr("Sign in to Pawchive in Settings to sync favorite posts"))
            return
        }
        const svc = String(post.service).toLowerCase()
        const cid = String(post.user)
        const pid = String(post.id)
        const action = pwIsPostFav(svc, cid, pid) ? "remove" : "add"
        pwFavQueue = pwFavQueue.concat([{ kind: "post", service: svc, creatorId: cid, postId: pid, postObj: post, action: action }])
        drainPwFavQueue()
    }

    function pwFetchPosts(offset: int, append: bool) {
        if (append && (pwLoading || pwFeedProc.running))
            return
        ensureBridge(() => {
            const rid = ++pwReqId
            pwLoading = true
            pwError = ""
            pwLoadedFeedTab = "posts"
            if (!append) pwFeedResetRev++
            if (pwFeedProc.running) {
                pwPendingFeed = { kind: "posts", offset: Math.max(0, offset), append: !!append }
                return
            }
            pwPendingFeed = null
            pwReqMeta[rid] = { append: !!append, offset: Math.max(0, offset) }
            const args = [bridgePath, "pw-posts", "--o", `${Math.max(0, offset)}`]
            if (pwQuery.trim() !== "")
                args.push("--q", toBase64Utf8(pwQuery.trim()))
            if (pwActiveTag.trim() !== "")
                args.push("--tag", toBase64Utf8(pwActiveTag.trim()))
            if (pwServiceFilter !== "")
                args.push("--service", pwServiceFilter)
            const hid = pwHiddenCsv()
            if (hid !== "")
                args.push("--hide-creators", hid)
            pwFeedProc.reqId = rid
            pwFeedProc.appendMode = !!append
            pwFeedProc.command = args
            pwFeedProc.run()
        })
    }

    function pwFetchPopular(offset: int, append: bool) {
        if (append && (pwLoading || pwFeedProc.running))
            return
        ensureBridge(() => {
            const rid = ++pwReqId
            pwLoading = true
            pwError = ""
            pwLoadedFeedTab = "popular"
            if (!append) pwFeedResetRev++
            if (pwFeedProc.running) {
                pwPendingFeed = { kind: "popular", offset: Math.max(0, offset), append: !!append }
                return
            }
            pwPendingFeed = null
            pwReqMeta[rid] = { append: !!append, offset: Math.max(0, offset) }
            const args = [bridgePath, "pw-popular", "--period", pwPopPeriod || "recent", "--o", `${Math.max(0, offset)}`]
            const effDate = pwPopDate.trim() !== "" ? pwPopDate.trim() : pwPopResolvedDate.trim()
            if (effDate !== "" && (pwPopPeriod || "recent") !== "recent")
                args.push("--date", effDate)
            const hid = pwHiddenCsv()
            if (hid !== "")
                args.push("--hide-creators", hid)
            pwFeedProc.reqId = rid
            pwFeedProc.appendMode = !!append
            pwFeedProc.command = args
            pwFeedProc.run()
        })
    }

    function pwFetchCreators(page: int, append: bool, refresh: bool) {
        if (append && (pwCreatorsLoading || pwCreatorsProc.running))
            return
        ensureBridge(() => {
            pwCreatorsLoading = true
            pwError = ""
            if (pwCreatorsProc.running) {
                pwPendingCreators = { page: Math.max(1, page), append: !!append, refresh: !!refresh }
                return
            }
            pwPendingCreators = null
            const args = [
                bridgePath, "pw-creators",
                "--sort", pwCreatorSort || "favorited",
                "--order", pwCreatorOrder || "desc",
                "--page", `${Math.max(1, page)}`,
                "--limit", "48"
            ]
            if (pwQuery.trim() !== "")
                args.push("--q", toBase64Utf8(pwQuery.trim()))
            if (pwServiceFilter !== "")
                args.push("--service", pwServiceFilter)
            const hid = pwHiddenCsv()
            if (hid !== "")
                args.push("--hide-creators", hid)
            if (refresh)
                args.push("--refresh")
            pwCreatorsProc.appendMode = !!append
            pwCreatorsProc.command = args
            pwCreatorsProc.run()
        })
    }

    function pwFetchTags(filterQ: string) {
        ensureBridge(() => {
            pwTagsLoading = true
            if (pwTagsProc.running) {
                pwPendingTags = String(filterQ || "")
                return
            }
            pwPendingTags = null
            const args = [bridgePath, "pw-tags", "--limit", "150"]
            if (filterQ && filterQ.trim() !== "")
                args.push("--q", toBase64Utf8(filterQ.trim()))
            pwTagsProc.command = args
            pwTagsProc.run()
        })
    }

    function pwOpenCreator(service: string, id: string, name: string) {
        const svc = String(service || "").toLowerCase().trim()
        const cid = String(id || "").trim()
        if (svc === "" || cid === "")
            return
        pwProfile = {
            key: svc + ":" + cid,
            service: svc,
            id: cid,
            name: (name && name !== "") ? name : cid,
            iconUrl: "https://pawchive.pw/icons/" + svc + "/" + cid,
            bannerUrl: "https://pawchive.pw/banners/" + svc + "/" + cid,
            profileUrl: "https://pawchive.pw/" + svc + "/user/" + cid
        }
        pwProfileTags = []
        pwProfileLinks = []
        pwProfileAnnouncements = []
        pwProfileFancards = []
        pwProfilePosts = []
        pwProfileOffset = 0
        pwProfileHasMore = false
        pwProfileQuery = ""
        pwProfileTag = ""
        pwProfileSubTab = "posts"
        pwProfileLoading = true
        ensureBridge(() => {
            if (pwProfileProc.running) {
                pwPendingProfile = { service: svc, id: cid }
            } else {
                pwPendingProfile = null
                pwProfileProc.command = [bridgePath, "pw-creator-profile", "--service", svc, "--id", cid]
                pwProfileProc.run()
            }
            pwFetchCreatorPosts(0, false)
        })
    }

    function pwCloseCreator() {
        pwProfile = null
        pwPendingProfile = null
        pwPendingProfilePosts = null
        pwProfileLoading = false
        pwProfilePosts = []
        pwProfileOffset = 0
        pwProfileHasMore = false
        pwProfileTags = []
        pwProfileLinks = []
        pwProfileAnnouncements = []
        pwProfileFancards = []
        pwProfileQuery = ""
        pwProfileTag = ""
    }

    function cancelDetailFetch() {
        pwDetailDebounceTimer.stop()
        dbDetailDebounceTimer.stop()
        pwDetailReqId++
        dbDetailReqId++
        pwDetailPending = null
        pwDetailTargetKey = ""
        pwDetailLoading = false
        dbDetailPendingId = ""
        dbDetailPendingReqId = 0
        dbDetailTargetId = ""
        dbDetailLoading = false
    }

    function pwFetchCreatorPosts(offset: int, append: bool) {
        if (!pwProfile)
            return
        if (append && (pwProfileLoading || pwProfilePostsProc.running))
            return
        ensureBridge(() => {
            if (!pwProfile)
                return
            pwProfileLoading = true
            if (pwProfilePostsProc.running) {
                pwPendingProfilePosts = { offset: Math.max(0, offset), append: !!append }
                return
            }
            pwPendingProfilePosts = null
            const args = [
                bridgePath, "pw-creator-posts",
                "--service", pwProfile.service,
                "--id", pwProfile.id,
                "--o", `${Math.max(0, offset)}`
            ]
            if (pwProfileTag !== "")
                args.push("--tag", toBase64Utf8(pwProfileTag))
            else if (pwProfileQuery.trim() !== "")
                args.push("--q", toBase64Utf8(pwProfileQuery.trim()))
            pwProfilePostsProc.appendMode = !!append
            pwProfilePostsProc.targetKey = pwProfile.key
            pwProfilePostsProc.command = args
            pwProfilePostsProc.run()
        })
    }

    function pwOpenPost(service: string, creatorId: string, postId: string, previewObj: var) {
        const svc = String(service || "")
        const cid = String(creatorId || "")
        const pid = String(postId || "")
        const key = `${svc}:${cid}:${pid}`
        pwDetailPost = previewObj || null
        pwDetailTargetKey = key
        pwDetailLoading = true
        const rid = ++pwDetailReqId
        pwDetailPending = { service: svc, creatorId: cid, postId: pid, key: key, reqId: rid }
        pwDetailDebounceTimer.restart()
    }

    function dispatchPendingPwDetail() {
        if (pwPostDetailProc.running || !pwDetailPending)
            return
        const job = pwDetailPending
        pwDetailPending = null
        if (job.reqId !== pwDetailReqId || job.key !== pwDetailTargetKey)
            return
        ensureBridge(() => {
            if (pwPostDetailProc.running || job.reqId !== pwDetailReqId || job.key !== pwDetailTargetKey) {
                if (job.reqId === pwDetailReqId && job.key === pwDetailTargetKey)
                    pwDetailPending = job
                return
            }
            pwPostDetailProc.reqId = job.reqId
            pwPostDetailProc.targetKey = job.key
            pwPostDetailProc.command = [bridgePath, "pw-post", "--service", job.service, "--id", job.creatorId, "--post-id", job.postId]
            pwPostDetailProc.run()
        })
    }

    function pwRandom(kind: string) {
        ensureBridge(() => {
            pwRandomProc.command = [bridgePath, "pw-random", "--kind", kind || "post"]
            pwRandomProc.run()
        })
    }

    function pwHashLookup(hashStr: string, filePath: string) {
        ensureBridge(() => {
            pwHashLoading = true
            pwHashSearched = hashStr || filePath
            const args = [bridgePath, "pw-hash"]
            if (hashStr && hashStr.trim() !== "")
                args.push("--hash", hashStr.trim())
            else if (filePath && filePath.trim() !== "")
                args.push("--file", filePath.trim())
            pwHashProc.command = args
            pwHashProc.run()
        })
    }

    function pwFlagPost(service: string, creatorId: string, postId: string) {
        ensureBridge(() => {
            pwFlagProc.command = [bridgePath, "pw-flag", "--service", String(service), "--id", String(creatorId), "--post-id", String(postId)]
            pwFlagProc.run()
        })
    }

    // ── Booru (Danbooru) Actions ──

    function dbRatingBit(index: int): bool {
        return dbRatingMask.length === 4 && dbRatingMask.charAt(index) === "1"
    }

    function toggleDbRating(index: int) {
        const bits = [dbRatingBit(0), dbRatingBit(1), dbRatingBit(2), dbRatingBit(3)]
        bits[index] = !bits[index]
        if (!bits[0] && !bits[1] && !bits[2] && !bits[3])
            return
        dbRatingMask = (bits[0] ? "1" : "0") + (bits[1] ? "1" : "0") + (bits[2] ? "1" : "0") + (bits[3] ? "1" : "0")
        dbStateRev++
        saveState()
        if (dbSubTab !== "popular")
            dbFetchPosts(1, false)
    }

    function dbCountTagTokens(parts: var): int {
        let count = 0
        for (let i = 0; i < parts.length; i++) {
            const toks = String(parts[i] || "").trim().split(/\s+/).filter(t => t.length > 0)
            count += toks.length
        }
        return count
    }

    function dbBuildTagQuery(): string {
        const parts = []
        if (dbSubTab === "favorites" && dbLoggedIn) {
            if (dbActiveFavGroupId !== "")
                parts.push("favgroup:" + dbActiveFavGroupId)
            else if (dbUsername !== "")
                parts.push("ordfav:" + dbUsername)
        } else if (dbActivePool !== null && dbActivePool.id) {
            parts.push("pool:" + dbActivePool.id)
        } else if (dbActiveArtist !== "") {
            parts.push(dbActiveArtist)
        }
        const q = dbQuery.trim()
        if (q !== "")
            parts.push(q)

        const maxTags = dbLoggedIn ? 100 : 2
        if (dbMediaFilter === "gif" && dbCountTagTokens(parts) < maxTags) parts.push("filetype:gif")
        else if (dbMediaFilter === "video" && dbCountTagTokens(parts) < maxTags) parts.push("video")
        else if (dbMediaFilter === "image" && dbCountTagTokens(parts) < maxTags) parts.push("-video")

        if (dbSort !== "newest" && dbSort !== "random" && !/\border:/i.test(q) && dbActivePool === null && dbSubTab !== "favorites") {
            if (dbCountTagTokens(parts) < maxTags)
                parts.push("order:" + dbSort)
        }

        if (dbRatingMask !== "1111" && !/\brating:/i.test(q) && dbCountTagTokens(parts) < maxTags) {
            const codes = ["g", "s", "q", "e"]
            const active = []
            for (let i = 0; i < 4; i++) {
                if (dbRatingBit(i))
                    active.push(codes[i])
            }
            if (active.length > 0 && active.length < 4)
                parts.push("rating:" + active.join(","))
        }
        return parts.join(" ").trim()
    }

    function dbCompileBlacklistRules(): var {
        if (!dbBlacklistEnabled)
            return []
        const combined = (dbAccountBlacklist + "\n" + dbLocalBlacklist).trim()
        if (combined === "")
            return []
        const lines = combined.split(/\r?\n/)
        const rules = []
        for (let i = 0; i < lines.length; i++) {
            const line = lines[i].trim()
            if (line === "" || line.startsWith("#"))
                continue
            const rawTokens = line.toLowerCase().split(/\s+/)
            const tokens = []
            for (let t = 0; t < rawTokens.length; t++) {
                const tok = rawTokens[t]
                if (!tok) continue
                const neg = tok.startsWith("-")
                const core = neg ? tok.substring(1) : tok
                if (core.startsWith("rating:"))
                    tokens.push({ neg: neg, isRating: true, val: core.substring(7) })
                else
                    tokens.push({ neg: neg, isRating: false, val: core })
            }
            if (tokens.length > 0)
                rules.push(tokens)
        }
        return rules
    }

    function dbMatchesBlacklistCompiled(post: var, rules: var): bool {
        if (!post)
            return false
        const artists = toJsArray(post.artists)
        for (let i = 0; i < artists.length; i++) {
            if (dbHiddenArtistMap[String(artists[i] || "").toLowerCase()])
                return true
        }
        if (!rules || rules.length === 0)
            return false
        const postTags = {}
        const allTags = String(post.tagString || "").toLowerCase().split(/\s+/)
        for (let i = 0; i < allTags.length; i++) {
            if (allTags[i]) postTags[allTags[i]] = true
        }
        const rating = String(post.rating || "g").toLowerCase()
        for (let i = 0; i < rules.length; i++) {
            const tokens = rules[i]
            let allMatch = true
            for (let t = 0; t < tokens.length; t++) {
                const tk = tokens[t]
                const hit = tk.isRating
                    ? (tk.val === rating || tk.val.charAt(0) === rating)
                    : !!postTags[tk.val]
                if (tk.neg ? hit : !hit) {
                    allMatch = false
                    break
                }
            }
            if (allMatch)
                return true
        }
        return false
    }

    function dbMatchesBlacklist(post: var): bool {
        return dbMatchesBlacklistCompiled(post, dbCompileBlacklistRules())
    }

    function dbVisibleItems(): var {
        void dbStateRev
        const ratingIdx = { g: 0, s: 1, q: 2, e: 3 }
        const filterRating = dbRatingMask !== "1111" && !/\brating:/i.test(dbQuery || "")
        const rules = dbCompileBlacklistRules()
        const out = []
        for (const it of (dbItems || [])) {
            if (!it) continue
            if (filterRating) {
                const r = String(it.rating || "g").toLowerCase()
                const idx = ratingIdx[r]
                if (idx !== undefined && !dbRatingBit(idx))
                    continue
            }
            if (dbSubTab === "posts") {
                if (dbMediaFilter === "video" && it.mediaKind !== "video") continue
                if (dbMediaFilter === "gif" && it.mediaKind !== "gif") continue
                if (dbMediaFilter === "image" && it.mediaKind === "video") continue
            }
            if (!dbMatchesBlacklistCompiled(it, rules))
                out.push(it)
        }
        return out
    }

    function dbIsArtistHidden(artist: string): bool {
        void dbStateRev
        return !!dbHiddenArtistMap[String(artist || "").trim().toLowerCase()]
    }

    function dbIsArtistFav(artist: string): bool {
        void dbStateRev
        const k = String(artist || "").trim().toLowerCase()
        return (dbFavArtists || []).some(a => String(a).toLowerCase() === k)
    }

    function dbHideArtist(artist: string) {
        const a = String(artist || "").trim()
        if (a === "" || dbIsArtistHidden(a))
            return
        dbHiddenArtists = [a].concat(dbHiddenArtists || [])
        rebuildHiddenMaps()
        saveState()
        showToast(qsTr("Hidden artist %1").arg(a))
    }

    function dbUnhideArtist(artist: string) {
        const k = String(artist || "").trim().toLowerCase()
        dbHiddenArtists = (dbHiddenArtists || []).filter(x => String(x).toLowerCase() !== k)
        rebuildHiddenMaps()
        saveState()
        showToast(qsTr("Restored artist %1").arg(artist))
    }

    function dbToggleFavArtist(artist: string) {
        const a = String(artist || "").trim()
        if (a === "")
            return
        const k = a.toLowerCase()
        if (dbIsArtistFav(a)) {
            dbFavArtists = (dbFavArtists || []).filter(x => String(x).toLowerCase() !== k)
            showToast(qsTr("Removed artist %1").arg(a))
        } else {
            dbFavArtists = [a].concat(dbFavArtists || [])
            showToast(qsTr("Pinned artist %1").arg(a))
        }
        dbStateRev++
        saveState()
    }

    function dbSyncStatus() {
        ensureBridge(() => {
            if (dbStatusProc.running)
                return
            dbStatusProc.command = [bridgePath, "db-status"]
            dbStatusProc.run()
        })
    }

    function dbLogin(login: string, apiKey: string, baseUrl: string, proxy: string) {
        ensureBridge(() => {
            dbAuthBusy = true
            dbAuthError = ""
            const args = [
                bridgePath, "db-login",
                "--login", toBase64Utf8(login.trim()),
                "--api-key", toBase64Utf8(apiKey.trim())
            ]
            if (baseUrl && baseUrl.trim() !== "")
                args.push("--base-url", baseUrl.trim())
            args.push("--proxy", (proxy || "").trim())
            dbLoginProc.command = args
            dbLoginProc.run()
        })
    }

    function dbLogout() {
        ensureBridge(() => {
            dbLogoutProc.command = [bridgePath, "db-logout"]
            dbLogoutProc.run()
        })
    }

    function dbSaveConnection(baseUrl: string, proxy: string, autoDns: var) {
        const useDns = (autoDns === undefined || autoDns === null) ? dbAutoDns : !!autoDns
        ensureBridge(() => {
            dbConfigProc.command = [
                bridgePath, "db-config",
                "--base-url", (baseUrl || "https://danbooru.donmai.us").trim(),
                "--proxy", (proxy || "").trim(),
                "--auto-dns", useDns ? "true" : "false"
            ]
            dbConfigProc.run()
        })
    }

    function dbToggleAutoDns() {
        dbSaveConnection(dbBaseUrl, dbProxy, !dbAutoDns)
    }

    function dbFetchPosts(page: int, append: bool) {
        if (append && (dbLoading || dbFeedProc.running))
            return
        ensureBridge(() => {
            const rid = ++dbReqId
            dbLoading = true
            dbError = ""
            if (!append) dbFeedResetRev++
            if (dbFeedProc.running) {
                dbPendingFeed = { kind: "posts", page: Math.max(1, page), append: !!append }
                return
            }
            dbPendingFeed = null
            dbReqMeta[rid] = { append: !!append, page: Math.max(1, page) }
            const tags = dbBuildTagQuery()
            const args = [bridgePath, "db-posts", "--page", `${Math.max(1, page)}`, "--limit", "40"]
            if (tags !== "")
                args.push("--tags", toBase64Utf8(tags))
            if (dbSort === "random" && dbSubTab === "posts" && dbActivePool === null)
                args.push("--random")
            dbFeedProc.reqId = rid
            dbFeedProc.appendMode = !!append
            dbFeedProc.command = args
            dbFeedProc.run()
        })
    }

    function dbFetchPopular(page: var, append: var) {
        const effPage = Math.max(1, Number(page) || 1)
        const isAppend = !!append
        if (isAppend && (dbLoading || dbFeedProc.running))
            return
        ensureBridge(() => {
            const rid = ++dbReqId
            dbLoading = true
            dbError = ""
            if (!isAppend) dbFeedResetRev++
            if (dbFeedProc.running) {
                dbPendingFeed = { kind: "popular", page: effPage, append: isAppend }
                return
            }
            dbPendingFeed = null
            dbReqMeta[rid] = { append: isAppend, page: effPage }
            const args = [bridgePath, "db-popular", "--kind", dbPopKind || "popular", "--scale", dbPopScale || "day", "--page", `${effPage}`, "--limit", "40"]
            if (dbPopDate.trim() !== "")
                args.push("--date", dbPopDate.trim())
            dbFeedProc.reqId = rid
            dbFeedProc.appendMode = isAppend
            dbFeedProc.command = args
            dbFeedProc.run()
        })
    }

    function dbOpenPost(post: var) {
        if (!post || !post.id)
            return
        const pid = String(post.id)
        dbDetailPost = post
        dbDetailTargetId = pid
        dbDetailLoading = true
        dbWikiData = null
        const rid = ++dbDetailReqId
        dbDetailPendingId = pid
        dbDetailPendingReqId = rid
        dbDetailDebounceTimer.restart()
    }

    function dispatchPendingDbDetail() {
        if (dbPostDetailProc.running || dbDetailPendingId === "")
            return
        const pid = dbDetailPendingId
        const rid = dbDetailPendingReqId
        dbDetailPendingId = ""
        dbDetailPendingReqId = 0
        if (rid !== dbDetailReqId || pid !== dbDetailTargetId)
            return
        ensureBridge(() => {
            if (dbPostDetailProc.running || rid !== dbDetailReqId || pid !== dbDetailTargetId) {
                if (rid === dbDetailReqId && pid === dbDetailTargetId) {
                    dbDetailPendingId = pid
                    dbDetailPendingReqId = rid
                }
                return
            }
            dbPostDetailProc.reqId = rid
            dbPostDetailProc.targetId = pid
            dbPostDetailProc.command = [bridgePath, "db-post", "--id", pid]
            dbPostDetailProc.run()
        })
    }

    function dbOpenPostById(postId: string) {
        const pid = String(postId || "").trim()
        if (pid === "")
            return
        dbOpenPost({ id: pid, rating: "g", width: 0, height: 0, fileExt: "", url: dbBaseUrl + "/posts/" + pid })
    }

    function dbFetchAutocomplete(prefix: string) {
        const q = String(prefix || "").trim()
        if (q.length < 2) {
            dbAutocomplete = []
            return
        }
        ensureBridge(() => {
            dbAcProc.command = [bridgePath, "db-autocomplete", "--q", toBase64Utf8(q), "--type", "tag_query"]
            dbAcProc.run()
        })
    }

    function drainDbFavQueue() {
        if (dbFavBusy || dbFavOpProc.running || dbFavQueue.length === 0)
            return
        const job = dbFavQueue[0]
        dbFavQueue = dbFavQueue.slice(1)
        dbFavBusy = true
        ensureBridge(() => {
            dbFavOpProc.postId = job.postId
            dbFavOpProc.command = [bridgePath, "db-fav", "--id", job.postId, "--action", job.action]
            dbFavOpProc.run()
        })
    }

    function dbToggleFav(postId: string) {
        const pid = String(postId || "").trim()
        if (pid === "")
            return
        if (!dbLoggedIn) {
            showToast(qsTr("Sign in to Booru in Settings to favorite posts"))
            return
        }
        const action = dbFavPostMap[pid] ? "remove" : "add"
        dbFavQueue = dbFavQueue.concat([{ postId: pid, action: action }])
        drainDbFavQueue()
    }

    function drainDbVoteQueue() {
        if (dbVoteBusy || dbVoteProc.running || dbVoteQueue.length === 0)
            return
        const job = dbVoteQueue[0]
        dbVoteQueue = dbVoteQueue.slice(1)
        dbVoteBusy = true
        ensureBridge(() => {
            dbVoteProc.postId = job.postId
            dbVoteProc.targetScore = job.targetScore
            dbVoteProc.command = [bridgePath, "db-vote", "--id", job.postId, "--score", `${job.targetScore}`]
            dbVoteProc.run()
        })
    }

    function dbVote(postId: string, score: int) {
        const pid = String(postId || "").trim()
        if (pid === "")
            return
        if (!dbLoggedIn) {
            showToast(qsTr("Sign in to Booru in Settings to vote"))
            return
        }
        const cur = dbVotedMap[pid] || 0
        const nextScore = cur === score ? 0 : score
        dbVoteQueue = dbVoteQueue.concat([{ postId: pid, targetScore: nextScore }])
        drainDbVoteQueue()
    }

    function dbFetchFavGroups() {
        ensureBridge(() => {
            dbFavGroupsProc.command = [bridgePath, "db-fav-groups"]
            dbFavGroupsProc.run()
        })
    }

    function dbFavGroupOp(groupId: string, postId: string, action: string) {
        ensureBridge(() => {
            dbFavGroupOpProc.command = [bridgePath, "db-fav-group-op", "--group-id", String(groupId), "--post-id", String(postId), "--action", action || "add"]
            dbFavGroupOpProc.run()
        })
    }

    function dbFetchPools(q: string, page: int, append: bool) {
        if (append && (dbPoolsLoading || dbPoolsProc.running))
            return
        ensureBridge(() => {
            dbPoolsLoading = true
            if (dbPoolsProc.running) {
                dbPendingPools = { q: String(q || ""), page: Math.max(1, page), append: !!append }
                return
            }
            dbPendingPools = null
            const args = [bridgePath, "db-pools", "--page", `${Math.max(1, page)}`, "--limit", "30"]
            if (q && q.trim() !== "")
                args.push("--q", toBase64Utf8(q.trim()))
            dbPoolsProc.appendMode = !!append
            dbPoolsProc.command = args
            dbPoolsProc.run()
        })
    }

    function dbFetchArtists(q: string, page: int, append: bool) {
        if (append && (dbArtistsLoading || dbArtistsProc.running))
            return
        ensureBridge(() => {
            dbArtistsLoading = true
            if (dbArtistsProc.running) {
                dbPendingArtists = { q: String(q || ""), page: Math.max(1, page), append: !!append }
                return
            }
            dbPendingArtists = null
            const args = [bridgePath, "db-artists", "--page", `${Math.max(1, page)}`, "--limit", "36"]
            if (q && q.trim() !== "")
                args.push("--q", toBase64Utf8(q.trim()))
            dbArtistsProc.appendMode = !!append
            dbArtistsProc.command = args
            dbArtistsProc.run()
        })
    }

    function dbFetchSavedSearches() {
        ensureBridge(() => {
            dbSavedProc.command = [bridgePath, "db-saved-searches"]
            dbSavedProc.run()
        })
    }

    function dbFetchWiki(tag: string) {
        if (!tag)
            return
        ensureBridge(() => {
            dbWikiLoading = true
            dbWikiProc.command = [bridgePath, "db-wiki", "--title", toBase64Utf8(tag)]
            dbWikiProc.run()
        })
    }

    function dbSyncBlacklistToAccount() {
        if (!dbLoggedIn) {
            showToast(qsTr("Sign in to Booru to sync blacklist"))
            return
        }
        const merged = [dbAccountBlacklist.trim(), dbLocalBlacklist.trim()]
            .concat((dbHiddenArtists || []).map(a => String(a)))
            .filter(s => s !== "")
            .join("\n")
        ensureBridge(() => {
            dbBlacklistProc.command = [bridgePath, "db-blacklist-sync", "--tags", toBase64Utf8(merged)]
            dbBlacklistProc.run()
        })
    }

    // ── Download & Unified Set-as-Wallpaper (delegates to Wallpapers) ──

    function sanitizeFilename(raw: string): string {
        return String(raw || "image.jpg").replace(/[\\/:*?"<>|]/g, "_").substring(0, 120)
    }

    function isUrlDownloading(url: string): bool {
        void dlStateRev
        if (!url)
            return false
        if (downloadingFile && !dlActiveIsWallpaper && dlActiveBatchKey === "" && dlActiveUrl === url)
            return true
        for (let i = 0; i < dlQueue.length; i++) {
            const q = dlQueue[i]
            if (q && !q.apply && (q.batchKey || "") === "" && q.url === url)
                return true
        }
        return false
    }

    function isUrlApplyingWallpaper(url: string): bool {
        void dlStateRev
        if (!url)
            return false
        if (downloadingFile && dlActiveIsWallpaper && dlActiveUrl === url)
            return true
        for (let i = 0; i < dlQueue.length; i++) {
            const q = dlQueue[i]
            if (q && q.apply && q.url === url)
                return true
        }
        return false
    }

    function isBatchDownloading(batchKey: string): bool {
        void dlStateRev
        if (!batchKey)
            return false
        if (downloadingFile && dlActiveBatchKey === batchKey)
            return true
        for (let i = 0; i < dlQueue.length; i++) {
            const q = dlQueue[i]
            if (q && q.batchKey === batchKey)
                return true
        }
        return false
    }

    function startOrQueueDownload(url: string, filename: string, referer: string, applyAsWallpaper: bool, batchKey: string) {
        if (!url)
            return
        const bKey = String(batchKey || "")
        if (bKey === "") {
            if (!applyAsWallpaper && isUrlDownloading(url))
                return
            if (applyAsWallpaper && isUrlApplyingWallpaper(url))
                return
        }
        dlQueue = dlQueue.concat([{ url: url, filename: filename, referer: referer || "", apply: !!applyAsWallpaper, batchKey: bKey }])
        dlStateRev++
        drainDownloadQueue()
    }

    function downloadMedia(url: string, filename: string, referer: string, applyAsWallpaper: bool) {
        startOrQueueDownload(url, filename, referer, applyAsWallpaper, "")
    }

    function pwDownloadAll(post: var) {
        if (!post)
            return
        const batchKey = String(post.key || post.id || "")
        if (batchKey !== "" && isBatchDownloading(batchKey))
            return
        const list = toJsArray(post.media)
        if (list.length === 0) {
            if (post.fullUrl)
                startOrQueueDownload(post.fullUrl, `pawchive_${post.id}.jpg`, "https://pawchive.pw/", false, batchKey)
            return
        }
        const jobs = []
        for (let i = 0; i < list.length; i++) {
            const m = list[i]
            if (!m || !m.fullUrl)
                continue
            const rawName = m.name || `pawchive_${post.id}_${i + 1}.jpg`
            const prefixed = `pw_${post.id}_${String(i + 1).padStart(2, "0")}_${rawName}`
            jobs.push({ url: m.fullUrl, filename: prefixed, referer: "https://pawchive.pw/", apply: false, batchKey: batchKey })
        }
        if (jobs.length === 0)
            return
        if (batchKey !== "" && dlBatchFailed[batchKey]) {
            const nextFailed = Object.assign({}, dlBatchFailed)
            delete nextFailed[batchKey]
            dlBatchFailed = nextFailed
        }
        dlQueue = dlQueue.concat(jobs)
        dlStateRev++
        if (!downloadingFile)
            drainDownloadQueue()
    }

    function drainDownloadQueue() {
        if (downloadingFile || dlQueue.length === 0)
            return
        const next = dlQueue[0]
        dlQueue = dlQueue.slice(1)
        const bKey = String(next.batchKey || "")
        // Reserve downloadingFile synchronously BEFORE async ensureBridge so concurrent clicks queue cleanly
        downloadingFile = true
        dlActiveUrl = next.url
        dlActiveIsWallpaper = !!next.apply
        dlActiveBatchKey = bKey
        dlStateRev++
        ensureBridge(() => {
            const cleanName = sanitizeFilename(next.filename)
            const dest = next.apply
                ? (effectiveWallpaperCacheDir() + "\\" + sanitizeFilename(`wp_${Date.now()}_${cleanName}`))
                : (effectiveDownloadDir() + "\\" + cleanName)
            const args = [bridgePath, "download", "--url", next.url, "--dest", dest]
            if (next.referer && next.referer !== "")
                args.push("--referer", next.referer)
            if (dbProxy !== "" && next.url.indexOf("donmai.us") >= 0)
                args.push("--proxy", dbProxy)
            dlProc.applyAfter = !!next.apply
            dlProc.targetUrl = next.url
            dlProc.targetFilename = cleanName
            dlProc.targetBatchKey = bKey
            dlProc.command = args
            dlProc.run()
        })
    }

    function applyWallpaperFile(path: string) {
        if (!path)
            return
        applyWallpaperRequested(path)
    }

    Component.onCompleted: loadState()

    Component.onDestruction: stopRelayNow()

    Timer {
        id: toastTimer
        interval: 3000
        onTriggered: {
            media.statusToast = ""
            media.statusToastTone = "info"
        }
    }

    Timer {
        id: relayIdleStopTimer
        interval: 20000
        repeat: false
        onTriggered: {
            if (!media.hostVisible)
                media.stopRelayNow()
        }
    }

    Process {
        id: relayStartProc
        format: "json"
        timeout: 8000
        onFinished: {
            const d = relayStartProc.data
            if (d && d.ok && d.port > 0 && d.token) {
                media.relayPort = d.port
                media.relayToken = d.token
                media.relayRev++
            }
        }
    }

    Process {
        id: relayStopProc
        format: "json"
        timeout: 4000
    }

    // ── Bridge Processes ──

    Process {
        id: ensureBridgeProc
        format: "json"
        timeout: 25000
        function resetPendingOnFailure() {
            media.pendingAfterBridge = []
            media.pwProfileLoading = false
            media.pwLoading = false
            media.pwCreatorsLoading = false
            media.pwTagsLoading = false
            media.dbLoading = false
            media.dbPoolsLoading = false
            media.dbArtistsLoading = false
            media.pwFavQueue = []
            media.pwFavBusy = false
            media.dbFavQueue = []
            media.dbFavBusy = false
            media.dbVoteQueue = []
            media.dbVoteBusy = false
            const failedBatch = media.dlActiveBatchKey
            media.dlQueue = []
            media.downloadingFile = false
            media.dlActiveUrl = ""
            media.dlActiveIsWallpaper = false
            media.dlActiveBatchKey = ""
            media.dlStateRev++
            if (failedBatch !== "")
                media.downloadBatchCompleted(failedBatch, false)
        }
        onFailed: {
            media.bridgeBuilding = false
            media.bridgeError = qsTr("Failed to compile Booru/Pawchive media bridge.")
            resetPendingOnFailure()
            media.showToastStyled(media.bridgeError, "error")
        }
        onFinished: {
            media.bridgeBuilding = false
            const d = ensureBridgeProc.data
            if (d && d.ok && d.bridgePath) {
                media.bridgePath = d.bridgePath
                media.bridgeError = ""
                const queue = media.pendingAfterBridge.slice()
                media.pendingAfterBridge = []
                for (let i = 0; i < queue.length; i++)
                    queue[i]()
            } else {
                media.bridgeError = (d && d.error) ? d.error : qsTr("Bridge build failed.")
                resetPendingOnFailure()
                media.showToastStyled(media.bridgeError, "error")
            }
        }
    }

    Process {
        id: pwStatusProc
        format: "json"
        timeout: 22000
        onFinished: {
            const d = pwStatusProc.data
            if (!d || !d.ok)
                return
            media.pwLoggedIn = !!d.loggedIn
            media.pwUsername = d.username || ""
            if (media.pwLoggedIn) {
                media.pwAuthError = ""
                media.pwFavCreators = media.toJsArray(d.favCreators)
                media.pwFavPosts = media.toJsArray(d.favPosts)
                media.rebuildPwFavMaps()
            } else if (d.expired) {
                media.pwAuthError = qsTr("Session expired — please sign in again.")
            }
        }
    }

    Process {
        id: pwLoginProc
        format: "json"
        timeout: 25000
        onFailed: {
            media.pwAuthBusy = false
            media.pwAuthError = qsTr("Login request failed.")
        }
        onFinished: {
            media.pwAuthBusy = false
            const d = pwLoginProc.data
            if (d && d.ok && d.loggedIn) {
                media.pwLoggedIn = true
                media.pwUsername = d.username || "Pawchive User"
                media.pwAuthError = ""
                media.pwFavCreators = media.toJsArray(d.favCreators)
                media.pwFavPosts = media.toJsArray(d.favPosts)
                media.rebuildPwFavMaps()
                media.showToast(qsTr("Signed in to Pawchive as %1 (%2 fav creators)").arg(media.pwUsername).arg(media.pwFavCreators.length))
            } else {
                media.pwAuthError = (d && d.error) ? d.error : qsTr("Login failed.")
            }
        }
    }

    Process {
        id: pwLogoutProc
        format: "json"
        timeout: 8000
        onFinished: {
            media.pwLoggedIn = false
            media.pwUsername = ""
            media.pwFavCreators = []
            media.pwFavPosts = []
            media.rebuildPwFavMaps()
            media.showToast(qsTr("Signed out of Pawchive"))
        }
    }

    Process {
        id: pwFavOpProc
        property string opKind: ""
        property string opService: ""
        property string opCreatorId: ""
        property string opPostId: ""
        property string opName: ""
        property var opPostObj: null

        format: "json"
        timeout: 15000
        onFailed: {
            media.pwFavBusy = false
            media.showToast(qsTr("Failed to sync favorite with Pawchive"))
            media.drainPwFavQueue()
        }
        onFinished: {
            media.pwFavBusy = false
            const d = pwFavOpProc.data
            if (!d || !d.ok) {
                if (d && d.authRequired)
                    media.pwLoggedIn = false
                media.showToast((d && d.error) ? d.error : qsTr("Pawchive favorite sync failed"))
                media.drainPwFavQueue()
                return
            }
            if (opKind === "creator") {
                const key = (opService + ":" + opCreatorId).toLowerCase()
                if (d.favorited) {
                    const entry = {
                        key: key,
                        id: opCreatorId,
                        service: opService,
                        name: opName || opCreatorId,
                        iconUrl: "https://pawchive.pw/icons/" + opService + "/" + opCreatorId,
                        bannerUrl: "https://pawchive.pw/banners/" + opService + "/" + opCreatorId,
                        profileUrl: "https://pawchive.pw/" + opService + "/user/" + opCreatorId
                    }
                    media.pwFavCreators = [entry].concat((media.pwFavCreators || []).filter(c => String(c.key || "").toLowerCase() !== key))
                    media.showToast(qsTr("Favorited %1 on your Pawchive account").arg(opName || opCreatorId))
                } else {
                    media.pwFavCreators = (media.pwFavCreators || []).filter(c => String(c.key || "").toLowerCase() !== key)
                    media.showToast(qsTr("Removed %1 from your Pawchive favorites").arg(opName || opCreatorId))
                }
                media.rebuildPwFavMaps()
            } else {
                const key = (opService + ":" + opCreatorId + ":" + opPostId).toLowerCase()
                if (d.favorited) {
                    const obj = opPostObj || { key: key, id: opPostId, user: opCreatorId, service: opService }
                    media.pwFavPosts = [obj].concat((media.pwFavPosts || []).filter(p => String(p.key || "").toLowerCase() !== key))
                    media.showToast(qsTr("Favorited post on your Pawchive account"))
                } else {
                    media.pwFavPosts = (media.pwFavPosts || []).filter(p => String(p.key || "").toLowerCase() !== key)
                    media.showToast(qsTr("Removed post from your Pawchive favorites"))
                }
                media.rebuildPwFavMaps()
            }
            media.drainPwFavQueue()
        }
    }

    Process {
        id: pwFeedProc
        property int reqId: 0
        property bool appendMode: false

        format: "json"
        timeout: 25000
        onFailed: {
            delete media.pwReqMeta[reqId]
            if (media.pwPendingFeed !== null) {
                const next = media.pwPendingFeed
                media.pwPendingFeed = null
                Qt.callLater(() => next.kind === "popular" ? media.pwFetchPopular(next.offset, next.append) : media.pwFetchPosts(next.offset, next.append))
                return
            }
            if (reqId !== media.pwReqId) return
            media.pwLoading = false
            media.pwError = qsTr("Failed to load Pawchive posts.")
        }
        onFinished: {
            const meta = media.pwReqMeta[reqId]
            delete media.pwReqMeta[reqId]
            if (media.pwPendingFeed !== null) {
                const next = media.pwPendingFeed
                media.pwPendingFeed = null
                Qt.callLater(() => next.kind === "popular" ? media.pwFetchPopular(next.offset, next.append) : media.pwFetchPosts(next.offset, next.append))
                return
            }
            if (reqId !== media.pwReqId) return
            const isAppend = meta ? !!meta.append : !!appendMode
            const d = pwFeedProc.data
            if (!d || !d.ok) {
                media.pwError = (d && d.error) ? d.error : qsTr("Failed to load Pawchive.")
                if (!isAppend) media.pwItems = []
                media.pwLoading = false
                return
            }
            const list = media.cloneItems(d.items)
            media.pwOffset = (d.offset !== undefined && d.offset !== null) ? d.offset : (meta ? meta.offset : 0)
            media.pwHasMore = !!d.hasMore
            if (d.period !== undefined) {
                if (d.resolvedDate && String(d.resolvedDate).trim() !== "")
                    media.pwPopResolvedDate = String(d.resolvedDate).trim()
                media.pwPopPrevDate = d.prevDate || ""
                media.pwPopNextDate = d.nextDate || ""
                media.pwPopLabel = d.dateLabel || ""
            }
            if (isAppend) {
                const prev = media.toJsArray(media.pwItems)
                const seen = {}
                const merged = []
                for (let i = 0; i < prev.length; i++) {
                    const ex = prev[i]
                    if (ex) {
                        const k = String(ex.key || (ex.service + ":" + ex.user + ":" + ex.id))
                        seen[k] = true
                        merged.push(ex)
                    }
                }
                for (let i = 0; i < list.length; i++) {
                    const nw = list[i]
                    if (nw) {
                        const k = String(nw.key || (nw.service + ":" + nw.user + ":" + nw.id))
                        if (!seen[k]) { seen[k] = true; merged.push(nw) }
                    }
                }
                if (merged.length <= prev.length)
                    media.pwHasMore = false
                media.pwItems = merged
            } else {
                media.pwItems = list
            }
            media.pwLoading = false
        }
    }

    Process {
        id: pwCreatorsProc
        property bool appendMode: false

        format: "json"
        timeout: 45000
        onFailed: {
            if (media.pwPendingCreators !== null) {
                const next = media.pwPendingCreators
                media.pwPendingCreators = null
                Qt.callLater(() => media.pwFetchCreators(next.page, next.append, next.refresh))
                return
            }
            media.pwCreatorsLoading = false
            media.pwError = qsTr("Failed to load Pawchive creators.")
        }
        onFinished: {
            if (media.pwPendingCreators !== null) {
                const next = media.pwPendingCreators
                media.pwPendingCreators = null
                Qt.callLater(() => media.pwFetchCreators(next.page, next.append, next.refresh))
                return
            }
            media.pwCreatorsLoading = false
            const d = pwCreatorsProc.data
            if (!d || !d.ok) {
                media.pwError = (d && d.error) ? d.error : qsTr("Failed to load creators.")
                return
            }
            const list = media.cloneItems(d.items)
            media.pwCreatorsPage = d.page || 1
            media.pwCreatorsTotal = d.total || list.length
            media.pwCreatorsHasMore = !!d.hasMore
            if (appendMode) {
                const prev = media.toJsArray(media.pwCreators)
                const seen = {}
                const merged = []
                for (let i = 0; i < prev.length; i++) {
                    const ex = prev[i]
                    if (ex && ex.key) { seen[ex.key] = true; merged.push(ex) }
                }
                for (let i = 0; i < list.length; i++) {
                    const nw = list[i]
                    if (nw && nw.key && !seen[nw.key]) { seen[nw.key] = true; merged.push(nw) }
                }
                media.pwCreators = merged
            } else {
                media.pwCreators = list
            }
        }
    }

    Process {
        id: pwTagsProc
        format: "json"
        timeout: 20000
        onFailed: {
            if (media.pwPendingTags !== null) {
                const nextQ = media.pwPendingTags
                media.pwPendingTags = null
                Qt.callLater(() => media.pwFetchTags(nextQ))
                return
            }
            media.pwTagsLoading = false
        }
        onFinished: {
            if (media.pwPendingTags !== null) {
                const nextQ = media.pwPendingTags
                media.pwPendingTags = null
                Qt.callLater(() => media.pwFetchTags(nextQ))
                return
            }
            media.pwTagsLoading = false
            const d = pwTagsProc.data
            if (d && d.ok)
                media.pwTags = media.toJsArray(d.items)
        }
    }

    Process {
        id: pwProfileProc
        format: "json"
        timeout: 25000
        onFailed: {
            if (media.pwPendingProfile !== null && media.pwProfile !== null) {
                const next = media.pwPendingProfile
                media.pwPendingProfile = null
                Qt.callLater(() => {
                    if (!media.pwProfile || media.bridgePath === "") return
                    pwProfileProc.command = [media.bridgePath, "pw-creator-profile", "--service", next.service, "--id", next.id]
                    pwProfileProc.run()
                })
            } else {
                media.pwPendingProfile = null
            }
        }
        onFinished: {
            const d = pwProfileProc.data
            if (d && d.ok && d.profile && media.pwProfile && media.pwProfile.key === d.profile.key) {
                media.pwProfile = d.profile
                media.pwProfileTags = media.toJsArray(d.tags)
                media.pwProfileLinks = media.toJsArray(d.links)
                media.pwProfileAnnouncements = media.toJsArray(d.announcements)
                media.pwProfileFancards = media.toJsArray(d.fancards)
            }
            if (media.pwPendingProfile !== null && media.pwProfile !== null) {
                const next = media.pwPendingProfile
                media.pwPendingProfile = null
                Qt.callLater(() => {
                    if (!media.pwProfile || media.bridgePath === "") return
                    pwProfileProc.command = [media.bridgePath, "pw-creator-profile", "--service", next.service, "--id", next.id]
                    pwProfileProc.run()
                })
            } else {
                media.pwPendingProfile = null
            }
        }
    }

    Process {
        id: pwProfilePostsProc
        property bool appendMode: false
        property string targetKey: ""

        format: "json"
        timeout: 28000
        onFailed: {
            if (media.pwPendingProfilePosts !== null && media.pwProfile !== null) {
                const next = media.pwPendingProfilePosts
                media.pwPendingProfilePosts = null
                Qt.callLater(() => media.pwFetchCreatorPosts(next.offset, next.append))
                return
            }
            media.pwPendingProfilePosts = null
            if (!media.pwProfile || media.pwProfile.key === targetKey)
                media.pwProfileLoading = false
        }
        onFinished: {
            if (media.pwPendingProfilePosts !== null && media.pwProfile !== null) {
                const next = media.pwPendingProfilePosts
                media.pwPendingProfilePosts = null
                Qt.callLater(() => media.pwFetchCreatorPosts(next.offset, next.append))
                return
            }
            media.pwPendingProfilePosts = null
            if (!media.pwProfile || media.pwProfile.key !== targetKey) {
                if (!media.pwProfile)
                    media.pwProfileLoading = false
                return
            }
            media.pwProfileLoading = false
            const d = pwProfilePostsProc.data
            if (!d || !d.ok)
                return
            const list = media.cloneItems(d.items)
            media.pwProfileOffset = d.offset || 0
            media.pwProfileHasMore = !!d.hasMore
            if (appendMode) {
                const prev = media.toJsArray(media.pwProfilePosts)
                const seen = {}
                const merged = []
                for (let i = 0; i < prev.length; i++) {
                    const ex = prev[i]
                    if (ex && ex.key) { seen[ex.key] = true; merged.push(ex) }
                }
                for (let i = 0; i < list.length; i++) {
                    const nw = list[i]
                    if (nw && nw.key && !seen[nw.key]) { seen[nw.key] = true; merged.push(nw) }
                }
                media.pwProfilePosts = merged
            } else {
                media.pwProfilePosts = list
            }
        }
    }

    Timer {
        id: pwDetailDebounceTimer
        interval: 90
        onTriggered: media.dispatchPendingPwDetail()
    }

    Process {
        id: pwPostDetailProc
        property int reqId: 0
        property string targetKey: ""

        format: "json"
        timeout: 25000
        onFailed: {
            if (reqId === media.pwDetailReqId && targetKey === media.pwDetailTargetKey)
                media.pwDetailLoading = false
            if (media.pwDetailPending)
                Qt.callLater(() => media.dispatchPendingPwDetail())
        }
        onFinished: {
            const matchesCurrent = reqId === media.pwDetailReqId && targetKey === media.pwDetailTargetKey
            if (matchesCurrent) {
                media.pwDetailLoading = false
                const d = pwPostDetailProc.data
                if (d && d.ok && d.post && String(d.post.key || "") === targetKey)
                    media.pwDetailPost = d.post
            }
            if (media.pwDetailPending)
                Qt.callLater(() => media.dispatchPendingPwDetail())
        }
    }

    Process {
        id: pwRandomProc
        format: "json"
        timeout: 15000
        onFinished: {
            const d = pwRandomProc.data
            if (!d || !d.ok) {
                media.showToast((d && d.error) ? d.error : qsTr("Random lookup failed"))
                return
            }
            if (d.kind === "creator") {
                media.pwOpenCreator(d.service, d.creatorId, "")
            } else if (d.kind === "post") {
                media.pwOpenPost(d.service, d.creatorId, d.postId, {
                    key: d.service + ":" + d.creatorId + ":" + d.postId,
                    id: d.postId, user: d.creatorId, service: d.service,
                    title: qsTr("Loading random post…")
                })
                media.lightboxRequested("pawchive", media.pwDetailPost)
            }
        }
    }

    Process {
        id: pwHashProc
        format: "json"
        timeout: 20000
        onFailed: media.pwHashLoading = false
        onFinished: {
            media.pwHashLoading = false
            const d = pwHashProc.data
            if (d && d.ok) {
                media.pwHashResults = media.toJsArray(d.items)
                if (!d.found)
                    media.showToast(qsTr("No Pawchive posts matched that SHA-256 hash"))
            } else {
                media.showToast((d && d.error) ? d.error : qsTr("Hash lookup failed"))
            }
        }
    }

    Process {
        id: pwFlagProc
        format: "json"
        timeout: 12000
        onFinished: {
            const d = pwFlagProc.data
            if (d && d.ok)
                media.showToast(d.alreadyFlagged ? qsTr("Post is already flagged for re-import") : qsTr("Flagged post for re-import"))
            else
                media.showToast((d && d.error) ? d.error : qsTr("Failed to flag post"))
        }
    }

    // ── Booru (Danbooru) Processes ──

    Process {
        id: dbStatusProc
        format: "json"
        timeout: 20000
        onFinished: {
            const d = dbStatusProc.data
            if (!d || !d.ok)
                return
            media.dbLoggedIn = !!d.loggedIn
            media.dbUsername = d.name || ""
            media.dbLevelString = d.levelString || ""
            media.dbFavCountTotal = d.favoriteCount || 0
            media.dbBaseUrl = "https://danbooru.donmai.us"
            media.dbProxy = ""
            media.dbAutoDns = true
            if ((d.baseUrl && d.baseUrl !== "https://danbooru.donmai.us") || (d.proxy && d.proxy !== "") || d.autoDns === false)
                media.dbSaveConnection("https://danbooru.donmai.us", "", true)
            if (media.dbLoggedIn) {
                media.dbAccountBlacklist = d.blacklistedTags || ""
                media.dbStateRev++
                media.dbFetchFavGroups()
                media.dbFetchSavedSearches()
            }
        }
    }

    Process {
        id: dbLoginProc
        format: "json"
        timeout: 22000
        onFailed: {
            media.dbAuthBusy = false
            media.dbAuthError = qsTr("Booru login request failed.")
        }
        onFinished: {
            media.dbAuthBusy = false
            const d = dbLoginProc.data
            if (d && d.ok && d.loggedIn) {
                media.dbLoggedIn = true
                media.dbUsername = d.name || ""
                media.dbLevelString = d.levelString || "Member"
                media.dbFavCountTotal = d.favoriteCount || 0
                media.dbAccountBlacklist = d.blacklistedTags || ""
                media.dbBaseUrl = "https://danbooru.donmai.us"
                media.dbProxy = ""
                media.dbAutoDns = true
                media.dbAuthError = ""
                media.dbStateRev++
                media.dbFetchFavGroups()
                media.dbFetchSavedSearches()
                media.showToast(qsTr("Signed in to Booru as %1 (%2)").arg(media.dbUsername).arg(media.dbLevelString))
            } else {
                media.dbAuthError = (d && d.error) ? d.error : qsTr("Booru sign in failed.")
            }
        }
    }

    Process {
        id: dbLogoutProc
        format: "json"
        timeout: 8000
        onFinished: {
            media.dbLoggedIn = false
            media.dbUsername = ""
            media.dbLevelString = ""
            media.dbFavGroups = []
            media.dbSavedSearches = []
            media.dbFavPostMap = ({})
            media.dbStateRev++
            media.showToast(qsTr("Signed out of Booru"))
        }
    }

    Process {
        id: dbConfigProc
        format: "json"
        timeout: 8000
        onFinished: {
            const d = dbConfigProc.data
            if (d && d.ok) {
                media.dbBaseUrl = d.baseUrl || "https://danbooru.donmai.us"
                media.dbProxy = d.proxy || ""
                if (d.autoDns !== undefined) media.dbAutoDns = !!d.autoDns
                media.showToast(qsTr("Saved Booru settings (%1%2)")
                    .arg(media.dbBaseUrl.replace(/^https?:\/\//, ""))
                    .arg(media.dbAutoDns ? " · Auto DNS" : ""))
                if (media.activeSource === "danbooru")
                    media.dbFetchPosts(1, false)
            }
        }
    }

    Process {
        id: dbFeedProc
        property int reqId: 0
        property bool appendMode: false

        format: "json"
        timeout: 25000
        onFailed: {
            delete media.dbReqMeta[reqId]
            if (media.dbPendingFeed !== null) {
                const next = media.dbPendingFeed
                media.dbPendingFeed = null
                Qt.callLater(() => next.kind === "popular" ? media.dbFetchPopular(next.page, next.append) : media.dbFetchPosts(next.page, next.append))
                return
            }
            if (reqId !== media.dbReqId) return
            media.dbLoading = false
            media.dbError = qsTr("Failed to connect to Booru — check Auto DNS or host settings.")
        }
        onFinished: {
            const meta = media.dbReqMeta[reqId]
            delete media.dbReqMeta[reqId]
            if (media.dbPendingFeed !== null) {
                const next = media.dbPendingFeed
                media.dbPendingFeed = null
                Qt.callLater(() => next.kind === "popular" ? media.dbFetchPopular(next.page, next.append) : media.dbFetchPosts(next.page, next.append))
                return
            }
            if (reqId !== media.dbReqId) return
            const isAppend = meta ? !!meta.append : !!appendMode
            const d = dbFeedProc.data
            if (!d || !d.ok) {
                media.dbError = (d && d.error) ? d.error : qsTr("Booru request failed.")
                if (!isAppend) media.dbItems = []
                media.dbLoading = false
                return
            }
            const list = media.cloneItems(d.items)
            media.dbPage = d.page || (meta ? meta.page : 1)
            media.dbHasMore = !!d.hasMore
            if (isAppend) {
                const prev = media.toJsArray(media.dbItems)
                const seen = {}
                const merged = []
                for (let i = 0; i < prev.length; i++) {
                    const ex = prev[i]
                    if (ex && ex.id !== undefined) {
                        const k = String(ex.id)
                        seen[k] = true
                        merged.push(ex)
                    }
                }
                for (let i = 0; i < list.length; i++) {
                    const nw = list[i]
                    if (nw && nw.id !== undefined) {
                        const k = String(nw.id)
                        if (!seen[k]) { seen[k] = true; merged.push(nw) }
                    }
                }
                if (merged.length <= prev.length)
                    media.dbHasMore = false
                media.dbItems = merged
            } else {
                media.dbItems = list
            }
            media.dbLoading = false
        }
    }

    Timer {
        id: dbDetailDebounceTimer
        interval: 120
        onTriggered: media.dispatchPendingDbDetail()
    }

    Process {
        id: dbPostDetailProc
        property int reqId: 0
        property string targetId: ""

        format: "json"
        timeout: 22000
        onFailed: {
            if (reqId === media.dbDetailReqId && targetId === media.dbDetailTargetId)
                media.dbDetailLoading = false
            if (media.dbDetailPendingId !== "")
                Qt.callLater(() => media.dispatchPendingDbDetail())
        }
        onFinished: {
            const matchesCurrent = reqId === media.dbDetailReqId && targetId === media.dbDetailTargetId
            if (matchesCurrent) {
                media.dbDetailLoading = false
                const d = dbPostDetailProc.data
                const curId = media.dbDetailPost ? String(media.dbDetailPost.id || "") : ""
                if (d && d.ok && d.post && String(d.post.id || "") === targetId && (curId === "" || curId === targetId)) {
                    media.dbDetailPost = d.post
                    if (d.post.isFavorited) {
                        const fm = Object.assign({}, media.dbFavPostMap)
                        fm[String(d.post.id)] = true
                        media.dbFavPostMap = fm
                        media.dbStateRev++
                    }
                }
            }
            if (media.dbDetailPendingId !== "")
                Qt.callLater(() => media.dispatchPendingDbDetail())
        }
    }

    Process {
        id: dbAcProc
        format: "json"
        timeout: 8000
        onFinished: {
            const d = dbAcProc.data
            if (d && d.ok)
                media.dbAutocomplete = media.toJsArray(d.items)
        }
    }

    Process {
        id: dbFavOpProc
        property string postId: ""

        format: "json"
        timeout: 15000
        onFailed: {
            media.dbFavBusy = false
            media.showToast(qsTr("Favorite update failed"))
            media.drainDbFavQueue()
        }
        onFinished: {
            media.dbFavBusy = false
            const d = dbFavOpProc.data
            if (d && d.ok) {
                const fm = Object.assign({}, media.dbFavPostMap)
                if (d.favorited) fm[postId] = true
                else delete fm[postId]
                media.dbFavPostMap = fm
                media.dbStateRev++
                media.showToast(d.favorited ? qsTr("Added post #%1 to Booru favorites").arg(postId) : qsTr("Removed post #%1 from favorites").arg(postId))
            } else {
                media.showToast((d && d.error) ? d.error : qsTr("Favorite update failed"))
            }
            media.drainDbFavQueue()
        }
    }

    Process {
        id: dbVoteProc
        property string postId: ""
        property int targetScore: 0

        format: "json"
        timeout: 12000
        onFailed: {
            media.dbVoteBusy = false
            media.showToast(qsTr("Vote failed"))
            media.drainDbVoteQueue()
        }
        onFinished: {
            media.dbVoteBusy = false
            const d = dbVoteProc.data
            if (d && d.ok) {
                const vm = Object.assign({}, media.dbVotedMap)
                if (targetScore === 0) delete vm[postId]
                else vm[postId] = targetScore
                media.dbVotedMap = vm
                media.dbStateRev++
                media.showToast(targetScore > 0 ? qsTr("Upvoted #%1").arg(postId) : targetScore < 0 ? qsTr("Downvoted #%1").arg(postId) : qsTr("Removed vote"))
            } else {
                media.showToast((d && d.error) ? d.error : qsTr("Vote failed"))
            }
            media.drainDbVoteQueue()
        }
    }

    Process {
        id: dbFavGroupsProc
        format: "json"
        timeout: 15000
        onFinished: {
            const d = dbFavGroupsProc.data
            if (d && d.ok)
                media.dbFavGroups = media.toJsArray(d.items)
        }
    }

    Process {
        id: dbFavGroupOpProc
        format: "json"
        timeout: 15000
        onFinished: {
            const d = dbFavGroupOpProc.data
            if (d && d.ok) {
                media.showToast(d.action === "remove" ? qsTr("Removed from favorite group") : qsTr("Added to favorite group"))
                media.dbFetchFavGroups()
            } else {
                media.showToast((d && d.error) ? d.error : qsTr("Favorite group action failed"))
            }
        }
    }

    Process {
        id: dbPoolsProc
        property bool appendMode: false

        format: "json"
        timeout: 20000
        onFailed: {
            if (media.dbPendingPools !== null) {
                const next = media.dbPendingPools
                media.dbPendingPools = null
                Qt.callLater(() => media.dbFetchPools(next.q, next.page, next.append))
                return
            }
            media.dbPoolsLoading = false
        }
        onFinished: {
            if (media.dbPendingPools !== null) {
                const next = media.dbPendingPools
                media.dbPendingPools = null
                Qt.callLater(() => media.dbFetchPools(next.q, next.page, next.append))
                return
            }
            media.dbPoolsLoading = false
            const d = dbPoolsProc.data
            if (d && d.ok) {
                const list = media.toJsArray(d.items)
                media.dbPoolsPage = d.page || 1
                media.dbPoolsHasMore = !!d.hasMore
                if (appendMode) {
                    const prev = media.toJsArray(media.dbPools)
                    const seen = {}
                    const merged = []
                    for (let i = 0; i < prev.length; i++) {
                        const ex = prev[i]
                        if (ex && ex.id !== undefined) { seen[String(ex.id)] = true; merged.push(ex) }
                    }
                    for (let i = 0; i < list.length; i++) {
                        const nw = list[i]
                        if (nw && nw.id !== undefined && !seen[String(nw.id)]) { seen[String(nw.id)] = true; merged.push(nw) }
                    }
                    media.dbPools = merged
                } else {
                    media.dbPools = list
                }
            }
        }
    }

    Process {
        id: dbArtistsProc
        property bool appendMode: false

        format: "json"
        timeout: 20000
        onFailed: {
            if (media.dbPendingArtists !== null) {
                const next = media.dbPendingArtists
                media.dbPendingArtists = null
                Qt.callLater(() => media.dbFetchArtists(next.q, next.page, next.append))
                return
            }
            media.dbArtistsLoading = false
        }
        onFinished: {
            if (media.dbPendingArtists !== null) {
                const next = media.dbPendingArtists
                media.dbPendingArtists = null
                Qt.callLater(() => media.dbFetchArtists(next.q, next.page, next.append))
                return
            }
            media.dbArtistsLoading = false
            const d = dbArtistsProc.data
            if (d && d.ok) {
                const list = media.toJsArray(d.items)
                media.dbArtistsPage = d.page || 1
                media.dbArtistsHasMore = !!d.hasMore
                if (appendMode) {
                    const prev = media.toJsArray(media.dbArtists)
                    const seen = {}
                    const merged = []
                    for (let i = 0; i < prev.length; i++) {
                        const ex = prev[i]
                        const k = ex ? String(ex.id || ex.name || "") : ""
                        if (k !== "") { seen[k] = true; merged.push(ex) }
                    }
                    for (let i = 0; i < list.length; i++) {
                        const nw = list[i]
                        const k = nw ? String(nw.id || nw.name || "") : ""
                        if (k !== "" && !seen[k]) { seen[k] = true; merged.push(nw) }
                    }
                    media.dbArtists = merged
                } else {
                    media.dbArtists = list
                }
            }
        }
    }

    Process {
        id: dbSavedProc
        format: "json"
        timeout: 15000
        onFinished: {
            const d = dbSavedProc.data
            if (d && d.ok)
                media.dbSavedSearches = media.toJsArray(d.items)
        }
    }

    Process {
        id: dbWikiProc
        format: "json"
        timeout: 15000
        onFailed: media.dbWikiLoading = false
        onFinished: {
            media.dbWikiLoading = false
            const d = dbWikiProc.data
            if (d && d.ok)
                media.dbWikiData = d
        }
    }

    Process {
        id: dbBlacklistProc
        format: "json"
        timeout: 15000
        onFinished: {
            const d = dbBlacklistProc.data
            if (d && d.ok)
                media.showToast(qsTr("Synced blacklist to your Booru account"))
            else
                media.showToast((d && d.error) ? d.error : qsTr("Blacklist sync failed"))
        }
    }

    Process {
        id: dlProc
        property bool applyAfter: false
        property string targetUrl: ""
        property string targetFilename: ""
        property string targetBatchKey: ""

        function finishItem(ok: bool, path: string, errMsg: string) {
            const url = dlProc.targetUrl
            const wasWp = dlProc.applyAfter
            const bKey = dlProc.targetBatchKey
            media.downloadingFile = false
            media.dlActiveUrl = ""
            media.dlActiveIsWallpaper = false
            media.dlActiveBatchKey = ""
            if (ok && path) {
                if (wasWp)
                    media.applyWallpaperFile(path)
                media.downloadCompleted(url, true, wasWp, bKey)
            } else {
                if (bKey !== "") {
                    const nextFailed = Object.assign({}, media.dlBatchFailed)
                    nextFailed[bKey] = true
                    media.dlBatchFailed = nextFailed
                }
                media.downloadCompleted(url, false, wasWp, bKey)
                if (bKey === "")
                    media.showToastStyled(errMsg || qsTr("Download failed"), "error")
            }
            if (bKey !== "") {
                let hasMoreInBatch = false
                for (let i = 0; i < media.dlQueue.length; i++) {
                    if (media.dlQueue[i] && media.dlQueue[i].batchKey === bKey) {
                        hasMoreInBatch = true
                        break
                    }
                }
                if (!hasMoreInBatch) {
                    const batchOk = !media.dlBatchFailed[bKey]
                    if (media.dlBatchFailed[bKey]) {
                        const nextFailed = Object.assign({}, media.dlBatchFailed)
                        delete nextFailed[bKey]
                        media.dlBatchFailed = nextFailed
                    }
                    media.downloadBatchCompleted(bKey, batchOk)
                    if (!batchOk)
                        media.showToastStyled(qsTr("Some downloads failed"), "error")
                }
            }
            media.dlStateRev++
            if (media.dlQueue.length > 0)
                media.drainDownloadQueue()
        }

        format: "json"
        timeout: 65000
        onFailed: finishItem(false, "", qsTr("Download failed"))
        onFinished: {
            const d = dlProc.data
            if (d && d.ok && d.path)
                finishItem(true, String(d.path), "")
            else
                finishItem(false, "", (d && d.error) ? String(d.error) : qsTr("Download failed"))
        }
    }

    Process {
        id: explorerProc
        format: "none"
        timeout: 6000
    }
}
