pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// Complete Danbooru (danbooru.donmai.us) browser:
// Default view = Gallery View, plus Split, Tall, Compact, and List view styles!
// Features: Posts + Individual G/S/Q/E Rating toggles + Sort + Media filter,
// Popular/Curated/Viewed + Date stepper, Pools + Pool Reader, Artists + Fav/Hide Artist,
// Account Favorites + Favorite Groups + Saved Searches, and Blacklist / Hidden manager.
Item {
    id: dbView

    required property var media
    signal openPostLightbox(var post)
    signal openSettingsRequested(string section)
    signal searchTagRequested(string tag)

    property var preSubViewSnapshot: null

    readonly property var visiblePosts: media.dbVisibleItems()
    readonly property var visiblePostById: {
        const map = {}
        const list = visiblePosts || []
        for (let i = 0; i < list.length; i++) {
            const it = list[i]
            if (it && it.id !== undefined)
                map[String(it.id)] = it
        }
        return map
    }
    readonly property var poolById: {
        const map = {}
        const list = media.dbPools || []
        for (let i = 0; i < list.length; i++) {
            const it = list[i]
            if (it && it.id !== undefined)
                map[String(it.id)] = it
        }
        return map
    }
    readonly property var artistById: {
        const map = {}
        const list = media.dbArtists || []
        for (let i = 0; i < list.length; i++) {
            const it = list[i]
            const k = it ? String(it.id || it.name || "") : ""
            if (k !== "")
                map[k] = it
        }
        return map
    }
    readonly property var emptyPostStub: ({
        id: "", rating: "g", mediaKind: "image", thumbUrl: "", sampleUrl: "",
        fileUrl: "", artists: [], favCount: 0
    })
    readonly property var emptyPoolStub: ({ id: "", name: "", category: "series", postCount: 0, updatedAt: "" })
    readonly property var emptyArtistStub: ({ id: "", name: "", otherNames: [] })

    readonly property int blacklistRuleCount: {
        void media.dbStateRev
        const hid = (media.dbHiddenArtists || []).length
        const lines = String(media.dbLocalBlacklist || "").split(/\r?\n/).filter(l => {
            const t = l.trim()
            return t !== "" && !t.startsWith("#")
        }).length
        return hid + lines
    }

    property bool syncingGrid: false

    ListModel { id: dbGridModel }
    ListModel { id: poolsListModel }
    ListModel { id: artGridModel }

    function syncListModel(lm: ListModel, list: var, keyFn: var, forceReset: bool, view: var) {
        const arr = list || []
        const newLen = arr.length
        const oldLen = lm.count
        const savedY = (view && !forceReset && oldLen > 0) ? Math.max(0, view.contentY) : -1
        if (!forceReset && oldLen === newLen) {
            let same = true
            for (let i = 0; i < newLen; i++) {
                if (lm.get(i).itemKey !== keyFn(arr[i], i)) {
                    same = false
                    break
                }
            }
            if (same)
                return
        }
        syncingGrid = true
        if (!forceReset && newLen > oldLen && oldLen > 0) {
            let prefixMatch = true
            for (let i = 0; i < oldLen; i++) {
                if (lm.get(i).itemKey !== keyFn(arr[i], i)) {
                    prefixMatch = false
                    break
                }
            }
            if (prefixMatch) {
                for (let i = oldLen; i < newLen; i++)
                    lm.append({ itemKey: keyFn(arr[i], i) })
                if (view && savedY > 0) {
                    view.contentY = savedY
                    Qt.callLater(() => {
                        if (view && savedY > 0 && Math.abs(view.contentY - savedY) > 4)
                            view.contentY = Math.min(savedY, Math.max(0, view.contentHeight - view.height))
                    })
                }
                syncingGrid = false
                return
            }
        }
        if (!forceReset && newLen < oldLen && newLen > 0) {
            let j = 0
            const toRemove = []
            for (let i = 0; i < oldLen; i++) {
                const oldKey = lm.get(i).itemKey
                if (j < newLen && oldKey === keyFn(arr[j], j))
                    j++
                else
                    toRemove.push(i)
            }
            if (j === newLen) {
                for (let k = toRemove.length - 1; k >= 0; k--)
                    lm.remove(toRemove[k], 1)
                syncingGrid = false
                return
            }
        }
        lm.clear()
        for (let i = 0; i < newLen; i++)
            lm.append({ itemKey: keyFn(arr[i], i) })
        syncingGrid = false
    }

    onVisiblePostsChanged: syncListModel(dbGridModel, visiblePosts, (it, idx) => String(it && it.id !== undefined ? it.id : idx), false, dbGrid)

    Component.onCompleted: {
        syncListModel(dbGridModel, visiblePosts, (it, idx) => String(it && it.id !== undefined ? it.id : idx), true, dbGrid)
        syncListModel(poolsListModel, media.dbPools, (it, idx) => String(it && it.id !== undefined ? it.id : idx), true, poolsList)
        syncListModel(artGridModel, media.dbArtists, (it, idx) => String(it ? (it.id || it.name || idx) : idx), true, artGrid)
    }

    Connections {
        target: dbView.media
        function onDbFeedResetRevChanged() {
            dbGrid.contentY = 0
        }
        function onDbPoolsChanged() {
            dbView.syncListModel(poolsListModel, dbView.media.dbPools, (it, idx) => String(it && it.id !== undefined ? it.id : idx), false, poolsList)
        }
        function onDbArtistsChanged() {
            dbView.syncListModel(artGridModel, dbView.media.dbArtists, (it, idx) => String(it ? (it.id || it.name || idx) : idx), false, artGrid)
        }
    }

    function captureSubViewSnapshot() {
        if (preSubViewSnapshot !== null)
            return
        preSubViewSnapshot = {
            subTab: media.dbSubTab,
            items: (media.dbItems || []).slice(),
            page: media.dbPage,
            hasMore: media.dbHasMore,
            scrollY: dbGrid.contentY
        }
    }

    function restoreSubViewSnapshot() {
        const snap = preSubViewSnapshot
        preSubViewSnapshot = null
        if (!snap) {
            media.dbFetchPosts(1, false)
            return
        }
        media.dbSubTab = snap.subTab
        media.dbItems = snap.items
        media.dbPage = snap.page
        media.dbHasMore = snap.hasMore
        Qt.callLater(() => {
            if (snap.scrollY >= 0)
                dbGrid.contentY = Math.min(snap.scrollY, Math.max(0, dbGrid.contentHeight - dbGrid.height))
        })
    }

    function todayIsoUtc(): string {
        const now = new Date()
        const y = now.getUTCFullYear()
        const m = String(now.getUTCMonth() + 1).padStart(2, "0")
        const d = String(now.getUTCDate()).padStart(2, "0")
        return `${y}-${m}-${d}`
    }

    readonly property bool canStepPopForward: media.dbPopDate !== "" && media.dbPopDate < todayIsoUtc()

    function stepPopDate(dir: int) {
        if (media.dbLoading)
            return
        const today = todayIsoUtc()
        if (dir > 0 && (media.dbPopDate === "" || media.dbPopDate >= today))
            return
        const baseStr = media.dbPopDate || today
        const cur = new Date(baseStr + "T00:00:00Z")
        const scale = media.dbPopKind === "viewed" ? "day" : (media.dbPopScale || "day")
        if (scale === "month") {
            const origDay = cur.getUTCDate()
            cur.setUTCDate(1)
            cur.setUTCMonth(cur.getUTCMonth() + dir)
            const lastDay = new Date(Date.UTC(cur.getUTCFullYear(), cur.getUTCMonth() + 1, 0)).getUTCDate()
            cur.setUTCDate(Math.min(origDay, lastDay))
        } else if (scale === "week") {
            cur.setUTCDate(cur.getUTCDate() + dir * 7)
        } else {
            cur.setUTCDate(cur.getUTCDate() + dir)
        }
        const y = cur.getUTCFullYear()
        const m = String(cur.getUTCMonth() + 1).padStart(2, "0")
        const d = String(cur.getUTCDate()).padStart(2, "0")
        const nextIso = `${y}-${m}-${d}`
        if (nextIso >= today)
            media.dbPopDate = ""
        else
            media.dbPopDate = nextIso
        media.dbFetchPopular()
    }

    function openPool(poolObj: var) {
        captureSubViewSnapshot()
        media.dbActivePool = poolObj
        media.dbActiveArtist = ""
        media.dbSubTab = "posts"
        media.dbFetchPosts(1, false)
    }

    function closePool() {
        media.dbActivePool = null
        restoreSubViewSnapshot()
    }

    function openArtist(artistName: string) {
        captureSubViewSnapshot()
        media.dbActiveArtist = String(artistName || "").trim()
        media.dbActivePool = null
        media.dbSubTab = "posts"
        media.dbFetchPosts(1, false)
    }

    function closeArtist() {
        media.dbActiveArtist = ""
        restoreSubViewSnapshot()
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 10
        spacing: 8

        // ── ACTIVE POOL OR ARTIST BANNER (with clean × Close) ──
        Rectangle {
            visible: dbView.media.dbActivePool !== null || dbView.media.dbActiveArtist !== ""
            Layout.fillWidth: true
            Layout.preferredHeight: 32
            radius: 8
            color: Qt.alpha(dbView.media.settings.accentColor, 0.16)
            border.width: 1
            border.color: Qt.alpha(dbView.media.settings.accentColor, 0.48)

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 8
                spacing: 8

                Text {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    elide: Text.ElideRight
                    text: dbView.media.dbActivePool !== null
                        ? qsTr("Pool #%1 · %2").arg(dbView.media.dbActivePool.id).arg(dbView.media.dbActivePool.name || "")
                        : qsTr("Artist: %1").arg(dbView.media.dbActiveArtist.replace(/_/g, " "))
                    color: dbView.media.settings.textColor
                    font: dbView.media.settings.popupSmallFont
                }

                // Pin / Hide Artist quick actions when viewing an Artist
                Rectangle {
                    id: artFavBtn
                    visible: dbView.media.dbActiveArtist !== ""
                    readonly property bool isFav: dbView.media.dbIsArtistFav(dbView.media.dbActiveArtist)
                    Layout.preferredHeight: 22; Layout.preferredWidth: artFavTxt.implicitWidth + 12; radius: 6
                    color: artFavBtn.isFav ? Qt.alpha(dbView.media.settings.favoriteColor, 0.24) : dbView.media.settings.cardColor
                    border.width: 1; border.color: artFavBtn.isFav ? dbView.media.settings.favoriteColor : dbView.media.settings.cardBorderColor
                    Text { id: artFavTxt; anchors.centerIn: parent; text: artFavBtn.isFav ? qsTr("★ Pinned") : qsTr("☆ Pin Artist"); color: dbView.media.settings.textColor; font: dbView.media.settings.popupMicroFont }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: dbView.media.dbToggleFavArtist(dbView.media.dbActiveArtist) }
                }

                Rectangle {
                    visible: dbView.media.dbActiveArtist !== ""
                    Layout.preferredHeight: 22; Layout.preferredWidth: artHidTxt.implicitWidth + 12; radius: 6
                    color: dbView.media.settings.cardColor; border.width: 1; border.color: dbView.media.settings.cardBorderColor
                    Text { id: artHidTxt; anchors.centerIn: parent; text: qsTr("Hide"); color: dbView.media.settings.criticalColor; font: dbView.media.settings.popupMicroFont }
                    MouseArea {
                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            dbView.media.dbHideArtist(dbView.media.dbActiveArtist)
                            dbView.closeArtist()
                        }
                    }
                }

                Rectangle {
                    Layout.preferredHeight: 22; Layout.preferredWidth: clsBanTxt.implicitWidth + 14; radius: 6
                    color: clsBanH.containsMouse ? dbView.media.settings.hoverColor : dbView.media.settings.cardColor
                    border.width: 1; border.color: dbView.media.settings.cardBorderColor
                    Text { id: clsBanTxt; anchors.centerIn: parent; text: qsTr("× Close"); color: dbView.media.settings.textColor; font: dbView.media.settings.popupMicroFont }
                    MouseArea {
                        id: clsBanH; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (dbView.media.dbActivePool !== null) dbView.closePool()
                            else dbView.closeArtist()
                        }
                    }
                }
            }
        }

        // ── DANBOORU SUB-TABS ROW ──
        RowLayout {
            Layout.fillWidth: true
            spacing: 5

            Repeater {
                model: [
                    { id: "posts", label: qsTr("Posts") },
                    { id: "popular", label: qsTr("Popular") },
                    { id: "pools", label: qsTr("Pools") },
                    { id: "artists", label: qsTr("Artists") },
                    { id: "favorites", label: qsTr("♥ Favorites") },
                    { id: "hidden", label: dbView.blacklistRuleCount > 0 ? qsTr("Blacklist (%1)").arg(dbView.blacklistRuleCount) : qsTr("Blacklist") }
                ]
                delegate: Rectangle {
                    id: dbTab
                    required property var modelData
                    readonly property bool on: dbView.media.dbSubTab === modelData.id
                    Layout.preferredHeight: 26; Layout.preferredWidth: dbTabTxt.implicitWidth + 16; radius: 7
                    color: on ? Qt.alpha(dbView.media.settings.accentColor, 0.25)
                        : dbTabH.containsMouse ? dbView.media.settings.hoverColor : dbView.media.settings.cardColor
                    border.width: 1; border.color: on ? Qt.alpha(dbView.media.settings.accentColor, 0.55) : dbView.media.settings.cardBorderColor
                    Text {
                        id: dbTabTxt; anchors.centerIn: parent
                        text: dbTab.modelData.label
                        color: dbTab.on ? dbView.media.settings.textColor : dbView.media.settings.secondaryTextColor
                        font.family: dbView.media.settings.popupMicroFont.family
                        font.pixelSize: 11; font.weight: dbTab.on ? 700 : 600
                        font.variableAxes: dbView.media.settings.popupMicroFont.variableAxes
                    }
                    MouseArea {
                        id: dbTabH; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            dbView.preSubViewSnapshot = null
                            dbView.media.dbActivePool = null
                            dbView.media.dbActiveArtist = ""
                            dbView.media.dbError = ""
                            dbView.media.dbSubTab = dbTab.modelData.id
                            if (dbTab.modelData.id === "posts") {
                                dbView.media.dbActiveFavGroupId = ""
                                dbView.media.dbFetchPosts(1, false)
                            } else if (dbTab.modelData.id === "popular") {
                                dbView.media.dbFetchPopular()
                            } else if (dbTab.modelData.id === "pools" && dbView.media.dbPools.length === 0) {
                                dbView.media.dbFetchPools(dbView.media.dbQuery, 1, false)
                            } else if (dbTab.modelData.id === "artists" && dbView.media.dbArtists.length === 0) {
                                dbView.media.dbFetchArtists(dbView.media.dbQuery, 1, false)
                            } else if (dbTab.modelData.id === "favorites") {
                                if (dbView.media.dbLoggedIn) {
                                    dbView.media.dbFetchFavGroups()
                                    dbView.media.dbFetchSavedSearches()
                                    dbView.media.dbFetchPosts(1, false)
                                }
                            }
                        }
                    }
                }
            }

            Item { Layout.fillWidth: true }

            // Individual Danbooru Rating Toggles (G / S / Q / E — works on Posts, Popular & Favorites!)
            Rectangle {
                visible: dbView.media.dbSubTab === "posts" || dbView.media.dbSubTab === "popular" || dbView.media.dbSubTab === "favorites"
                Layout.preferredHeight: 24
                Layout.preferredWidth: dbRatRow.implicitWidth + 4
                radius: 6
                color: dbView.media.dark ? Qt.alpha("#000000", 0.26) : Qt.alpha("#000000", 0.05)
                border.width: 1; border.color: dbView.media.settings.cardBorderColor

                Row {
                    id: dbRatRow
                    anchors.centerIn: parent
                    spacing: 1
                    Repeater {
                        model: [
                            { idx: 0, label: "G", tip: qsTr("General (SFW)"), tone: "#6CCB5F" },
                            { idx: 1, label: "S", tip: qsTr("Sensitive"), tone: "#38BDF8" },
                            { idx: 2, label: "Q", tip: qsTr("Questionable"), tone: "#FFD166" },
                            { idx: 3, label: "E", tip: qsTr("Explicit (NSFW)"), tone: "#FF6464" }
                        ]
                        delegate: Rectangle {
                            id: rPill
                            required property var modelData
                            readonly property bool on: dbView.media.dbRatingBit(modelData.idx)
                            height: 20; width: 22; radius: 4
                            color: on ? Qt.alpha(modelData.tone, 0.30) : rPillH.containsMouse ? dbView.media.settings.hoverColor : "transparent"
                            border.width: on ? 1 : 0; border.color: Qt.alpha(modelData.tone, 0.65)
                            Text {
                                anchors.centerIn: parent
                                text: rPill.modelData.label
                                color: rPill.on ? dbView.media.settings.textColor : dbView.media.settings.tertiaryTextColor
                                font.family: dbView.media.settings.popupMicroFont.family
                                font.pixelSize: 11; font.weight: rPill.on ? 700 : 600
                            }
                            MouseArea {
                                id: rPillH; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: dbView.media.toggleDbRating(rPill.modelData.idx)
                            }
                            ToolTip.visible: rPillH.containsMouse; ToolTip.delay: 300; ToolTip.text: rPill.modelData.tip
                        }
                    }
                }
            }
        }

        // ── CONTEXTUAL FILTER BAR (Posts Sort/Media | Popular Scale/Date | Favorites Groups & Saved Searches) ──
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 5
            visible: dbView.media.dbSubTab === "posts" || dbView.media.dbSubTab === "popular" || dbView.media.dbSubTab === "favorites"

            Flow {
                Layout.fillWidth: true
                spacing: 5
                visible: dbView.media.dbSubTab === "posts" || dbView.media.dbSubTab === "popular"

                // Posts Sort & Media Type controls
                Repeater {
                    model: dbView.media.dbSubTab === "posts"
                        ? [
                            { id: "newest", label: qsTr("Newest") },
                            { id: "score", label: qsTr("Score") },
                            { id: "favcount", label: qsTr("Favs") },
                            { id: "rank", label: qsTr("Hot") },
                            { id: "random", label: qsTr("Random") },
                            { id: "landscape", label: qsTr("Wide") },
                            { id: "portrait", label: qsTr("Portrait") }
                        ] : []
                    delegate: Rectangle {
                        id: dSort
                        required property var modelData
                        readonly property bool on: dbView.media.dbSort === modelData.id
                        height: 22; width: dSortTxt.implicitWidth + 12; radius: 6
                        color: on ? Qt.alpha(dbView.media.settings.accentColor, 0.24) : dbView.media.settings.cardColor
                        border.width: 1; border.color: on ? dbView.media.settings.accentColor : dbView.media.settings.cardBorderColor
                        Text { id: dSortTxt; anchors.centerIn: parent; text: dSort.modelData.label; color: dSort.on ? dbView.media.settings.textColor : dbView.media.settings.secondaryTextColor; font: dbView.media.settings.popupMicroFont }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                dbView.media.dbSort = dSort.modelData.id
                                dbView.media.saveState()
                                dbView.media.dbFetchPosts(1, false)
                            }
                        }
                    }
                }

                // Media Filter (All / Images / GIF / Video) on Posts
                Repeater {
                    model: dbView.media.dbSubTab === "posts"
                        ? [
                            { id: "all", label: qsTr("All") },
                            { id: "image", label: qsTr("Img") },
                            { id: "gif", label: qsTr("GIF") },
                            { id: "video", label: qsTr("Vid") }
                        ] : []
                    delegate: Rectangle {
                        id: mfBtn
                        required property var modelData
                        readonly property bool on: dbView.media.dbMediaFilter === modelData.id
                        height: 22; width: mfTxt.implicitWidth + 10; radius: 6
                        color: on ? Qt.alpha(dbView.media.settings.accentColor, 0.20) : "transparent"
                        border.width: 1; border.color: on ? dbView.media.settings.accentColor : dbView.media.settings.cardBorderColor
                        Text { id: mfTxt; anchors.centerIn: parent; text: mfBtn.modelData.label; color: mfBtn.on ? dbView.media.settings.textColor : dbView.media.settings.tertiaryTextColor; font: dbView.media.settings.popupMicroFont }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                dbView.media.dbMediaFilter = mfBtn.modelData.id
                                dbView.media.dbFetchPosts(1, false)
                            }
                        }
                    }
                }

                // Popular Kind (Popular / Most Viewed) + Scale (Day / Week / Month) + Date Stepper
                Repeater {
                    model: dbView.media.dbSubTab === "popular"
                        ? [
                            { id: "popular", label: qsTr("Popular") },
                            { id: "viewed", label: qsTr("Most Viewed") }
                        ] : []
                    delegate: Rectangle {
                        id: pkOpt
                        required property var modelData
                        readonly property bool on: dbView.media.dbPopKind === modelData.id
                        height: 22; width: pkTxt.implicitWidth + 12; radius: 6
                        color: on ? Qt.alpha(dbView.media.settings.accentColor, 0.24) : dbView.media.settings.cardColor
                        border.width: 1; border.color: on ? dbView.media.settings.accentColor : dbView.media.settings.cardBorderColor
                        Text { id: pkTxt; anchors.centerIn: parent; text: pkOpt.modelData.label; color: pkOpt.on ? dbView.media.settings.textColor : dbView.media.settings.secondaryTextColor; font: dbView.media.settings.popupMicroFont }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: { dbView.media.dbPopKind = pkOpt.modelData.id; dbView.media.dbPopDate = ""; dbView.media.dbFetchPopular() }
                        }
                    }
                }

                Repeater {
                    model: (dbView.media.dbSubTab === "popular" && dbView.media.dbPopKind !== "viewed")
                        ? [
                            { id: "day", label: qsTr("Day") },
                            { id: "week", label: qsTr("Week") },
                            { id: "month", label: qsTr("Month") }
                        ] : []
                    delegate: Rectangle {
                        id: psOpt
                        required property var modelData
                        readonly property bool on: dbView.media.dbPopScale === modelData.id
                        height: 22; width: psTxt.implicitWidth + 10; radius: 6
                        color: on ? Qt.alpha(dbView.media.settings.accentColor, 0.20) : "transparent"
                        border.width: 1; border.color: on ? dbView.media.settings.accentColor : dbView.media.settings.cardBorderColor
                        Text { id: psTxt; anchors.centerIn: parent; text: psOpt.modelData.label; color: psOpt.on ? dbView.media.settings.textColor : dbView.media.settings.secondaryTextColor; font: dbView.media.settings.popupMicroFont }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: { dbView.media.dbPopScale = psOpt.modelData.id; dbView.media.dbPopDate = ""; dbView.media.dbFetchPopular() }
                        }
                    }
                }

                Row {
                    visible: dbView.media.dbSubTab === "popular"
                    height: 22
                    spacing: 4
                    readonly property bool canNext: !dbView.media.dbLoading && dbView.canStepPopForward

                    Rectangle {
                        height: 22; width: 22; radius: 5
                        color: !dbView.media.dbLoading && dbPrevH.containsMouse ? dbView.media.settings.hoverColor : dbView.media.settings.cardColor
                        border.width: 1; border.color: dbView.media.settings.cardBorderColor
                        opacity: dbView.media.dbLoading ? 0.45 : 1.0
                        Text { anchors.centerIn: parent; text: "◀"; color: dbView.media.settings.textColor; font: dbView.media.settings.popupMicroFont }
                        MouseArea {
                            id: dbPrevH; anchors.fill: parent; hoverEnabled: true
                            enabled: !dbView.media.dbLoading
                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: dbView.stepPopDate(-1)
                        }
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: dbView.media.dbPopDate || qsTr("Today")
                        color: dbView.media.settings.secondaryTextColor
                        font: dbView.media.settings.popupMicroFont
                    }
                    Rectangle {
                        height: 22; width: 22; radius: 5
                        color: parent.canNext && dbNextH.containsMouse ? dbView.media.settings.hoverColor : dbView.media.settings.cardColor
                        border.width: 1; border.color: dbView.media.settings.cardBorderColor
                        opacity: parent.canNext ? 1.0 : 0.32
                        Text { anchors.centerIn: parent; text: "▶"; color: dbView.media.settings.textColor; font: dbView.media.settings.popupMicroFont }
                        MouseArea {
                            id: dbNextH; anchors.fill: parent; hoverEnabled: true
                            enabled: parent.parent.canNext
                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: dbView.stepPopDate(1)
                        }
                    }
                }

                Text {
                    height: 22
                    verticalAlignment: Text.AlignVCenter
                    leftPadding: 4
                    text: dbView.media.dbLoading
                        ? (dbView.visiblePosts.length > 0 ? qsTr("Loading…") : "")
                        : (dbView.visiblePosts.length > 0 ? qsTr("%1 posts").arg(dbView.visiblePosts.length) : "")
                    color: dbView.media.settings.tertiaryTextColor
                    font: dbView.media.settings.popupMicroFont
                }
            }

            // Favorites: My Favorites + Favorite Groups pills
            RowLayout {
                visible: dbView.media.dbSubTab === "favorites" && dbView.media.dbLoggedIn
                Layout.fillWidth: true
                spacing: 6

                Flickable {
                    Layout.fillWidth: true; Layout.preferredHeight: 24
                    contentWidth: fgStrip.implicitWidth; contentHeight: height; clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    Row {
                        id: fgStrip; height: parent.height; spacing: 5
                        Rectangle {
                            readonly property bool on: dbView.media.dbActiveFavGroupId === ""
                            anchors.verticalCenter: parent.verticalCenter
                            height: 22; width: allFTxt.implicitWidth + 12; radius: 6
                            color: on ? Qt.alpha("#FB7185", 0.25) : dbView.media.settings.cardColor
                            border.width: 1; border.color: on ? "#FB7185" : dbView.media.settings.cardBorderColor
                            Text { id: allFTxt; anchors.centerIn: parent; text: qsTr("All Favorites (%1)").arg(dbView.media.dbFavCountTotal); color: dbView.media.settings.textColor; font: dbView.media.settings.popupMicroFont }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { dbView.media.dbActiveFavGroupId = ""; dbView.media.dbFetchPosts(1, false) } }
                        }
                        Repeater {
                            model: dbView.media.dbFavGroups
                            delegate: Rectangle {
                                id: fgTab
                                required property var modelData
                                readonly property bool on: dbView.media.dbActiveFavGroupId === String(modelData.id)
                                anchors.verticalCenter: parent.verticalCenter
                                height: 22; width: fgTabTxt.implicitWidth + 12; radius: 6
                                color: on ? Qt.alpha(dbView.media.settings.accentColor, 0.25) : dbView.media.settings.cardColor
                                border.width: 1; border.color: on ? dbView.media.settings.accentColor : dbView.media.settings.cardBorderColor
                                Text { id: fgTabTxt; anchors.centerIn: parent; text: `${fgTab.modelData.name} (${fgTab.modelData.postCount})`; color: dbView.media.settings.textColor; font: dbView.media.settings.popupMicroFont }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { dbView.media.dbActiveFavGroupId = String(fgTab.modelData.id); dbView.media.dbFetchPosts(1, false) } }
                            }
                        }
                    }
                }

                Text {
                    text: dbView.media.dbLoading
                        ? (dbView.visiblePosts.length > 0 ? qsTr("Loading…") : "")
                        : (dbView.visiblePosts.length > 0 ? qsTr("%1 posts").arg(dbView.visiblePosts.length) : "")
                    color: dbView.media.settings.tertiaryTextColor
                    font: dbView.media.settings.popupMicroFont
                }
            }

            // Saved Searches & Pinned Artists strip inside Favorites tab
            Flickable {
                visible: dbView.media.dbSubTab === "favorites" && ((dbView.media.dbSavedSearches || []).length > 0 || (dbView.media.dbFavArtists || []).length > 0)
                Layout.fillWidth: true; Layout.preferredHeight: 24
                contentWidth: savRow.implicitWidth; contentHeight: height; clip: true
                boundsBehavior: Flickable.StopAtBounds
                Row {
                    id: savRow; height: parent.height; spacing: 5
                    Repeater {
                        model: dbView.media.dbFavArtists
                        delegate: Rectangle {
                            id: faChip
                            required property var modelData
                            anchors.verticalCenter: parent.verticalCenter
                            height: 21; width: faTxt.implicitWidth + 12; radius: 10
                            color: Qt.alpha("#F87171", 0.20); border.width: 1; border.color: Qt.alpha("#F87171", 0.45)
                            Text { id: faTxt; anchors.centerIn: parent; text: `★ ${String(faChip.modelData).replace(/_/g, " ")}`; color: dbView.media.settings.textColor; font: dbView.media.settings.popupMicroFont }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: dbView.openArtist(String(faChip.modelData)) }
                        }
                    }
                    Repeater {
                        model: dbView.media.dbSavedSearches
                        delegate: Rectangle {
                            id: ssChip
                            required property var modelData
                            anchors.verticalCenter: parent.verticalCenter
                            height: 21; width: ssRow.implicitWidth + 12; radius: 10
                            color: Qt.alpha(dbView.media.settings.accentColor, 0.16); border.width: 1; border.color: Qt.alpha(dbView.media.settings.accentColor, 0.42)
                            Row {
                                id: ssRow; anchors.centerIn: parent; spacing: 4
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: dbView.media.theme.icons.search
                                    color: dbView.media.settings.accentColor
                                    font.family: dbView.media.theme.iconFontFamily
                                    font.pixelSize: 10 + dbView.media.theme.iconSizeAdjust
                                }
                                Text { anchors.verticalCenter: parent.verticalCenter; text: ssChip.modelData.query; color: dbView.media.settings.textColor; font: dbView.media.settings.popupMicroFont }
                            }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: dbView.searchTagRequested(ssChip.modelData.query) }
                        }
                    }
                }
            }
        }

        // ── MAIN CONTENT AREA ──
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            // Sign-in prompt when viewing Danbooru Favorites while signed out
            Column {
                anchors.centerIn: parent
                visible: dbView.media.dbSubTab === "favorites" && !dbView.media.dbLoggedIn
                width: Math.min(460, parent.width - 40)
                spacing: 10
                Text {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    horizontalAlignment: Text.AlignHCenter
                    text: qsTr("Sign in with your Danbooru username & API key to view Favorites, Favorite Groups & Saved Searches")
                    color: dbView.media.settings.secondaryTextColor
                    font: dbView.media.settings.popupSmallFont
                }
                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    height: 30; width: dbSignTxt.implicitWidth + 24; radius: 8
                    color: dbView.media.settings.accentColor
                    Text { id: dbSignTxt; anchors.centerIn: parent; text: qsTr("Sign in in Settings"); color: dbView.media.settings.textOnAccentColor; font: dbView.media.settings.popupSmallFont }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: dbView.openSettingsRequested("accounts") }
                }
            }

            // Connection / query error message with quick Settings link
            Column {
                anchors.centerIn: parent
                visible: dbView.media.dbError !== "" && dbView.visiblePosts.length === 0
                    && (dbView.media.dbSubTab === "posts" || dbView.media.dbSubTab === "popular" || (dbView.media.dbSubTab === "favorites" && dbView.media.dbLoggedIn))
                spacing: 10
                width: Math.min(480, parent.width - 40)
                Text {
                    width: parent.width; wrapMode: Text.WordWrap; horizontalAlignment: Text.AlignHCenter
                    text: dbView.media.dbError
                    color: dbView.media.settings.secondaryTextColor
                    font: dbView.media.settings.popupSmallFont
                }
                Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 8
                    Rectangle {
                        height: 28; width: rtryTxt.implicitWidth + 18; radius: 7
                        color: dbView.media.settings.accentColor
                        Text { id: rtryTxt; anchors.centerIn: parent; text: qsTr("Retry"); color: dbView.media.settings.textOnAccentColor; font: dbView.media.settings.popupMicroFont }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: dbView.media.dbSubTab === "popular" ? dbView.media.dbFetchPopular() : dbView.media.dbFetchPosts(1, false)
                        }
                    }
                }
            }

            // Loading / Empty results indicator
            Text {
                anchors.centerIn: parent
                visible: dbView.media.dbError === "" && dbView.visiblePosts.length === 0
                    && (dbView.media.dbSubTab === "posts" || dbView.media.dbSubTab === "popular" || (dbView.media.dbSubTab === "favorites" && dbView.media.dbLoggedIn))
                text: dbView.media.dbLoading ? qsTr("Loading Danbooru posts…") : qsTr("No posts matched your filters")
                color: dbView.media.settings.tertiaryTextColor
                font: dbView.media.settings.popupSmallFont
            }

            // A) POOLS BROWSER
            ListView {
                id: poolsList
                visible: dbView.media.dbSubTab === "pools"
                anchors.fill: parent
                clip: true; spacing: 6
                boundsBehavior: Flickable.StopAtBounds
                model: poolsListModel
                ScrollBar.vertical: MatterScrollBar {
                    thumbColor: dbView.media.settings.textColor
                    accentColor: dbView.media.settings.accentColor
                }
                Text {
                    anchors.centerIn: parent
                    visible: poolsList.count === 0
                    text: dbView.media.dbPoolsLoading ? qsTr("Loading pools…") : qsTr("No pools found")
                    color: dbView.media.settings.tertiaryTextColor
                    font: dbView.media.settings.popupSmallFont
                }
                onContentYChanged: {
                    if (dbView.visible && visible && dbView.media.dbPoolsHasMore && !dbView.media.dbPoolsLoading && contentHeight > height && contentY + height >= contentHeight - 260)
                        dbView.media.dbFetchPools(dbView.media.dbQuery, dbView.media.dbPoolsPage + 1, true)
                }
                delegate: Rectangle {
                    id: poolRow
                    required property string itemKey
                    readonly property var poolObj: dbView.poolById[itemKey] || dbView.emptyPoolStub
                    width: ListView.view ? ListView.view.width - 14 : 0; height: 54; radius: 8
                    color: poolRowH.containsMouse ? dbView.media.settings.hoverColor : dbView.media.settings.cardColor
                    border.width: 1; border.color: dbView.media.settings.cardBorderColor
                    RowLayout {
                        anchors.fill: parent; anchors.margins: 9; spacing: 10
                        ColumnLayout {
                            Layout.fillWidth: true; Layout.minimumWidth: 0; spacing: 2
                            Text { Layout.fillWidth: true; elide: Text.ElideRight; text: poolRow.poolObj.name || ("Pool #" + poolRow.poolObj.id); color: dbView.media.settings.textColor; font: dbView.media.settings.popupSmallFont }
                            Text { text: `#${poolRow.poolObj.id} · ${poolRow.poolObj.category || "series"} · ${poolRow.poolObj.postCount || 0} posts · ${dbView.media.formatDateShort(poolRow.poolObj.updatedAt)}`; color: dbView.media.settings.tertiaryTextColor; font: dbView.media.settings.popupMicroFont }
                        }
                        Text { text: qsTr("Open →"); color: dbView.media.settings.accentColor; font: dbView.media.settings.popupMicroFont }
                    }
                    MouseArea {
                        id: poolRowH; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: dbView.openPool(poolRow.poolObj)
                    }
                }
            }

            // B) ARTISTS BROWSER
            GridView {
                id: artGrid
                visible: dbView.media.dbSubTab === "artists"
                anchors.fill: parent
                readonly property int cols: Math.max(2, Math.floor((width - 14) / 235))
                cellWidth: Math.floor((width - 14) / cols)
                cellHeight: 62
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: artGridModel
                ScrollBar.vertical: MatterScrollBar {
                    thumbColor: dbView.media.settings.textColor
                    accentColor: dbView.media.settings.accentColor
                }
                Text {
                    anchors.centerIn: parent
                    visible: artGrid.count === 0
                    text: dbView.media.dbArtistsLoading ? qsTr("Loading artists…") : qsTr("No artists found")
                    color: dbView.media.settings.tertiaryTextColor
                    font: dbView.media.settings.popupSmallFont
                }
                onContentYChanged: {
                    if (dbView.visible && visible && dbView.media.dbArtistsHasMore && !dbView.media.dbArtistsLoading && contentHeight > height && contentY + height >= contentHeight - 260)
                        dbView.media.dbFetchArtists(dbView.media.dbQuery, dbView.media.dbArtistsPage + 1, true)
                }
                delegate: Item {
                    id: artCell
                    required property string itemKey
                    readonly property var artObj: dbView.artistById[itemKey] || dbView.emptyArtistStub
                    width: artGrid.cellWidth; height: artGrid.cellHeight
                    Rectangle {
                        anchors.fill: parent; anchors.margins: 4; radius: 8
                        color: artCellH.containsMouse ? dbView.media.settings.hoverColor : dbView.media.settings.cardColor
                        border.width: 1; border.color: dbView.media.settings.cardBorderColor
                        MouseArea { id: artCellH; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: dbView.openArtist(artCell.artObj.name) }
                        RowLayout {
                            anchors.fill: parent; anchors.margins: 8; spacing: 6
                            ColumnLayout {
                                Layout.fillWidth: true; Layout.minimumWidth: 0; spacing: 1
                                Text { Layout.fillWidth: true; elide: Text.ElideRight; text: String(artCell.artObj.name || "").replace(/_/g, " "); color: "#FCA5A5"; font: dbView.media.settings.popupSmallFont }
                                Text {
                                    Layout.fillWidth: true; elide: Text.ElideRight
                                    text: dbView.media.toJsArray(artCell.artObj.otherNames).slice(0, 2).join(", ") || ("Artist #" + artCell.artObj.id)
                                    color: dbView.media.settings.tertiaryTextColor; font: dbView.media.settings.popupMicroFont
                                }
                            }
                            Rectangle {
                                id: artCellFavBtn
                                readonly property bool isFav: dbView.media.dbIsArtistFav(artCell.artObj.name)
                                Layout.preferredWidth: 22; Layout.preferredHeight: 22; radius: 11
                                color: artCellFavBtn.isFav ? Qt.alpha(dbView.media.settings.favoriteColor, 0.25) : "transparent"
                                Text { anchors.centerIn: parent; text: dbView.media.theme.icons.star; color: artCellFavBtn.isFav ? dbView.media.settings.favoriteColor : dbView.media.settings.tertiaryTextColor; font.family: artCellFavBtn.isFav ? dbView.media.theme.iconFillFontFamily : dbView.media.theme.iconFontFamily; font.pixelSize: 12 + dbView.media.theme.iconSizeAdjust }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: dbView.media.dbToggleFavArtist(artCell.artObj.name) }
                            }
                            Rectangle {
                                Layout.preferredWidth: 22; Layout.preferredHeight: 22; radius: 11; color: "transparent"
                                Text { anchors.centerIn: parent; text: dbView.media.theme.icons.eyeOff; color: dbView.media.settings.criticalColor; font.family: dbView.media.theme.iconFontFamily; font.pixelSize: 11 + dbView.media.theme.iconSizeAdjust }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: dbView.media.dbHideArtist(artCell.artObj.name) }
                            }
                        }
                    }
                }
            }

            // C) BLACKLIST & HIDDEN ARTISTS MANAGER
            ColumnLayout {
                visible: dbView.media.dbSubTab === "hidden"
                anchors.fill: parent
                spacing: 10

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Text {
                        Layout.fillWidth: true
                        text: qsTr("Hidden Artists (always hidden) & Local Blacklist Tags (one rule per line, e.g. 'guro' or 'rating:e 1boy'):")
                        color: dbView.media.settings.secondaryTextColor
                        font: dbView.media.settings.popupMicroFont
                    }
                    Rectangle {
                        Layout.preferredHeight: 24; Layout.preferredWidth: blEnTxt.implicitWidth + 14; radius: 6
                        color: dbView.media.dbBlacklistEnabled ? Qt.alpha(dbView.media.settings.accentColor, 0.25) : dbView.media.settings.cardColor
                        border.width: 1; border.color: dbView.media.dbBlacklistEnabled ? dbView.media.settings.accentColor : dbView.media.settings.cardBorderColor
                        Text { id: blEnTxt; anchors.centerIn: parent; text: dbView.media.dbBlacklistEnabled ? qsTr("Filter: On") : qsTr("Filter: Off"); color: dbView.media.settings.textColor; font: dbView.media.settings.popupMicroFont }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                dbView.media.dbBlacklistEnabled = !dbView.media.dbBlacklistEnabled
                                dbView.media.dbStateRev++
                                dbView.media.saveState()
                            }
                        }
                    }
                    Rectangle {
                        visible: dbView.media.dbLoggedIn
                        Layout.preferredHeight: 24; Layout.preferredWidth: syncB2Txt.implicitWidth + 14; radius: 6
                        color: dbView.media.settings.accentColor
                        Text { id: syncB2Txt; anchors.centerIn: parent; text: qsTr("Sync to Danbooru"); color: dbView.media.settings.textOnAccentColor; font: dbView.media.settings.popupMicroFont }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: dbView.media.dbSyncBlacklistToAccount() }
                    }
                }

                // Hidden Artists chips
                Flow {
                    Layout.fillWidth: true; spacing: 5
                    Repeater {
                        model: { void dbView.media.dbStateRev; return dbView.media.dbHiddenArtists || [] }
                        delegate: Rectangle {
                            id: haChip
                            required property var modelData
                            height: 24; width: haTxt.implicitWidth + 14; radius: 12
                            color: Qt.alpha("#FF6464", 0.20); border.width: 1; border.color: Qt.alpha("#FF6464", 0.5)
                            Text { id: haTxt; anchors.centerIn: parent; text: `${String(haChip.modelData)}  ×`; color: "#FCA5A5"; font: dbView.media.settings.popupMicroFont }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: dbView.media.dbUnhideArtist(String(haChip.modelData)) }
                        }
                    }
                }

                // Editable local blacklist rules
                Rectangle {
                    Layout.fillWidth: true; Layout.fillHeight: true; radius: 9
                    color: dbView.media.dark ? Qt.alpha("#000000", 0.28) : Qt.alpha("#000000", 0.05)
                    border.width: 1; border.color: dbView.media.settings.cardBorderColor
                    Flickable {
                        anchors.fill: parent; anchors.margins: 8; clip: true
                        TextArea.flickable: TextArea {
                            id: blEditor
                            text: dbView.media.dbLocalBlacklist
                            color: dbView.media.settings.textColor
                            font: dbView.media.settings.popupSmallFont
                            wrapMode: TextArea.Wrap
                            background: null
                            placeholderText: qsTr("Add blacklisted tags here (one per line)…")
                            placeholderTextColor: dbView.media.settings.tertiaryTextColor
                            onTextChanged: {
                                if (text !== dbView.media.dbLocalBlacklist) {
                                    dbView.media.dbLocalBlacklist = text
                                    blSaveTimer.restart()
                                }
                            }
                            Timer {
                                id: blSaveTimer
                                interval: 350
                                onTriggered: {
                                    dbView.media.dbStateRev++
                                    dbView.media.saveState()
                                }
                            }
                        }
                    }
                }
            }

            // D) DANBOORU TALL ARTWORK GRID (uncropped PreserveAspectFit cards tailored for illustrations)
            GridView {
                id: dbGrid
                visible: dbView.media.dbSubTab === "posts"
                    || dbView.media.dbSubTab === "popular"
                    || (dbView.media.dbSubTab === "favorites" && dbView.media.dbLoggedIn)
                anchors.fill: parent
                readonly property int cols: Math.max(4, Math.floor((width - 14) / 195))
                cellWidth: Math.floor((width - 14) / cols)
                cellHeight: Math.round(cellWidth * 1.32)
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                currentIndex: -1
                highlightFollowsCurrentItem: false
                cacheBuffer: cellHeight * 4
                model: dbGridModel

                ScrollBar.vertical: MatterScrollBar {
                    thumbColor: dbView.media.settings.textColor
                    accentColor: dbView.media.settings.accentColor
                }

                onContentYChanged: {
                    if (dbView.syncingGrid)
                        return
                    if (dbView.visible && visible && dbView.media.dbHasMore && !dbView.media.dbLoading
                        && contentHeight > height && contentY + height >= contentHeight - cellHeight * 2.5) {
                        if (dbView.media.dbSubTab === "popular") {
                            if (dbView.media.dbPopKind !== "viewed")
                                dbView.media.dbFetchPopular(dbView.media.dbPage + 1, true)
                        } else {
                            dbView.media.dbFetchPosts(dbView.media.dbPage + 1, true)
                        }
                    }
                }

                footer: Item {
                    readonly property bool supportsPaging: dbView.media.dbSubTab !== "popular" || dbView.media.dbPopKind !== "viewed"
                    readonly property bool canMore: supportsPaging && (dbView.media.dbLoading || dbView.media.dbHasMore) && dbGridModel.count > 0
                    width: dbGrid.width - 14
                    height: canMore ? 44 : 8

                    Rectangle {
                        anchors.centerIn: parent
                        visible: parent.canMore
                        height: 28
                        width: dbMoreTxt.implicitWidth + 24
                        radius: 8
                        color: dbMoreH.containsMouse ? dbView.media.settings.hoverColor : dbView.media.settings.cardColor
                        border.width: 1
                        border.color: dbView.media.settings.cardBorderColor
                        opacity: dbView.media.dbLoading ? 0.65 : 1.0

                        Text {
                            id: dbMoreTxt
                            anchors.centerIn: parent
                            text: dbView.media.dbLoading ? qsTr("Loading more…") : qsTr("Load more")
                            color: dbView.media.settings.textColor
                            font: dbView.media.settings.popupMicroFont
                        }

                        MouseArea {
                            id: dbMoreH
                            anchors.fill: parent
                            hoverEnabled: true
                            enabled: !dbView.media.dbLoading && dbView.media.dbHasMore
                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: {
                                if (dbView.media.dbSubTab === "popular")
                                    dbView.media.dbFetchPopular(dbView.media.dbPage + 1, true)
                                else
                                    dbView.media.dbFetchPosts(dbView.media.dbPage + 1, true)
                            }
                        }
                    }
                }

                delegate: Item {
                    id: dCell
                    required property string itemKey
                    readonly property var postObj: dbView.visiblePostById[itemKey] || dbView.emptyPostStub
                    readonly property bool isFav: {
                        void dbView.media.dbStateRev
                        return !!dbView.media.dbFavPostMap[String(postObj.id)]
                    }

                    width: dbGrid.cellWidth
                    height: dbGrid.cellHeight

                    Rectangle {
                        id: dCardBox
                        readonly property bool hovered: dCardHover.hovered

                        anchors.fill: parent
                        anchors.margins: 4
                        radius: 9
                        color: Qt.alpha("#0A0D14", 0.62)
                        clip: true

                        HoverHandler { id: dCardHover }

                        RoundedMediaImage {
                            anchors.fill: parent
                            anchors.margins: 2
                            source: dbView.media.mediaUrl(dCell.postObj.thumbUrl || dCell.postObj.sampleUrl || "")
                            fitMode: "fit"
                            radius: 7
                            maxDecodeSize: 480
                        }

                        MouseArea {
                            id: dCellH
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: dbView.openPostLightbox(dCell.postObj)
                        }

                        // Top-left rating + GIF/Video pill
                        Rectangle {
                            id: dRatPill
                            readonly property string r: String(dCell.postObj.rating || "g")
                            anchors.left: parent.left; anchors.top: parent.top; anchors.margins: 5
                            height: 17; width: dRatLbl.implicitWidth + 8; radius: 4
                            color: Qt.alpha("#090B12", 0.78)
                            Text {
                                id: dRatLbl; anchors.centerIn: parent
                                text: dCell.postObj.mediaKind === "video" ? `${dRatPill.r.toUpperCase()} · VID`
                                    : dCell.postObj.mediaKind === "gif" ? `${dRatPill.r.toUpperCase()} · GIF`
                                    : dRatPill.r.toUpperCase()
                                color: dRatPill.r === "e" ? "#FCA5A5" : dRatPill.r === "q" ? "#FDE68A" : dRatPill.r === "s" ? "#7DD3FC" : "#86EFAC"
                                font: dbView.media.settings.popupMicroFont
                            }
                        }

                        // Top-right quick Favorite ♥ button
                        Rectangle {
                            opacity: (dCardBox.hovered || dCell.isFav) ? 1.0 : 0.0
                            visible: opacity > 0
                            Behavior on opacity { NumberAnimation { duration: 110 } }
                            anchors.right: parent.right; anchors.top: parent.top; anchors.margins: 5
                            width: 22; height: 22; radius: 11
                            color: Qt.alpha("#090B12", 0.80)
                            border.width: 1; border.color: dCell.isFav ? "#FB7185" : Qt.alpha("#FFFFFF", 0.22)
                            Text {
                                anchors.centerIn: parent
                                text: dCell.isFav ? "♥" : "♡"
                                color: dCell.isFav ? "#FB7185" : "#FFFFFF"
                                font: dbView.media.settings.popupMicroFont
                            }
                            MouseArea {
                                anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                onClicked: dbView.media.dbToggleFav(dCell.postObj.id)
                            }
                        }

                        // Hover footer overlay with Artist & Favs
                        Rectangle {
                            opacity: dCardBox.hovered ? 1.0 : 0.0
                            visible: opacity > 0
                            Behavior on opacity { NumberAnimation { duration: 110 } }
                            anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                            anchors.leftMargin: 1; anchors.rightMargin: 1; anchors.bottomMargin: 1
                            height: 34
                            bottomLeftRadius: 8
                            bottomRightRadius: 8
                            gradient: Gradient {
                                GradientStop { position: 0.0; color: "transparent" }
                                GradientStop { position: 1.0; color: Qt.alpha("#07090F", 0.92) }
                            }
                            RowLayout {
                                anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                                anchors.margins: 5; spacing: 4
                                Text {
                                    Layout.fillWidth: true; Layout.minimumWidth: 0; elide: Text.ElideRight
                                    text: dbView.media.toJsArray(dCell.postObj.artists).join(", ").replace(/_/g, " ") || `#${dCell.postObj.id}`
                                    color: "#FFFFFF"; font: dbView.media.settings.popupMicroFont
                                }
                                Text {
                                    text: `♥${dCell.postObj.favCount || 0}`
                                    color: "#FDA4AF"; font: dbView.media.settings.popupMicroFont
                                }
                            }
                        }

                        // Top-layer crisp border overlay so artwork never overlaps the card edge
                        Rectangle {
                            anchors.fill: parent
                            z: 10
                            radius: 9
                            color: "transparent"
                            border.width: 1
                            border.color: dCardBox.hovered ? dbView.media.settings.accentColor : dbView.media.settings.cardBorderColor
                        }
                    }
                }
            }
        }
    }
}
