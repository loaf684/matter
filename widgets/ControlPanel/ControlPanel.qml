pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import Yasb
import Yasb.Bar
import Yasb.Common
import Yasb.Themes

// Control Center popup: display brightness, persistent gamma dimmer, Night Light
// toggle & strength, audio output/input sliders with device pickers and per-app
// volume mixer, plus power mode selector and battery status.
Item {
    id: panel

    component Settings: QtObject {
        required property Theme theme

        property int popupWidth: 364
        // Fraction of brightness the gamma dimmer removes at slider 100 (0.85 leaves 15%)
        property real dimmerMax: 0.85
        property string barIcon: theme.icons.controlCenter
        property int barIconSize: theme.bar.iconFont.pixelSize + theme.iconSizeAdjust

        property color textColor: theme.colors.text
        property color secondaryTextColor: theme.colors.textSecondary
        property color tertiaryTextColor: theme.colors.textTertiary
        property color accentColor: theme.colors.accent
        property color textOnAccentColor: theme.colors.textOnAccent
        property color criticalColor: theme.colors.critical
        property color successColor: theme.colors.success
        property color cardColor: theme.colors.card
        property color cardBorderColor: theme.colors.cardBorder
        property color dividerColor: theme.colors.divider
        property color hoverColor: theme.colors.hover
        property color selectedColor: theme.colors.selected

        property font iconFont
        iconFont.family: theme.iconFontFamily
        iconFont.pixelSize: 17 + theme.iconSizeAdjust
        iconFont.weight: theme.popup.iconFont.weight
        iconFont.variableAxes: theme.popup.iconFont.variableAxes
        property font iconFillFont
        iconFillFont.family: theme.iconFillFontFamily
        iconFillFont.pixelSize: 17 + theme.iconSizeAdjust
        iconFillFont.weight: theme.popup.iconFont.weight
        iconFillFont.variableAxes: theme.popup.iconFont.variableAxes

        property color popupColor: theme.popup.background
        property color popupBorderColor: theme.popup.border
        property real popupRadius: theme.popup.radius
        property real popupGap: theme.popup.gap
        property int popupOpenDuration: theme.popup.openDuration
        property int popupCloseDuration: theme.popup.closeDuration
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
    }

    // Subtle frosted card container for each logical group inside the Control Center
    component PanelCard: Rectangle {
        default property alias content: inner.data

        width: parent.width
        implicitHeight: inner.implicitHeight + 20
        radius: 12
        color: panel.settings.cardColor
        border.width: 1
        border.color: panel.settings.cardBorderColor

        Column {
            id: inner

            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            anchors.topMargin: 10
            spacing: 8
        }
    }

    // Tactile icon button sitting on the left column of every slider row
    component SliderIconButton: Rectangle {
        id: iconBtn

        property string glyph: ""
        property bool active: false
        property bool filled: false
        property bool danger: false
        property bool interactive: true
        signal tapped

        width: 28
        height: 28
        radius: 8
        color: iconBtn.danger ? Qt.alpha(panel.settings.criticalColor, iconHover.containsMouse ? 0.24 : 0.16)
            : iconBtn.active ? Qt.alpha(panel.settings.accentColor, iconHover.containsMouse ? 0.24 : 0.16)
            : iconBtn.interactive && iconHover.containsMouse ? panel.settings.hoverColor : "transparent"

        Behavior on color {
            ColorAnimation { duration: 140; easing.type: Easing.OutCubic }
        }

        Label {
            anchors.centerIn: parent
            text: iconBtn.glyph
            color: iconBtn.danger ? panel.settings.criticalColor
                : iconBtn.active ? panel.settings.accentColor
                : iconBtn.interactive && iconHover.containsMouse ? panel.settings.textColor
                : panel.settings.secondaryTextColor
            font: iconBtn.filled ? panel.settings.iconFillFont : panel.settings.iconFont

            Behavior on color {
                ColorAnimation { duration: 140; easing.type: Easing.OutCubic }
            }
        }

        MouseArea {
            id: iconHover

            anchors.fill: parent
            enabled: iconBtn.interactive
            hoverEnabled: iconBtn.interactive
            cursorShape: iconBtn.interactive ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: iconBtn.tapped()
        }
    }

    // Pill-track slider with smooth hover/press thumb feedback, muted visual state,
    // and optional scroll-wheel stepping
    component PanelSlider: Slider {
        id: slider

        property bool dimmed: false
        property bool wheelStepping: true
        property int wheelStep: 2
        signal stepped(int newValue)

        hoverEnabled: true
        implicitHeight: 24

        background: Rectangle {
            x: slider.leftPadding
            y: slider.topPadding + slider.availableHeight / 2 - height / 2
            width: slider.availableWidth
            height: 5
            radius: 2.5
            color: Qt.alpha(panel.settings.textColor, 0.13)

            Rectangle {
                width: Math.max(0, slider.visualPosition * parent.width)
                height: parent.height
                radius: 2.5
                color: slider.dimmed ? Qt.alpha(panel.settings.textColor, 0.34) : panel.settings.accentColor

                Behavior on color {
                    ColorAnimation { duration: 180; easing.type: Easing.OutCubic }
                }
            }
        }

        handle: Rectangle {
            x: slider.leftPadding + slider.visualPosition * (slider.availableWidth - width)
            y: slider.topPadding + slider.availableHeight / 2 - height / 2
            width: 14
            height: 14
            radius: 7
            scale: slider.pressed ? 1.16 : slider.hovered ? 1.08 : 1.0
            color: "#FFFFFF"
            border.width: slider.pressed ? 2 : 1
            border.color: slider.pressed ? panel.settings.accentColor : Qt.alpha("#000000", 0.24)
            opacity: slider.enabled ? (slider.dimmed ? 0.78 : 1.0) : 0.45

            Behavior on scale {
                NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
            }
            Behavior on border.color {
                ColorAnimation { duration: 120; easing.type: Easing.OutCubic }
            }
        }

        WheelHandler {
            property real wheelAccum: 0

            enabled: slider.enabled && slider.wheelStepping
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: event => {
                const dy = event.angleDelta.y !== 0 ? event.angleDelta.y : event.pixelDelta.y * 2
                if (dy === 0)
                    return
                wheelAccum += dy
                let cur = Math.round(slider.value)
                let changed = false
                while (wheelAccum >= 120) {
                    const next = Math.min(slider.to, cur + slider.wheelStep)
                    if (next !== cur) { cur = next; changed = true }
                    wheelAccum -= 120
                }
                while (wheelAccum <= -120) {
                    const next = Math.max(slider.from, cur - slider.wheelStep)
                    if (next !== cur) { cur = next; changed = true }
                    wheelAccum += 120
                }
                if (changed)
                    slider.stepped(cur)
                event.accepted = true
            }
        }
    }

    required property BarBase bar
    readonly property Theme theme: bar.theme
    readonly property Settings settings: Settings {
        theme: panel.theme
    }

    readonly property string edge: bar.edge
    readonly property bool pluggedIn: !battery.available || !!(battery.data && battery.data.pluggedIn)
    readonly property bool charging: battery.available && !!(battery.data && battery.data.charging)
    readonly property string powerModeId: pluggedIn ? PowerModes.acModeId : PowerModes.dcModeId
    readonly property int powerModeIndex: {
        const modes = PowerModes.modes
        for (let i = 0; i < modes.length; i++) {
            if (modes[i].id === powerModeId)
                return i
        }
        return -1
    }
    readonly property bool outputExpandable: audio.devices.length > 1 || audio.apps.length > 0
    readonly property bool micExpandable: mic.devices.length > 1
    readonly property string sleepHotkey: (theme && typeof theme.sleepScreenHotkey === "string")
        ? theme.sleepScreenHotkey.trim()
        : "ctrl+alt+d"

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

    function setDimmer(level: int) {
        const clamped = Math.max(0, Math.min(100, level))
        dimmer = clamped
        gammaTimer.restart()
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
        return widgetFile("nightlight.ps1")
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
        if (path === "" || nightProc.running)
            return
        nightProc.command = ["powershell", "-NoProfile", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass", "-File", path, "-Query"]
        nightProc.run()
    }

    function formatHotkey(keys: string): string {
        if (!keys)
            return ""
        return keys.split("+").map(part => {
            const p = part.trim()
            if (p === "")
                return ""
            const low = p.toLowerCase()
            if (low === "ctrl" || low === "control") return "Ctrl"
            if (low === "alt") return "Alt"
            if (low === "shift") return "Shift"
            if (low === "win" || low === "super" || low === "meta") return "Win"
            if (low.length <= 2) return low.toUpperCase()
            return low.charAt(0).toUpperCase() + low.slice(1)
        }).filter(Boolean).join("+")
    }

    function sleepScreen() {
        const path = widgetFile("sleep-screen.ps1")
        const launcher = widgetFile("gamma.vbs")
        if (path === "" || launcher === "" || sleepProc.running)
            return
        if (popup.visible)
            popup.close()
        sleepProc.command = ["wscript", "//B", launcher, path]
        sleepProc.run()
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
            if (typeof theme.reloadPalette === "function")
                theme.reloadPalette()
            audio.refreshApps()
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
        // Sync the Night Light toggle with the registry at boot instead of
        // only when the popup opens (same class as the dimmer restore above)
        queryNight()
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
        onFailed: {
            console.warn("nightlight.ps1", nightProc.error)
            if (panel.pendingNight) {
                const pending = panel.pendingNight
                panel.pendingNight = null
                panel.runNight(pending[0], pending[1])
            }
        }
        onFinished: {
            if (panel.pendingNight) {
                const pending = panel.pendingNight
                panel.pendingNight = null
                panel.runNight(pending[0], pending[1])
                return
            }
            if (nightProc.data && !nightSlider.pressed) {
                panel.nightOn = !!nightProc.data.enabled
                if (typeof nightProc.data.intensity === "number" && nightProc.data.intensity >= 0)
                    panel.nightIntensity = nightProc.data.intensity
            }
        }
    }

    // Applies the dimmer level to the gamma ramp; debounced while the slider moves
    // (each run is a fresh PowerShell), immediate on release
    Process {
        id: gammaProc

        timeout: 20000
        onFailed: {
            console.warn("gamma.ps1", gammaProc.error)
            if (panel.pendingGamma !== null) {
                const pending = panel.pendingGamma
                panel.pendingGamma = null
                panel.applyGamma(pending)
            }
        }
        onFinished: {
            if (panel.pendingGamma !== null) {
                const pending = panel.pendingGamma
                panel.pendingGamma = null
                panel.applyGamma(pending)
            }
        }
    }

    Process {
        id: sleepProc

        timeout: 12000
        onFailed: console.warn("sleep-screen.ps1", sleepProc.error)
    }

    // Global Sleep Screen hotkey (customizable in Matter Settings -> Bar Widgets)
    Instantiator {
        model: panel.sleepHotkey !== "" ? [panel.sleepHotkey] : []

        delegate: Hotkey {
            required property string modelData
            keys: modelData
            screen: "active"
            onActivated: panel.sleepScreen()
        }
    }

    Timer {
        id: gammaTimer

        interval: 220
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

    Connections {
        target: popup

        function onHeightChanged() {
            if (popup.visible)
                panel.placePopup()
        }
    }

    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: panel.togglePopup()
    }

    // Bar icon stays plain white in all states (at rest, hovered, and while open)
    Label {
        id: barIcon

        anchors.centerIn: parent
        text: panel.settings.barIcon
        color: panel.settings.textColor
        font.family: panel.settings.iconFont.family
        font.pixelSize: panel.settings.barIconSize
        font.weight: panel.theme.bar.iconFont.weight
        font.variableAxes: panel.theme.bar.iconFont.variableAxes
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
        height: panelColumn.implicitHeight + 24
        anchor: panel
        theme: panel.theme
        font.family: panel.settings.popupFont.family
        font.pixelSize: panel.settings.popupFont.pixelSize
        font.weight: panel.settings.popupFont.weight
        font.variableAxes: panel.settings.popupFont.variableAxes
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
            scale: 0.96 + popup.reveal * 0.04
            transformOrigin: panel.edge === "bottom" ? Item.BottomRight : Item.TopRight
            clip: true

            Column {
                id: panelColumn

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 12
                spacing: 10

                // ── Display card: Brightness, Dimmer, Night Light ────────────
                PanelCard {
                    // Brightness
                    Column {
                        width: parent.width
                        spacing: 2
                        visible: bright.available

                        Label {
                            text: "Display"
                            color: panel.settings.tertiaryTextColor
                            font: panel.settings.popupMicroFont
                        }

                        Row {
                            width: parent.width
                            spacing: 8

                            SliderIconButton {
                                anchors.verticalCenter: parent.verticalCenter
                                glyph: panel.theme.icons.sun
                                interactive: false
                            }

                            PanelSlider {
                                id: brightSlider

                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - 84
                                from: 0
                                to: 100
                                wheelStep: 5
                                value: bright.brightness < 0 ? 0 : bright.brightness
                                onMoved: bright.setBrightness(Math.round(value))
                                onStepped: v => bright.setBrightness(v)
                            }

                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 40
                                horizontalAlignment: Text.AlignRight
                                text: `${brightSlider.pressed ? Math.round(brightSlider.value) : (bright.brightness < 0 ? 0 : bright.brightness)}%`
                                color: panel.settings.secondaryTextColor
                                font: panel.settings.popupSmallFont
                            }
                        }
                    }

                    Label {
                        width: parent.width
                        visible: !bright.available
                        text: "Display brightness unavailable on this screen"
                        color: panel.settings.tertiaryTextColor
                        font: panel.settings.popupSmallFont
                    }

                    // Gamma Dimmer
                    Column {
                        width: parent.width
                        spacing: 2

                        Label {
                            text: "Dimmer"
                            color: panel.settings.tertiaryTextColor
                            font: panel.settings.popupMicroFont
                        }

                        Row {
                            width: parent.width
                            spacing: 8

                            SliderIconButton {
                                anchors.verticalCenter: parent.verticalCenter
                                glyph: panel.theme.icons.dimmer
                                active: panel.dimmer > 0
                                filled: panel.dimmer > 0
                                interactive: panel.dimmer > 0
                                onTapped: {
                                    panel.dimmer = 0
                                    gammaTimer.stop()
                                    panel.saveDimmer()
                                    panel.applyGamma(0)
                                }
                            }

                            PanelSlider {
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - 84
                                from: 0
                                to: 100
                                wheelStep: 5
                                value: panel.dimmer
                                dimmed: panel.dimmer === 0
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
                                onStepped: v => panel.setDimmer(v)
                            }

                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 40
                                horizontalAlignment: Text.AlignRight
                                text: panel.dimmer > 0 ? `${panel.dimmer}%` : "Off"
                                color: panel.dimmer > 0 ? panel.settings.secondaryTextColor : panel.settings.tertiaryTextColor
                                font: panel.settings.popupSmallFont
                            }
                        }
                    }

                    // Night Light
                    Column {
                        width: parent.width
                        spacing: 2

                        Label {
                            text: "Night Light"
                            color: panel.settings.tertiaryTextColor
                            font: panel.settings.popupMicroFont
                        }

                        Row {
                            width: parent.width
                            spacing: 8

                            SliderIconButton {
                                anchors.verticalCenter: parent.verticalCenter
                                glyph: panel.nightOn ? panel.theme.icons.moonActive : panel.theme.icons.moon
                                active: panel.nightOn
                                filled: panel.nightOn
                                onTapped: {
                                    const next = !panel.nightOn
                                    panel.nightOn = next
                                    panel.runNight(next ? 1 : 0, panel.nightIntensity)
                                }
                            }

                            PanelSlider {
                                id: nightSlider

                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - 84
                                from: 0
                                to: 100
                                wheelStep: 5
                                value: panel.nightIntensity
                                dimmed: !panel.nightOn
                                onMoved: {
                                    const v = Math.round(value)
                                    panel.nightIntensity = v
                                    if (!pressed) {
                                        if (!panel.nightOn && v > 0)
                                            panel.nightOn = true
                                        panel.runNight(panel.nightOn ? 1 : 0, v)
                                    }
                                }
                                onPressedChanged: {
                                    if (!pressed) {
                                        const v = Math.round(value)
                                        if (!panel.nightOn && v > 0)
                                            panel.nightOn = true
                                        panel.runNight(panel.nightOn ? 1 : 0, v)
                                    }
                                }
                                onStepped: v => {
                                    panel.nightIntensity = v
                                    if (!panel.nightOn && v > 0)
                                        panel.nightOn = true
                                    panel.runNight(panel.nightOn ? 1 : 0, v)
                                }
                            }

                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 40
                                horizontalAlignment: Text.AlignRight
                                text: panel.nightOn ? `${Math.round(nightSlider.value)}%` : "Off"
                                color: panel.nightOn ? panel.settings.secondaryTextColor : panel.settings.tertiaryTextColor
                                font: panel.settings.popupSmallFont
                            }
                        }
                    }

                    Rectangle {
                        width: parent.width
                        height: 1
                        color: panel.settings.dividerColor
                    }

                    // Sleep Screen (turn off display without sleeping the PC)
                    Rectangle {
                        width: parent.width
                        height: 34
                        radius: 8
                        color: sleepHover.containsMouse ? panel.settings.hoverColor : "transparent"

                        Behavior on color {
                            ColorAnimation { duration: 130; easing.type: Easing.OutCubic }
                        }

                        Row {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 8

                            Item {
                                width: 28
                                height: 28
                                anchors.verticalCenter: parent.verticalCenter

                                Label {
                                    anchors.centerIn: parent
                                    text: panel.theme.icons.screenOff
                                    color: sleepHover.containsMouse ? panel.settings.accentColor : panel.settings.secondaryTextColor
                                    font: panel.settings.iconFont

                                    Behavior on color {
                                        ColorAnimation { duration: 140; easing.type: Easing.OutCubic }
                                    }
                                }
                            }

                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                text: qsTr("Sleep Screen")
                                color: sleepHover.containsMouse ? panel.settings.textColor : panel.settings.secondaryTextColor
                                font: panel.settings.popupSmallFont

                                Behavior on color {
                                    ColorAnimation { duration: 140; easing.type: Easing.OutCubic }
                                }
                            }
                        }

                        Rectangle {
                            anchors.right: parent.right
                            anchors.rightMargin: 4
                            anchors.verticalCenter: parent.verticalCenter
                            visible: panel.sleepHotkey !== ""
                            width: sleepKeyLabel.implicitWidth + 12
                            height: 20
                            radius: 6
                            color: sleepHover.containsMouse
                                ? Qt.alpha(panel.settings.accentColor, 0.16)
                                : Qt.alpha(panel.settings.textColor, 0.07)

                            Behavior on color {
                                ColorAnimation { duration: 130; easing.type: Easing.OutCubic }
                            }

                            Label {
                                id: sleepKeyLabel

                                anchors.centerIn: parent
                                text: panel.formatHotkey(panel.sleepHotkey)
                                color: sleepHover.containsMouse ? panel.settings.accentColor : panel.settings.tertiaryTextColor
                                font.family: panel.settings.popupMicroFont.family
                                font.pixelSize: 10
                                font.weight: 600
                                font.variableAxes: panel.settings.popupMicroFont.variableAxes

                                Behavior on color {
                                    ColorAnimation { duration: 130; easing.type: Easing.OutCubic }
                                }
                            }
                        }

                        MouseArea {
                            id: sleepHover

                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: panel.sleepScreen()
                        }
                    }
                }

                // ── Sound card: Output (+ Devices & Apps) and Input (Mic) ────
                PanelCard {
                    // Output
                    Column {
                        width: parent.width
                        spacing: 4

                        Row {
                            width: parent.width
                            spacing: 8

                            SliderIconButton {
                                anchors.verticalCenter: parent.verticalCenter
                                glyph: audio.muted ? panel.theme.icons.volumeMuted : audio.volume > 60 ? panel.theme.icons.volume2 : audio.volume > 0 ? panel.theme.icons.volume1 : panel.theme.icons.volume0
                                danger: audio.muted
                                onTapped: audio.toggleMute()
                            }

                            PanelSlider {
                                id: outputSlider

                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - 84
                                from: 0
                                to: 100
                                wheelStep: 2
                                value: audio.volume
                                dimmed: audio.muted
                                onMoved: audio.setVolume(Math.round(value))
                                onStepped: v => audio.setVolume(v)
                            }

                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 40
                                horizontalAlignment: Text.AlignRight
                                text: audio.muted ? "Muted" : `${outputSlider.pressed ? Math.round(outputSlider.value) : audio.volume}%`
                                color: audio.muted ? panel.settings.criticalColor : panel.settings.secondaryTextColor
                                font: panel.settings.popupSmallFont
                            }
                        }

                        // Output device & apps selector row
                        Rectangle {
                            width: parent.width
                            height: 26
                            radius: 7
                            color: outputSelectorHover.containsMouse && panel.outputExpandable ? panel.settings.hoverColor : "transparent"

                            Behavior on color {
                                ColorAnimation { duration: 120; easing.type: Easing.OutCubic }
                            }

                            Row {
                                anchors.fill: parent
                                anchors.leftMargin: 6
                                spacing: 6

                                Label {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width - (deviceChevron.visible ? 46 : 6)
                                    text: audio.deviceName || "No output device"
                                    textFormat: Text.PlainText
                                    elide: Text.ElideRight
                                    color: outputSelectorHover.containsMouse && panel.outputExpandable
                                        ? panel.settings.secondaryTextColor : panel.settings.tertiaryTextColor
                                    font: panel.settings.popupSmallFont
                                }

                                Label {
                                    id: deviceChevron

                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 40
                                    horizontalAlignment: Text.AlignHCenter
                                    visible: panel.outputExpandable
                                    text: panel.theme.icons.chevronDown
                                    rotation: panel.devicesOpen ? 180 : 0
                                    color: panel.devicesOpen ? panel.settings.accentColor : panel.settings.secondaryTextColor
                                    font.family: panel.theme.iconFontFamily
                                    font.pixelSize: 14 + panel.theme.iconSizeAdjust

                                    Behavior on rotation {
                                        NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
                                    }
                                    Behavior on color {
                                        ColorAnimation { duration: 160; easing.type: Easing.OutCubic }
                                    }
                                }
                            }

                            MouseArea {
                                id: outputSelectorHover

                                anchors.fill: parent
                                hoverEnabled: panel.outputExpandable
                                cursorShape: panel.outputExpandable ? Qt.PointingHandCursor : Qt.ArrowCursor
                                onClicked: {
                                    if (!panel.outputExpandable)
                                        return
                                    panel.devicesOpen = !panel.devicesOpen
                                    if (panel.devicesOpen) {
                                        panel.micDevicesOpen = false
                                        audio.refreshApps()
                                    }
                                }
                            }
                        }

                        // Output dropdown: Devices + scrollable Apps mixer
                        Column {
                            width: parent.width
                            spacing: 4
                            topPadding: 2
                            visible: panel.devicesOpen && panel.outputExpandable

                            Label {
                                width: parent.width
                                visible: audio.devices.length > 1
                                leftPadding: 6
                                text: "DEVICES"
                                color: panel.settings.tertiaryTextColor
                                font.family: panel.settings.popupMicroFont.family
                                font.pixelSize: 10
                                font.weight: 600
                                font.letterSpacing: 0.8
                            }

                            Column {
                                width: parent.width
                                spacing: 2
                                visible: audio.devices.length > 1

                                Repeater {
                                    model: audio.devices

                                    delegate: Rectangle {
                                        id: deviceRow

                                        required property var modelData

                                        width: parent.width
                                        height: 32
                                        radius: 8
                                        color: modelData.current ? Qt.alpha(panel.settings.accentColor, 0.16)
                                            : deviceHover.containsMouse ? panel.settings.hoverColor : "transparent"
                                        border.width: modelData.current ? 1 : 0
                                        border.color: Qt.alpha(panel.settings.accentColor, 0.28)

                                        Behavior on color {
                                            ColorAnimation { duration: 120; easing.type: Easing.OutCubic }
                                        }

                                        Label {
                                            x: 10
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: panel.theme.icons.speaker
                                            color: modelData.current ? panel.settings.accentColor : panel.settings.secondaryTextColor
                                            font.family: panel.theme.iconFontFamily
                                            font.pixelSize: 14 + panel.theme.iconSizeAdjust
                                        }

                                        Label {
                                            x: 32
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: parent.width - 62
                                            text: modelData.name
                                            textFormat: Text.PlainText
                                            elide: Text.ElideRight
                                            color: modelData.current ? panel.settings.textColor : panel.settings.secondaryTextColor
                                            font.family: panel.settings.popupSmallFont.family
                                            font.pixelSize: panel.settings.popupSmallFont.pixelSize
                                            font.weight: modelData.current ? 700 : panel.settings.popupSmallFont.weight
                                            font.variableAxes: panel.settings.popupSmallFont.variableAxes
                                        }

                                        Label {
                                            anchors.right: parent.right
                                            anchors.rightMargin: 10
                                            anchors.verticalCenter: parent.verticalCenter
                                            visible: modelData.current
                                            text: panel.theme.icons.check
                                            color: panel.settings.accentColor
                                            font.family: panel.theme.iconFontFamily
                                            font.pixelSize: 13 + panel.theme.iconSizeAdjust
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
                            }

                            Rectangle {
                                width: parent.width
                                height: 1
                                visible: audio.devices.length > 1 && audio.apps.length > 0
                                color: panel.settings.dividerColor
                            }

                            Label {
                                width: parent.width
                                visible: audio.apps.length > 0
                                leftPadding: 6
                                topPadding: audio.devices.length > 1 ? 2 : 0
                                text: "APPS"
                                color: panel.settings.tertiaryTextColor
                                font.family: panel.settings.popupMicroFont.family
                                font.pixelSize: 10
                                font.weight: 600
                                font.letterSpacing: 0.8
                            }

                            Flickable {
                                id: appsFlick

                                width: parent.width
                                height: Math.min(appsCol.implicitHeight, 176)
                                contentHeight: appsCol.implicitHeight
                                clip: true
                                visible: audio.apps.length > 0
                                interactive: contentHeight > height
                                boundsBehavior: Flickable.StopAtBounds
                                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                                Column {
                                    id: appsCol

                                    width: appsFlick.width
                                    spacing: 2

                                    Repeater {
                                        model: audio.apps

                                        delegate: Row {
                                            id: appRow

                                            required property var modelData
                                            property int liveVol: Math.round(modelData.volume)
                                            property bool appMuted: !!modelData.muted

                                            onModelDataChanged: {
                                                if (!appSlider.pressed) {
                                                    liveVol = Math.round(modelData.volume)
                                                    appSlider.value = liveVol
                                                }
                                                appMuted = !!modelData.muted
                                            }

                                            width: parent.width
                                            height: 34
                                            spacing: 8

                                            Rectangle {
                                                anchors.verticalCenter: parent.verticalCenter
                                                width: 28
                                                height: 28
                                                radius: 7
                                                color: appRow.appMuted ? Qt.alpha(panel.settings.criticalColor, 0.16)
                                                    : appIconArea.containsMouse ? panel.settings.hoverColor : "transparent"

                                                Image {
                                                    anchors.centerIn: parent
                                                    width: 17
                                                    height: 17
                                                    source: appRow.modelData.icon
                                                    sourceSize: Qt.size(34, 34)
                                                    opacity: appRow.appMuted ? 0.45 : 1
                                                }

                                                MouseArea {
                                                    id: appIconArea

                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: {
                                                        appRow.appMuted = !appRow.appMuted
                                                        audio.setAppMuted(appRow.modelData.key, appRow.appMuted)
                                                    }
                                                }
                                            }

                                            Label {
                                                anchors.verticalCenter: parent.verticalCenter
                                                width: 90
                                                text: appRow.modelData.name
                                                textFormat: Text.PlainText
                                                elide: Text.ElideRight
                                                color: appRow.appMuted ? panel.settings.tertiaryTextColor : panel.settings.secondaryTextColor
                                                font: panel.settings.popupSmallFont
                                            }

                                            PanelSlider {
                                                id: appSlider

                                                anchors.verticalCenter: parent.verticalCenter
                                                width: parent.width - 182
                                                from: 0
                                                to: 100
                                                live: true
                                                wheelStepping: appsFlick.contentHeight <= appsFlick.height
                                                wheelStep: 2
                                                value: appRow.liveVol
                                                dimmed: appRow.appMuted
                                                onMoved: {
                                                    const v = Math.round(value)
                                                    appRow.liveVol = v
                                                    audio.setAppVolume(appRow.modelData.key, v)
                                                }
                                                onStepped: v => {
                                                    appSlider.value = v
                                                    appRow.liveVol = v
                                                    audio.setAppVolume(appRow.modelData.key, v)
                                                }
                                            }

                                            Label {
                                                anchors.verticalCenter: parent.verticalCenter
                                                width: 40
                                                horizontalAlignment: Text.AlignRight
                                                text: appRow.appMuted ? "Muted" : `${appSlider.pressed ? Math.round(appSlider.value) : appRow.liveVol}%`
                                                color: appRow.appMuted ? panel.settings.criticalColor : panel.settings.tertiaryTextColor
                                                font: panel.settings.popupSmallFont
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Rectangle {
                        width: parent.width
                        height: 1
                        color: panel.settings.dividerColor
                    }

                    // Input (Mic)
                    Column {
                        width: parent.width
                        spacing: 4

                        Row {
                            width: parent.width
                            spacing: 8

                            SliderIconButton {
                                anchors.verticalCenter: parent.verticalCenter
                                glyph: mic.muted ? panel.theme.icons.micOff : panel.theme.icons.mic
                                danger: mic.available && mic.muted
                                interactive: mic.available
                                onTapped: mic.toggleMute()
                            }

                            PanelSlider {
                                id: micSlider

                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - 84
                                from: 0
                                to: 100
                                wheelStep: 2
                                value: mic.volume
                                enabled: mic.available
                                dimmed: !mic.available || mic.muted
                                onMoved: mic.setVolume(Math.round(value))
                                onStepped: v => mic.setVolume(v)
                            }

                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 40
                                horizontalAlignment: Text.AlignRight
                                text: !mic.available ? "—" : mic.muted ? "Muted" : `${micSlider.pressed ? Math.round(micSlider.value) : mic.volume}%`
                                color: mic.available && mic.muted ? panel.settings.criticalColor : panel.settings.secondaryTextColor
                                font: panel.settings.popupSmallFont
                            }
                        }

                        // Input device selector row
                        Rectangle {
                            width: parent.width
                            height: 26
                            radius: 7
                            color: micSelectorHover.containsMouse && panel.micExpandable ? panel.settings.hoverColor : "transparent"

                            Behavior on color {
                                ColorAnimation { duration: 120; easing.type: Easing.OutCubic }
                            }

                            Row {
                                anchors.fill: parent
                                anchors.leftMargin: 6
                                spacing: 6

                                Label {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width - (micDeviceChevron.visible ? 46 : 6)
                                    text: mic.deviceName || "No input device"
                                    textFormat: Text.PlainText
                                    elide: Text.ElideRight
                                    color: micSelectorHover.containsMouse && panel.micExpandable
                                        ? panel.settings.secondaryTextColor : panel.settings.tertiaryTextColor
                                    font: panel.settings.popupSmallFont
                                }

                                Label {
                                    id: micDeviceChevron

                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 40
                                    horizontalAlignment: Text.AlignHCenter
                                    visible: panel.micExpandable
                                    text: panel.theme.icons.chevronDown
                                    rotation: panel.micDevicesOpen ? 180 : 0
                                    color: panel.micDevicesOpen ? panel.settings.accentColor : panel.settings.secondaryTextColor
                                    font.family: panel.theme.iconFontFamily
                                    font.pixelSize: 14 + panel.theme.iconSizeAdjust

                                    Behavior on rotation {
                                        NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
                                    }
                                    Behavior on color {
                                        ColorAnimation { duration: 160; easing.type: Easing.OutCubic }
                                    }
                                }
                            }

                            MouseArea {
                                id: micSelectorHover

                                anchors.fill: parent
                                hoverEnabled: panel.micExpandable
                                cursorShape: panel.micExpandable ? Qt.PointingHandCursor : Qt.ArrowCursor
                                onClicked: {
                                    if (!panel.micExpandable)
                                        return
                                    panel.micDevicesOpen = !panel.micDevicesOpen
                                    if (panel.micDevicesOpen)
                                        panel.devicesOpen = false
                                }
                            }
                        }

                        // Input devices dropdown
                        Column {
                            width: parent.width
                            spacing: 2
                            topPadding: 2
                            visible: panel.micDevicesOpen && panel.micExpandable

                            Repeater {
                                model: mic.devices

                                delegate: Rectangle {
                                    id: micDeviceRow

                                    required property var modelData

                                    width: parent.width
                                    height: 32
                                    radius: 8
                                    color: modelData.current ? Qt.alpha(panel.settings.accentColor, 0.16)
                                        : micDeviceHover.containsMouse ? panel.settings.hoverColor : "transparent"
                                    border.width: modelData.current ? 1 : 0
                                    border.color: Qt.alpha(panel.settings.accentColor, 0.28)

                                    Behavior on color {
                                        ColorAnimation { duration: 120; easing.type: Easing.OutCubic }
                                    }

                                    Label {
                                        x: 10
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: panel.theme.icons.mic
                                        color: modelData.current ? panel.settings.accentColor : panel.settings.secondaryTextColor
                                        font.family: panel.theme.iconFontFamily
                                        font.pixelSize: 14 + panel.theme.iconSizeAdjust
                                    }

                                    Label {
                                        x: 32
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: parent.width - 62
                                        text: modelData.name
                                        textFormat: Text.PlainText
                                        elide: Text.ElideRight
                                        color: modelData.current ? panel.settings.textColor : panel.settings.secondaryTextColor
                                        font.family: panel.settings.popupSmallFont.family
                                        font.pixelSize: panel.settings.popupSmallFont.pixelSize
                                        font.weight: modelData.current ? 700 : panel.settings.popupSmallFont.weight
                                        font.variableAxes: panel.settings.popupSmallFont.variableAxes
                                    }

                                    Label {
                                        anchors.right: parent.right
                                        anchors.rightMargin: 10
                                        anchors.verticalCenter: parent.verticalCenter
                                        visible: modelData.current
                                        text: panel.theme.icons.check
                                        color: panel.settings.accentColor
                                        font.family: panel.theme.iconFontFamily
                                        font.pixelSize: 13 + panel.theme.iconSizeAdjust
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
                }

                // ── Power card: Power mode sliding control + battery status ──
                PanelCard {
                    visible: PowerModes.supported || battery.available

                    Item {
                        width: parent.width
                        height: 16

                        Label {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            visible: PowerModes.supported
                            text: "Power mode"
                            color: panel.settings.tertiaryTextColor
                            font: panel.settings.popupMicroFont
                        }

                        Row {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            visible: battery.available
                            spacing: 4

                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: panel.charging
                                text: panel.theme.icons.bolt
                                color: panel.settings.successColor
                                font.family: panel.theme.iconFillFontFamily
                                font.pixelSize: 12 + panel.theme.iconSizeAdjust
                            }

                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                text: (battery.available && battery.data)
                                    ? `${battery.data.percent}% · ${battery.data.pluggedIn ? "Plugged in" : battery.data.timeNatural ? battery.data.timeNatural + " left" : "Discharging"}`
                                    : ""
                                color: panel.settings.tertiaryTextColor
                                font: panel.settings.popupMicroFont
                            }
                        }
                    }

                    Rectangle {
                        id: modeTrack

                        readonly property int count: Math.max(1, PowerModes.modes.length)
                        readonly property real slotWidth: (width - 6) / count

                        width: parent.width
                        height: 34
                        radius: 10
                        visible: PowerModes.supported
                        color: panel.theme.dark ? Qt.alpha("#000000", 0.24) : Qt.alpha("#000000", 0.05)
                        border.width: 1
                        border.color: panel.settings.cardBorderColor

                        // Smoothly sliding active pill thumb
                        Rectangle {
                            y: 3
                            x: 3 + Math.max(0, panel.powerModeIndex) * modeTrack.slotWidth
                            width: modeTrack.slotWidth
                            height: parent.height - 6
                            radius: 7
                            visible: panel.powerModeIndex >= 0
                            color: panel.settings.accentColor

                            Behavior on x {
                                NumberAnimation { duration: 190; easing.type: Easing.OutCubic }
                            }
                            Behavior on color {
                                ColorAnimation { duration: 200; easing.type: Easing.OutCubic }
                            }
                        }

                        Row {
                            anchors.fill: parent
                            anchors.margins: 3

                            Repeater {
                                model: PowerModes.modes

                                delegate: Item {
                                    id: modeSegment

                                    required property var modelData
                                    readonly property bool selected: modelData.id === panel.powerModeId

                                    width: modeTrack.slotWidth
                                    height: parent.height

                                    Rectangle {
                                        anchors.fill: parent
                                        radius: 7
                                        color: !modeSegment.selected && modeHover.containsMouse ? panel.settings.hoverColor : "transparent"

                                        Behavior on color {
                                            ColorAnimation { duration: 120; easing.type: Easing.OutCubic }
                                        }
                                    }

                                    Label {
                                        anchors.centerIn: parent
                                        text: panel.shortMode(modeSegment.modelData.id)
                                        color: modeSegment.selected ? panel.settings.textOnAccentColor
                                            : modeHover.containsMouse ? panel.settings.textColor : panel.settings.secondaryTextColor
                                        font.pixelSize: 12
                                        font.weight: modeSegment.selected ? 750 : panel.settings.popupSmallFont.weight
                                        font.variableAxes: panel.settings.popupSmallFont.variableAxes

                                        Behavior on color {
                                            ColorAnimation { duration: 160; easing.type: Easing.OutCubic }
                                        }
                                    }

                                    MouseArea {
                                        id: modeHover

                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: PowerModes.setMode(modeSegment.modelData.id, panel.pluggedIn ? "ac" : "dc")
                                    }
                                }
                            }
                        }
                    }
                }

                // ── Quick Launchers: Wallpapers Manager & Universal Matter Settings ──
                Row {
                    width: parent.width
                    spacing: 8

                    // Wallpapers Manager launcher
                    Rectangle {
                        width: Math.floor((parent.width - 8) / 2)
                        height: 40
                        radius: 11
                        color: wpMgrHover.containsMouse ? panel.settings.hoverColor : panel.settings.cardColor
                        border.width: 1
                        border.color: wpMgrHover.containsMouse
                            ? Qt.alpha(panel.settings.accentColor, 0.45)
                            : panel.settings.cardBorderColor

                        Behavior on color {
                            ColorAnimation { duration: 130; easing.type: Easing.OutCubic }
                        }

                        Row {
                            anchors.centerIn: parent
                            spacing: 7

                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                text: panel.theme.icons.wallpaper
                                color: panel.settings.accentColor
                                font: panel.settings.iconFont
                            }

                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                text: qsTr("Wallpapers")
                                color: panel.settings.textColor
                                font: panel.settings.popupSmallFont
                            }
                        }

                        MouseArea {
                            id: wpMgrHover
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                popup.close()
                                if (panel.theme && typeof panel.theme.openWallpapersManager === "function")
                                    panel.theme.openWallpapersManager()
                            }
                        }
                    }

                    // Universal Matter Settings launcher
                    Rectangle {
                        width: parent.width - Math.floor((parent.width - 8) / 2) - 8
                        height: 40
                        radius: 11
                        color: univSetHover.containsMouse ? panel.settings.hoverColor : panel.settings.cardColor
                        border.width: 1
                        border.color: univSetHover.containsMouse
                            ? Qt.alpha(panel.settings.accentColor, 0.45)
                            : panel.settings.cardBorderColor

                        Behavior on color {
                            ColorAnimation { duration: 130; easing.type: Easing.OutCubic }
                        }

                        Row {
                            anchors.centerIn: parent
                            spacing: 7

                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                text: panel.theme.icons.settings
                                color: panel.settings.accentColor
                                font: panel.settings.iconFont
                            }

                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                text: qsTr("Matter Settings")
                                color: panel.settings.textColor
                                font: panel.settings.popupSmallFont
                            }
                        }

                        MouseArea {
                            id: univSetHover
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                popup.close()
                                if (panel.theme && typeof panel.theme.openUniversalSettings === "function")
                                    panel.theme.openUniversalSettings("bar")
                            }
                        }
                    }
                }
            }
        }
    }
}
