pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Yasb
import Yasb.Bar
import Yasb.Common
import Yasb.Themes

Label {
    id: clock

    component Settings: QtObject {
        required property Theme theme

        property string format: "HH:mm  ddd, d MMM"
        property string alternateFormat: "HH:mm  dddd, d MMMM yyyy"
        property string locale: ""
        property var timeZones: []
        property bool showWeekNumbers: false
        // The clock's text takes the bar's font, each part unless set here
        property font font
        property color accentColor: theme.colors.accent
        // Today's number in the calendar, on the accent colour
        property color todayTextColor: theme.colors.textOnAccent
        // The popup: the theme's, unless set here
        property color popupColor: theme.popup.background
        property color popupBorderColor: theme.popup.border
        property color popupTextColor: theme.colors.text
        property real popupRadius: theme.popup.radius
        property real popupGap: theme.popup.gap
        // Text in the popup: the theme's font family, in this widget's sizes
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
        property int popupOpenDuration: theme.popup.openDuration
        property int popupCloseDuration: theme.popup.closeDuration
        property font popupTitleFont
        popupTitleFont.family: theme.popup.font.family
        popupTitleFont.pixelSize: 16
        popupTitleFont.weight: 750
        popupTitleFont.variableAxes: theme.popup.font.variableAxes
        // The arrows that change the month, the weekday names and the week numbers
        property font arrowFont
        arrowFont.family: theme.iconFontFamily
        arrowFont.pixelSize: 16 + theme.iconSizeAdjust
        property color hoverColor: theme.colors.hover
        property font weekdayFont
        weekdayFont.family: theme.popup.font.family
        weekdayFont.pixelSize: 11
        weekdayFont.weight: 650
        weekdayFont.variableAxes: theme.popup.font.variableAxes
        property font weekNumberFont
        weekNumberFont.family: theme.popup.font.family
        weekNumberFont.pixelSize: 11
        weekNumberFont.weight: theme.popup.font.weight
        weekNumberFont.variableAxes: theme.popup.font.variableAxes
        property color popupDividerColor: theme.colors.divider
    }

    // Indonesian national holidays (libur nasional) and joint leave (cuti bersama), SKB 3 Menteri 2026 & 2027
    // Built in as the offline fallback; newer years sync in below from the
    // TanggalMerah API and Google's Indonesian holidays feed
    // Value: [name, joint] where joint is 1 for cuti bersama
    readonly property var builtinHolidays: ({
        "2026-01-01": ["Tahun Baru Masehi", 0], "2026-01-16": ["Isra Mikraj Nabi Muhammad SAW", 0],
        "2026-02-16": ["Tahun Baru Imlek 2577 Kongzili", 1], "2026-02-17": ["Tahun Baru Imlek 2577 Kongzili", 0],
        "2026-03-18": ["Hari Suci Nyepi (Tahun Baru Saka 1948)", 1], "2026-03-19": ["Hari Suci Nyepi (Tahun Baru Saka 1948)", 0],
        "2026-03-20": ["Idulfitri 1447 Hijriah", 1], "2026-03-21": ["Idulfitri 1447 Hijriah", 0],
        "2026-03-22": ["Idulfitri 1447 Hijriah", 0], "2026-03-23": ["Idulfitri 1447 Hijriah", 1],
        "2026-03-24": ["Idulfitri 1447 Hijriah", 1],
        "2026-04-03": ["Wafat Yesus Kristus", 0], "2026-04-05": ["Kebangkitan Yesus Kristus (Paskah)", 0],
        "2026-05-01": ["Hari Buruh Internasional", 0], "2026-05-14": ["Kenaikan Yesus Kristus", 0],
        "2026-05-15": ["Kenaikan Yesus Kristus", 1], "2026-05-27": ["Iduladha 1447 Hijriah", 0],
        "2026-05-28": ["Iduladha 1447 Hijriah", 1], "2026-05-31": ["Hari Raya Waisak 2570 BE", 0],
        "2026-06-01": ["Hari Lahir Pancasila", 0], "2026-06-16": ["Tahun Baru Islam 1448 Hijriah", 0],
        "2026-08-17": ["Proklamasi Kemerdekaan", 0], "2026-08-25": ["Maulid Nabi Muhammad SAW", 0],
        "2026-12-24": ["Kelahiran Yesus Kristus (Natal)", 1], "2026-12-25": ["Kelahiran Yesus Kristus (Natal)", 0],
        "2027-01-01": ["Tahun Baru Masehi", 0], "2027-01-05": ["Isra Mikraj Nabi Muhammad SAW 1448 Hijriah", 0],
        "2027-02-05": ["Tahun Baru Imlek 2578 Kongzili", 1], "2027-02-06": ["Tahun Baru Imlek 2578 Kongzili", 0],
        "2027-03-08": ["Hari Suci Nyepi (Tahun Baru Saka 1949)", 0],
        "2027-03-09": ["Idulfitri 1448 Hijriah", 1], "2027-03-10": ["Idulfitri 1448 Hijriah", 0],
        "2027-03-11": ["Idulfitri 1448 Hijriah", 0], "2027-03-12": ["Idulfitri 1448 Hijriah", 1],
        "2027-03-15": ["Idulfitri 1448 Hijriah", 1],
        "2027-03-25": ["Wafat Yesus Kristus", 1], "2027-03-26": ["Wafat Yesus Kristus", 0],
        "2027-03-28": ["Kebangkitan Yesus Kristus (Paskah)", 0],
        "2027-05-01": ["Hari Buruh Internasional", 0], "2027-05-06": ["Kenaikan Yesus Kristus", 0],
        "2027-05-17": ["Iduladha 1448 Hijriah", 0], "2027-05-18": ["Iduladha 1448 Hijriah", 1],
        "2027-05-19": ["Hari Raya Waisak 2571 BE", 1], "2027-05-20": ["Hari Raya Waisak 2571 BE", 0],
        "2027-06-01": ["Hari Lahir Pancasila", 0], "2027-06-06": ["Tahun Baru Islam 1449 Hijriah", 0],
        "2027-08-15": ["Maulid Nabi Muhammad SAW", 0], "2027-08-17": ["Proklamasi Kemerdekaan", 0],
        "2027-12-24": ["Kelahiran Yesus Kristus (Natal)", 1], "2027-12-25": ["Kelahiran Yesus Kristus (Natal)", 0],
        "2027-12-26": ["Isra Mikraj Nabi Muhammad SAW 1449 Hijriah", 0]
    })
    // Live map: the built-in dates above, plus whatever the sync feeds add
    property var holidays: {
        const copy = {}
        for (const key in builtinHolidays)
            copy[key] = builtinHolidays[key]
        return copy
    }
    property var holidayYearsFetched: ({ 2026: true, 2027: true })

    function fetchTanggalMerahYear(year: int) {
        if (holidayYearsFetched[year])
            return
        holidayYearsFetched[year] = true
        const xhr = new XMLHttpRequest()
        xhr.open("GET", `https://tanggalmerah.upset.dev/api/holidays?year=${year}`)
        xhr.onreadystatechange = () => {
            if (xhr.readyState !== XMLHttpRequest.DONE || !clock)
                return
            if (xhr.status !== 200) {
                delete clock.holidayYearsFetched[year]
                return
            }
            try {
                const parsed = JSON.parse(xhr.responseText)
                if (!parsed.success || !clock)
                    return
                const merged = Object.assign({}, clock.holidays)
                for (const item of parsed.data) {
                    if (!(item.date in clock.builtinHolidays))
                        merged[item.date] = [item.name, item.type === "leave" ? 1 : 0]
                }
                clock.holidays = merged
            } catch (e) {
            }
        }
        xhr.send()
    }

    function ensureHolidayYear(year: int) {
        fetchTanggalMerahYear(year)
    }

    // Google's Indonesian holidays feed: a rolling window that always
    // covers the coming year, Joint Holiday entries become cuti bersama
    function fetchGoogleHolidays() {
        const xhr = new XMLHttpRequest()
        xhr.open("GET", "https://calendar.google.com/calendar/ical/en.indonesian%23holiday@group.v.calendar.google.com/public/basic.ics")
        xhr.onreadystatechange = () => {
            if (xhr.readyState !== XMLHttpRequest.DONE || xhr.status !== 200 || !clock)
                return
            const merged = Object.assign({}, clock.holidays)
            let date = null
            for (const rawLine of xhr.responseText.replace(/\r?\n[ \t]/g, "").split(/\r?\n/)) {
                const line = rawLine.trim()
                if (line.startsWith("DTSTART")) {
                    const value = line.slice(line.lastIndexOf(":") + 1)
                    date = value.length === 8 ? `${value.slice(0, 4)}-${value.slice(4, 6)}-${value.slice(6, 8)}` : null
                } else if (date && line.startsWith("SUMMARY:")) {
                    let name = line.slice(8).trim()
                    if (!/Ramadan Start|New Year's Eve/.test(name)) {
                        const joint = name.includes("Joint Holiday") ? 1 : 0
                        name = name.replace(/^Joint Holiday (?:for |after )/, "").replace(/ Joint Holiday$/, "").replace(/ \(tentative\)$/, "").trim()
                        if (name && !merged[date])
                            merged[date] = [name, joint]
                    }
                    date = null
                } else if (line === "END:VEVENT") {
                    date = null
                }
            }
            holidays = merged
        }
        xhr.send()
    }

    property var selectedDate: null
    property var hoverDate: null

    function dateKey(date: date): string {
        const month = `${date.getMonth() + 1}`.padStart(2, "0")
        const day = `${date.getDate()}`.padStart(2, "0")
        return `${date.getFullYear()}-${month}-${day}`
    }

    function holidayOf(date: date): var {
        return holidays[dateKey(date)] ?? null
    }

    required property BarBase bar
    readonly property Theme theme: bar.theme
    readonly property Settings settings: Settings {
        theme: clock.theme
        onLocaleChanged: clock.refresh()
    }

    property bool showAlternate: false
    property int timeZoneIndex: 0

    readonly property string activeFormat: showAlternate ? settings.alternateFormat : settings.format
    readonly property string timeZone: settings.timeZones.length > 0
        ? settings.timeZones[timeZoneIndex % settings.timeZones.length] : ""
    readonly property bool dark: theme.dark
    readonly property string edge: bar.edge

    function nextTick(): int {
        const time = new Date()
        if (activeFormat.includes("s"))
            return 1000 - time.getMilliseconds()
        return 60000 - time.getSeconds() * 1000 - time.getMilliseconds()
    }

    function refresh() {
        text = zones.format(timeZone, activeFormat, settings.locale)
        if (timerRunning)
            text += "  ·  " + formatDuration(timerRemainingSec)
        else if (timerFinished)
            text += "  ·  0:00"
        tick.interval = nextTick()
        tick.restart()
    }

    function toggleFormat() {
        showAlternate = !showAlternate
    }

    function nextTimeZone() {
        if (settings.timeZones.length > 1)
            timeZoneIndex = (timeZoneIndex + 1) % settings.timeZones.length
    }

    function toggleCalendar() {
        if (calendar.visible) {
            calendar.close()
            return
        }
        const [year, month, day] = zones.format(timeZone, "yyyy-M-d", "C").split("-").map(Number)
        calendar.today = new Date(year, month - 1, day)
        calendar.month = calendar.today.getMonth()
        calendar.year = calendar.today.getFullYear()
        placePopup()
        timerPopup.close()
        calendar.open()
    }

    function placePopup() {
        calendar.place(clock, edge, settings.popupGap, "center")
    }

    // Countdown timer: opened with a right-click on the clock, keeps
    // running while its popup is closed, and shows in the bar text
    property int timerPresetSec: 300
    property int timerRemainingSec: 300
    property bool timerRunning: false
    property bool timerFinished: false
    property real timerEndMs: 0
    property real timerWheelAccum: 0

    function formatDuration(sec: int): string {
        const total = Math.max(0, sec)
        return `${Math.floor(total / 60)}:${`${total % 60}`.padStart(2, "0")}`
    }

    function setTimerPreset(sec: int) {
        stopRing()
        timerPresetSec = sec
        timerRemainingSec = sec
        timerFinished = false
        timerRunning = false
        timerEditing = false
        timerEditDirty = false
        refresh()
    }

    property bool timerEditing: false
    property bool timerEditDirty: false
    // Set only by Enter/Return in the time field: closing the popup (focus
    // loss) must discard an uncommitted edit instead of resetting the timer
    property bool timerEditCommitted: false

    function adjustTimer(deltaSec: int) {
        timerEditDirty = false
        if (timerRunning) {
            timerEndMs = Math.max(Date.now() + 1000, timerEndMs + deltaSec * 1000)
            timerRemainingSec = Math.ceil((timerEndMs - Date.now()) / 1000)
        } else {
            stopRing()
            timerFinished = false
            timerRemainingSec = Math.max(0, timerRemainingSec + deltaSec)
            timerPresetSec = timerRemainingSec
        }
        refresh()
    }

    function timerWheelStepSec(event: var): int {
        return (event.modifiers & Qt.ShiftModifier) ? 300 : 60
    }

    function timerWheelAdjust(dy: int, stepSec: int) {
        if (timerEditing || dy === 0)
            return
        timerWheelAccum += dy
        while (timerWheelAccum >= 120) {
            adjustTimer(stepSec)
            timerWheelAccum -= 120
        }
        while (timerWheelAccum <= -120) {
            adjustTimer(-stepSec)
            timerWheelAccum += 120
        }
    }

    function applyTimerEdit() {
        timerEditDirty = false
        const parts = timerEditField.text.trim().split(":")
        let total = 0
        if (parts.length === 2)
            total = (parseInt(parts[0]) || 0) * 60 + (parseInt(parts[1]) || 0)
        else if (parts[0] !== "")
            total = parseInt(parts[0]) || 0
        timerEditing = false
        if (total > 0)
            setTimerPreset(total)
    }

    // Alarm sound on timeout: timer-ring.ps1 loops a Windows alarm wav through
    // the wscript launcher (no console window); stopRing ends it by PID file
    property bool timerRinging: false

    function widgetFile(name: string): string {
        const url = Qt.resolvedUrl(name).toString()
        return decodeURIComponent(url.replace(/^file:\/{2,3}/, "").replace(/\//g, "\\"))
    }

    function ringTimer() {
        const script = widgetFile("timer-ring.ps1")
        const launcher = widgetFile("timer-ring.vbs")
        if (script === "" || launcher === "" || timerRing.running)
            return
        timerRinging = true
        timerRing.command = ["wscript", "//B", launcher, script]
        timerRing.run()
    }

    function stopRing() {
        if (!timerRinging)
            return
        timerRinging = false
        const script = widgetFile("timer-ring.ps1")
        const launcher = widgetFile("timer-ring.vbs")
        if (script === "" || launcher === "" || timerRingStop.running)
            return
        timerRingStop.command = ["wscript", "//B", launcher, script, "-Stop"]
        timerRingStop.run()
    }

    function alertTimerTimeout() {
        ringTimer()
        calendar.close()
        placeTimerPopup()
        timerPopup.open()
    }

    function toggleTimerRunning() {
        if (timerRunning) {
            timerRemainingSec = Math.max(0, Math.ceil((timerEndMs - Date.now()) / 1000))
            timerRunning = false
        } else {
            stopRing()
            if (timerRemainingSec <= 0)
                timerRemainingSec = timerPresetSec > 0 ? timerPresetSec : 300
            timerFinished = false
            timerEndMs = Date.now() + timerRemainingSec * 1000
            timerRunning = true
        }
        refresh()
    }

    function resetTimer() {
        stopRing()
        timerEditDirty = false
        timerRunning = false
        timerFinished = false
        timerRemainingSec = timerPresetSec
        refresh()
    }

    function toggleTimerPopup() {
        if (timerPopup.visible) {
            timerPopup.close()
            return
        }
        calendar.close()
        placeTimerPopup()
        timerPopup.open()
    }

    function placeTimerPopup() {
        timerPopup.place(clock, edge, settings.popupGap, "center")
    }

    // The theme's text colour, and the bar's font with the parts settings.font sets
    color: clock.settings.popupTextColor
    font: clock.settings.font
    verticalAlignment: Text.AlignVCenter

    Component.onCompleted: {
        refresh()
        fetchGoogleHolidays()
        const year = new Date().getFullYear()
        ensureHolidayYear(year)
        ensureHolidayYear(year + 1)
        ensureHolidayYear(year + 2)
    }
    onActiveFormatChanged: refresh()
    onTimeZoneChanged: refresh()
    Component.onDestruction: { clock.stopRing(); calendar.hide(); timerPopup.hide() }

    TimeZones {
        id: zones
    }

    Timer {
        id: tick

        onTriggered: clock.refresh()
    }

    Process {
        id: timerRing

        format: "none"
        // The ring loop ends by itself after 12 plays (~50s); this only bounds it
        timeout: 90000
        onFinished: clock.timerRinging = false
    }

    Process {
        id: timerRingStop

        format: "none"
        timeout: 10000
    }

    Timer {
        id: timerTick

        interval: 250
        running: clock.timerRunning
        repeat: true
        onTriggered: {
            clock.timerRemainingSec = Math.max(0, Math.ceil((clock.timerEndMs - Date.now()) / 1000))
            if (clock.timerRemainingSec === 0) {
                clock.timerRunning = false
                clock.timerFinished = true
                clock.alertTimerTimeout()
            }
            clock.refresh()
        }
    }

    Connections {
        target: clock.Window.window
        function onVisibleChanged() {
            if (!clock.Window.window?.visible) {
                calendar.hide()
                timerPopup.hide()
            }
        }
        function onXChanged() {
            if (calendar.visible) clock.placePopup()
            if (timerPopup.visible) clock.placeTimerPopup()
        }
        function onYChanged() {
            if (calendar.visible) clock.placePopup()
            if (timerPopup.visible) clock.placeTimerPopup()
        }
    }

    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
        onClicked: mouse => {
            if (mouse.button === Qt.LeftButton)
                clock.toggleCalendar()
            else if (mouse.button === Qt.MiddleButton)
                clock.nextTimeZone()
            else
                clock.toggleTimerPopup()
        }
        onDoubleClicked: mouse => {
            if (mouse.button === Qt.LeftButton)
                clock.toggleFormat()
        }
    }

    BackdropPopup {
        id: calendar
        property real reveal: 0
        property date today: new Date()
        property int month: today.getMonth()
        property int year: today.getFullYear()

        readonly property var locale: clock.settings.locale ? Qt.locale(clock.settings.locale) : Qt.locale()

        function showMonth(offset: int) {
            const shown = new Date(year, month + offset, 1)
            month = shown.getMonth()
            year = shown.getFullYear()
            clock.ensureHolidayYear(year)
        }

        function isToday(date: date): bool {
            return date.getFullYear() === today.getFullYear()
                && date.getMonth() === today.getMonth()
                && date.getDate() === today.getDate()
        }

        objectName: "calendar"
        title: "Calendar"
        // Fixed to the calendar grid width: the footer text below must wrap
        // inside it instead of stretching the popup (and the whole grid)
        width: 7 * 34 + (clock.settings.showWeekNumbers ? 26 : 0) + 32
        height: popupContent.implicitHeight + 24
        anchor: clock
        font: clock.settings.popupFont
        theme: clock.theme
        backdropItem: surface
        enter: NumberAnimation { target: calendar; property: "reveal"; to: 1; duration: clock.settings.popupOpenDuration; easing.type: Easing.OutCubic }
        exit: NumberAnimation { target: calendar; property: "reveal"; to: 0; duration: clock.settings.popupCloseDuration; easing.type: Easing.InCubic }
        onVisibleChanged: {
            if (!visible) {
                reveal = 0
                clock.hoverDate = null
                clock.selectedDate = null
            }
        }

        Rectangle {
            id: surface
            anchors.fill: parent
            radius: clock.settings.popupRadius
            color: clock.settings.popupColor
            border.width: 1
            border.color: clock.settings.popupBorderColor
            opacity: calendar.reveal
            scale: 0.85 + calendar.reveal * 0.15
            transformOrigin: clock.edge === "bottom" ? Item.Bottom : Item.Top

            ColumnLayout {
                id: popupContent
                x: 16
                y: 12
                width: calendar.width - 32
                spacing: 8

                RowLayout {
                    Text {
                        objectName: "title"
                        Layout.fillWidth: true
                        text: `${calendar.locale.standaloneMonthName(calendar.month)} ${calendar.year}`
                        font: clock.settings.popupTitleFont
                        color: clock.settings.popupTextColor
                    }

                    Repeater {
                        model: [{ label: clock.theme.icons.chevronLeft, offset: -1 }, { label: clock.theme.icons.chevronRight, offset: 1 }]

                        delegate: Rectangle {
                            id: monthBtn

                            required property var modelData

                            Layout.preferredWidth: 26
                            Layout.preferredHeight: 26
                            radius: 8
                            color: monthArrowHover.containsMouse ? clock.settings.hoverColor : "transparent"

                            Behavior on color {
                                ColorAnimation { duration: 120; easing.type: Easing.OutCubic }
                            }

                            Text {
                                anchors.centerIn: parent
                                text: monthBtn.modelData.label
                                color: monthArrowHover.containsMouse ? clock.settings.popupTextColor : Qt.alpha(clock.settings.popupTextColor, 0.78)
                                font: clock.settings.arrowFont
                            }

                            MouseArea {
                                id: monthArrowHover

                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: calendar.showMonth(monthBtn.modelData.offset)
                            }
                        }
                    }
                }

                // The header's bottom line, across the whole calendar
                Rectangle {
                    Layout.fillWidth: true
                    Layout.leftMargin: -16
                    Layout.rightMargin: -16
                    Layout.topMargin: 2
                    implicitHeight: 1
                    color: clock.settings.popupDividerColor
                }

                GridLayout {
                    columns: clock.settings.showWeekNumbers ? 2 : 1
                    columnSpacing: 4
                    rowSpacing: 4

                    Item {
                        visible: clock.settings.showWeekNumbers
                    }

                    DayOfWeekRow {
                        Layout.fillWidth: true
                        locale: calendar.locale

                        delegate: Text {
                            required property string shortName

                            text: shortName
                            color: clock.settings.popupTextColor
                            opacity: 0.6
                            font: clock.settings.weekdayFont
                            horizontalAlignment: Text.AlignHCenter
                        }
                    }

                    WeekNumberColumn {
                        visible: clock.settings.showWeekNumbers
                        Layout.fillHeight: true
                        month: calendar.month
                        year: calendar.year
                        locale: calendar.locale

                        delegate: Text {
                            required property int weekNumber

                            text: weekNumber
                            color: clock.settings.popupTextColor
                            opacity: 0.5
                            font: clock.settings.weekNumberFont
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                        }
                    }

                    MonthGrid {
                        id: grid

                        Layout.preferredWidth: 7 * 34
                        Layout.preferredHeight: 6 * 30
                        month: calendar.month
                        year: calendar.year
                        locale: calendar.locale

                        delegate: Text {
                            id: day

                            required property var model
                            readonly property bool today: calendar.isToday(model.date)
                            readonly property var holiday: clock.holidayOf(model.date)
                            readonly property bool selected: clock.selectedDate !== null && clock.dateKey(clock.selectedDate) === clock.dateKey(model.date)

                            text: model.day
                            color: today ? clock.settings.todayTextColor : holiday ? (holiday[1] ? "#FFA940" : "#FF5F57") : clock.settings.popupTextColor
                            opacity: model.month === grid.month ? 1 : 0.35
                            font.family: clock.settings.popupSmallFont.family
                            font.pixelSize: clock.settings.popupSmallFont.pixelSize
                            font.weight: today || holiday ? 800 : clock.settings.popupSmallFont.weight
                            font.variableAxes: clock.settings.popupSmallFont.variableAxes
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter

                            Rectangle {
                                anchors.centerIn: parent
                                width: 26
                                height: 26
                                radius: 13
                                color: clock.settings.accentColor
                                visible: day.today
                                z: -1
                            }

                            Rectangle {
                                anchors.centerIn: parent
                                width: 26
                                height: 26
                                radius: 13
                                color: "transparent"
                                border.width: 2
                                border.color: clock.settings.accentColor
                                visible: day.selected && !day.today
                                z: -1
                            }

                            Rectangle {
                                anchors.centerIn: parent
                                width: 24
                                height: 24
                                radius: 12
                                color: Qt.alpha(clock.settings.accentColor, 0.12)
                                visible: !day.today && !day.selected && clock.hoverDate !== null && clock.dateKey(clock.hoverDate) === clock.dateKey(model.date)
                                z: -1
                            }

                            MouseArea {
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: clock.selectedDate = model.date
                                onEntered: clock.hoverDate = model.date
                                onExited: clock.hoverDate = null
                            }
                        }
                    }
                }

                Text {
                    Layout.fillWidth: true
                    // Always reserve two lines so the popup height is stable
                    // and the text never sits on/clips past the bottom edge
                    Layout.minimumHeight: 32
                    wrapMode: Text.Wrap
                    text: {
                        const date = clock.hoverDate ?? clock.selectedDate
                        if (!date)
                            return ""
                        const dateText = date.toLocaleDateString(calendar.locale, "ddd, d MMM yyyy")
                        const infos = clock.holidays[clock.dateKey(date)]
                        return infos ? `${dateText} — ${infos[0]}${infos[1] ? " (cuti bersama)" : ""}` : dateText
                    }
                    color: {
                        const date = clock.hoverDate ?? clock.selectedDate
                        const infos = date ? clock.holidays[clock.dateKey(date)] : null
                        return infos ? (infos[1] ? "#FFA940" : "#FF5F57") : clock.settings.popupTextColor
                    }
                    opacity: 0.85
                    font: clock.settings.popupSmallFont
                }
            }
        }
    }
    BackdropPopup {
        id: timerPopup
        property real reveal: 0

        objectName: "timer"
        title: "Timer"
        width: 7 * 34 + 32
        height: timerContent.implicitHeight + 24
        anchor: clock
        font: clock.settings.popupFont
        theme: clock.theme
        backdropItem: timerSurface
        enter: NumberAnimation { target: timerPopup; property: "reveal"; to: 1; duration: clock.settings.popupOpenDuration; easing.type: Easing.OutCubic }
        exit: NumberAnimation { target: timerPopup; property: "reveal"; to: 0; duration: clock.settings.popupCloseDuration; easing.type: Easing.InCubic }
        onVisibleChanged: {
            if (!visible) {
                reveal = 0
                clock.timerEditing = false
                clock.timerEditDirty = false
            }
            if (!visible) {
                // Dismissing the popup silences a finished timer's alarm
                if (clock.timerFinished)
                    clock.stopRing()
            }
        }

        Rectangle {
            id: timerSurface
            anchors.fill: parent
            radius: clock.settings.popupRadius
            color: clock.settings.popupColor
            border.width: 1
            border.color: clock.settings.popupBorderColor
            opacity: timerPopup.reveal
            scale: 0.85 + timerPopup.reveal * 0.15
            transformOrigin: clock.edge === "bottom" ? Item.Bottom : Item.Top

            ColumnLayout {
                id: timerContent
                x: 16
                y: 12
                width: timerPopup.width - 32
                spacing: 10

                // Mouse wheel adjusts the duration anywhere in the popup,
                // same ±60s step as the chevrons (Shift = ±5 minutes);
                // deltas accumulate so smooth trackpad scrolling steps
                // once per notch-worth instead of firing per micro-event
                WheelHandler {
                    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                    onWheel: event => {
                        const dy = event.angleDelta.y !== 0 ? event.angleDelta.y : event.pixelDelta.y * 2
                        clock.timerWheelAdjust(dy, clock.timerWheelStepSec(event))
                        event.accepted = true
                    }
                }

                RowLayout {
                    Text {
                        Layout.fillWidth: true
                        text: "Timer"
                        font: clock.settings.popupTitleFont
                        color: clock.settings.popupTextColor
                    }

                    Text {
                        text: clock.timerRunning ? "Running" : clock.timerFinished ? "Done" : ""
                        color: clock.settings.popupTextColor
                        opacity: 0.6
                        font: clock.settings.popupSmallFont
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.leftMargin: -16
                    Layout.rightMargin: -16
                    Layout.topMargin: 2
                    implicitHeight: 1
                    color: clock.settings.popupDividerColor
                }

                RowLayout {
                    Layout.alignment: Qt.AlignHCenter
                    spacing: 12

                    ColumnLayout {
                        Layout.alignment: Qt.AlignVCenter
                        spacing: 2

                        Rectangle {
                            Layout.preferredWidth: 34
                            Layout.preferredHeight: 22
                            radius: 7
                            color: Qt.alpha(clock.settings.popupTextColor, upHover.containsMouse ? 0.14 : 0.06)

                            Text {
                                anchors.centerIn: parent
                                text: clock.theme.icons.chevronUp
                                color: clock.settings.popupTextColor
                                opacity: 0.85
                                font.family: clock.theme.iconFontFamily
                                font.pixelSize: 15 + clock.theme.iconSizeAdjust
                            }

                            MouseArea {
                                id: upHover
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: clock.adjustTimer(60)
                            }
                        }

                        Rectangle {
                            Layout.preferredWidth: 34
                            Layout.preferredHeight: 22
                            radius: 7
                            color: Qt.alpha(clock.settings.popupTextColor, downHover.containsMouse ? 0.14 : 0.06)

                            Text {
                                anchors.centerIn: parent
                                text: clock.theme.icons.chevronDown
                                color: clock.settings.popupTextColor
                                opacity: 0.85
                                font.family: clock.theme.iconFontFamily
                                font.pixelSize: 15 + clock.theme.iconSizeAdjust
                            }

                            MouseArea {
                                id: downHover
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: clock.adjustTimer(-60)
                            }
                        }
                    }

                    Item {
                        width: 136
                        height: 48

                        WheelHandler {
                            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                            onWheel: event => {
                                const dy = event.angleDelta.y !== 0 ? event.angleDelta.y : event.pixelDelta.y * 2
                                clock.timerWheelAdjust(dy, clock.timerWheelStepSec(event))
                                event.accepted = true
                            }
                        }

                        Text {
                            anchors.centerIn: parent
                            visible: !clock.timerEditing
                            text: clock.formatDuration(clock.timerRemainingSec)
                            color: clock.timerFinished ? "#FF5F57" : clock.settings.popupTextColor
                            font.family: clock.settings.popupFont.family
                            font.pixelSize: 38
                            font.weight: 600

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    clock.timerEditing = true
                                    clock.timerEditCommitted = false
                                    clock.timerEditDirty = false
                                    timerEditField.text = clock.formatDuration(clock.timerRemainingSec)
                                    timerEditField.forceActiveFocus()
                                    timerEditField.selectAll()
                                }
                            }
                        }

                        TextField {
                            id: timerEditField
                            anchors.fill: parent
                            visible: clock.timerEditing
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            selectByMouse: true
                            color: clock.settings.popupTextColor
                            font.family: clock.settings.popupFont.family
                            font.pixelSize: 38
                            font.weight: 600
                            validator: RegularExpressionValidator { regularExpression: /^\d{0,3}(:\d{0,2})?$/ }
                            background: Rectangle { color: "transparent" }
                            onEditingFinished: {
                                if (clock.timerEditCommitted) {
                                    clock.timerEditCommitted = false
                                    clock.applyTimerEdit()
                                } else {
                                    clock.timerEditing = false
                                }
                            }
                            onTextEdited: clock.timerEditDirty = true
                            Keys.onReturnPressed: { clock.timerEditCommitted = true; clock.applyTimerEdit() }
                            Keys.onEnterPressed: { clock.timerEditCommitted = true; clock.applyTimerEdit() }
                            Keys.onEscapePressed: { clock.timerEditing = false; clock.timerEditDirty = false }
                        }
                    }
                }

                GridLayout {
                    Layout.fillWidth: true
                    columns: 4
                    columnSpacing: 6
                    rowSpacing: 6

                    Repeater {
                        model: [60, 300, 600, 900, 1500, 1800, 2700, 3600]

                        delegate: Rectangle {
                            id: presetPill

                            required property var modelData
                            readonly property bool chosen: clock.timerPresetSec === modelData

                            Layout.fillWidth: true
                            implicitHeight: 28
                            radius: 8
                            color: chosen ? clock.settings.accentColor : Qt.alpha(clock.settings.popupTextColor, presetHover.containsMouse ? 0.14 : 0.08)

                            Behavior on color {
                                ColorAnimation { duration: 130; easing.type: Easing.OutCubic }
                            }

                            Text {
                                anchors.centerIn: parent
                                text: presetPill.modelData >= 3600 ? "1h" : `${presetPill.modelData / 60}m`
                                color: presetPill.chosen ? clock.settings.todayTextColor : clock.settings.popupTextColor
                                font.family: clock.settings.popupSmallFont.family
                                font.pixelSize: clock.settings.popupSmallFont.pixelSize
                                font.weight: presetPill.chosen ? 750 : clock.settings.popupSmallFont.weight
                                font.variableAxes: clock.settings.popupSmallFont.variableAxes
                            }

                            MouseArea {
                                id: presetHover

                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: clock.setTimerPreset(presetPill.modelData)
                            }
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 34
                        radius: 10
                        color: startHover.containsMouse ? Qt.lighter(clock.settings.accentColor, 1.08) : clock.settings.accentColor

                        Behavior on color {
                            ColorAnimation { duration: 120; easing.type: Easing.OutCubic }
                        }

                        Text {
                            anchors.centerIn: parent
                            text: clock.timerRunning ? "Pause" : "Start"
                            color: clock.settings.todayTextColor
                            font.family: clock.settings.popupFont.family
                            font.pixelSize: 13
                            font.weight: 600
                        }

                        MouseArea {
                            id: startHover

                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (clock.timerEditDirty && !clock.timerRunning)
                                    clock.applyTimerEdit()
                                else if (clock.timerEditDirty) {
                                    clock.timerEditDirty = false
                                    clock.timerEditing = false
                                }
                                clock.toggleTimerRunning()
                            }
                        }
                    }

                    Rectangle {
                        Layout.preferredWidth: 84
                        implicitHeight: 34
                        radius: 10
                        color: Qt.alpha(clock.settings.popupTextColor, resetHover.containsMouse ? 0.14 : 0.08)

                        Behavior on color {
                            ColorAnimation { duration: 120; easing.type: Easing.OutCubic }
                        }

                        Text {
                            anchors.centerIn: parent
                            text: "Reset"
                            color: clock.settings.popupTextColor
                            font.family: clock.settings.popupSmallFont.family
                            font.pixelSize: clock.settings.popupSmallFont.pixelSize
                        }

                        MouseArea {
                            id: resetHover

                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: clock.resetTimer()
                        }
                    }
                }

                Text {
                    Layout.fillWidth: true
                    Layout.minimumHeight: 16
                    horizontalAlignment: Text.AlignHCenter
                    text: clock.timerFinished ? "Time's up" : ""
                    color: "#FF5F57"
                    font: clock.settings.popupSmallFont
                }
            }
        }
    }
}
