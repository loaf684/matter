pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import Yasb
import Yasb.Bar
import Yasb.Common
import Yasb.Themes

// Horizontal battery with the charge percentage inside the body
Item {
    id: batteryIcon

    component Settings: QtObject {
        required property Theme theme

        property color textColor: theme.colors.text
        property color accentColor: theme.colors.accent
        property color successColor: theme.colors.success
        property color dangerColor: "#FF5F57"
        property color secondaryTextColor: theme.colors.textSecondary
        property color hoverColor: theme.colors.hover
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
        property font popupBigFont
        popupBigFont.family: theme.popup.font.family
        popupBigFont.pixelSize: 30
        popupBigFont.weight: 800
        popupBigFont.variableAxes: theme.popup.font.variableAxes
        property font boltFont
        boltFont.family: theme.iconFillFontFamily
        boltFont.pixelSize: 16 + theme.iconSizeAdjust
        property font openFont
        openFont.family: theme.iconFontFamily
        openFont.pixelSize: 13 + theme.iconSizeAdjust
        property string openGlyph: theme.icons.externalLink
        property string chevronGlyph: theme.icons.chevronDown
        property string checkGlyph: theme.icons.check
        property font chevronFont
        chevronFont.family: theme.iconFontFamily
        chevronFont.pixelSize: 12 + theme.iconSizeAdjust
        property color outlineColor: Qt.alpha(theme.colors.text, 0.92)
        // The bolt shown outside on the right while charging (filled variant for clarity at small size)
        property string chargingGlyph: theme.icons.bolt
        property font chargingFont
        chargingFont.family: theme.iconFillFontFamily
        chargingFont.pixelSize: Math.round(bodyHeight * 0.72) + theme.iconSizeAdjust
        // Optically matched to the bar glyphs (which carry internal em-box padding)
        property int bodyHeight: Math.max(14, theme.bar.iconFont.pixelSize - 2)
        property int bodyWidth: Math.round(bodyHeight * 1.9)
        property int lowPercent: 20
    }

    component TimeoutRow: Item {
        required property string kind
        required property string label
        required property string value
        required property int secs

        readonly property bool expanded: batteryIcon.expandedKind === kind
        readonly property real listHeight: Math.min(208, presets.implicitHeight)

        width: parent.width
        height: 28 + (expanded ? listHeight + 6 : 0)
        visible: value !== ""
        clip: true

        Behavior on height {
            NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
        }

        Item {
            id: header

            width: parent.width
            height: 28

            Label {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                text: label
                color: batteryIcon.settings.secondaryTextColor
                font: batteryIcon.settings.popupSmallFont
            }

            Item {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                width: pillRow.implicitWidth + 16
                height: 24

                Rectangle {
                    anchors.fill: parent
                    radius: 8
                    color: Qt.alpha(batteryIcon.settings.textColor, 0.08)
                }

                Row {
                    id: pillRow

                    anchors.centerIn: parent
                    spacing: 4

                    Label {
                        anchors.verticalCenter: parent.verticalCenter
                        text: value
                        color: batteryIcon.settings.textColor
                        font: batteryIcon.settings.popupSmallFont
                    }

                    Label {
                        anchors.verticalCenter: parent.verticalCenter
                        rotation: expanded ? 180 : 0
                        text: batteryIcon.settings.chevronGlyph
                        color: batteryIcon.settings.secondaryTextColor
                        font: batteryIcon.settings.chevronFont

                        Behavior on rotation {
                            NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                        }
                    }
                }
            }

            TapHandler {
                cursorShape: Qt.PointingHandCursor
                onTapped: batteryIcon.expandedKind = expanded ? "" : kind
            }
        }

        Flickable {
            anchors.top: header.bottom
            anchors.topMargin: 6
            anchors.left: parent.left
            anchors.right: parent.right
            height: parent.listHeight
            contentWidth: width
            contentHeight: presets.implicitHeight
            visible: parent.height > 30
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            Column {
                id: presets

                width: parent.width

            Repeater {
                model: batteryIcon.timeoutPresets

                delegate: Rectangle {
                    id: presetItem

                    required property var modelData

                    width: presets.width
                    height: 26
                    radius: 7
                    color: presetItemHover.containsMouse ? batteryIcon.settings.hoverColor : "transparent"

                    Label {
                        anchors.left: parent.left
                        anchors.leftMargin: 6
                        anchors.verticalCenter: parent.verticalCenter
                        visible: presetItem.modelData === secs
                        text: batteryIcon.settings.checkGlyph
                        color: batteryIcon.settings.accentColor
                        font: batteryIcon.settings.chevronFont
                    }

                    Label {
                        anchors.left: parent.left
                        anchors.leftMargin: 24
                        anchors.verticalCenter: parent.verticalCenter
                        text: batteryIcon.formatSecs(presetItem.modelData)
                        color: presetItem.modelData === secs ? batteryIcon.settings.textColor : batteryIcon.settings.secondaryTextColor
                        font.family: batteryIcon.settings.popupSmallFont.family
                        font.pixelSize: batteryIcon.settings.popupSmallFont.pixelSize
                        font.weight: presetItem.modelData === secs ? 750 : batteryIcon.settings.popupSmallFont.weight
                        font.variableAxes: batteryIcon.settings.popupSmallFont.variableAxes
                    }

                    MouseArea {
                        id: presetItemHover

                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            batteryIcon.setTimeoutValue(kind, presetItem.modelData)
                            batteryIcon.expandedKind = ""
                        }
                    }
                }
            }
            }
        }
    }

    required property BarBase bar
    readonly property Theme theme: bar.theme
    readonly property Settings settings: Settings { theme: batteryIcon.theme }

    readonly property var info: monitor.data
    readonly property bool shown: (theme.isBarWidgetVisible ? theme.isBarWidgetVisible("BatteryIcon") : true) && monitor.available
    readonly property int percent: monitor.available ? info.percent : 0
    readonly property bool charging: monitor.available && info.charging
    readonly property color fillColor: charging ? settings.successColor
        : percent <= settings.lowPercent ? settings.dangerColor : settings.textColor
    // Invert label over the light/dark bar fill once the fill reaches the middle where the number sits
    readonly property color labelColor: charging || percent <= settings.lowPercent || percent < 50
        ? settings.textColor : (theme.dark ? "#14161F" : "#FFFFFF")

    implicitWidth: shown ? barRow.implicitWidth + 2 : 0
    implicitHeight: shown ? settings.bodyHeight + 8 : 0
    visible: shown

    Accessible.role: Accessible.StaticText
    Accessible.name: monitor.available ? `Battery ${info.percent}%${info.charging ? ", charging" : info.pluggedIn ? ", plugged in" : ""}` : "Battery info not available"

    readonly property string statusText: {
        if (!monitor.available)
            return "Battery info not available"
        if (info.charging)
            return info.timeUnlimited ? "Fully charged" : `Charging · ${info.timeNatural} to full`
        if (info.pluggedIn)
            return percent >= 100 ? "Fully charged" : "Plugged in"
        return info.timeUnknown ? "Discharging" : `${info.timeNatural} remaining`
    }

    readonly property var rows: {
        const out = []
        if (!monitor.available)
            return out
        const add = (label, value) => {
            if (value !== null && value !== undefined && value !== "")
                out.push({ "label": label, "value": value })
        }
        add("Health", info.health === null || info.health === undefined ? null : `${Number(info.health).toFixed(1)}%`)
        add("Capacity", info.capacity ? `${Math.round(info.capacity)} mAh` : null)
        add("Full charge capacity", info.fullCapacity ? `${Math.round(info.fullCapacity)} mAh` : null)
        add("Designed capacity", info.designedCapacity ? `${Math.round(info.designedCapacity)} mAh` : null)
        add("Power", info.rate === null || info.rate === undefined || Math.abs(info.rate) >= 1000 ? null : `${Math.abs(info.rate).toFixed(1)} W`)
        add("Voltage", info.voltage ? `${Number(info.voltage).toFixed(2)} V` : null)
        add("Temperature", info.temperature ? `${Number(info.temperature).toFixed(1)}°C` : null)
        add("Charge cycles", info.cycleCount ? `${info.cycleCount}` : null)
        add("Chemistry", info.chemistry ? info.chemistry : null)
        return out
    }

    property var history: []
    property string screenTimeout: ""
    property string sleepTimeout: ""
    property string hibernateTimeout: ""
    property int screenSecs: 0
    property int sleepSecs: 0
    property int hibernateSecs: 0
    property var timeoutQueue: []
    property string expandedKind: ""
    property var lastReportAt: 0

    Process {
        id: reportProc

        format: "none"
        timeout: 15000
        onFinished: {
            batteryIcon.lastReportAt = Date.now()
            batteryIcon.parseReport()
        }
    }

    Process {
        id: screenProc

        format: "text"
        timeout: 8000
        onFinished: batteryIcon.parseTimeouts("screen", screenProc.output)
    }

    Process {
        id: timeoutProc

        format: "none"
        timeout: 8000
        onFinished: batteryIcon.drainTimeoutQueue()
        onFailed: batteryIcon.drainTimeoutQueue()
    }

    Process {
        id: hibernateProc

        format: "text"
        timeout: 8000
        onFinished: batteryIcon.parseTimeouts("hibernate", hibernateProc.output)
    }

    Process {
        id: sleepProc

        format: "text"
        timeout: 8000
        onFinished: batteryIcon.parseTimeouts("sleep", sleepProc.output)
    }

    // Charge level per hour over the last 24 hours, from the battery report history
    readonly property var graphBars: {
        const bars = []
        const hour = 3600000
        const now = Date.now()
        const end = now - (now % hour)
        let value = history.length > 0 ? history[0].pct : percent
        let at = 0
        for (let b = 23; b >= 0; b--) {
            const bucketEnd = end - b * hour + hour
            while (at < history.length && history[at].time < bucketEnd) {
                value = history[at].pct
                at++
            }
            bars.push({ "pct": value, "current": b === 0 })
        }
        return bars
    }

    function refreshReports() {
        const now = Date.now()
        if (now - lastReportAt > 300000 && !reportProc.running) {
            reportProc.command = ["powercfg", "/batteryreport", "/output", batteryIcon.reportPath]
            reportProc.run()
        }
        screenProc.command = ["powercfg", "/query", "SCHEME_CURRENT", "SUB_VIDEO", "VIDEOIDLE"]
        screenProc.run()
        sleepProc.command = ["powercfg", "/query", "SCHEME_CURRENT", "SUB_SLEEP", "STANDBYIDLE"]
        sleepProc.run()
        hibernateProc.command = ["powercfg", "/query", "SCHEME_CURRENT", "SUB_SLEEP", "HIBERNATEIDLE"]
        hibernateProc.run()
    }

    readonly property string reportPath: FileStore.resolve("%TEMP%") + "/yasb-battery-report.html"

    function parseReport() {
        const html = FileStore.read(reportPath)
        if (!html)
            return
        const start = html.indexOf("Recent usage")
        if (start < 0)
            return
        const next = html.indexOf("<h2>", start + 10)
        const section = html.substring(start, next > 0 ? next : undefined)
        const rowRe = /<span class="date">([^<]*)<\/span><span class="time">([^<]*)<\/span>[\s\S]*?<td class="percent">\s*(\d+)\s*%/g
        const out = []
        let match
        let lastDate = ""
        while ((match = rowRe.exec(section)) !== null) {
            const date = match[1].trim() || lastDate
            if (match[1].trim() !== "")
                lastDate = match[1].trim()
            const time = Date.parse(`${date} ${match[2].trim()}`)
            if (!isNaN(time))
                out.push({ "time": time, "pct": parseInt(match[3], 10) })
        }
        if (out.length > 0)
            history = out
    }

    function parseTimeouts(kind: string, text: string) {
        if (!text)
            return
        const isAc = !!(info && info.pluggedIn)
        const picked = isAc ? text.match(/Current AC Power Setting Index:\s*0x([0-9a-f]+)/i) : text.match(/Current DC Power Setting Index:\s*0x([0-9a-f]+)/i)
        let hexVal = (picked && picked[1]) ? picked[1] : ""
        if (!hexVal) {
            const allHex = text.match(/:\s*0x([0-9a-f]+)/gi)
            if (allHex && allHex.length >= 2) {
                const raw = isAc ? allHex[allHex.length - 2] : allHex[allHex.length - 1]
                const m = raw.match(/0x([0-9a-f]+)/i)
                if (m && m[1])
                    hexVal = m[1]
            }
        }
        if (!hexVal)
            return
        const secs = parseInt(hexVal, 16)
        const label = batteryIcon.formatSecs(secs)
        if (kind === "screen") {
            screenSecs = secs
            screenTimeout = label
        } else if (kind === "sleep") {
            sleepSecs = secs
            sleepTimeout = label
        } else {
            hibernateSecs = secs
            hibernateTimeout = label
        }
    }

    function formatSecs(secs: int): string {
        return secs === 0 ? "Never" : secs < 3600 ? `${Math.round(secs / 60)} min` : `${(secs / 3600).toFixed(secs % 3600 === 0 ? 0 : 1)} hr`
    }

    readonly property var timeoutPresets: [0, 60, 120, 180, 300, 600, 900, 1200, 1800, 2700, 3600, 7200, 10800, 14400, 18000]

    function drainTimeoutQueue() {
        if (timeoutQueue.length > 0) {
            const next = timeoutQueue.shift()
            runTimeoutCommand(next[0], next[1])
            return
        }
        refreshReports()
    }

    function runTimeoutCommand(kind: string, secs: int) {
        const setting = kind === "screen" ? ["SUB_VIDEO", "VIDEOIDLE"] : kind === "sleep" ? ["SUB_SLEEP", "STANDBYIDLE"] : ["SUB_SLEEP", "HIBERNATEIDLE"]
        timeoutProc.command = ["cmd", "/c", `powercfg /setacvalueindex SCHEME_CURRENT ${setting[0]} ${setting[1]} ${secs} && powercfg /setdcvalueindex SCHEME_CURRENT ${setting[0]} ${setting[1]} ${secs} && powercfg /setactive SCHEME_CURRENT`]
        timeoutProc.run()
    }

    function setTimeoutValue(kind: string, secs: int) {
        const label = batteryIcon.formatSecs(secs)
        if (kind === "screen") {
            screenSecs = secs
            screenTimeout = label
        } else if (kind === "sleep") {
            sleepSecs = secs
            sleepTimeout = label
        } else {
            hibernateSecs = secs
            hibernateTimeout = label
        }
        if (timeoutProc.running) {
            timeoutQueue = timeoutQueue.filter(e => e[0] !== kind).concat([[kind, secs]])
            return
        }
        runTimeoutCommand(kind, secs)
    }

    function togglePopup() {
        if (popup.visible) {
            popup.close()
        } else {
            batteryIcon.refreshReports()
            popup.place(batteryIcon, batteryIcon.bar.edge, batteryIcon.settings.popupGap, "center")
            popup.open()
        }
    }

    Component.onDestruction: popup.hide()

    Connections {
        target: batteryIcon.Window.window

        function onVisibleChanged() {
            if (!batteryIcon.Window.window?.visible)
                popup.hide()
        }
        function onXChanged() {
            if (popup.visible)
                popup.place(batteryIcon, batteryIcon.bar.edge, batteryIcon.settings.popupGap, "center")
        }
        function onYChanged() {
            if (popup.visible)
                popup.place(batteryIcon, batteryIcon.bar.edge, batteryIcon.settings.popupGap, "center")
        }
    }

    BatteryMonitor {
        id: monitor

        updateInterval: 5000
    }

    Row {
        id: barRow

        anchors.left: parent.left
        anchors.leftMargin: 1
        anchors.verticalCenter: parent.verticalCenter
        spacing: 2

        Item {
            anchors.verticalCenter: parent.verticalCenter
            width: batteryIcon.settings.bodyWidth + 3
            height: batteryIcon.settings.bodyHeight

            // Body outline
            Rectangle {
                id: body

                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                width: batteryIcon.settings.bodyWidth
                height: batteryIcon.settings.bodyHeight
                radius: 5
                color: "transparent"
                border.width: 1.5
                border.color: batteryIcon.settings.outlineColor

                // Charge fill, growing from the left
                Rectangle {
                    anchors.left: parent.left
                    anchors.leftMargin: 2
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(0, (parent.width - 4) * batteryIcon.percent / 100)
                    height: parent.height - 4
                    radius: 3
                    color: batteryIcon.fillColor

                    Behavior on width {
                        NumberAnimation { duration: 300; easing.type: Easing.OutCubic }
                    }
                }

                // Percent centered inside the body
                Label {
                    anchors.centerIn: parent
                    height: batteryIcon.settings.bodyHeight - 4
                    verticalAlignment: Text.AlignVCenter
                    horizontalAlignment: Text.AlignHCenter
                    text: batteryIcon.percent
                    color: batteryIcon.labelColor
                    font.pixelSize: Math.round(batteryIcon.settings.bodyHeight * 0.68)
                    font.weight: 700
                }
            }

            // Terminal nub on the left, joined to the body
            Rectangle {
                anchors.right: body.left
                anchors.rightMargin: -1
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(2.5, batteryIcon.settings.bodyHeight * 0.18)
                height: batteryIcon.settings.bodyHeight * 0.44
                radius: width / 2
                color: batteryIcon.settings.outlineColor
            }
        }

        // Charging indicator outside on the right of the battery body (static to avoid continuous 120Hz bar repaints)
        Label {
            anchors.verticalCenter: parent.verticalCenter
            visible: batteryIcon.charging
            width: Math.round(batteryIcon.settings.chargingFont.pixelSize * 0.65)
            height: batteryIcon.settings.bodyHeight
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            text: batteryIcon.settings.chargingGlyph
            color: batteryIcon.settings.textColor
            font: batteryIcon.settings.chargingFont
            opacity: 0.92
        }
    }

    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton
        onClicked: batteryIcon.togglePopup()
    }

    BackdropPopup {
        id: popup

        width: 320
        height: popupColumn.implicitHeight + 36
        anchor: batteryIcon
        theme: batteryIcon.theme
        font.family: batteryIcon.settings.popupFont.family
        font.pixelSize: batteryIcon.settings.popupFont.pixelSize
        font.weight: batteryIcon.settings.popupFont.weight
        font.variableAxes: batteryIcon.settings.popupFont.variableAxes
        backdropItem: surface

        property real reveal: 0

        enter: NumberAnimation { target: popup; property: "reveal"; to: 1; duration: batteryIcon.settings.popupOpenDuration; easing.type: Easing.OutCubic }
        exit: NumberAnimation { target: popup; property: "reveal"; to: 0; duration: batteryIcon.settings.popupCloseDuration; easing.type: Easing.OutCubic }
        onVisibleChanged: {
            if (!visible) {
                reveal = 0
                batteryIcon.expandedKind = ""
            }
        }
        onHeightChanged: {
            if (visible)
                popup.place(batteryIcon, batteryIcon.bar.edge, batteryIcon.settings.popupGap, "center")
        }

        Rectangle {
            id: surface

            anchors.fill: parent
            radius: batteryIcon.settings.popupRadius
            color: batteryIcon.settings.popupColor
            border.width: 1
            border.color: batteryIcon.settings.popupBorderColor
            opacity: popup.reveal
            scale: 0.96 + popup.reveal * 0.04
            transformOrigin: batteryIcon.bar.edge === "bottom" ? Item.Bottom : Item.Top

            Column {
                id: popupColumn

                anchors.fill: parent
                anchors.margins: 18
                spacing: 14

                Row {
                    spacing: 8

                    Label {
                        anchors.verticalCenter: parent.verticalCenter
                        text: monitor.available ? `${batteryIcon.percent}%` : "—"
                        color: batteryIcon.settings.textColor
                        font: batteryIcon.settings.popupBigFont
                    }

                    Label {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: batteryIcon.charging
                        text: batteryIcon.settings.chargingGlyph
                        color: batteryIcon.settings.successColor
                        font: batteryIcon.settings.boltFont
                    }
                }

                Label {
                    text: batteryIcon.statusText
                    color: batteryIcon.settings.secondaryTextColor
                    font: batteryIcon.settings.popupSmallFont
                }

                Rectangle {
                    visible: batteryIcon.history.length > 0
                    width: popupColumn.width
                    height: 96
                    radius: 14
                    color: Qt.alpha(batteryIcon.settings.textColor, 0.06)

                    Row {
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 24
                        spacing: 3

                        Repeater {
                            model: batteryIcon.graphBars

                            delegate: Item {
                                required property var modelData

                                width: 7
                                height: 56

                                Rectangle {
                                    anchors.bottom: parent.bottom
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    height: Math.max(2, modelData.pct / 100 * 56)
                                    radius: 2
                                    color: modelData.current ? batteryIcon.settings.accentColor : Qt.alpha(batteryIcon.settings.successColor, 0.75)
                                }
                            }
                        }
                    }

                    Label {
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 7
                        anchors.left: parent.left
                        anchors.leftMargin: 12
                        text: "24h ago"
                        color: batteryIcon.settings.secondaryTextColor
                        font.pixelSize: 10
                    }

                    Label {
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 7
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        text: "Now"
                        color: batteryIcon.settings.secondaryTextColor
                        font.pixelSize: 10
                    }
                }

                Rectangle {
                    width: parent.width
                    height: 1
                    color: Qt.alpha(batteryIcon.settings.textColor, 0.08)
                }

                Repeater {
                    model: batteryIcon.rows

                    delegate: Item {
                        required property var modelData

                        width: popupColumn.width
                        height: rowLabel.implicitHeight

                        Label {
                            id: rowLabel

                            anchors.left: parent.left
                            text: modelData.label
                            color: batteryIcon.settings.secondaryTextColor
                            font: batteryIcon.settings.popupSmallFont
                        }

                        Label {
                            anchors.right: parent.right
                            text: modelData.value
                            color: batteryIcon.settings.textColor
                            font: batteryIcon.settings.popupSmallFont
                        }
                    }
                }

                Rectangle {
                    width: parent.width
                    height: 1
                    color: Qt.alpha(batteryIcon.settings.textColor, 0.08)
                }

                Label {
                    visible: batteryIcon.screenTimeout !== "" || batteryIcon.sleepTimeout !== "" || batteryIcon.hibernateTimeout !== ""
                    text: "SCREEN AND SLEEP"
                    color: batteryIcon.settings.secondaryTextColor
                    font.pixelSize: 11
                    font.weight: 600
                    font.letterSpacing: 1.2
                }

                TimeoutRow {
                    kind: "screen"
                    label: "Turn off screen after"
                    value: batteryIcon.screenTimeout
                    secs: batteryIcon.screenSecs
                }

                TimeoutRow {
                    kind: "sleep"
                    label: "Make device sleep after"
                    value: batteryIcon.sleepTimeout
                    secs: batteryIcon.sleepSecs
                }

                TimeoutRow {
                    kind: "hibernate"
                    label: "Hibernate after"
                    value: batteryIcon.hibernateTimeout
                    secs: batteryIcon.hibernateSecs
                }

                Row {
                    spacing: 6

                    Label {
                        text: "More power and battery settings"
                        color: batteryIcon.settings.accentColor
                        font: batteryIcon.settings.popupSmallFont
                    }

                    Label {
                        anchors.verticalCenter: parent.verticalCenter
                        text: batteryIcon.settings.openGlyph
                        color: batteryIcon.settings.accentColor
                        font: batteryIcon.settings.openFont
                    }

                    TapHandler {
                        cursorShape: Qt.PointingHandCursor
                        onTapped: {
                            popup.close()
                            Qt.openUrlExternally("ms-settings:batterysaver")
                        }
                    }
                }
            }
        }
    }
}
