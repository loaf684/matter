pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// Booru (Danbooru) & Pawchive Account cards embedded inside Wallpapers Settings → Accounts
ColumnLayout {
    id: root

    required property var media

    spacing: 12

    property bool pwCookieMode: false

    // 1) BOORU (DANBOORU) ACCOUNT CARD
    Rectangle {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        implicitHeight: dbAcctCol.implicitHeight + 28
        radius: 12
        color: root.media.settings.cardColor
        border.width: 1
        border.color: root.media.settings.cardBorderColor

        ColumnLayout {
            id: dbAcctCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 14
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Text {
                    text: root.media.theme.icons.key
                    color: root.media.settings.accentColor
                    font.family: root.media.theme.iconFontFamily
                    font.pixelSize: 16 + root.media.theme.iconSizeAdjust
                }
                Text {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    elide: Text.ElideRight
                    text: qsTr("Booru (Danbooru)")
                    color: root.media.settings.textColor
                    font: root.media.settings.popupTitleFont
                }
                Rectangle {
                    Layout.preferredHeight: 22
                    Layout.preferredWidth: dbStatTxt.implicitWidth + 14
                    radius: 11
                    color: root.media.dbLoggedIn
                        ? Qt.alpha(root.media.settings.successColor, 0.16)
                        : (root.media.dark ? Qt.alpha("#FFFFFF", 0.06) : Qt.alpha("#000000", 0.05))
                    border.width: 1
                    border.color: root.media.dbLoggedIn
                        ? Qt.alpha(root.media.settings.successColor, 0.45)
                        : root.media.settings.cardBorderColor
                    Text {
                        id: dbStatTxt
                        anchors.centerIn: parent
                        text: root.media.dbLoggedIn
                            ? qsTr("● %1 (%2)").arg(root.media.dbUsername).arg(root.media.dbLevelString || "Member")
                            : qsTr("Anonymous")
                        color: root.media.dbLoggedIn ? root.media.settings.successColor : root.media.settings.tertiaryTextColor
                        font: root.media.settings.popupMicroFont
                    }
                }
            }

            Text {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                text: qsTr("Sign in with your Danbooru username & API key to sync favorites, favorite groups, upvotes, saved searches, and account blacklist. Credentials stay strictly in local AppData.")
                color: root.media.settings.secondaryTextColor
                font: root.media.settings.popupMicroFont
            }

            RowLayout {
                visible: root.media.dbLoggedIn
                Layout.fillWidth: true
                spacing: 8

                Rectangle {
                    Layout.preferredHeight: 28
                    Layout.preferredWidth: dbSyncTxt.implicitWidth + 20
                    radius: 7
                    color: dbSyncH.containsMouse ? Qt.lighter(root.media.settings.accentColor, 1.07) : root.media.settings.accentColor
                    Text {
                        id: dbSyncTxt
                        anchors.centerIn: parent
                        text: qsTr("Refresh Profile")
                        color: root.media.settings.textOnAccentColor
                        font: root.media.settings.popupSmallFont
                    }
                    MouseArea {
                        id: dbSyncH
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.media.dbSyncStatus()
                    }
                }

                Rectangle {
                    Layout.preferredHeight: 28
                    Layout.preferredWidth: dbOutTxt.implicitWidth + 20
                    radius: 7
                    color: dbOutH.containsMouse ? root.media.settings.hoverColor : root.media.settings.cardColor
                    border.width: 1
                    border.color: root.media.settings.cardBorderColor
                    Text {
                        id: dbOutTxt
                        anchors.centerIn: parent
                        text: qsTr("Sign Out")
                        color: root.media.settings.criticalColor
                        font: root.media.settings.popupSmallFont
                    }
                    MouseArea {
                        id: dbOutH
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.media.dbLogout()
                    }
                }
                Item { Layout.fillWidth: true }
            }

            ColumnLayout {
                visible: !root.media.dbLoggedIn
                Layout.fillWidth: true
                spacing: 8

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Rectangle {
                        Layout.preferredWidth: 180
                        Layout.preferredHeight: 32
                        radius: 8
                        color: root.media.dark ? Qt.alpha("#000000", 0.30) : Qt.alpha("#000000", 0.05)
                        border.width: 1
                        border.color: dbUserIn.activeFocus ? root.media.settings.accentColor : root.media.settings.cardBorderColor
                        TextInput {
                            id: dbUserIn
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            verticalAlignment: Text.AlignVCenter
                            color: root.media.settings.textColor
                            font: root.media.settings.popupSmallFont
                            selectByMouse: true
                            clip: true
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: parent.text === ""
                                text: qsTr("Username")
                                color: root.media.settings.tertiaryTextColor
                                font: root.media.settings.popupSmallFont
                            }
                        }
                    }
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.preferredHeight: 32
                        radius: 8
                        color: root.media.dark ? Qt.alpha("#000000", 0.30) : Qt.alpha("#000000", 0.05)
                        border.width: 1
                        border.color: dbKeyIn.activeFocus ? root.media.settings.accentColor : root.media.settings.cardBorderColor
                        TextInput {
                            id: dbKeyIn
                            property bool revealed: false
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 30
                            verticalAlignment: Text.AlignVCenter
                            color: root.media.settings.textColor
                            font: root.media.settings.popupSmallFont
                            echoMode: revealed ? TextInput.Normal : TextInput.Password
                            selectByMouse: true
                            clip: true
                            Keys.onReturnPressed: if (!root.media.dbAuthBusy) root.media.dbLogin(dbUserIn.text, dbKeyIn.text, root.media.dbBaseUrl, root.media.dbProxy)
                            Keys.onEnterPressed: if (!root.media.dbAuthBusy) root.media.dbLogin(dbUserIn.text, dbKeyIn.text, root.media.dbBaseUrl, root.media.dbProxy)
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: parent.text === ""
                                text: qsTr("API Key (from /profile)")
                                color: root.media.settings.tertiaryTextColor
                                font: root.media.settings.popupSmallFont
                            }
                        }
                        Text {
                            anchors.right: parent.right
                            anchors.rightMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            text: dbKeyIn.revealed ? root.media.theme.icons.eyeOff : root.media.theme.icons.eye
                            color: root.media.settings.tertiaryTextColor
                            font.family: root.media.theme.iconFontFamily
                            font.pixelSize: 14 + root.media.theme.iconSizeAdjust
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: dbKeyIn.revealed = !dbKeyIn.revealed
                            }
                        }
                    }
                }

                Text {
                    visible: root.media.dbAuthError !== ""
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    text: root.media.dbAuthError
                    color: root.media.settings.criticalColor
                    font: root.media.settings.popupMicroFont
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Rectangle {
                        Layout.preferredHeight: 28
                        Layout.preferredWidth: dbLoginTxt.implicitWidth + 24
                        radius: 7
                        opacity: root.media.dbAuthBusy ? 0.55 : 1.0
                        color: dbLoginH.containsMouse ? Qt.lighter(root.media.settings.accentColor, 1.07) : root.media.settings.accentColor
                        Text {
                            id: dbLoginTxt
                            anchors.centerIn: parent
                            text: root.media.dbAuthBusy ? qsTr("Verifying…") : qsTr("Sign In")
                            color: root.media.settings.textOnAccentColor
                            font: root.media.settings.popupSmallFont
                        }
                        MouseArea {
                            id: dbLoginH
                            anchors.fill: parent
                            enabled: !root.media.dbAuthBusy
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.media.dbLogin(dbUserIn.text, dbKeyIn.text, root.media.dbBaseUrl, root.media.dbProxy)
                        }
                    }
                    Rectangle {
                        Layout.preferredHeight: 28
                        Layout.preferredWidth: dbGetKeyTxt.implicitWidth + 16
                        radius: 7
                        color: dbGetKeyH.containsMouse ? root.media.settings.hoverColor : "transparent"
                        border.width: 1
                        border.color: root.media.settings.cardBorderColor
                        Text {
                            id: dbGetKeyTxt
                            anchors.centerIn: parent
                            text: qsTr("Get API Key ↗")
                            color: root.media.settings.secondaryTextColor
                            font: root.media.settings.popupMicroFont
                        }
                        MouseArea {
                            id: dbGetKeyH
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.media.openExternal(root.media.dbBaseUrl + "/profile")
                        }
                    }
                    Item { Layout.fillWidth: true }
                }
            }
        }
    }

    // 2) PAWCHIVE ACCOUNT CARD
    Rectangle {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        implicitHeight: pwCard.implicitHeight + 28
        radius: 12
        color: root.media.settings.cardColor
        border.width: 1
        border.color: root.media.settings.cardBorderColor

        ColumnLayout {
            id: pwCard
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 14
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Text {
                    text: root.media.theme.icons.profile
                    color: root.media.settings.accentColor
                    font.family: root.media.theme.iconFontFamily
                    font.pixelSize: 16 + root.media.theme.iconSizeAdjust
                }
                Text {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    elide: Text.ElideRight
                    text: qsTr("Pawchive (pawchive.pw)")
                    color: root.media.settings.textColor
                    font: root.media.settings.popupTitleFont
                }
                Rectangle {
                    Layout.preferredHeight: 22
                    Layout.preferredWidth: pwStatTxt.implicitWidth + 14
                    radius: 11
                    color: root.media.pwLoggedIn
                        ? Qt.alpha(root.media.settings.successColor, 0.16)
                        : (root.media.dark ? Qt.alpha("#FFFFFF", 0.06) : Qt.alpha("#000000", 0.05))
                    border.width: 1
                    border.color: root.media.pwLoggedIn
                        ? Qt.alpha(root.media.settings.successColor, 0.45)
                        : root.media.settings.cardBorderColor
                    Text {
                        id: pwStatTxt
                        anchors.centerIn: parent
                        text: root.media.pwLoggedIn ? qsTr("● %1").arg(root.media.pwUsername) : qsTr("Signed out")
                        color: root.media.pwLoggedIn ? root.media.settings.successColor : root.media.settings.tertiaryTextColor
                        font: root.media.settings.popupMicroFont
                    }
                }
            }

            Text {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                text: root.media.pwLoggedIn
                    ? qsTr("Synced with your Pawchive account: %1 favorite creators · %2 favorite posts. Favoriting any creator or post updates your account immediately.")
                        .arg(root.media.pwFavCreators.length).arg(root.media.pwFavPosts.length)
                    : qsTr("Sign in with your pawchive.pw account so favorite creators and posts stay synced directly with your account. Credentials stay strictly in local AppData.")
                color: root.media.settings.secondaryTextColor
                font: root.media.settings.popupMicroFont
            }

            // Logged-in actions
            RowLayout {
                visible: root.media.pwLoggedIn
                Layout.fillWidth: true
                spacing: 8

                Rectangle {
                    Layout.preferredHeight: 28
                    Layout.preferredWidth: pwSyncTxt.implicitWidth + 20
                    radius: 7
                    color: pwSyncH.containsMouse ? Qt.lighter(root.media.settings.accentColor, 1.07) : root.media.settings.accentColor
                    Text {
                        id: pwSyncTxt
                        anchors.centerIn: parent
                        text: qsTr("Re-sync Favorites")
                        color: root.media.settings.textOnAccentColor
                        font: root.media.settings.popupSmallFont
                    }
                    MouseArea {
                        id: pwSyncH
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.media.pwSyncStatus()
                            root.media.showToast(qsTr("Syncing Pawchive account favorites…"))
                        }
                    }
                }

                Rectangle {
                    Layout.preferredHeight: 28
                    Layout.preferredWidth: pwOutTxt.implicitWidth + 20
                    radius: 7
                    color: pwOutH.containsMouse ? root.media.settings.hoverColor : root.media.settings.cardColor
                    border.width: 1
                    border.color: root.media.settings.cardBorderColor
                    Text {
                        id: pwOutTxt
                        anchors.centerIn: parent
                        text: qsTr("Sign Out")
                        color: root.media.settings.criticalColor
                        font: root.media.settings.popupSmallFont
                    }
                    MouseArea {
                        id: pwOutH
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.media.pwLogout()
                    }
                }

                Item { Layout.fillWidth: true }
            }

            // Signed-out login form
            ColumnLayout {
                visible: !root.media.pwLoggedIn
                Layout.fillWidth: true
                spacing: 8

                Row {
                    spacing: 6
                    Repeater {
                        model: [
                            { cookie: false, label: qsTr("Username & Password") },
                            { cookie: true, label: qsTr("Session Cookie") }
                        ]
                        delegate: Rectangle {
                            id: pwModeTab
                            required property var modelData
                            readonly property bool on: root.pwCookieMode === modelData.cookie
                            height: 24
                            width: pwModeTxt.implicitWidth + 16
                            radius: 6
                            color: on ? Qt.alpha(root.media.settings.accentColor, 0.24) : "transparent"
                            border.width: 1
                            border.color: on ? Qt.alpha(root.media.settings.accentColor, 0.5) : root.media.settings.cardBorderColor
                            Text {
                                id: pwModeTxt
                                anchors.centerIn: parent
                                text: pwModeTab.modelData.label
                                color: pwModeTab.on ? root.media.settings.textColor : root.media.settings.secondaryTextColor
                                font: root.media.settings.popupMicroFont
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.pwCookieMode = pwModeTab.modelData.cookie
                            }
                        }
                    }
                }

                RowLayout {
                    visible: !root.pwCookieMode
                    Layout.fillWidth: true
                    spacing: 8

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 32
                        radius: 8
                        color: root.media.dark ? Qt.alpha("#000000", 0.30) : Qt.alpha("#000000", 0.05)
                        border.width: 1
                        border.color: pwUserIn.activeFocus ? root.media.settings.accentColor : root.media.settings.cardBorderColor

                        TextInput {
                            id: pwUserIn
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            verticalAlignment: Text.AlignVCenter
                            color: root.media.settings.textColor
                            font: root.media.settings.popupSmallFont
                            selectByMouse: true
                            clip: true
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: parent.text === ""
                                text: qsTr("Pawchive username")
                                color: root.media.settings.tertiaryTextColor
                                font: root.media.settings.popupSmallFont
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 32
                        radius: 8
                        color: root.media.dark ? Qt.alpha("#000000", 0.30) : Qt.alpha("#000000", 0.05)
                        border.width: 1
                        border.color: pwPassIn.activeFocus ? root.media.settings.accentColor : root.media.settings.cardBorderColor

                        TextInput {
                            id: pwPassIn
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            verticalAlignment: Text.AlignVCenter
                            color: root.media.settings.textColor
                            font: root.media.settings.popupSmallFont
                            echoMode: TextInput.Password
                            selectByMouse: true
                            clip: true
                            Keys.onReturnPressed: if (!root.media.pwAuthBusy) root.media.pwLogin(pwUserIn.text, pwPassIn.text, "")
                            Keys.onEnterPressed: if (!root.media.pwAuthBusy) root.media.pwLogin(pwUserIn.text, pwPassIn.text, "")
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: parent.text === ""
                                text: qsTr("Password")
                                color: root.media.settings.tertiaryTextColor
                                font: root.media.settings.popupSmallFont
                            }
                        }
                    }
                }

                Rectangle {
                    visible: root.pwCookieMode
                    Layout.fillWidth: true
                    Layout.preferredHeight: 32
                    radius: 8
                    color: root.media.dark ? Qt.alpha("#000000", 0.30) : Qt.alpha("#000000", 0.05)
                    border.width: 1
                    border.color: pwCookieIn.activeFocus ? root.media.settings.accentColor : root.media.settings.cardBorderColor

                    TextInput {
                        id: pwCookieIn
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        verticalAlignment: Text.AlignVCenter
                        color: root.media.settings.textColor
                        font: root.media.settings.popupSmallFont
                        echoMode: TextInput.Password
                        selectByMouse: true
                        clip: true
                        Keys.onReturnPressed: if (!root.media.pwAuthBusy) root.media.pwLogin("", "", pwCookieIn.text)
                        Keys.onEnterPressed: if (!root.media.pwAuthBusy) root.media.pwLogin("", "", pwCookieIn.text)
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: parent.text === ""
                            text: qsTr("Paste 'session' cookie value from pawchive.pw")
                            color: root.media.settings.tertiaryTextColor
                            font: root.media.settings.popupSmallFont
                        }
                    }
                }

                Text {
                    visible: root.media.pwAuthError !== ""
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    text: root.media.pwAuthError
                    color: root.media.settings.criticalColor
                    font: root.media.settings.popupMicroFont
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Rectangle {
                        Layout.preferredHeight: 28
                        Layout.preferredWidth: pwLoginTxt.implicitWidth + 24
                        radius: 7
                        opacity: root.media.pwAuthBusy ? 0.55 : 1.0
                        color: pwLoginH.containsMouse ? Qt.lighter(root.media.settings.accentColor, 1.07) : root.media.settings.accentColor
                        Text {
                            id: pwLoginTxt
                            anchors.centerIn: parent
                            text: root.media.pwAuthBusy ? qsTr("Signing in…") : qsTr("Sign In")
                            color: root.media.settings.textOnAccentColor
                            font: root.media.settings.popupSmallFont
                        }
                        MouseArea {
                            id: pwLoginH
                            anchors.fill: parent
                            enabled: !root.media.pwAuthBusy
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (root.pwCookieMode)
                                    root.media.pwLogin("", "", pwCookieIn.text)
                                else
                                    root.media.pwLogin(pwUserIn.text, pwPassIn.text, "")
                            }
                        }
                    }

                    Rectangle {
                        Layout.preferredHeight: 28
                        Layout.preferredWidth: pwRegTxt.implicitWidth + 16
                        radius: 7
                        color: pwRegH.containsMouse ? root.media.settings.hoverColor : "transparent"
                        border.width: 1
                        border.color: root.media.settings.cardBorderColor
                        Text {
                            id: pwRegTxt
                            anchors.centerIn: parent
                            text: qsTr("Open pawchive.pw ↗")
                            color: root.media.settings.secondaryTextColor
                            font: root.media.settings.popupMicroFont
                        }
                        MouseArea {
                            id: pwRegH
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.media.openExternal("https://pawchive.pw/account/login")
                        }
                    }
                    Item { Layout.fillWidth: true }
                }
            }
        }
    }
}
