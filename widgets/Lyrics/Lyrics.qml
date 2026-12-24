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
        property color hoverColor: theme.colors.hover
        property font iconFont
        iconFont.family: theme.iconFontFamily
        iconFont.pixelSize: 16 + theme.iconSizeAdjust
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
    readonly property string pinPath: modeStore.file("lyrics_pinned.txt")

    readonly property string edge: bar.edge
    readonly property bool isPlaying: player.playing
    readonly property bool shown: player.available && (player.playing || popup.visible) && player.title !== ""
    property bool pinned: false

    // Synced lines as [{time, endTime, text, words}], or plain lines as [text] when no sync exists
    property var synced: []
    property var plain: []
    // idle, loading, ok or none for the current track
    property string fetchState: "idle"
    property string requestedKey: ""
    property int requestId: 0
    // Whether the user manually scrolled away from the active line
    property bool manualScroll: false
    property bool hydrated: false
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
                        const sampleLines = `${item.plainLyrics || item.syncedLyrics || ""}`.split("\n")
                            .map(line => line.replace(/^\[[^\]]*\]/, "").trim()).filter(line => line !== "").slice(0, 6).join(" ")
                        if ((kind === "romanized" || settings.targetLang === "en") && detectScript(sampleLines) !== "en")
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
        // Try Apple/Musixmatch word-level sync via LyricsPlus first, then fall back to LRCLIB -> lyrics.ovh
        loadLyricsPlus(id, title, artist, () => attempt(0))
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
            // Keep romFetched = true after a completed miss so repeated tab clicks don't spam LRCLIB/Genius
            void ok
        })
    }

    // One line through Google's endpoint first (with automatic cooldown on 429/403), MyMemory as fallback
    function translateLine(line: string, src: string, done: var) {
        const useMyMemory = () => {
            const email = settings.translateEmail !== "" ? `&email=${encodeURIComponent(settings.translateEmail)}` : ""
            const mmSrc = (src === "auto" || src === settings.targetLang) ? "autodetect" : src
            get(`https://api.mymemory.translated.net/get?q=${encodeURIComponent(line)}&langpair=${mmSrc}|${settings.targetLang}${email}`, (status2, text2) => {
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
        const gSrc = src === "en" ? "auto" : src
        get(`https://translate.googleapis.com/translate_a/single?client=gtx&sl=${gSrc}&tl=${settings.targetLang}&dt=t&q=${encodeURIComponent(line)}`, (status, text) => {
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
                    if (Object.keys(translationCache).length > 2000)
                        translationCache = ({})
                    translationCache[job.key] = translated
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

    function parseEnhancedLrcWords(body: string, lineStart: real): var {
        const tagRe = /<(\d+):([\d.]+)>/g
        if (!tagRe.test(body))
            return null
        tagRe.lastIndex = 0
        const rawParts = []
        let lastIdx = 0
        let curTime = lineStart
        let m = tagRe.exec(body)
        while (m !== null) {
            const chunk = body.slice(lastIdx, m.index)
            if (chunk !== "")
                rawParts.push({ time: curTime, text: chunk })
            curTime = parseFloat(m[1]) * 60 + parseFloat(m[2])
            lastIdx = tagRe.lastIndex
            m = tagRe.exec(body)
        }
        const tail = body.slice(lastIdx)
        if (tail !== "")
            rawParts.push({ time: curTime, text: tail })
        if (rawParts.length < 2)
            return null
        const syllabus = []
        for (let i = 0; i < rawParts.length; i++) {
            const start = rawParts[i].time
            const end = i + 1 < rawParts.length ? Math.max(start + 0.04, rawParts[i + 1].time) : start + 0.45
            syllabus.push({ time: start * 1000, duration: (end - start) * 1000, text: rawParts[i].text, isBackground: false })
        }
        return buildWordsFromSyllabus(syllabus)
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
            const rawBody = rawLine.replace(/\[\d+:[\d.]+\]/g, "").trim()
            const body = rawBody.replace(/<\d+:[\d.]+>/g, "").replace(/\s{2,}/g, " ").trim()
            if (body === "")
                continue
            for (const t of times) {
                const start = Math.max(0, t - offsetSec)
                const words = parseEnhancedLrcWords(rawBody, start)
                out.push({ time: start, endTime: 0, text: body, words: words })
            }
        }
        out.sort((a, b) => a.time - b.time)
        return out
    }

    // Group syllable timings into unbreakable visual word tokens (preserving sub-word syllable timing)
    function buildWordsFromSyllabus(syllabus: var): var {
        if (!Array.isArray(syllabus) || syllabus.length === 0)
            return null
        const tokens = []
        let cur = null
        const flush = () => {
            if (!cur)
                return
            let totalLen = 0
            for (const s of cur.syllables)
                totalLen += Math.max(1, s.text.length)
            let accLen = 0
            for (const s of cur.syllables) {
                const w = Math.max(1, s.text.length)
                s.p0 = accLen / totalLen
                accLen += w
                s.p1 = accLen / totalLen
            }
            tokens.push(cur)
            cur = null
        }
        const isCjkChunk = txt => /[\u3040-\u30FF\u4E00-\u9FFF\uAC00-\uD7AF]/.test(txt)
        for (let i = 0; i < syllabus.length; i++) {
            const s = syllabus[i]
            const rawText = String(s.text || "")
            if (rawText === "")
                continue
            const hasLeadingSpace = /^\s+/.test(rawText)
            const hasTrailingSpace = /\s+$/.test(rawText)
            const clean = rawText.trim()
            const sStart = Math.max(0, (Number(s.time) || 0) / 1000)
            const sDur = Math.max(0.04, (Number(s.duration) || 0) / 1000)
            const sEnd = sStart + sDur
            const bg = !!s.isBackground

            if (hasLeadingSpace && cur) {
                cur.trailingSpace = true
                flush()
            }
            if (clean === "") {
                if (cur) {
                    cur.trailingSpace = true
                    flush()
                }
                continue
            }
            if (cur && (cur.bg !== bg || isCjkChunk(clean) || isCjkChunk(cur.text)))
                flush()
            if (!cur) {
                cur = {
                    text: clean,
                    trailingSpace: hasTrailingSpace,
                    bg: bg,
                    start: sStart,
                    end: sEnd,
                    syllables: [{ text: clean, start: sStart, end: sEnd, p0: 0, p1: 1 }]
                }
            } else {
                cur.text += clean
                cur.trailingSpace = hasTrailingSpace
                cur.start = Math.min(cur.start, sStart)
                cur.end = Math.max(cur.end, sEnd)
                cur.syllables.push({ text: clean, start: sStart, end: sEnd, p0: 0, p1: 1 })
            }
            if (hasTrailingSpace || isCjkChunk(clean))
                flush()
        }
        flush()
        if (tokens.length > 0)
            tokens[tokens.length - 1].trailingSpace = false
        return tokens.length > 0 ? tokens : null
    }

    // Smooth estimated word tokens for line-synced lyrics or translated/romanized modes
    function synthesizeWords(text: string, startSec: real, endSec: real): var {
        const clean = (text || "").trim()
        if (clean === "")
            return []
        const parts = []
        if (/\s/.test(clean)) {
            const split = clean.split(/\s+/).filter(p => p.length > 0)
            for (let i = 0; i < split.length; i++)
                parts.push({ text: split[i], trailingSpace: i < split.length - 1 })
        } else {
            // CJK or single-token string: split into 1-2 char chunks for smooth sweep
            const chars = Array.from(clean)
            const step = chars.length > 10 ? 2 : 1
            for (let i = 0; i < chars.length; i += step)
                parts.push({ text: chars.slice(i, i + step).join(""), trailingSpace: false })
        }
        if (parts.length === 0)
            return []
        const weights = parts.map(p => {
            const base = Math.max(1, p.text.replace(/[^\p{L}\p{N}]/gu, "").length || p.text.length)
            const pause = /[,;:\u3001]$/.test(p.text) ? 1.1 : /[.!?\u3002\uFF01\uFF1F]$/.test(p.text) ? 1.4 : 0
            return base + pause
        })
        const totalW = weights.reduce((a, b) => a + b, 0)
        const dur = Math.max(0.45, endSec - startSec)
        let cursor = startSec
        const out = []
        for (let i = 0; i < parts.length; i++) {
            const span = dur * (weights[i] / totalW)
            const wStart = cursor
            const wEnd = i === parts.length - 1 ? startSec + dur : cursor + span
            cursor = wEnd
            out.push({
                text: parts[i].text,
                trailingSpace: parts[i].trailingSpace,
                bg: false,
                start: wStart,
                end: Math.max(wStart + 0.04, wEnd),
                syllables: [{ text: parts[i].text, start: wStart, end: Math.max(wStart + 0.04, wEnd), p0: 0, p1: 1 }]
            })
        }
        return out
    }

    function wordProgress(word: var, t: real): real {
        if (!word)
            return 0
        if (t <= word.start)
            return 0
        if (t >= word.end)
            return 1
        const syls = word.syllables
        if (!syls || syls.length <= 1)
            return Math.max(0, Math.min(1, (t - word.start) / Math.max(0.03, word.end - word.start)))
        let p = 0
        for (let i = 0; i < syls.length; i++) {
            const s = syls[i]
            if (t < s.start)
                break
            if (t >= s.end) {
                p = s.p1
            } else {
                const frac = Math.max(0, Math.min(1, (t - s.start) / Math.max(0.03, s.end - s.start)))
                p = s.p0 + (s.p1 - s.p0) * frac
                break
            }
        }
        return Math.max(0, Math.min(1, p))
    }

    function parseLyricsPlus(data: var): var {
        if (!data || !Array.isArray(data.lyrics) || data.lyrics.length === 0)
            return null
        const source = String(data.metadata?.source || "").toLowerCase()
        const lines = []
        for (let i = 0; i < data.lyrics.length; i++) {
            const entry = data.lyrics[i]
            const text = String(entry?.text || "").trim()
            if (text === "")
                continue
            const start = Math.max(0, (Number(entry.time) || 0) / 1000)
            const dur = Math.max(0, (Number(entry.duration) || 0) / 1000)
            // Skip stray credit headers from non-Apple catalogs at the very start
            if (start < 3.0 && source !== "apple" && /^(lyrics\s*by|作词|作曲|编曲)/i.test(text))
                continue
            const words = buildWordsFromSyllabus(entry.syllabus)
            const endTime = dur > 0 ? start + dur : 0
            lines.push({ time: start, endTime: endTime, text: text, words: words })
        }
        if (lines.length === 0)
            return null
        if (player.duration > 90 && lines.length < 4)
            return null
        const lastTime = lines[lines.length - 1].time
        if (player.duration > 30 && lastTime > player.duration + 25)
            return null
        lines.sort((a, b) => a.time - b.time)
        return lines
    }

    function loadLyricsPlus(id: int, title: string, artist: string, onMiss: var) {
        let settled = false
        const finishMiss = () => {
            if (settled)
                return
            settled = true
            lpTimeout.stop()
            if (id === requestId)
                onMiss()
        }
        lpTimeout.onMissCallback = finishMiss
        lpTimeout.restart()

        let url = `https://lyricsplus.binimum.org/v2/lyrics/get?title=${encodeURIComponent(title)}&artist=${encodeURIComponent(artist)}&source=apple,lyricsplus,musixmatch`
        if (player.duration > 0)
            url += `&duration=${Math.round(player.duration)}`
        get(url, (status, text) => {
            if (settled || id !== requestId)
                return
            if (status === 200) {
                try {
                    const parsed = parseLyricsPlus(JSON.parse(text))
                    if (parsed !== null) {
                        settled = true
                        lpTimeout.stop()
                        fetchState = "ok"
                        synced = parsed
                        syncFromPlayer(false)
                        return
                    }
                } catch (e) {
                }
            }
            finishMiss()
        })
    }

    function get(url: string, done: var, ua: string) {
        const xhr = new XMLHttpRequest()
        xhr.open("GET", url)
        xhr.setRequestHeader("User-Agent", ua || settings.userAgent)
        xhr.onreadystatechange = () => {
            if (xhr.readyState === XMLHttpRequest.DONE && lyrics)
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
        // Snap immediately when lagging behind SMTC (>0.25s) or on backward jumps/seeks (>0.45s ahead);
        // gently close minor forward lag (0.05–0.25s) without jittering backward on delayed SMTC packets
        if (diff > 0.25 || diff < -0.45)
            setClock(pos)
        else if (diff > 0.05)
            setClock(elapsedSec + diff * 0.45)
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
        lpTimeout.stop()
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
        // Try Apple/Musixmatch word-level sync via LyricsPlus first, then fall back to LRCLIB -> lyrics.ovh
        loadLyricsPlus(id, title, artist, () => attempt(0))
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

    readonly property var activeList: displayMode === "romanized" && romSynced.length > 0 ? romSynced
        : displayMode === "romanized" && romPlain.length > 0 ? romPlain
        : displayMode === "translated" && transSynced.length > 0 ? transSynced
        : displayMode === "translated" && transPlain.length > 0 ? transPlain
        : synced.length > 0 ? synced : plain

    readonly property int pinnedBaseIndex: {
        const list = activeList
        if (!list || list.length === 0)
            return -1
        return activeIndex >= 0 ? Math.min(activeIndex, list.length - 1) : 0
    }

    function formattedLineAt(idx: int): string {
        void translations
        void displayMode
        const list = activeList
        if (!list || idx < 0 || idx >= list.length)
            return ""
        const item = list[idx]
        const raw = typeof item === "string" ? item : (item && item.text ? item.text : "")
        if (displayMode === "romanized" && romPlain.length === 0 && romSynced.length === 0)
            return romanizeLine(raw)
        if (displayMode === "translated" && transPlain.length === 0 && transSynced.length === 0)
            return (idx >= 0 && translations[idx]) ? translations[idx] : romanizeLine(raw)
        return raw
    }

    // Word tokens for karaoke rendering (never reads lyricSec so Repeaters only rebuild on line changes)
    function wordsForIndex(idx: int): var {
        void translations
        void displayMode
        void romSynced
        void transSynced
        const list = activeList
        if (!list || idx < 0 || idx >= list.length)
            return []
        const item = list[idx]
        if (typeof item !== "object" || item === null || typeof item.time !== "number")
            return []
        if (displayMode === "original" && item.words && item.words.length > 0)
            return item.words
        const text = formattedLineAt(idx)
        if (text === "")
            return []
        const startSec = item.time
        let endSec = (typeof item.endTime === "number" && item.endTime > startSec) ? item.endTime : 0
        if (endSec <= startSec) {
            const nextItem = idx + 1 < list.length ? list[idx + 1] : null
            const nextTime = (nextItem && typeof nextItem === "object" && typeof nextItem.time === "number")
                ? nextItem.time
                : (player.duration > startSec ? player.duration : startSec + 4.0)
            const gap = Math.max(0.5, nextTime - startSec)
            const naturalMax = Math.max(1.8, Math.min(8.5, text.length * 0.125 + 1.1))
            endSec = startSec + Math.min(gap * 0.94, naturalMax)
        }
        return synthesizeWords(text, startSec, endSec)
    }

    function timeAt(idx: int): real {
        const list = activeList
        if (!list || idx < 0 || idx >= list.length)
            return NaN
        const item = list[idx]
        return (typeof item === "object" && item !== null && typeof item.time === "number") ? item.time : NaN
    }

    function togglePinned(closePopupOnPin: bool) {
        pinned = !pinned
        if (hydrated)
            FileStore.write(pinPath, pinned ? "1" : "0")
        if (pinned && closePopupOnPin && popup.visible)
            popup.close()
    }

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
            lineList.positionViewAtIndex(index, ListView.Center)
            return
        }
        const item = lineList.itemAtIndex(index)
        if (!item) {
            followAnim.stop()
            lineList.positionViewAtIndex(index, ListView.Center)
            return
        }
        const at = item.mapToItem(lineList.contentItem, 0, 0).y
        const minY = lineList.originY - lineList.topMargin
        const maxY = Math.max(minY, lineList.originY + lineList.contentHeight + lineList.bottomMargin - lineList.height)
        const target = Math.max(minY, Math.min(maxY, at - (lineList.height - item.height) / 2))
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
        const savedPin = String(FileStore.read(pinPath) || "").trim()
        pinned = savedPin === "1" || savedPin === "true"
        syncOffset = settings.syncOffset
        hydrated = true
        load()
    }
    Component.onDestruction: {
        popup.hide()
        pinnedOverlay.hide()
    }

    onTrackKeyChanged: {
        syncOffset = settings.syncOffset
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
    onShownChanged: if (!shown) {
        popup.hide()
        pinnedOverlay.hide()
    }
    onActiveIndexChanged: {
        if (popup.visible && !manualScroll)
            follow(false)
    }
    onDisplayModeChanged: {
        if (hydrated)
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
        id: lpTimeout

        property var onMissCallback: null

        interval: 4500
        repeat: false
        onTriggered: {
            if (onMissCallback)
                onMissCallback()
        }
    }

    Timer {
        interval: (popup.visible || pinnedOverlay.visible) ? 16 : 100
        repeat: true
        running: player.playing && player.available && (lyrics.synced.length > 0 || lyrics.plain.length > 0 || popup.visible)
        onTriggered: {
            lyrics.advanceClock()
            if (interval >= 100)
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
            if (!lyrics.Window.window?.visible) {
                popup.hide()
                pinnedOverlay.hide()
            }
        }
        function onXChanged() { if (popup.visible) lyrics.placePopup() }
        function onYChanged() { if (popup.visible) lyrics.placePopup() }
    }

    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
        onClicked: mouse => {
            if (mouse.button === Qt.MiddleButton)
                lyrics.togglePinned(true)
            else
                lyrics.togglePopup()
        }
    }

    Row {
        id: row

        height: parent.height
        spacing: 6

        Label {
            anchors.verticalCenter: parent.verticalCenter
            visible: !lyrics.pinned && text !== ""
            width: Math.min(implicitWidth, lyrics.settings.barMaxWidth)
            text: lyrics.currentLine
            textFormat: Text.PlainText
            elide: Text.ElideRight
            horizontalAlignment: Text.AlignRight
            color: lyrics.settings.textColor
            opacity: lyrics.fetchState === "none" ? 0.6 : 1

            Behavior on opacity {
                NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
            }
        }

        Label {
            anchors.verticalCenter: parent.verticalCenter
            text: lyrics.theme.icons.music
            color: lyrics.settings.secondaryTextColor
            font: lyrics.settings.iconFont
        }

    }

    // Spicy-Lyrics-style centered word/syllable karaoke line with soft-feathered fill sweep & subtle float lift
    component KaraokeLine: Item {
        id: kLine

        property var words: []
        property real timeSec: 0
        property real maxWidth: 360
        property int maxRows: 0
        property font font
        property real lineHeight: 1.2
        property real liftPx: 1.8
        property color textColor: lyrics.settings.textColor
        property color unsungColor: Qt.alpha(textColor, lyrics.theme.dark ? 0.36 : 0.34)
        property real bgScale: 0.88

        readonly property var wrappedRows: {
            void kLine.font
            void kFm.font
            void kFm.height
            void kBgFm.height
            const list = words || []
            const usableW = Math.max(40, maxWidth - 10)
            if (list.length === 0 || maxWidth <= 20)
                return []
            const measureWord = (fm, txt) => Math.ceil(Math.max(fm.advanceWidth(txt), fm.boundingRect(txt).width) * 1.04) + 1
            const spaceW = Math.ceil(kFm.advanceWidth(" "))
            const bgSpaceW = Math.ceil(kBgFm.advanceWidth(" "))
            const rows = []
            let row = []
            let rowW = 0
            for (let i = 0; i < list.length; i++) {
                const w = list[i]
                const adv = w.bg ? measureWord(kBgFm, w.text) : measureWord(kFm, w.text)
                const sp = w.trailingSpace ? (w.bg ? bgSpaceW : spaceW) : 0
                if (row.length > 0 && rowW + adv > usableW) {
                    rows.push(row)
                    if (maxRows > 0 && rows.length >= maxRows)
                        break
                    row = [w]
                    rowW = adv + sp
                } else {
                    row.push(w)
                    rowW += adv + sp
                }
            }
            if (row.length > 0 && (maxRows <= 0 || rows.length < maxRows))
                rows.push(row)
            return rows
        }

        FontMetrics {
            id: kFm

            font.family: kLine.font.family
            font.pixelSize: kLine.font.pixelSize
            font.weight: kLine.font.weight
            font.variableAxes: kLine.font.variableAxes
        }

        FontMetrics {
            id: kBgFm

            font.family: kLine.font.family
            font.pixelSize: Math.max(9, Math.round(kLine.font.pixelSize * kLine.bgScale))
            font.weight: 600
            font.variableAxes: kLine.font.variableAxes
        }

        implicitWidth: maxWidth
        implicitHeight: kCol.implicitHeight

        Column {
            id: kCol

            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Math.max(1, Math.round(kLine.font.pixelSize * (kLine.lineHeight - 1)))

            Repeater {
                model: kLine.wrappedRows

                delegate: Row {
                    id: kRow

                    required property var modelData
                    readonly property var rowWords: modelData

                    anchors.horizontalCenter: parent ? parent.horizontalCenter : undefined
                    spacing: 0

                    Repeater {
                        model: kRow.rowWords

                        delegate: Item {
                            id: kWord

                            required property int index
                            required property var modelData

                            readonly property bool isLastInRow: index === kRow.rowWords.length - 1
                            readonly property bool isBg: !!modelData.bg
                            readonly property real prog: lyrics.wordProgress(modelData, kLine.timeSec)
                            readonly property bool active: prog > 0.001 && prog < 0.999
                            readonly property bool done: prog >= 0.999
                            readonly property real wordW: Math.min(kLine.maxWidth, baseLbl.implicitWidth)
                            readonly property real spaceW: {
                                void kFm.height
                                void kBgFm.height
                                return (!isLastInRow && modelData.trailingSpace)
                                    ? Math.ceil(isBg ? kBgFm.advanceWidth(" ") : kFm.advanceWidth(" ")) : 0
                            }
                            readonly property real feather: Math.min(18, Math.max(7, wordW * 0.28))
                            readonly property real solidX: prog * (wordW + feather) - feather
                            readonly property real bandStep: feather / 3

                            width: wordW + spaceW
                            height: baseLbl.implicitHeight
                            anchors.verticalCenter: parent ? parent.verticalCenter : undefined

                            Item {
                                id: wordVisual

                                width: kWord.wordW
                                height: kWord.height
                                y: kWord.active ? -kLine.liftPx : (kWord.done ? -kLine.liftPx * 0.2 : 0)
                                scale: kWord.active ? 1.03 : 1.0
                                transformOrigin: Item.Center

                                Behavior on y {
                                    NumberAnimation { duration: 190; easing.type: Easing.OutCubic }
                                }
                                Behavior on scale {
                                    NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                                }

                                // Base unsung / completed label
                                Label {
                                    id: baseLbl

                                    width: Math.min(implicitWidth, kLine.maxWidth)
                                    text: kWord.modelData.text
                                    textFormat: Text.PlainText
                                    elide: Text.ElideRight
                                    color: kWord.done
                                        ? (kWord.isBg ? Qt.alpha(kLine.textColor, 0.80) : kLine.textColor)
                                        : (kWord.isBg ? Qt.alpha(kLine.unsungColor, 0.85) : kLine.unsungColor)
                                    font.family: kLine.font.family
                                    font.pixelSize: kWord.isBg ? Math.max(9, Math.round(kLine.font.pixelSize * kLine.bgScale)) : kLine.font.pixelSize
                                    font.weight: kWord.isBg ? 600 : kLine.font.weight
                                    font.variableAxes: kLine.font.variableAxes
                                }

                                // Solid lit portion of the currently singing word
                                Item {
                                    visible: kWord.active
                                    x: 0
                                    y: 0
                                    width: Math.max(0, Math.min(kWord.wordW, kWord.solidX))
                                    height: parent.height
                                    clip: true

                                    Label {
                                        width: kWord.wordW
                                        text: baseLbl.text
                                        textFormat: Text.PlainText
                                        elide: Text.ElideRight
                                        color: kWord.isBg ? Qt.alpha(kLine.textColor, 0.82) : kLine.textColor
                                        font: baseLbl.font
                                    }
                                }

                                // Soft feathered gradient edge (3 bands: 72%, 44%, 20% over base unsung)
                                Item {
                                    readonly property real x0: Math.max(0, Math.min(kWord.wordW, kWord.solidX))
                                    readonly property real x1: Math.max(0, Math.min(kWord.wordW, kWord.solidX + kWord.bandStep))

                                    visible: kWord.active && x1 > x0
                                    x: x0
                                    y: 0
                                    width: x1 - x0
                                    height: parent.height
                                    clip: true
                                    opacity: 0.72

                                    Label {
                                        x: -parent.x
                                        width: kWord.wordW
                                        text: baseLbl.text
                                        textFormat: Text.PlainText
                                        elide: Text.ElideRight
                                        color: kWord.isBg ? Qt.alpha(kLine.textColor, 0.82) : kLine.textColor
                                        font: baseLbl.font
                                    }
                                }

                                Item {
                                    readonly property real x0: Math.max(0, Math.min(kWord.wordW, kWord.solidX + kWord.bandStep))
                                    readonly property real x1: Math.max(0, Math.min(kWord.wordW, kWord.solidX + kWord.bandStep * 2))

                                    visible: kWord.active && x1 > x0
                                    x: x0
                                    y: 0
                                    width: x1 - x0
                                    height: parent.height
                                    clip: true
                                    opacity: 0.44

                                    Label {
                                        x: -parent.x
                                        width: kWord.wordW
                                        text: baseLbl.text
                                        textFormat: Text.PlainText
                                        elide: Text.ElideRight
                                        color: kWord.isBg ? Qt.alpha(kLine.textColor, 0.82) : kLine.textColor
                                        font: baseLbl.font
                                    }
                                }

                                Item {
                                    readonly property real x0: Math.max(0, Math.min(kWord.wordW, kWord.solidX + kWord.bandStep * 2))
                                    readonly property real x1: Math.max(0, Math.min(kWord.wordW, kWord.solidX + kWord.bandStep * 3))

                                    visible: kWord.active && x1 > x0
                                    x: x0
                                    y: 0
                                    width: x1 - x0
                                    height: parent.height
                                    clip: true
                                    opacity: 0.20

                                    Label {
                                        x: -parent.x
                                        width: kWord.wordW
                                        text: baseLbl.text
                                        textFormat: Text.PlainText
                                        elide: Text.ElideRight
                                        color: kWord.isBg ? Qt.alpha(kLine.textColor, 0.82) : kLine.textColor
                                        font: baseLbl.font
                                    }
                                }
                            }
                        }
                    }
                }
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

                        // Compact media controls + Pin button
                        Row {
                            Layout.alignment: Qt.AlignVCenter
                            spacing: 4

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

                            TransportButton {
                                anchors.verticalCenter: parent.verticalCenter
                                primary: lyrics.pinned
                                filled: lyrics.pinned
                                glyph: lyrics.pinned ? lyrics.theme.icons.unpin : lyrics.theme.icons.pin
                                glyphSize: 15
                                onTapped: lyrics.togglePinned(true)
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
                                    onClicked: lyrics.displayMode = modeSeg.modelData.id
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
                        anchors.rightMargin: 8
                        topMargin: 10
                        bottomMargin: 10
                        spacing: 3
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        model: lyrics.displayMode === "romanized" && lyrics.romSynced.length > 0 ? lyrics.romSynced
                            : lyrics.displayMode === "romanized" && lyrics.romPlain.length > 0 ? lyrics.romPlain
                            : lyrics.displayMode === "translated" && lyrics.transSynced.length > 0 ? lyrics.transSynced
                            : lyrics.displayMode === "translated" && lyrics.transPlain.length > 0 ? lyrics.transPlain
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

                        WheelHandler {
                            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                            onWheel: event => {
                                followAnim.stop()
                                lyrics.manualScroll = true
                                resumeFollowTimer.restart()
                                const minY = lineList.originY - lineList.topMargin
                                const maxY = Math.max(minY, lineList.originY + lineList.contentHeight + lineList.bottomMargin - lineList.height)
                                const step = event.pixelDelta.y !== 0 ? event.pixelDelta.y : (event.angleDelta.y / 120) * 68
                                lineList.contentY = Math.max(minY, Math.min(maxY, lineList.contentY - step))
                                event.accepted = true
                            }
                        }

                        onMovementStarted: {
                            followAnim.stop()
                            lyrics.manualScroll = true
                            resumeFollowTimer.restart()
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

                            readonly property bool useKaraoke: current && seekable && popup.visible

                            width: lineList.width
                            height: Math.max(28, (useKaraoke && karaokeLoader.item ? karaokeLoader.item.implicitHeight : lineLabel.implicitHeight) + 16)
                            radius: 9
                            opacity: edgeFade
                            color: rowHover.containsMouse && seekable && !current ? lyrics.settings.hoverColor : "transparent"

                            Behavior on color {
                                ColorAnimation { duration: 180; easing.type: Easing.OutCubic }
                            }

                            Loader {
                                id: karaokeLoader

                                active: lyricRow.useKaraoke
                                visible: lyricRow.useKaraoke
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.leftMargin: 14
                                anchors.rightMargin: 14
                                anchors.verticalCenter: parent.verticalCenter
                                sourceComponent: Component {
                                    KaraokeLine {
                                        words: lyrics.wordsForIndex(lyricRow.index)
                                        timeSec: lyrics.lyricSec
                                        maxWidth: karaokeLoader.width
                                        lineHeight: 1.26
                                        liftPx: 2.0
                                        font.family: lyrics.settings.popupFont.family
                                        font.pixelSize: 16
                                        font.weight: 750
                                        font.variableAxes: lyrics.settings.popupFont.variableAxes
                                    }
                                }
                            }

                            Label {
                                id: lineLabel

                                visible: !lyricRow.useKaraoke
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.leftMargin: 14
                                anchors.rightMargin: 14
                                anchors.verticalCenter: parent.verticalCenter
                                horizontalAlignment: Text.AlignHCenter
                                text: {
                                    void lyrics.translations
                                    return lyrics.displayMode === "romanized" && lyrics.romPlain.length === 0 && lyrics.romSynced.length === 0 ? lyrics.romanizeLine(lyricRow.line)
                                        : lyrics.displayMode === "translated" && lyrics.transPlain.length === 0 && lyrics.transSynced.length === 0
                                            ? (lyricRow.index >= 0 && lyrics.translations[lyricRow.index] ? lyrics.translations[lyricRow.index] : lyrics.romanizeLine(lyricRow.line))
                                        : lyricRow.line
                                }
                                textFormat: Text.PlainText
                                wrapMode: Text.Wrap
                                lineHeight: 1.25
                                color: lyricRow.current ? lyrics.settings.textColor
                                    : rowHover.containsMouse && lyricRow.seekable ? lyrics.settings.textColor
                                    : lyrics.settings.secondaryTextColor
                                font.family: lyrics.settings.popupFont.family
                                font.pixelSize: lyricRow.current ? 16 : 14
                                font.weight: lyricRow.current ? 750 : lyrics.settings.popupFont.weight
                                font.variableAxes: lyrics.settings.popupFont.variableAxes
                                opacity: lyricRow.current ? 1
                                    : rowHover.containsMouse && lyricRow.seekable ? 0.92
                                    : lyricRow.dist === 1 ? 0.65
                                    : lyricRow.dist === 2 ? 0.44
                                    : lyricRow.past ? 0.28 : 0.34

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

    // ── Pinned 3-Row Floating Lyrics Overlay (centered below app bar) ────────
    PopupWindow {
        id: pinnedOverlay

        readonly property var barWin: lyrics.Window.window
        readonly property bool shouldShow: lyrics.pinned && lyrics.shown && !popup.visible
            && (lyrics.activeList.length > 0 || lyrics.fetchState === "loading")

        flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.NoDropShadowWindowHint
            | Qt.WindowDoesNotAcceptFocus
        width: 480
        height: Math.round(pinnedSurface.implicitHeight)
        x: barWin ? Math.round(barWin.x + (barWin.width - width) / 2) : 0
        y: barWin
            ? (lyrics.edge === "bottom"
                ? Math.round(barWin.y - height - lyrics.settings.popupGap)
                : Math.round(barWin.y + barWin.height + lyrics.settings.popupGap))
            : 0
        visible: shouldShow

        Backdrop {
            bar: pinnedOverlay.visible ? pinnedOverlay.barWin : null
            item: pinnedSurface
        }

        Rectangle {
            id: pinnedSurface

            anchors.left: parent.left
            anchors.right: parent.right
            implicitHeight: pinnedCol.implicitHeight + 16
            height: implicitHeight
            radius: lyrics.settings.popupRadius
            color: lyrics.settings.popupColor
            border.width: 1
            border.color: lyrics.settings.popupBorderColor
            clip: true

            HoverHandler {
                id: pinnedHover
            }

            Column {
                id: pinnedCol

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: 24
                anchors.rightMargin: 24
                spacing: 3

                // Row 1: Previous lyric line
                Label {
                    id: prevRow

                    readonly property int lineIdx: lyrics.pinnedBaseIndex - 1
                    readonly property real lineTime: lyrics.timeAt(lineIdx)

                    width: parent.width
                    height: Math.max(17, implicitHeight)
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: lyrics.pinnedBaseIndex >= 0 ? lyrics.formattedLineAt(lineIdx) : ""
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                    lineHeight: 1.14
                    color: lyrics.settings.secondaryTextColor
                    opacity: prevHover.containsMouse && !isNaN(lineTime) ? 0.85 : 0.45
                    font.family: lyrics.settings.popupSmallFont.family
                    font.pixelSize: 13
                    font.weight: lyrics.settings.popupSmallFont.weight
                    font.variableAxes: lyrics.settings.popupSmallFont.variableAxes

                    Behavior on opacity {
                        NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                    }

                    MouseArea {
                        id: prevHover

                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: !isNaN(prevRow.lineTime) ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: {
                            if (!isNaN(prevRow.lineTime))
                                lyrics.seekTo(prevRow.lineTime)
                        }
                    }
                }

                // Row 2: Active / Current lyric line (Spicy-Lyrics-style karaoke sweep)
                Item {
                    id: pinnedActiveWrap

                    readonly property bool hasWords: pinnedActiveKaraoke.words.length > 0
                        && !(lyrics.fetchState === "loading" && lyrics.activeList.length === 0)

                    width: parent.width
                    height: Math.max(22, hasWords ? pinnedActiveKaraoke.implicitHeight : pinnedActiveFallback.implicitHeight)

                    KaraokeLine {
                        id: pinnedActiveKaraoke

                        visible: pinnedActiveWrap.hasWords
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        words: pinnedOverlay.visible && lyrics.pinnedBaseIndex >= 0
                            ? lyrics.wordsForIndex(lyrics.pinnedBaseIndex) : []
                        timeSec: lyrics.lyricSec
                        maxWidth: parent.width
                        maxRows: 3
                        lineHeight: 1.18
                        liftPx: 1.8
                        font.family: lyrics.settings.popupFont.family
                        font.pixelSize: 16
                        font.weight: 750
                        font.variableAxes: lyrics.settings.popupFont.variableAxes
                    }

                    Label {
                        id: pinnedActiveFallback

                        visible: !pinnedActiveWrap.hasWords
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        text: lyrics.fetchState === "loading" && lyrics.activeList.length === 0
                            ? "Fetching lyrics…"
                            : lyrics.pinnedBaseIndex >= 0 ? lyrics.formattedLineAt(lyrics.pinnedBaseIndex) : ""
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        maximumLineCount: 3
                        elide: Text.ElideRight
                        lineHeight: 1.16
                        color: lyrics.settings.textColor
                        font.family: lyrics.settings.popupFont.family
                        font.pixelSize: 16
                        font.weight: 750
                        font.variableAxes: lyrics.settings.popupFont.variableAxes
                    }
                }

                // Row 3: Next lyric line
                Label {
                    id: nextRow

                    readonly property int lineIdx: lyrics.pinnedBaseIndex + 1
                    readonly property real lineTime: lyrics.timeAt(lineIdx)

                    width: parent.width
                    height: Math.max(17, implicitHeight)
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: lyrics.pinnedBaseIndex >= 0 ? lyrics.formattedLineAt(lineIdx) : ""
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                    lineHeight: 1.14
                    color: lyrics.settings.secondaryTextColor
                    opacity: nextHover.containsMouse && !isNaN(lineTime) ? 0.88 : 0.56
                    font.family: lyrics.settings.popupSmallFont.family
                    font.pixelSize: 13
                    font.weight: lyrics.settings.popupSmallFont.weight
                    font.variableAxes: lyrics.settings.popupSmallFont.variableAxes

                    Behavior on opacity {
                        NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                    }

                    MouseArea {
                        id: nextHover

                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: !isNaN(nextRow.lineTime) ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: {
                            if (!isNaN(nextRow.lineTime))
                                lyrics.seekTo(nextRow.lineTime)
                        }
                    }
                }
            }

            // Hover-only subtle unpin button in top-right corner
            Rectangle {
                anchors.top: parent.top
                anchors.right: parent.right
                anchors.margins: 5
                width: 20
                height: 20
                radius: 6
                opacity: pinnedHover.hovered || unpinHover.containsMouse ? 1 : 0
                visible: opacity > 0
                color: unpinHover.containsMouse ? lyrics.settings.hoverColor : Qt.alpha(lyrics.settings.textColor, 0.08)

                Behavior on opacity {
                    NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
                }

                Label {
                    anchors.centerIn: parent
                    text: lyrics.theme.icons.unpin
                    color: unpinHover.containsMouse ? lyrics.settings.textColor : lyrics.settings.secondaryTextColor
                    font.family: lyrics.theme.iconFontFamily
                    font.pixelSize: 12 + lyrics.theme.iconSizeAdjust
                }

                MouseArea {
                    id: unpinHover

                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: lyrics.togglePinned(false)
                }
            }
        }
    }
}
