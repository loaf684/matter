pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Effects
import QtQuick.Layouts
import Yasb
import Yasb.Bar
import Yasb.Common
import Yasb.Themes

Item {
    id: notifications

    component PopupIcons: QtObject {
        property string doNotDisturb
        property string clearAll
        property string dismiss
        property string empty
    }

    component Settings: QtObject {
        required property Theme theme

        property bool hideEmpty: false
        property int popupWidth: 364
        // The popup grows with its notifications up to this height
        property int popupHeight: 544
        // The bell on the bar, drawn in iconFont and the text colour, and the one while Do Not Disturb is on
        property string icon: theme.icons.bell
        property string doNotDisturbIcon: theme.icons.bellOff
        property int iconSize: theme.bar.iconFont.pixelSize + theme.iconSizeAdjust
        property color textColor: theme.colors.text
        property font iconFont
        iconFont.family: theme.iconFontFamily
        iconFont.weight: theme.bar.iconFont.weight
        iconFont.variableAxes: theme.bar.iconFont.variableAxes
        // The dot on the bar while there are notifications
        property color badgeColor: theme.colors.critical
        property color popupColor: theme.popup.background
        property color popupBorderColor: theme.popup.border
        property real popupRadius: theme.popup.radius
        property real popupGap: theme.popup.gap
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
        popupTitleFont.pixelSize: 16
        popupTitleFont.weight: 750
        popupTitleFont.variableAxes: theme.popup.font.variableAxes
        readonly property PopupIcons popupIcons: PopupIcons {
            doNotDisturb: theme.icons.bellOff
            clearAll: theme.icons.trash
            dismiss: theme.icons.close
            empty: theme.icons.bell
        }
        property font popupIconFont
        popupIconFont.family: theme.iconFontFamily
        popupIconFont.weight: theme.popup.iconFont.weight
        popupIconFont.variableAxes: theme.popup.iconFont.variableAxes
        property int emptyIconSize: 28 + theme.iconSizeAdjust
        property font appNameFont
        appNameFont.family: theme.popup.font.family
        appNameFont.pixelSize: 12
        appNameFont.weight: 750
        appNameFont.variableAxes: theme.popup.font.variableAxes
        property font notificationTitleFont
        notificationTitleFont.family: theme.popup.font.family
        notificationTitleFont.pixelSize: 13
        notificationTitleFont.weight: 750
        notificationTitleFont.variableAxes: theme.popup.font.variableAxes
        property font timeFont
        timeFont.family: theme.popup.font.family
        timeFont.pixelSize: 11
        timeFont.weight: theme.popup.font.weight
        timeFont.variableAxes: theme.popup.font.variableAxes
        property font attributionFont
        attributionFont.family: theme.popup.font.family
        attributionFont.pixelSize: 11
        attributionFont.weight: theme.popup.font.weight
        attributionFont.variableAxes: theme.popup.font.variableAxes
        property int popupOpenDuration: theme.popup.openDuration
        property int popupCloseDuration: theme.popup.closeDuration
        property color popupSecondaryTextColor: theme.colors.textSecondary
        property color popupTextColor: theme.colors.text
        property color popupDividerColor: theme.colors.divider
        property color popupHoverColor: theme.colors.hover
        property color popupSelectedColor: theme.colors.selected
        property color popupCardColor: theme.colors.card
        property color popupCardBorderColor: theme.colors.cardBorder
    }

    required property BarBase bar
    readonly property Theme theme: bar.theme
    readonly property Settings settings: Settings {
        theme: notifications.theme
    }

    readonly property bool dark: theme.dark
    readonly property string edge: bar.edge
    property real now: Date.now()
    readonly property var groups: {
        const groups = []
        const byApp = new Map()
        for (const item of center.notifications) {
            const key = `${item.appId}|${item.appName}`
            let group = byApp.get(key)
            if (!group) {
                group = { appId: item.appId, appName: item.appName, icon: item.icon, items: [] }
                byApp.set(key, group)
                groups.push(group)
            }
            group.items.push(item)
        }
        return groups
    }

    function age(time: real): string {
        const seconds = Math.max(0, (now - time) / 1000)
        if (seconds < 60) return "now"
        if (seconds < 3600) return `${Math.floor(seconds / 60)}m`
        if (seconds < 86400) return `${Math.floor(seconds / 3600)}h`
        return `${Math.floor(seconds / 86400)}d`
    }

    function placePopup() {
        popup.place(notifications, edge, settings.popupGap, "center")
    }

    function togglePopup() {
        if (popup.visible)
            popup.close()
        else {
            now = Date.now()
            center.refresh()
            placePopup()
            popup.open()
        }
    }

    readonly property bool shown: (theme.isBarWidgetVisible ? theme.isBarWidgetVisible("Notifications") : true)
        && (!settings.hideEmpty || center.notifications.length > 0)

    implicitWidth: shown ? label.implicitWidth : 0
    implicitHeight: shown ? label.implicitHeight : 0
    visible: shown
    activeFocusOnTab: true
    Accessible.role: Accessible.Button
    Accessible.name: `Notifications, ${center.notifications.length}`
    Accessible.onPressAction: togglePopup()
    Keys.onReturnPressed: togglePopup()
    Keys.onSpacePressed: togglePopup()

    Component.onDestruction: popup.hide()

    NotificationCenter { id: center }

    Connections {
        target: notifications.Window.window
        function onVisibleChanged() {
            if (!notifications.Window.window?.visible)
                popup.hide()
        }
        function onXChanged() { if (popup.visible) notifications.placePopup() }
        function onYChanged() { if (popup.visible) notifications.placePopup() }
    }

    // Keep the popup anchored when its height changes
    Connections {
        target: popup
        function onHeightChanged() { if (popup.visible) notifications.placePopup() }
    }

    Timer {
        interval: 30000
        repeat: true
        running: popup.visible
        onTriggered: notifications.now = Date.now()
    }

    Item {
        id: label
        y: Math.round((parent.height - height) / 2)
        implicitWidth: notifications.settings.iconSize
        implicitHeight: notifications.settings.iconSize

        Text {
            anchors.centerIn: parent
            text: center.doNotDisturb ? notifications.settings.doNotDisturbIcon : notifications.settings.icon
            color: notifications.settings.textColor
            font.family: notifications.settings.iconFont.family
            font.weight: notifications.settings.iconFont.weight
            font.variableAxes: notifications.settings.iconFont.variableAxes
            font.pixelSize: notifications.settings.iconSize
        }

        Rectangle {
            objectName: "dot"
            x: parent.width - 6
            y: -1
            width: 6
            height: 6
            radius: 3
            visible: center.notifications.length > 0
            color: notifications.settings.badgeColor
        }
    }

    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: mouse => {
            if (mouse.button === Qt.LeftButton)
                notifications.togglePopup()
            else
                center.openNotificationCenter()
        }
    }

    component IconButton: Item {
        id: button

        property string glyph
        property int iconSize: 14
        property bool checked: false
        property string tip

        signal clicked

        implicitWidth: iconSize + 12
        implicitHeight: iconSize + 12
        opacity: enabled ? 1 : 0.4
        Accessible.role: Accessible.Button
        Accessible.onPressAction: button.clicked()
        ToolTip.visible: area.containsMouse && tip !== ""
        ToolTip.delay: 500
        ToolTip.text: tip

        Rectangle {
            anchors.fill: parent
            radius: 4
            color: area.containsMouse ? notifications.settings.popupHoverColor : button.checked ? notifications.settings.popupSelectedColor : "transparent"
        }

        Text {
            anchors.centerIn: parent
            text: button.glyph
            color: notifications.settings.popupTextColor
            opacity: button.checked || area.containsMouse ? 1 : 0.6
            font.family: notifications.settings.popupIconFont.family
            font.weight: notifications.settings.popupIconFont.weight
            font.variableAxes: notifications.settings.popupIconFont.variableAxes
            font.pixelSize: button.iconSize
        }

        MouseArea {
            id: area
            anchors.fill: parent
            hoverEnabled: true
            onClicked: button.clicked()
        }
    }

    BackdropPopup {
        id: popup
        property real reveal: 0
        readonly property real listHeight: notifications.groups.length > 0
            ? Math.min(column.implicitHeight, notifications.settings.popupHeight - header.implicitHeight - 28) : 120
        title: "Notifications"
        width: notifications.settings.popupWidth
        height: popupContent.implicitHeight
        anchor: notifications
        font: notifications.settings.popupFont
        theme: notifications.theme
        backdropItem: surface
        enter: NumberAnimation { target: popup; property: "reveal"; to: 1; duration: notifications.settings.popupOpenDuration; easing.type: Easing.OutCubic }
        exit: NumberAnimation { target: popup; property: "reveal"; to: 0; duration: notifications.settings.popupCloseDuration; easing.type: Easing.InCubic }
        onVisibleChanged: { if (!visible) reveal = 0 }

        Rectangle {
            id: surface
            anchors.fill: parent
            radius: notifications.settings.popupRadius
            color: notifications.settings.popupColor
            border.width: 1
            border.color: notifications.settings.popupBorderColor
            opacity: popup.reveal
            scale: 0.85 + popup.reveal * 0.15
            transformOrigin: notifications.edge === "bottom" ? Item.Bottom : Item.Top

            ColumnLayout {
                id: popupContent
                width: parent.width
                spacing: 0

                RowLayout {
                    id: header
                    Layout.fillWidth: true
                    Layout.leftMargin: 16
                    Layout.rightMargin: 10
                    Layout.topMargin: 12
                    Layout.bottomMargin: 10
                    spacing: 2

                    Text {
                        Layout.fillWidth: true
                        text: "Notifications"
                        color: notifications.settings.popupTextColor
                        font: notifications.settings.popupTitleFont
                    }
                    IconButton {
                        visible: center.doNotDisturbAvailable
                        glyph: notifications.settings.popupIcons.doNotDisturb
                        checked: center.doNotDisturb
                        tip: center.doNotDisturb ? "Do not disturb is on" : "Do not disturb"
                        onClicked: center.setDoNotDisturb(!center.doNotDisturb)
                        Accessible.name: center.doNotDisturb ? "Turn off do not disturb" : "Turn on do not disturb"
                    }
                    IconButton {
                        glyph: notifications.settings.popupIcons.clearAll
                        enabled: center.notifications.length > 0
                        tip: "Clear all"
                        onClicked: center.clearAll()
                        Accessible.name: "Clear all"
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.bottomMargin: 8
                    implicitHeight: 1
                    color: notifications.settings.popupDividerColor
                }

                Item {
                    Layout.fillWidth: true
                    Layout.leftMargin: 8
                    Layout.rightMargin: 8
                    Layout.bottomMargin: 8
                    Layout.preferredHeight: popup.listHeight

                    Column {
                        anchors.centerIn: parent
                        width: parent.width - 32
                        spacing: 10
                        visible: notifications.groups.length === 0
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: notifications.settings.popupIcons.empty
                            color: notifications.settings.popupSecondaryTextColor
                            font.family: notifications.settings.popupIconFont.family
                            font.weight: notifications.settings.popupIconFont.weight
                            font.variableAxes: notifications.settings.popupIconFont.variableAxes
                            font.pixelSize: notifications.settings.emptyIconSize
                        }
                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            wrapMode: Text.WordWrap
                            text: center.allowed ? "No new notifications"
                                : "Notification access is turned off in Windows privacy settings"
                            color: notifications.settings.popupSecondaryTextColor
                            font: notifications.settings.popupFont
                        }
                    }

                    Flickable {
                        id: list
                        anchors.fill: parent
                        visible: notifications.groups.length > 0
                        contentHeight: column.implicitHeight
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        ScrollBar.vertical: ScrollBar {}

                        Column {
                            id: column
                            width: list.width
                            spacing: 14

                            Repeater {
                                model: notifications.groups
                                delegate: Column {
                                    id: group
                                    required property var modelData
                                    width: column.width
                                    spacing: 6

                                    RowLayout {
                                        width: parent.width
                                        spacing: 8
                                        Image {
                                            Layout.leftMargin: 4
                                            Layout.preferredWidth: 16
                                            Layout.preferredHeight: 16
                                            visible: group.modelData.icon !== ""
                                            source: group.modelData.icon
                                            sourceSize: Qt.size(16, 16)
                                        }
                                        Text {
                                            Layout.fillWidth: true
                                            text: group.modelData.appName
                                            textFormat: Text.PlainText
                                            color: notifications.settings.popupSecondaryTextColor
                                            font: notifications.settings.appNameFont
                                            elide: Text.ElideRight
                                        }
                                        IconButton {
                                            visible: group.modelData.appId !== ""
                                            glyph: notifications.settings.popupIcons.dismiss
                                            iconSize: 10
                                            tip: `Clear ${group.modelData.appName}`
                                            onClicked: center.clearApp(group.modelData.appId)
                                            Accessible.name: `Clear ${group.modelData.appName}`
                                        }
                                    }

                                    Repeater {
                                        model: group.modelData.items
                                        delegate: Rectangle {
                                            id: card
                                            required property var modelData
                                            width: group.width
                                            height: body.implicitHeight + 20
                                            radius: 8
                                            color: hover.hovered ? Qt.tint(notifications.settings.popupCardColor, notifications.settings.popupHoverColor) : notifications.settings.popupCardColor
                                            border.width: 1
                                            border.color: notifications.settings.popupCardBorderColor
                                            Accessible.role: Accessible.Button
                                            Accessible.name: `${modelData.title}. ${modelData.body}`
                                            Accessible.onPressAction: {
                                                center.activate(modelData.id)
                                                popup.close()
                                            }

                                            HoverHandler {
                                                id: hover
                                            }
                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    center.activate(card.modelData.id)
                                                    popup.close()
                                                }
                                            }

                                            ColumnLayout {
                                                id: body
                                                x: 10
                                                y: 10
                                                width: parent.width - 20
                                                spacing: 8

                                                Image {
                                                    Layout.fillWidth: true
                                                    Layout.preferredHeight: Math.round(width / 2)
                                                    visible: card.modelData.hero !== ""
                                                    source: card.modelData.hero
                                                    sourceSize.width: width * 2
                                                    fillMode: Image.PreserveAspectCrop
                                                    asynchronous: true
                                                    clip: true
                                                }

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 10

                                                    Item {
                                                        Layout.preferredWidth: 36
                                                        Layout.preferredHeight: 36
                                                        Layout.alignment: Qt.AlignTop
                                                        visible: card.modelData.logo !== ""
                                                        Image {
                                                            id: logo
                                                            anchors.fill: parent
                                                            visible: !card.modelData.logoCircle
                                                            source: card.modelData.logo
                                                            sourceSize: Qt.size(72, 72)
                                                            fillMode: Image.PreserveAspectCrop
                                                            asynchronous: true
                                                        }
                                                        MultiEffect {
                                                            anchors.fill: parent
                                                            visible: card.modelData.logoCircle
                                                            source: logo
                                                            maskEnabled: true
                                                            maskSource: circle
                                                        }
                                                        Rectangle {
                                                            id: circle
                                                            anchors.fill: parent
                                                            radius: width / 2
                                                            visible: false
                                                            layer.enabled: true
                                                        }
                                                    }

                                                    ColumnLayout {
                                                        Layout.fillWidth: true
                                                        spacing: 2
                                                        RowLayout {
                                                            Layout.fillWidth: true
                                                            spacing: 6
                                                            Text {
                                                                Layout.fillWidth: true
                                                                text: card.modelData.title
                                                                textFormat: Text.PlainText
                                                                color: notifications.settings.popupTextColor
                                                                font: notifications.settings.notificationTitleFont
                                                                elide: Text.ElideRight
                                                            }
                                                            Item {
                                                                Layout.preferredWidth: 24
                                                                Layout.preferredHeight: 20
                                                                Text {
                                                                    anchors.right: parent.right
                                                                    anchors.verticalCenter: parent.verticalCenter
                                                                    visible: !hover.hovered
                                                                    text: notifications.age(card.modelData.time)
                                                                    color: notifications.settings.popupSecondaryTextColor
                                                                    font: notifications.settings.timeFont
                                                                }
                                                                IconButton {
                                                                    anchors.centerIn: parent
                                                                    implicitWidth: 22
                                                                    implicitHeight: 22
                                                                    visible: hover.hovered
                                                                    glyph: notifications.settings.popupIcons.dismiss
                                                                    iconSize: 10
                                                                    onClicked: center.dismiss(card.modelData.id)
                                                                    Accessible.name: "Dismiss"
                                                                }
                                                            }
                                                        }
                                                        Text {
                                                            Layout.fillWidth: true
                                                            visible: text !== ""
                                                            text: card.modelData.body
                                                            textFormat: Text.PlainText
                                                            color: notifications.settings.popupSecondaryTextColor
                                                            font: notifications.settings.popupSmallFont
                                                            wrapMode: Text.Wrap
                                                            maximumLineCount: 4
                                                            elide: Text.ElideRight
                                                        }
                                                        Text {
                                                            Layout.fillWidth: true
                                                            visible: text !== ""
                                                            text: card.modelData.attribution
                                                            textFormat: Text.PlainText
                                                            color: notifications.settings.popupSecondaryTextColor
                                                            font: notifications.settings.attributionFont
                                                            elide: Text.ElideRight
                                                        }
                                                    }
                                                }

                                                Image {
                                                    Layout.fillWidth: true
                                                    Layout.preferredHeight: Math.min(160, implicitHeight * width / Math.max(1, implicitWidth))
                                                    visible: card.modelData.image !== ""
                                                    source: card.modelData.image
                                                    sourceSize.width: width * 2
                                                    fillMode: Image.PreserveAspectFit
                                                    horizontalAlignment: Image.AlignLeft
                                                    asynchronous: true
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
}
