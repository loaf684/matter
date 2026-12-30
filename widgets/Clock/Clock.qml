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

        property string format: theme.clockFormat !== undefined ? theme.clockFormat : "HH:mm  ddd, d MMM"
        property string alternateFormat: "HH:mm  dddd, d MMMM yyyy"
        property string locale: ""
        property string holidayCountry: "" // "" = auto-detect from Windows Region (ISO 3166-1 alpha-2, e.g. "ID", "US", "JP")
        property var timeZones: []
        property bool showWeekNumbers: theme.clockShowWeekNumbers !== undefined ? theme.clockShowWeekNumbers : false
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

    // Offline Indonesian national holidays (libur nasional) and joint leave (cuti bersama), SKB 3 Menteri 2026 & 2027.
    // Used only when the detected/configured country is "ID"; every other country automatically fetches
    // its own public holidays from Nager.Date (200+ countries) + Google Calendar's public holiday iCal feeds.
    // Value: [name, joint] where joint is 1 for joint leave / cuti bersama
    readonly property var builtinIdHolidays: ({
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
    // Google Calendar public holiday calendar slugs for countries whose slug differs from lowercase ISO code;
    // any country not listed here automatically falls back to `en.<iso_lower>` (which Google supports for ~180+ countries)
    readonly property var googleHolidaySlugs: ({
        AR: "argentinian", AT: "austrian", AU: "australian", BE: "belgian",
        BG: "bulgarian", BR: "brazilian", CA: "canadian", CN: "china",
        CZ: "czech", DE: "german", DK: "danish", ES: "spain",
        FI: "finnish", FR: "french", GB: "uk", GR: "greek",
        HK: "hong_kong", HU: "hungarian", ID: "indonesian", IE: "irish",
        IN: "indian", IT: "italian", JP: "japanese", KR: "south_korea",
        LT: "lithuanian", LV: "latvian", MX: "mexican", MY: "malaysia",
        NL: "dutch", NO: "norwegian", NZ: "new_zealand", PH: "philippines",
        PL: "polish", PT: "portuguese", RO: "romanian", RU: "russian",
        SA: "saudiarabian", SE: "swedish", SG: "singapore", SK: "slovak",
        TR: "turkish", TW: "taiwan", UA: "ukrainian", US: "usa",
        VN: "vietnamese", ZA: "sa"
    })

    // Active ISO 3166-1 alpha-2 country code (auto-detected from Windows Region or overridden via settings.holidayCountry)
    property string holidayCountryCode: ""
    property var holidays: ({})
    property var holidayYearsFetched: ({})

    function localeFallbackCountry(): string {
        const locName = String((clock.settings.locale ? Qt.locale(clock.settings.locale) : Qt.locale()).name || "")
        const parts = locName.split(/[_-]/)
        if (parts.length >= 2 && /^[A-Za-z]{2}$/.test(parts[1]))
            return parts[1].toUpperCase()
        return "US"
    }

    function applyHolidayCountry(rawCode: string) {
        const cc = String(rawCode || "").trim().toUpperCase()
        const resolved = /^[A-Z]{2}$/.test(cc) ? cc : localeFallbackCountry()
        if (holidayCountryCode === resolved && Object.keys(holidayYearsFetched).length > 0)
            return
        holidayCountryCode = resolved
        if (resolved === "ID") {
            const copy = {}
            for (const key in builtinIdHolidays)
                copy[key] = builtinIdHolidays[key]
            holidays = copy
            holidayYearsFetched = { "ID:2026": true, "ID:2027": true }
        } else {
            holidays = ({})
            holidayYearsFetched = ({})
        }
        fetchGoogleHolidays(resolved, false)
        const y = new Date().getFullYear()
        ensureHolidayYear(y)
        ensureHolidayYear(y + 1)
        if (resolved === "ID")
            ensureHolidayYear(y + 2)
    }

    function detectHolidayCountry() {
        const explicit = String(settings.holidayCountry || "").trim().toUpperCase()
        if (/^[A-Z]{2}$/.test(explicit)) {
            applyHolidayCountry(explicit)
            return
        }
        // Windows Region ("Country or region") stays accurate even when Windows UI language is English (en-US)
        geoRegionProc.command = ["reg.exe", "query", "HKCU\\Control Panel\\International\\Geo", "/v", "Name"]
        geoRegionProc.run()
    }

    function fetchTanggalMerahYear(year: int) {
        const k = `ID:${year}`
        if (holidayYearsFetched[k])
            return
        holidayYearsFetched[k] = true
        const xhr = new XMLHttpRequest()
        xhr.open("GET", `https://tanggalmerah.upset.dev/api/holidays?year=${year}`)
        xhr.onreadystatechange = () => {
            if (xhr.readyState !== XMLHttpRequest.DONE || !clock || clock.holidayCountryCode !== "ID")
                return
            if (xhr.status !== 200) {
                delete clock.holidayYearsFetched[k]
                return
            }
            try {
                const parsed = JSON.parse(xhr.responseText)
                if (!parsed.success || !clock)
                    return
                const merged = Object.assign({}, clock.holidays)
                for (const item of parsed.data) {
                    if (!(item.date in clock.builtinIdHolidays))
                        merged[item.date] = [item.name, item.type === "leave" ? 1 : 0]
                }
                clock.holidays = merged
            } catch (e) {
            }
        }
        xhr.send()
    }

    // Worldwide public holidays via Nager.Date (200+ countries, ISO 3166-1 alpha-2, no API key)
    function fetchNagerYear(cc: string, year: int) {
        const k = `${cc}:${year}`
        if (holidayYearsFetched[k])
            return
        holidayYearsFetched[k] = true
        const xhr = new XMLHttpRequest()
        xhr.open("GET", `https://date.nager.at/api/v3/PublicHolidays/${year}/${cc}`)
        xhr.onreadystatechange = () => {
            if (xhr.readyState !== XMLHttpRequest.DONE || !clock || clock.holidayCountryCode !== cc)
                return
            if (xhr.status !== 200) {
                if (xhr.status !== 404 && xhr.status !== 204)
                    delete clock.holidayYearsFetched[k]
                return
            }
            try {
                const list = JSON.parse(xhr.responseText)
                if (!Array.isArray(list) || !clock)
                    return
                const locLang = String((clock.settings.locale ? Qt.locale(clock.settings.locale) : Qt.locale()).name || "").toLowerCase()
                const preferEnglish = locLang.startsWith("en_") || locLang === "en"
                const merged = Object.assign({}, clock.holidays)
                for (const item of list) {
                    if (!item || !item.date)
                        continue
                    const types = Array.isArray(item.types) ? item.types : []
                    if (types.length > 0 && types.indexOf("Public") < 0 && types.indexOf("Bank") < 0 && types.indexOf("National") < 0)
                        continue
                    const label = preferEnglish
                        ? String(item.name || item.localName || "").trim()
                        : String(item.localName || item.name || "").trim()
                    if (!label)
                        continue
                    const isRegional = item.global === false ? 1 : 0
                    if (!merged[item.date] || (merged[item.date][1] === 1 && isRegional === 0))
                        merged[item.date] = [label, isRegional]
                }
                clock.holidays = merged
            } catch (e) {
            }
        }
        xhr.send()
    }

    function ensureHolidayYear(year: int) {
        const cc = holidayCountryCode
        if (!cc)
            return
        if (cc === "ID")
            fetchTanggalMerahYear(year)
        else
            fetchNagerYear(cc, year)
    }

    // Google Calendar's public holidays iCal feed for any country (also covers countries Nager.Date lacks,
    // such as MY, IN, TH, AE, SA, TW, and filters out non-holiday "Observance" entries)
    function fetchGoogleHolidays(cc: string, fallbackIsoOnly: bool) {
        if (!cc)
            return
        const mapped = googleHolidaySlugs[cc] || ""
        const slug = (!fallbackIsoOnly && mapped !== "") ? mapped : cc.toLowerCase()
        const xhr = new XMLHttpRequest()
        xhr.open("GET", `https://calendar.google.com/calendar/ical/en.${slug}%23holiday@group.v.calendar.google.com/public/basic.ics`)
        xhr.onreadystatechange = () => {
            if (xhr.readyState !== XMLHttpRequest.DONE || !clock || clock.holidayCountryCode !== cc)
                return
            if (xhr.status !== 200) {
                if (!fallbackIsoOnly && mapped !== "" && mapped !== cc.toLowerCase())
                    clock.fetchGoogleHolidays(cc, true)
                return
            }
            const merged = Object.assign({}, clock.holidays)
            let evDate = null
            let evSummary = ""
            let evDesc = ""
            const lines = xhr.responseText.replace(/\r?\n[ \t]/g, "").split(/\r?\n/)
            for (let i = 0; i < lines.length; i++) {
                const line = lines[i].trim()
                if (line === "BEGIN:VEVENT") {
                    evDate = null
                    evSummary = ""
                    evDesc = ""
                } else if (line.startsWith("DTSTART")) {
                    const value = line.slice(line.lastIndexOf(":") + 1)
                    evDate = value.length === 8 ? `${value.slice(0, 4)}-${value.slice(4, 6)}-${value.slice(6, 8)}` : null
                } else if (line.startsWith("SUMMARY:")) {
                    evSummary = line.slice(8).replace(/\\,/g, ",").trim()
                } else if (line.startsWith("DESCRIPTION:")) {
                    evDesc = line.slice(12).trim()
                } else if (line === "END:VEVENT") {
                    if (evDate && evSummary) {
                        const isObservance = /^Observance\b/i.test(evDesc)
                        const isJoint = /Joint Holiday|Cuti Bersama/i.test(evSummary)
                        if (!isObservance || isJoint) {
                            let name = evSummary
                                .replace(/^Joint Holiday (?:for |after )/i, "")
                                .replace(/ Joint Holiday$/i, "")
                                .replace(/ \(tentative\)$/i, "")
                                .trim()
                            if (name && !/Ramadan Start|New Year's Eve/i.test(name)) {
                                const joint = isJoint ? 1 : 0
                                if (!merged[evDate])
                                    merged[evDate] = [name, joint]
                            }
                        }
                    }
                    evDate = null
                    evSummary = ""
                    evDesc = ""
                }
            }
            clock.holidays = merged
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
    readonly property bool barWidgetShown: theme.isBarWidgetVisible ? theme.isBarWidgetVisible("Clock") : true
    visible: barWidgetShown
    readonly property Settings settings: Settings {
        theme: clock.theme
        onLocaleChanged: clock.refresh()
        onHolidayCountryChanged: clock.detectHolidayCountry()
    }

    property bool showAlternate: false
    property int timeZoneIndex: 0

    readonly property string activeFormat: showAlternate ? settings.alternateFormat : settings.format
    readonly property string timeZone: settings.timeZones.length > 0
        ? settings.timeZones[timeZoneIndex % settings.timeZones.length] : ""
    readonly property string edge: bar.edge

    function nextTick(): int {
        const time = new Date()
        const rem = activeFormat.includes("s")
            ? 1000 - time.getMilliseconds()
            : 60000 - time.getSeconds() * 1000 - time.getMilliseconds()
        return Math.max(25, rem + 25)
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

    function adjustTimer(deltaSec: int) {
        timerEditing = false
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

    // Alarm sound on timeout: timer-ring.ps1 loops a Windows alarm wav directly
    // via YASB Process (CREATE_NO_WINDOW) so stopRing() kills it immediately
    property bool timerRinging: false

    function widgetFile(name: string): string {
        const url = Qt.resolvedUrl(name).toString()
        return decodeURIComponent(url.replace(/^file:\/{2,3}/, "").replace(/\//g, "\\"))
    }

    function ringTimer() {
        const script = widgetFile("timer-ring.ps1")
        if (script === "" || timerRing.running)
            return
        timerRinging = true
        timerRing.command = ["powershell", "-NoProfile", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass", "-File", script]
        timerRing.run()
    }

    function stopRing() {
        if (!timerRinging && !timerRing.running)
            return
        timerRinging = false
        if (timerRing.running)
            timerRing.kill()
    }

    function alertTimerTimeout() {
        ringTimer()
        calendar.close()
        placeTimerPopup()
        timerPopup.open()
    }

    function toggleTimerRunning() {
        timerEditing = false
        timerEditDirty = false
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
        timerEditing = false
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
        detectHolidayCountry()
    }
    onActiveFormatChanged: refresh()
    onTimeZoneChanged: refresh()
    Component.onDestruction: { clock.stopRing(); calendar.hide(); timerPopup.hide() }

    Process {
        id: geoRegionProc

        format: "text"
        timeout: 4000
        onFinished: {
            const raw = String(geoRegionProc.output || geoRegionProc.data || "")
            const m = raw.match(/\bName\s+REG_SZ\s+([A-Za-z]{2})\b/i)
            clock.applyHolidayCountry(m ? m[1] : "")
        }
        onFailed: clock.applyHolidayCountry("")
    }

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
        onFailed: clock.timerRinging = false
    }

    Timer {
        id: timerTick

        interval: 250
        running: clock.timerRunning
        repeat: true
        onTriggered: {
            const next = Math.max(0, Math.ceil((clock.timerEndMs - Date.now()) / 1000))
            if (next === clock.timerRemainingSec)
                return
            clock.timerRemainingSec = next
            if (next === 0) {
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
        height: popupContent.implicitHeight + 22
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
        onHeightChanged: {
            if (visible)
                clock.placePopup()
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
                            readonly property date cellDate: new Date(model.year, model.month, model.day)
                            readonly property bool today: calendar.isToday(cellDate)
                            readonly property var holiday: clock.holidayOf(cellDate)
                            readonly property bool selected: clock.selectedDate !== null && clock.dateKey(clock.selectedDate) === clock.dateKey(cellDate)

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
                                visible: !day.today && !day.selected && clock.hoverDate !== null && clock.dateKey(clock.hoverDate) === clock.dateKey(day.cellDate)
                                z: -1
                            }

                            MouseArea {
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: clock.selectedDate = day.cellDate
                                onEntered: clock.hoverDate = day.cellDate
                                onExited: if (clock.hoverDate && clock.dateKey(clock.hoverDate) === clock.dateKey(day.cellDate))
                                    clock.hoverDate = null
                            }
                        }
                    }
                }

                // Subtle footer divider matching the header
                Rectangle {
                    Layout.fillWidth: true
                    Layout.leftMargin: -16
                    Layout.rightMargin: -16
                    Layout.topMargin: -2
                    implicitHeight: 1
                    color: clock.settings.popupDividerColor
                }

                Text {
                    Layout.fillWidth: true
                    Layout.topMargin: -1
                    Layout.minimumHeight: 16
                    wrapMode: Text.Wrap
                    verticalAlignment: Text.AlignVCenter
                    text: {
                        const date = clock.hoverDate ?? clock.selectedDate ?? calendar.today
                        if (!date)
                            return ""
                        const infos = clock.holidays[clock.dateKey(date)]
                        if (!infos)
                            return date.toLocaleDateString(calendar.locale, "ddd, d MMM yyyy")
                        const suffix = infos[1]
                            ? (clock.holidayCountryCode === "ID" ? " (cuti bersama)" : " (regional / joint leave)")
                            : ""
                        return `${infos[0]}${suffix}`
                    }
                    color: {
                        const date = clock.hoverDate ?? clock.selectedDate ?? calendar.today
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
                clock.timerWheelAccum = 0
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
                        Layout.preferredWidth: 136
                        Layout.preferredHeight: 48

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
                                clock.timerEditing = false
                                clock.timerEditDirty = false
                            }
                            onTextEdited: clock.timerEditDirty = true
                            Keys.onReturnPressed: clock.applyTimerEdit()
                            Keys.onEnterPressed: clock.applyTimerEdit()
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
