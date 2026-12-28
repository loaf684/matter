pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// Complete Pawchive (pawchive.pw) view:
// Posts, Popular (period + date), Creators (search + service + sort + fav + hide),
// Tags directory, Account-Synced Favorites (Creators & Posts), Hidden Creators,
// Hash Lookup + Random Post/Creator, and full Creator Profile (Posts/Tags/Announcements/Links/Fancards)
// with a clean "× Close" button returning to the previous page without resetting!
Item {
    id: pwView

    required property var media
    signal openPostLightbox(var post)
    signal openSettingsRequested(string section)
    signal pickHashFileRequested

    property bool showHashBar: false

    Connections {
        target: pwView.media
        function onPwFeedResetRevChanged() {
            pwGrid.contentY = 0
        }
    }

    readonly property bool hashResultsActive: showHashBar && media.pwHashSearched !== ""

    // Active post list for current view (Profile Posts vs Favorites Posts vs Hash vs Posts/Popular)
    readonly property var activePostList: {
        if (media.pwProfile !== null)
            return media.pwProfilePosts || []
        if (media.pwSubTab === "favorites" && media.pwFavSubTab === "posts")
            return media.pwFavPosts || []
        if (showHashBar && media.pwHashSearched !== "")
            return media.pwHashResults || []
        return media.pwItems || []
    }
    readonly property var activePostByKey: {
        const map = {}
        const list = activePostList || []
        for (let i = 0; i < list.length; i++) {
            const it = list[i]
            if (it) {
                const k = String(it.key || (it.service + ":" + it.user + ":" + it.id))
                map[k] = it
            }
        }
        return map
    }
    readonly property var activeCreatorsList: media.pwSubTab === "favorites" ? (media.pwFavCreators || []) : (media.pwCreators || [])
    readonly property var activeCreatorByKey: {
        const map = {}
        const list = activeCreatorsList || []
        for (let i = 0; i < list.length; i++) {
            const it = list[i]
            if (it) {
                const k = String(it.key || (it.service + ":" + it.id))
                map[k] = it
            }
        }
        return map
    }
    readonly property var emptyPostStub: ({
        key: "", id: "", user: "", service: "", creatorName: "", creatorIconUrl: "",
        title: "", contentText: "", published: "", thumbUrl: "", fullUrl: "",
        attachmentCount: 0, videoCount: 0, audioCount: 0
    })
    readonly property var emptyCreatorStub: ({
        key: "", id: "", service: "", name: "", iconUrl: "", bannerUrl: "", favorited: 0
    })

    property bool syncingGrid: false

    ListModel { id: pwGridModel }
    ListModel { id: creatorGridModel }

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

    onActivePostListChanged: syncListModel(pwGridModel, activePostList, (it, idx) => String(it ? (it.key || (it.service + ":" + it.user + ":" + it.id)) : idx), false, pwGrid)
    onActiveCreatorsListChanged: syncListModel(creatorGridModel, activeCreatorsList, (it, idx) => String(it ? (it.key || (it.service + ":" + it.id)) : idx), false, creatorGrid)

    Component.onCompleted: {
        syncListModel(pwGridModel, activePostList, (it, idx) => String(it ? (it.key || (it.service + ":" + it.user + ":" + it.id)) : idx), true, pwGrid)
        syncListModel(creatorGridModel, activeCreatorsList, (it, idx) => String(it ? (it.key || (it.service + ":" + it.id)) : idx), true, creatorGrid)
    }

    function stepPopularDate(dir: int) {
        if (media.pwLoading || media.pwPopPeriod === "recent")
            return
        const target = dir < 0 ? media.pwPopPrevDate : media.pwPopNextDate
        if (!target || target === "")
            return
        media.pwPopDate = target
        media.pwPopResolvedDate = target
        media.pwFetchPopular(0, false)
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 10
        spacing: 8

        // ── CREATOR PROFILE HEADER BANNER (with clean × Close back to previous page!) ──
        Rectangle {
            visible: pwView.media.pwProfile !== null
            Layout.fillWidth: true
            Layout.preferredHeight: 68
            radius: 10
            color: pwView.media.settings.cardColor
            border.width: 1
            border.color: Qt.alpha(pwView.media.settings.accentColor, 0.45)
            clip: true

            // Subtle creator banner backdrop (rounded to match banner card)
            RoundedMediaImage {
                anchors.fill: parent
                anchors.margins: 1
                source: pwView.media.pwProfile ? (pwView.media.pwProfile.bannerUrl || "") : ""
                fitMode: "crop"
                maxDecodeSize: 480
                radius: 9
                opacity: 0.22
            }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                spacing: 10

                // Avatar (true circular rounded crop)
                Rectangle {
                    Layout.preferredWidth: 46; Layout.preferredHeight: 46; radius: 23
                    color: Qt.alpha("#000000", 0.4)
                    RoundedMediaImage {
                        anchors.fill: parent
                        anchors.margins: 1.5
                        source: pwView.media.pwProfile ? (pwView.media.pwProfile.iconUrl || "") : ""
                        fitMode: "crop"
                        maxDecodeSize: 128
                        radius: 21.5
                    }
                    Rectangle {
                        anchors.fill: parent; radius: 23; color: "transparent"
                        border.width: 1.5; border.color: Qt.alpha("#FFFFFF", 0.35)
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 2
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: 6
                        Text {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            elide: Text.ElideRight
                            text: pwView.media.pwProfile ? (pwView.media.pwProfile.name || pwView.media.pwProfile.id) : ""
                            color: pwView.media.settings.textColor
                            font: pwView.media.settings.popupTitleFont
                        }
                        Rectangle {
                            Layout.alignment: Qt.AlignVCenter
                            Layout.preferredHeight: 18
                            Layout.preferredWidth: svcBadgeTxt.implicitWidth + 10
                            radius: 5
                            color: Qt.alpha(pwView.media.serviceColor(pwView.media.pwProfile ? pwView.media.pwProfile.service : ""), 0.25)
                            Text {
                                id: svcBadgeTxt; anchors.centerIn: parent
                                text: pwView.media.formatServiceLabel(pwView.media.pwProfile ? pwView.media.pwProfile.service : "")
                                color: "#FFFFFF"; font: pwView.media.settings.popupMicroFont
                            }
                        }
                    }
                    Text {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        elide: Text.ElideRight
                        text: pwView.media.pwProfile
                            ? qsTr("ID %1 · Updated %2").arg(pwView.media.pwProfile.id).arg(pwView.media.formatDateShort(pwView.media.pwProfile.updated))
                            : ""
                        color: pwView.media.settings.secondaryTextColor
                        font: pwView.media.settings.popupMicroFont
                    }
                }

                // Account-Synced Favorite Creator button
                Rectangle {
                    id: profFavBtn
                    readonly property bool isFav: pwView.media.pwProfile !== null
                        && pwView.media.pwIsCreatorFav(pwView.media.pwProfile.service, pwView.media.pwProfile.id)
                    Layout.preferredHeight: 28; Layout.preferredWidth: profFavTxt.implicitWidth + 18; radius: 7
                    color: profFavBtn.isFav ? Qt.alpha(pwView.media.settings.favoriteColor, 0.26) : pwView.media.settings.cardColor
                    border.width: 1; border.color: profFavBtn.isFav ? pwView.media.settings.favoriteColor : pwView.media.settings.cardBorderColor
                    Text {
                        id: profFavTxt; anchors.centerIn: parent
                        text: profFavBtn.isFav ? qsTr("★ Favorited") : qsTr("☆ Favorite")
                        color: profFavBtn.isFav ? pwView.media.settings.favoriteColor : pwView.media.settings.textColor
                        font: pwView.media.settings.popupMicroFont
                    }
                    MouseArea {
                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (pwView.media.pwProfile)
                                pwView.media.pwToggleFavCreator(pwView.media.pwProfile.service, pwView.media.pwProfile.id, pwView.media.pwProfile.name)
                        }
                    }
                }

                // Hide Creator button
                Rectangle {
                    Layout.preferredHeight: 28; Layout.preferredWidth: profHideTxt.implicitWidth + 16; radius: 7
                    color: pwView.media.settings.cardColor
                    border.width: 1; border.color: pwView.media.settings.cardBorderColor
                    Text {
                        id: profHideTxt; anchors.centerIn: parent
                        text: qsTr("Hide")
                        color: pwView.media.settings.criticalColor
                        font: pwView.media.settings.popupMicroFont
                    }
                    MouseArea {
                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (pwView.media.pwProfile) {
                                const p = pwView.media.pwProfile
                                pwView.media.pwHideCreator(p.service, p.id, p.name, p.iconUrl)
                                pwView.media.pwCloseCreator()
                            }
                        }
                    }
                }

                // Open on pawchive.pw
                Rectangle {
                    Layout.preferredHeight: 28; Layout.preferredWidth: 28; radius: 7
                    color: pwView.media.settings.cardColor
                    border.width: 1; border.color: pwView.media.settings.cardBorderColor
                    Text {
                        anchors.centerIn: parent
                        text: pwView.media.theme.icons.globe
                        color: pwView.media.settings.secondaryTextColor
                        font.family: pwView.media.theme.iconFontFamily
                        font.pixelSize: 13 + pwView.media.theme.iconSizeAdjust
                    }
                    MouseArea {
                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                        onClicked: if (pwView.media.pwProfile) pwView.media.openExternal(pwView.media.pwProfile.profileUrl)
                    }
                }

                // Close Creator Profile -> returns cleanly to previous view without reset!
                Rectangle {
                    Layout.preferredHeight: 28; Layout.preferredWidth: profClsTxt.implicitWidth + 16; radius: 7
                    color: profClsH.containsMouse ? pwView.media.settings.hoverColor : pwView.media.settings.cardColor
                    border.width: 1; border.color: pwView.media.settings.cardBorderColor
                    Text {
                        id: profClsTxt; anchors.centerIn: parent
                        text: qsTr("× Close")
                        color: pwView.media.settings.textColor
                        font: pwView.media.settings.popupMicroFont
                    }
                    MouseArea {
                        id: profClsH; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: pwView.media.pwCloseCreator()
                    }
                }
            }
        }

        // ── CREATOR PROFILE SUB-TABS & TAGS STRIP ──
        ColumnLayout {
            visible: pwView.media.pwProfile !== null
            Layout.fillWidth: true
            spacing: 6

            RowLayout {
                Layout.fillWidth: true
                spacing: 5

                Repeater {
                    model: {
                        const arr = [
                            { id: "posts", label: qsTr("Posts") },
                            { id: "announcements", label: qsTr("Announcements (%1)").arg((pwView.media.pwProfileAnnouncements || []).length) },
                            { id: "links", label: qsTr("Links (%1)").arg((pwView.media.pwProfileLinks || []).length) }
                        ]
                        if (pwView.media.pwProfile && pwView.media.pwProfile.service === "fanbox")
                            arr.push({ id: "fancards", label: qsTr("Fancards (%1)").arg((pwView.media.pwProfileFancards || []).length) })
                        return arr
                    }
                    delegate: Rectangle {
                        id: pSub
                        required property var modelData
                        readonly property bool on: pwView.media.pwProfileSubTab === modelData.id
                        Layout.preferredHeight: 24; Layout.preferredWidth: pSubTxt.implicitWidth + 16; radius: 6
                        color: on ? Qt.alpha(pwView.media.settings.accentColor, 0.25) : pwView.media.settings.cardColor
                        border.width: 1; border.color: on ? pwView.media.settings.accentColor : pwView.media.settings.cardBorderColor
                        Text { id: pSubTxt; anchors.centerIn: parent; text: pSub.modelData.label; color: pSub.on ? pwView.media.settings.textColor : pwView.media.settings.secondaryTextColor; font: pwView.media.settings.popupMicroFont }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: pwView.media.pwProfileSubTab = pSub.modelData.id }
                    }
                }

                Item { Layout.fillWidth: true }
            }

            // Creator tags horizontal strip
            Flickable {
                visible: pwView.media.pwProfileSubTab === "posts" && (pwView.media.pwProfileTags || []).length > 0
                Layout.fillWidth: true
                Layout.preferredHeight: 24
                contentWidth: cTagRow.implicitWidth
                contentHeight: height
                clip: true
                boundsBehavior: Flickable.StopAtBounds

                Row {
                    id: cTagRow
                    height: parent.height
                    spacing: 4

                    Repeater {
                        model: pwView.media.pwProfileTags
                        delegate: Rectangle {
                            id: ctChip
                            required property var modelData
                            readonly property bool on: pwView.media.pwProfileTag === modelData.tag
                            anchors.verticalCenter: parent.verticalCenter
                            height: 21; width: ctTxt.implicitWidth + 12; radius: 10
                            color: on ? Qt.alpha(pwView.media.settings.accentColor, 0.28) : pwView.media.settings.cardColor
                            border.width: 1; border.color: on ? pwView.media.settings.accentColor : pwView.media.settings.cardBorderColor
                            Text {
                                id: ctTxt; anchors.centerIn: parent
                                text: `${ctChip.modelData.tag} · ${ctChip.modelData.count}`
                                color: ctChip.on ? pwView.media.settings.textColor : pwView.media.settings.secondaryTextColor
                                font: pwView.media.settings.popupMicroFont
                            }
                            MouseArea {
                                anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    pwView.media.pwProfileTag = ctChip.on ? "" : ctChip.modelData.tag
                                    pwView.media.pwFetchCreatorPosts(0, false)
                                }
                            }
                        }
                    }
                }
            }
        }

        // ── TOP-LEVEL PAWCHIVE SUB-TABS & FILTERS (hidden while viewing a Creator Profile) ──
        ColumnLayout {
            visible: pwView.media.pwProfile === null
            Layout.fillWidth: true
            spacing: 6

            RowLayout {
                Layout.fillWidth: true
                spacing: 5

                Repeater {
                    model: [
                        { id: "posts", label: qsTr("Posts") },
                        { id: "popular", label: qsTr("Popular") },
                        { id: "creators", label: qsTr("Creators") },
                        { id: "tags", label: qsTr("Tags") },
                        { id: "favorites", label: qsTr("★ Favorites") },
                        { id: "hidden", label: (pwView.media.pwHiddenCreators || []).length > 0 ? qsTr("Hidden (%1)").arg((pwView.media.pwHiddenCreators || []).length) : qsTr("Hidden") }
                    ]
                    delegate: Rectangle {
                        id: pwTab
                        required property var modelData
                        readonly property bool on: pwView.media.pwSubTab === modelData.id
                        Layout.preferredHeight: 26; Layout.preferredWidth: pwTabTxt.implicitWidth + 16; radius: 7
                        color: on ? Qt.alpha(pwView.media.settings.accentColor, 0.25)
                            : pwTabH.containsMouse ? pwView.media.settings.hoverColor : pwView.media.settings.cardColor
                        border.width: 1
                        border.color: on ? Qt.alpha(pwView.media.settings.accentColor, 0.55) : pwView.media.settings.cardBorderColor
                        Text {
                            id: pwTabTxt; anchors.centerIn: parent
                            text: pwTab.modelData.label
                            color: pwTab.on ? pwView.media.settings.textColor : pwView.media.settings.secondaryTextColor
                            font.family: pwView.media.settings.popupMicroFont.family
                            font.pixelSize: 11; font.weight: pwTab.on ? 700 : 600
                            font.variableAxes: pwView.media.settings.popupMicroFont.variableAxes
                        }
                        MouseArea {
                            id: pwTabH; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                pwView.showHashBar = false
                                pwView.media.pwHashSearched = ""
                                pwView.media.pwError = ""
                                pwView.media.pwSubTab = pwTab.modelData.id
                                if (pwTab.modelData.id === "posts") {
                                    if (pwView.media.pwLoadedFeedTab !== "posts" || pwView.media.pwItems.length === 0)
                                        pwView.media.pwFetchPosts(0, false)
                                } else if (pwTab.modelData.id === "popular") {
                                    if (pwView.media.pwLoadedFeedTab !== "popular" || pwView.media.pwItems.length === 0)
                                        pwView.media.pwFetchPopular(0, false)
                                } else if (pwTab.modelData.id === "creators" && pwView.media.pwCreators.length === 0) {
                                    pwView.media.pwFetchCreators(1, false, false)
                                } else if (pwTab.modelData.id === "tags" && pwView.media.pwTags.length === 0) {
                                    pwView.media.pwFetchTags("")
                                } else if (pwTab.modelData.id === "favorites" && pwView.media.pwLoggedIn) {
                                    pwView.media.pwSyncStatus()
                                }
                            }
                        }
                    }
                }

                Item { Layout.fillWidth: true }

                // Random Post / Random Creator / Hash Lookup tools
                Rectangle {
                    Layout.preferredHeight: 24; Layout.preferredWidth: rndPRow.implicitWidth + 12; radius: 6
                    color: rndPH.containsMouse ? pwView.media.settings.hoverColor : pwView.media.settings.cardColor
                    border.width: 1; border.color: pwView.media.settings.cardBorderColor
                    Row {
                        id: rndPRow; anchors.centerIn: parent; spacing: 4
                        Text { anchors.verticalCenter: parent.verticalCenter; text: pwView.media.theme.icons.shuffle; color: pwView.media.settings.accentColor; font.family: pwView.media.theme.iconFontFamily; font.pixelSize: 11 + pwView.media.theme.iconSizeAdjust }
                        Text { anchors.verticalCenter: parent.verticalCenter; text: qsTr("Post"); color: pwView.media.settings.secondaryTextColor; font: pwView.media.settings.popupMicroFont }
                    }
                    MouseArea { id: rndPH; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: pwView.media.pwRandom("post") }
                }

                Rectangle {
                    Layout.preferredHeight: 24; Layout.preferredWidth: rndCRow.implicitWidth + 12; radius: 6
                    color: rndCH.containsMouse ? pwView.media.settings.hoverColor : pwView.media.settings.cardColor
                    border.width: 1; border.color: pwView.media.settings.cardBorderColor
                    Row {
                        id: rndCRow; anchors.centerIn: parent; spacing: 4
                        Text { anchors.verticalCenter: parent.verticalCenter; text: pwView.media.theme.icons.shuffle; color: pwView.media.settings.accentColor; font.family: pwView.media.theme.iconFontFamily; font.pixelSize: 11 + pwView.media.theme.iconSizeAdjust }
                        Text { anchors.verticalCenter: parent.verticalCenter; text: qsTr("Creator"); color: pwView.media.settings.secondaryTextColor; font: pwView.media.settings.popupMicroFont }
                    }
                    MouseArea { id: rndCH; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: pwView.media.pwRandom("creator") }
                }

                Rectangle {
                    Layout.preferredHeight: 24; Layout.preferredWidth: hashBtnTxt.implicitWidth + 12; radius: 6
                    color: pwView.showHashBar ? Qt.alpha(pwView.media.settings.accentColor, 0.25) : pwView.media.settings.cardColor
                    border.width: 1; border.color: pwView.showHashBar ? pwView.media.settings.accentColor : pwView.media.settings.cardBorderColor
                    Text { id: hashBtnTxt; anchors.centerIn: parent; text: qsTr("# Hash"); color: pwView.media.settings.secondaryTextColor; font: pwView.media.settings.popupMicroFont }
                    MouseArea {
                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            pwView.showHashBar = !pwView.showHashBar
                            if (!pwView.showHashBar) {
                                pwView.media.pwHashSearched = ""
                                pwView.media.pwHashResults = []
                            }
                        }
                    }
                }
            }

            // Hash Lookup inline bar
            RowLayout {
                visible: pwView.showHashBar
                Layout.fillWidth: true
                spacing: 6
                Rectangle {
                    Layout.fillWidth: true; Layout.minimumWidth: 0; Layout.preferredHeight: 26; radius: 6
                    color: pwView.media.dark ? Qt.alpha("#000000", 0.30) : Qt.alpha("#000000", 0.05)
                    border.width: 1; border.color: hashIn.activeFocus ? pwView.media.settings.accentColor : pwView.media.settings.cardBorderColor
                    TextInput {
                        id: hashIn
                        anchors.fill: parent; anchors.leftMargin: 8; anchors.rightMargin: 8
                        verticalAlignment: Text.AlignVCenter
                        color: pwView.media.settings.textColor; font: pwView.media.settings.popupMicroFont
                        clip: true; selectByMouse: true
                        Keys.onReturnPressed: pwView.media.pwHashLookup(text, "")
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: parent.text === ""
                            text: qsTr("Paste 64-char SHA-256 file hash and press Enter…")
                            color: pwView.media.settings.tertiaryTextColor
                            font: pwView.media.settings.popupMicroFont
                        }
                    }
                }
                Rectangle {
                    Layout.preferredHeight: 26; Layout.preferredWidth: pickFTxt.implicitWidth + 14; radius: 6
                    color: pickFH.containsMouse ? pwView.media.settings.hoverColor : pwView.media.settings.cardColor
                    border.width: 1; border.color: pwView.media.settings.cardBorderColor
                    Text { id: pickFTxt; anchors.centerIn: parent; text: qsTr("Pick File…"); color: pwView.media.settings.textColor; font: pwView.media.settings.popupMicroFont }
                    MouseArea { id: pickFH; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: pwView.pickHashFileRequested() }
                }
                Rectangle {
                    Layout.preferredHeight: 26; Layout.preferredWidth: goHashTxt.implicitWidth + 16; radius: 6
                    color: pwView.media.settings.accentColor
                    Text { id: goHashTxt; anchors.centerIn: parent; text: qsTr("Lookup"); color: pwView.media.settings.textOnAccentColor; font: pwView.media.settings.popupMicroFont }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: pwView.media.pwHashLookup(hashIn.text, "") }
                }
                Rectangle {
                    visible: pwView.media.pwHashSearched !== ""
                    Layout.preferredHeight: 26; Layout.preferredWidth: clrHashTxt.implicitWidth + 12; radius: 6
                    color: pwView.media.settings.cardColor; border.width: 1; border.color: pwView.media.settings.cardBorderColor
                    Text { id: clrHashTxt; anchors.centerIn: parent; text: qsTr("Clear"); color: pwView.media.settings.secondaryTextColor; font: pwView.media.settings.popupMicroFont }
                    MouseArea {
                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            hashIn.text = ""
                            pwView.media.pwHashSearched = ""
                            pwView.media.pwHashResults = []
                        }
                    }
                }
            }

            // Contextual filter row: Service filter (Posts/Creators) | Popular period+date | Creator Sort | Favorites sub-switcher
            Flow {
                Layout.fillWidth: true
                spacing: 5
                visible: !pwView.hashResultsActive && (pwView.media.pwSubTab === "posts"
                    || pwView.media.pwSubTab === "popular"
                    || pwView.media.pwSubTab === "creators"
                    || pwView.media.pwSubTab === "favorites")

                // Active Tag chip (when browsing a tag on Posts)
                Rectangle {
                    visible: pwView.media.pwSubTab === "posts" && pwView.media.pwActiveTag !== ""
                    height: 22; width: actPwTagRow.implicitWidth + 12; radius: 11
                    color: Qt.alpha(pwView.media.settings.accentColor, 0.28)
                    border.width: 1; border.color: pwView.media.settings.accentColor
                    Row {
                        id: actPwTagRow; anchors.centerIn: parent; spacing: 4
                        Text { text: "#" + pwView.media.pwActiveTag; color: pwView.media.settings.textColor; font: pwView.media.settings.popupMicroFont }
                        Text { text: "×"; color: pwView.media.settings.textColor; font: pwView.media.settings.popupMicroFont }
                    }
                    MouseArea {
                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            pwView.media.pwActiveTag = ""
                            pwView.media.pwFetchPosts(0, false)
                        }
                    }
                }

                // Service Filter (Posts & Creators)
                Repeater {
                    model: (pwView.media.pwSubTab === "posts" || pwView.media.pwSubTab === "creators")
                        ? [
                            { id: "", label: qsTr("All Services") },
                            { id: "patreon", label: "Patreon" },
                            { id: "fanbox", label: "Fanbox" },
                            { id: "subscribestar", label: "SubscribeStar" }
                        ] : []
                    delegate: Rectangle {
                        id: svcOpt
                        required property var modelData
                        readonly property bool on: pwView.media.pwServiceFilter === modelData.id
                        height: 22; width: svcOptTxt.implicitWidth + 12; radius: 6
                        color: on ? Qt.alpha(pwView.media.settings.accentColor, 0.24) : pwView.media.settings.cardColor
                        border.width: 1; border.color: on ? pwView.media.settings.accentColor : pwView.media.settings.cardBorderColor
                        Text { id: svcOptTxt; anchors.centerIn: parent; text: svcOpt.modelData.label; color: svcOpt.on ? pwView.media.settings.textColor : pwView.media.settings.secondaryTextColor; font: pwView.media.settings.popupMicroFont }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                pwView.media.pwServiceFilter = svcOpt.modelData.id
                                if (pwView.media.pwSubTab === "creators") pwView.media.pwFetchCreators(1, false, false)
                                else pwView.media.pwFetchPosts(0, false)
                            }
                        }
                    }
                }

                // Creator Sort options
                Repeater {
                    model: pwView.media.pwSubTab === "creators"
                        ? [
                            { id: "favorited", label: qsTr("Popular") },
                            { id: "updated", label: qsTr("Updated") },
                            { id: "indexed", label: qsTr("Indexed") },
                            { id: "name", label: qsTr("A–Z") }
                        ] : []
                    delegate: Rectangle {
                        id: cSort
                        required property var modelData
                        readonly property bool on: pwView.media.pwCreatorSort === modelData.id
                        height: 22; width: cSortTxt.implicitWidth + 12; radius: 6
                        color: on ? Qt.alpha(pwView.media.settings.accentColor, 0.24) : "transparent"
                        border.width: 1; border.color: on ? pwView.media.settings.accentColor : pwView.media.settings.cardBorderColor
                        Text { id: cSortTxt; anchors.centerIn: parent; text: cSort.modelData.label; color: cSort.on ? pwView.media.settings.textColor : pwView.media.settings.secondaryTextColor; font: pwView.media.settings.popupMicroFont }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                pwView.media.pwCreatorSort = cSort.modelData.id
                                pwView.media.pwFetchCreators(1, false, false)
                            }
                        }
                    }
                }

                // Creator Sort Order (Desc / Asc)
                Rectangle {
                    visible: pwView.media.pwSubTab === "creators"
                    height: 22; width: 24; radius: 6
                    color: ordH.containsMouse ? pwView.media.settings.hoverColor : pwView.media.settings.cardColor
                    border.width: 1; border.color: pwView.media.settings.cardBorderColor
                    Text {
                        anchors.centerIn: parent
                        text: pwView.media.pwCreatorOrder === "asc" ? "↑" : "↓"
                        color: pwView.media.settings.textColor
                        font: pwView.media.settings.popupMicroFont
                    }
                    MouseArea {
                        id: ordH; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            pwView.media.pwCreatorOrder = pwView.media.pwCreatorOrder === "asc" ? "desc" : "asc"
                            pwView.media.pwFetchCreators(1, false, false)
                        }
                    }
                }

                // Popular Period & Date Stepper
                Repeater {
                    model: pwView.media.pwSubTab === "popular"
                        ? [
                            { id: "recent", label: qsTr("Recent") },
                            { id: "day", label: qsTr("Day") },
                            { id: "week", label: qsTr("Week") },
                            { id: "month", label: qsTr("Month") }
                        ] : []
                    delegate: Rectangle {
                        id: popP
                        required property var modelData
                        readonly property bool on: pwView.media.pwPopPeriod === modelData.id
                        height: 22; width: popPTxt.implicitWidth + 12; radius: 6
                        color: on ? Qt.alpha(pwView.media.settings.accentColor, 0.24) : pwView.media.settings.cardColor
                        border.width: 1; border.color: on ? pwView.media.settings.accentColor : pwView.media.settings.cardBorderColor
                        Text { id: popPTxt; anchors.centerIn: parent; text: popP.modelData.label; color: popP.on ? pwView.media.settings.textColor : pwView.media.settings.secondaryTextColor; font: pwView.media.settings.popupMicroFont }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                pwView.media.pwPopPeriod = popP.modelData.id
                                pwView.media.pwPopDate = ""
                                pwView.media.pwPopResolvedDate = ""
                                pwView.media.pwPopPrevDate = ""
                                pwView.media.pwPopNextDate = ""
                                pwView.media.pwPopLabel = ""
                                pwView.media.pwFetchPopular(0, false)
                            }
                        }
                    }
                }

                Row {
                    visible: pwView.media.pwSubTab === "popular" && pwView.media.pwPopPeriod !== "recent"
                    height: 22
                    spacing: 4
                    readonly property bool canPrev: !pwView.media.pwLoading && pwView.media.pwPopPrevDate !== ""
                    readonly property bool canNext: !pwView.media.pwLoading && pwView.media.pwPopNextDate !== ""

                    Rectangle {
                        height: 22; width: 22; radius: 5
                        color: parent.canPrev && pwPrevH.containsMouse ? pwView.media.settings.hoverColor : pwView.media.settings.cardColor
                        border.width: 1; border.color: pwView.media.settings.cardBorderColor
                        opacity: parent.canPrev ? 1.0 : 0.32
                        Text { anchors.centerIn: parent; text: "◀"; color: pwView.media.settings.textColor; font: pwView.media.settings.popupMicroFont }
                        MouseArea {
                            id: pwPrevH; anchors.fill: parent; hoverEnabled: true
                            enabled: parent.parent.canPrev
                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: pwView.stepPopularDate(-1)
                        }
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: pwView.media.pwPopLabel || pwView.media.pwPopDate || qsTr("Latest")
                        color: pwView.media.settings.secondaryTextColor
                        font: pwView.media.settings.popupMicroFont
                    }
                    Rectangle {
                        height: 22; width: 22; radius: 5
                        color: parent.canNext && pwNextH.containsMouse ? pwView.media.settings.hoverColor : pwView.media.settings.cardColor
                        border.width: 1; border.color: pwView.media.settings.cardBorderColor
                        opacity: parent.canNext ? 1.0 : 0.32
                        Text { anchors.centerIn: parent; text: "▶"; color: pwView.media.settings.textColor; font: pwView.media.settings.popupMicroFont }
                        MouseArea {
                            id: pwNextH; anchors.fill: parent; hoverEnabled: true
                            enabled: parent.parent.canNext
                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: pwView.stepPopularDate(1)
                        }
                    }
                }

                // Favorites sub-switcher (Favorite Creators vs Favorite Posts)
                Repeater {
                    model: pwView.media.pwSubTab === "favorites"
                        ? [
                            { id: "creators", label: qsTr("Favorite Creators (%1)").arg((pwView.media.pwFavCreators || []).length) },
                            { id: "posts", label: qsTr("Favorite Posts (%1)").arg((pwView.media.pwFavPosts || []).length) }
                        ] : []
                    delegate: Rectangle {
                        id: fSub
                        required property var modelData
                        readonly property bool on: pwView.media.pwFavSubTab === modelData.id
                        height: 22; width: fSubTxt.implicitWidth + 14; radius: 6
                        color: on ? Qt.alpha(pwView.media.settings.favoriteColor, 0.24) : pwView.media.settings.cardColor
                        border.width: 1; border.color: on ? pwView.media.settings.favoriteColor : pwView.media.settings.cardBorderColor
                        Text { id: fSubTxt; anchors.centerIn: parent; text: fSub.modelData.label; color: fSub.on ? pwView.media.settings.textColor : pwView.media.settings.secondaryTextColor; font: pwView.media.settings.popupMicroFont }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: pwView.media.pwFavSubTab = fSub.modelData.id }
                    }
                }

                Text {
                    height: 22
                    verticalAlignment: Text.AlignVCenter
                    leftPadding: 4
                    text: {
                        if (pwView.media.pwSubTab === "creators")
                            return pwView.media.pwCreatorsLoading
                                ? (creatorGrid.count > 0 ? qsTr("Loading…") : "")
                                : qsTr("%1 creators").arg(pwView.media.formatNumber(pwView.media.pwCreatorsTotal))
                        if (pwView.media.pwLoading && pwView.activePostList.length > 0) return qsTr("Loading…")
                        return ""
                    }
                    color: pwView.media.settings.tertiaryTextColor
                    font: pwView.media.settings.popupMicroFont
                }
            }
        }

        // ── MAIN CONTENT AREA ──
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            // Error banner
            Text {
                visible: pwView.media.pwError !== "" && pwView.activePostList.length === 0 && pwView.media.pwSubTab !== "creators"
                anchors.centerIn: parent
                width: Math.min(460, parent.width - 40)
                wrapMode: Text.WordWrap
                horizontalAlignment: Text.AlignHCenter
                text: pwView.media.pwError
                color: pwView.media.settings.secondaryTextColor
                font: pwView.media.settings.popupSmallFont
            }

            // A) CREATOR PROFILE NON-POST SUB-TABS (Announcements / Links / Fancards)
            Flickable {
                visible: pwView.media.pwProfile !== null && pwView.media.pwProfileSubTab !== "posts"
                anchors.fill: parent
                contentWidth: width
                contentHeight: profExtraCol.implicitHeight + 16
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: MatterScrollBar {
                    thumbColor: pwView.media.settings.textColor
                    accentColor: pwView.media.settings.accentColor
                }

                ColumnLayout {
                    id: profExtraCol
                    width: parent.width - 6
                    spacing: 8

                    // Empty state for profile extra sub-tabs
                    Text {
                        visible: (pwView.media.pwProfileSubTab === "announcements" && (pwView.media.pwProfileAnnouncements || []).length === 0)
                            || (pwView.media.pwProfileSubTab === "links" && (pwView.media.pwProfileLinks || []).length === 0)
                            || (pwView.media.pwProfileSubTab === "fancards" && (pwView.media.pwProfileFancards || []).length === 0)
                        Layout.fillWidth: true
                        Layout.topMargin: 28
                        horizontalAlignment: Text.AlignHCenter
                        text: pwView.media.pwProfileSubTab === "announcements" ? qsTr("No announcements for this creator")
                            : pwView.media.pwProfileSubTab === "links" ? qsTr("No linked accounts listed")
                            : qsTr("No fancards archived")
                        color: pwView.media.settings.tertiaryTextColor
                        font: pwView.media.settings.popupSmallFont
                    }

                    // Announcements
                    Repeater {
                        model: pwView.media.pwProfileSubTab === "announcements" ? pwView.media.pwProfileAnnouncements : []
                        delegate: Rectangle {
                            id: annCard
                            required property var modelData
                            Layout.fillWidth: true
                            implicitHeight: annC.implicitHeight + 16
                            radius: 8; color: pwView.media.settings.cardColor; border.width: 1; border.color: pwView.media.settings.cardBorderColor
                            ColumnLayout {
                                id: annC; anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top; anchors.margins: 8; spacing: 4
                                Text { text: pwView.media.formatDateShort(annCard.modelData.added); color: pwView.media.settings.tertiaryTextColor; font: pwView.media.settings.popupMicroFont }
                                Text { Layout.fillWidth: true; wrapMode: Text.WordWrap; text: annCard.modelData.content || ""; color: pwView.media.settings.textColor; font: pwView.media.settings.popupSmallFont }
                            }
                        }
                    }

                    // Linked Creator Accounts
                    Flow {
                        visible: pwView.media.pwProfileSubTab === "links"
                        Layout.fillWidth: true; spacing: 8
                        Repeater {
                            model: pwView.media.pwProfileLinks
                            delegate: Rectangle {
                                id: lnkCard
                                required property var modelData
                                width: 220; height: 50; radius: 8
                                color: lnkH.containsMouse ? pwView.media.settings.hoverColor : pwView.media.settings.cardColor
                                border.width: 1; border.color: pwView.media.settings.cardBorderColor
                                RowLayout {
                                    anchors.fill: parent; anchors.margins: 7; spacing: 8
                                    Rectangle {
                                        Layout.preferredWidth: 34; Layout.preferredHeight: 34; radius: 17; color: Qt.alpha("#FFFFFF", 0.08)
                                        RoundedMediaImage { anchors.fill: parent; source: lnkCard.modelData.iconUrl || ""; fitMode: "crop"; maxDecodeSize: 96; radius: 17 }
                                    }
                                    ColumnLayout {
                                        Layout.fillWidth: true; Layout.minimumWidth: 0; spacing: 1
                                        Text { Layout.fillWidth: true; elide: Text.ElideRight; text: lnkCard.modelData.name; color: pwView.media.settings.textColor; font: pwView.media.settings.popupSmallFont }
                                        Text { text: pwView.media.formatServiceLabel(lnkCard.modelData.service); color: pwView.media.settings.tertiaryTextColor; font: pwView.media.settings.popupMicroFont }
                                    }
                                }
                                MouseArea {
                                    id: lnkH; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: pwView.media.pwOpenCreator(lnkCard.modelData.service, lnkCard.modelData.id, lnkCard.modelData.name)
                                }
                            }
                        }
                    }

                    // Fanbox Fancards
                    Flow {
                        visible: pwView.media.pwProfileSubTab === "fancards"
                        Layout.fillWidth: true; spacing: 8
                        Repeater {
                            model: pwView.media.pwProfileFancards
                            delegate: Rectangle {
                                id: fcCard
                                required property var modelData
                                width: 170; height: 112; radius: 8; clip: true
                                color: pwView.media.settings.cardColor; border.width: 1; border.color: pwView.media.settings.cardBorderColor
                                RoundedMediaImage { anchors.fill: parent; anchors.margins: 1; source: fcCard.modelData.thumbUrl || ""; fitMode: "crop"; maxDecodeSize: 360; radius: 7 }
                                MouseArea {
                                    anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                    onClicked: pwView.media.openExternal(fcCard.modelData.fullUrl)
                                }
                            }
                        }
                    }
                }
            }

            // B) CREATORS DIRECTORY OR FAVORITE CREATORS GRID
            Item {
                visible: pwView.media.pwProfile === null && !pwView.hashResultsActive && (
                    pwView.media.pwSubTab === "creators"
                    || (pwView.media.pwSubTab === "favorites" && (!pwView.media.pwLoggedIn || pwView.media.pwFavSubTab === "creators"))
                )
                anchors.fill: parent

                // Prompt sign in when viewing Favorites while signed out
                Column {
                    anchors.centerIn: parent
                    visible: pwView.media.pwSubTab === "favorites" && !pwView.media.pwLoggedIn
                    width: Math.min(460, parent.width - 40)
                    spacing: 10
                    Text {
                        width: parent.width
                        wrapMode: Text.WordWrap
                        horizontalAlignment: Text.AlignHCenter
                        text: qsTr("Sign in with your pawchive.pw account to view & sync your Favorite Creators and Posts")
                        color: pwView.media.settings.secondaryTextColor
                        font: pwView.media.settings.popupSmallFont
                    }
                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        height: 30; width: goSignTxt.implicitWidth + 24; radius: 8
                        color: pwView.media.settings.accentColor
                        Text { id: goSignTxt; anchors.centerIn: parent; text: qsTr("Sign in in Settings"); color: pwView.media.settings.textOnAccentColor; font: pwView.media.settings.popupSmallFont }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: pwView.openSettingsRequested("accounts") }
                    }
                }

                GridView {
                    id: creatorGrid
                    visible: !(pwView.media.pwSubTab === "favorites" && !pwView.media.pwLoggedIn)
                    anchors.fill: parent
                    readonly property int cols: Math.max(2, Math.floor((width - 14) / 235))
                    cellWidth: Math.floor((width - 14) / cols)
                    cellHeight: 86
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    cacheBuffer: cellHeight * 4
                    model: creatorGridModel

                    Text {
                        anchors.centerIn: parent
                        visible: creatorGrid.count === 0
                        text: pwView.media.pwCreatorsLoading
                            ? qsTr("Loading Pawchive creators…")
                            : (pwView.media.pwSubTab === "favorites" ? qsTr("No favorite creators yet") : qsTr("No creators found"))
                        color: pwView.media.settings.tertiaryTextColor
                        font: pwView.media.settings.popupSmallFont
                    }

                    ScrollBar.vertical: MatterScrollBar {
                        thumbColor: pwView.media.settings.textColor
                        accentColor: pwView.media.settings.accentColor
                    }

                    onContentYChanged: {
                        if (pwView.visible && visible && pwView.media.pwSubTab === "creators" && pwView.media.pwCreatorsHasMore && !pwView.media.pwCreatorsLoading
                            && contentHeight > height && contentY + height >= contentHeight - 260) {
                            pwView.media.pwFetchCreators(pwView.media.pwCreatorsPage + 1, true, false)
                        }
                    }

                    delegate: Item {
                        id: crCell
                        required property string itemKey
                        readonly property var creatorObj: pwView.activeCreatorByKey[itemKey] || pwView.emptyCreatorStub
                        width: creatorGrid.cellWidth
                        height: creatorGrid.cellHeight

                        Rectangle {
                            anchors.fill: parent
                            anchors.margins: 4
                            radius: 9
                            color: crHover.containsMouse ? pwView.media.settings.hoverColor : pwView.media.settings.cardColor
                            border.width: 1
                            border.color: crHover.containsMouse ? Qt.alpha(pwView.media.settings.accentColor, 0.5) : pwView.media.settings.cardBorderColor
                            clip: true

                            // Subtle banner (rounded to match card)
                            RoundedMediaImage {
                                anchors.fill: parent
                                anchors.margins: 1
                                source: crCell.creatorObj.bannerUrl || ""
                                fitMode: "crop"
                                radius: 8
                                maxDecodeSize: 256
                                opacity: 0.16
                            }

                            MouseArea {
                                id: crHover
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: pwView.media.pwOpenCreator(crCell.creatorObj.service, crCell.creatorObj.id, crCell.creatorObj.name)
                            }

                            RowLayout {
                                anchors.fill: parent
                                anchors.margins: 8
                                spacing: 8

                                Rectangle {
                                    Layout.preferredWidth: 44; Layout.preferredHeight: 44; radius: 22
                                    color: Qt.alpha("#000000", 0.35)
                                    RoundedMediaImage {
                                        anchors.fill: parent
                                        anchors.margins: 1
                                        source: crCell.creatorObj.iconUrl || ""
                                        fitMode: "crop"
                                        radius: 21
                                        maxDecodeSize: 128
                                    }
                                    Rectangle {
                                        anchors.fill: parent; radius: 22; color: "transparent"
                                        border.width: 1; border.color: Qt.alpha("#FFFFFF", 0.22)
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    spacing: 2
                                    Text {
                                        Layout.fillWidth: true; elide: Text.ElideRight
                                        text: crCell.creatorObj.name || crCell.creatorObj.id
                                        color: pwView.media.settings.textColor
                                        font: pwView.media.settings.popupSmallFont
                                    }
                                    Row {
                                        spacing: 5
                                        Rectangle {
                                            height: 16; width: cSvcTxt.implicitWidth + 8; radius: 4
                                            color: Qt.alpha(pwView.media.serviceColor(crCell.creatorObj.service), 0.26)
                                            Text { id: cSvcTxt; anchors.centerIn: parent; text: pwView.media.formatServiceLabel(crCell.creatorObj.service); color: "#FFFFFF"; font: pwView.media.settings.popupMicroFont }
                                        }
                                        Text {
                                            visible: (crCell.creatorObj.favorited || 0) > 0
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: `★ ${pwView.media.formatNumber(crCell.creatorObj.favorited)}`
                                            color: pwView.media.settings.tertiaryTextColor
                                            font: pwView.media.settings.popupMicroFont
                                        }
                                    }
                                }

                                Column {
                                    spacing: 4
                                    // Account-synced Favorite Creator star
                                    Rectangle {
                                        id: crFavBtn
                                        readonly property bool isFav: pwView.media.pwIsCreatorFav(crCell.creatorObj.service, crCell.creatorObj.id)
                                        width: 24; height: 24; radius: 12
                                        color: crFavBtn.isFav ? Qt.alpha(pwView.media.settings.favoriteColor, 0.25) : Qt.alpha("#000000", 0.35)
                                        border.width: 1; border.color: crFavBtn.isFav ? pwView.media.settings.favoriteColor : Qt.alpha("#FFFFFF", 0.16)
                                        Text {
                                            anchors.centerIn: parent
                                            text: pwView.media.theme.icons.star
                                            color: crFavBtn.isFav ? pwView.media.settings.favoriteColor : "#FFFFFF"
                                            font.family: crFavBtn.isFav ? pwView.media.theme.iconFillFontFamily : pwView.media.theme.iconFontFamily
                                            font.pixelSize: 12 + pwView.media.theme.iconSizeAdjust
                                        }
                                        MouseArea {
                                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                            onClicked: pwView.media.pwToggleFavCreator(crCell.creatorObj.service, crCell.creatorObj.id, crCell.creatorObj.name)
                                        }
                                    }
                                    // Hide Creator eye-off button
                                    Rectangle {
                                        width: 24; height: 24; radius: 12
                                        color: hideCrH.containsMouse ? Qt.alpha(pwView.media.settings.criticalColor, 0.35) : Qt.alpha("#000000", 0.35)
                                        border.width: 1; border.color: Qt.alpha("#FFFFFF", 0.16)
                                        Text {
                                            anchors.centerIn: parent
                                            text: pwView.media.theme.icons.eyeOff
                                            color: hideCrH.containsMouse ? "#FCA5A5" : pwView.media.settings.secondaryTextColor
                                            font.family: pwView.media.theme.iconFontFamily
                                            font.pixelSize: 11 + pwView.media.theme.iconSizeAdjust
                                        }
                                        MouseArea {
                                            id: hideCrH; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                            onClicked: pwView.media.pwHideCreator(crCell.creatorObj.service, crCell.creatorObj.id, crCell.creatorObj.name, crCell.creatorObj.iconUrl)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // C) TAGS DIRECTORY
            Flickable {
                visible: pwView.media.pwProfile === null && !pwView.hashResultsActive && pwView.media.pwSubTab === "tags"
                anchors.fill: parent
                contentWidth: width
                contentHeight: tagsFlow.implicitHeight + 16
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: MatterScrollBar {
                    thumbColor: pwView.media.settings.textColor
                    accentColor: pwView.media.settings.accentColor
                }

                Text {
                    anchors.centerIn: parent
                    visible: (pwView.media.pwTags || []).length === 0
                    text: pwView.media.pwTagsLoading ? qsTr("Loading tags…") : qsTr("No tags matched")
                    color: pwView.media.settings.tertiaryTextColor
                    font: pwView.media.settings.popupSmallFont
                }

                Flow {
                    id: tagsFlow
                    width: parent.width - 8
                    spacing: 6

                    Repeater {
                        model: pwView.media.pwTags
                        delegate: Rectangle {
                            id: pTagChip
                            required property var modelData
                            height: 28; width: pTagTxt.implicitWidth + 18; radius: 8
                            color: pTagH.containsMouse ? Qt.alpha(pwView.media.settings.accentColor, 0.26) : pwView.media.settings.cardColor
                            border.width: 1; border.color: pTagH.containsMouse ? pwView.media.settings.accentColor : pwView.media.settings.cardBorderColor
                            Text {
                                id: pTagTxt; anchors.centerIn: parent
                                text: `#${pTagChip.modelData.tag}  ·  ${pwView.media.formatNumber(pTagChip.modelData.count)}`
                                color: pwView.media.settings.textColor
                                font: pwView.media.settings.popupMicroFont
                            }
                            MouseArea {
                                id: pTagH; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    pwView.media.pwActiveTag = pTagChip.modelData.tag
                                    pwView.media.pwSubTab = "posts"
                                    pwView.media.pwFetchPosts(0, false)
                                }
                            }
                        }
                    }
                }
            }

            // D) HIDDEN CREATORS MANAGER
            ColumnLayout {
                visible: pwView.media.pwProfile === null && !pwView.hashResultsActive && pwView.media.pwSubTab === "hidden"
                anchors.fill: parent
                spacing: 8

                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        Layout.fillWidth: true
                        text: qsTr("Hidden Pawchive creators are automatically filtered out from Posts, Popular, Creators, and Tags.")
                        color: pwView.media.settings.secondaryTextColor
                        font: pwView.media.settings.popupMicroFont
                    }
                    Rectangle {
                        visible: (pwView.media.pwHiddenCreators || []).length > 0
                        Layout.preferredHeight: 24; Layout.preferredWidth: restAllTxt.implicitWidth + 14; radius: 6
                        color: pwView.media.settings.cardColor; border.width: 1; border.color: pwView.media.settings.cardBorderColor
                        Text { id: restAllTxt; anchors.centerIn: parent; text: qsTr("Restore All"); color: pwView.media.settings.textColor; font: pwView.media.settings.popupMicroFont }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: pwView.media.pwUnhideAllCreators() }
                    }
                }

                ListView {
                    Layout.fillWidth: true; Layout.fillHeight: true
                    clip: true; spacing: 6
                    model: {
                        void pwView.media.pwHiddenRev
                        return pwView.media.pwHiddenCreators || []
                    }
                    delegate: Rectangle {
                        id: hidRow
                        required property var modelData
                        width: ListView.view ? ListView.view.width : 0; height: 48; radius: 8
                        color: pwView.media.settings.cardColor; border.width: 1; border.color: pwView.media.settings.cardBorderColor
                        RowLayout {
                            anchors.fill: parent; anchors.margins: 8; spacing: 10
                            Rectangle {
                                Layout.preferredWidth: 32; Layout.preferredHeight: 32; radius: 16; color: Qt.alpha("#FFFFFF", 0.08)
                                RoundedMediaImage { anchors.fill: parent; source: hidRow.modelData.iconUrl || ""; fitMode: "crop"; maxDecodeSize: 96; radius: 16 }
                            }
                            ColumnLayout {
                                Layout.fillWidth: true; Layout.minimumWidth: 0; spacing: 1
                                Text { Layout.fillWidth: true; elide: Text.ElideRight; text: hidRow.modelData.name || hidRow.modelData.id; color: pwView.media.settings.textColor; font: pwView.media.settings.popupSmallFont }
                                Text { Layout.fillWidth: true; elide: Text.ElideRight; text: `${pwView.media.formatServiceLabel(hidRow.modelData.service)} · ${hidRow.modelData.id}`; color: pwView.media.settings.tertiaryTextColor; font: pwView.media.settings.popupMicroFont }
                            }
                            Rectangle {
                                Layout.preferredHeight: 26; Layout.preferredWidth: unhTxt.implicitWidth + 16; radius: 6
                                color: pwView.media.settings.accentColor
                                Text { id: unhTxt; anchors.centerIn: parent; text: qsTr("Unhide"); color: pwView.media.settings.textOnAccentColor; font: pwView.media.settings.popupMicroFont }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: pwView.media.pwUnhideCreator(hidRow.modelData.key) }
                            }
                        }
                    }
                }
            }

            // E) PAWCHIVE GALLERY GRID (Posts / Popular / Favorite Posts / Hash Lookup / Creator Profile Posts)
            Item {
                visible: pwView.hashResultsActive
                    || (pwView.media.pwProfile !== null && pwView.media.pwProfileSubTab === "posts")
                    || (pwView.media.pwProfile === null && (
                        pwView.media.pwSubTab === "posts"
                        || pwView.media.pwSubTab === "popular"
                        || (pwView.media.pwSubTab === "favorites" && pwView.media.pwFavSubTab === "posts" && pwView.media.pwLoggedIn)
                    ))
                anchors.fill: parent

                // Loading / Empty state for posts views
                Text {
                    anchors.centerIn: parent
                    z: 2
                    visible: pwView.activePostList.length === 0 && pwView.media.pwError === ""
                    text: (pwView.media.pwLoading || pwView.media.pwProfileLoading || pwView.media.pwHashLoading)
                        ? qsTr("Loading Pawchive posts…")
                        : qsTr("No posts found")
                    color: pwView.media.settings.tertiaryTextColor
                    font: pwView.media.settings.popupSmallFont
                }

                // Crisp Virtualized Gallery GridView tailored for Patreon/Fanbox/SubscribeStar posts
                GridView {
                    id: pwGrid
                    anchors.fill: parent
                    readonly property int cols: Math.max(3, Math.floor((width - 14) / 205))
                    cellWidth: Math.floor((width - 14) / cols)
                    cellHeight: Math.round(cellWidth * 1.08)
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    currentIndex: -1
                    highlightFollowsCurrentItem: false
                    cacheBuffer: cellHeight * 4
                    model: pwGridModel

                    ScrollBar.vertical: MatterScrollBar {
                        thumbColor: pwView.media.settings.textColor
                        accentColor: pwView.media.settings.accentColor
                    }

                    onContentYChanged: {
                        if (pwView.syncingGrid)
                            return
                        if (pwView.visible && visible && contentHeight > height && contentY + height >= contentHeight - cellHeight * 2.5)
                            pwView.loadMorePosts()
                    }

                    footer: Item {
                        readonly property bool isBusy: pwView.media.pwProfile !== null ? pwView.media.pwProfileLoading : pwView.media.pwLoading
                        readonly property bool hasNext: pwView.media.pwProfile !== null
                            ? pwView.media.pwProfileHasMore
                            : ((pwView.media.pwSubTab === "posts" || pwView.media.pwSubTab === "popular") && !pwView.hashResultsActive && pwView.media.pwHasMore)
                        readonly property bool showFooter: (isBusy || hasNext) && pwGridModel.count > 0

                        width: pwGrid.width - 14
                        height: showFooter ? 44 : 8

                        Rectangle {
                            anchors.centerIn: parent
                            visible: parent.showFooter
                            height: 28
                            width: pwMoreTxt.implicitWidth + 24
                            radius: 8
                            color: pwMoreH.containsMouse ? pwView.media.settings.hoverColor : pwView.media.settings.cardColor
                            border.width: 1
                            border.color: pwView.media.settings.cardBorderColor
                            opacity: parent.isBusy ? 0.65 : 1.0

                            Text {
                                id: pwMoreTxt
                                anchors.centerIn: parent
                                text: parent.parent.isBusy ? qsTr("Loading more…") : qsTr("Load more")
                                color: pwView.media.settings.textColor
                                font: pwView.media.settings.popupMicroFont
                            }

                            MouseArea {
                                id: pwMoreH
                                anchors.fill: parent
                                hoverEnabled: true
                                enabled: !parent.parent.isBusy && parent.parent.hasNext
                                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                onClicked: pwView.loadMorePosts()
                            }
                        }
                    }

                    delegate: Item {
                        id: pCell
                        required property string itemKey
                        readonly property var postObj: pwView.activePostByKey[itemKey] || pwView.emptyPostStub
                        readonly property bool isFavPost: pwView.media.pwIsPostFav(postObj.service, postObj.user, postObj.id)

                        width: pwGrid.cellWidth
                        height: pwGrid.cellHeight

                        Rectangle {
                            id: pCardBox
                            readonly property bool hovered: pCardHover.hovered

                            anchors.fill: parent
                            anchors.margins: 4
                            radius: 9
                            color: pwView.media.settings.cardColor
                            clip: true

                            HoverHandler { id: pCardHover }

                            RoundedMediaImage {
                                anchors.fill: parent
                                anchors.margins: 1
                                visible: (pCell.postObj.thumbUrl || "") !== ""
                                source: pwView.media.mediaUrl(pCell.postObj.thumbUrl || "")
                                fitMode: "crop"
                                radius: 8
                                maxDecodeSize: 480
                            }

                            // Text / audio / video-only post fallback (when no thumbnail image exists)
                            Column {
                                visible: (pCell.postObj.thumbUrl || "") === ""
                                anchors.centerIn: parent
                                anchors.verticalCenterOffset: -12
                                width: parent.width - 20
                                spacing: 5
                                Text {
                                    visible: (pCell.postObj.videoCount || 0) > 0 || (pCell.postObj.audioCount || 0) > 0
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: (pCell.postObj.videoCount || 0) > 0 ? pwView.media.theme.icons.video : pwView.media.theme.icons.music
                                    color: pwView.media.settings.accentColor
                                    font.family: pwView.media.theme.iconFontFamily
                                    font.pixelSize: 22 + pwView.media.theme.iconSizeAdjust
                                }
                                Text {
                                    width: parent.width; wrapMode: Text.WordWrap; maximumLineCount: 3; elide: Text.ElideRight
                                    horizontalAlignment: Text.AlignHCenter
                                    text: pCell.postObj.title || ""
                                    color: pwView.media.settings.textColor; font: pwView.media.settings.popupSmallFont
                                }
                                Text {
                                    visible: (pCell.postObj.contentText || "") !== ""
                                    width: parent.width; wrapMode: Text.WordWrap; maximumLineCount: 2; elide: Text.ElideRight
                                    horizontalAlignment: Text.AlignHCenter
                                    text: pCell.postObj.contentText || ""
                                    color: pwView.media.settings.tertiaryTextColor; font: pwView.media.settings.popupMicroFont
                                }
                            }

                            MouseArea {
                                id: pCellH
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: pwView.openPostLightbox(pCell.postObj)
                            }

                            // Top-left service + attachment count + VID/AUDIO badge
                            Rectangle {
                                anchors.left: parent.left; anchors.top: parent.top; anchors.margins: 5
                                height: 18; width: pMetaBadge.implicitWidth + 10; radius: 5
                                color: Qt.alpha("#090B12", 0.78)
                                Text {
                                    id: pMetaBadge; anchors.centerIn: parent
                                    text: {
                                        const svc = pwView.media.formatServiceLabel(pCell.postObj.service)
                                        const ac = pCell.postObj.attachmentCount || 0
                                        const vc = pCell.postObj.videoCount || 0
                                        const auc = pCell.postObj.audioCount || 0
                                        const parts = [svc]
                                        if (ac > 1) parts.push(`${ac}`)
                                        if (vc > 0) parts.push("VID")
                                        else if (auc > 0) parts.push("AUDIO")
                                        return parts.join(" · ")
                                    }
                                    color: ((pCell.postObj.videoCount || 0) > 0 || (pCell.postObj.audioCount || 0) > 0) ? pwView.media.settings.accentColor : "#FFFFFF"
                                    font: pwView.media.settings.popupMicroFont
                                }
                            }

                            // Top-right hover actions: Fav Post ★ & Hide Creator
                            Row {
                                anchors.right: parent.right; anchors.top: parent.top; anchors.margins: 5
                                spacing: 4
                                opacity: (pCardBox.hovered || pCell.isFavPost) ? 1.0 : 0.0
                                visible: opacity > 0
                                Behavior on opacity { NumberAnimation { duration: 110 } }

                                Rectangle {
                                    width: 22; height: 22; radius: 11
                                    color: Qt.alpha("#090B12", 0.78)
                                    border.width: 1; border.color: pCell.isFavPost ? pwView.media.settings.favoriteColor : Qt.alpha("#FFFFFF", 0.20)
                                    Text {
                                        anchors.centerIn: parent
                                        text: pwView.media.theme.icons.star
                                        color: pCell.isFavPost ? pwView.media.settings.favoriteColor : "#FFFFFF"
                                        font.family: pCell.isFavPost ? pwView.media.theme.iconFillFontFamily : pwView.media.theme.iconFontFamily
                                        font.pixelSize: 11 + pwView.media.theme.iconSizeAdjust
                                    }
                                    MouseArea {
                                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                        onClicked: pwView.media.pwToggleFavPost(pCell.postObj)
                                    }
                                }

                                Rectangle {
                                    visible: pwView.media.pwProfile === null
                                    width: 22; height: 22; radius: 11
                                    color: Qt.alpha("#090B12", 0.78)
                                    border.width: 1; border.color: Qt.alpha("#FFFFFF", 0.20)
                                    Text {
                                        anchors.centerIn: parent
                                        text: pwView.media.theme.icons.eyeOff
                                        color: "#FCA5A5"
                                        font.family: pwView.media.theme.iconFontFamily
                                        font.pixelSize: 10 + pwView.media.theme.iconSizeAdjust
                                    }
                                    MouseArea {
                                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                        onClicked: pwView.media.pwHideCreator(pCell.postObj.service, pCell.postObj.user, pCell.postObj.creatorName || "", pCell.postObj.creatorIconUrl || "")
                                    }
                                }
                            }

                            // Bottom gradient caption (Title + clickable Creator link)
                            Rectangle {
                                anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                                anchors.leftMargin: 1; anchors.rightMargin: 1; anchors.bottomMargin: 1
                                height: 40
                                bottomLeftRadius: 8
                                bottomRightRadius: 8
                                gradient: Gradient {
                                    GradientStop { position: 0.0; color: "transparent" }
                                    GradientStop { position: 0.45; color: Qt.alpha("#07090F", 0.78) }
                                    GradientStop { position: 1.0; color: Qt.alpha("#07090F", 0.94) }
                                }
                                Column {
                                    anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                                    anchors.margins: 6; spacing: 1
                                    Text {
                                        width: parent.width; elide: Text.ElideRight
                                        text: pCell.postObj.title || ""
                                        color: "#FFFFFF"
                                        font: pwView.media.settings.popupMicroFont
                                    }
                                    Text {
                                        width: parent.width; elide: Text.ElideRight
                                        text: `${pCell.postObj.creatorName || pCell.postObj.user} · ${pwView.media.formatDateShort(pCell.postObj.published)}`
                                        color: crLinkH.containsMouse ? pwView.media.settings.accentColor : Qt.alpha("#FFFFFF", 0.68)
                                        font: pwView.media.settings.popupMicroFont
                                        MouseArea {
                                            id: crLinkH; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                            onClicked: pwView.media.pwOpenCreator(pCell.postObj.service, pCell.postObj.user, pCell.postObj.creatorName || "")
                                        }
                                    }
                                }
                            }

                            // Top-layer crisp rounded border overlay so thumbnail never overlaps card edges
                            Rectangle {
                                anchors.fill: parent
                                z: 10
                                radius: 9
                                color: "transparent"
                                border.width: 1
                                border.color: pCardBox.hovered ? pwView.media.settings.accentColor : pwView.media.settings.cardBorderColor
                            }
                        }
                    }
                }
            }
        }
    }

    function loadMorePosts() {
        if (media.pwProfile !== null) {
            if (media.pwProfileHasMore && !media.pwProfileLoading)
                media.pwFetchCreatorPosts(media.pwProfileOffset + 50, true)
            return
        }
        if (hashResultsActive)
            return
        if (media.pwSubTab === "posts" && media.pwHasMore && !media.pwLoading)
            media.pwFetchPosts(media.pwOffset + 50, true)
        else if (media.pwSubTab === "popular" && media.pwHasMore && !media.pwLoading)
            media.pwFetchPopular(media.pwOffset + 50, true)
    }
}
