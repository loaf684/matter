pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Shapes
import Yasb
import Yasb.Bar
import Yasb.Common
import Yasb.Themes

// The current lyric line of what's playing, on the bar; click for the full lyrics.
// Synced lines come from LRCLIB (lrclib.net), plain ones from lyrics.ovh as fallback.
// The widget only shows while music is playing, and fetches once per track.
Item {
    id: lyrics

    component Settings: QtObject {
        required property Theme theme

        // The widest the lyric line gets on the bar before it elides
        property int barMaxWidth: 380
        property int popupWidth: 432
        property int popupHeight: 500
        // LRCLIB asks every client to say who it is
        property string userAgent: "YASB-Lyrics/1.0 (YASB widget)"
        // Genius pages refuse non-browser clients, so its requests go out as a browser
        property string browserUserAgent: "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36"
        // How lines read on the bar and in the popup: original script, romanized, or translated
        property string defaultMode: "original"
        property string targetLang: "en"
        // Optional lead/lag fine-tune in seconds (positive shows lyrics slightly earlier)
        property real syncOffset: 0.0
        // Optional email for the translation service's free tier; empty uses the anonymous quota
        property string translateEmail: ""

        property color textColor: theme.colors.text
        property color secondaryTextColor: theme.colors.textSecondary
        property color tertiaryTextColor: theme.colors.textTertiary
        property color accentColor: theme.colors.accent
        property color textOnAccentColor: theme.colors.textOnAccent
        property color cardColor: theme.colors.card
        property color cardBorderColor: theme.colors.cardBorder
        property color dividerColor: theme.colors.divider
        property color hoverColor: theme.colors.hover
        property font iconFont
        iconFont.family: theme.iconFontFamily
        iconFont.pixelSize: theme.bar.iconFont.pixelSize + theme.iconSizeAdjust
        iconFont.weight: theme.bar.iconFont.weight
        iconFont.variableAxes: theme.bar.iconFont.variableAxes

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
        property font popupTitleFont
        popupTitleFont.family: theme.popup.font.family
        popupTitleFont.pixelSize: 15
        popupTitleFont.weight: 750
        popupTitleFont.variableAxes: theme.popup.font.variableAxes
        property font popupSmallFont
        popupSmallFont.family: theme.popup.font.family
        popupSmallFont.pixelSize: 12
        popupSmallFont.weight: theme.popup.font.weight
        popupSmallFont.variableAxes: theme.popup.font.variableAxes
    }

    required property BarBase bar
    readonly property Theme theme: bar.theme
    readonly property Settings settings: Settings {
        theme: lyrics.theme
    }
    // Last in-popup Original/Romanized/Translated choice, restored at boot
    readonly property DataFolder modeStore: DataFolder {}
    readonly property string modePath: modeStore.file("lyrics_mode.txt")
    readonly property string offsetPath: modeStore.file("sync_offset.txt")

    readonly property string edge: bar.edge
    readonly property bool isPlaying: player.playing
    readonly property bool shown: player.available && (player.playing || popup.visible) && player.title !== ""

    // Synced lines as [{time, text}], or plain lines as [text] when no sync exists
    property var synced: []
    property var plain: []
    // idle, loading, ok or none for the current track
    property string fetchState: "idle"
    property string requestedKey: ""
    property int requestId: 0
    // Whether the user manually scrolled away from the active line
    property bool manualScroll: false
    property bool programmaticScroll: false
    property real openedAt: 0
    property real lastScrollAt: 0
    // Playback time anchored to real wall-clock (Date.now()) so Qt timer jitter never
    // causes cumulative sync drift, tightly tracked to Windows SMTC (player.position).
    property real elapsedSec: 0
    property real anchorSec: 0
    property double anchorMs: 0
    property real lastSmtcPos: -1
    property double lastSeekAt: 0
    property real lastSeekTarget: 0
    property double googleBlockedUntil: 0
    property double geniusBlockedUntil: 0
    property string displayMode: settings.defaultMode
    property real syncOffset: settings.syncOffset
    property var translations: []
    property bool translating: false
    property bool translatedFetched: false
    // Session cache of machine translations, keyed by source|target|line, so reopening a track never re-translates it
    property var translationCache: ({})
    // Lines fetched for the romanized and translated modes, synced when the source had timing
    property var romSynced: []
    property var romPlain: []
    property var transSynced: []
    property var transPlain: []
    property bool romFetched: false

    readonly property string trackKey: player.title + "|" + player.artist + "|" + player.albumTitle
    readonly property real lyricSec: Math.max(0, elapsedSec + syncOffset)
    readonly property int currentIndex: {
        if (synced.length > 0) {
            let index = -1
            for (let i = 0; i < synced.length; i++) {
                if (synced[i].time <= lyricSec)
                    index = i
                else
                    break
            }
            return index
        }
        if (plain.length > 0) {
            // Estimate by position when the track length is known, else by a typical line length
            const raw = player.duration > 0 ? lyricSec / player.duration * plain.length : lyricSec / 4.5
            return Math.max(0, Math.min(plain.length - 1, Math.floor(raw)))
        }
        return -1
    }
    readonly property string currentLine: {
        void translations
        void transSynced
        void transPlain
        void romSynced
        void romPlain
        void displayMode
        if (fetchState === "loading")
            return "Fetching lyrics…"
        let raw = ""
        let index = currentIndex
        if (synced.length > 0) {
            // Before the first timed line (the intro), the first line is already up
            index = currentIndex >= 0 ? currentIndex : 0
            raw = synced[index].text
        } else if (currentIndex >= 0) {
            raw = plain[currentIndex]
        }
        // No lyrics (yet): show no text rather than the track title as a fake lyric
        return displayLine(raw, index)
    }

    // ROMANIZE-BEGIN
    function detectScript(text) {
        let kana = false, hangul = false, han = false, cyr = false, greek = false, arabic = false, hebrew = false, deva = false
        for (const ch of text) {
            const c = ch.codePointAt(0)
            if ((c >= 0x3040 && c <= 0x30FF) || (c >= 0x31F0 && c <= 0x31FF))
                kana = true
            else if (c >= 0xAC00 && c <= 0xD7A3)
                hangul = true
            else if (c >= 0x4E00 && c <= 0x9FFF)
                han = true
            else if (c >= 0x0400 && c <= 0x04FF)
                cyr = true
            else if (c >= 0x0370 && c <= 0x03FF)
                greek = true
            else if ((c >= 0x0600 && c <= 0x06FF) || (c >= 0x750 && c <= 0x77F) || (c >= 0xFB50 && c <= 0xFDFF) || (c >= 0xFE70 && c <= 0xFEFF))
                arabic = true
            else if (c >= 0x0590 && c <= 0x05FF)
                hebrew = true
            else if (c >= 0x0900 && c <= 0x097F)
                deva = true
        }
        if (kana)
            return "ja"
        if (hangul)
            return "ko"
        if (han)
            return "zh"
        if (cyr)
            return "ru"
        if (greek)
            return "el"
        if (arabic)
            return "ar"
        if (hebrew)
            return "he"
        if (deva)
            return "hi"
        return "en"
    }

    function mapChars(text, map) {
        let out = ""
        for (const ch of text) {
            const mapped = map[ch] || map[ch.toLowerCase()]
            if (mapped)
                out += ch !== ch.toLowerCase() ? mapped[0].toUpperCase() + mapped.slice(1) : mapped
            else
                out += ch
        }
        return out
    }

    function kanaRomaji(text) {
        const kana = {
            "あ": "a", "い": "i", "う": "u", "え": "e", "お": "o",
            "か": "ka", "き": "ki", "く": "ku", "け": "ke", "こ": "ko",
            "が": "ga", "ぎ": "gi", "ぐ": "gu", "げ": "ge", "ご": "go",
            "さ": "sa", "し": "shi", "す": "su", "せ": "se", "そ": "so",
            "ざ": "za", "じ": "ji", "ず": "zu", "ぜ": "ze", "ぞ": "zo",
            "た": "ta", "ち": "chi", "つ": "tsu", "て": "te", "と": "to",
            "だ": "da", "ぢ": "ji", "づ": "zu", "で": "de", "ど": "do",
            "な": "na", "に": "ni", "ぬ": "nu", "ね": "ne", "の": "no",
            "は": "ha", "ひ": "hi", "ふ": "fu", "へ": "he", "ほ": "ho",
            "ば": "ba", "び": "bi", "ぶ": "bu", "べ": "be", "ぼ": "bo",
            "ぱ": "pa", "ぴ": "pi", "ぷ": "pu", "ぺ": "pe", "ぽ": "po",
            "ま": "ma", "み": "mi", "む": "mu", "め": "me", "も": "mo",
            "や": "ya", "ゆ": "yu", "よ": "yo",
            "ら": "ra", "り": "ri", "る": "ru", "れ": "re", "ろ": "ro",
            "わ": "wa", "ゐ": "wi", "ゑ": "we", "を": "o", "ん": "n",
            "ぁ": "a", "ぃ": "i", "ぅ": "u", "ぇ": "e", "ぉ": "o",
            "ゃ": "ya", "ゅ": "yu", "ょ": "yo", "ゎ": "wa"
        }
        const yoon = {
            "きゃ": "kya", "きゅ": "kyu", "きょ": "kyo",
            "しゃ": "sha", "しゅ": "shu", "しょ": "sho",
            "ちゃ": "cha", "ちゅ": "chu", "ちょ": "cho",
            "にゃ": "nya", "にゅ": "nyu", "にょ": "nyo",
            "ひゃ": "hya", "ひゅ": "hyu", "ひょ": "hyo",
            "みゃ": "mya", "みゅ": "myu", "みょ": "myo",
            "りゃ": "rya", "りゅ": "ryu", "りょ": "ryo",
            "ぎゃ": "gya", "ぎゅ": "gyu", "ぎょ": "gyo",
            "じゃ": "ja", "じゅ": "ju", "じょ": "jo",
            "びゃ": "bya", "びゅ": "byu", "びょ": "byo",
            "ぴゃ": "pya", "ぴゅ": "pyu", "ぴょ": "pyo"
        }
        text = text.replace(/[\u30A1-\u30F6]/g, ch => String.fromCharCode(ch.charCodeAt(0) - 0x60))
        const syllableAt = i => {
            if (i + 1 < text.length && yoon[text.substr(i, 2)])
                return yoon[text.substr(i, 2)]
            return kana[text[i]] || null
        }
        let out = ""
        let lastVowel = ""
        const push = s => {
            out += s
            for (const c of s) {
                if ("aiueo".includes(c))
                    lastVowel = c
            }
        }
        for (let i = 0; i < text.length; i++) {
            const ch = text[i]
            if (ch === "っ") {
                const next = syllableAt(i + 1)
                if (next) {
                    let pre = next[0]
                    if (next.startsWith("ch") || next.startsWith("ts"))
                        pre = "t"
                    out += pre
                }
                continue
            }
            if (ch === "ー") {
                out += lastVowel
                continue
            }
            if (ch === "ん") {
                const next = syllableAt(i + 1)
                push(next && "aiueoy".includes(next[0]) ? "n'" : "n")
                continue
            }
            const syl = syllableAt(i)
            if (syl) {
                push(syl)
                if (i + 1 < text.length && yoon[text.substr(i, 2)])
                    i++
            } else {
                out += ch
            }
        }
        return out
    }

    function hangulRomaji(text) {
        const initial = ["g", "kk", "n", "d", "tt", "r", "m", "b", "pp", "s", "ss", "", "j", "jj", "c", "k", "t", "p", "h"]
        const medial = ["a", "ae", "ya", "yae", "eo", "e", "yeo", "ye", "o", "wa", "wae", "oe", "yo", "u", "wo", "we", "wi", "yu", "eu", "ui", "i"]
        const final = ["", "k", "kk", "ks", "n", "nj", "nh", "t", "l", "lg", "lm", "lp", "ls", "lt", "lp", "lh", "m", "p", "ps", "t", "ss", "ng", "t", "ch", "k", "t", "p", "t"]
        let out = ""
        for (const ch of text) {
            const cp = ch.codePointAt(0)
            if (cp >= 0xAC00 && cp <= 0xD7A3) {
                const n = cp - 0xAC00
                out += initial[Math.floor(n / 588)] + medial[Math.floor(n % 588 / 28)] + final[n % 28]
            } else {
                out += ch
            }
        }
        return out
    }

    function romanizeLine(line) {
        const lang = detectScript(line)
        if (lang === "ko")
            return hangulRomaji(line)
        if (lang === "ja")
            return kanaRomaji(line)
        if (lang === "ru")
            return mapChars(line, {
                "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ё": "yo", "ж": "zh",
                "з": "z", "и": "i", "й": "y", "к": "k", "л": "l", "м": "m", "н": "n", "о": "o",
                "п": "p", "р": "r", "с": "s", "т": "t", "у": "u", "ф": "f", "х": "kh", "ц": "ts",
                "ч": "ch", "ш": "sh", "щ": "shch", "ъ": "'", "ы": "y", "ь": "'", "э": "e", "ю": "yu", "я": "ya",
                "і": "i", "ї": "yi", "є": "ye", "ґ": "g"
            })
        if (lang === "el") {
            // Greek digraphs sound as one letter: ου is "ou", ει and οι are "i"
            let t = line
            const digraphs = [["ου", "ou"], ["ει", "i"], ["οι", "i"], ["αι", "e"], ["αυ", "av"], ["ευ", "ev"], ["μπ", "b"], ["ντ", "d"], ["γκ", "g"]]
            for (const pair of digraphs) {
                t = t.split(pair[0]).join(pair[1])
                t = t.split(pair[0][0].toUpperCase() + pair[0][1]).join(pair[1][0].toUpperCase() + pair[1].slice(1))
            }
            return mapChars(t, {
                "α": "a", "β": "v", "γ": "g", "δ": "d", "ε": "e", "ζ": "z", "η": "i", "θ": "th",
                "ι": "i", "κ": "k", "λ": "l", "μ": "m", "ν": "n", "ξ": "x", "ο": "o", "π": "p",
                "ρ": "r", "σ": "s", "ς": "s", "τ": "t", "υ": "y", "φ": "ph", "χ": "ch", "ψ": "ps", "ω": "o",
                "ά": "a", "έ": "e", "ή": "i", "ί": "i", "ό": "o", "ύ": "y", "ώ": "o"
            })
        }
        if (lang === "ar")
            return mapChars(line, {
                "ا": "a", "آ": "a", "ب": "b", "ت": "t", "ث": "th", "ج": "j", "ح": "h", "خ": "kh",
                "د": "d", "ذ": "dh", "ر": "r", "ز": "z", "س": "s", "ش": "sh", "ص": "s", "ض": "d",
                "ط": "t", "ظ": "z", "ع": "'", "غ": "gh", "ف": "f", "ق": "q", "ك": "k", "ل": "l",
                "م": "m", "ن": "n", "ه": "h", "و": "w", "ي": "y", "ة": "h", "ى": "a", "ؤ": "w", "ئ": "y", "ء": "'"
            })
        if (lang === "he")
            return mapChars(line, {
                "א": "'", "ב": "b", "ג": "g", "ד": "d", "ה": "h", "ו": "v", "ז": "z", "ח": "ch",
                "ט": "t", "י": "y", "כ": "k", "ך": "k", "ל": "l", "מ": "m", "ם": "m", "נ": "n",
                "ן": "n", "ס": "s", "ע": "'", "פ": "p", "ף": "p", "צ": "ts", "ץ": "ts", "ק": "q", "ר": "r", "ש": "sh", "ת": "t"
            })
        return line
    }
    // ROMANIZE-END

    // The line to highlight: timed variant lines by elapsed time, plain variants proportionally, else the synced index
    function effectiveIndex(): int {
        if (displayMode === "romanized" && romSynced.length > 0)
            return timedIndex(romSynced)
        if (displayMode === "romanized" && romPlain.length > 0)
            return plainIndexFor(romPlain.length)
        if (displayMode === "translated" && transSynced.length > 0)
            return timedIndex(transSynced)
        if (displayMode === "translated" && transPlain.length > 0)
            return plainIndexFor(transPlain.length)
        return currentIndex
    }

    function timedIndex(lines: var): int {
        let idx = 0
        for (let i = 0; i < lines.length; i++) {
            if (lines[i].time <= lyricSec)
                idx = i
            else
                break
        }
        return idx
    }

    function plainIndexFor(count: int): int {
        const raw = player.duration > 0 ? lyricSec / player.duration * count : lyricSec / 4.5
        return Math.max(0, Math.min(count - 1, Math.floor(raw)))
    }

    function displayLine(line: string, index: int): string {
        if (displayMode === "romanized") {
            if (romSynced.length > 0)
                return romSynced[timedIndex(romSynced)].text
            if (romPlain.length > 0)
                return romPlain[plainIndexFor(romPlain.length)]
            return romanizeLine(line)
        }
        if (displayMode === "translated") {
            if (transSynced.length > 0)
                return transSynced[timedIndex(transSynced)].text
            if (transPlain.length > 0)
                return transPlain[plainIndexFor(transPlain.length)]
            return index >= 0 && translations[index] ? translations[index] : romanizeLine(line)
        }
        return line
    }

    function normLatin(s) {
        return s.toLowerCase().replace(/[^a-z0-9]+/g, " ").replace(/\s+/g, " ").trim()
    }

    function bigramSim(a, b) {
        if (!a || !b)
            return 0
        const grams = (t) => {
            const m = new Map()
            for (let i = 0; i + 1 < t.length; i++) {
                const g = t.substr(i, 2)
                m.set(g, (m.get(g) || 0) + 1)
            }
            return m
        }
        const ga = grams(a), gb = grams(b)
        let hit = 0
        for (const entry of ga)
            hit += Math.min(entry[1], gb.get(entry[0]) || 0)
        return 2 * hit / (Math.max(1, a.length - 1) + Math.max(1, b.length - 1))
    }

    // Align plain variant lines onto the synced timeline. Romanized variants align by text
    // similarity (monotonic DP, unmatched lines interpolated between anchors); translations
    // align by relative position over the synced timestamps, which follows the song's pacing.
    function alignTimed(syncedLines, plainLines, useSimilarity) {
        if (plainLines.length === 0)
            return []
        if (syncedLines.length === 0)
            return plainLines.map((text, i) => ({ "time": i * 4.5, "text": text }))
        if (!useSimilarity) {
            return plainLines.map((text, i) => {
                const f = plainLines.length > 1 ? i / (plainLines.length - 1) : 0
                const x = f * (syncedLines.length - 1)
                const lo = Math.floor(x)
                const hi = Math.min(syncedLines.length - 1, lo + 1)
                const t = syncedLines[lo].time + (syncedLines[hi].time - syncedLines[lo].time) * (x - lo)
                return { "time": t, "text": text }
            })
        }
        const aSide = syncedLines.map(entry => normLatin(romanizeLine(entry.text)))
        const bSide = plainLines.map(text => normLatin(text))
        const n = aSide.length, m = bSide.length, gap = -0.2
        const dp = []
        const choice = []
        for (let i = 0; i <= n; i++) {
            dp.push(new Array(m + 1).fill(0))
            choice.push(new Array(m + 1).fill(0))
        }
        for (let i = 1; i <= n; i++) {
            dp[i][0] = dp[i - 1][0] + gap
            choice[i][0] = 1
        }
        for (let j = 1; j <= m; j++) {
            dp[0][j] = dp[0][j - 1] + gap
            choice[0][j] = 2
        }
        for (let i = 1; i <= n; i++) {
            for (let j = 1; j <= m; j++) {
                const diag = dp[i - 1][j - 1] + bigramSim(aSide[i - 1], bSide[j - 1]) - 0.35
                const up = dp[i - 1][j] + gap
                const left = dp[i][j - 1] + gap
                if (diag >= up && diag >= left) {
                    dp[i][j] = diag
                    choice[i][j] = 0
                } else if (up >= left) {
                    dp[i][j] = up
                    choice[i][j] = 1
                } else {
                    dp[i][j] = left
                    choice[i][j] = 2
                }
            }
        }
        const matchTime = new Array(m).fill(-1)
        let i = n, j = m
        while (i > 0 || j > 0) {
            const c = choice[i][j]
            if (c === 0 && i > 0 && j > 0) {
                matchTime[j - 1] = syncedLines[i - 1].time
                i--
                j--
            } else if (c === 1 && i > 0) {
                i--
            } else if (j > 0) {
                j--
            } else {
                break
            }
        }
        const out = plainLines.map((text, idx) => ({ "time": matchTime[idx], "text": text }))
        for (let k = 0; k < m; k++) {
            if (out[k].time >= 0)
                continue
            let p = k - 1
            while (p >= 0 && out[p].time < 0)
                p--
            let q = k + 1
            while (q < m && out[q].time < 0)
                q++
            if (p >= 0 && q < m)
                out[k].time = out[p].time + (out[q].time - out[p].time) * (k - p) / (q - p)
            else if (p >= 0)
                out[k].time = out[p].time + (k - p) * 4
            else if (q < m)
                out[k].time = Math.max(0, out[q].time - (q - k) * 4)
            else
                out[k].time = k * 4
        }
        return out
    }

    function lineTexts(): var {
        return synced.length > 0 ? synced.map(entry => entry.text) : plain
    }

    function sourceLang(): string {
        for (const line of lineTexts()) {
            const script = detectScript(line)
            if (script !== "en")
                return script
        }
        return detectScript(player.title + " " + player.artist)
    }

    // GENIUS-BEGIN
    function geniusPlain(html) {
        // The lyrics sit in a JSON string inside the page's own JSON (so quotes are \"-escaped):
        // find the "html" value after "lyricsData", read to its \" terminator, then JSON-parse it
        for (let at = html.indexOf("lyricsData"); at >= 0; at = html.indexOf("lyricsData", at + 1)) {
            const keyAt = html.indexOf("html", at)
            if (keyAt < 0)
                return []
            const colon = html.indexOf(":", keyAt)
            let i = colon >= 0 ? html.indexOf("\"", colon) : -1
            if (i < 0)
                continue
            i++
            let raw = ""
            while (i < html.length) {
                const ch = html[i]
                const nx = html[i + 1]
                if (ch === "\\" && nx === "\"" && (html[i + 2] === "," || html[i + 2] === "}" || html[i + 2] === "]"))
                    break
                if (ch === "\\") {
                    raw += ch + nx
                    i += 2
                } else {
                    raw += ch
                    i++
                }
            }
            let body
            try {
                body = JSON.parse('"' + raw + '"')
            } catch (e) {
                continue
            }
            if (body.length < 100)
                continue
            return finishGenius(body)
        }
        return []
    }

    function finishGenius(body) {
        const text = body.replace(/\\n/g, "\n").replace(/<br\s*\/?>/gi, "\n").replace(/<[^>]*>/g, "")
            .replace(/&quot;/g, '"').replace(/&apos;/g, "'").replace(/&#39;/g, "'")
            .replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&nbsp;/g, " ")
            .replace(/&#x([0-9a-fA-F]+);/g, (whole, hex) => String.fromCodePoint(parseInt(hex, 16)))
            .replace(/&#(\d+);/g, (whole, dec) => String.fromCodePoint(parseInt(dec, 10)))
            .replace(/&amp;/g, "&")
        return text.split("\n").map(line => line.trim()).filter(line => line !== "" && !/^\[.*\]$/.test(line))
    }
    // GENIUS-END

    // A community romanized or translated version of this track, searched in LRCLIB first
    // (synced when the entry has timing), then on Genius (plain lines). Validated by script,
    // track requestId, duration proximity, and line-count sanity so wrong versions never desync.
    function fetchVariant(kind: string, id: int, done: var) {
        if (id !== requestId)
            return
        const langName = settings.targetLang === "en" ? "English" : settings.targetLang
        const marker = kind === "romanized" ? "romanized" : "translation"
        const query = `${cleanTitle(player.title)} ${cleanArtist(player.artist)} ${kind === "romanized" ? "romanized" : langName + " translation"}`
        get(`https://lrclib.net/api/search?q=${encodeURIComponent(query)}`, (status, text) => {
            if (id !== requestId)
                return
            if (status === 200) {
                try {
                    let bestTimed = null
                    let bestTimedDiff = 1e9
                    let bestPlain = null
                    for (const item of JSON.parse(text)) {
                        const name = `${item.trackName || item.name || ""}`.toLowerCase()
                        const markerOk = kind === "romanized" ? name.includes("romanized") || name.includes("romaji") : name.includes(marker)
                        if (!markerOk || item.instrumental)
                            continue
                        const first = `${item.plainLyrics || item.syncedLyrics || ""}`.split("\n")
                            .map(line => line.replace(/^\[[^\]]*\]/, "").trim()).find(line => line !== "") || ""
                        if (detectScript(first) !== "en")
                            continue
                        const timed = parseLrc(item.syncedLyrics || "")
                        const plainLines = splitPlain(item.plainLyrics || "")
                        if (timed.length > 0) {
                            const durDiff = player.duration > 0 && item.duration > 0 ? Math.abs(item.duration - player.duration) : 0
                            // Skip synced variants from a completely different edit/length
                            if (durDiff <= 12 && durDiff < bestTimedDiff) {
                                bestTimedDiff = durDiff
                                bestTimed = timed
                            }
                        } else if (bestPlain === null && plainLines.length > 0) {
                            bestPlain = plainLines
                        }
                    }
                    if (bestTimed !== null) {
                        if (kind === "romanized")
                            romSynced = bestTimed
                        else
                            transSynced = bestTimed
                        done(true)
                        return
                    }
                    if (bestPlain !== null) {
                        const countOk = synced.length === 0
                            || (bestPlain.length >= synced.length * 0.65 && bestPlain.length <= synced.length * 1.45)
                        if (kind === "romanized") {
                            if (synced.length > 0)
                                romSynced = alignTimed(synced, bestPlain, true)
                            else
                                romPlain = bestPlain
                            done(true)
                            return
                        } else if (countOk) {
                            if (synced.length > 0)
                                transSynced = alignTimed(synced, bestPlain, false)
                            else
                                transPlain = bestPlain
                            done(true)
                            return
                        }
                    }
                } catch (e) {
                }
            }
            fetchGeniusVariant(kind, id, done)
        })
    }

    function fetchGeniusVariant(kind: string, id: int, done: var) {
        if (id !== requestId)
            return
        if (Date.now() < geniusBlockedUntil) {
            done(false)
            return
        }
        const langName = settings.targetLang === "en" ? "English" : settings.targetLang
        const suffix = kind === "romanized" ? "romanized" : `${langName} Translation`
        const title = cleanTitle(player.title)
        const artist = cleanArtist(player.artist)
        const queries = [`${artist} ${title} ${suffix}`, `${title} ${suffix}`]
        const attempt = index => {
            if (id !== requestId)
                return
            if (index >= queries.length) {
                done(false)
                return
            }
            get(`https://genius.com/api/search?q=${encodeURIComponent(queries[index])}`, (status, text) => {
                if (id !== requestId)
                    return
                if (status === 403 || status === 429) {
                    geniusBlockedUntil = Date.now() + 10 * 60 * 1000
                    done(false)
                    return
                }
                let url = ""
                if (status === 200) {
                    try {
                        for (const hit of JSON.parse(text).response.hits || []) {
                            const result = hit.result || {}
                            const fullTitle = `${result.full_title || ""}`.toLowerCase()
                            if (kind === "romanized" ? fullTitle.includes("romanized") || fullTitle.includes("romaji") : fullTitle.includes("translation")) {
                                url = result.url || ""
                                break
                            }
                        }
                    } catch (e) {
                    }
                }
                if (url === "") {
                    attempt(index + 1)
                    return
                }
                get(url, (pageStatus, html) => {
                    if (id !== requestId)
                        return
                    const lines = pageStatus === 200 ? geniusPlain(html) : []
                    if (lines.length === 0) {
                        done(false)
                        return
                    }
                    if (kind === "romanized") {
                        if (synced.length > 0)
                            romSynced = alignTimed(synced, lines, true)
                        else
                            romPlain = lines
                        done(true)
                    } else {
                        // Only accept plain Genius translation over synced lyrics when line structure matches;
                        // otherwise let line-by-line translation preserve exact synced LRC timestamps
                        if (synced.length > 0) {
                            if (lines.length < synced.length * 0.65 || lines.length > synced.length * 1.45) {
                                done(false)
                                return
                            }
                            transSynced = alignTimed(synced, lines, false)
                        } else {
                            transPlain = lines
                        }
                        done(true)
                    }
                }, settings.browserUserAgent)
            }, settings.browserUserAgent)
        }
        attempt(0)
    }

    function fetchRomanized() {
        if (romFetched)
            return
        const lines = lineTexts()
        if (lines.length === 0 || sourceLang() === "en")
            return
        const id = requestId
        romFetched = true
        fetchVariant("romanized", id, ok => {
            if (id !== requestId)
                return
            if (!ok)
                romFetched = false
        })
    }

    // One line through Google's endpoint first (with automatic cooldown on 429/403), MyMemory as fallback
    function translateLine(line: string, src: string, done: var) {
        const useMyMemory = () => {
            const email = settings.translateEmail !== "" ? `&email=${encodeURIComponent(settings.translateEmail)}` : ""
            get(`https://api.mymemory.translated.net/get?q=${encodeURIComponent(line)}&langpair=${src}|${settings.targetLang}${email}`, (status2, text2) => {
                let result = line
                if (status2 === 200) {
                    try {
                        const translated = JSON.parse(text2).responseData.translatedText
                        if (translated && !/INVALID|QUERY LENGTH|NO QUERY|MYMEMORY WARNING/i.test(translated))
                            result = translated
                    } catch (e) {
                    }
                }
                done(result)
            })
        }
        if (Date.now() < googleBlockedUntil) {
            useMyMemory()
            return
        }
        get(`https://translate.googleapis.com/translate_a/single?client=gtx&sl=${src}&tl=${settings.targetLang}&dt=t&q=${encodeURIComponent(line)}`, (status, text) => {
            if (status === 200) {
                try {
                    const parsed = JSON.parse(text)
                    let out = ""
                    for (const seg of parsed[0])
                        out += seg[0]
                    out = out.trim()
                    if (out !== "") {
                        done(out)
                        return
                    }
                } catch (e) {
                }
            } else if (status === 429 || status === 403) {
                googleBlockedUntil = Date.now() + 10 * 60 * 1000
            }
            useMyMemory()
        })
    }

    function translateViaMyMemory(id: int) {
        if (id !== requestId)
            return
        const lines = lineTexts()
        const src = sourceLang()
        translations = lines.map(() => "")
        translatedFetched = true
        if (src === settings.targetLang) {
            translations = lines.slice()
            translating = false
            return
        }
        // Start from the currently playing line so the visible line translates first,
        // and deduplicate identical lines (choruses) so each unique line is requested once
        const start = Math.max(0, Math.min(lines.length - 1, currentIndex))
        const order = []
        for (let k = start; k < lines.length; k++)
            order.push(k)
        for (let k = 0; k < start; k++)
            order.push(k)

        const filled = translations.slice()
        const queue = []
        const queuedIndices = ({})
        for (const idx of order) {
            const line = lines[idx]
            const cacheKey = `${src}|${settings.targetLang}|${line}`
            if (translationCache[cacheKey]) {
                filled[idx] = translationCache[cacheKey]
            } else if (settings.targetLang === "en" && detectScript(line) === "en") {
                filled[idx] = line
            } else {
                if (!queuedIndices[cacheKey]) {
                    queuedIndices[cacheKey] = []
                    queue.push({ key: cacheKey, line: line })
                }
                queuedIndices[cacheKey].push(idx)
            }
        }
        translations = filled

        let pos = 0
        const step = () => {
            if (id !== requestId)
                return
            if (pos >= queue.length) {
                translating = false
                return
            }
            const job = queue[pos++]
            translateLine(job.line, src, translated => {
                if (id !== requestId)
                    return
                if (translated !== job.line) {
                    const cache = Object.assign({}, translationCache)
                    cache[job.key] = translated
                    translationCache = cache
                }
                const copy = translations.slice()
                for (const idx of queuedIndices[job.key])
                    copy[idx] = translated
                translations = copy
                step()
            })
        }
        step()
    }

    function fetchTranslations() {
        if (translating || translatedFetched)
            return
        if (lineTexts().length === 0)
            return
        if (transSynced.length > 0 || transPlain.length > 0) {
            translatedFetched = true
            return
        }
        const id = requestId
        translating = true
        fetchVariant("translated", id, ok => {
            if (id !== requestId)
                return
            if (ok) {
                translatedFetched = true
                translating = false
            } else {
                translateViaMyMemory(id)
            }
        })
    }

    function splitPlain(text: string): var {
        return text.split("\n").map(line => line.trim()).filter(line => line.length > 0)
    }

    function parseLrc(text: string): var {
        const out = []
        let offsetSec = 0
        const offsetMatch = text.match(/\[offset:\s*([+-]?\d+)\s*\]/i)
        if (offsetMatch)
            offsetSec = parseInt(offsetMatch[1], 10) / 1000
        for (const rawLine of text.split(/\r?\n/)) {
            const stamps = /\[(\d+):([\d.]+)\]/g
            const times = []
            let match = stamps.exec(rawLine)
            while (match !== null) {
                times.push(parseFloat(match[1]) * 60 + parseFloat(match[2]))
                match = stamps.exec(rawLine)
            }
            if (times.length === 0)
                continue
            const body = rawLine.replace(/\[\d+:[\d.]+\]/g, "").trim()
            if (body === "")
                continue
            for (const t of times)
                out.push({ time: Math.max(0, t - offsetSec), text: body })
        }
        out.sort((a, b) => a.time - b.time)
        return out
    }

    function get(url: string, done: var, ua: string) {
        const xhr = new XMLHttpRequest()
        xhr.open("GET", url)
        xhr.setRequestHeader("User-Agent", ua || settings.userAgent)
        xhr.onreadystatechange = () => {
            if (xhr.readyState === XMLHttpRequest.DONE)
                done(xhr.status, xhr.responseText)
        }
        xhr.send()
    }

    function loadPlain(id: int) {
        const artist = cleanArtist(player.artist) || player.artist
        const url = `https://api.lyrics.ovh/v1/${encodeURIComponent(artist)}/${encodeURIComponent(cleanTitle(player.title))}`
        get(url, (status, text) => {
            if (id !== requestId)
                return
            if (status === 200) {
                try {
                    const lines = splitPlain(JSON.parse(text).lyrics || "")
                    if (lines.length > 0) {
                        fetchState = "ok"
                        plain = lines
                        syncFromPlayer(false)
                        return
                    }
                } catch (e) {
                }
            }
            fetchState = "none"
        })
    }

    function sampleScript(item: var): string {
        const text = `${item.syncedLyrics || item.plainLyrics || ""}`
        for (const raw of text.split(/\r?\n/)) {
            const clean = raw.replace(/^(\[\d+:[\d.]+\])+\s*/, "").trim()
            if (clean === "")
                continue
            const s = detectScript(clean)
            if (s !== "en")
                return s
        }
        return "en"
    }

    // The search hit to use: synced beats plain, native-script beats romaji/translation uploads
    // when both exist at matching length, and a hit near the track's length beats a far one.
    // When a matching synced Latin/romaji sibling is in the same results, cache it for Romanized mode.
    function pickBest(results: var): var {
        let best = null
        let bestScore = -1
        let bestRomaji = null
        let bestRomajiScore = -1
        for (const item of results) {
            if (item.instrumental)
                continue
            const hasSync = (item.syncedLyrics || "").trim() !== ""
            const hasPlain = (item.plainLyrics || "").trim() !== ""
            if (!hasSync && !hasPlain)
                continue
            const name = `${item.trackName || item.name || ""}`.toLowerCase()
            const isVariantTag = name.includes("romanized") || name.includes("romaji") || name.includes("translation")
            const script = sampleScript(item)
            let score = hasSync ? 100 : 10
            if (player.duration > 0 && item.duration > 0)
                score -= Math.min(60, Math.abs(item.duration - player.duration) * 2)
            // Prefer true original native-script lyrics over romaji uploads so Translated mode detects source language
            if (script !== "en")
                score += 15
            if (isVariantTag)
                score -= 25
            if (score > bestScore) {
                bestScore = score
                best = item
            }
            if (hasSync && script === "en" && !name.includes("translation")) {
                let rScore = 100
                if (player.duration > 0 && item.duration > 0)
                    rScore -= Math.min(60, Math.abs(item.duration - player.duration) * 2)
                if (name.includes("romanized") || name.includes("romaji"))
                    rScore += 10
                if (rScore > bestRomajiScore) {
                    bestRomajiScore = rScore
                    bestRomaji = item
                }
            }
        }
        if (best !== null && bestRomaji !== null && sampleScript(best) !== "en") {
            const bestDur = best.duration || player.duration || 0
            const romDur = bestRomaji.duration || 0
            if (bestDur === 0 || romDur === 0 || Math.abs(bestDur - romDur) <= 8) {
                const timedRom = parseLrc(bestRomaji.syncedLyrics || "")
                if (timedRom.length > 0) {
                    romSynced = timedRom
                    romFetched = true
                }
            }
        }
        return best
    }

    // Players caption titles with things like "Song (Official Lyric Video)" and artists as
    // "Artist - Topic" or "Artist feat. Guest"; neither matches a lyrics library as-is
    function cleanTitle(title: string): string {
        return title.replace(/\s*[-\u2013|]\s*(Official|Original|Lyric|Lyrics|Audio|Music Video|Music|Video|MV|HD|4K|Visualizer).*$/i, "")
            .replace(/\s*[\(\[][^)\]]*(Official|Original|Lyrics?|Audio|Video|HD|4K)[^)\]]*[\)\]]\s*$/i, "").trim()
    }

    function cleanArtist(artist: string): string {
        return artist.replace(/\s*-\s*Topic\s*$/i, "").replace(/VEVO\s*$/i, "")
            .split(/\s+(?:feat\.|ft\.|with)\s+/i)[0].split(",")[0].trim()
    }

    function applyLyrics(best: var): bool {
        const timed = parseLrc(best.syncedLyrics || "")
        if (timed.length > 0) {
            fetchState = "ok"
            synced = timed
            syncFromPlayer(false)
            return true
        }
        const lines = splitPlain(best.plainLyrics || "")
        if (lines.length > 0) {
            fetchState = "ok"
            plain = lines
            syncFromPlayer(false)
            return true
        }
        return false
    }

    function setClock(sec: real) {
        const clamped = player.duration > 0 ? Math.max(0, Math.min(player.duration, sec)) : Math.max(0, sec)
        anchorSec = clamped
        anchorMs = player.playing ? Date.now() : 0
        elapsedSec = clamped
    }

    function advanceClock() {
        if (!player.playing || !player.available)
            return
        const now = Date.now()
        if (anchorMs <= 0) {
            anchorSec = elapsedSec
            anchorMs = now
            return
        }
        const next = anchorSec + (now - anchorMs) / 1000
        elapsedSec = player.duration > 0 ? Math.min(player.duration, next) : next
    }

    function syncFromPlayer(force: bool) {
        if (!player.available)
            return
        const pos = player.position
        if (!force && pos === lastSmtcPos)
            return
        if (!force && Date.now() - lastSeekAt < 700 && Math.abs(pos - lastSeekTarget) > 2.0)
            return
        const prevSmtc = lastSmtcPos
        lastSmtcPos = pos
        // Frozen-timeline player stuck at 0: keep our running wall clock
        if (!force && pos === 0 && prevSmtc === 0)
            return
        if (force || !player.playing) {
            setClock(pos)
            return
        }
        advanceClock()
        const diff = pos - elapsedSec
        // Snap immediately when lagging behind SMTC (>0.25s) or on backward jumps/seeks (>0.5s ahead);
        // gently close minor forward lag (0.08–0.25s) without jittering backward on delayed SMTC packets
        if (diff > 0.25 || diff < -0.5)
            setClock(pos)
        else if (diff > 0.08)
            setClock(elapsedSec + diff * 0.5)
    }

    function seekTo(target: real) {
        manualScroll = false
        resumeFollowTimer.stop()
        lastSeekAt = Date.now()
        lastSeekTarget = target
        setClock(target)
        player.seek(target)
        follow(false)
    }

    function adjustSyncOffset(delta: real) {
        syncOffset = Math.max(-10, Math.min(10, Math.round((syncOffset + delta) * 100) / 100))
    }

    function load() {
        if (player.title === "" || trackKey === requestedKey)
            return
        requestedKey = trackKey
        synced = []
        plain = []
        fetchState = "loading"
        translations = []
        translating = false
        translatedFetched = false
        romSynced = []
        romPlain = []
        transSynced = []
        transPlain = []
        romFetched = false
        lastSeekAt = 0
        const initPos = player.duration > 0 && player.position > player.duration ? 0 : player.position
        lastSmtcPos = player.position
        setClock(initPos)
        const id = ++requestId
        const title = cleanTitle(player.title)
        const artist = cleanArtist(player.artist)
        const duration = Math.round(player.duration)
        const attempts = []
        if (player.albumTitle !== "")
            attempts.push({ url: `https://lrclib.net/api/search?track_name=${encodeURIComponent(title)}&artist_name=${encodeURIComponent(artist)}&album_name=${encodeURIComponent(player.albumTitle)}`, many: true })
        attempts.push({ url: `https://lrclib.net/api/search?track_name=${encodeURIComponent(title)}&artist_name=${encodeURIComponent(artist)}`, many: true })
        if (player.title !== title)
            attempts.push({ url: `https://lrclib.net/api/search?track_name=${encodeURIComponent(player.title)}&artist_name=${encodeURIComponent(artist)}`, many: true })
        if (player.albumTitle !== "")
            attempts.push({ url: `https://lrclib.net/api/get?track_name=${encodeURIComponent(title)}&artist_name=${encodeURIComponent(artist)}&album_name=${encodeURIComponent(player.albumTitle)}&duration=${duration}`, many: false })
        attempts.push({ url: `https://lrclib.net/api/get?track_name=${encodeURIComponent(title)}&artist_name=${encodeURIComponent(artist)}&duration=${duration}`, many: false })
        // Search first (exact-match lookup misses whenever album or duration differs a little),
        // then the exact lookup with looser fields, then the plain-text service as last resort
        function attempt(index: int) {
            if (index >= attempts.length) {
                loadPlain(id)
                return
            }
            get(attempts[index].url, (status, text) => {
                if (id !== requestId)
                    return
                if (status === 200) {
                    try {
                        const data = JSON.parse(text)
                        const best = attempts[index].many ? pickBest(data) : (data && (data.syncedLyrics || data.plainLyrics) ? data : null)
                        if (best !== null && applyLyrics(best))
                            return
                    } catch (e) {
                    }
                }
                attempt(index + 1)
            })
        }
        attempt(0)
    }

    readonly property int activeIndex: {
        void displayMode
        void elapsedSec
        void currentIndex
        void romSynced
        void romPlain
        void transSynced
        void transPlain
        return effectiveIndex()
    }

    readonly property int modeIndex: displayMode === "romanized" ? 1 : displayMode === "translated" ? 2 : 0

    function formatTime(sec: real): string {
        const s = Math.max(0, Math.floor(sec))
        const m = Math.floor(s / 60)
        const r = s % 60
        return `${m}:${r < 10 ? "0" : ""}${r}`
    }

    function placePopup() {
        popup.place(lyrics, edge, settings.popupGap, "center")
    }

    function togglePopup() {
        if (popup.visible)
            popup.close()
        else {
            manualScroll = false
            resumeFollowTimer.stop()
            placePopup()
            popup.open()
        }
    }

    function follow(instant: bool) {
        const index = activeIndex
        if (index < 0 || lineList.count === 0)
            return
        if (instant) {
            followAnim.stop()
            programmaticScroll = true
            lineList.positionViewAtIndex(index, ListView.Center)
            programmaticScroll = false
            return
        }
        const item = lineList.itemAtIndex(index)
        if (!item) {
            followAnim.stop()
            programmaticScroll = true
            lineList.positionViewAtIndex(index, ListView.Center)
            programmaticScroll = false
            return
        }
        const at = item.mapToItem(lineList.contentItem, 0, 0).y
        const maxY = Math.max(0, lineList.contentHeight - lineList.height)
        const target = Math.max(0, Math.min(maxY, at - (lineList.height - item.height) / 2))
        followAnim.stop()
        followAnim.from = lineList.contentY
        followAnim.to = target
        followAnim.start()
    }

    Timer {
        id: resumeFollowTimer

        interval: 8000
        onTriggered: {
            lyrics.manualScroll = false
            if (popup.visible)
                lyrics.follow(false)
        }
    }

    Timer {
        id: openCenterTimer

        interval: 50
        onTriggered: {
            if (popup.visible && !lyrics.manualScroll)
                lyrics.follow(true)
        }
    }

    NumberAnimation {
        id: followAnim

        target: lineList
        property: "contentY"
        duration: 340
        easing.type: Easing.OutCubic
    }

    implicitWidth: shown ? row.implicitWidth : 0
    implicitHeight: shown ? row.implicitHeight : 0
    visible: shown
    activeFocusOnTab: true
    Accessible.role: Accessible.Button
    Accessible.name: player.available ? `${player.title}: ${currentLine}` : "Lyrics"
    Accessible.onPressAction: togglePopup()
    Keys.onReturnPressed: togglePopup()
    Keys.onSpacePressed: togglePopup()

    Component.onCompleted: {
        const savedMode = String(FileStore.read(modePath) || "").trim()
        if (savedMode === "original" || savedMode === "romanized" || savedMode === "translated")
            displayMode = savedMode
        const savedOffset = parseFloat(FileStore.read(offsetPath))
        if (!isNaN(savedOffset))
            syncOffset = Math.max(-10, Math.min(10, savedOffset))
        load()
    }
    Component.onDestruction: popup.hide()

    onSyncOffsetChanged: FileStore.write(offsetPath, String(syncOffset))

    onTrackKeyChanged: {
        manualScroll = false
        resumeFollowTimer.stop()
        load()
    }
    onIsPlayingChanged: {
        if (isPlaying) {
            anchorSec = elapsedSec
            anchorMs = Date.now()
            syncFromPlayer(false)
        } else {
            advanceClock()
            anchorSec = elapsedSec
            anchorMs = 0
        }
    }
    onShownChanged: if (!shown)
        popup.hide()
    onActiveIndexChanged: {
        if (popup.visible && !manualScroll)
            follow(false)
    }
    onDisplayModeChanged: {
        FileStore.write(modePath, displayMode)
        manualScroll = false
        resumeFollowTimer.stop()
        if (fetchState === "ok") {
            if (displayMode === "translated")
                fetchTranslations()
            else if (displayMode === "romanized")
                fetchRomanized()
        }
        if (popup.visible)
            openCenterTimer.restart()
    }
    // Lines can arrive after the user already picked Romanized or Translated
    function whenLinesArrived() {
        if (fetchState !== "ok")
            return
        if (displayMode === "romanized")
            fetchRomanized()
        else if (displayMode === "translated")
            fetchTranslations()
        if (popup.visible && !manualScroll)
            openCenterTimer.restart()
    }

    onSyncedChanged: whenLinesArrived()
    onPlainChanged: whenLinesArrived()

    Timer {
        interval: 100
        repeat: true
        running: player.playing && player.available
        onTriggered: {
            lyrics.advanceClock()
            lyrics.syncFromPlayer(false)
        }
    }

    NowPlaying {
        id: player

        // Poll tightly only while playing; relax when paused/idle to save CPU
        positionInterval: (lyrics.visible && player.playing) ? 150 : 1500
        onPositionChanged: lyrics.syncFromPlayer(false)
    }

    Connections {
        target: lyrics.Window.window
        ignoreUnknownSignals: true

        function onVisibleChanged() {
            if (!lyrics.Window.window?.visible)
                popup.hide()
        }
        function onXChanged() { if (popup.visible) lyrics.placePopup() }
        function onYChanged() { if (popup.visible) lyrics.placePopup() }
    }

    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: lyrics.togglePopup()
    }

    Row {
        id: row

        height: parent.height
        spacing: 6

        Label {
            anchors.verticalCenter: parent.verticalCenter
            text: lyrics.theme.icons.music
            color: lyrics.settings.secondaryTextColor
            font: lyrics.settings.iconFont
        }

        Label {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, lyrics.settings.barMaxWidth)
            text: lyrics.currentLine
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: lyrics.settings.textColor
            opacity: lyrics.fetchState === "none" ? 0.6 : 1

            Behavior on opacity {
                NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
            }
        }

    }

    // Compact transport button inside the popup header
    component TransportButton: Rectangle {
        id: tBtn

        property string glyph: ""
        property bool primary: false
        property bool filled: true
        property int glyphSize: 18
        signal tapped

        width: primary ? 32 : 28
        height: primary ? 32 : 28
        radius: primary ? 10 : 8
        color: primary
            ? (tHover.containsMouse ? Qt.lighter(lyrics.settings.accentColor, 1.07) : lyrics.settings.accentColor)
            : (tHover.containsMouse ? lyrics.settings.hoverColor : "transparent")
        scale: tHover.pressed ? 0.92 : 1

        Behavior on color {
            ColorAnimation { duration: 120; easing.type: Easing.OutCubic }
        }
        Behavior on scale {
            NumberAnimation { duration: 90; easing.type: Easing.OutCubic }
        }

        Label {
            anchors.centerIn: parent
            text: tBtn.glyph
            color: tBtn.primary ? lyrics.settings.textOnAccentColor
                : tHover.containsMouse ? lyrics.settings.textColor : lyrics.settings.secondaryTextColor
            font.family: tBtn.filled ? lyrics.theme.iconFillFontFamily : lyrics.theme.iconFontFamily
            font.pixelSize: tBtn.glyphSize + lyrics.theme.iconSizeAdjust
            font.weight: lyrics.theme.popup.iconFont.weight
        }

        MouseArea {
            id: tHover

            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: tBtn.tapped()
        }
    }

    // « earlier / later » pill: tap to step sync offset, hold to keep stepping
    component OffsetButton: Rectangle {
        id: oBtn

        property string label: ""
        property real delta: 0.1

        implicitWidth: oLbl.implicitWidth + 22
        implicitHeight: 28
        radius: 8
        color: oHover.pressed ? Qt.alpha(lyrics.settings.accentColor, 0.35)
            : oHover.containsMouse ? lyrics.settings.hoverColor : lyrics.settings.cardColor
        border.width: 1
        border.color: lyrics.settings.cardBorderColor
        scale: oHover.pressed ? 0.96 : 1

        Behavior on color {
            ColorAnimation { duration: 120; easing.type: Easing.OutCubic }
        }
        Behavior on scale {
            NumberAnimation { duration: 90; easing.type: Easing.OutCubic }
        }

        Label {
            id: oLbl

            anchors.centerIn: parent
            text: oBtn.label
            color: lyrics.settings.textColor
            font.family: lyrics.settings.popupSmallFont.family
            font.pixelSize: 12
            font.weight: 600
            font.variableAxes: lyrics.settings.popupSmallFont.variableAxes
        }

        Timer {
            id: oRepeat

            interval: 65
            repeat: true
            onTriggered: lyrics.adjustSyncOffset(oBtn.delta)
        }

        MouseArea {
            id: oHover

            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onPressed: {
                lyrics.adjustSyncOffset(oBtn.delta)
                oRepeat.restart()
            }
            onReleased: oRepeat.stop()
            onCanceled: oRepeat.stop()
        }
    }

    BackdropPopup {
        id: popup

        property real reveal: 0

        enter: NumberAnimation { target: popup; property: "reveal"; to: 1; duration: lyrics.settings.popupOpenDuration; easing.type: Easing.OutCubic }
        exit: NumberAnimation { target: popup; property: "reveal"; to: 0; duration: lyrics.settings.popupCloseDuration; easing.type: Easing.InCubic }
        onVisibleChanged: {
            if (!visible) {
                reveal = 0
                openCenterTimer.stop()
                resumeFollowTimer.stop()
            } else {
                lyrics.openedAt = Date.now()
                lyrics.manualScroll = false
                Qt.callLater(() => lyrics.follow(true))
                openCenterTimer.restart()
            }
        }

        width: lyrics.settings.popupWidth
        height: lyrics.settings.popupHeight
        anchor: lyrics
        theme: lyrics.theme
        font.family: lyrics.settings.popupFont.family
        font.pixelSize: lyrics.settings.popupFont.pixelSize
        font.weight: lyrics.settings.popupFont.weight
        font.variableAxes: lyrics.settings.popupFont.variableAxes
        backdropItem: surface
        title: "Lyrics"

        Rectangle {
            id: surface

            anchors.fill: parent
            radius: lyrics.settings.popupRadius
            color: lyrics.settings.popupColor
            border.width: 1
            border.color: lyrics.settings.popupBorderColor
            opacity: popup.reveal
            scale: 0.96 + popup.reveal * 0.04
            transformOrigin: lyrics.edge === "bottom" ? Item.Bottom : Item.Top
            clip: true

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 12
                spacing: 10

                // ── Now Playing Header Card ──
                Rectangle {
                    id: headerCard

                    Layout.fillWidth: true
                    Layout.preferredHeight: 72
                    radius: 12
                    color: lyrics.settings.cardColor
                    border.width: 1
                    border.color: lyrics.settings.cardBorderColor

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 12

                        // True hardware-antialiased rounded album artwork (aspect-cropped)
                        Item {
                            id: artWrap

                            readonly property real dpr: Screen.devicePixelRatio || 1

                            Layout.preferredWidth: 52
                            Layout.preferredHeight: 52

                            Rectangle {
                                anchors.fill: parent
                                radius: 9
                                color: Qt.alpha(lyrics.settings.accentColor, 0.16)
                                visible: artImg.status !== Image.Ready

                                Label {
                                    anchors.centerIn: parent
                                    text: lyrics.theme.icons.music
                                    color: lyrics.settings.accentColor
                                    font.family: lyrics.theme.iconFontFamily
                                    font.pixelSize: 22 + lyrics.theme.iconSizeAdjust
                                }
                            }

                            Item {
                                id: artSource

                                anchors.fill: parent
                                visible: false
                                layer.enabled: artImg.status === Image.Ready
                                layer.smooth: true
                                layer.textureSize: Qt.size(Math.round(52 * artWrap.dpr), Math.round(52 * artWrap.dpr))

                                Image {
                                    id: artImg

                                    anchors.fill: parent
                                    source: player.thumbnail
                                    fillMode: Image.PreserveAspectCrop
                                    smooth: true
                                    asynchronous: true
                                }
                            }

                            Shape {
                                anchors.fill: parent
                                visible: artImg.status === Image.Ready
                                preferredRendererType: Shape.CurveRenderer

                                ShapePath {
                                    strokeColor: "transparent"
                                    fillItem: artSource

                                    PathRectangle {
                                        width: artWrap.width
                                        height: artWrap.height
                                        radius: 9
                                    }
                                }
                            }

                            Rectangle {
                                anchors.fill: parent
                                radius: 9
                                color: "transparent"
                                border.width: 1
                                border.color: Qt.alpha("#FFFFFF", 0.16)
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: player.openApp()
                            }
                        }

                        // Track title + artist
                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignVCenter
                            spacing: 2

                            Label {
                                Layout.fillWidth: true
                                text: player.title
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                color: lyrics.settings.textColor
                                font: lyrics.settings.popupTitleFont
                            }

                            Label {
                                Layout.fillWidth: true
                                text: {
                                    const artist = lyrics.cleanArtist(player.artist) || player.artist
                                    return [artist, player.albumTitle].filter(t => t !== "").join(" · ")
                                }
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                color: lyrics.settings.secondaryTextColor
                                font: lyrics.settings.popupSmallFont
                            }
                        }

                        // Compact media controls
                        Row {
                            Layout.alignment: Qt.AlignVCenter
                            spacing: 4
                            visible: player.canPrevious || player.canPlayPause || player.canNext

                            TransportButton {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: player.canPrevious
                                glyph: lyrics.theme.icons.skipPrevious
                                glyphSize: 18
                                onTapped: player.previous()
                            }

                            TransportButton {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: player.canPlayPause
                                primary: true
                                glyph: player.playing ? lyrics.theme.icons.pause : lyrics.theme.icons.play
                                glyphSize: 19
                                onTapped: player.playPause()
                            }

                            TransportButton {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: player.canNext
                                glyph: lyrics.theme.icons.skipNext
                                glyphSize: 18
                                onTapped: player.next()
                            }
                        }
                    }
                }

                // ── Smooth Sliding Segmented Mode Control ──
                Rectangle {
                    id: modeTrack

                    readonly property real slotWidth: (width - 6) / 3

                    Layout.fillWidth: true
                    Layout.preferredHeight: 34
                    radius: 10
                    color: lyrics.theme.dark ? Qt.alpha("#000000", 0.24) : Qt.alpha("#000000", 0.05)
                    border.width: 1
                    border.color: lyrics.settings.cardBorderColor

                    Rectangle {
                        y: 3
                        x: 3 + lyrics.modeIndex * modeTrack.slotWidth
                        width: modeTrack.slotWidth
                        height: parent.height - 6
                        radius: 7
                        color: lyrics.settings.accentColor

                        Behavior on x {
                            NumberAnimation { duration: 190; easing.type: Easing.OutCubic }
                        }
                        Behavior on color {
                            ColorAnimation { duration: 180; easing.type: Easing.OutCubic }
                        }
                    }

                    Row {
                        anchors.fill: parent
                        anchors.margins: 3

                        Repeater {
                            model: [
                                { "id": "original", "label": "Original" },
                                { "id": "romanized", "label": "Romanized" },
                                { "id": "translated", "label": "Translated" }
                            ]

                            delegate: Item {
                                id: modeSeg

                                required property var modelData
                                readonly property bool selected: modelData.id === lyrics.displayMode

                                width: modeTrack.slotWidth
                                height: parent.height

                                Rectangle {
                                    anchors.fill: parent
                                    radius: 7
                                    color: !modeSeg.selected && segHover.containsMouse ? lyrics.settings.hoverColor : "transparent"

                                    Behavior on color {
                                        ColorAnimation { duration: 120; easing.type: Easing.OutCubic }
                                    }
                                }

                                Label {
                                    anchors.centerIn: parent
                                    text: modeSeg.modelData.label
                                    color: modeSeg.selected ? lyrics.settings.textOnAccentColor
                                        : segHover.containsMouse ? lyrics.settings.textColor : lyrics.settings.secondaryTextColor
                                    font.family: lyrics.settings.popupSmallFont.family
                                    font.pixelSize: 12
                                    font.weight: modeSeg.selected ? 750 : lyrics.settings.popupSmallFont.weight
                                    font.variableAxes: lyrics.settings.popupSmallFont.variableAxes

                                    Behavior on color {
                                        ColorAnimation { duration: 150; easing.type: Easing.OutCubic }
                                    }
                                }

                                MouseArea {
                                    id: segHover

                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        lyrics.displayMode = modeSeg.modelData.id
                                        if (modeSeg.modelData.id === "translated")
                                            lyrics.fetchTranslations()
                                        else if (modeSeg.modelData.id === "romanized")
                                            lyrics.fetchRomanized()
                                    }
                                }
                            }
                        }
                    }
                }

                // ── Lyrics Card Container ──
                Rectangle {
                    id: lyricsCard

                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: 12
                    color: lyrics.settings.cardColor
                    border.width: 1
                    border.color: lyrics.settings.cardBorderColor
                    clip: true

                    ListView {
                        id: lineList

                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 6
                        topMargin: 10
                        bottomMargin: 10
                        spacing: 3
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        model: lyrics.displayMode === "romanized" && lyrics.romPlain.length > 0 ? lyrics.romPlain
                            : lyrics.displayMode === "romanized" && lyrics.romSynced.length > 0 ? lyrics.romSynced
                            : lyrics.displayMode === "translated" && lyrics.transPlain.length > 0 ? lyrics.transPlain
                            : lyrics.displayMode === "translated" && lyrics.transSynced.length > 0 ? lyrics.transSynced
                            : lyrics.synced.length > 0 ? lyrics.synced : lyrics.plain

                        ScrollBar.vertical: ScrollBar {
                            id: lyricsScroll

                            policy: ScrollBar.AsNeeded
                            width: 6
                            contentItem: Rectangle {
                                implicitWidth: 4
                                radius: 2
                                color: Qt.alpha(lyrics.settings.textColor, lyricsScroll.pressed ? 0.45 : lyricsScroll.hovered ? 0.32 : 0.16)
                            }
                        }

                        onMovementStarted: {
                            followAnim.stop()
                            lyrics.lastScrollAt = Date.now()
                            lyrics.manualScroll = true
                            resumeFollowTimer.restart()
                        }

                        onContentYChanged: {
                            if (!lyrics.programmaticScroll && !followAnim.running && popup.visible && lineList.count > 0 && Date.now() - lyrics.openedAt > 300) {
                                lyrics.lastScrollAt = Date.now()
                                lyrics.manualScroll = true
                                resumeFollowTimer.restart()
                            }
                        }

                        delegate: Rectangle {
                            id: lyricRow

                            required property int index
                            required property var modelData

                            readonly property bool current: index === lyrics.activeIndex
                            readonly property bool past: lyrics.activeIndex >= 0 && index < lyrics.activeIndex
                            readonly property int dist: lyrics.activeIndex >= 0 ? Math.abs(index - lyrics.activeIndex) : 0
                            readonly property bool seekable: typeof modelData === "object" && modelData !== null && typeof modelData.time === "number" && modelData.time === modelData.time
                            readonly property string line: typeof modelData === "string" ? modelData : modelData.text
                            readonly property real edgeFade: {
                                const topEdge = y - lineList.contentY
                                const botEdge = lineList.height - (topEdge + height)
                                let fade = 1
                                if (lineList.contentY > 2 && topEdge < 28)
                                    fade = Math.min(fade, Math.max(0, (topEdge + 4) / 32))
                                if (lineList.contentY < lineList.contentHeight - lineList.height - 2 && botEdge < 28)
                                    fade = Math.min(fade, Math.max(0, (botEdge + 4) / 32))
                                return fade
                            }

                            width: lineList.width - (lyricsScroll.visible ? 10 : 2)
                            height: lineLabel.implicitHeight + 14
                            radius: 9
                            opacity: edgeFade
                            color: rowHover.containsMouse && seekable && !current ? lyrics.settings.hoverColor : "transparent"

                            Behavior on color {
                                ColorAnimation { duration: 180; easing.type: Easing.OutCubic }
                            }

                            Label {
                                id: lineLabel

                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.leftMargin: 14
                                anchors.rightMargin: 12
                                anchors.verticalCenter: parent.verticalCenter
                                text: {
                                    void lyrics.translations
                                    return lyrics.displayMode === "romanized" && lyrics.romPlain.length === 0 && lyrics.romSynced.length === 0 ? lyrics.romanizeLine(lyricRow.line)
                                        : lyrics.displayMode === "translated" && lyrics.transPlain.length === 0 && lyrics.transSynced.length === 0 ? lyrics.displayLine(lyricRow.line, lyricRow.index)
                                        : lyricRow.line
                                }
                                textFormat: Text.PlainText
                                wrapMode: Text.Wrap
                                lineHeight: 1.25
                                color: lyricRow.current ? lyrics.settings.textColor
                                    : rowHover.containsMouse && lyricRow.seekable ? lyrics.settings.textColor
                                    : lyrics.settings.secondaryTextColor
                                font.family: lyrics.settings.popupFont.family
                                font.pixelSize: lyricRow.current ? 14.5 : 13.5
                                font.weight: lyricRow.current ? 750 : lyrics.settings.popupFont.weight
                                font.variableAxes: lyrics.settings.popupFont.variableAxes
                                opacity: lyricRow.current ? 1
                                    : rowHover.containsMouse && lyricRow.seekable ? 0.92
                                    : lyricRow.dist === 1 ? 0.72
                                    : lyricRow.dist === 2 ? 0.52
                                    : lyricRow.past ? 0.34 : 0.40

                                Behavior on opacity {
                                    NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
                                }
                                Behavior on color {
                                    ColorAnimation { duration: 180; easing.type: Easing.OutCubic }
                                }
                            }

                            MouseArea {
                                id: rowHover

                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: lyricRow.seekable ? Qt.PointingHandCursor : Qt.ArrowCursor
                                onClicked: {
                                    if (lyricRow.seekable)
                                        lyrics.seekTo(lyricRow.modelData.time)
                                }
                            }
                        }
                    }

                    // Translating inline status chip (keeps existing lines readable)
                    Rectangle {
                        visible: lyrics.translating
                        anchors.top: parent.top
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.topMargin: 8
                        width: transRow.implicitWidth + 18
                        height: 24
                        radius: 12
                        color: Qt.alpha(lyrics.settings.accentColor, 0.22)
                        border.width: 1
                        border.color: Qt.alpha(lyrics.settings.accentColor, 0.35)

                        Row {
                            id: transRow

                            anchors.centerIn: parent
                            spacing: 6

                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Translating…"
                                color: lyrics.settings.textColor
                                font.family: lyrics.settings.popupSmallFont.family
                                font.pixelSize: 11
                                font.weight: 650
                                font.variableAxes: lyrics.settings.popupSmallFont.variableAxes
                            }
                        }
                    }

                    // Floating "Sync" pill when user scrolled away from the active line
                    Rectangle {
                        visible: lyrics.manualScroll && lyrics.activeIndex >= 0 && lineList.count > 0
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        anchors.margins: 10
                        width: syncRow.implicitWidth + 18
                        height: 28
                        radius: 14
                        color: syncHover.containsMouse
                            ? Qt.lighter(lyrics.settings.accentColor, 1.07)
                            : lyrics.settings.accentColor

                        Behavior on color {
                            ColorAnimation { duration: 120; easing.type: Easing.OutCubic }
                        }

                        Row {
                            id: syncRow

                            anchors.centerIn: parent

                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Sync"
                                color: lyrics.settings.textOnAccentColor
                                font.family: lyrics.settings.popupSmallFont.family
                                font.pixelSize: 11
                                font.weight: 750
                                font.variableAxes: lyrics.settings.popupSmallFont.variableAxes
                            }
                        }

                        MouseArea {
                            id: syncHover

                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                lyrics.manualScroll = false
                                resumeFollowTimer.stop()
                                lyrics.follow(false)
                            }
                        }
                    }

                    // Centered empty / loading state
                    Column {
                        anchors.centerIn: parent
                        visible: lineList.count === 0
                        spacing: 8

                        Label {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: lyrics.theme.icons.music
                            color: lyrics.settings.tertiaryTextColor
                            font.family: lyrics.theme.iconFontFamily
                            font.pixelSize: 28 + lyrics.theme.iconSizeAdjust
                        }

                        Label {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: lyrics.fetchState === "loading" ? "Fetching lyrics…" : "No lyrics found for this track"
                            color: lyrics.settings.secondaryTextColor
                            font: lyrics.settings.popupSmallFont
                        }
                    }
                }

                // ── Sync Offset: shift lyrics earlier/later (click value resets to 0) ──
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    OffsetButton {
                        label: "« earlier"
                        delta: 0.1
                    }

                    Label {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        text: lyrics.syncOffset.toFixed(2) + "s"
                        color: lyrics.settings.textColor
                        font.family: lyrics.settings.popupSmallFont.family
                        font.pixelSize: 12
                        font.weight: 600
                        font.variableAxes: lyrics.settings.popupSmallFont.variableAxes

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: lyrics.syncOffset = 0
                        }
                    }

                    OffsetButton {
                        label: "later »"
                        delta: -0.1
                    }
                }

                // ── Interactive Progress & Timestamps Footer (cleanly inset inside rounded popup) ──
                RowLayout {
                    id: progressFooter

                    property bool scrubbing: false
                    property real scrubSec: 0
                    readonly property real shownSec: scrubbing ? scrubSec : lyrics.elapsedSec
                    readonly property real progress: player.duration > 0 ? Math.max(0, Math.min(1, shownSec / player.duration)) : 0

                    Layout.fillWidth: true
                    Layout.preferredHeight: 20
                    Layout.leftMargin: 2
                    Layout.rightMargin: 2
                    spacing: 10
                    visible: player.duration > 0

                    Label {
                        Layout.preferredWidth: 34
                        text: lyrics.formatTime(progressFooter.shownSec)
                        color: lyrics.settings.tertiaryTextColor
                        font.family: lyrics.settings.popupSmallFont.family
                        font.pixelSize: 11
                        font.weight: 600
                        font.variableAxes: lyrics.settings.popupSmallFont.variableAxes
                    }

                    Item {
                        id: scrubTrackWrap

                        Layout.fillWidth: true
                        Layout.preferredHeight: 18

                        Rectangle {
                            id: trackBg

                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width
                            height: scrubArea.containsMouse || progressFooter.scrubbing ? 6 : 4
                            radius: height / 2
                            color: Qt.alpha(lyrics.settings.textColor, 0.14)

                            Behavior on height {
                                NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
                            }

                            Rectangle {
                                width: parent.width * progressFooter.progress
                                height: parent.height
                                radius: parent.radius
                                color: lyrics.settings.accentColor
                            }
                        }

                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            x: Math.max(0, Math.min(parent.width - width, parent.width * progressFooter.progress - width / 2))
                            width: progressFooter.scrubbing ? 14 : 12
                            height: width
                            radius: width / 2
                            color: "#FFFFFF"
                            border.width: 2
                            border.color: lyrics.settings.accentColor
                            opacity: player.canSeek && (scrubArea.containsMouse || progressFooter.scrubbing) ? 1 : 0
                            scale: opacity > 0 ? 1 : 0.6

                            Behavior on opacity {
                                NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
                            }
                            Behavior on scale {
                                NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
                            }
                        }

                        MouseArea {
                            id: scrubArea

                            anchors.fill: parent
                            enabled: player.canSeek && player.duration > 0
                            hoverEnabled: enabled
                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor

                            function secAt(mx: real): real {
                                const frac = Math.max(0, Math.min(1, mx / Math.max(1, width)))
                                return frac * player.duration
                            }

                            onPressed: mouse => {
                                progressFooter.scrubbing = true
                                progressFooter.scrubSec = secAt(mouse.x)
                            }
                            onPositionChanged: mouse => {
                                if (progressFooter.scrubbing)
                                    progressFooter.scrubSec = secAt(mouse.x)
                            }
                            onReleased: mouse => {
                                const target = secAt(mouse.x)
                                progressFooter.scrubbing = false
                                lyrics.seekTo(target)
                            }
                            onCanceled: progressFooter.scrubbing = false
                        }
                    }

                    Label {
                        Layout.preferredWidth: 34
                        horizontalAlignment: Text.AlignRight
                        text: lyrics.formatTime(player.duration)
                        color: lyrics.settings.tertiaryTextColor
                        font.family: lyrics.settings.popupSmallFont.family
                        font.pixelSize: 11
                        font.weight: 600
                        font.variableAxes: lyrics.settings.popupSmallFont.variableAxes
                    }
                }
            }
        }
    }
}
