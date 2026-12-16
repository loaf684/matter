pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import Yasb
import Yasb.Bar
import Yasb.Common
import Yasb.Themes

// One panel for the controls that live in separate widgets and Windows settings:
// brightness and volume sliders, Bluetooth, Wi-Fi and Do Not Disturb switches,
// the power mode, and a shortcut to Night light settings (Windows has no toggle for it).
Item {
    id: panel

    component Settings: QtObject {
        required property Theme theme

        property int popupWidth: 360
        // Fraction of brightness the gamma dimmer removes at slider 100 (0.85 leaves 15%)
        property real dimmerMax: 0.85
        property string barIcon: "\ue29a"
        property int barIconSize: 18

        property color textColor: theme.colors.text
        property color secondaryTextColor: theme.colors.textSecondary
        property color tertiaryTextColor: theme.colors.textTertiary
        property color accentColor: theme.colors.accent
        property color textOnAccentColor: theme.colors.textOnAccent
        property color cardColor: theme.colors.card
        property color cardBorderColor: theme.colors.cardBorder
        property color dividerColor: theme.colors.divider
        property color hoverColor: theme.colors.hover
        property color selectedColor: theme.colors.selected

        property font iconFont
        iconFont.family: "lucide"
        iconFont.pixelSize: 18
        property font cardIconFont
        cardIconFont.family: "lucide"
        cardIconFont.pixelSize: 22

        property color popupColor: theme.popup.background
        property color popupBorderColor: theme.popup.border
        property real popupRadius: theme.popup.radius
        property real popupGap: theme.popup.gap
        property int popupOpenDuration: theme.popup.openDuration
        property int popupCloseDuration: theme.popup.closeDuration
        property font popupFont
        popupFont.family: theme.popup.font.family
        popupFont.pixelSize: 13
        property font popupSmallFont
        popupSmallFont.family: theme.popup.font.family
        popupSmallFont.pixelSize: 12
    }

    // A slider with a thin accent-filled track and a round handle
    component PanelSlider: Slider {
        id: slider

        background: Rectangle {
            x: slider.leftPadding
            y: slider.topPadding + slider.availableHeight / 2 - height / 2
            width: slider.availableWidth
            height: 4
            radius: 2
            color: panel.settings.dividerColor

            Rectangle {
                width: slider.visualPosition * parent.width
                height: parent.height
                radius: 2
                color: panel.settings.accentColor
            }
        }

        handle: Rectangle {
            x: slider.leftPadding + slider.visualPosition * (slider.availableWidth - width)
            y: slider.topPadding + slider.availableHeight / 2 - height / 2
            width: 14
            height: 14
            radius: 7
            color: slider.pressed ? panel.settings.accentColor : "#FFFFFF"
            border.width: 1
            border.color: Qt.alpha("#000000", 0.18)
        }
    }

    // One switch card: filled with the accent colour while its setting is on
    component ToggleCard: Rectangle {
        id: card

        property string icon: ""
        property string label: ""
        property string subtitle: ""
        property bool active: false
        property bool usable: true
        signal tapped

        width: (panel.settings.popupWidth - 38) / 2
        height: 68
        radius: 14
        color: active ? panel.settings.accentColor : panel.settings.cardColor
        border.width: 1
        border.color: panel.settings.cardBorderColor
        opacity: usable ? 1 : 0.4

        Behavior on color {
            ColorAnimation { duration: 150; easing.type: Easing.OutCubic }
        }

        Column {
            anchors.centerIn: parent
            spacing: 3

            Label {
                anchors.horizontalCenter: parent.horizontalCenter
                text: card.icon
                color: card.active ? panel.settings.textOnAccentColor : panel.settings.textColor
                font: panel.settings.cardIconFont
            }

            Label {
                anchors.horizontalCenter: parent.horizontalCenter
                text: card.label
                color: card.active ? panel.settings.textOnAccentColor : panel.settings.textColor
                font.weight: 600
            }

            Label {
                anchors.horizontalCenter: parent.horizontalCenter
                text: card.subtitle
                color: card.active ? panel.settings.textOnAccentColor : panel.settings.secondaryTextColor
                font: panel.settings.popupSmallFont
            }
        }

        TapHandler {
            enabled: card.usable
            cursorShape: Qt.PointingHandCursor
            onTapped: card.tapped()
        }
    }

    required property BarBase bar
    readonly property Theme theme: bar.theme
    readonly property Settings settings: Settings {
        theme: panel.theme
    }

    readonly property string edge: bar.edge
    readonly property bool pluggedIn: battery.available && battery.data.pluggedIn
    readonly property string powerModeId: pluggedIn ? PowerModes.acModeId : PowerModes.dcModeId
    property bool nightOn: false
    property int nightIntensity: 40
    property var pendingNight: null
    // Software dimmer at the driver level (gamma ramp, see gamma.ps1): 0-100 mapped
    // onto dimmerMax; persisted in the widget's data folder. Unlike a window overlay
    // it dims every app - windowed, fullscreen, video planes and topmost windows.
    property int dimmer: 0
    property var pendingGamma: null
    property bool devicesOpen: false
    property bool micDevicesOpen: false
    readonly property DataFolder dimmerStore: DataFolder {}
    readonly property string dimmerPath: dimmerStore.file("dimmer.txt")

    function saveDimmer() {
        FileStore.write(dimmerPath, String(dimmer))
    }

    function widgetFile(name: string): string {
        const url = Qt.resolvedUrl(name).toString()
        return decodeURIComponent(url.replace(/^file:\/{2,3}/, "").replace(/\//g, "\\"))
    }

    // Runs gamma.ps1 through gamma.vbs (wscript): a GUI host with no console, so
    // applying a level never flashes a PowerShell window or steals focus mid-drag
    function applyGamma(level: int) {
        const path = widgetFile("gamma.ps1")
        const launcher = widgetFile("gamma.vbs")
        if (path === "" || launcher === "")
            return
        if (gammaProc.running) {
            pendingGamma = level
            return
        }
        gammaProc.command = ["wscript", "//B", launcher, path, "-Level", `${level}`, "-Max", `${settings.dimmerMax}`]
        gammaProc.run()
    }

    // Night Light has no service; nightlight.ps1 reads and writes its registry blobs
    // (query prints JSON, set prints the new state). The Process service runs it.
    function nightScript(): string {
        const url = Qt.resolvedUrl("nightlight.ps1").toString()
        return decodeURIComponent(url.replace(/^file:\/{2,3}/, "").replace(/\//g, "\\"))
    }

    function runNight(enabled: int, intensity: int) {
        const path = nightScript()
        if (path === "")
            return
        if (nightProc.running) {
            pendingNight = [enabled, intensity]
            return
        }
        nightProc.command = ["powershell", "-NoProfile", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass", "-File", path, "-Enabled", `${enabled}`, "-Intensity", `${intensity}`]
        nightProc.run()
    }

    function queryNight() {
        const path = nightScript()
        if (path === "")
            return
        nightProc.command = ["powershell", "-NoProfile", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass", "-File", path, "-Query"]
        nightProc.run()
    }

    function shortMode(id: string): string {
        return id === "efficiency" ? "Efficiency" : id === "performance" ? "Performance" : "Balanced"
    }

    function placePopup() {
        popup.place(panel, edge, settings.popupGap, "right")
    }

    function togglePopup() {
        if (popup.visible)
            popup.close()
        else {
            devicesOpen = false
            micDevicesOpen = false
            PowerModes.refresh()
            queryNight()
            placePopup()
            popup.open()
        }
    }

    implicitWidth: barIcon.implicitWidth
    implicitHeight: barIcon.implicitHeight
    activeFocusOnTab: true
    Accessible.role: Accessible.Button
    Accessible.name: "Control Center"
    Accessible.onPressAction: togglePopup()
    Keys.onReturnPressed: togglePopup()
    Keys.onSpacePressed: togglePopup()

    Component.onCompleted: {
        const saved = parseInt(FileStore.read(dimmerPath))
        if (!isNaN(saved))
            dimmer = Math.max(0, Math.min(100, saved))
        if (dimmer > 0)
            applyGamma(dimmer)
    }

    Component.onDestruction: popup.hide()

    DisplayBrightness {
        id: bright

        window: panel.Window.window
    }

    AudioOutput {
        id: audio
    }

    AudioInput {
        id: mic
    }

    BatteryMonitor {
        id: battery

        updateInterval: 5000
    }

    Process {
        id: nightProc

        format: "json"
        timeout: 8000
        onFailed: console.warn("nightlight.ps1", nightProc.error)
        onFinished: {
            if (nightProc.data) {
                panel.nightOn = nightProc.data.enabled
                panel.nightIntensity = nightProc.data.intensity
            }
            if (panel.pendingNight) {
                const pending = panel.pendingNight
                panel.pendingNight = null
                panel.runNight(pending[0], pending[1])
            }
        }
    }

    // Applies the dimmer level to the gamma ramp; debounced while the slider moves
    // (each run is a fresh PowerShell), immediate on release
    Process {
        id: gammaProc

        timeout: 20000
        onFailed: console.warn("gamma.ps1", gammaProc.error)
        onFinished: {
            if (panel.pendingGamma !== null) {
                const pending = panel.pendingGamma
                panel.pendingGamma = null
                panel.applyGamma(pending)
            }
        }
    }

    Timer {
        id: gammaTimer

        interval: 250
        onTriggered: {
            panel.saveDimmer()
            panel.applyGamma(panel.dimmer)
        }
    }

    Connections {
        target: panel.Window.window
        ignoreUnknownSignals: true

        function onVisibleChanged() {
            if (!panel.Window.window?.visible)
                popup.hide()
        }
        function onXChanged() { if (popup.visible) panel.placePopup() }
        function onYChanged() { if (popup.visible) panel.placePopup() }
    }

    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: panel.togglePopup()
    }

    HoverHandler {
        id: barHover
    }

    Label {
        id: barIcon

        anchors.centerIn: parent
        text: panel.settings.barIcon
        color: popup.visible || barHover.hovered ? panel.settings.accentColor : panel.settings.textColor
        font.family: panel.settings.iconFont.family
        font.pixelSize: panel.settings.barIconSize

        Behavior on color {
            ColorAnimation { duration: 150; easing.type: Easing.OutCubic }
        }
    }

    BackdropPopup {
        id: popup

        property real reveal: 0

        enter: NumberAnimation { target: popup; property: "reveal"; to: 1; duration: panel.settings.popupOpenDuration; easing.type: Easing.OutCubic }
        exit: NumberAnimation { target: popup; property: "reveal"; to: 0; duration: panel.settings.popupCloseDuration; easing.type: Easing.InCubic }
        onVisibleChanged: {
            if (!visible)
                reveal = 0
        }

        width: panel.settings.popupWidth
        height: panelColumn.implicitHeight + 28
        anchor: panel
        theme: panel.theme
        font.family: panel.settings.popupFont.family
        font.pixelSize: panel.settings.popupFont.pixelSize
        backdropItem: surface
        title: "Control Center"

        Rectangle {
            id: surface

            anchors.fill: parent
            radius: panel.settings.popupRadius
            color: panel.settings.popupColor
            border.width: 1
            border.color: panel.settings.popupBorderColor
            opacity: popup.reveal
            clip: true

            Column {
                id: panelColumn

                anchors.fill: parent
                anchors.margins: 14
                spacing: 14

                Column {
                    width: parent.width
                    spacing: 6
                    visible: bright.available

                    Row {
                        width: parent.width
                        spacing: 10

                        Label {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "\ue178"
                            color: panel.settings.secondaryTextColor
                            font: panel.settings.iconFont
                        }

                        PanelSlider {
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - 80
                            from: 0
                            to: 100
                            value: bright.brightness < 0 ? 0 : bright.brightness
                            onMoved: bright.setBrightness(Math.round(value))
                        }

                        Label {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 38
                            horizontalAlignment: Text.AlignRight
                            text: `${bright.brightness < 0 ? 0 : bright.brightness}%`
                            color: panel.settings.secondaryTextColor
                            font: panel.settings.popupSmallFont
                        }
                    }
                }

                Label {
                    width: parent.width
                    visible: !bright.available
                    text: "Brightness is not available on this screen"
                    color: panel.settings.tertiaryTextColor
                    font: panel.settings.popupSmallFont
                }

                Column {
                    width: parent.width
                    spacing: 6

                    Row {
                        width: parent.width
                        spacing: 10

                        Label {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "\ue299"
                            color: panel.settings.secondaryTextColor
                            font: panel.settings.iconFont
                        }

                        PanelSlider {
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - 80
                            from: 0
                            to: 100
                            value: panel.dimmer
                            onMoved: {
                                panel.dimmer = Math.round(value)
                                gammaTimer.restart()
                            }
                            onPressedChanged: {
                                if (!pressed) {
                                    gammaTimer.stop()
                                    panel.saveDimmer()
                                    panel.applyGamma(Math.round(value))
                                }
                            }
                        }

                        Label {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 38
                            horizontalAlignment: Text.AlignRight
                            text: `${panel.dimmer}%`
                            color: panel.settings.secondaryTextColor
                            font: panel.settings.popupSmallFont
                        }
                    }

                    Label {
                        width: parent.width
                        text: "Dimmer"
                        color: panel.settings.tertiaryTextColor
                        font: panel.settings.popupSmallFont
                    }
                }

                Column {
                    width: parent.width
                    spacing: 6

                    Row {
                        width: parent.width
                        spacing: 10

                        Label {
                            anchors.verticalCenter: parent.verticalCenter
                            text: audio.muted ? "\ue1ac" : audio.volume > 60 ? "\ue1ab" : audio.volume > 0 ? "\ue1aa" : "\ue1a9"
                            color: panel.settings.secondaryTextColor
                            font: panel.settings.iconFont

                            TapHandler {
                                cursorShape: Qt.PointingHandCursor
                                onTapped: audio.toggleMute()
                            }
                        }

                        PanelSlider {
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - 80
                            from: 0
                            to: 100
                            value: audio.volume
                            onMoved: audio.setVolume(Math.round(value))
                        }

                        Label {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 38
                            horizontalAlignment: Text.AlignRight
                            text: audio.muted ? "Muted" : `${audio.volume}%`
                            color: panel.settings.secondaryTextColor
                            font: panel.settings.popupSmallFont
                        }
                    }

                    Row {
                        width: parent.width
                        spacing: 6

                        TapHandler {
                            cursorShape: Qt.PointingHandCursor
                            onTapped: {
                                if (audio.devices.length > 1) {
                                    panel.devicesOpen = !panel.devicesOpen
                                    if (panel.devicesOpen)
                                        audio.refreshApps()
                                }
                            }
                        }

                        Label {
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - (deviceChevron.visible ? 44 : 0)
                            text: audio.deviceName || "No output device"
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            color: panel.settings.tertiaryTextColor
                            font: panel.settings.popupSmallFont
                        }

                        Label {
                            id: deviceChevron

                            anchors.verticalCenter: parent.verticalCenter
                            width: 38
                            horizontalAlignment: Text.AlignHCenter
                            visible: audio.devices.length > 1
                            text: panel.devicesOpen ? "\ue070" : "\ue06d"
                            color: panel.devicesOpen ? panel.settings.accentColor : panel.settings.secondaryTextColor
                            font.family: "lucide"
                            font.pixelSize: 14
                        }
                    }

                    Column {
                        width: parent.width
                        spacing: 2
                        visible: panel.devicesOpen && audio.devices.length > 1

                        Label {
                            width: parent.width
                            text: "Devices"
                            color: panel.settings.tertiaryTextColor
                            font: panel.settings.popupSmallFont
                        }

                        Repeater {
                            model: audio.devices

                            delegate: Rectangle {
                                id: deviceRow

                                required property var modelData

                                width: parent.width
                                height: 32
                                radius: 9
                                color: modelData.current ? panel.settings.selectedColor : deviceHover.containsMouse ? panel.settings.hoverColor : "transparent"

                                Label {
                                    x: 10
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "\ue166"
                                    color: modelData.current ? panel.settings.textColor : panel.settings.secondaryTextColor
                                    font.family: "lucide"
                                    font.pixelSize: 14
                                }

                                Label {
                                    x: 34
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width - 68
                                    text: modelData.name
                                    textFormat: Text.PlainText
                                    elide: Text.ElideRight
                                    color: modelData.current ? panel.settings.textColor : panel.settings.secondaryTextColor
                                    font: panel.settings.popupSmallFont
                                }

                                Label {
                                    anchors.right: parent.right
                                    anchors.rightMargin: 10
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: modelData.current
                                    text: "\ue06c"
                                    color: panel.settings.accentColor
                                    font.family: "lucide"
                                    font.pixelSize: 12
                                }

                                MouseArea {
                                    id: deviceHover
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        audio.setDevice(deviceRow.modelData.id)
                                        panel.devicesOpen = false
                                    }
                                }
                            }
                        }

                        Rectangle {
                            width: parent.width
                            height: 1
                            visible: audio.apps.length > 0
                            color: panel.settings.dividerColor
                        }

                        Label {
                            width: parent.width
                            visible: audio.apps.length > 0
                            text: "Apps"
                            color: panel.settings.tertiaryTextColor
                            font: panel.settings.popupSmallFont
                        }

                        Column {
                            width: parent.width
                            spacing: 2
                            visible: audio.apps.length > 0

                            Repeater {
                                model: audio.apps

                                delegate: Row {
                                    id: appRow

                                    required property var modelData
                                    width: parent.width
                                    height: 36
                                    spacing: 8

                                    Rectangle {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: 30
                                        height: 30
                                        radius: 7
                                        color: appIconArea.containsMouse ? panel.settings.hoverColor : "transparent"

                                        Image {
                                            anchors.centerIn: parent
                                            width: 18
                                            height: 18
                                            source: appRow.modelData.icon
                                            sourceSize: Qt.size(36, 36)
                                            opacity: appRow.modelData.muted ? 0.5 : 1
                                        }

                                        MouseArea {
                                            id: appIconArea

                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: audio.setAppMuted(appRow.modelData.key, !appRow.modelData.muted)
                                        }
                                    }

                                    Label {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: 92
                                        text: appRow.modelData.name
                                        textFormat: Text.PlainText
                                        elide: Text.ElideRight
                                        color: appRow.modelData.muted ? panel.settings.tertiaryTextColor : panel.settings.secondaryTextColor
                                        font: panel.settings.popupSmallFont
                                    }

                                    PanelSlider {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: parent.width - 184
                                        from: 0
                                        to: 100
                                        value: appRow.modelData.volume
                                        opacity: appRow.modelData.muted ? 0.5 : 1
                                        onMoved: audio.setAppVolume(appRow.modelData.key, Math.round(value))
                                    }

                                    Label {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: 38
                                        horizontalAlignment: Text.AlignRight
                                        text: appRow.modelData.muted ? "Muted" : `${Math.round(appRow.modelData.volume)}%`
                                        color: panel.settings.tertiaryTextColor
                                        font: panel.settings.popupSmallFont
                                    }
                                }
                            }
                        }
                    }
                }

                Column {
                    width: parent.width
                    spacing: 6

                    Row {
                        width: parent.width
                        spacing: 10

                        Label {
                            anchors.verticalCenter: parent.verticalCenter
                            text: mic.muted ? "\ue119" : "\ue118"
                            color: panel.settings.secondaryTextColor
                            font: panel.settings.iconFont

                            TapHandler {
                                cursorShape: Qt.PointingHandCursor
                                onTapped: mic.toggleMute()
                            }
                        }

                        PanelSlider {
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - 80
                            from: 0
                            to: 100
                            value: mic.volume
                            enabled: mic.available
                            onMoved: mic.setVolume(Math.round(value))
                        }

                        Label {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 38
                            horizontalAlignment: Text.AlignRight
                            text: !mic.available ? "—" : mic.muted ? "Muted" : `${mic.volume}%`
                            color: panel.settings.secondaryTextColor
                            font: panel.settings.popupSmallFont
                        }
                    }

                    Row {
                        width: parent.width
                        spacing: 6

                        TapHandler {
                            cursorShape: Qt.PointingHandCursor
                            onTapped: {
                                if (mic.devices.length > 1)
                                    panel.micDevicesOpen = !panel.micDevicesOpen
                            }
                        }

                        Label {
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - (micDeviceChevron.visible ? 44 : 0)
                            text: mic.deviceName || "No input device"
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            color: panel.settings.tertiaryTextColor
                            font: panel.settings.popupSmallFont
                        }

                        Label {
                            id: micDeviceChevron

                            anchors.verticalCenter: parent.verticalCenter
                            width: 38
                            horizontalAlignment: Text.AlignHCenter
                            visible: mic.devices.length > 1
                            text: panel.micDevicesOpen ? "\ue070" : "\ue06d"
                            color: panel.micDevicesOpen ? panel.settings.accentColor : panel.settings.secondaryTextColor
                            font.family: "lucide"
                            font.pixelSize: 14
                        }
                    }

                    Column {
                        width: parent.width
                        spacing: 2
                        visible: panel.micDevicesOpen && mic.devices.length > 1

                        Repeater {
                            model: mic.devices

                            delegate: Rectangle {
                                id: micDeviceRow

                                required property var modelData

                                width: parent.width
                                height: 32
                                radius: 9
                                color: modelData.current ? panel.settings.selectedColor : micDeviceHover.containsMouse ? panel.settings.hoverColor : "transparent"

                                Label {
                                    x: 10
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "\ue118"
                                    color: modelData.current ? panel.settings.textColor : panel.settings.secondaryTextColor
                                    font.family: "lucide"
                                    font.pixelSize: 14
                                }

                                Label {
                                    x: 34
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width - 68
                                    text: modelData.name
                                    textFormat: Text.PlainText
                                    elide: Text.ElideRight
                                    color: modelData.current ? panel.settings.textColor : panel.settings.secondaryTextColor
                                    font: panel.settings.popupSmallFont
                                }

                                Label {
                                    anchors.right: parent.right
                                    anchors.rightMargin: 10
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: modelData.current
                                    text: "\ue06c"
                                    color: panel.settings.accentColor
                                    font.family: "lucide"
                                    font.pixelSize: 12
                                }

                                MouseArea {
                                    id: micDeviceHover

                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        mic.setDevice(micDeviceRow.modelData.id)
                                        panel.micDevicesOpen = false
                                    }
                                }
                            }
                        }
                    }
                }

                Row {
                    width: parent.width
                    spacing: 10

                    Label {
                        anchors.verticalCenter: parent.verticalCenter
                        text: panel.nightOn ? "\ue410" : "\ue11e"
                        color: panel.nightOn ? panel.settings.accentColor : panel.settings.secondaryTextColor
                        font: panel.settings.iconFont

                        TapHandler {
                            cursorShape: Qt.PointingHandCursor
                            onTapped: panel.runNight(panel.nightOn ? 0 : 1, panel.nightIntensity)
                        }
                    }

                    PanelSlider {
                        id: nightSlider

                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - 80
                        from: 0
                        to: 100
                        value: panel.nightIntensity
                        onMoved: panel.nightIntensity = Math.round(value)
                        onPressedChanged: {
                            if (!pressed)
                                panel.runNight(panel.nightOn ? 1 : 0, Math.round(value))
                        }
                    }

                    Label {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 38
                        horizontalAlignment: Text.AlignRight
                        text: `${Math.round(nightSlider.value)}%`
                        color: panel.settings.secondaryTextColor
                        font: panel.settings.popupSmallFont
                    }
                }

                Column {
                    width: parent.width
                    spacing: 6
                    visible: PowerModes.supported

                    Label {
                        text: "Power mode"
                        color: panel.settings.secondaryTextColor
                        font: panel.settings.popupSmallFont
                    }

                    Rectangle {
                        width: parent.width
                        height: 34
                        radius: 10
                        color: panel.settings.cardColor
                        border.width: 1
                        border.color: panel.settings.cardBorderColor

                        Row {
                            anchors.fill: parent

                            Repeater {
                                model: PowerModes.modes

                                delegate: Item {
                                    required property var modelData

                                    readonly property bool selected: modelData.id === panel.powerModeId

                                    width: parent.width / 3
                                    height: parent.height

                                    Rectangle {
                                        anchors.fill: parent
                                        anchors.margins: 3
                                        radius: 8
                                        color: selected ? panel.settings.accentColor : "transparent"

                                        Behavior on color {
                                            ColorAnimation { duration: 150; easing.type: Easing.OutCubic }
                                        }
                                    }

                                    Label {
                                        anchors.centerIn: parent
                                        text: panel.shortMode(modelData.id)
                                        color: selected ? panel.settings.textOnAccentColor : panel.settings.secondaryTextColor
                                        font.pixelSize: 12
                                        font.weight: selected ? 600 : 400
                                    }

                                    TapHandler {
                                        cursorShape: Qt.PointingHandCursor
                                        onTapped: PowerModes.setMode(modelData.id, panel.pluggedIn ? "ac" : "dc")
                                    }
                                }
                            }
                        }
                    }
                }

                Label {
                    width: parent.width
                    visible: battery.available
                    text: `${battery.data.percent}% · ${battery.data.pluggedIn ? "Plugged in" : battery.data.timeNatural !== "" ? battery.data.timeNatural + " left" : "Discharging"}`
                    color: panel.settings.tertiaryTextColor
                    font: panel.settings.popupSmallFont
                }
            }
        }
    }
}
