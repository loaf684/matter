pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Yasb
import Yasb.Bar
import Yasb.Common
import Yasb.Themes

Item {
    id: weather

    component Settings: QtObject {
        required property Theme theme

        // "C" or "F" (can also be toggled live in the popup; persisted automatically)
        property string units: "C"
        // Bar display mode: "full" (icon + temp + condition), "compact" (icon + temp), "icon" (icon only)
        property string barMode: "full"
        // Optional manual city override ("" = auto-detect via GPS/Wi-Fi + IP geolocation)
        property string location: ""
        // Refresh interval in milliseconds (default: 15 minutes)
        property int refreshInterval: 900000

        property int iconSize: 16 + theme.iconSizeAdjust
        property color textColor: theme.colors.text
        property font iconFont
        iconFont.family: theme.iconFontFamily
        iconFont.weight: theme.bar.iconFont.weight
        iconFont.variableAxes: theme.bar.iconFont.variableAxes

        property int popupWidth: 356
        property int popupMaxHeight: 680
        property string popupAlignment: "center"
        property color accentColor: theme.colors.accent
        property color textOnAccent: theme.colors.textOnAccent
        property color popupColor: theme.popup.background
        property color popupBorderColor: theme.popup.border
        property color popupTextColor: theme.colors.text
        property color popupSecondaryTextColor: theme.colors.textSecondary
        property color popupTertiaryTextColor: theme.colors.textTertiary
        property color popupCardColor: theme.colors.card
        property color popupCardBorderColor: theme.colors.cardBorder
        property color popupDividerColor: theme.colors.divider
        property color popupHoverColor: theme.colors.hover
        property color popupControlColor: theme.colors.control
        property real popupRadius: theme.popup.radius
        property real popupGap: theme.popup.gap
        property int popupOpenDuration: theme.popup.openDuration
        property int popupCloseDuration: theme.popup.closeDuration

        property font popupTitleFont
        popupTitleFont.family: theme.popup.font.family
        popupTitleFont.pixelSize: 16
        popupTitleFont.weight: 750
        popupTitleFont.variableAxes: theme.popup.font.variableAxes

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
        popupMicroFont.weight: 650
        popupMicroFont.variableAxes: theme.popup.font.variableAxes

        property font popupHeroFont
        popupHeroFont.family: theme.popup.font.family
        popupHeroFont.pixelSize: 42
        popupHeroFont.weight: 750
        popupHeroFont.variableAxes: theme.popup.font.variableAxes
    }

    required property BarBase bar
    readonly property Theme theme: bar.theme
    readonly property Settings settings: Settings {
        theme: weather.theme
    }
    readonly property string edge: bar.edge

    readonly property DataFolder dataStore: DataFolder {}
    readonly property string statePath: dataStore.file("state.json")

    // Persisted user preferences & location mode (synced live with Universal Settings on theme)
    property string unit: theme.weatherUnits !== undefined ? theme.weatherUnits : "C"
    property string barDisplayMode: theme.weatherBarMode !== undefined ? theme.weatherBarMode : "full" // "full" | "compact" | "icon"

    Connections {
        target: weather.theme
        function onWeatherUnitsChanged() {
            if (weather.theme.weatherUnits) {
                if (weather.unit !== weather.theme.weatherUnits)
                    weather.unit = weather.theme.weatherUnits
                weather.saveState()
            }
        }
        function onWeatherBarModeChanged() {
            if (weather.theme.weatherBarMode) {
                if (weather.barDisplayMode !== weather.theme.weatherBarMode)
                    weather.barDisplayMode = weather.theme.weatherBarMode
                weather.saveState()
            }
        }
    }
    property bool _loadingState: false
    property bool isManualLocation: false
    property string locationSource: "Auto"
    property int locationRequestId: 0
    property int activeGeoRequestId: 0
    property bool geoWinProbeFailed: false
    property int weatherReqId: 0
    property int aqiReqId: 0

    // Active resolved location
    property double latitude: NaN
    property double longitude: NaN
    property string locationName: "Locating..."
    property string locationSubtitle: ""

    // Weather state
    property bool loaded: false
    property bool loading: false
    property string errorMessage: ""
    property string updatedTimeText: ""
    property real lastFetchMs: 0

    // Current weather metrics (stored in metric: °C, km/h, hPa, km, mm)
    property real currentTemp: 0
    property real feelsLike: 0
    property int currentCode: 0
    property bool currentIsDay: true
    property int humidity: 0
    property real dewPoint: 0
    property real windSpeed: 0
    property real windGusts: 0
    property int windDirection: 0
    property real pressure: 0
    property real visibilityKm: 10
    property int cloudCover: 0
    property real precipitation: 0
    property real uvIndex: 0
    property real todayHigh: 0
    property real todayLow: 0
    property string sunriseText: "--:--"
    property string sunsetText: "--:--"
    property string daylightDurationText: ""
    property real daylightProgress: -1 // 0..1 during daytime, -1 at night
    property string currentLocalTime: ""

    // Air Quality metrics
    property int usAqi: -1
    property real pm25: -1
    property real pm10: -1

    // Forecast models
    property var hourlyItems: []
    property var dailyItems: []
    property real weekMinTemp: 0
    property real weekMaxTemp: 30
    property string hourlySummary: ""

    // Location search state
    property bool searchOpen: false
    property var searchResults: []
    property int searchRequestId: 0

    // Formatting helpers
    function formatTemp(tempC: real): string {
        if (isNaN(tempC))
            return "--"
        const val = unit === "F" ? (tempC * 9 / 5 + 32) : tempC
        return `${Math.round(val)}°`
    }

    function formatSpeed(kmh: real): string {
        if (isNaN(kmh))
            return "--"
        return unit === "F" ? `${Math.round(kmh * 0.621371)} mph` : `${Math.round(kmh)} km/h`
    }

    function formatVisibility(km: real): string {
        if (isNaN(km))
            return "--"
        if (unit === "F") {
            const mi = km * 0.621371
            return mi >= 10 ? `${Math.round(mi)} mi` : `${mi.toFixed(1)} mi`
        }
        return km >= 10 ? `${Math.round(km)} km` : `${km.toFixed(1)} km`
    }

    function windCompass(deg: int): string {
        const dirs = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        return dirs[Math.round((((deg % 360) + 360) % 360) / 45) % 8]
    }

    function uvCategory(uv: real): var {
        if (uv < 3)
            return { label: "Low", color: "#4ADE80" }
        if (uv < 6)
            return { label: "Moderate", color: "#FACC15" }
        if (uv < 8)
            return { label: "High", color: "#FB923C" }
        if (uv < 11)
            return { label: "Very High", color: "#F87171" }
        return { label: "Extreme", color: "#C084FC" }
    }

    function aqiCategory(aqi: int): var {
        if (aqi < 0)
            return { label: "Unavailable", color: settings.popupTertiaryTextColor }
        if (aqi <= 50)
            return { label: "Good", color: "#4ADE80" }
        if (aqi <= 100)
            return { label: "Moderate", color: "#FACC15" }
        if (aqi <= 150)
            return { label: "Sensitive", color: "#FB923C" }
        if (aqi <= 200)
            return { label: "Unhealthy", color: "#F87171" }
        if (aqi <= 300)
            return { label: "Very Unhealthy", color: "#C084FC" }
        return { label: "Hazardous", color: "#EF4444" }
    }

    function pressureLevel(hpa: real): string {
        if (hpa < 1005)
            return "Low"
        if (hpa > 1022)
            return "High"
        return "Steady"
    }

    function wmoInfo(code: int, isDay: bool): var {
        const ic = theme.icons
        if (code === 0)
            return {
                label: isDay ? "Clear Sky" : "Clear Night",
                glyph: isDay ? ic.weatherClearDay : ic.weatherClearNight,
                color: isDay ? "#FBBF24" : "#A5B4FC"
            }
        if (code === 1)
            return {
                label: isDay ? "Mainly Clear" : "Mostly Clear",
                glyph: isDay ? ic.weatherClearDay : ic.weatherClearNight,
                color: isDay ? "#FBBF24" : "#A5B4FC"
            }
        if (code === 2)
            return {
                label: "Partly Cloudy",
                glyph: isDay ? ic.weatherPartlyCloudyDay : ic.weatherPartlyCloudyNight,
                color: isDay ? "#FCD34D" : "#CBD5E1"
            }
        if (code === 3)
            return { label: "Overcast", glyph: ic.weatherCloudy, color: "#CBD5E1" }
        if (code === 45 || code === 48)
            return { label: code === 48 ? "Rime Fog" : "Foggy", glyph: ic.weatherFog, color: "#94A3B8" }
        if (code === 51 || code === 53 || code === 55)
            return {
                label: code === 51 ? "Light Drizzle" : code === 53 ? "Drizzle" : "Dense Drizzle",
                glyph: ic.weatherDrizzle,
                color: "#7DD3FC"
            }
        if (code === 56 || code === 57)
            return { label: "Freezing Drizzle", glyph: ic.weatherDrizzle, color: "#93C5FD" }
        if (code === 61 || code === 63)
            return { label: code === 61 ? "Light Rain" : "Moderate Rain", glyph: ic.weatherRain, color: "#60A5FA" }
        if (code === 65)
            return { label: "Heavy Rain", glyph: ic.weatherHeavyRain, color: "#3B82F6" }
        if (code === 66 || code === 67)
            return { label: "Freezing Rain", glyph: ic.weatherRain, color: "#93C5FD" }
        if (code === 71 || code === 73 || code === 75 || code === 77)
            return {
                label: code === 75 ? "Heavy Snow" : code === 77 ? "Snow Grains" : "Snowfall",
                glyph: ic.weatherSnow,
                color: "#BAE6FD"
            }
        if (code === 80 || code === 81)
            return { label: code === 80 ? "Light Showers" : "Rain Showers", glyph: ic.weatherRain, color: "#60A5FA" }
        if (code === 82)
            return { label: "Heavy Showers", glyph: ic.weatherHeavyRain, color: "#3B82F6" }
        if (code === 85 || code === 86)
            return { label: "Snow Showers", glyph: ic.weatherSnow, color: "#BAE6FD" }
        if (code === 95)
            return { label: "Thunderstorm", glyph: ic.weatherThunder, color: "#A78BFA" }
        if (code === 96 || code === 99)
            return { label: "Thunder & Hail", glyph: ic.weatherThunder, color: "#C084FC" }
        return {
            label: "Cloudy",
            glyph: ic.weatherCloudy,
            color: "#CBD5E1"
        }
    }

    readonly property var currentWmo: wmoInfo(currentCode, currentIsDay)

    function cleanPlaceName(raw: string): string {
        return String(raw || "")
            .replace(/^(?:Kecamatan|Kelurahan|Desa|Kabupaten|Kota|District of|Town of)\s+/i, "")
            .trim()
    }

    function parseIsoMinutes(isoStr: string): int {
        if (!isoStr || isoStr.length < 16)
            return -1
        const hh = parseInt(isoStr.slice(11, 13))
        const mm = parseInt(isoStr.slice(14, 16))
        if (isNaN(hh) || isNaN(mm))
            return -1
        return hh * 60 + mm
    }

    function formatDayName(isoDate: string, idx: int): string {
        if (idx === 0)
            return "Today"
        const parts = String(isoDate || "").split("-").map(Number)
        if (parts.length !== 3)
            return isoDate
        const d = new Date(parts[0], parts[1] - 1, parts[2])
        const names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        return names[d.getDay()]
    }

    // Persistence
    function saveState() {
        if (_loadingState || statePath === "")
            return
        try {
            FileStore.write(statePath, JSON.stringify({
                unit: unit,
                barDisplayMode: barDisplayMode,
                isManualLocation: isManualLocation,
                locationName: locationName,
                locationSubtitle: locationSubtitle,
                locationSource: locationSource,
                latitude: isNaN(latitude) ? null : latitude,
                longitude: isNaN(longitude) ? null : longitude
            }))
        } catch (e) {
        }
    }

    function loadState() {
        _loadingState = true
        try {
            const hasUniversalUnits = theme.weatherUnits !== undefined
            const hasUniversalBarMode = theme.weatherBarMode !== undefined
            const hasSavedUniversal = !!(theme.universalSettingsPath && FileStore.read(theme.universalSettingsPath))
            if (!hasUniversalUnits)
                unit = settings.units === "F" ? "F" : "C"
            if (!hasUniversalBarMode)
                barDisplayMode = (settings.barMode === "icon" || settings.barMode === "compact") ? settings.barMode : "full"
            if (statePath === "")
                return
            const raw = String(FileStore.read(statePath) || "").replace(/^\uFEFF/, "").trim()
            if (!raw)
                return
            const saved = JSON.parse(raw)
            if (typeof saved.latitude === "number" && typeof saved.longitude === "number") {
                latitude = saved.latitude
                longitude = saved.longitude
                if (saved.locationName)
                    locationName = String(saved.locationName)
                if (saved.locationSubtitle)
                    locationSubtitle = String(saved.locationSubtitle)
                if (saved.locationSource)
                    locationSource = String(saved.locationSource)
                isManualLocation = !!saved.isManualLocation
            }
            if (saved.unit === "C" || saved.unit === "F") {
                if (!hasUniversalUnits)
                    unit = saved.unit
                else if (!hasSavedUniversal && theme.setUniversal)
                    theme.setUniversal("weatherUnits", saved.unit)
            }
            if (saved.barDisplayMode === "full" || saved.barDisplayMode === "compact" || saved.barDisplayMode === "icon") {
                if (!hasUniversalBarMode)
                    barDisplayMode = saved.barDisplayMode
                else if (!hasSavedUniversal && theme.setUniversal)
                    theme.setUniversal("weatherBarMode", saved.barDisplayMode)
            }
        } catch (e) {
        } finally {
            _loadingState = false
        }
    }

    // Location detection pipeline:
    // 1. Explicit settings.location or saved manual city
    // 2. Windows Location Platform (GPS / Wi-Fi / Microsoft Geo) -> reverse geocode
    // 3. IP Geolocation fallback (ipwho.is -> ipapi.co)
    function startLocationAndFetch(forceAuto: bool) {
        loading = true
        errorMessage = ""

        if (forceAuto) {
            geoWinProbeFailed = false
            locationRequestId++
            isManualLocation = false
            locationSource = "Auto"
            latitude = NaN
            longitude = NaN
            locationName = "Locating..."
            locationSubtitle = ""
            usAqi = -1
            pm25 = -1
            pm10 = -1
            saveState()
        }

        const cfgCity = String(settings.location || "").trim()
        if (!forceAuto && cfgCity !== "") {
            locationRequestId++
            isManualLocation = true
            locationSource = "Manual"
            geocodeNamedCity(cfgCity, locationRequestId)
            return
        }

        if (!forceAuto && isManualLocation && !isNaN(latitude) && !isNaN(longitude)) {
            if (!locationSource || locationSource.startsWith("Auto"))
                locationSource = "Pinned"
            fetchWeatherForCoords(latitude, longitude)
            return
        }

        // If we have cached auto coordinates, fetch weather immediately for instant UI,
        // while still re-checking Windows Location in the background for movement/accuracy
        if (!isNaN(latitude) && !isNaN(longitude) && !loaded)
            fetchWeatherForCoords(latitude, longitude)

        const reqId = ++locationRequestId
        if (geoWinProbeFailed) {
            handleWindowsLocationMiss(reqId)
            return
        }
        detectWindowsLocation(reqId)
    }

    function hasAccurateAutoFix(): bool {
        return !isNaN(latitude) && !isNaN(longitude)
            && (locationSource === "Auto · GPS/Wi-Fi" || locationSource === "Auto · Location")
    }

    function handleWindowsLocationMiss(reqId: int) {
        if (weather.isManualLocation || reqId !== weather.locationRequestId)
            return
        // Never downgrade an existing accurate GPS/Wi-Fi fix to an inaccurate IP guess
        if (weather.hasAccurateAutoFix()) {
            weather.fetchWeatherForCoords(weather.latitude, weather.longitude)
            return
        }
        weather.detectIpLocation(0, reqId)
    }

    function detectWindowsLocation(reqId: int) {
        activeGeoRequestId = reqId
        if (geoProc.running)
            return
        const ps = "Add-Type -AssemblyName System.Device; "
            + "$w = New-Object System.Device.Location.GeoCoordinateWatcher('High'); "
            + "$w.Start(); "
            + "for ($i=0; $i -lt 18; $i++) { "
            + "  if ($w.Permission -eq 'Denied') { break }; "
            + "  if ($w.Status -eq 'Ready' -and -not $w.Position.Location.IsUnknown -and $w.Position.Location.HorizontalAccuracy -le 5000) { break }; "
            + "  Start-Sleep -Milliseconds 100 "
            + "}; "
            + "if ($w.Status -eq 'Ready' -and -not $w.Position.Location.IsUnknown) { "
            + "  $c = $w.Position.Location; "
            + "  Write-Output ('OK|' + $c.Latitude.ToString([Globalization.CultureInfo]::InvariantCulture) + '|' + $c.Longitude.ToString([Globalization.CultureInfo]::InvariantCulture) + '|' + [Math]::Round($c.HorizontalAccuracy)) "
            + "} else { Write-Output ('FAIL|' + $w.Status + '|' + $w.Permission) }; "
            + "$w.Stop()"
        geoProc.command = ["powershell", "-NoProfile", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass", "-Command", ps]
        geoProc.run()
    }

    function reverseGeocode(lat: real, lon: real, reqId: int) {
        const xhr = new XMLHttpRequest()
        xhr.open("GET", `https://api.bigdatacloud.net/data/reverse-geocode-client?latitude=${lat.toFixed(5)}&longitude=${lon.toFixed(5)}&localityLanguage=en`)
        xhr.onreadystatechange = () => {
            if (xhr.readyState !== XMLHttpRequest.DONE || !weather || reqId !== weather.locationRequestId)
                return
            if (xhr.status !== 200)
                return
            try {
                const d = JSON.parse(xhr.responseText)
                const rawPrimary = d.locality || d.city || d.principalSubdivision || ""
                const primary = cleanPlaceName(rawPrimary) || rawPrimary
                const admin = Array.isArray(d.localityInfo?.administrative) ? d.localityInfo.administrative : []

                // Pick the most helpful secondary context (e.g. City/Regency + Province, or Region + Country)
                let regency = ""
                let province = ""
                for (let i = 0; i < admin.length; i++) {
                    const a = admin[i]
                    if (a.adminLevel === 5 && a.name)
                        regency = cleanPlaceName(a.name)
                    else if (a.adminLevel === 4 && a.name)
                        province = cleanPlaceName(a.name)
                }

                const subParts = []
                if (regency && regency.toLowerCase() !== primary.toLowerCase())
                    subParts.push(regency)
                if (province && province.toLowerCase() !== primary.toLowerCase() && province.toLowerCase() !== regency.toLowerCase())
                    subParts.push(province)
                if (subParts.length === 0 && d.principalSubdivision && d.principalSubdivision.toLowerCase() !== primary.toLowerCase())
                    subParts.push(d.principalSubdivision)
                if (subParts.length < 2 && d.countryName)
                    subParts.push(d.countryName)

                if (primary) {
                    weather.locationName = primary
                    weather.locationSubtitle = subParts.slice(0, 2).join(", ")
                    weather.saveState()
                }
            } catch (e) {
            }
        }
        xhr.send()
    }

    function detectIpLocation(step: int, reqId: int) {
        if (weather.isManualLocation || weather.hasAccurateAutoFix() || reqId !== weather.locationRequestId)
            return
        const providers = [
            "https://get.geojs.io/v1/ip/geo.json",
            "http://ip-api.com/json/?fields=status,country,countryCode,regionName,city,lat,lon",
            "https://ipwho.is/",
            "https://ipinfo.io/json"
        ]
        if (step >= providers.length) {
            loading = false
            if (!loaded)
                errorMessage = "Could not detect location"
            return
        }
        const xhr = new XMLHttpRequest()
        xhr.open("GET", providers[step])
        xhr.onreadystatechange = () => {
            if (xhr.readyState !== XMLHttpRequest.DONE || !weather)
                return
            if (weather.isManualLocation || weather.hasAccurateAutoFix() || reqId !== weather.locationRequestId)
                return
            if (xhr.status !== 200) {
                weather.detectIpLocation(step + 1, reqId)
                return
            }
            try {
                const d = JSON.parse(xhr.responseText)
                if (step === 1 && d.status !== "success") {
                    weather.detectIpLocation(step + 1, reqId)
                    return
                }
                if (step === 2 && d.success === false) {
                    weather.detectIpLocation(step + 1, reqId)
                    return
                }
                let lat = NaN
                let lon = NaN
                let city = ""
                let region = ""
                let country = ""
                if (step === 3 && typeof d.loc === "string") {
                    const parts = d.loc.split(",")
                    lat = parseFloat(parts[0])
                    lon = parseFloat(parts[1])
                    city = String(d.city || "")
                    region = String(d.region || "")
                    country = String(d.country || "")
                } else {
                    lat = parseFloat(d.latitude ?? d.lat)
                    lon = parseFloat(d.longitude ?? d.lon)
                    city = String(d.city || d.regionName || d.region || "")
                    region = String(d.regionName || d.region || "")
                    country = String(d.country || d.country_name || "")
                }
                if (isNaN(lat) || isNaN(lon)) {
                    weather.detectIpLocation(step + 1, reqId)
                    return
                }
                weather.latitude = lat
                weather.longitude = lon
                weather.locationName = city || region || "Current Location"
                const sub = [region, country].filter(s => s && s.toLowerCase() !== weather.locationName.toLowerCase())
                weather.locationSubtitle = sub.slice(0, 2).join(", ")
                weather.locationSource = "Auto · IP"
                weather.saveState()
                weather.fetchWeatherForCoords(lat, lon)
            } catch (e) {
                weather.detectIpLocation(step + 1, reqId)
            }
        }
        xhr.send()
    }

    function geocodeNamedCity(query: string, reqId: int) {
        const xhr = new XMLHttpRequest()
        xhr.open("GET", `https://geocoding-api.open-meteo.com/v1/search?name=${encodeURIComponent(query)}&count=1&language=en&format=json`)
        xhr.onreadystatechange = () => {
            if (xhr.readyState !== XMLHttpRequest.DONE || !weather || reqId !== weather.locationRequestId)
                return
            if (xhr.status === 200) {
                try {
                    const d = JSON.parse(xhr.responseText)
                    if (d.results && d.results.length > 0) {
                        const r = d.results[0]
                        weather.latitude = Number(r.latitude)
                        weather.longitude = Number(r.longitude)
                        weather.locationName = String(r.name || query)
                        weather.locationSubtitle = [r.admin1, r.country].filter(Boolean).join(", ")
                        weather.saveState()
                        weather.fetchWeatherForCoords(weather.latitude, weather.longitude)
                        return
                    }
                } catch (e) {
                }
            }
            weather.loading = false
            if (!weather.loaded)
                weather.errorMessage = `Could not find "${query}"`
        }
        xhr.send()
    }

    function parseCoordinatesInput(raw: string): var {
        const s = String(raw || "").trim()
        if (!s)
            return null
        // Google Maps exact pin (!3dLAT!4dLON)
        let m = s.match(/!3d(-?\d+(?:\.\d+)?)!4d(-?\d+(?:\.\d+)?)/)
        if (m)
            return { lat: parseFloat(m[1]), lon: parseFloat(m[2]) }
        // Google Maps viewport (@LAT,LON)
        m = s.match(/@(-?\d+(?:\.\d+)?),\s*(-?\d+(?:\.\d+)?)/)
        if (m)
            return { lat: parseFloat(m[1]), lon: parseFloat(m[2]) }
        // Raw "lat, lon" or "lat lon"
        m = s.match(/^(-?\d+(?:\.\d+)?)\s*[,\s]\s*(-?\d+(?:\.\d+)?)$/)
        if (m) {
            const lat = parseFloat(m[1])
            const lon = parseFloat(m[2])
            if (lat >= -90 && lat <= 90 && lon >= -180 && lon <= 180)
                return { lat: lat, lon: lon }
        }
        return null
    }

    function searchCities(query: string) {
        const q = String(query || "").trim()
        if (q.length < 2) {
            searchResults = []
            return
        }
        const parsedCoords = parseCoordinatesInput(q)
        if (parsedCoords) {
            searchRequestId++
            searchResults = [{
                name: `Pin exact coordinates`,
                subtitle: `${parsedCoords.lat.toFixed(5)}, ${parsedCoords.lon.toFixed(5)}`,
                lat: parsedCoords.lat,
                lon: parsedCoords.lon,
                needsReverseGeocode: true
            }]
            return
        }
        const reqId = ++searchRequestId
        const xhr = new XMLHttpRequest()
        xhr.open("GET", `https://geocoding-api.open-meteo.com/v1/search?name=${encodeURIComponent(q)}&count=5&language=en&format=json`)
        xhr.onreadystatechange = () => {
            if (xhr.readyState !== XMLHttpRequest.DONE || !weather || reqId !== weather.searchRequestId)
                return
            if (xhr.status !== 200) {
                weather.searchResults = []
                return
            }
            try {
                const d = JSON.parse(xhr.responseText)
                const list = Array.isArray(d.results) ? d.results : []
                weather.searchResults = list.map(r => ({
                    name: String(r.name || ""),
                    subtitle: [r.admin1, r.country].filter(Boolean).join(", "),
                    lat: Number(r.latitude),
                    lon: Number(r.longitude),
                    needsReverseGeocode: false
                }))
            } catch (e) {
                weather.searchResults = []
            }
        }
        xhr.send()
    }

    function selectManualLocation(item: var) {
        const reqId = ++locationRequestId
        isManualLocation = true
        locationSource = item.needsReverseGeocode ? "Pinned · GPS" : "Pinned"
        latitude = item.lat
        longitude = item.lon
        locationName = item.needsReverseGeocode ? `${item.lat.toFixed(4)}, ${item.lon.toFixed(4)}` : item.name
        locationSubtitle = item.needsReverseGeocode ? "Resolving address..." : item.subtitle
        usAqi = -1
        pm25 = -1
        pm10 = -1
        searchOpen = false
        searchResults = []
        searchField.text = ""
        saveState()
        fetchWeatherForCoords(latitude, longitude)
        if (item.needsReverseGeocode)
            reverseGeocode(latitude, longitude, reqId)
    }

    function fetchWeatherForCoords(lat: real, lon: real) {
        if (isNaN(lat) || isNaN(lon))
            return
        const reqId = ++weatherReqId
        loading = true
        errorMessage = ""

        const url = "https://api.open-meteo.com/v1/forecast"
            + `?latitude=${lat.toFixed(4)}&longitude=${lon.toFixed(4)}`
            + "&current=temperature_2m,relative_humidity_2m,apparent_temperature,is_day,precipitation,weather_code,cloud_cover,pressure_msl,wind_speed_10m,wind_direction_10m,wind_gusts_10m"
            + "&hourly=temperature_2m,weather_code,precipitation_probability,is_day,uv_index,visibility,dew_point_2m"
            + "&daily=weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset,uv_index_max,precipitation_probability_max,precipitation_sum,wind_speed_10m_max"
            + "&timezone=auto&forecast_days=7"

        const xhr = new XMLHttpRequest()
        xhr.open("GET", url)
        xhr.onreadystatechange = () => {
            if (xhr.readyState !== XMLHttpRequest.DONE || !weather || reqId !== weather.weatherReqId)
                return
            weather.loading = false
            if (xhr.status !== 200) {
                if (!weather.loaded)
                    weather.errorMessage = "Weather service unavailable"
                return
            }
            try {
                const d = JSON.parse(xhr.responseText)
                const cur = d.current || {}
                weather.currentTemp = Number(cur.temperature_2m ?? 0)
                weather.feelsLike = Number(cur.apparent_temperature ?? weather.currentTemp)
                weather.humidity = Math.round(Number(cur.relative_humidity_2m ?? 0))
                weather.currentIsDay = Number(cur.is_day ?? 1) === 1
                weather.currentCode = Number(cur.weather_code ?? 0)
                weather.cloudCover = Math.round(Number(cur.cloud_cover ?? 0))
                weather.pressure = Math.round(Number(cur.pressure_msl ?? 1013))
                weather.windSpeed = Number(cur.wind_speed_10m ?? 0)
                weather.windGusts = Number(cur.wind_gusts_10m ?? weather.windSpeed)
                weather.windDirection = Math.round(Number(cur.wind_direction_10m ?? 0))
                weather.precipitation = Number(cur.precipitation ?? 0)
                weather.currentLocalTime = String(cur.time || "")

                // Hourly processing (align to current local hour)
                const h = d.hourly || {}
                const hTimes = Array.isArray(h.time) ? h.time : []
                const curHourPrefix = weather.currentLocalTime.slice(0, 13)
                let startIdx = hTimes.findIndex(t => String(t).startsWith(curHourPrefix))
                if (startIdx < 0)
                    startIdx = 0

                if (Array.isArray(h.uv_index) && startIdx < h.uv_index.length)
                    weather.uvIndex = Number(h.uv_index[startIdx] ?? 0)
                if (Array.isArray(h.visibility) && startIdx < h.visibility.length)
                    weather.visibilityKm = Math.max(0, Number(h.visibility[startIdx] ?? 10000) / 1000)
                if (Array.isArray(h.dew_point_2m) && startIdx < h.dew_point_2m.length)
                    weather.dewPoint = Number(h.dew_point_2m[startIdx] ?? 0)

                const nextHours = []
                let maxRainProb = 0
                let firstRainHour = ""
                for (let i = startIdx; i < Math.min(startIdx + 24, hTimes.length); i++) {
                    const iso = String(hTimes[i] || "")
                    const label = i === startIdx ? "Now" : iso.slice(11, 16)
                    const prob = Math.round(Number(h.precipitation_probability?.[i] ?? 0))
                    if (prob > maxRainProb)
                        maxRainProb = prob
                    if (!firstRainHour && i > startIdx && prob >= 40)
                        firstRainHour = label
                    nextHours.push({
                        time: label,
                        temp: Number(h.temperature_2m?.[i] ?? 0),
                        code: Number(h.weather_code?.[i] ?? 0),
                        isDay: Number(h.is_day?.[i] ?? 1) === 1,
                        precipProb: prob
                    })
                }
                weather.hourlyItems = nextHours
                if (weather.precipitation > 0)
                    weather.hourlySummary = `Raining now · ${maxRainProb}% peak`
                else if (firstRainHour !== "")
                    weather.hourlySummary = `Rain likely ~${firstRainHour} (${maxRainProb}%)`
                else if (maxRainProb >= 20)
                    weather.hourlySummary = `Up to ${maxRainProb}% chance of rain`
                else
                    weather.hourlySummary = "Mostly dry next 24h"

                // Daily 7-day forecast + sunrise/sunset
                const dy = d.daily || {}
                const dTimes = Array.isArray(dy.time) ? dy.time : []
                const days = []
                let wMin = 999
                let wMax = -999
                for (let i = 0; i < Math.min(7, dTimes.length); i++) {
                    const lo = Number(dy.temperature_2m_min?.[i] ?? 0)
                    const hi = Number(dy.temperature_2m_max?.[i] ?? 0)
                    if (lo < wMin) wMin = lo
                    if (hi > wMax) wMax = hi
                    days.push({
                        day: weather.formatDayName(dTimes[i], i),
                        code: Number(dy.weather_code?.[i] ?? 0),
                        low: lo,
                        high: hi,
                        precipProb: Math.round(Number(dy.precipitation_probability_max?.[i] ?? 0)),
                        uvMax: Number(dy.uv_index_max?.[i] ?? 0)
                    })
                }
                if (days.length > 0) {
                    weather.todayHigh = days[0].high
                    weather.todayLow = days[0].low
                    weather.weekMinTemp = wMin
                    weather.weekMaxTemp = wMax > wMin ? wMax : wMin + 1
                }
                weather.dailyItems = days

                // Sunrise / sunset & daylight progress
                const srIso = String(dy.sunrise?.[0] || "")
                const ssIso = String(dy.sunset?.[0] || "")
                weather.sunriseText = srIso.length >= 16 ? srIso.slice(11, 16) : "--:--"
                weather.sunsetText = ssIso.length >= 16 ? ssIso.slice(11, 16) : "--:--"
                const srMin = weather.parseIsoMinutes(srIso)
                const ssMin = weather.parseIsoMinutes(ssIso)
                const nowMin = weather.parseIsoMinutes(weather.currentLocalTime)
                if (srMin >= 0 && ssMin > srMin) {
                    const dur = ssMin - srMin
                    weather.daylightDurationText = `${Math.floor(dur / 60)}h ${dur % 60}m`
                    if (nowMin >= srMin && nowMin <= ssMin)
                        weather.daylightProgress = (nowMin - srMin) / dur
                    else
                        weather.daylightProgress = -1
                } else {
                    weather.daylightDurationText = ""
                    weather.daylightProgress = -1
                }

                const now = new Date()
                weather.updatedTimeText = `${String(now.getHours()).padStart(2, "0")}:${String(now.getMinutes()).padStart(2, "0")}`
                weather.lastFetchMs = Date.now()
                weather.loaded = true
                weather.errorMessage = ""
            } catch (e) {
                if (!weather.loaded)
                    weather.errorMessage = "Could not parse weather data"
            }
        }
        xhr.send()

        fetchAqiForCoords(lat, lon)
    }

    function fetchAqiForCoords(lat: real, lon: real) {
        const reqId = ++aqiReqId
        const xhr = new XMLHttpRequest()
        xhr.open("GET", `https://air-quality-api.open-meteo.com/v1/air-quality?latitude=${lat.toFixed(4)}&longitude=${lon.toFixed(4)}&current=us_aqi,pm2_5,pm10&timezone=auto`)
        xhr.onreadystatechange = () => {
            if (xhr.readyState !== XMLHttpRequest.DONE || !weather || reqId !== weather.aqiReqId)
                return
            if (xhr.status !== 200)
                return
            try {
                const d = JSON.parse(xhr.responseText)
                const cur = d.current || {}
                if (cur.us_aqi !== undefined && cur.us_aqi !== null)
                    weather.usAqi = Math.round(Number(cur.us_aqi))
                if (cur.pm2_5 !== undefined && cur.pm2_5 !== null)
                    weather.pm25 = Number(cur.pm2_5)
                if (cur.pm10 !== undefined && cur.pm10 !== null)
                    weather.pm10 = Number(cur.pm10)
            } catch (e) {
            }
        }
        xhr.send()
    }

    function placePopup() {
        popup.place(weather, edge, settings.popupGap, settings.popupAlignment)
    }

    function togglePopup() {
        if (popup.visible) {
            popup.close()
            return
        }
        placePopup()
        popup.open()
        if (!loaded || (Date.now() - lastFetchMs > 600000))
            startLocationAndFetch(false)
    }

    function toggleUnit() {
        const next = unit === "C" ? "F" : "C"
        if (theme.setUniversal)
            theme.setUniversal("weatherUnits", next)
        else
            unit = next
        saveState()
    }

    function cycleBarDisplayMode() {
        const next = barDisplayMode === "full" ? "compact"
            : barDisplayMode === "compact" ? "icon" : "full"
        if (theme.setUniversal)
            theme.setUniversal("weatherBarMode", next)
        else
            barDisplayMode = next
        saveState()
    }

    readonly property bool barWidgetShown: theme.isBarWidgetVisible ? theme.isBarWidgetVisible("Weather") : true
    visible: barWidgetShown
    implicitWidth: barWidgetShown ? (barRow.implicitWidth + 4) : 0
    implicitHeight: barWidgetShown ? Math.max(barRow.implicitHeight, 24) : 0
    activeFocusOnTab: true
    Accessible.role: Accessible.Button
    Accessible.name: loaded
        ? `${locationName}: ${formatTemp(currentTemp)}, ${currentWmo.label}`
        : "Weather"
    Accessible.onPressAction: togglePopup()
    Keys.onReturnPressed: togglePopup()
    Keys.onSpacePressed: togglePopup()

    Component.onCompleted: {
        loadState()
        startLocationAndFetch(false)
    }
    Component.onDestruction: popup.hide()

    Process {
        id: geoProc

        format: "text"
        timeout: 9000
        onFinished: {
            const reqId = weather.activeGeoRequestId
            if (weather.isManualLocation || reqId !== weather.locationRequestId)
                return
            const raw = String(geoProc.output || geoProc.data || "").trim()
            const m = raw.match(/OK\|(-?\d+(?:\.\d+)?)\|(-?\d+(?:\.\d+)?)\|(\d+)/)
            if (m) {
                const lat = parseFloat(m[1])
                const lon = parseFloat(m[2])
                const acc = parseInt(m[3])
                // Only trust Windows Location when it has a real GPS/Wi-Fi/cell fix (<= 5 km);
                // desktop Ethernet fallback reports ~50 km Microsoft IP guess which is often inaccurate
                if (!isNaN(lat) && !isNaN(lon) && acc <= 5000) {
                    weather.geoWinProbeFailed = false
                    weather.latitude = lat
                    weather.longitude = lon
                    weather.locationSource = acc <= 500 ? "Auto · GPS/Wi-Fi" : "Auto · Location"
                    weather.saveState()
                    weather.fetchWeatherForCoords(lat, lon)
                    weather.reverseGeocode(lat, lon, reqId)
                    return
                }
            }
            weather.geoWinProbeFailed = true
            weather.handleWindowsLocationMiss(reqId)
        }
        onFailed: {
            weather.geoWinProbeFailed = true
            weather.handleWindowsLocationMiss(weather.activeGeoRequestId)
        }
    }

    Timer {
        id: refreshTimer

        interval: Math.max(60000, weather.settings.refreshInterval)
        running: true
        repeat: true
        onTriggered: weather.startLocationAndFetch(false)
    }

    Timer {
        id: searchDebounce

        interval: 320
        repeat: false
        onTriggered: weather.searchCities(searchField.text)
    }

    Connections {
        target: weather.Window.window

        function onVisibleChanged() {
            if (!weather.Window.window?.visible)
                popup.hide()
        }
        function onXChanged() {
            if (popup.visible)
                weather.placePopup()
        }
        function onYChanged() {
            if (popup.visible)
                weather.placePopup()
        }
    }

    // ── Bar Icon + Temperature + Current Condition ───────────────────────────
    Row {
        id: barRow

        height: parent.height
        anchors.centerIn: parent
        spacing: 5

        Label {
            anchors.verticalCenter: parent.verticalCenter
            text: weather.loaded ? weather.currentWmo.glyph : weather.theme.icons.weatherPartlyCloudyDay
            color: weather.settings.textColor
            opacity: weather.loaded ? 1.0 : 0.65
            font.family: weather.settings.iconFont.family
            font.pixelSize: weather.settings.iconSize
            font.weight: weather.settings.iconFont.weight
            font.variableAxes: weather.settings.iconFont.variableAxes
            verticalAlignment: Text.AlignVCenter
        }

        Label {
            anchors.verticalCenter: parent.verticalCenter
            visible: weather.barDisplayMode !== "icon" && weather.loaded
            text: weather.formatTemp(weather.currentTemp)
            textFormat: Text.PlainText
            color: weather.settings.textColor
            verticalAlignment: Text.AlignVCenter
        }

        Label {
            anchors.verticalCenter: parent.verticalCenter
            visible: weather.barDisplayMode === "full" && weather.loaded
            text: `· ${weather.currentWmo.label}`
            textFormat: Text.PlainText
            color: weather.settings.textColor
            opacity: 0.85
            verticalAlignment: Text.AlignVCenter
        }
    }

    MouseArea {
        id: barMouse

        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
        onClicked: mouse => {
            if (mouse.button === Qt.LeftButton)
                weather.togglePopup()
            else if (mouse.button === Qt.MiddleButton)
                weather.cycleBarDisplayMode()
            else if (mouse.button === Qt.RightButton) {
                weather.geoWinProbeFailed = false
                weather.startLocationAndFetch(false)
            }
        }
    }

    // Reusable metric tile component for the 3x2 atmospheric details grid
    component MetricCard: Rectangle {
        id: mCard

        required property string glyph
        required property string label
        required property string value
        required property string subtext
        property color badgeColor: "transparent"

        Layout.fillWidth: true
        implicitHeight: 66
        radius: 10
        color: weather.settings.popupCardColor
        border.width: 1
        border.color: weather.settings.popupCardBorderColor

        Column {
            anchors.fill: parent
            anchors.margins: 9
            spacing: 2

            Row {
                spacing: 4

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: mCard.glyph
                    color: weather.settings.popupTertiaryTextColor
                    font.family: weather.theme.iconFontFamily
                    font.pixelSize: 12 + weather.theme.iconSizeAdjust
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: mCard.label
                    color: weather.settings.popupTertiaryTextColor
                    font: weather.settings.popupMicroFont
                }
            }

            Row {
                spacing: 5

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: mCard.value
                    color: weather.settings.popupTextColor
                    font.family: weather.settings.popupFont.family
                    font.pixelSize: 15
                    font.weight: 750
                    font.variableAxes: weather.settings.popupFont.variableAxes
                }

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: mCard.badgeColor !== "transparent"
                    width: 6
                    height: 6
                    radius: 3
                    color: mCard.badgeColor
                }
            }

            Text {
                width: parent.width
                text: mCard.subtext
                color: weather.settings.popupSecondaryTextColor
                font.family: weather.settings.popupMicroFont.family
                font.pixelSize: 11
                font.weight: weather.settings.popupSmallFont.weight
                font.variableAxes: weather.settings.popupMicroFont.variableAxes
                elide: Text.ElideRight
            }
        }
    }

    // ── Detailed Weather Popup ───────────────────────────────────────────────
    BackdropPopup {
        id: popup

        property real reveal: 0

        objectName: "weather"
        title: "Weather"
        width: weather.settings.popupWidth
        height: Math.min(popupScrollContent.implicitHeight + 24, weather.settings.popupMaxHeight)
        anchor: weather
        font: weather.settings.popupFont
        theme: weather.theme
        backdropItem: surface
        enter: NumberAnimation { target: popup; property: "reveal"; to: 1; duration: weather.settings.popupOpenDuration; easing.type: Easing.OutCubic }
        exit: NumberAnimation { target: popup; property: "reveal"; to: 0; duration: weather.settings.popupCloseDuration; easing.type: Easing.InCubic }
        onVisibleChanged: {
            if (!visible) {
                reveal = 0
                weather.searchOpen = false
                weather.searchResults = []
            }
        }
        onHeightChanged: {
            if (visible)
                weather.placePopup()
        }

        Rectangle {
            id: surface

            anchors.fill: parent
            radius: weather.settings.popupRadius
            color: weather.settings.popupColor
            border.width: 1
            border.color: weather.settings.popupBorderColor
            opacity: popup.reveal
            scale: 0.90 + popup.reveal * 0.10
            transformOrigin: weather.edge === "bottom" ? Item.Bottom : Item.Top
            clip: true

            Flickable {
                id: popupFlick

                anchors.fill: parent
                anchors.topMargin: 12
                anchors.bottomMargin: 12
                contentWidth: width
                contentHeight: popupScrollContent.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                interactive: contentHeight > height

                ScrollBar.vertical: ScrollBar {
                    policy: popupFlick.contentHeight > popupFlick.height ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff
                }

                ColumnLayout {
                    id: popupScrollContent

                    x: 16
                    width: popupFlick.width - 32
                    spacing: 10

                    // ── Header: Location + Controls ──────────────────────────
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Item {
                            Layout.fillWidth: true
                            implicitHeight: locCol.implicitHeight

                            Column {
                                id: locCol

                                width: parent.width
                                spacing: 1

                                Row {
                                    spacing: 4
                                    width: parent.width

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: weather.theme.icons.weatherLocation
                                        color: weather.settings.accentColor
                                        font.family: weather.theme.iconFillFontFamily
                                        font.pixelSize: 14 + weather.theme.iconSizeAdjust
                                    }

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: parent.width - 20
                                        text: weather.locationName
                                        color: weather.settings.popupTextColor
                                        font: weather.settings.popupTitleFont
                                        elide: Text.ElideRight
                                    }
                                }

                                Text {
                                    width: parent.width
                                    visible: weather.locationSubtitle !== ""
                                    text: weather.locationSubtitle
                                    color: weather.settings.popupTertiaryTextColor
                                    font: weather.settings.popupMicroFont
                                    elide: Text.ElideRight
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    weather.searchOpen = !weather.searchOpen
                                    if (weather.searchOpen)
                                        searchField.forceActiveFocus()
                                }
                            }
                        }

                        // °C / °F pill
                        Rectangle {
                            Layout.preferredWidth: 34
                            Layout.preferredHeight: 26
                            radius: 8
                            color: unitHover.containsMouse ? weather.settings.popupHoverColor : weather.settings.popupControlColor
                            border.width: 1
                            border.color: weather.settings.popupCardBorderColor

                            Behavior on color {
                                ColorAnimation { duration: 120; easing.type: Easing.OutCubic }
                            }

                            Text {
                                anchors.centerIn: parent
                                text: `°${weather.unit}`
                                color: weather.settings.popupTextColor
                                font: weather.settings.popupMicroFont
                            }

                            MouseArea {
                                id: unitHover

                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: weather.toggleUnit()
                            }
                        }

                        // Search location toggle button
                        Rectangle {
                            Layout.preferredWidth: 26
                            Layout.preferredHeight: 26
                            radius: 8
                            color: weather.searchOpen
                                ? weather.settings.accentColor
                                : searchBtnHover.containsMouse ? weather.settings.popupHoverColor : "transparent"

                            Behavior on color {
                                ColorAnimation { duration: 120; easing.type: Easing.OutCubic }
                            }

                            Text {
                                anchors.centerIn: parent
                                text: weather.searchOpen ? weather.theme.icons.close : weather.theme.icons.search
                                color: weather.searchOpen
                                    ? weather.settings.textOnAccent
                                    : searchBtnHover.containsMouse ? weather.settings.popupTextColor : weather.settings.popupSecondaryTextColor
                                font.family: weather.theme.iconFontFamily
                                font.pixelSize: 14 + weather.theme.iconSizeAdjust
                            }

                            MouseArea {
                                id: searchBtnHover

                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    weather.searchOpen = !weather.searchOpen
                                    if (weather.searchOpen)
                                        searchField.forceActiveFocus()
                                }
                            }
                        }

                        // Refresh button
                        Rectangle {
                            Layout.preferredWidth: 26
                            Layout.preferredHeight: 26
                            radius: 8
                            color: refreshHover.containsMouse ? weather.settings.popupHoverColor : "transparent"

                            Behavior on color {
                                ColorAnimation { duration: 120; easing.type: Easing.OutCubic }
                            }

                            Text {
                                id: refreshGlyph

                                anchors.centerIn: parent
                                text: weather.theme.icons.refresh
                                color: refreshHover.containsMouse ? weather.settings.popupTextColor : weather.settings.popupSecondaryTextColor
                                font.family: weather.theme.iconFontFamily
                                font.pixelSize: 14 + weather.theme.iconSizeAdjust

                                RotationAnimation on rotation {
                                    from: 0
                                    to: 360
                                    duration: 900
                                    loops: Animation.Infinite
                                    running: weather.loading
                                    onRunningChanged: {
                                        if (!running)
                                            refreshGlyph.rotation = 0
                                    }
                                }
                            }

                            MouseArea {
                                id: refreshHover

                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    weather.geoWinProbeFailed = false
                                    weather.startLocationAndFetch(false)
                                }
                            }
                        }
                    }

                    // ── Collapsible Location Search Drawer ───────────────────
                    Rectangle {
                        Layout.fillWidth: true
                        visible: weather.searchOpen
                        implicitHeight: searchCol.implicitHeight + 16
                        radius: 10
                        color: weather.settings.popupCardColor
                        border.width: 1
                        border.color: weather.settings.popupCardBorderColor

                        ColumnLayout {
                            id: searchCol

                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 8
                            spacing: 6

                            Rectangle {
                                Layout.fillWidth: true
                                implicitHeight: 30
                                radius: 8
                                color: Qt.alpha(weather.settings.popupTextColor, 0.06)
                                border.width: 1
                                border.color: searchField.activeFocus ? weather.settings.accentColor : weather.settings.popupCardBorderColor

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 8
                                    anchors.rightMargin: 8
                                    spacing: 6

                                    Text {
                                        text: weather.theme.icons.search
                                        color: weather.settings.popupTertiaryTextColor
                                        font.family: weather.theme.iconFontFamily
                                        font.pixelSize: 13 + weather.theme.iconSizeAdjust
                                    }

                                    TextField {
                                        id: searchField

                                        Layout.fillWidth: true
                                        placeholderText: "City, lat/lon, or Google Maps link..."
                                        placeholderTextColor: weather.settings.popupTertiaryTextColor
                                        color: weather.settings.popupTextColor
                                        font: weather.settings.popupSmallFont
                                        selectByMouse: true
                                        background: Item {}
                                        leftPadding: 0
                                        rightPadding: 0
                                        topPadding: 0
                                        bottomPadding: 0
                                        onTextEdited: searchDebounce.restart()
                                        Keys.onReturnPressed: {
                                            if (!searchDebounce.running && weather.searchResults.length > 0) {
                                                weather.selectManualLocation(weather.searchResults[0])
                                            } else {
                                                searchDebounce.stop()
                                                weather.searchCities(searchField.text)
                                            }
                                        }
                                        Keys.onEnterPressed: {
                                            if (!searchDebounce.running && weather.searchResults.length > 0) {
                                                weather.selectManualLocation(weather.searchResults[0])
                                            } else {
                                                searchDebounce.stop()
                                                weather.searchCities(searchField.text)
                                            }
                                        }
                                        Keys.onEscapePressed: weather.searchOpen = false
                                    }
                                }
                            }

                            // Auto-detect current location button
                            Rectangle {
                                Layout.fillWidth: true
                                implicitHeight: 28
                                radius: 7
                                color: autoLocHover.containsMouse ? weather.settings.popupHoverColor : Qt.alpha(weather.settings.accentColor, 0.14)

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 8
                                    anchors.rightMargin: 8
                                    spacing: 6

                                    Text {
                                        text: weather.theme.icons.weatherLocate
                                        color: weather.settings.accentColor
                                        font.family: weather.theme.iconFontFamily
                                        font.pixelSize: 13 + weather.theme.iconSizeAdjust
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        text: "Auto-detect my location"
                                        color: weather.settings.popupTextColor
                                        font: weather.settings.popupSmallFont
                                    }
                                }

                                MouseArea {
                                    id: autoLocHover

                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        weather.searchOpen = false
                                        weather.searchResults = []
                                        searchField.text = ""
                                        weather.startLocationAndFetch(true)
                                    }
                                }
                            }

                            // Search results
                            Repeater {
                                model: weather.searchResults

                                delegate: Rectangle {
                                    id: resItem

                                    required property var modelData

                                    Layout.fillWidth: true
                                    implicitHeight: 34
                                    radius: 7
                                    color: resHover.containsMouse ? weather.settings.popupHoverColor : "transparent"

                                    Column {
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.leftMargin: 8
                                        anchors.rightMargin: 8
                                        spacing: 1

                                        Text {
                                            width: parent.width
                                            text: resItem.modelData.name
                                            color: weather.settings.popupTextColor
                                            font: weather.settings.popupSmallFont
                                            elide: Text.ElideRight
                                        }

                                        Text {
                                            width: parent.width
                                            visible: resItem.modelData.subtitle !== ""
                                            text: resItem.modelData.subtitle
                                            color: weather.settings.popupTertiaryTextColor
                                            font.family: weather.settings.popupMicroFont.family
                                            font.pixelSize: 11
                                            font.weight: weather.settings.popupSmallFont.weight
                                            elide: Text.ElideRight
                                        }
                                    }

                                    MouseArea {
                                        id: resHover

                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: weather.selectManualLocation(resItem.modelData)
                                    }
                                }
                            }
                        }
                    }

                    // Header divider
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.leftMargin: -16
                        Layout.rightMargin: -16
                        Layout.topMargin: -2
                        implicitHeight: 1
                        color: weather.settings.popupDividerColor
                    }

                    // Error / initial loading state
                    Item {
                        Layout.fillWidth: true
                        visible: !weather.loaded
                        implicitHeight: 88

                        Column {
                            anchors.centerIn: parent
                            spacing: 6

                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: weather.errorMessage !== "" ? weather.errorMessage : "Detecting location & fetching weather..."
                                color: weather.errorMessage !== "" ? "#FF5F57" : weather.settings.popupSecondaryTextColor
                                font: weather.settings.popupSmallFont
                            }

                            Rectangle {
                                anchors.horizontalCenter: parent.horizontalCenter
                                visible: weather.errorMessage !== ""
                                width: 84
                                height: 28
                                radius: 8
                                color: weather.settings.accentColor

                                Text {
                                    anchors.centerIn: parent
                                    text: "Retry"
                                    color: weather.settings.textOnAccent
                                    font: weather.settings.popupSmallFont
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        weather.geoWinProbeFailed = false
                                        weather.startLocationAndFetch(false)
                                    }
                                }
                            }
                        }
                    }

                    // ── Hero Current Weather ─────────────────────────────────
                    RowLayout {
                        Layout.fillWidth: true
                        visible: weather.loaded
                        spacing: 10

                        Row {
                            spacing: 10
                            Layout.alignment: Qt.AlignVCenter

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: weather.currentWmo.glyph
                                color: weather.currentWmo.color
                                font.family: weather.theme.iconFillFontFamily
                                font.pixelSize: 44 + weather.theme.iconSizeAdjust
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: weather.formatTemp(weather.currentTemp)
                                color: weather.settings.popupTextColor
                                font: weather.settings.popupHeroFont
                            }
                        }

                        Item {
                            Layout.fillWidth: true
                        }

                        Column {
                            Layout.alignment: Qt.AlignVCenter
                            spacing: 2

                            Text {
                                anchors.right: parent.right
                                text: weather.currentWmo.label
                                color: weather.settings.popupTextColor
                                font.family: weather.settings.popupFont.family
                                font.pixelSize: 14
                                font.weight: 700
                                font.variableAxes: weather.settings.popupFont.variableAxes
                            }

                            Text {
                                anchors.right: parent.right
                                text: `Feels like ${weather.formatTemp(weather.feelsLike)}`
                                color: weather.settings.popupSecondaryTextColor
                                font: weather.settings.popupSmallFont
                            }

                            Text {
                                anchors.right: parent.right
                                text: `H: ${weather.formatTemp(weather.todayHigh)}   L: ${weather.formatTemp(weather.todayLow)}`
                                color: weather.settings.popupTertiaryTextColor
                                font: weather.settings.popupMicroFont
                            }
                        }
                    }

                    // ── Hourly Forecast Strip (24h) ──────────────────────────
                    Rectangle {
                        Layout.fillWidth: true
                        visible: weather.loaded && weather.hourlyItems.length > 0
                        implicitHeight: hourlyCardCol.implicitHeight + 18
                        radius: 10
                        color: weather.settings.popupCardColor
                        border.width: 1
                        border.color: weather.settings.popupCardBorderColor

                        Column {
                            id: hourlyCardCol

                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 9
                            spacing: 7

                            RowLayout {
                                width: parent.width

                                Text {
                                    text: "HOURLY"
                                    color: weather.settings.popupTertiaryTextColor
                                    font: weather.settings.popupMicroFont
                                }

                                Item { Layout.fillWidth: true }

                                Text {
                                    text: weather.hourlySummary
                                    color: weather.settings.popupSecondaryTextColor
                                    font.family: weather.settings.popupMicroFont.family
                                    font.pixelSize: 11
                                    font.weight: weather.settings.popupSmallFont.weight
                                }
                            }

                            Flickable {
                                id: hourlyFlick

                                width: parent.width
                                height: 74
                                contentWidth: hourlyRow.implicitWidth
                                contentHeight: height
                                clip: true
                                flickableDirection: Flickable.HorizontalFlick
                                boundsBehavior: Flickable.StopAtBounds

                                WheelHandler {
                                    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                                    onWheel: event => {
                                        const delta = event.angleDelta.x !== 0 ? event.angleDelta.x : event.angleDelta.y
                                        const maxX = Math.max(0, hourlyFlick.contentWidth - hourlyFlick.width)
                                        hourlyFlick.contentX = Math.max(0, Math.min(maxX, hourlyFlick.contentX - delta * 0.6))
                                        event.accepted = true
                                    }
                                }

                                Row {
                                    id: hourlyRow

                                    spacing: 4

                                    Repeater {
                                        model: weather.hourlyItems

                                        delegate: Rectangle {
                                            id: hourCell

                                            required property var modelData
                                            required property int index
                                            readonly property var info: weather.wmoInfo(modelData.code, modelData.isDay)

                                            width: 46
                                            height: 74
                                            radius: 8
                                            color: index === 0 ? Qt.alpha(weather.settings.accentColor, 0.16) : "transparent"

                                            Column {
                                                anchors.centerIn: parent
                                                spacing: 3

                                                Text {
                                                    anchors.horizontalCenter: parent.horizontalCenter
                                                    text: hourCell.modelData.time
                                                    color: hourCell.index === 0 ? weather.settings.popupTextColor : weather.settings.popupTertiaryTextColor
                                                    font.family: weather.settings.popupMicroFont.family
                                                    font.pixelSize: 11
                                                    font.weight: hourCell.index === 0 ? 750 : 600
                                                }

                                                Text {
                                                    anchors.horizontalCenter: parent.horizontalCenter
                                                    text: hourCell.info.glyph
                                                    color: hourCell.info.color
                                                    font.family: weather.theme.iconFillFontFamily
                                                    font.pixelSize: 17 + weather.theme.iconSizeAdjust
                                                }

                                                Text {
                                                    anchors.horizontalCenter: parent.horizontalCenter
                                                    height: 12
                                                    text: hourCell.modelData.precipProb >= 15 ? `${hourCell.modelData.precipProb}%` : ""
                                                    color: "#60A5FA"
                                                    font.family: weather.settings.popupMicroFont.family
                                                    font.pixelSize: 10
                                                    font.weight: 700
                                                }

                                                Text {
                                                    anchors.horizontalCenter: parent.horizontalCenter
                                                    text: weather.formatTemp(hourCell.modelData.temp)
                                                    color: weather.settings.popupTextColor
                                                    font.family: weather.settings.popupSmallFont.family
                                                    font.pixelSize: 12
                                                    font.weight: 700
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // ── 3x2 Atmospheric Details Grid ─────────────────────────
                    GridLayout {
                        Layout.fillWidth: true
                        visible: weather.loaded
                        columns: 3
                        columnSpacing: 6
                        rowSpacing: 6

                        MetricCard {
                            glyph: weather.theme.icons.weatherWind
                            label: "Wind"
                            value: weather.formatSpeed(weather.windSpeed)
                            subtext: `${weather.windCompass(weather.windDirection)} · Gust ${weather.formatSpeed(weather.windGusts)}`
                        }

                        MetricCard {
                            glyph: weather.theme.icons.weatherHumidity
                            label: "Humidity"
                            value: `${weather.humidity}%`
                            subtext: `Dew pt ${weather.formatTemp(weather.dewPoint)}`
                        }

                        MetricCard {
                            readonly property var uvMeta: weather.uvCategory(weather.uvIndex)
                            glyph: weather.theme.icons.weatherClearDay
                            label: "UV Index"
                            value: weather.uvIndex.toFixed(1)
                            subtext: uvMeta.label
                            badgeColor: uvMeta.color
                        }

                        MetricCard {
                            readonly property var aqiMeta: weather.aqiCategory(weather.usAqi)
                            glyph: weather.theme.icons.weatherAqi
                            label: "Air Quality"
                            value: weather.usAqi >= 0 ? `${weather.usAqi}` : "--"
                            subtext: weather.pm25 >= 0 ? `${aqiMeta.label} · PM2.5 ${Math.round(weather.pm25)}` : aqiMeta.label
                            badgeColor: aqiMeta.color
                        }

                        MetricCard {
                            glyph: weather.theme.icons.weatherPressure
                            label: "Pressure"
                            value: `${weather.pressure} hPa`
                            subtext: weather.pressureLevel(weather.pressure)
                        }

                        MetricCard {
                            glyph: weather.theme.icons.weatherVisibility
                            label: "Visibility"
                            value: weather.formatVisibility(weather.visibilityKm)
                            subtext: `Clouds ${weather.cloudCover}%`
                        }
                    }

                    // ── Sunrise / Sunset & Daylight Progress ─────────────────
                    Rectangle {
                        Layout.fillWidth: true
                        visible: weather.loaded
                        implicitHeight: 46
                        radius: 10
                        color: weather.settings.popupCardColor
                        border.width: 1
                        border.color: weather.settings.popupCardBorderColor

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            spacing: 10

                            Column {
                                spacing: 1

                                Text {
                                    text: "Sunrise"
                                    color: weather.settings.popupTertiaryTextColor
                                    font.family: weather.settings.popupMicroFont.family
                                    font.pixelSize: 10
                                    font.weight: 600
                                }

                                Text {
                                    text: weather.sunriseText
                                    color: weather.settings.popupTextColor
                                    font.family: weather.settings.popupSmallFont.family
                                    font.pixelSize: 12
                                    font.weight: 700
                                }
                            }

                            Column {
                                Layout.fillWidth: true
                                spacing: 4

                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: weather.daylightDurationText !== ""
                                        ? (weather.daylightProgress >= 0 ? `Daylight · ${weather.daylightDurationText}` : `Night · ${weather.daylightDurationText} day`)
                                        : "Daylight"
                                    color: weather.settings.popupTertiaryTextColor
                                    font.family: weather.settings.popupMicroFont.family
                                    font.pixelSize: 10
                                    font.weight: 600
                                }

                                Item {
                                    width: parent.width
                                    height: 8

                                    Rectangle {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: parent.width
                                        height: 3
                                        radius: 1.5
                                        color: Qt.alpha(weather.settings.popupTextColor, 0.14)
                                    }

                                    Rectangle {
                                        anchors.verticalCenter: parent.verticalCenter
                                        visible: weather.daylightProgress >= 0
                                        width: Math.max(4, parent.width * Math.max(0, Math.min(1, weather.daylightProgress)))
                                        height: 3
                                        radius: 1.5
                                        gradient: Gradient {
                                            orientation: Gradient.Horizontal
                                            GradientStop { position: 0.0; color: "#F59E0B" }
                                            GradientStop { position: 1.0; color: "#FDE047" }
                                        }
                                    }

                                    Rectangle {
                                        anchors.verticalCenter: parent.verticalCenter
                                        visible: weather.daylightProgress >= 0
                                        x: Math.max(0, Math.min(parent.width - width, parent.width * weather.daylightProgress - width / 2))
                                        width: 8
                                        height: 8
                                        radius: 4
                                        color: "#FDE047"
                                        border.width: 1.5
                                        border.color: "#FFFFFF"
                                    }
                                }
                            }

                            Column {
                                spacing: 1

                                Text {
                                    anchors.right: parent.right
                                    text: "Sunset"
                                    color: weather.settings.popupTertiaryTextColor
                                    font.family: weather.settings.popupMicroFont.family
                                    font.pixelSize: 10
                                    font.weight: 600
                                }

                                Text {
                                    anchors.right: parent.right
                                    text: weather.sunsetText
                                    color: weather.settings.popupTextColor
                                    font.family: weather.settings.popupSmallFont.family
                                    font.pixelSize: 12
                                    font.weight: 700
                                }
                            }
                        }
                    }

                    // ── 7-Day Forecast Card ──────────────────────────────────
                    Rectangle {
                        Layout.fillWidth: true
                        visible: weather.loaded && weather.dailyItems.length > 0
                        implicitHeight: dailyCol.implicitHeight + 18
                        radius: 10
                        color: weather.settings.popupCardColor
                        border.width: 1
                        border.color: weather.settings.popupCardBorderColor

                        Column {
                            id: dailyCol

                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 9
                            spacing: 4

                            Text {
                                text: "7-DAY FORECAST"
                                color: weather.settings.popupTertiaryTextColor
                                font: weather.settings.popupMicroFont
                                bottomPadding: 2
                            }

                            Repeater {
                                model: weather.dailyItems

                                delegate: RowLayout {
                                    id: dayRow

                                    required property var modelData
                                    required property int index
                                    readonly property var info: weather.wmoInfo(modelData.code, true)
                                    readonly property real span: Math.max(1, weather.weekMaxTemp - weather.weekMinTemp)
                                    readonly property real startRatio: Math.max(0, Math.min(1, (modelData.low - weather.weekMinTemp) / span))
                                    readonly property real widthRatio: Math.max(0.10, Math.min(1 - startRatio, (modelData.high - modelData.low) / span))

                                    width: dailyCol.width
                                    height: 26
                                    spacing: 6

                                    Text {
                                        Layout.preferredWidth: 44
                                        text: dayRow.modelData.day
                                        color: dayRow.index === 0 ? weather.settings.popupTextColor : weather.settings.popupSecondaryTextColor
                                        font.family: weather.settings.popupSmallFont.family
                                        font.pixelSize: 12
                                        font.weight: dayRow.index === 0 ? 750 : 600
                                    }

                                    Text {
                                        Layout.preferredWidth: 22
                                        horizontalAlignment: Text.AlignHCenter
                                        text: dayRow.info.glyph
                                        color: dayRow.info.color
                                        font.family: weather.theme.iconFillFontFamily
                                        font.pixelSize: 16 + weather.theme.iconSizeAdjust
                                    }

                                    Text {
                                        Layout.preferredWidth: 28
                                        horizontalAlignment: Text.AlignRight
                                        text: dayRow.modelData.precipProb >= 15 ? `${dayRow.modelData.precipProb}%` : ""
                                        color: "#60A5FA"
                                        font.family: weather.settings.popupMicroFont.family
                                        font.pixelSize: 11
                                        font.weight: 700
                                    }

                                    Text {
                                        Layout.preferredWidth: 28
                                        horizontalAlignment: Text.AlignRight
                                        text: weather.formatTemp(dayRow.modelData.low)
                                        color: weather.settings.popupTertiaryTextColor
                                        font: weather.settings.popupSmallFont
                                    }

                                    // Temperature range bar
                                    Item {
                                        Layout.fillWidth: true
                                        height: 6

                                        Rectangle {
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: parent.width
                                            height: 4
                                            radius: 2
                                            color: Qt.alpha(weather.settings.popupTextColor, 0.12)
                                        }

                                        Rectangle {
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: Math.min(parent.width, Math.max(6, parent.width * dayRow.widthRatio))
                                            x: Math.max(0, Math.min(parent.width - width, parent.width * dayRow.startRatio))
                                            height: 4
                                            radius: 2
                                            gradient: Gradient {
                                                orientation: Gradient.Horizontal
                                                GradientStop { position: 0.0; color: "#60A5FA" }
                                                GradientStop { position: 0.55; color: "#FBBF24" }
                                                GradientStop { position: 1.0; color: "#FB923C" }
                                            }
                                        }

                                        // Current temp indicator dot on Today's row
                                        Rectangle {
                                            anchors.verticalCenter: parent.verticalCenter
                                            visible: dayRow.index === 0
                                            readonly property real nowRatio: Math.max(0, Math.min(1, (weather.currentTemp - weather.weekMinTemp) / dayRow.span))
                                            x: Math.max(0, Math.min(parent.width - width, parent.width * nowRatio - width / 2))
                                            width: 6
                                            height: 6
                                            radius: 3
                                            color: "#FFFFFF"
                                        }
                                    }

                                    Text {
                                        Layout.preferredWidth: 28
                                        horizontalAlignment: Text.AlignRight
                                        text: weather.formatTemp(dayRow.modelData.high)
                                        color: weather.settings.popupTextColor
                                        font.family: weather.settings.popupSmallFont.family
                                        font.pixelSize: 12
                                        font.weight: 700
                                    }
                                }
                            }
                        }
                    }

                    // ── Subtle Footer ────────────────────────────────────────
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.topMargin: -2
                        visible: weather.loaded

                        Text {
                            text: `${weather.locationSource}${weather.updatedTimeText !== "" ? " · " + weather.updatedTimeText : ""}`
                            color: weather.settings.popupTertiaryTextColor
                            font.family: weather.settings.popupMicroFont.family
                            font.pixelSize: 11
                            font.weight: weather.settings.popupSmallFont.weight
                        }

                        Item { Layout.fillWidth: true }

                        Text {
                            text: weather.barDisplayMode === "full" ? "Bar: Full"
                                : weather.barDisplayMode === "compact" ? "Bar: Temp" : "Bar: Icon"
                            color: barToggleHover.containsMouse ? weather.settings.popupTextColor : weather.settings.popupTertiaryTextColor
                            font.family: weather.settings.popupMicroFont.family
                            font.pixelSize: 11
                            font.weight: 600

                            MouseArea {
                                id: barToggleHover

                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: weather.cycleBarDisplayMode()
                            }
                        }
                    }
                }
            }
        }
    }
}
