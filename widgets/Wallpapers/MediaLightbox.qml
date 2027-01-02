pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// Unified full-post Lightbox & Inspector overlay for both Pawchive (multi-attachment posts,
// carousel, readable text, links, comments, revisions, prev/next) and Danbooru (Sample/Original,
// zoom/pan, color-coded clickable tags + inline Wiki, Upvote/Downvote, Fav Groups, Comments).
Rectangle {
    id: box

    required property var media
    property string ownerWindowTitle: "MatterWallpapersManager"
    property string source: ""       // "pawchive" | "danbooru"
    property bool open: false
    property int mediaIndex: 0
    property real zoomLevel: 1.0
    property bool dbShowOriginal: false
    property bool showSidebar: true
    property bool showFavGroupPicker: false

    // Native in-lightbox MFPlay video & audio player state (progressive streaming via loopback relay)
    property string videoState: "stopped" // "stopped" | "loading" | "playing" | "paused" | "error"
    property real videoPos: 0
    property real videoDur: 0
    property real videoVol: 0.85
    property bool videoMuted: false
    property bool videoLoop: true
    property real videoDlProgress: 0
    property real videoDlBytes: 0
    property real videoDlTotal: 0
    property bool videoStreaming: true
    property string videoError: ""
    property bool videoSeeking: false
    property real videoSeekPreview: 0
    property string activeVideoUrlSent: ""
    property bool activeVideoAudioOnly: false
    property int videoReqGen: 0
    property string lastPwPostKey: ""
    property string lastDbPostId: ""
    // Ephemeral button feedback (not remembered across posts or reopen)
    property string justDownloadedUrl: ""
    property string justDownloadedBatchKey: ""
    property string justAppliedUrl: ""

    signal closeRequested
    signal navigatePost(int delta)
    signal searchDanbooruTag(string tag, string mode) // mode: "replace" | "add" | "exclude"
    signal openDanbooruPool(string poolId, string poolName)
    signal openPawchiveCreator(string service, string creatorId, string name)
    signal searchPawchiveTag(string tag)
    signal cropRequested(string rawUrl, string suggestedName, string referer)

    function copyText(txt: string, label: string) {
        if (!txt)
            return
        clipHelper.text = txt
        clipHelper.selectAll()
        clipHelper.copy()
        media.showToast(label || qsTr("Copied to clipboard"))
    }

    TextEdit {
        id: clipHelper
        visible: false
    }

    readonly property real cornerR: Math.max(0, box.media.settings.popupRadius - 1)
    visible: open
    radius: cornerR
    color: Qt.alpha("#070910", 0.985)
    z: 20

    readonly property var pwPost: source === "pawchive" ? media.pwDetailPost : null
    readonly property var dbPost: source === "danbooru" ? media.dbDetailPost : null

    readonly property var pwMediaList: pwPost ? media.toJsArray(pwPost.media) : []
    readonly property var curPwMedia: (pwMediaList.length > 0 && mediaIndex >= 0 && mediaIndex < pwMediaList.length)
        ? pwMediaList[mediaIndex] : null

    readonly property string activeImageUrl: {
        if (source === "pawchive") {
            if (curPwMedia) {
                if (curPwMedia.kind === "image" || curPwMedia.kind === "gif")
                    return media.mediaUrl(curPwMedia.fullUrl || curPwMedia.thumbUrl || "")
                return ""
            }
            return pwPost ? media.mediaUrl(pwPost.fullUrl || pwPost.thumbUrl || "") : ""
        }
        if (source === "danbooru" && dbPost) {
            if (dbPost.mediaKind === "video")
                return media.mediaUrl(dbPost.thumbUrl || "")
            return media.mediaUrl(dbShowOriginal ? (dbPost.fileUrl || dbPost.sampleUrl || "") : (dbPost.sampleUrl || dbPost.fileUrl || ""))
        }
        return ""
    }

    readonly property string activeThumbUrl: {
        if (source === "pawchive") {
            if (curPwMedia && curPwMedia.thumbUrl)
                return media.mediaUrl(curPwMedia.thumbUrl)
            return pwPost ? media.mediaUrl(pwPost.thumbUrl || "") : ""
        }
        if (source === "danbooru" && dbPost)
            return media.mediaUrl(dbPost.thumbUrl || "")
        return ""
    }

    readonly property string activeRawImageUrl: {
        if (source === "pawchive") {
            if (curPwMedia)
                return curPwMedia.fullUrl || curPwMedia.thumbUrl || ""
            return pwPost ? (pwPost.fullUrl || pwPost.thumbUrl || "") : ""
        }
        if (source === "danbooru" && dbPost)
            return dbShowOriginal ? (dbPost.fileUrl || dbPost.sampleUrl || "") : (dbPost.sampleUrl || dbPost.fileUrl || "")
        return ""
    }

    readonly property string activeRawVideoUrl: {
        if (source === "pawchive") {
            if (curPwMedia && (curPwMedia.kind === "video" || curPwMedia.kind === "audio"))
                return curPwMedia.fullUrl || ""
            return ""
        }
        if (source === "danbooru" && dbPost && dbPost.mediaKind === "video") {
            const ext = String(dbPost.fileExt || "").toLowerCase()
            if (ext === "zip") {
                const s = String(dbPost.sampleUrl || "")
                if (/\.(webm|mp4)(\?|#|$)/i.test(s))
                    return s
                return ""
            }
            return dbPost.fileUrl || dbPost.sampleUrl || ""
        }
        return ""
    }

    readonly property bool isGif: {
        if (source === "pawchive")
            return curPwMedia !== null && curPwMedia.kind === "gif"
        return source === "danbooru" && dbPost !== null && dbPost.mediaKind === "gif"
    }

    readonly property bool isVideo: {
        if (source === "pawchive")
            return curPwMedia !== null && curPwMedia.kind === "video"
        return source === "danbooru" && dbPost !== null && dbPost.mediaKind === "video"
    }

    readonly property bool isAudio: source === "pawchive" && curPwMedia !== null && curPwMedia.kind === "audio"

    readonly property bool isPlayableMedia: isVideo || isAudio

    readonly property bool isPendingPwVideo: source === "pawchive" && pwPost !== null
        && pwMediaList.length === 0 && media.pwDetailLoading
        && ((pwPost.videoCount || 0) > 0 || (pwPost.audioCount || 0) > 0)

    readonly property bool isNonVisualFile: source === "pawchive" && curPwMedia !== null
        && curPwMedia.kind !== "image" && curPwMedia.kind !== "gif"
        && curPwMedia.kind !== "video" && curPwMedia.kind !== "audio"

    function formatVideoTime(sec: real): string {
        const total = Math.max(0, Math.floor(Number(sec) || 0))
        const m = Math.floor(total / 60)
        const s = total % 60
        return `${m}:${s < 10 ? "0" : ""}${s}`
    }

    function vidReq(pathAndQuery: string, callback: var) {
        if (!media || media.relayPort <= 0 || media.relayToken === "")
            return
        const gen = videoReqGen
        const xhr = new XMLHttpRequest()
        xhr.open("GET", "http://127.0.0.1:" + media.relayPort + pathAndQuery)
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE)
                return
            if (typeof callback === "function") {
                let parsed = null
                try {
                    if (xhr.status === 200 && xhr.responseText)
                        parsed = JSON.parse(xhr.responseText)
                } catch (e) {}
                callback(parsed, xhr.status, gen)
            }
        }
        xhr.send()
    }

    function computeVideoRelRect(): var {
        const w = box.Window.window
        if (!w || !w.visible || w.width <= 0 || w.height <= 0 || videoViewport.width <= 20 || videoViewport.height <= 20)
            return null
        const pt = videoViewport.mapToItem(null, 0, 0)
        const rx = Math.max(0.0, Math.min(0.95, pt.x / w.width))
        const ry = Math.max(0.0, Math.min(0.95, pt.y / w.height))
        const rw = Math.max(0.05, Math.min(1.0 - rx, videoViewport.width / w.width))
        const rh = Math.max(0.05, Math.min(1.0 - ry, videoViewport.height / w.height))
        return { rx: rx, ry: ry, rw: rw, rh: rh }
    }

    function stopVideo() {
        videoReqGen++
        videoStartTimer.stop()
        videoRectTimer.stop()
        videoPollTimer.stop()
        const hadVideo = activeVideoUrlSent !== "" || videoState !== "stopped"
        activeVideoUrlSent = ""
        videoState = "stopped"
        videoPos = 0
        videoDur = 0
        videoDlProgress = 0
        videoDlBytes = 0
        videoDlTotal = 0
        videoError = ""
        videoSeeking = false
        if (hadVideo && media && media.relayPort > 0 && media.relayToken !== "") {
            vidReq("/vid/cmd?t=" + media.relayToken + "&op=stop", null)
        }
    }

    function startVideo(rawUrl: string) {
        if (!rawUrl || !box.open || !box.isPlayableMedia)
            return
        if (!media || media.relayPort <= 0 || media.relayToken === "") {
            if (media) media.ensureRelay()
            return
        }
        const audioMode = box.isAudio
        const rect = audioMode ? { rx: 0.1, ry: 0.1, rw: 0.5, rh: 0.5 } : computeVideoRelRect()
        if (!rect) {
            videoStartTimer.restart()
            return
        }
        videoReqGen++
        activeVideoUrlSent = rawUrl
        activeVideoAudioOnly = audioMode
        videoState = "loading"
        videoStreaming = true
        videoPos = 0
        videoDur = 0
        videoDlProgress = 0
        videoDlBytes = 0
        videoDlTotal = 0
        videoError = ""
        videoSeeking = false
        const b64 = media.toBase64UrlUtf8(rawUrl)
        const q = "/vid/open?t=" + media.relayToken
            + "&u=" + b64
            + "&rx=" + rect.rx.toFixed(5)
            + "&ry=" + rect.ry.toFixed(5)
            + "&rw=" + rect.rw.toFixed(5)
            + "&rh=" + rect.rh.toFixed(5)
            + "&loop=" + (videoLoop ? "1" : "0")
            + "&vol=" + videoVol.toFixed(2)
            + "&muted=" + (videoMuted ? "1" : "0")
            + "&audio=" + (audioMode ? "1" : "0")
            + "&owner=" + encodeURIComponent(box.ownerWindowTitle || "MatterWallpapersManager")
        vidReq(q, (d, st, gen) => {
            if (gen !== box.videoReqGen)
                return
            if (!box.open || !box.isPlayableMedia || box.activeRawVideoUrl !== rawUrl) {
                box.stopVideo()
                return
            }
            if (!d || !d.ok) {
                box.videoState = "error"
                box.videoError = (d && d.error) ? String(d.error) : qsTr("Media player could not start")
                videoPollTimer.stop()
                return
            }
            videoPollTimer.restart()
        })
        videoPollTimer.restart()
    }

    function syncVideoPlayback() {
        if (!box.open || !box.isPlayableMedia || box.activeRawVideoUrl === "") {
            if (activeVideoUrlSent !== "" || videoState !== "stopped")
                stopVideo()
            return
        }
        const w = box.Window.window
        if (!w || !w.visible)
            return
        if (media.relayPort <= 0 || media.relayToken === "") {
            media.ensureRelay()
            return
        }
        if (activeVideoUrlSent !== box.activeRawVideoUrl || activeVideoAudioOnly !== box.isAudio || videoState === "stopped")
            startVideo(box.activeRawVideoUrl)
        else if (!box.isAudio)
            syncVideoRect()
    }

    function syncVideoRect() {
        if (!box.open || !box.isVideo || activeVideoUrlSent === "")
            return
        const rect = computeVideoRelRect()
        if (!rect)
            return
        vidReq("/vid/rect?t=" + media.relayToken
            + "&rx=" + rect.rx.toFixed(5)
            + "&ry=" + rect.ry.toFixed(5)
            + "&rw=" + rect.rw.toFixed(5)
            + "&rh=" + rect.rh.toFixed(5), null)
    }

    function sendVideoCmd(op: string, val: real) {
        if (!media || media.relayPort <= 0 || media.relayToken === "")
            return
        const extra = (op === "seek" || op === "vol" || op === "mute" || op === "loop")
            ? ("&val=" + Number(val).toFixed(3)) : ""
        vidReq("/vid/cmd?t=" + media.relayToken + "&op=" + op + extra, (d, st, gen) => {
            if (gen !== box.videoReqGen || !d || !d.ok)
                return
            if (typeof d.state === "string") box.videoState = d.state
            if (!box.videoSeeking && typeof d.pos === "number") box.videoPos = d.pos
            if (typeof d.dur === "number") box.videoDur = d.dur
        })
    }

    function toggleVideoPlay() {
        if (!box.isPlayableMedia || box.activeRawVideoUrl === "")
            return
        if (videoState === "error" || videoState === "stopped") {
            startVideo(box.activeRawVideoUrl)
            return
        }
        sendVideoCmd(videoState === "playing" ? "pause" : "play", 0)
    }

    function toggleVideoMute() {
        videoMuted = !videoMuted
        sendVideoCmd("mute", videoMuted ? 1 : 0)
    }

    function toggleVideoLoop() {
        videoLoop = !videoLoop
        sendVideoCmd("loop", videoLoop ? 1 : 0)
    }

    function setVideoVolume(v: real) {
        const clamped = Math.max(0.0, Math.min(1.0, Number(v) || 0))
        videoVol = clamped
        if (clamped > 0.01 && videoMuted)
            videoMuted = false
        sendVideoCmd("vol", clamped)
    }

    function seekVideoBy(deltaSec: real) {
        if (!box.isPlayableMedia || videoDur <= 0)
            return
        const target = Math.max(0, Math.min(videoDur, videoPos + deltaSec))
        videoPos = target
        sendVideoCmd("seek", target)
    }

    Connections {
        target: box.media
        function onRelayPortChanged() {
            if (box.open && box.isPlayableMedia && box.media.relayPort > 0)
                videoStartTimer.restart()
        }
        function onDownloadCompleted(url, ok, isWallpaper, batchKey) {
            if (!box.open || !ok)
                return
            if (isWallpaper)
                box.justAppliedUrl = url
            else if (batchKey === "")
                box.justDownloadedUrl = url
        }
        function onDownloadBatchCompleted(batchKey, ok) {
            if (!box.open || !ok || batchKey === "")
                return
            box.justDownloadedBatchKey = batchKey
        }
    }

    Timer {
        id: videoStartTimer
        interval: 110
        onTriggered: box.syncVideoPlayback()
    }

    Timer {
        id: videoRectTimer
        interval: 30
        onTriggered: box.syncVideoRect()
    }

    Timer {
        id: videoPollTimer
        interval: box.videoState === "paused" ? 900 : 200
        repeat: true
        onTriggered: {
            if (!box.open || !box.isPlayableMedia || box.activeVideoUrlSent === "") {
                stop()
                return
            }
            box.vidReq("/vid/status?t=" + box.media.relayToken, (d, st, gen) => {
                if (gen !== box.videoReqGen || !d || !d.ok)
                    return
                if (typeof d.state === "string") box.videoState = d.state
                if (!box.videoSeeking && typeof d.pos === "number") box.videoPos = d.pos
                if (typeof d.dur === "number") box.videoDur = d.dur
                if (typeof d.dlProgress === "number") box.videoDlProgress = d.dlProgress
                if (typeof d.dlBytes === "number") box.videoDlBytes = d.dlBytes
                if (typeof d.dlTotal === "number") box.videoDlTotal = d.dlTotal
                if (typeof d.streaming === "boolean") box.videoStreaming = d.streaming
                if (typeof d.error === "string") box.videoError = d.error
                if (d.state === "error" || d.state === "stopped")
                    videoPollTimer.stop()
            })
        }
    }

    onActiveRawVideoUrlChanged: {
        if (!open || !isPlayableMedia || activeRawVideoUrl === "") {
            stopVideo()
        } else if (activeVideoUrlSent !== activeRawVideoUrl) {
            if (activeVideoUrlSent !== "" || videoState !== "stopped")
                stopVideo()
            videoStartTimer.restart()
        }
    }
    onShowSidebarChanged: {
        if (open && isVideo)
            videoRectTimer.restart()
    }
    onMediaIndexChanged: {
        justDownloadedUrl = ""
        justAppliedUrl = ""
        if (open) {
            if (!isPlayableMedia || activeRawVideoUrl === "")
                stopVideo()
            else if (activeVideoUrlSent !== activeRawVideoUrl || activeVideoAudioOnly !== isAudio) {
                stopVideo()
                videoStartTimer.restart()
            }
        }
    }
    onPwPostChanged: {
        const nextKey = pwPost ? String(pwPost.key || "") : ""
        if (nextKey !== lastPwPostKey) {
            lastPwPostKey = nextKey
            mediaIndex = 0
            zoomLevel = 1.0
            zoomFlick.contentX = 0
            zoomFlick.contentY = 0
            justDownloadedUrl = ""
            justDownloadedBatchKey = ""
            justAppliedUrl = ""
            // Stop previous video immediately so the old frame never lingers while the new post loads
            stopVideo()
        }
        if (open) {
            if (isPlayableMedia && activeRawVideoUrl !== "" && activeVideoUrlSent !== activeRawVideoUrl)
                videoStartTimer.restart()
            else if (!isPlayableMedia && !isPendingPwVideo)
                stopVideo()
        }
    }
    onDbPostChanged: {
        const nextId = dbPost ? String(dbPost.id || "") : ""
        if (nextId !== lastDbPostId) {
            lastDbPostId = nextId
            zoomLevel = 1.0
            zoomFlick.contentX = 0
            zoomFlick.contentY = 0
            showFavGroupPicker = false
            justDownloadedUrl = ""
            justAppliedUrl = ""
            stopVideo()
            if (open && isPlayableMedia && activeRawVideoUrl !== "")
                videoStartTimer.restart()
        } else if (open && isPlayableMedia && activeRawVideoUrl !== "" && activeVideoUrlSent !== activeRawVideoUrl) {
            stopVideo()
            videoStartTimer.restart()
        }
    }
    onOpenChanged: {
        justDownloadedUrl = ""
        justDownloadedBatchKey = ""
        justAppliedUrl = ""
        if (open) {
            lastPwPostKey = pwPost ? String(pwPost.key || "") : ""
            lastDbPostId = dbPost ? String(dbPost.id || "") : ""
            if (mediaIndex < 0 || mediaIndex >= Math.max(1, pwMediaList.length))
                mediaIndex = 0
            zoomLevel = 1.0
            zoomFlick.contentX = 0
            zoomFlick.contentY = 0
            showFavGroupPicker = false
            stopVideo()
            videoStartTimer.restart()
        } else {
            lastPwPostKey = ""
            lastDbPostId = ""
            mediaIndex = 0
            stopVideo()
            if (media && typeof media.cancelDetailFetch === "function")
                media.cancelDetailFetch()
        }
    }
    Component.onDestruction: stopVideo()

    function setZoom(nextZoom: real) {
        const clamped = Math.round(Math.max(0.25, Math.min(4.0, Number(nextZoom) || 1.0)) * 100) / 100
        if (clamped === zoomLevel)
            return
        const cxRatio = zoomFlick.contentWidth > 0 ? (zoomFlick.contentX + zoomFlick.width / 2) / zoomFlick.contentWidth : 0.5
        const cyRatio = zoomFlick.contentHeight > 0 ? (zoomFlick.contentY + zoomFlick.height / 2) / zoomFlick.contentHeight : 0.5
        zoomLevel = clamped
        Qt.callLater(() => {
            const maxX = Math.max(0, zoomFlick.contentWidth - zoomFlick.width)
            const maxY = Math.max(0, zoomFlick.contentHeight - zoomFlick.height)
            zoomFlick.contentX = Math.max(0, Math.min(maxX, Math.round(cxRatio * zoomFlick.contentWidth - zoomFlick.width / 2)))
            zoomFlick.contentY = Math.max(0, Math.min(maxY, Math.round(cyRatio * zoomFlick.contentHeight - zoomFlick.height / 2)))
        })
    }

    readonly property bool canStepPrev: true
    readonly property bool canStepNext: true

    function stepMedia(delta: int) {
        if (source === "pawchive") {
            const next = mediaIndex + delta
            if (pwMediaList.length > 1 && next >= 0 && next < pwMediaList.length) {
                mediaIndex = next
                zoomLevel = 1.0
                return
            }
        }
        navigatePost(delta)
    }

    // Consume background clicks cleanly (never swallow Back/Forward mouse buttons!)
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        onClicked: {}
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // ── LIGHTBOX TOP BAR ──
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 42
            topLeftRadius: box.cornerR
            topRightRadius: box.cornerR
            color: Qt.alpha("#0C0F18", 0.92)

            Rectangle {
                anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                height: 1; color: box.media.settings.dividerColor
            }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 10
                spacing: 8

                // Title / ID
                Text {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    elide: Text.ElideRight
                    color: "#FFFFFF"
                    font: box.media.settings.popupSmallFont
                    text: {
                        if (box.source === "pawchive" && box.pwPost) {
                            const cnt = box.pwMediaList.length > 1 ? ` [${box.mediaIndex + 1}/${box.pwMediaList.length}]` : ""
                            const fn = (box.curPwMedia && (box.isPlayableMedia || box.isNonVisualFile) && box.curPwMedia.name) ? ` · ${box.curPwMedia.name}` : ""
                            return `${box.pwPost.title || "Post"}${cnt}${fn}`
                        }
                        if (box.source === "danbooru" && box.dbPost) {
                            const art = box.media.toJsArray(box.dbPost.artists).join(", ")
                            return `#${box.dbPost.id}${art ? " · " + art : ""} · ${box.dbPost.width}×${box.dbPost.height} ${String(box.dbPost.fileExt || "").toUpperCase()}`
                        }
                        return ""
                    }
                }

                // Sample / Original toggle (Danbooru)
                Rectangle {
                    visible: box.source === "danbooru" && box.dbPost !== null && box.dbPost.mediaKind !== "video"
                    Layout.preferredHeight: 24
                    Layout.preferredWidth: origTxt.implicitWidth + 14
                    radius: 6
                    color: box.dbShowOriginal ? Qt.alpha(box.media.settings.accentColor, 0.28) : box.media.settings.cardColor
                    border.width: 1
                    border.color: box.dbShowOriginal ? box.media.settings.accentColor : box.media.settings.cardBorderColor
                    Text {
                        id: origTxt
                        anchors.centerIn: parent
                        text: box.dbShowOriginal ? qsTr("Original") : qsTr("Sample")
                        color: "#FFFFFF"
                        font: box.media.settings.popupMicroFont
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: box.dbShowOriginal = !box.dbShowOriginal
                    }
                }

                // Zoom controls (images / GIFs only — static buttons so hover never flickers on zoom change)
                RowLayout {
                    visible: !box.isPlayableMedia && !box.isNonVisualFile
                    spacing: 4

                    Rectangle {
                        Layout.preferredHeight: 24
                        Layout.preferredWidth: 26
                        radius: 6
                        color: zOutH.containsMouse ? box.media.settings.hoverColor : box.media.settings.cardColor
                        border.width: 1
                        border.color: box.media.settings.cardBorderColor
                        Text { anchors.centerIn: parent; text: "−"; color: "#FFFFFF"; font: box.media.settings.popupMicroFont }
                        MouseArea {
                            id: zOutH; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: box.setZoom(box.zoomLevel - 0.25)
                        }
                    }

                    Rectangle {
                        Layout.preferredHeight: 24
                        Layout.preferredWidth: Math.max(42, zPctLbl.implicitWidth + 12)
                        radius: 6
                        color: zRstH.containsMouse ? box.media.settings.hoverColor : box.media.settings.cardColor
                        border.width: 1
                        border.color: box.zoomLevel !== 1.0 ? box.media.settings.accentColor : box.media.settings.cardBorderColor
                        Text {
                            id: zPctLbl
                            anchors.centerIn: parent
                            text: `${Math.round(box.zoomLevel * 100)}%`
                            color: "#FFFFFF"
                            font: box.media.settings.popupMicroFont
                        }
                        MouseArea {
                            id: zRstH; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: box.setZoom(1.0)
                        }
                    }

                    Rectangle {
                        Layout.preferredHeight: 24
                        Layout.preferredWidth: 26
                        radius: 6
                        color: zInH.containsMouse ? box.media.settings.hoverColor : box.media.settings.cardColor
                        border.width: 1
                        border.color: box.media.settings.cardBorderColor
                        Text { anchors.centerIn: parent; text: "+"; color: "#FFFFFF"; font: box.media.settings.popupMicroFont }
                        MouseArea {
                            id: zInH; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: box.setZoom(box.zoomLevel + 0.25)
                        }
                    }
                }

                // Toggle info sidebar
                Rectangle {
                    Layout.preferredHeight: 24
                    Layout.preferredWidth: 26
                    radius: 6
                    color: box.showSidebar ? Qt.alpha(box.media.settings.accentColor, 0.28) : box.media.settings.cardColor
                    border.width: 1; border.color: box.media.settings.cardBorderColor
                    Text {
                        anchors.centerIn: parent
                        text: box.media.theme.icons.sidebar
                        color: "#FFFFFF"
                        font.family: box.media.theme.iconFontFamily
                        font.pixelSize: 13 + box.media.theme.iconSizeAdjust
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: box.showSidebar = !box.showSidebar
                    }
                }

                // Close lightbox
                Rectangle {
                    Layout.preferredHeight: 24
                    Layout.preferredWidth: clsLbTxt.implicitWidth + 16
                    radius: 6
                    color: clsLbH.containsMouse ? Qt.alpha(box.media.settings.criticalColor, 0.30) : box.media.settings.cardColor
                    border.width: 1; border.color: box.media.settings.cardBorderColor
                    Text {
                        id: clsLbTxt
                        anchors.centerIn: parent
                        text: qsTr("× Close")
                        color: "#FFFFFF"
                        font: box.media.settings.popupMicroFont
                    }
                    MouseArea {
                        id: clsLbH
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: box.closeRequested()
                    }
                }
            }
        }

        // ── LIGHTBOX BODY: MEDIA STAGE + INSPECTOR SIDEBAR ──
        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 0

            // LEFT: IMAGE / MEDIA STAGE + MULTI-ATTACHMENT CAROUSEL
            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 0

                Item {
                    id: stage
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true

                    // Dedicated native MFPlay video viewport anchor (leaves left/right margin so Prev/Next arrows stay clickable)
                    Item {
                        id: videoViewport
                        anchors.fill: parent
                        anchors.leftMargin: 52
                        anchors.rightMargin: 52
                        anchors.topMargin: 10
                        anchors.bottomMargin: 10
                        onWidthChanged: if (box.open && box.isVideo) videoRectTimer.restart()
                        onHeightChanged: if (box.open && box.isVideo) videoRectTimer.restart()
                        onXChanged: if (box.open && box.isVideo) videoRectTimer.restart()
                        onYChanged: if (box.open && box.isVideo) videoRectTimer.restart()
                    }

                    Flickable {
                        id: zoomFlick
                        anchors.fill: parent
                        interactive: !box.isPlayableMedia && !box.isNonVisualFile && box.zoomLevel > 1.01
                        contentWidth: Math.max(width, Math.round(width * box.zoomLevel))
                        contentHeight: Math.max(height, Math.round(height * box.zoomLevel))
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds

                        Item {
                            width: zoomFlick.contentWidth
                            height: zoomFlick.contentHeight

                            // Scaled image/GIF frame: shrinks cleanly below 100% and expands smoothly up to 400%
                            Item {
                                id: mediaFrame
                                anchors.centerIn: parent
                                width: Math.max(40, Math.round(Math.max(40, zoomFlick.width - 20) * (box.isPlayableMedia ? 1.0 : box.zoomLevel)))
                                height: Math.max(40, Math.round(Math.max(40, zoomFlick.height - 20) * (box.isPlayableMedia ? 1.0 : box.zoomLevel)))

                                // Progressive instant thumbnail preview while full-res image/video buffers or behind audio card
                                // Opacity is gated on Image.Ready so QtQuick never paints the previous post's stale pixmap while loading!
                                Image {
                                    id: thumbImg
                                    readonly property bool wantShow: box.open && box.activeThumbUrl !== "" && !box.isNonVisualFile
                                        && (box.isAudio
                                            ? true
                                            : ((box.isVideo || box.isPendingPwVideo)
                                                ? (box.videoState !== "playing" && box.videoState !== "paused")
                                                : (box.isGif ? !(gifLoader.item && gifLoader.item.status === AnimatedImage.Ready) : mainImg.status !== Image.Ready)))
                                    anchors.fill: parent
                                    visible: wantShow
                                    source: wantShow ? box.activeThumbUrl : ""
                                    fillMode: Image.PreserveAspectFit
                                    smooth: true
                                    asynchronous: true
                                    cache: true
                                    opacity: status === Image.Ready
                                        ? (box.isAudio ? 0.25 : (((!box.isPlayableMedia && mainImg.status === Image.Error) || (box.isPlayableMedia && box.videoState === "error")) ? 0.45 : 1.0))
                                        : 0.0
                                }

                                // Static / High-Res Image (opacity gated on Image.Ready so switching posts never flashes previous image!)
                                Image {
                                    id: mainImg
                                    readonly property bool wantShow: box.open && box.activeImageUrl !== "" && !box.isGif && !box.isPlayableMedia && !box.isPendingPwVideo && !box.isNonVisualFile
                                    anchors.fill: parent
                                    visible: wantShow
                                    source: wantShow ? box.activeImageUrl : ""
                                    fillMode: Image.PreserveAspectFit
                                    smooth: true
                                    asynchronous: true
                                    cache: true
                                    opacity: status === Image.Ready ? 1.0 : 0.0
                                }

                                // Animated GIF
                                Loader {
                                    id: gifLoader
                                    anchors.fill: parent
                                    active: box.open && box.isGif && box.activeImageUrl !== ""
                                    sourceComponent: AnimatedImage {
                                        anchors.fill: parent
                                        source: box.activeImageUrl
                                        fillMode: Image.PreserveAspectFit
                                        playing: true
                                        smooth: true
                                        asynchronous: true
                                    }
                                }
                            }

                            // Double-click image stage to toggle 100% <-> 200% zoom
                            MouseArea {
                                anchors.fill: parent
                                visible: !box.isNonVisualFile && !box.isPlayableMedia
                                acceptedButtons: Qt.LeftButton
                                cursorShape: box.zoomLevel > 1.01 ? Qt.OpenHandCursor : Qt.ArrowCursor
                                onDoubleClicked: box.setZoom(box.zoomLevel > 1.15 ? 1.0 : 2.0)
                            }

                            // Image load error hint (when full image fails)
                            Rectangle {
                                visible: !box.isNonVisualFile && !box.isPlayableMedia && !box.isGif && mainImg.status === Image.Error
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 16
                                height: 28
                                width: imgErrRow.implicitWidth + 18
                                radius: 14
                                color: Qt.alpha("#0B0D14", 0.88)
                                border.width: 1; border.color: Qt.alpha(box.media.settings.criticalColor, 0.55)
                                Row {
                                    id: imgErrRow; anchors.centerIn: parent; spacing: 8
                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: qsTr("Image failed to load")
                                        color: "#FCA5A5"; font: box.media.settings.popupMicroFont
                                    }
                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: qsTr("Open in Browser ↗")
                                        color: box.media.settings.accentColor; font: box.media.settings.popupMicroFont
                                        MouseArea {
                                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                            onClicked: box.media.openExternal(box.activeRawImageUrl)
                                        }
                                    }
                                }
                            }

                            // Video streaming / buffering progress overlay (shown over poster thumbnail while connecting)
                            Rectangle {
                                visible: (box.isVideo && box.activeRawVideoUrl !== "" && box.videoState === "loading") || box.isPendingPwVideo
                                anchors.centerIn: parent
                                width: Math.max(220, vidBufCol.implicitWidth + 32)
                                height: vidBufCol.implicitHeight + 24
                                radius: 12
                                color: Qt.alpha("#090C14", 0.92)
                                border.width: 1
                                border.color: Qt.alpha("#FFFFFF", 0.18)

                                Column {
                                    id: vidBufCol
                                    anchors.centerIn: parent
                                    spacing: 8
                                    Text {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        text: box.videoStreaming
                                            ? qsTr("Streaming video…")
                                            : (box.videoDlTotal > 0
                                                ? qsTr("Buffering video… %1% (%2 / %3)")
                                                    .arg(Math.round(box.videoDlProgress * 100))
                                                    .arg(box.media.formatBytes(box.videoDlBytes))
                                                    .arg(box.media.formatBytes(box.videoDlTotal))
                                                : (box.videoDlBytes > 0
                                                    ? qsTr("Buffering video… %1").arg(box.media.formatBytes(box.videoDlBytes))
                                                    : qsTr("Preparing video player…")))
                                        color: "#FFFFFF"
                                        font: box.media.settings.popupSmallFont
                                    }
                                    Rectangle {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        width: 188
                                        height: 5
                                        radius: 2.5
                                        color: Qt.alpha("#FFFFFF", 0.16)
                                        clip: true
                                        Rectangle {
                                            height: parent.height
                                            radius: 2.5
                                            width: (!box.videoStreaming && box.videoDlTotal > 0) ? Math.max(10, parent.width * box.videoDlProgress) : Math.round(parent.width * 0.42)
                                            color: box.media.settings.accentColor
                                            x: box.videoStreaming ? vidStreamSlide.val : 0
                                            QtObject {
                                                id: vidStreamSlide
                                                property real val: 0
                                                SequentialAnimation on val {
                                                    running: box.open && box.isVideo && box.videoState === "loading" && box.videoStreaming
                                                    loops: Animation.Infinite
                                                    NumberAnimation { from: 0; to: 110; duration: 750; easing.type: Easing.InOutSine }
                                                    NumberAnimation { from: 110; to: 0; duration: 750; easing.type: Easing.InOutSine }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // Crisp In-Lightbox Audio Player Card (.wav, .mp3, .flac, .ogg, .m4a, .aac, .opus)
                            Rectangle {
                                visible: box.isAudio && box.activeRawVideoUrl !== "" && box.videoState !== "error"
                                anchors.centerIn: parent
                                width: Math.min(400, Math.max(290, audCardCol.implicitWidth + 48))
                                height: audCardCol.implicitHeight + 44
                                radius: 16
                                color: Qt.alpha("#101421", 0.95)
                                border.width: 1
                                border.color: Qt.alpha(box.videoState === "playing" ? box.media.settings.accentColor : "#FFFFFF", box.videoState === "playing" ? 0.50 : 0.16)

                                Column {
                                    id: audCardCol
                                    anchors.centerIn: parent
                                    width: parent.width - 40
                                    spacing: 12

                                    // Play/Pause Hero Disc
                                    Rectangle {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        width: 72; height: 72; radius: 36
                                        color: audHeroH.containsMouse ? Qt.alpha(box.media.settings.accentColor, 0.34) : Qt.alpha(box.media.settings.accentColor, 0.22)
                                        border.width: 1.5
                                        border.color: box.media.settings.accentColor
                                        Text {
                                            anchors.centerIn: parent
                                            text: box.videoState === "playing"
                                                ? box.media.theme.icons.pause
                                                : (box.videoState === "loading" ? box.media.theme.icons.music : box.media.theme.icons.play)
                                            color: "#FFFFFF"
                                            font.family: box.media.theme.iconFillFontFamily
                                            font.pixelSize: 30 + box.media.theme.iconSizeAdjust
                                        }
                                        MouseArea {
                                            id: audHeroH
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: box.toggleVideoPlay()
                                        }
                                    }

                                    Text {
                                        width: parent.width
                                        horizontalAlignment: Text.AlignHCenter
                                        elide: Text.ElideMiddle
                                        text: box.curPwMedia ? (box.curPwMedia.name || qsTr("Audio")) : qsTr("Audio")
                                        color: "#FFFFFF"
                                        font: box.media.settings.popupFont
                                    }

                                    Text {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        text: {
                                            if (box.videoState === "loading")
                                                return box.videoStreaming
                                                    ? qsTr("Streaming audio…")
                                                    : (box.videoDlTotal > 0 ? qsTr("Buffering audio… %1%").arg(Math.round(box.videoDlProgress * 100)) : qsTr("Loading audio…"))
                                            return box.videoState === "playing" ? qsTr("● Playing") : qsTr("Paused")
                                        }
                                        color: box.videoState === "playing" ? box.media.settings.accentColor : box.media.settings.secondaryTextColor
                                        font: box.media.settings.popupMicroFont
                                    }
                                }
                            }

                            // Non-visual file attachment OR playable media error fallback card (frosted container!)
                            Rectangle {
                                anchors.centerIn: parent
                                visible: box.isNonVisualFile || (box.isPlayableMedia && (box.videoState === "error" || box.activeRawVideoUrl === ""))
                                width: 380
                                height: fallCol.implicitHeight + 36
                                radius: 16
                                color: Qt.alpha("#101421", 0.95)
                                border.width: 1
                                border.color: Qt.alpha(box.videoState === "error" ? box.media.settings.criticalColor : "#FFFFFF", 0.18)

                                Column {
                                    id: fallCol
                                    anchors.centerIn: parent
                                    width: parent.width - 40
                                    spacing: 10
                                    Rectangle {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        width: 56; height: 56; radius: 14
                                        color: Qt.alpha(box.videoState === "error" ? box.media.settings.criticalColor : box.media.settings.accentColor, 0.22)
                                        border.width: 1; border.color: Qt.alpha(box.videoState === "error" ? box.media.settings.criticalColor : box.media.settings.accentColor, 0.5)
                                        Text {
                                            anchors.centerIn: parent
                                            text: box.isAudio ? box.media.theme.icons.music : (box.isVideo ? box.media.theme.icons.video : box.media.theme.icons.download)
                                            color: "#FFFFFF"
                                            font.family: box.media.theme.iconFontFamily
                                            font.pixelSize: 24 + box.media.theme.iconSizeAdjust
                                        }
                                    }
                                    Text {
                                        width: parent.width
                                        horizontalAlignment: Text.AlignHCenter
                                        elide: Text.ElideMiddle
                                        text: box.source === "pawchive" && box.curPwMedia
                                            ? (box.curPwMedia.name || qsTr("Attachment"))
                                            : (box.dbPost ? qsTr("Video (%1)").arg(String(box.dbPost.fileExt || "mp4").toUpperCase()) : "")
                                        color: "#FFFFFF"
                                        font: box.media.settings.popupFont
                                    }
                                    Text {
                                        visible: box.isPlayableMedia && box.videoError !== ""
                                        width: parent.width
                                        horizontalAlignment: Text.AlignHCenter
                                        wrapMode: Text.WordWrap
                                        text: box.videoError
                                        color: "#FCA5A5"
                                        font: box.media.settings.popupMicroFont
                                    }
                                    Row {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        spacing: 8
                                        Rectangle {
                                            visible: box.isPlayableMedia && box.activeRawVideoUrl !== ""
                                            height: 30; width: retryVidTxt.implicitWidth + 22; radius: 8
                                            color: box.media.settings.accentColor
                                            Text {
                                                id: retryVidTxt
                                                anchors.centerIn: parent
                                                text: qsTr("Retry")
                                                color: box.media.settings.textOnAccentColor
                                                font: box.media.settings.popupSmallFont
                                            }
                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: box.startVideo(box.activeRawVideoUrl)
                                            }
                                        }
                                        Rectangle {
                                            id: attDlBtn
                                            readonly property string dlUrl: (box.source === "pawchive" && box.curPwMedia)
                                                ? (box.curPwMedia.fullUrl || "")
                                                : (box.dbPost ? (box.dbPost.fileUrl || "") : "")
                                            readonly property bool isBusy: box.media.isUrlDownloading(attDlBtn.dlUrl)
                                            readonly property bool isDone: !attDlBtn.isBusy && attDlBtn.dlUrl !== "" && box.justDownloadedUrl === attDlBtn.dlUrl

                                            height: 30; width: dlAttTxt.implicitWidth + 22; radius: 8
                                            color: attDlBtn.isDone
                                                ? Qt.alpha(box.media.settings.successColor, 0.24)
                                                : attDlBtn.isBusy
                                                    ? Qt.alpha(box.media.settings.accentColor, 0.26)
                                                    : ((box.isPlayableMedia && box.activeRawVideoUrl !== "") ? box.media.settings.cardColor : box.media.settings.accentColor)
                                            border.width: (attDlBtn.isDone || attDlBtn.isBusy || (box.isPlayableMedia && box.activeRawVideoUrl !== "")) ? 1 : 0
                                            border.color: attDlBtn.isDone
                                                ? box.media.settings.successColor
                                                : attDlBtn.isBusy
                                                    ? box.media.settings.accentColor
                                                    : box.media.settings.cardBorderColor
                                            Text {
                                                id: dlAttTxt
                                                anchors.centerIn: parent
                                                text: attDlBtn.isBusy ? qsTr("Downloading…") : (attDlBtn.isDone ? qsTr("✓ Downloaded") : qsTr("Download"))
                                                color: attDlBtn.isDone
                                                    ? "#86EFAC"
                                                    : attDlBtn.isBusy
                                                        ? "#FFFFFF"
                                                        : ((box.isPlayableMedia && box.activeRawVideoUrl !== "") ? "#FFFFFF" : box.media.settings.textOnAccentColor)
                                                font: box.media.settings.popupSmallFont
                                            }
                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: attDlBtn.isBusy ? Qt.BusyCursor : Qt.PointingHandCursor
                                                onClicked: {
                                                    if (attDlBtn.isBusy || attDlBtn.isDone)
                                                        return
                                                    if (box.source === "pawchive" && box.curPwMedia)
                                                        box.media.downloadMedia(box.curPwMedia.fullUrl, box.curPwMedia.name || "attachment", "https://pawchive.pw/", false)
                                                    else if (box.dbPost)
                                                        box.media.downloadMedia(box.dbPost.fileUrl, `danbooru_${box.dbPost.id}.${box.dbPost.fileExt || "mp4"}`, box.media.dbBaseUrl + "/", false)
                                                }
                                            }
                                        }
                                        Rectangle {
                                            height: 30; width: opAttTxt.implicitWidth + 22; radius: 8
                                            color: box.media.settings.cardColor
                                            border.width: 1; border.color: box.media.settings.cardBorderColor
                                            Text {
                                                id: opAttTxt
                                                anchors.centerIn: parent
                                                text: qsTr("Open in Browser ↗")
                                                color: "#FFFFFF"
                                                font: box.media.settings.popupSmallFont
                                            }
                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    const u = (box.source === "pawchive" && box.curPwMedia) ? box.curPwMedia.fullUrl
                                                        : (box.dbPost ? (box.dbPost.fileUrl || box.dbPost.url) : "")
                                                    box.media.openExternal(u)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        WheelHandler {
                            enabled: !box.isPlayableMedia && !box.isNonVisualFile
                            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                            onWheel: event => {
                                const dy = event.angleDelta.y
                                if (dy === 0) return
                                box.setZoom(box.zoomLevel + (dy > 0 ? 0.15 : -0.15))
                                event.accepted = true
                            }
                        }
                    }

                    // Loading spinner badge (images / post metadata only; playable media shows its own indicator)
                    Rectangle {
                        visible: !box.isPlayableMedia && ((box.source === "pawchive" && box.media.pwDetailLoading)
                            || (box.source === "danbooru" && box.media.dbDetailLoading)
                            || mainImg.status === Image.Loading)
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 12
                        height: 24
                        width: ldTxt.implicitWidth + 18
                        radius: 12
                        color: Qt.alpha("#0B0D14", 0.82)
                        border.width: 1; border.color: Qt.alpha("#FFFFFF", 0.18)
                        Text {
                            id: ldTxt
                            anchors.centerIn: parent
                            text: qsTr("Loading…")
                            color: "#FFFFFF"
                            font: box.media.settings.popupMicroFont
                        }
                    }

                    // Prev / Next Floating Arrows
                    Rectangle {
                        visible: box.canStepPrev
                        anchors.left: parent.left; anchors.leftMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        width: 34; height: 48; radius: 10
                        color: prevH.containsMouse ? Qt.alpha("#FFFFFF", 0.18) : Qt.alpha("#0B0D14", 0.60)
                        border.width: 1; border.color: Qt.alpha("#FFFFFF", 0.16)
                        Text {
                            anchors.centerIn: parent
                            text: box.media.theme.icons.chevronLeft
                            color: "#FFFFFF"
                            font.family: box.media.theme.iconFontFamily
                            font.pixelSize: 18 + box.media.theme.iconSizeAdjust
                        }
                        MouseArea {
                            id: prevH
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: box.stepMedia(-1)
                        }
                    }

                    Rectangle {
                        visible: box.canStepNext
                        anchors.right: parent.right; anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        width: 34; height: 48; radius: 10
                        color: nextH.containsMouse ? Qt.alpha("#FFFFFF", 0.18) : Qt.alpha("#0B0D14", 0.60)
                        border.width: 1; border.color: Qt.alpha("#FFFFFF", 0.16)
                        Text {
                            anchors.centerIn: parent
                            text: box.media.theme.icons.chevronRight
                            color: "#FFFFFF"
                            font.family: box.media.theme.iconFontFamily
                            font.pixelSize: 18 + box.media.theme.iconSizeAdjust
                        }
                        MouseArea {
                            id: nextH
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: box.stepMedia(1)
                        }
                    }
                }

                // Native Video & Audio Transport Bar (Play/Pause, Seek, Loop, Volume/Mute, Download, Browser)
                Rectangle {
                    readonly property bool hasCarouselBelow: box.source === "pawchive" && box.pwMediaList.length > 1
                    visible: box.isPlayableMedia && box.activeRawVideoUrl !== ""
                    Layout.fillWidth: true
                    Layout.preferredHeight: 42
                    bottomLeftRadius: hasCarouselBelow ? 0 : box.cornerR
                    bottomRightRadius: (hasCarouselBelow || box.showSidebar) ? 0 : box.cornerR
                    color: Qt.alpha("#0B0E16", 0.94)

                    Rectangle {
                        anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
                        height: 1; color: box.media.settings.dividerColor
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        spacing: 8

                        // Play / Pause
                        Rectangle {
                            Layout.preferredWidth: 28
                            Layout.preferredHeight: 28
                            radius: 7
                            color: vpPlayH.containsMouse ? Qt.lighter(box.media.settings.accentColor, 1.08) : box.media.settings.accentColor
                            Text {
                                anchors.centerIn: parent
                                text: box.videoState === "playing" ? box.media.theme.icons.pause : box.media.theme.icons.play
                                color: box.media.settings.textOnAccentColor
                                font.family: box.media.theme.iconFillFontFamily
                                font.pixelSize: 15 + box.media.theme.iconSizeAdjust
                            }
                            MouseArea {
                                id: vpPlayH
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: box.toggleVideoPlay()
                            }
                        }

                        // Time readout
                        Text {
                            Layout.preferredWidth: 74
                            horizontalAlignment: Text.AlignHCenter
                            text: `${box.formatVideoTime(box.videoSeeking ? box.videoSeekPreview : box.videoPos)} / ${box.formatVideoTime(box.videoDur)}`
                            color: box.media.settings.secondaryTextColor
                            font: box.media.settings.popupMicroFont
                        }

                        // Interactive Seek Track
                        Item {
                            id: seekTrack
                            Layout.fillWidth: true
                            Layout.minimumWidth: 80
                            Layout.preferredHeight: 24
                            readonly property real frac: {
                                if (box.videoDur <= 0.01) return 0
                                const cur = box.videoSeeking ? box.videoSeekPreview : box.videoPos
                                return Math.max(0, Math.min(1, cur / box.videoDur))
                            }

                            Rectangle {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                height: seekMa.containsMouse || box.videoSeeking ? 6 : 4
                                radius: height / 2
                                color: Qt.alpha("#FFFFFF", 0.18)

                                Rectangle {
                                    anchors.left: parent.left
                                    anchors.top: parent.top
                                    anchors.bottom: parent.bottom
                                    width: Math.round(parent.width * seekTrack.frac)
                                    radius: parent.radius
                                    color: box.media.settings.accentColor
                                }
                            }

                            Rectangle {
                                x: Math.max(0, Math.min(parent.width - width, Math.round(parent.width * seekTrack.frac) - width / 2))
                                anchors.verticalCenter: parent.verticalCenter
                                width: seekMa.containsMouse || box.videoSeeking ? 12 : 8
                                height: width
                                radius: width / 2
                                color: "#FFFFFF"
                                visible: box.videoDur > 0
                            }

                            MouseArea {
                                id: seekMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                function posFromX(mx: real): real {
                                    if (box.videoDur <= 0 || width <= 0) return 0
                                    return Math.max(0, Math.min(1, mx / width)) * box.videoDur
                                }
                                onPressed: mouse => {
                                    if (box.videoDur <= 0) return
                                    box.videoSeeking = true
                                    box.videoSeekPreview = posFromX(mouse.x)
                                }
                                onPositionChanged: mouse => {
                                    if (pressed && box.videoSeeking)
                                        box.videoSeekPreview = posFromX(mouse.x)
                                }
                                onReleased: mouse => {
                                    if (!box.videoSeeking) return
                                    const target = posFromX(mouse.x)
                                    box.videoPos = target
                                    box.videoSeeking = false
                                    box.sendVideoCmd("seek", target)
                                }
                                onCanceled: box.videoSeeking = false
                            }
                        }

                        // Loop toggle pill
                        Rectangle {
                            Layout.preferredHeight: 24
                            Layout.preferredWidth: loopLbl.implicitWidth + 14
                            radius: 6
                            color: box.videoLoop ? Qt.alpha(box.media.settings.accentColor, 0.24) : box.media.settings.cardColor
                            border.width: 1
                            border.color: box.videoLoop ? box.media.settings.accentColor : box.media.settings.cardBorderColor
                            Text {
                                id: loopLbl
                                anchors.centerIn: parent
                                text: qsTr("Loop")
                                color: box.videoLoop ? "#FFFFFF" : box.media.settings.tertiaryTextColor
                                font: box.media.settings.popupMicroFont
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: box.toggleVideoLoop()
                            }
                        }

                        // Mute / Volume icon
                        Rectangle {
                            Layout.preferredWidth: 26
                            Layout.preferredHeight: 24
                            radius: 6
                            color: muteH.containsMouse ? box.media.settings.hoverColor : "transparent"
                            Text {
                                anchors.centerIn: parent
                                text: (box.videoMuted || box.videoVol <= 0.01)
                                    ? box.media.theme.icons.volumeMuted
                                    : (box.videoVol < 0.5 ? box.media.theme.icons.volume1 : box.media.theme.icons.volume2)
                                color: box.videoMuted ? box.media.settings.tertiaryTextColor : "#FFFFFF"
                                font.family: box.media.theme.iconFontFamily
                                font.pixelSize: 15 + box.media.theme.iconSizeAdjust
                            }
                            MouseArea {
                                id: muteH
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: box.toggleVideoMute()
                            }
                        }

                        // Compact Volume scrub bar
                        Item {
                            id: volTrack
                            Layout.preferredWidth: 62
                            Layout.preferredHeight: 24
                            readonly property real effVol: box.videoMuted ? 0 : box.videoVol

                            Rectangle {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                height: 4
                                radius: 2
                                color: Qt.alpha("#FFFFFF", 0.18)
                                Rectangle {
                                    anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
                                    width: Math.round(parent.width * volTrack.effVol)
                                    radius: 2
                                    color: "#FFFFFF"
                                }
                            }
                            Rectangle {
                                x: Math.max(0, Math.min(parent.width - width, Math.round(parent.width * volTrack.effVol) - width / 2))
                                anchors.verticalCenter: parent.verticalCenter
                                width: 9; height: 9; radius: 4.5
                                color: "#FFFFFF"
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onPressed: mouse => box.setVideoVolume(mouse.x / Math.max(1, width))
                                onPositionChanged: mouse => { if (pressed) box.setVideoVolume(mouse.x / Math.max(1, width)) }
                            }
                        }

                        // Download video button (shown when sidebar is collapsed)
                        Rectangle {
                            id: vDlBtn
                            readonly property string dlUrl: (box.source === "pawchive" && box.curPwMedia)
                                ? (box.curPwMedia.fullUrl || "")
                                : (box.dbPost ? (box.activeRawVideoUrl || box.dbPost.fileUrl || "") : "")
                            readonly property bool isBusy: box.media.isUrlDownloading(vDlBtn.dlUrl)
                            readonly property bool isDone: !vDlBtn.isBusy && vDlBtn.dlUrl !== "" && box.justDownloadedUrl === vDlBtn.dlUrl

                            visible: !box.showSidebar
                            Layout.preferredWidth: 26
                            Layout.preferredHeight: 24
                            radius: 6
                            color: vDlBtn.isDone
                                ? Qt.alpha(box.media.settings.successColor, 0.24)
                                : vDlBtn.isBusy
                                    ? Qt.alpha(box.media.settings.accentColor, 0.28)
                                    : (vDlH.containsMouse ? box.media.settings.hoverColor : box.media.settings.cardColor)
                            border.width: 1
                            border.color: vDlBtn.isDone
                                ? box.media.settings.successColor
                                : vDlBtn.isBusy
                                    ? box.media.settings.accentColor
                                    : box.media.settings.cardBorderColor
                            Text {
                                anchors.centerIn: parent
                                text: vDlBtn.isDone ? "✓" : (vDlBtn.isBusy ? "…" : box.media.theme.icons.download)
                                color: vDlBtn.isDone ? "#86EFAC" : "#FFFFFF"
                                font.family: (vDlBtn.isDone || vDlBtn.isBusy) ? box.media.settings.popupMicroFont.family : box.media.theme.iconFontFamily
                                font.pixelSize: (vDlBtn.isDone || vDlBtn.isBusy) ? 12 : (13 + box.media.theme.iconSizeAdjust)
                                font.weight: (vDlBtn.isDone || vDlBtn.isBusy) ? 700 : Font.Normal
                            }
                            MouseArea {
                                id: vDlH
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: vDlBtn.isBusy ? Qt.BusyCursor : Qt.PointingHandCursor
                                onClicked: {
                                    if (vDlBtn.isBusy || vDlBtn.isDone)
                                        return
                                    if (box.source === "pawchive" && box.curPwMedia)
                                        box.media.downloadMedia(box.curPwMedia.fullUrl, box.curPwMedia.name || "video.mp4", "https://pawchive.pw/", false)
                                    else if (box.dbPost)
                                        box.media.downloadMedia(box.activeRawVideoUrl || box.dbPost.fileUrl, `danbooru_${box.dbPost.id}.${box.dbPost.fileExt === "zip" ? "webm" : (box.dbPost.fileExt || "mp4")}`, box.media.dbBaseUrl + "/", false)
                                }
                            }
                            ToolTip.visible: vDlH.containsMouse; ToolTip.delay: 350
                            ToolTip.text: vDlBtn.isBusy
                                ? qsTr("Downloading…")
                                : vDlBtn.isDone
                                    ? qsTr("Downloaded")
                                    : (box.isAudio ? qsTr("Download audio") : qsTr("Download video"))
                        }

                        // Open video/audio in browser button (shown when sidebar is collapsed)
                        Rectangle {
                            visible: !box.showSidebar
                            Layout.preferredWidth: 26
                            Layout.preferredHeight: 24
                            radius: 6
                            color: vExtH.containsMouse ? box.media.settings.hoverColor : box.media.settings.cardColor
                            border.width: 1; border.color: box.media.settings.cardBorderColor
                            Text {
                                anchors.centerIn: parent
                                text: box.media.theme.icons.externalLink
                                color: box.media.settings.secondaryTextColor
                                font.family: box.media.theme.iconFontFamily
                                font.pixelSize: 13 + box.media.theme.iconSizeAdjust
                            }
                            MouseArea {
                                id: vExtH
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: box.media.openExternal(box.activeRawVideoUrl)
                            }
                            ToolTip.visible: vExtH.containsMouse; ToolTip.delay: 350; ToolTip.text: box.isAudio ? qsTr("Open audio in browser") : qsTr("Open video in browser")
                        }
                    }
                }

                // Multi-attachment thumbnail carousel (Pawchive posts with >1 attachment)
                Rectangle {
                    visible: box.source === "pawchive" && box.pwMediaList.length > 1
                    Layout.fillWidth: true
                    Layout.preferredHeight: 64
                    bottomLeftRadius: box.cornerR
                    bottomRightRadius: box.showSidebar ? 0 : box.cornerR
                    color: Qt.alpha("#0B0E16", 0.90)

                    Rectangle {
                        anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
                        height: 1; color: box.media.settings.dividerColor
                    }

                    ListView {
                        anchors.fill: parent
                        anchors.margins: 6
                        orientation: ListView.Horizontal
                        spacing: 6
                        clip: true
                        model: box.pwMediaList

                        delegate: Rectangle {
                            id: attTile
                            required property int index
                            required property var modelData
                            readonly property bool active: box.mediaIndex === index

                            width: 68; height: 52; radius: 6
                            color: Qt.alpha("#FFFFFF", 0.06)

                            RoundedMediaImage {
                                anchors.fill: parent
                                anchors.margins: attTile.active ? 2 : 1
                                visible: box.open && (attTile.modelData.thumbUrl || "") !== ""
                                source: visible ? box.media.mediaUrl(attTile.modelData.thumbUrl || "") : ""
                                fitMode: "crop"
                                maxDecodeSize: 160
                                radius: attTile.active ? 4 : 5
                            }

                            Rectangle {
                                anchors.fill: parent; z: 5; radius: 6; color: "transparent"
                                border.width: attTile.active ? 2 : 1
                                border.color: attTile.active ? box.media.settings.accentColor : Qt.alpha("#FFFFFF", 0.16)
                            }

                            Text {
                                anchors.centerIn: parent
                                visible: (attTile.modelData.thumbUrl || "") === ""
                                text: attTile.modelData.kind === "video" ? "VID"
                                    : (attTile.modelData.kind === "audio" ? "AUDIO" : "FILE")
                                color: attTile.modelData.kind === "audio" ? box.media.settings.accentColor : "#FFFFFF"
                                font: box.media.settings.popupMicroFont
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    box.mediaIndex = attTile.index
                                    box.zoomLevel = 1.0
                                }
                            }
                        }
                    }
                }
            }

            // RIGHT: INSPECTOR SIDEBAR (Actions, Creator, Text/Tags, Wiki, Comments)
            Rectangle {
                visible: box.showSidebar
                Layout.preferredWidth: 310
                Layout.fillHeight: true
                bottomRightRadius: box.cornerR
                color: Qt.alpha("#0C0F18", 0.95)

                Rectangle {
                    anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
                    width: 1; color: box.media.settings.dividerColor
                }

                Flickable {
                    anchors.fill: parent
                    anchors.margins: 12
                    contentWidth: width
                    contentHeight: sideCol.implicitHeight + 16
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds

                    ScrollBar.vertical: MatterScrollBar {
                        thumbColor: box.media.settings.textColor
                        accentColor: box.media.settings.accentColor
                    }

                    ColumnLayout {
                        id: sideCol
                        width: parent.width - 14
                        spacing: 10

                        // ── PAWCHIVE INSPECTOR CONTENT ──
                        ColumnLayout {
                            visible: box.source === "pawchive" && box.pwPost !== null
                            Layout.fillWidth: true
                            spacing: 9

                            // Creator card pill (click to open Creator Profile)
                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 44
                                radius: 9
                                color: pwCrH.containsMouse ? box.media.settings.hoverColor : box.media.settings.cardColor
                                border.width: 1; border.color: box.media.settings.cardBorderColor

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.margins: 6
                                    spacing: 8

                                    Rectangle {
                                        Layout.preferredWidth: 30
                                        Layout.preferredHeight: 30
                                        radius: 15
                                        color: Qt.alpha("#FFFFFF", 0.1)
                                        RoundedMediaImage {
                                            anchors.fill: parent
                                            source: (box.open && box.pwPost) ? (box.pwPost.creatorIconUrl || "") : ""
                                            fitMode: "crop"
                                            maxDecodeSize: 96
                                            radius: 15
                                        }
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 1
                                        Text {
                                            Layout.fillWidth: true; elide: Text.ElideRight
                                            text: box.pwPost ? (box.pwPost.creatorName || box.pwPost.user || "") : ""
                                            color: "#FFFFFF"
                                            font: box.media.settings.popupSmallFont
                                        }
                                        Text {
                                            text: box.pwPost ? `${box.media.formatServiceLabel(box.pwPost.service)} · ${box.media.formatDateShort(box.pwPost.published)}` : ""
                                            color: box.media.settings.tertiaryTextColor
                                            font: box.media.settings.popupMicroFont
                                        }
                                    }
                                }

                                MouseArea {
                                    id: pwCrH
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (box.pwPost) {
                                            box.closeRequested()
                                            box.openPawchiveCreator(box.pwPost.service, box.pwPost.user, box.pwPost.creatorName || "")
                                        }
                                    }
                                }
                            }

                            // Primary Pawchive Actions (Account-synced Fav Post, Fav Creator, Hide Creator, Download, Wallpaper, Flag)
                            Flow {
                                Layout.fillWidth: true
                                spacing: 5

                                // Favorite Post (account-synced)
                                Rectangle {
                                    id: pwFavPostBtn
                                    readonly property bool isFav: box.pwPost !== null && box.media.pwIsPostFav(box.pwPost.service, box.pwPost.user, box.pwPost.id)
                                    height: 26; width: pfTxt.implicitWidth + 14; radius: 7
                                    color: pwFavPostBtn.isFav ? Qt.alpha(box.media.settings.favoriteColor, 0.25) : box.media.settings.cardColor
                                    border.width: 1; border.color: pwFavPostBtn.isFav ? box.media.settings.favoriteColor : box.media.settings.cardBorderColor
                                    Text {
                                        id: pfTxt; anchors.centerIn: parent
                                        text: pwFavPostBtn.isFav ? qsTr("★ Post Faved") : qsTr("☆ Fav Post")
                                        color: pwFavPostBtn.isFav ? box.media.settings.favoriteColor : "#FFFFFF"
                                        font: box.media.settings.popupMicroFont
                                    }
                                    MouseArea {
                                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                        onClicked: if (box.pwPost) box.media.pwToggleFavPost(box.pwPost)
                                    }
                                }

                                // Favorite Creator (account-synced!)
                                Rectangle {
                                    id: pwFavCrBtn
                                    readonly property bool isFavC: box.pwPost !== null && box.media.pwIsCreatorFav(box.pwPost.service, box.pwPost.user)
                                    height: 26; width: cfTxt.implicitWidth + 14; radius: 7
                                    color: pwFavCrBtn.isFavC ? Qt.alpha(box.media.settings.favoriteColor, 0.25) : box.media.settings.cardColor
                                    border.width: 1; border.color: pwFavCrBtn.isFavC ? box.media.settings.favoriteColor : box.media.settings.cardBorderColor
                                    Text {
                                        id: cfTxt; anchors.centerIn: parent
                                        text: pwFavCrBtn.isFavC ? qsTr("★ Creator") : qsTr("☆ Fav Creator")
                                        color: pwFavCrBtn.isFavC ? box.media.settings.favoriteColor : "#FFFFFF"
                                        font: box.media.settings.popupMicroFont
                                    }
                                    MouseArea {
                                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                        onClicked: if (box.pwPost) box.media.pwToggleFavCreator(box.pwPost.service, box.pwPost.user, box.pwPost.creatorName || "")
                                    }
                                }

                                // Hide Creator
                                Rectangle {
                                    height: 26; width: hcTxt.implicitWidth + 14; radius: 7
                                    color: box.media.settings.cardColor
                                    border.width: 1; border.color: box.media.settings.cardBorderColor
                                    Text {
                                        id: hcTxt; anchors.centerIn: parent
                                        text: qsTr("Hide Creator")
                                        color: box.media.settings.criticalColor
                                        font: box.media.settings.popupMicroFont
                                    }
                                    MouseArea {
                                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (box.pwPost) {
                                                box.media.pwHideCreator(box.pwPost.service, box.pwPost.user, box.pwPost.creatorName || "", box.pwPost.creatorIconUrl || "")
                                                box.closeRequested()
                                            }
                                        }
                                    }
                                }

                                // Download current file
                                Rectangle {
                                    id: pwDlBtn
                                    readonly property string dlUrl: box.curPwMedia ? (box.curPwMedia.fullUrl || "") : (box.pwPost ? (box.pwPost.fullUrl || "") : "")
                                    readonly property string dlFn: box.curPwMedia
                                        ? (box.curPwMedia.name || `pawchive_${box.pwPost ? box.pwPost.id : "0"}_${box.mediaIndex}.jpg`)
                                        : (box.pwPost ? `pawchive_${box.pwPost.id}.jpg` : "")
                                    readonly property bool isBusy: box.media.isUrlDownloading(pwDlBtn.dlUrl)
                                    readonly property bool isDone: !pwDlBtn.isBusy && pwDlBtn.dlUrl !== "" && box.justDownloadedUrl === pwDlBtn.dlUrl

                                    visible: box.curPwMedia !== null || Boolean(box.pwPost && box.pwPost.fullUrl)
                                    height: 26; width: pDlTxt.implicitWidth + 14; radius: 7
                                    color: pwDlBtn.isDone
                                        ? Qt.alpha(box.media.settings.successColor, 0.24)
                                        : pwDlBtn.isBusy
                                            ? Qt.alpha(box.media.settings.accentColor, 0.26)
                                            : box.media.settings.accentColor
                                    border.width: (pwDlBtn.isDone || pwDlBtn.isBusy) ? 1 : 0
                                    border.color: pwDlBtn.isDone ? box.media.settings.successColor : box.media.settings.accentColor
                                    Text {
                                        id: pDlTxt; anchors.centerIn: parent
                                        text: pwDlBtn.isBusy ? qsTr("Downloading…") : (pwDlBtn.isDone ? qsTr("✓ Downloaded") : qsTr("Download"))
                                        color: pwDlBtn.isDone ? "#86EFAC" : (pwDlBtn.isBusy ? "#FFFFFF" : box.media.settings.textOnAccentColor)
                                        font: box.media.settings.popupMicroFont
                                    }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: pwDlBtn.isBusy ? Qt.BusyCursor : Qt.PointingHandCursor
                                        onClicked: {
                                            if (pwDlBtn.isBusy || pwDlBtn.isDone)
                                                return
                                            box.media.downloadMedia(pwDlBtn.dlUrl, pwDlBtn.dlFn, "https://pawchive.pw/", false)
                                        }
                                    }
                                }

                                // Download All attachments (multi-file posts)
                                Rectangle {
                                    id: pwDlAllBtn
                                    readonly property string batchKey: box.pwPost ? String(box.pwPost.key || box.pwPost.id || "") : ""
                                    readonly property bool isBusy: batchKey !== "" && box.media.isBatchDownloading(batchKey)
                                    readonly property bool isDone: !isBusy && batchKey !== "" && box.justDownloadedBatchKey === batchKey

                                    visible: box.pwMediaList.length > 1
                                    height: 26; width: pDlAllTxt.implicitWidth + 14; radius: 7
                                    color: pwDlAllBtn.isDone
                                        ? Qt.alpha(box.media.settings.successColor, 0.24)
                                        : pwDlAllBtn.isBusy
                                            ? Qt.alpha(box.media.settings.accentColor, 0.26)
                                            : box.media.settings.cardColor
                                    border.width: 1
                                    border.color: pwDlAllBtn.isDone ? box.media.settings.successColor : box.media.settings.accentColor
                                    Text {
                                        id: pDlAllTxt; anchors.centerIn: parent
                                        text: pwDlAllBtn.isBusy ? qsTr("Downloading…") : (pwDlAllBtn.isDone ? qsTr("✓ Downloaded") : qsTr("Download All"))
                                        color: pwDlAllBtn.isDone ? "#86EFAC" : "#FFFFFF"
                                        font: box.media.settings.popupMicroFont
                                    }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: pwDlAllBtn.isBusy ? Qt.BusyCursor : Qt.PointingHandCursor
                                        onClicked: {
                                            if (pwDlAllBtn.isBusy || pwDlAllBtn.isDone)
                                                return
                                            if (box.pwPost)
                                                box.media.pwDownloadAll(box.pwPost)
                                        }
                                    }
                                }

                                // Set as Wallpaper (when image)
                                Rectangle {
                                    id: pwWpBtn
                                    readonly property bool isBusy: box.media.isUrlApplyingWallpaper(box.activeRawImageUrl)
                                    readonly property bool isApplied: !isBusy && box.activeRawImageUrl !== "" && box.justAppliedUrl === box.activeRawImageUrl

                                    visible: box.activeImageUrl !== "" && !box.isPlayableMedia && !box.isNonVisualFile
                                    height: 26; width: pWpTxt.implicitWidth + 14; radius: 7
                                    color: pwWpBtn.isApplied
                                        ? Qt.alpha(box.media.settings.successColor, 0.24)
                                        : pwWpBtn.isBusy
                                            ? Qt.alpha(box.media.settings.accentColor, 0.26)
                                            : box.media.settings.cardColor
                                    border.width: 1
                                    border.color: pwWpBtn.isApplied
                                        ? box.media.settings.successColor
                                        : pwWpBtn.isBusy
                                            ? box.media.settings.accentColor
                                            : box.media.settings.cardBorderColor
                                    Text {
                                        id: pWpTxt; anchors.centerIn: parent
                                        text: pwWpBtn.isBusy ? qsTr("Applying…") : (pwWpBtn.isApplied ? qsTr("✓ Applied") : qsTr("Set Wallpaper"))
                                        color: pwWpBtn.isApplied ? "#86EFAC" : "#FFFFFF"
                                        font: box.media.settings.popupMicroFont
                                    }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: pwWpBtn.isBusy ? Qt.BusyCursor : Qt.PointingHandCursor
                                        onClicked: {
                                            if (pwWpBtn.isBusy || !box.pwPost)
                                                return
                                            const fn = box.curPwMedia ? (box.curPwMedia.name || `pawchive_${box.pwPost.id}.jpg`) : `pawchive_${box.pwPost.id}.jpg`
                                            box.media.downloadMedia(box.activeRawImageUrl, fn, "https://pawchive.pw/", true)
                                        }
                                    }
                                }

                                // Crop & Save Copy (visual images only)
                                Rectangle {
                                    visible: box.activeImageUrl !== "" && !box.isPlayableMedia && !box.isNonVisualFile && !box.isGif
                                    height: 26; width: pCropTxt.implicitWidth + 14; radius: 7
                                    color: pCropH.containsMouse ? box.media.settings.hoverColor : box.media.settings.cardColor
                                    border.width: 1; border.color: box.media.settings.cardBorderColor
                                    Text {
                                        id: pCropTxt; anchors.centerIn: parent
                                        text: qsTr("Crop & Save")
                                        color: "#FFFFFF"
                                        font: box.media.settings.popupMicroFont
                                    }
                                    MouseArea {
                                        id: pCropH
                                        anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (!box.pwPost || !box.activeRawImageUrl)
                                                return
                                            const fn = box.curPwMedia ? (box.curPwMedia.name || `pawchive_${box.pwPost.id}.jpg`) : `pawchive_${box.pwPost.id}.jpg`
                                            box.cropRequested(box.activeRawImageUrl, fn, "https://pawchive.pw/")
                                        }
                                    }
                                }

                                // Open on pawchive.pw
                                Rectangle {
                                    height: 26; width: pWebTxt.implicitWidth + 14; radius: 7
                                    color: box.media.settings.cardColor
                                    border.width: 1; border.color: box.media.settings.cardBorderColor
                                    Text {
                                        id: pWebTxt; anchors.centerIn: parent
                                        text: qsTr("Web ↗")
                                        color: box.media.settings.secondaryTextColor
                                        font: box.media.settings.popupMicroFont
                                    }
                                    MouseArea {
                                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                        onClicked: if (box.pwPost) box.media.openExternal(box.pwPost.url)
                                    }
                                }

                                // Flag for re-import
                                Rectangle {
                                    height: 26; width: pFlgTxt.implicitWidth + 14; radius: 7
                                    color: box.media.settings.cardColor
                                    border.width: 1; border.color: box.media.settings.cardBorderColor
                                    Text {
                                        id: pFlgTxt; anchors.centerIn: parent
                                        text: qsTr("Flag")
                                        color: box.media.settings.tertiaryTextColor
                                        font: box.media.settings.popupMicroFont
                                    }
                                    MouseArea {
                                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                        onClicked: if (box.pwPost) box.media.pwFlagPost(box.pwPost.service, box.pwPost.user, box.pwPost.id)
                                    }
                                }
                            }

                            // Prev / Next creator post buttons
                            RowLayout {
                                visible: box.pwPost !== null && ((box.pwPost.prev || "") !== "" || (box.pwPost.next || "") !== "")
                                Layout.fillWidth: true
                                spacing: 6
                                Rectangle {
                                    visible: box.pwPost && (box.pwPost.prev || "") !== ""
                                    Layout.fillWidth: true; Layout.preferredHeight: 24; radius: 6
                                    color: box.media.settings.cardColor; border.width: 1; border.color: box.media.settings.cardBorderColor
                                    Text { anchors.centerIn: parent; text: qsTr("← Prev Post"); color: "#FFFFFF"; font: box.media.settings.popupMicroFont }
                                    MouseArea {
                                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                        onClicked: box.media.pwOpenPost(box.pwPost.service, box.pwPost.user, box.pwPost.prev, {
                                            key: `${box.pwPost.service}:${box.pwPost.user}:${box.pwPost.prev}`,
                                            id: box.pwPost.prev, user: box.pwPost.user, service: box.pwPost.service,
                                            creatorName: box.pwPost.creatorName, creatorIconUrl: box.pwPost.creatorIconUrl,
                                            title: qsTr("Loading post…")
                                        })
                                    }
                                }
                                Rectangle {
                                    visible: box.pwPost && (box.pwPost.next || "") !== ""
                                    Layout.fillWidth: true; Layout.preferredHeight: 24; radius: 6
                                    color: box.media.settings.cardColor; border.width: 1; border.color: box.media.settings.cardBorderColor
                                    Text { anchors.centerIn: parent; text: qsTr("Next Post →"); color: "#FFFFFF"; font: box.media.settings.popupMicroFont }
                                    MouseArea {
                                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                        onClicked: box.media.pwOpenPost(box.pwPost.service, box.pwPost.user, box.pwPost.next, {
                                            key: `${box.pwPost.service}:${box.pwPost.user}:${box.pwPost.next}`,
                                            id: box.pwPost.next, user: box.pwPost.user, service: box.pwPost.service,
                                            creatorName: box.pwPost.creatorName, creatorIconUrl: box.pwPost.creatorIconUrl,
                                            title: qsTr("Loading post…")
                                        })
                                    }
                                }
                            }

                            // Post content text
                            Text {
                                visible: box.pwPost !== null && (box.pwPost.contentText || "") !== ""
                                Layout.fillWidth: true
                                wrapMode: Text.WordWrap
                                text: box.pwPost ? (box.pwPost.contentText || "") : ""
                                color: box.media.settings.secondaryTextColor
                                font: box.media.settings.popupMicroFont
                            }

                            // Pawchive Post Tags + Revision count badge
                            Flow {
                                id: pwPostTagsFlow
                                readonly property var tagList: box.pwPost ? box.media.toJsArray(box.pwPost.tags) : []
                                visible: tagList.length > 0 || (box.pwPost && (box.pwPost.revisionCount || 0) > 0)
                                Layout.fillWidth: true
                                spacing: 4
                                Rectangle {
                                    visible: box.pwPost !== null && (box.pwPost.revisionCount || 0) > 0
                                    height: 20; width: revTxt.implicitWidth + 10; radius: 5
                                    color: Qt.alpha("#FFFFFF", 0.08)
                                    Text { id: revTxt; anchors.centerIn: parent; text: qsTr("%1 revisions").arg(box.pwPost ? (box.pwPost.revisionCount || 0) : 0); color: box.media.settings.tertiaryTextColor; font: box.media.settings.popupMicroFont }
                                }
                                Repeater {
                                    model: pwPostTagsFlow.tagList
                                    delegate: Rectangle {
                                        id: pwPostTagChip
                                        required property var modelData
                                        height: 20; width: pwPostTagTxt.implicitWidth + 10; radius: 5
                                        color: Qt.alpha(box.media.settings.accentColor, 0.18)
                                        border.width: 1; border.color: Qt.alpha(box.media.settings.accentColor, 0.42)
                                        Text { id: pwPostTagTxt; anchors.centerIn: parent; text: "#" + String(pwPostTagChip.modelData); color: "#FFFFFF"; font: box.media.settings.popupMicroFont }
                                        MouseArea {
                                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                box.closeRequested()
                                                box.searchPawchiveTag(String(pwPostTagChip.modelData))
                                            }
                                        }
                                    }
                                }
                            }

                            // Extracted external links (Mega / Google Drive / Pixiv etc.)
                            ColumnLayout {
                                id: pwLinksCol
                                readonly property var linkList: box.pwPost ? box.media.toJsArray(box.pwPost.links) : []
                                visible: linkList.length > 0
                                Layout.fillWidth: true
                                spacing: 4
                                Text { text: qsTr("Links"); color: box.media.settings.tertiaryTextColor; font: box.media.settings.popupMicroFont }
                                Repeater {
                                    model: pwLinksCol.linkList
                                    delegate: Text {
                                        id: lkItem
                                        required property var modelData
                                        Layout.fillWidth: true
                                        elide: Text.ElideMiddle
                                        text: String(lkItem.modelData)
                                        color: box.media.settings.accentColor
                                        font: box.media.settings.popupMicroFont
                                        MouseArea {
                                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                            onClicked: box.media.openExternal(String(lkItem.modelData))
                                        }
                                    }
                                }
                            }

                            // Attachments list (only shown when post has >1 file or a non-visual downloadable file)
                            ColumnLayout {
                                visible: box.pwMediaList.length > 1 || (box.pwMediaList.length === 1 && box.isNonVisualFile)
                                Layout.fillWidth: true
                                spacing: 3
                                Text {
                                    text: qsTr("Files (%1)").arg(box.pwMediaList.length)
                                    color: box.media.settings.tertiaryTextColor
                                    font: box.media.settings.popupMicroFont
                                }
                                Repeater {
                                    model: box.pwMediaList
                                    delegate: Rectangle {
                                        id: fRow
                                        required property int index
                                        required property var modelData
                                        Layout.fillWidth: true; Layout.preferredHeight: 24; radius: 5
                                        color: box.mediaIndex === index ? Qt.alpha(box.media.settings.accentColor, 0.24) : "transparent"
                                        RowLayout {
                                            anchors.fill: parent; anchors.leftMargin: 6; anchors.rightMargin: 6; spacing: 6
                                            Text {
                                                Layout.fillWidth: true; elide: Text.ElideMiddle
                                                text: `${fRow.index + 1}. ${fRow.modelData.name || "file"}`
                                                color: box.mediaIndex === fRow.index ? "#FFFFFF" : box.media.settings.secondaryTextColor
                                                font: box.media.settings.popupMicroFont
                                            }
                                            Text {
                                                text: String(fRow.modelData.kind || "").toUpperCase()
                                                color: box.media.settings.tertiaryTextColor
                                                font: box.media.settings.popupMicroFont
                                            }
                                        }
                                        MouseArea {
                                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                            onClicked: { box.mediaIndex = fRow.index; box.zoomLevel = 1.0 }
                                        }
                                    }
                                }
                            }

                            // Pawchive Comments
                            ColumnLayout {
                                id: pwCmtsCol
                                readonly property var cmtList: box.pwPost ? box.media.toJsArray(box.pwPost.comments) : []
                                visible: cmtList.length > 0
                                Layout.fillWidth: true
                                spacing: 5
                                Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: box.media.settings.dividerColor }
                                Text {
                                    text: qsTr("Comments (%1)").arg(pwCmtsCol.cmtList.length)
                                    color: "#FFFFFF"
                                    font: box.media.settings.popupMicroFont
                                }
                                Repeater {
                                    model: pwCmtsCol.cmtList
                                    delegate: Rectangle {
                                        id: pwCmtCard
                                        required property var modelData
                                        Layout.fillWidth: true
                                        implicitHeight: cmtCol.implicitHeight + 10
                                        radius: 6
                                        color: Qt.alpha("#FFFFFF", 0.04)
                                        ColumnLayout {
                                            id: cmtCol
                                            anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top; anchors.margins: 5
                                            spacing: 2
                                            Text {
                                                text: `${pwCmtCard.modelData.commenter || "User"} · ${box.media.formatDateShort(pwCmtCard.modelData.published)}`
                                                color: box.media.settings.tertiaryTextColor
                                                font: box.media.settings.popupMicroFont
                                            }
                                            Text {
                                                Layout.fillWidth: true; wrapMode: Text.WordWrap
                                                text: pwCmtCard.modelData.content || ""
                                                color: box.media.settings.secondaryTextColor
                                                font: box.media.settings.popupMicroFont
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // ── DANBOORU INSPECTOR CONTENT ──
                        ColumnLayout {
                            visible: box.source === "danbooru" && box.dbPost !== null
                            Layout.fillWidth: true
                            spacing: 9

                            // Stats bar (Rating, Score, Favs, Size)
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6
                                Rectangle {
                                    id: dbRatBadge
                                    readonly property string r: box.dbPost ? String(box.dbPost.rating || "g") : "g"
                                    Layout.preferredHeight: 20; Layout.preferredWidth: 28; radius: 5
                                    color: dbRatBadge.r === "e" ? Qt.alpha("#FF6464", 0.28) : dbRatBadge.r === "q" ? Qt.alpha("#FFD166", 0.28) : dbRatBadge.r === "s" ? Qt.alpha("#38BDF8", 0.28) : Qt.alpha("#6CCB5F", 0.28)
                                    Text { anchors.centerIn: parent; text: dbRatBadge.r.toUpperCase(); color: "#FFFFFF"; font: box.media.settings.popupMicroFont }
                                }
                                Text {
                                    Layout.fillWidth: true
                                    text: box.dbPost
                                        ? `★ ${box.dbPost.favCount || 0}  ·  ▲ ${box.dbPost.score || 0}  ·  ${box.media.formatBytes(box.dbPost.fileSize)}`
                                        : ""
                                    color: box.media.settings.secondaryTextColor
                                    font: box.media.settings.popupMicroFont
                                }
                            }

                            // Action buttons: Fav, Upvote, Downvote, Fav Group, Download, Set Wallpaper, Web
                            Flow {
                                Layout.fillWidth: true
                                spacing: 5

                                // Favorite ♥
                                Rectangle {
                                    id: dbFavBtn
                                    readonly property bool isFav: {
                                        void box.media.dbStateRev
                                        return box.dbPost !== null && !!box.media.dbFavPostMap[String(box.dbPost.id)]
                                    }
                                    height: 26; width: dbFavTxt.implicitWidth + 14; radius: 7
                                    color: dbFavBtn.isFav ? Qt.alpha("#FB7185", 0.28) : box.media.settings.cardColor
                                    border.width: 1; border.color: dbFavBtn.isFav ? "#FB7185" : box.media.settings.cardBorderColor
                                    Text {
                                        id: dbFavTxt; anchors.centerIn: parent
                                        text: dbFavBtn.isFav ? qsTr("♥ Favorited") : qsTr("♡ Favorite")
                                        color: dbFavBtn.isFav ? "#FDA4AF" : "#FFFFFF"
                                        font: box.media.settings.popupMicroFont
                                    }
                                    MouseArea {
                                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                        onClicked: if (box.dbPost) box.media.dbToggleFav(box.dbPost.id)
                                    }
                                }

                                // Upvote ▲
                                Rectangle {
                                    id: dbUpBtn
                                    readonly property int myVote: {
                                        void box.media.dbStateRev
                                        return box.dbPost ? (box.media.dbVotedMap[String(box.dbPost.id)] || 0) : 0
                                    }
                                    height: 26; width: 32; radius: 7
                                    color: dbUpBtn.myVote > 0 ? Qt.alpha("#6CCB5F", 0.28) : box.media.settings.cardColor
                                    border.width: 1; border.color: dbUpBtn.myVote > 0 ? "#6CCB5F" : box.media.settings.cardBorderColor
                                    Text { anchors.centerIn: parent; text: "▲"; color: dbUpBtn.myVote > 0 ? "#86EFAC" : "#FFFFFF"; font: box.media.settings.popupMicroFont }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (box.dbPost) box.media.dbVote(box.dbPost.id, 1) }
                                }

                                // Downvote ▼
                                Rectangle {
                                    id: dbDownBtn
                                    readonly property int myVote: {
                                        void box.media.dbStateRev
                                        return box.dbPost ? (box.media.dbVotedMap[String(box.dbPost.id)] || 0) : 0
                                    }
                                    height: 26; width: 32; radius: 7
                                    color: dbDownBtn.myVote < 0 ? Qt.alpha("#FF6464", 0.28) : box.media.settings.cardColor
                                    border.width: 1; border.color: dbDownBtn.myVote < 0 ? "#FF6464" : box.media.settings.cardBorderColor
                                    Text { anchors.centerIn: parent; text: "▼"; color: dbDownBtn.myVote < 0 ? "#FCA5A5" : "#FFFFFF"; font: box.media.settings.popupMicroFont }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (box.dbPost) box.media.dbVote(box.dbPost.id, -1) }
                                }

                                // + Fav Group picker
                                Rectangle {
                                    visible: box.media.dbLoggedIn && box.media.dbFavGroups.length > 0
                                    height: 26; width: fgBtnTxt.implicitWidth + 14; radius: 7
                                    color: box.showFavGroupPicker ? Qt.alpha(box.media.settings.accentColor, 0.26) : box.media.settings.cardColor
                                    border.width: 1; border.color: box.media.settings.cardBorderColor
                                    Text { id: fgBtnTxt; anchors.centerIn: parent; text: qsTr("+ Group"); color: "#FFFFFF"; font: box.media.settings.popupMicroFont }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: box.showFavGroupPicker = !box.showFavGroupPicker }
                                }

                                // Download Original
                                Rectangle {
                                    id: dbDlBtn
                                    readonly property string dlUrl: box.dbPost ? (box.dbPost.fileUrl || box.dbPost.sampleUrl || "") : ""
                                    readonly property string dlFn: box.dbPost ? `danbooru_${box.dbPost.id}.${box.dbPost.fileExt || "jpg"}` : ""
                                    readonly property bool isBusy: box.media.isUrlDownloading(dbDlBtn.dlUrl)
                                    readonly property bool isDone: !dbDlBtn.isBusy && dbDlBtn.dlUrl !== "" && box.justDownloadedUrl === dbDlBtn.dlUrl

                                    height: 26; width: dbDlTxt.implicitWidth + 14; radius: 7
                                    color: dbDlBtn.isDone
                                        ? Qt.alpha(box.media.settings.successColor, 0.24)
                                        : dbDlBtn.isBusy
                                            ? Qt.alpha(box.media.settings.accentColor, 0.26)
                                            : box.media.settings.accentColor
                                    border.width: (dbDlBtn.isDone || dbDlBtn.isBusy) ? 1 : 0
                                    border.color: dbDlBtn.isDone ? box.media.settings.successColor : box.media.settings.accentColor
                                    Text {
                                        id: dbDlTxt; anchors.centerIn: parent
                                        text: dbDlBtn.isBusy ? qsTr("Downloading…") : (dbDlBtn.isDone ? qsTr("✓ Downloaded") : qsTr("Download"))
                                        color: dbDlBtn.isDone ? "#86EFAC" : (dbDlBtn.isBusy ? "#FFFFFF" : box.media.settings.textOnAccentColor)
                                        font: box.media.settings.popupMicroFont
                                    }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: dbDlBtn.isBusy ? Qt.BusyCursor : Qt.PointingHandCursor
                                        onClicked: {
                                            if (dbDlBtn.isBusy || dbDlBtn.isDone || !box.dbPost)
                                                return
                                            box.media.downloadMedia(dbDlBtn.dlUrl, dbDlBtn.dlFn, box.media.dbBaseUrl + "/", false)
                                        }
                                    }
                                }

                                // Set as Wallpaper
                                Rectangle {
                                    id: dbWpBtn
                                    readonly property string wpUrl: box.dbPost ? (box.dbPost.fileUrl || box.dbPost.sampleUrl || "") : ""
                                    readonly property bool isBusy: box.media.isUrlApplyingWallpaper(dbWpBtn.wpUrl)
                                    readonly property bool isApplied: !isBusy && dbWpBtn.wpUrl !== "" && box.justAppliedUrl === dbWpBtn.wpUrl

                                    visible: box.dbPost !== null && box.dbPost.mediaKind !== "video"
                                    height: 26; width: dbWpTxt.implicitWidth + 14; radius: 7
                                    color: dbWpBtn.isApplied
                                        ? Qt.alpha(box.media.settings.successColor, 0.24)
                                        : dbWpBtn.isBusy
                                            ? Qt.alpha(box.media.settings.accentColor, 0.26)
                                            : box.media.settings.cardColor
                                    border.width: 1
                                    border.color: dbWpBtn.isApplied
                                        ? box.media.settings.successColor
                                        : dbWpBtn.isBusy
                                            ? box.media.settings.accentColor
                                            : box.media.settings.cardBorderColor
                                    Text {
                                        id: dbWpTxt; anchors.centerIn: parent
                                        text: dbWpBtn.isBusy ? qsTr("Applying…") : (dbWpBtn.isApplied ? qsTr("✓ Applied") : qsTr("Set Wallpaper"))
                                        color: dbWpBtn.isApplied ? "#86EFAC" : "#FFFFFF"
                                        font: box.media.settings.popupMicroFont
                                    }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: dbWpBtn.isBusy ? Qt.BusyCursor : Qt.PointingHandCursor
                                        onClicked: {
                                            if (dbWpBtn.isBusy || !box.dbPost)
                                                return
                                            box.media.downloadMedia(dbWpBtn.wpUrl, `danbooru_${box.dbPost.id}.${box.dbPost.fileExt || "jpg"}`, box.media.dbBaseUrl + "/", true)
                                        }
                                    }
                                }

                                // Crop & Save Copy (non-video / non-GIF images)
                                Rectangle {
                                    visible: box.dbPost !== null && box.dbPost.mediaKind !== "video" && !box.isGif
                                    height: 26; width: dbCropTxt.implicitWidth + 14; radius: 7
                                    color: dbCropH.containsMouse ? box.media.settings.hoverColor : box.media.settings.cardColor
                                    border.width: 1; border.color: box.media.settings.cardBorderColor
                                    Text {
                                        id: dbCropTxt; anchors.centerIn: parent
                                        text: qsTr("Crop & Save")
                                        color: "#FFFFFF"
                                        font: box.media.settings.popupMicroFont
                                    }
                                    MouseArea {
                                        id: dbCropH
                                        anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (!box.dbPost)
                                                return
                                            const url = box.dbPost.fileUrl || box.dbPost.sampleUrl || ""
                                            if (!url) return
                                            box.cropRequested(url, `danbooru_${box.dbPost.id}.${box.dbPost.fileExt || "jpg"}`, box.media.dbBaseUrl + "/")
                                        }
                                    }
                                }

                                // Copy Tags
                                Rectangle {
                                    height: 26; width: cpTagTxt.implicitWidth + 14; radius: 7
                                    color: box.media.settings.cardColor
                                    border.width: 1; border.color: box.media.settings.cardBorderColor
                                    Text { id: cpTagTxt; anchors.centerIn: parent; text: qsTr("Copy Tags"); color: box.media.settings.secondaryTextColor; font: box.media.settings.popupMicroFont }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (box.dbPost) box.copyText(box.dbPost.tagString || "", qsTr("Copied tags to clipboard")) }
                                }

                                // Open on Danbooru
                                Rectangle {
                                    height: 26; width: dbWebTxt.implicitWidth + 14; radius: 7
                                    color: box.media.settings.cardColor
                                    border.width: 1; border.color: box.media.settings.cardBorderColor
                                    Text { id: dbWebTxt; anchors.centerIn: parent; text: qsTr("Web ↗"); color: box.media.settings.secondaryTextColor; font: box.media.settings.popupMicroFont }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (box.dbPost) box.media.openExternal(box.dbPost.url) }
                                }
                            }

                            // Favorite Group inline picker
                            Rectangle {
                                visible: box.showFavGroupPicker && box.media.dbFavGroups.length > 0
                                Layout.fillWidth: true
                                implicitHeight: fgCol.implicitHeight + 12
                                radius: 8
                                color: Qt.alpha("#FFFFFF", 0.05)
                                border.width: 1; border.color: box.media.settings.cardBorderColor
                                ColumnLayout {
                                    id: fgCol
                                    anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top; anchors.margins: 6
                                    spacing: 4
                                    Text { text: qsTr("Add to Favorite Group:"); color: box.media.settings.tertiaryTextColor; font: box.media.settings.popupMicroFont }
                                    Flow {
                                        Layout.fillWidth: true; spacing: 4
                                        Repeater {
                                            model: box.media.dbFavGroups
                                            delegate: Rectangle {
                                                id: fgChip
                                                required property var modelData
                                                height: 22; width: fgChipTxt.implicitWidth + 12; radius: 6
                                                color: box.media.settings.cardColor; border.width: 1; border.color: box.media.settings.cardBorderColor
                                                Text { id: fgChipTxt; anchors.centerIn: parent; text: `${fgChip.modelData.name} (${fgChip.modelData.postCount})`; color: "#FFFFFF"; font: box.media.settings.popupMicroFont }
                                                MouseArea {
                                                    anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                                    onClicked: {
                                                        if (box.dbPost)
                                                            box.media.dbFavGroupOp(fgChip.modelData.id, box.dbPost.id, "add")
                                                        box.showFavGroupPicker = false
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // Parent / Children / Pixiv relationship pills
                            Flow {
                                visible: box.dbPost !== null && ((box.dbPost.parentId || "") !== "" || !!box.dbPost.hasChildren || (box.dbPost.pixivId || "") !== "")
                                Layout.fillWidth: true
                                spacing: 5
                                Rectangle {
                                    visible: box.dbPost !== null && (box.dbPost.parentId || "") !== ""
                                    height: 22; width: parTxt.implicitWidth + 12; radius: 6
                                    color: Qt.alpha("#FBBF24", 0.20); border.width: 1; border.color: Qt.alpha("#FBBF24", 0.5)
                                    Text { id: parTxt; anchors.centerIn: parent; text: qsTr("↑ Parent #%1").arg(box.dbPost ? box.dbPost.parentId : ""); color: "#FDE68A"; font: box.media.settings.popupMicroFont }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (box.dbPost) box.media.dbOpenPostById(box.dbPost.parentId) }
                                }
                                Rectangle {
                                    visible: box.dbPost !== null && !!box.dbPost.hasChildren
                                    height: 22; width: chldTxt.implicitWidth + 12; radius: 6
                                    color: Qt.alpha("#4ADE80", 0.20); border.width: 1; border.color: Qt.alpha("#4ADE80", 0.5)
                                    Text { id: chldTxt; anchors.centerIn: parent; text: qsTr("↓ View Children"); color: "#86EFAC"; font: box.media.settings.popupMicroFont }
                                    MouseArea {
                                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (box.dbPost) {
                                                box.closeRequested()
                                                box.searchDanbooruTag("parent:" + box.dbPost.id, "replace")
                                            }
                                        }
                                    }
                                }
                                Rectangle {
                                    visible: box.dbPost !== null && (box.dbPost.pixivId || "") !== ""
                                    height: 22; width: pxvTxt.implicitWidth + 12; radius: 6
                                    color: Qt.alpha("#38BDF8", 0.20); border.width: 1; border.color: Qt.alpha("#38BDF8", 0.5)
                                    Text { id: pxvTxt; anchors.centerIn: parent; text: `Pixiv #${box.dbPost ? box.dbPost.pixivId : ""} ↗`; color: "#7DD3FC"; font: box.media.settings.popupMicroFont }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (box.dbPost) box.media.openExternal("https://www.pixiv.net/artworks/" + box.dbPost.pixivId) }
                                }
                            }

                            // Pools this post belongs to
                            Flow {
                                id: dbPoolsFlow
                                readonly property var pList: box.dbPost ? box.media.toJsArray(box.dbPost.pools) : []
                                visible: pList.length > 0
                                Layout.fillWidth: true
                                spacing: 4
                                Repeater {
                                    model: dbPoolsFlow.pList
                                    delegate: Rectangle {
                                        id: poolPill
                                        required property var modelData
                                        height: 22; width: poolPillTxt.implicitWidth + 12; radius: 6
                                        color: Qt.alpha(box.media.settings.accentColor, 0.22)
                                        border.width: 1; border.color: Qt.alpha(box.media.settings.accentColor, 0.5)
                                        Text { id: poolPillTxt; anchors.centerIn: parent; text: `Pool: ${poolPill.modelData.name}`; color: "#FFFFFF"; font: box.media.settings.popupMicroFont }
                                        MouseArea {
                                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                            onClicked: { box.closeRequested(); box.openDanbooruPool(poolPill.modelData.id, poolPill.modelData.name) }
                                        }
                                    }
                                }
                            }

                            // Source URL
                            Text {
                                visible: box.dbPost !== null && (box.dbPost.source || "") !== ""
                                Layout.fillWidth: true
                                elide: Text.ElideMiddle
                                text: box.dbPost ? qsTr("Source: %1").arg(box.dbPost.source) : ""
                                color: box.media.settings.accentColor
                                font: box.media.settings.popupMicroFont
                                MouseArea {
                                    anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                    onClicked: if (box.dbPost && String(box.dbPost.source).startsWith("http")) box.media.openExternal(box.dbPost.source)
                                }
                            }

                            // Inline Wiki Popup (when user clicks ? on a tag)
                            Rectangle {
                                visible: box.media.dbWikiData !== null && !!box.media.dbWikiData.found
                                Layout.fillWidth: true
                                implicitHeight: wikiCol.implicitHeight + 12
                                radius: 8
                                color: Qt.alpha(box.media.settings.accentColor, 0.14)
                                border.width: 1; border.color: Qt.alpha(box.media.settings.accentColor, 0.40)
                                ColumnLayout {
                                    id: wikiCol
                                    anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top; anchors.margins: 6
                                    spacing: 3
                                    RowLayout {
                                        Layout.fillWidth: true
                                        Text {
                                            Layout.fillWidth: true; elide: Text.ElideRight
                                            text: box.media.dbWikiData ? `Wiki: ${box.media.dbWikiData.title || ""}` : ""
                                            color: "#FFFFFF"; font: box.media.settings.popupMicroFont
                                        }
                                        Text {
                                            text: "×"; color: box.media.settings.secondaryTextColor; font: box.media.settings.popupSmallFont
                                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: box.media.dbWikiData = null }
                                        }
                                    }
                                    Text {
                                        Layout.fillWidth: true; wrapMode: Text.WordWrap; maximumLineCount: 6; elide: Text.ElideRight
                                        text: box.media.dbWikiData ? String(box.media.dbWikiData.body || "") : ""
                                        color: box.media.settings.secondaryTextColor; font: box.media.settings.popupMicroFont
                                    }
                                }
                            }

                            // Categorized Danbooru Tags (Artist / Copyright / Character / General / Meta)
                            Repeater {
                                model: [
                                    { key: "artists", title: qsTr("Artist"), tone: "#F87171", isArtist: true },
                                    { key: "copyrights", title: qsTr("Copyright"), tone: "#C084FC", isArtist: false },
                                    { key: "characters", title: qsTr("Character"), tone: "#4ADE80", isArtist: false },
                                    { key: "general", title: qsTr("General"), tone: "#60A5FA", isArtist: false },
                                    { key: "meta", title: qsTr("Meta"), tone: "#FBBF24", isArtist: false }
                                ]

                                delegate: ColumnLayout {
                                    id: tagGrp
                                    required property var modelData
                                    readonly property var tags: box.dbPost ? box.media.toJsArray(box.dbPost[modelData.key]) : []

                                    visible: tags.length > 0
                                    Layout.fillWidth: true
                                    spacing: 4

                                    Text {
                                        text: `${tagGrp.modelData.title} (${tagGrp.tags.length})`
                                        color: tagGrp.modelData.tone
                                        font: box.media.settings.popupMicroFont
                                    }

                                    Flow {
                                        Layout.fillWidth: true
                                        spacing: 4

                                        Repeater {
                                            model: tagGrp.tags
                                            delegate: Rectangle {
                                                id: tChip
                                                required property var modelData
                                                readonly property string tStr: String(modelData)

                                                height: 22
                                                width: tChipRow.implicitWidth + 12
                                                radius: 6
                                                color: Qt.alpha(tagGrp.modelData.tone, tChipHover.hovered ? 0.28 : 0.14)
                                                border.width: 1
                                                border.color: Qt.alpha(tagGrp.modelData.tone, 0.45)

                                                HoverHandler { id: tChipHover }

                                                Row {
                                                    id: tChipRow
                                                    anchors.centerIn: parent
                                                    spacing: 5
                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: tChip.tStr.replace(/_/g, " ")
                                                        color: "#FFFFFF"
                                                        font: box.media.settings.popupMicroFont
                                                        MouseArea {
                                                            anchors.fill: parent
                                                            anchors.margins: -3
                                                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: mouse => {
                                                                box.closeRequested()
                                                                if (mouse.button === Qt.RightButton)
                                                                    box.searchDanbooruTag(tChip.tStr, "exclude")
                                                                else if (mouse.modifiers & Qt.ControlModifier)
                                                                    box.searchDanbooruTag(tChip.tStr, "add")
                                                                else
                                                                    box.searchDanbooruTag(tChip.tStr, "replace")
                                                            }
                                                        }
                                                    }
                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "?"
                                                        color: box.media.settings.tertiaryTextColor
                                                        font: box.media.settings.popupMicroFont
                                                        MouseArea {
                                                            anchors.fill: parent; anchors.margins: -3
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: box.media.dbFetchWiki(tChip.tStr)
                                                        }
                                                    }
                                                    Text {
                                                        visible: tagGrp.modelData.isArtist
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: box.media.dbIsArtistFav(tChip.tStr) ? "★" : "☆"
                                                        color: box.media.dbIsArtistFav(tChip.tStr) ? box.media.settings.favoriteColor : box.media.settings.tertiaryTextColor
                                                        font: box.media.settings.popupMicroFont
                                                        MouseArea {
                                                            anchors.fill: parent; anchors.margins: -3
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: box.media.dbToggleFavArtist(tChip.tStr)
                                                        }
                                                    }
                                                    Text {
                                                        visible: tagGrp.modelData.isArtist
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "✕"
                                                        color: "#FCA5A5"
                                                        font: box.media.settings.popupMicroFont
                                                        MouseArea {
                                                            anchors.fill: parent; anchors.margins: -3
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: {
                                                                box.media.dbHideArtist(tChip.tStr)
                                                                box.closeRequested()
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // Danbooru Comments
                            ColumnLayout {
                                id: dbCmtsCol
                                readonly property var dbCmts: box.dbPost ? box.media.toJsArray(box.dbPost.comments) : []
                                visible: dbCmts.length > 0
                                Layout.fillWidth: true
                                spacing: 5
                                Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: box.media.settings.dividerColor }
                                Text { text: qsTr("Comments (%1)").arg(dbCmtsCol.dbCmts.length); color: "#FFFFFF"; font: box.media.settings.popupMicroFont }
                                Repeater {
                                    model: dbCmtsCol.dbCmts
                                    delegate: Rectangle {
                                        id: dbCmtCard
                                        required property var modelData
                                        Layout.fillWidth: true
                                        implicitHeight: dcCol.implicitHeight + 10
                                        radius: 6; color: Qt.alpha("#FFFFFF", 0.04)
                                        ColumnLayout {
                                            id: dcCol
                                            anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top; anchors.margins: 5
                                            spacing: 2
                                            Text {
                                                text: `User #${dbCmtCard.modelData.creatorId || "?"} · ${box.media.formatDateShort(dbCmtCard.modelData.createdAt)}`
                                                color: box.media.settings.tertiaryTextColor
                                                font: box.media.settings.popupMicroFont
                                            }
                                            Text {
                                                Layout.fillWidth: true; wrapMode: Text.WordWrap
                                                text: dbCmtCard.modelData.body || ""
                                                color: box.media.settings.secondaryTextColor
                                                font: box.media.settings.popupMicroFont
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
