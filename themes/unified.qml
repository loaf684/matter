import QtCore
import QtQuick
import Yasb
import Yasb.Themes

// One look for the whole bar: Apple frosted-glass surfaces, white text scale,
// dynamic Material You accent sampled from the wallpaper via Matugen (with a
// blue fallback when matugen-colors.json is absent), and reactive Universal
// Settings shared live across every widget and layout.
Theme {
    id: root

    signal openUniversalSettings(string section)
    signal openWallpapersManager()

    // Active icon pack across every bar widget and popup:
    //   "material" — Material Symbols Rounded Outline + Filled (pairs with Google Sans Flex)
    //   "phosphor" — Phosphor Regular + Fill (macOS / SF Symbols feel)
    //   "lucide"   — Lucide outline
    property string iconPack: "material"

    // ── Universal Settings (persisted to %LOCALAPPDATA%\YASB\data\Matter\universal_settings.json) ──
    property real barOpacity: 0.28
    property int barFontSize: 14
    property real popupRadiusPref: 12
    property string matugenScheme: "scheme-tonal-spot"
    property real matugenContrast: 0.0

    property string clockFormat: "HH:mm  ddd, d MMM"
    property bool clockShowWeekNumbers: false

    property string weatherUnits: "C"
    property string weatherBarMode: "full"

    property int lyricsBarMaxWidth: 380

    property var hiddenBarWidgets: []

    property int taskbarIconSize: 21
    property bool taskbarMagnification: true
    property real taskbarMagnificationFactor: 1.30
    property bool taskbarGrouping: true
    property bool taskbarPreview: true
    property bool taskbarPeek: true

    property string sleepScreenHotkey: "ctrl+alt+d"

    property bool _loadingUniversal: false

    readonly property string universalSettingsPath: {
        const base = decodeURIComponent(
            StandardPaths.writableLocation(StandardPaths.GenericDataLocation)
                .toString().replace(/^file:\/{2,3}/, "").replace(/\//g, "\\")
        )
        return base + "\\YASB\\data\\Matter\\universal_settings.json"
    }

    function loadUniversalSettings() {
        _loadingUniversal = true
        try {
            const raw = FileStore.read(universalSettingsPath)
            if (raw) {
                const d = JSON.parse(raw)
                if (d && typeof d === "object") {
                    if (d.iconPack === "material" || d.iconPack === "phosphor" || d.iconPack === "lucide")
                        iconPack = d.iconPack
                    if (typeof d.barOpacity === "number")
                        barOpacity = Math.max(0.06, Math.min(0.88, d.barOpacity))
                    if (typeof d.barFontSize === "number")
                        barFontSize = Math.max(11, Math.min(17, Math.round(d.barFontSize)))
                    if (typeof d.popupRadiusPref === "number")
                        popupRadiusPref = Math.max(4, Math.min(24, Math.round(d.popupRadiusPref)))
                    if (typeof d.matugenScheme === "string" && d.matugenScheme.startsWith("scheme-"))
                        matugenScheme = d.matugenScheme
                    if (typeof d.matugenContrast === "number")
                        matugenContrast = Math.max(-1.0, Math.min(1.0, d.matugenContrast))
                    if (typeof d.clockFormat === "string" && d.clockFormat.trim() !== "")
                        clockFormat = d.clockFormat
                    if (typeof d.clockShowWeekNumbers === "boolean")
                        clockShowWeekNumbers = d.clockShowWeekNumbers
                    if (d.weatherUnits === "C" || d.weatherUnits === "F")
                        weatherUnits = d.weatherUnits
                    if (d.weatherBarMode === "full" || d.weatherBarMode === "compact" || d.weatherBarMode === "icon")
                        weatherBarMode = d.weatherBarMode
                    if (typeof d.lyricsBarMaxWidth === "number")
                        lyricsBarMaxWidth = Math.max(180, Math.min(560, Math.round(d.lyricsBarMaxWidth)))
                    if (Array.isArray(d.hiddenBarWidgets))
                        hiddenBarWidgets = d.hiddenBarWidgets.filter(x => typeof x === "string" && x !== "ControlPanel")
                    if (typeof d.taskbarIconSize === "number")
                        taskbarIconSize = Math.max(16, Math.min(26, Math.round(d.taskbarIconSize)))
                    if (typeof d.taskbarMagnification === "boolean")
                        taskbarMagnification = d.taskbarMagnification
                    if (typeof d.taskbarMagnificationFactor === "number")
                        taskbarMagnificationFactor = Math.max(1.05, Math.min(1.65, d.taskbarMagnificationFactor))
                    if (typeof d.taskbarGrouping === "boolean")
                        taskbarGrouping = d.taskbarGrouping
                    if (typeof d.taskbarPreview === "boolean")
                        taskbarPreview = d.taskbarPreview
                    if (typeof d.taskbarPeek === "boolean")
                        taskbarPeek = d.taskbarPeek
                    if (typeof d.sleepScreenHotkey === "string")
                        sleepScreenHotkey = d.sleepScreenHotkey.trim().toLowerCase()
                }
            }
        } catch (e) {}
        _loadingUniversal = false
    }

    function saveUniversalSettings() {
        if (_loadingUniversal)
            return
        try {
            FileStore.write(universalSettingsPath, JSON.stringify({
                iconPack: iconPack,
                barOpacity: barOpacity,
                barFontSize: barFontSize,
                popupRadiusPref: popupRadiusPref,
                matugenScheme: matugenScheme,
                matugenContrast: matugenContrast,
                clockFormat: clockFormat,
                clockShowWeekNumbers: clockShowWeekNumbers,
                weatherUnits: weatherUnits,
                weatherBarMode: weatherBarMode,
                lyricsBarMaxWidth: lyricsBarMaxWidth,
                hiddenBarWidgets: hiddenBarWidgets,
                taskbarIconSize: taskbarIconSize,
                taskbarMagnification: taskbarMagnification,
                taskbarMagnificationFactor: taskbarMagnificationFactor,
                taskbarGrouping: taskbarGrouping,
                taskbarPreview: taskbarPreview,
                taskbarPeek: taskbarPeek,
                sleepScreenHotkey: sleepScreenHotkey
            }, null, 2))
        } catch (e) {}
    }

    function setUniversal(key: string, val: var) {
        if (root[key] === val)
            return
        root[key] = val
        saveUniversalSettings()
    }

    function isBarWidgetVisible(id: string): bool {
        if (id === "ControlPanel")
            return true
        return (hiddenBarWidgets || []).indexOf(id) < 0
    }

    function setBarWidgetVisible(id: string, shown: bool) {
        if (id === "ControlPanel")
            return
        const list = (hiddenBarWidgets || []).slice()
        const idx = list.indexOf(id)
        if (shown && idx >= 0)
            list.splice(idx, 1)
        else if (!shown && idx < 0)
            list.push(id)
        hiddenBarWidgets = list
        saveUniversalSettings()
    }

    function showAllBarWidgets() {
        hiddenBarWidgets = []
        saveUniversalSettings()
    }

    readonly property string iconFontFamily: iconPack === "material"
        ? "Material Symbols Rounded"
        : iconPack === "phosphor" ? "Phosphor"
        : "lucide"

    readonly property string iconFillFontFamily: iconPack === "material"
        ? "Material Symbols Rounded Filled"
        : iconPack === "phosphor" ? "Phosphor-Fill"
        : "lucide"

    // Optical size tuning so every pack matches the bar's visual rhythm
    readonly property int iconSizeAdjust: iconPack === "material" ? 2 : iconPack === "phosphor" ? 1 : 0

    readonly property var iconSets: ({
        phosphor: {
            chevronDown: "\ue136",
            chevronUp: "\ue13c",
            chevronLeft: "\ue138",
            chevronRight: "\ue13a",
            check: "\ue182",
            close: "\ue4f6",
            externalLink: "\ue5de",
            refresh: "\ue094",
            trash: "\ue4a6",
            search: "\ue30c",
            star: "\ue46a",
            shuffle: "\ue422",
            sort: "\ue098",
            grid: "\ue464",
            sidebar: "\uec24",
            folder: "\ue24a",
            folderOpen: "\ue256",
            folderPlus: "\ue256",
            add: "\ue3d4",
            live: "\ue46a",
            video: "\ue3d0",
            scene: "\ue2ca",
            stop: "\ue4f6",
            wallpaper: "\ue2ca",
            music: "\ue340",
            controlCenter: "\ue434",
            bell: "\ue0ce",
            bellOff: "\ue0d4",
            bolt: "\ue2de",
            sun: "\ue472",
            dimmer: "\ue474",
            moon: "\ue330",
            moonActive: "\ue58e",
            screenOff: "\ue3da",
            volume0: "\ue44e",
            volume1: "\ue44c",
            volume2: "\ue44a",
            volumeMuted: "\ue45c",
            mic: "\ue326",
            micOff: "\ue328",
            speaker: "\uea08",
            wifi0: "\ue4f0",
            wifi1: "\ue4ec",
            wifi2: "\ue4ee",
            wifi3: "\ue4ea",
            wifiOff: "\ue4f2",
            mobile0: "\ue14a",
            mobile1: "\ue146",
            mobile2: "\ue148",
            mobile3: "\ue144",
            mobile4: "\ue142",
            ethernet: "\uedde",
            globe: "\ue288",
            alert: "\ue4e2",
            lock: "\ue308",
            bluetooth: "\ue0da",
            bluetoothOff: "\ue0de",
            bluetoothConnected: "\ue0dc",
            headphones: "\ue2a6",
            headset: "\ue584",
            phone: "\ue1e0",
            tablet: "\ue1e6",
            laptop: "\ue586",
            computer: "\ue560",
            keyboard: "\ue2d8",
            mouse: "\ue644",
            controller: "\ue26e",
            watch: "\ue4e6",
            camera: "\ue10e",
            batteryLow: "\ue0c4",
            batteryMed: "\ue0c6",
            batteryHigh: "\ue0c2",
            batteryFull: "\ue0c0",
            pin: "\ue3e2",
            unpin: "\ue3e4",
            endTask: "\ue3de",
            newWindow: "\ue0f4",
            privateWindow: "\ue83e",
            profile: "\ue4c2",
            play: "\ue3d0",
            pause: "\ue39e",
            skipPrevious: "\ue5a4",
            skipNext: "\ue5a6",
            syncNow: "\ue1d6",
            download: "\ue20c",
            eyeOff: "\ue224",
            eye: "\ue220",
            fullscreen: "\ue09c",
            palette: "\ue38c",
            key: "\ue2d6",
            settings: "\ue272",
            weatherClearDay: "\ue472",
            weatherClearNight: "\ue330",
            weatherPartlyCloudyDay: "\ue540",
            weatherPartlyCloudyNight: "\ue53e",
            weatherCloudy: "\ue1aa",
            weatherFog: "\ue53c",
            weatherDrizzle: "\ue1b4",
            weatherRain: "\ue1b4",
            weatherHeavyRain: "\ue1b4",
            weatherSnow: "\ue1b8",
            weatherThunder: "\ue1b2",
            weatherWind: "\ue5d2",
            weatherHumidity: "\ue210",
            weatherPressure: "\ue628",
            weatherVisibility: "\ue220",
            weatherLocation: "\ue316",
            weatherLocate: "\ue1d6",
            weatherAqi: "\ue2da"
        },
        material: {
            chevronDown: "\ue313",
            chevronUp: "\ue316",
            chevronLeft: "\ue408",
            chevronRight: "\ue409",
            check: "\ue5ca",
            close: "\ue14c",
            externalLink: "\ue895",
            refresh: "\ue5d5",
            trash: "\ue872",
            search: "\ue8b6",
            star: "\ue838",
            shuffle: "\ue043",
            sort: "\ue0c3",
            grid: "\ue9b0",
            sidebar: "\uf114",
            folder: "\ue2c7",
            folderOpen: "\ue2c8",
            folderPlus: "\ue2cc",
            add: "\ue145",
            live: "\ue65f",
            video: "\ue02c",
            scene: "\ue53b",
            stop: "\uef71",
            wallpaper: "\ue1bc",
            music: "\ue3a1",
            controlCenter: "\ue429",
            bell: "\ue7f4",
            bellOff: "\ue7f6",
            bolt: "\uea0b",
            sun: "\ue518",
            dimmer: "\ueb37",
            moon: "\ue51c",
            moonActive: "\ue51c",
            screenOff: "\ue99d",
            volume0: "\ue04e",
            volume1: "\ue04d",
            volume2: "\ue050",
            volumeMuted: "\ue04f",
            mic: "\ue029",
            micOff: "\ue02b",
            speaker: "\ue32d",
            wifi0: "\uf0b0",
            wifi1: "\ue4ca",
            wifi2: "\ue4d9",
            wifi3: "\ue63e",
            wifiOff: "\ue648",
            mobile0: "\uf0a8",
            mobile1: "\uf0a9",
            mobile2: "\uf0aa",
            mobile3: "\uf0ab",
            mobile4: "\ue1c8",
            ethernet: "\ue8be",
            globe: "\ue80b",
            alert: "\ue000",
            lock: "\ue88d",
            bluetooth: "\ue1a7",
            bluetoothOff: "\ue1a9",
            bluetoothConnected: "\ue1a8",
            headphones: "\ue310",
            headset: "\ue311",
            phone: "\ue0d4",
            tablet: "\ue331",
            laptop: "\ue320",
            computer: "\ue30c",
            keyboard: "\ue312",
            mouse: "\ue323",
            controller: "\uea28",
            watch: "\ue334",
            camera: "\ue3b0",
            batteryLow: "\uebd9",
            batteryMed: "\uebdd",
            batteryHigh: "\uebd4",
            batteryFull: "\ue1a4",
            pin: "\ue6aa",
            unpin: "\ue017",
            endTask: "\ue5c9",
            newWindow: "\ue89d",
            privateWindow: "\ue8f5",
            profile: "\ue7fd",
            play: "\ue037",
            pause: "\ue034",
            skipPrevious: "\ue045",
            skipNext: "\ue044",
            syncNow: "\ue1b3",
            download: "\ue2c4",
            eyeOff: "\ue8f5",
            eye: "\ue8f4",
            fullscreen: "\ue5d0",
            palette: "\ue40a",
            key: "\ue73c",
            settings: "\ue8b8",
            weatherClearDay: "\ue518",
            weatherClearNight: "\ue51c",
            weatherPartlyCloudyDay: "\uf172",
            weatherPartlyCloudyNight: "\uf174",
            weatherCloudy: "\ue2bd",
            weatherFog: "\ue818",
            weatherDrizzle: "\uf61e",
            weatherRain: "\uf176",
            weatherHeavyRain: "\uf61f",
            weatherSnow: "\ue2cd",
            weatherThunder: "\uebdb",
            weatherWind: "\uefd8",
            weatherHumidity: "\ue798",
            weatherPressure: "\ue9e4",
            weatherVisibility: "\ue8f4",
            weatherLocation: "\ue55f",
            weatherLocate: "\ue55c",
            weatherAqi: "\uf55a"
        },
        lucide: {
            chevronDown: "\ue06d",
            chevronUp: "\ue070",
            chevronLeft: "\ue06e",
            chevronRight: "\ue06f",
            check: "\ue06c",
            close: "\ue1b2",
            externalLink: "\ue5a4",
            refresh: "\ue145",
            trash: "\ue18e",
            search: "\ue151",
            star: "\ue176",
            shuffle: "\ue15e",
            sort: "\ue37d",
            grid: "\ue0ff",
            sidebar: "\ue4ce",
            folder: "\ue0d7",
            folderOpen: "\ue247",
            folderPlus: "\ue247",
            add: "\ue13f",
            live: "\ue176",
            video: "\ue13c",
            scene: "\ue5c4",
            stop: "\ue1b2",
            wallpaper: "\ue5c4",
            music: "\ue122",
            controlCenter: "\ue29a",
            bell: "\ue059",
            bellOff: "\ue05a",
            bolt: "\ue1b4",
            sun: "\ue178",
            dimmer: "\ue299",
            moon: "\ue11e",
            moonActive: "\ue410",
            screenOff: "\ue1dc",
            volume0: "\ue1a9",
            volume1: "\ue1aa",
            volume2: "\ue1ab",
            volumeMuted: "\ue1ac",
            mic: "\ue118",
            micOff: "\ue119",
            speaker: "\ue166",
            wifi0: "\ue5f9",
            wifi1: "\ue5f8",
            wifi2: "\ue5f7",
            wifi3: "\ue1ae",
            wifiOff: "\ue1af",
            mobile0: "\ue263",
            mobile1: "\ue261",
            mobile2: "\ue262",
            mobile3: "\ue260",
            mobile4: "\ue25f",
            ethernet: "\ue125",
            globe: "\ue0e8",
            alert: "\ue08d",
            lock: "\ue10b",
            bluetooth: "\ue05c",
            bluetoothOff: "\ue1b9",
            bluetoothConnected: "\ue1b8",
            headphones: "\ue0f1",
            headset: "\ue5bd",
            phone: "\ue163",
            tablet: "\ue17e",
            laptop: "\ue1cd",
            computer: "\ue11d",
            keyboard: "\ue284",
            mouse: "\ue28e",
            controller: "\ue0df",
            watch: "\ue1ad",
            camera: "\ue064",
            batteryLow: "\ue056",
            batteryMed: "\ue057",
            batteryHigh: "\ue055",
            batteryFull: "\ue055",
            pin: "\ue259",
            unpin: "\ue2b6",
            endTask: "\ue051",
            newWindow: "\ue426",
            privateWindow: "\ue0bb",
            profile: "\ue19f",
            play: "\ue13c",
            pause: "\ue12e",
            skipPrevious: "\ue15f",
            skipNext: "\ue160",
            syncNow: "\ue1db",
            download: "\ue0b4",
            eyeOff: "\ue0c8",
            eye: "\ue0c7",
            fullscreen: "\ue110",
            palette: "\ue132",
            key: "\ue0fd",
            settings: "\ue154",
            weatherClearDay: "\ue178",
            weatherClearNight: "\ue11e",
            weatherPartlyCloudyDay: "\ue216",
            weatherPartlyCloudyNight: "\ue215",
            weatherCloudy: "\ue088",
            weatherFog: "\ue214",
            weatherDrizzle: "\ue08a",
            weatherRain: "\ue08e",
            weatherHeavyRain: "\ue08f",
            weatherSnow: "\ue090",
            weatherThunder: "\ue08c",
            weatherWind: "\ue1b0",
            weatherHumidity: "\ue0b4",
            weatherPressure: "\ue1bf",
            weatherVisibility: "\ue0ba",
            weatherLocation: "\ue111",
            weatherLocate: "\ue1db",
            weatherAqi: "\ue2de"
        }
    })

    readonly property var icons: iconSets[iconPack] ?? iconSets.phosphor

    // Per-wallpaper Matugen palette overrides (%LOCALAPPDATA%\YASB\data\Matter\matugen_overrides.json)
    property var matugenOverrides: ({})
    property int matugenOverridesRev: 0

    readonly property string matugenOverridesPath: {
        const base = decodeURIComponent(
            StandardPaths.writableLocation(StandardPaths.GenericDataLocation)
                .toString().replace(/^file:\/{2,3}/, "").replace(/\//g, "\\")
        )
        return base + "\\YASB\\data\\Matter\\matugen_overrides.json"
    }

    function normalizeOverrideKey(key: string): string {
        return String(key || "").trim().replace(/\//g, "\\").toLowerCase()
    }

    function loadMatugenOverrides() {
        try {
            const raw = FileStore.read(matugenOverridesPath)
            if (!raw) {
                matugenOverrides = ({})
                matugenOverridesRev++
                return
            }
            const parsed = JSON.parse(raw)
            const clean = {}
            if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
                for (const k in parsed) {
                    const nk = normalizeOverrideKey(k)
                    const v = parsed[k]
                    if (nk !== "" && v && typeof v === "object")
                        clean[nk] = v
                }
            }
            matugenOverrides = clean
            matugenOverridesRev++
        } catch (e) {
            matugenOverrides = ({})
            matugenOverridesRev++
        }
    }

    function saveMatugenOverrides() {
        try {
            FileStore.write(matugenOverridesPath, JSON.stringify(matugenOverrides || ({}), null, 2))
        } catch (e) {}
    }

    function getMatugenOverride(key: string): var {
        void matugenOverridesRev
        const nk = normalizeOverrideKey(key)
        if (nk === "")
            return null
        return (matugenOverrides && matugenOverrides[nk]) ? matugenOverrides[nk] : null
    }

    function setMatugenOverride(key: string, entry: var) {
        const nk = normalizeOverrideKey(key)
        if (nk === "")
            return
        const next = Object.assign({}, matugenOverrides || ({}))
        const clean = {}
        if (entry && typeof entry.scheme === "string" && entry.scheme.startsWith("scheme-"))
            clean.scheme = entry.scheme
        if (entry && typeof entry.contrast === "number" && isFinite(entry.contrast))
            clean.contrast = Math.round(Math.max(-1.0, Math.min(1.0, entry.contrast)) * 100) / 100
        if (entry && typeof entry.accent === "string" && /^#[0-9a-fA-F]{6}$/.test(entry.accent.trim()))
            clean.accent = entry.accent.trim().toUpperCase()
        if (Object.keys(clean).length === 0)
            delete next[nk]
        else
            next[nk] = clean
        matugenOverrides = next
        matugenOverridesRev++
        saveMatugenOverrides()
    }

    function clearMatugenOverride(key: string) {
        const nk = normalizeOverrideKey(key)
        if (nk === "" || !matugenOverrides || !matugenOverrides[nk])
            return
        const next = Object.assign({}, matugenOverrides)
        delete next[nk]
        matugenOverrides = next
        matugenOverridesRev++
        saveMatugenOverrides()
    }

    function clearAllMatugenOverrides() {
        if (!matugenOverrides || Object.keys(matugenOverrides).length === 0)
            return
        matugenOverrides = ({})
        matugenOverridesRev++
        saveMatugenOverrides()
    }

    // Dynamic palette populated from themes/matugen-colors.json (generated by
    // themes/matugen.ps1 on wallpaper change and startup sync). Empty strings
    // fall back to the default blue accent and white text-on-accent.
    property string dynamicAccent: ""
    property string dynamicOnAccent: ""
    property string dynamicAccentContainer: ""
    property string activePaletteImage: ""
    property string activePaletteScheme: ""
    property string activePaletteOverrideKey: ""

    readonly property string palettePath: decodeURIComponent(
        Qt.resolvedUrl("matugen-colors.json").toString().replace(/^file:\/{2,3}/, "").replace(/\//g, "\\")
    )

    function _contrastOnHex(hex: string): string {
        const m = String(hex || "").trim().match(/^#?([0-9a-fA-F]{2})([0-9a-fA-F]{2})([0-9a-fA-F]{2})$/)
        if (!m) return "#FFFFFF"
        const r = parseInt(m[1], 16) / 255.0
        const g = parseInt(m[2], 16) / 255.0
        const b = parseInt(m[3], 16) / 255.0
        return (0.2126 * r + 0.7152 * g + 0.0722 * b) > 0.56 ? "#11131A" : "#FFFFFF"
    }

    function reloadPalette() {
        try {
            const raw = FileStore.read(palettePath)
            if (!raw) {
                dynamicAccent = ""
                dynamicOnAccent = ""
                dynamicAccentContainer = ""
                activePaletteImage = ""
                activePaletteScheme = ""
                activePaletteOverrideKey = ""
                return
            }
            const parsed = JSON.parse(raw)
            const mode = root.dark ? "dark" : "light"
            const ovAccent = (typeof parsed?.override_accent === "string" && /^#[0-9a-fA-F]{6}$/.test(parsed.override_accent))
                ? parsed.override_accent : ""
            const primary = ovAccent !== "" ? ovAccent : (parsed?.colors?.primary?.[mode]?.color || "")
            const onPrimary = ovAccent !== "" ? _contrastOnHex(ovAccent) : (parsed?.colors?.on_primary?.[mode]?.color || "")
            const container = parsed?.colors?.primary_container?.[mode]?.color || ""
            activePaletteImage = String(parsed?.image || "")
            activePaletteScheme = String(parsed?.applied_scheme || "")
            activePaletteOverrideKey = String(parsed?.override_key || "")
            if (primary !== "") {
                dynamicAccent = primary
                dynamicOnAccent = onPrimary
                dynamicAccentContainer = container
            } else {
                dynamicAccent = ""
                dynamicOnAccent = ""
                dynamicAccentContainer = ""
            }
        } catch (e) {
            dynamicAccent = ""
            dynamicOnAccent = ""
            dynamicAccentContainer = ""
            activePaletteImage = ""
            activePaletteScheme = ""
            activePaletteOverrideKey = ""
        }
    }

    Component.onCompleted: {
        loadUniversalSettings()
        loadMatugenOverrides()
        reloadPalette()
    }
    onDarkChanged: reloadPalette()

    colors {
        text: dark ? "#FFFFFF" : Qt.alpha("#000000", 0.894)
        textSecondary: dark ? Qt.alpha("#FFFFFF", 0.77) : Qt.alpha("#000000", 0.62)
        textTertiary: dark ? Qt.alpha("#FFFFFF", 0.53) : Qt.alpha("#000000", 0.447)
        textDisabled: dark ? Qt.alpha("#FFFFFF", 0.36) : Qt.alpha("#000000", 0.36)
        textOnAccent: root.dynamicOnAccent !== "" ? root.dynamicOnAccent : "#FFFFFF"
        background: dark ? "#171923" : "#F3F3F3"
        backgroundSecondary: dark ? Qt.alpha("#FFFFFF", 0.05) : Qt.alpha("#000000", 0.024)
        card: dark ? Qt.alpha("#FFFFFF", 0.06) : Qt.alpha("#FFFFFF", 0.7)
        cardBorder: dark ? Qt.alpha("#FFFFFF", 0.09) : Qt.alpha("#000000", 0.06)
        border: dark ? Qt.alpha("#FFFFFF", 0.14) : "#D9D9D9"
        divider: dark ? Qt.alpha("#FFFFFF", 0.09) : Qt.alpha("#000000", 0.06)
        hover: dark ? Qt.alpha("#FFFFFF", 0.10) : Qt.alpha("#000000", 0.035)
        pressed: dark ? Qt.alpha("#FFFFFF", 0.14) : Qt.alpha("#000000", 0.024)
        selected: dark ? Qt.alpha("#FFFFFF", 0.13) : Qt.alpha("#000000", 0.035)
        control: dark ? Qt.alpha("#FFFFFF", 0.07) : Qt.alpha("#FFFFFF", 0.7)
        controlHover: dark ? Qt.alpha("#FFFFFF", 0.11) : Qt.alpha("#F9F9F9", 0.5)
        controlPressed: dark ? Qt.alpha("#FFFFFF", 0.15) : Qt.alpha("#F9F9F9", 0.3)
        controlBorder: dark ? Qt.alpha("#FFFFFF", 0.09) : Qt.alpha("#000000", 0.06)
        smoke: Qt.alpha("#000000", 0.3)
        accent: root.dynamicAccent !== "" ? root.dynamicAccent : "#5EA0FF"
        success: dark ? "#6CCB5F" : "#0F7B0F"
        warning: dark ? "#FCE100" : "#9D5D00"
        critical: dark ? "#FF6464" : "#C42B1C"
    }

    bar {
        background: Qt.alpha(colors.background, 0.78)
        border: colors.border
        font.family: "Google Sans Flex"
        font.pixelSize: root.barFontSize
        font.weight: 650
        font.variableAxes: ({ "ROND": 60 })
        iconFont.family: "Segoe Fluent Icons"
        iconFont.pixelSize: 18
        iconFont.weight: 600
    }

    popup {
        background: Qt.rgba(0.03, 0.03, 0.05, 0.28)
        border: colors.border
        radius: root.popupRadiusPref
        gap: 10
        openDuration: 180
        closeDuration: 140
        font.family: "Google Sans Flex"
        font.weight: 600
        font.variableAxes: ({ "ROND": 60 })
        iconFont.family: "Segoe Fluent Icons"
        iconFont.weight: 500
    }

    menu {
        background: Qt.rgba(0.03, 0.03, 0.05, 0.28)
        border: colors.border
        radius: root.popupRadiusPref
        font.family: "Google Sans Flex"
        font.pixelSize: 13
        font.weight: 600
        font.variableAxes: ({ "ROND": 60 })
        openDuration: 150
    }
}
