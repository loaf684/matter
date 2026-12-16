pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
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
        property int popupWidth: 460
        property int popupHeight: 440
        // LRCLIB asks every client to say who it is
        property string userAgent: "YASB-Lyrics/1.0 (YASB widget)"
        // Genius pages refuse non-browser clients, so its requests go out as a browser
        property string browserUserAgent: "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36"
        // How lines read on the bar and in the popup: original script, romanized, or translated
        property string defaultMode: "original"
        property string targetLang: "en"
        // Optional email for the translation service's free tier; empty uses the anonymous quota
        property string translateEmail: ""

        property color textColor: theme.colors.text
        property color secondaryTextColor: theme.colors.textSecondary
        property color accentColor: theme.colors.accent
        property color textOnAccentColor: theme.colors.textOnAccent
        property font iconFont
        iconFont.family: "lucide"
        iconFont.pixelSize: theme.bar.iconFont.pixelSize

        property color popupColor: theme.popup.background
        property color popupBorderColor: theme.popup.border
        property real popupRadius: theme.popup.radius
        property real popupGap: theme.popup.gap
        property int popupOpenDuration: theme.popup.openDuration
        property int popupCloseDuration: theme.popup.closeDuration
        property font popupFont
        popupFont.family: theme.popup.font.family
        popupFont.pixelSize: 13
        property font popupTitleFont
        popupTitleFont.family: theme.popup.font.family
        popupTitleFont.pixelSize: 15
        popupTitleFont.weight: 600
        property font popupSmallFont
        popupSmallFont.family: theme.popup.font.family
        popupSmallFont.pixelSize: 12
    }

    required property BarBase bar
    readonly property Theme theme: bar.theme
    readonly property Settings settings: Settings {
        theme: lyrics.theme
    }

    readonly property string edge: bar.edge
    readonly property bool shown: player.available && player.playing && player.title !== ""

    // Synced lines as [{time, text}], or plain lines as [text] when no sync exists
    property var synced: []
    property var plain: []
    // idle, loading, ok or none for the current track
    property string fetchState: "idle"
    property string requestedKey: ""
    property int requestId: 0
    // When the user last scrolled the popup by hand, so following the song does not fight them
    property real lastScrollAt: 0
    // Playback time on our own clock. Some players report no duration, or a position that never
    // moves, which would freeze the bar line; this clock runs while playing and re-anchors
    // whenever the player's position actually jumps (a seek, a new track).
    property real elapsedSec: 0
    property real lastSmtcPos: 0
    property string displayMode: settings.defaultMode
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
    readonly property int currentIndex: {
        if (synced.length > 0) {
            let index = -1
            for (let i = 0; i < synced.length; i++) {
                if (synced[i].time <= elapsedSec)
                    index = i
                else
                    break
            }
            return index
        }
        if (plain.length > 0) {
            // Estimate by position when the track length is known, else by a typical line length
            const raw = player.duration > 0 ? elapsedSec / player.duration * plain.length : elapsedSec / 4.5
            return Math.max(0, Math.min(plain.length - 1, Math.floor(raw)))
        }
        return -1
    }
    readonly property string currentLine: {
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
            if (lines[i].time <= elapsedSec)
                idx = i
            else
                break
        }
        return idx
    }

    function plainIndexFor(count: int): int {
        const raw = player.duration > 0 ? elapsedSec / player.duration * count : elapsedSec / 4.5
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
    // (synced when the entry has timing), then on Genius (plain lines). Validated by script:
    // entries named "(Romanized)" are mislabeled often enough that the text itself must be Latin.
    function fetchVariant(kind: string, done: var) {
        const langName = settings.targetLang === "en" ? "English" : settings.targetLang
        const marker = kind === "romanized" ? "romanized" : "translation"
        const query = `${cleanTitle(player.title)} ${cleanArtist(player.artist)} ${kind === "romanized" ? "romanized" : langName + " translation"}`
        get(`https://lrclib.net/api/search?q=${encodeURIComponent(query)}`, (status, text) => {
            if (status === 200) {
                try {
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
                        if (kind === "romanized") {
                            if (timed.length > 0)
                                romSynced = timed
                            else if (synced.length > 0 && plainLines.length > 0)
                                romSynced = alignTimed(synced, plainLines, true)
                            else
                                romPlain = plainLines
                        } else {
                            if (timed.length > 0)
                                transSynced = timed
                            else if (synced.length > 0 && plainLines.length > 0)
                                transSynced = alignTimed(synced, plainLines, false)
                            else
                                transPlain = plainLines
                        }
                        done(true)
                        return
                    }
                } catch (e) {
                }
            }
            fetchGeniusVariant(kind, done)
        })
    }

    function fetchGeniusVariant(kind: string, done: var) {
        const langName = settings.targetLang === "en" ? "English" : settings.targetLang
        const suffix = kind === "romanized" ? "romanized" : `${langName} Translation`
        const title = cleanTitle(player.title)
        const artist = cleanArtist(player.artist)
        const queries = [`${artist} ${title} ${suffix}`, `${title} ${suffix}`]
        const attempt = index => {
            if (index >= queries.length) {
                done(false)
                return
            }
            get(`https://genius.com/api/search?q=${encodeURIComponent(queries[index])}`, (status, text) => {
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
                    } else {
                        if (synced.length > 0)
                            transSynced = alignTimed(synced, lines, false)
                        else
                            transPlain = lines
                    }
                    done(true)
                }, settings.browserUserAgent)
            }, settings.browserUserAgent)
        }
        attempt(0)
    }

    function fetchRomanized() {
        if (romFetched)
            return
        const lines = lineTexts()
        if (lines.length === 0 || detectScript(lines[0]) === "en")
            return
        romFetched = true
        fetchVariant("romanized", ok => {
            if (!ok)
                romFetched = false
        })
    }

    // One line through Google's endpoint first (better quality), MyMemory as fallback; results are session-cached
    function translateLine(line: string, src: string, done: var) {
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
            }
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
        })
    }

    function translateViaMyMemory() {
        const lines = lineTexts()
        const src = sourceLang()
        translations = lines.map(() => "")
        translatedFetched = true
        if (src === settings.targetLang) {
            translations = lines.slice()
            translating = false
            return
        }
        let i = 0
        const step = () => {
            if (i >= lines.length) {
                translating = false
                return
            }
            const line = lines[i]
            const cacheKey = `${src}|${settings.targetLang}|${line}`
            const put = (value) => {
                const copy = translations.slice()
                copy[i] = value
                translations = copy
                i++
                step()
            }
            if (translationCache[cacheKey]) {
                put(translationCache[cacheKey])
            } else if (settings.targetLang === "en" && detectScript(line) === "en") {
                put(line)
            } else {
                translateLine(line, src, translated => {
                    if (translated !== line) {
                        const cache = Object.assign({}, translationCache)
                        cache[cacheKey] = translated
                        translationCache = cache
                    }
                    put(translated)
                })
            }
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
        translating = true
        fetchVariant("translated", ok => {
            if (ok) {
                translatedFetched = true
                translating = false
            } else {
                translateViaMyMemory()
            }
        })
    }

    function splitPlain(text: string): var {
        return text.split("\n").map(line => line.trim()).filter(line => line.length > 0)
    }

    function parseLrc(text: string): var {
        const out = []
        const stamps = /\[(\d+):([\d.]+)\]/g
        let match = stamps.exec(text)
        while (match !== null) {
            const time = parseFloat(match[1]) * 60 + parseFloat(match[2])
            const rest = text.slice(stamps.lastIndex).split("\n")[0].trim()
            if (rest !== "")
                out.push({ time: time, text: rest })
            match = stamps.exec(text)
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
                        plain = lines
                        fetchState = "ok"
                        return
                    }
                } catch (e) {
                }
            }
            fetchState = "none"
        })
    }

    // The search hit to use: synced beats plain, and a hit near the track's length beats a far one
    function pickBest(results: var): var {
        let best = null
        let bestScore = -1
        for (const item of results) {
            if (item.instrumental)
                continue
            const hasSync = (item.syncedLyrics || "").trim() !== ""
            const hasPlain = (item.plainLyrics || "").trim() !== ""
            if (!hasSync && !hasPlain)
                continue
            let score = hasSync ? 100 : 10
            if (player.duration > 0 && item.duration > 0)
                score -= Math.min(60, Math.abs(item.duration - player.duration) * 2)
            if (score > bestScore) {
                bestScore = score
                best = item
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
            synced = timed
            fetchState = "ok"
            return true
        }
        const lines = splitPlain(best.plainLyrics || "")
        if (lines.length > 0) {
            plain = lines
            fetchState = "ok"
            return true
        }
        return false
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
        elapsedSec = player.position
        lastSmtcPos = player.position
        const id = ++requestId
        const title = cleanTitle(player.title)
        const artist = cleanArtist(player.artist)
        const duration = Math.round(player.duration)
        const attempts = [
            { url: `https://lrclib.net/api/search?track_name=${encodeURIComponent(title)}&artist_name=${encodeURIComponent(artist)}&album_name=${encodeURIComponent(player.albumTitle)}`, many: true },
            { url: `https://lrclib.net/api/search?track_name=${encodeURIComponent(title)}&artist_name=${encodeURIComponent(artist)}`, many: true },
            { url: `https://lrclib.net/api/search?track_name=${encodeURIComponent(player.title)}&artist_name=${encodeURIComponent(artist)}`, many: true },
            { url: `https://lrclib.net/api/get?track_name=${encodeURIComponent(title)}&artist_name=${encodeURIComponent(artist)}&album_name=${encodeURIComponent(player.albumTitle)}&duration=${duration}`, many: false },
            { url: `https://lrclib.net/api/get?track_name=${encodeURIComponent(title)}&artist_name=${encodeURIComponent(artist)}&duration=${duration}`, many: false }
        ]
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

    function placePopup() {
        popup.place(lyrics, edge, settings.popupGap, "center")
    }

    function togglePopup() {
        if (popup.visible)
            popup.close()
        else {
            placePopup()
            popup.open()
        }
    }

    function follow() {
        const index = effectiveIndex()
        if (index < 0 || !lineList.contentItem)
            return
        const item = lineList.itemAtIndex(index)
        if (!item)
            return
        const at = item.mapToItem(lineList.contentItem, 0, 0).y
        let target = at - (lineList.height - item.height) / 2
        target = Math.max(0, Math.min(Math.max(0, lineList.contentHeight - lineList.height), target))
        followAnim.stop()
        followAnim.to = target
        followAnim.start()
    }

    NumberAnimation {
        id: followAnim

        target: lineList
        property: "contentY"
        duration: 350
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

    Component.onCompleted: load()
    Component.onDestruction: popup.hide()

    onTrackKeyChanged: load()
    onShownChanged: if (!shown)
        popup.hide()
    onCurrentIndexChanged: {
        if (popup.visible && Date.now() - lastScrollAt > 4000)
            follow()
    }
    // Lines can arrive after the user already picked Romanized or Translated
    function whenLinesArrived() {
        if (displayMode === "romanized")
            fetchRomanized()
        else if (displayMode === "translated" && fetchState === "ok")
            fetchTranslations()
    }

    onSyncedChanged: whenLinesArrived()
    onPlainChanged: whenLinesArrived()

    Timer {
        interval: 250
        repeat: true
        running: player.playing && player.available
        onTriggered: {
            lyrics.elapsedSec += 0.25
            const pos = player.position
            if (pos > 0 && pos !== lyrics.lastSmtcPos && Math.abs(pos - lyrics.elapsedSec) > 2)
                lyrics.elapsedSec = pos
            lyrics.lastSmtcPos = pos
        }
    }

    NowPlaying {
        id: player

        // Position drives the current line; check often only while seen playing
        positionInterval: lyrics.visible ? 250 : 1000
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
            text: "\ue122"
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

    BackdropPopup {
        id: popup

        property real reveal: 0

        enter: NumberAnimation { target: popup; property: "reveal"; to: 1; duration: lyrics.settings.popupOpenDuration; easing.type: Easing.OutCubic }
        exit: NumberAnimation { target: popup; property: "reveal"; to: 0; duration: lyrics.settings.popupCloseDuration; easing.type: Easing.InCubic }
        onVisibleChanged: {
            if (!visible)
                reveal = 0
            else
                lyrics.follow()
        }

        width: lyrics.settings.popupWidth
        height: lyrics.settings.popupHeight
        anchor: lyrics
        theme: lyrics.theme
        font.family: lyrics.settings.popupFont.family
        font.pixelSize: lyrics.settings.popupFont.pixelSize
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
            clip: true


            Item {
                id: headerRow

                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.margins: 14
                height: 54

                Rectangle {
                    id: artBox

                    width: 54
                    height: 54
                    radius: 10
                    clip: true
                    color: lyrics.settings.secondaryTextColor
                    opacity: player.thumbnail !== "" ? 1 : 0
                    visible: opacity > 0

                    Image {
                        anchors.fill: parent
                        source: player.thumbnail
                        fillMode: Image.PreserveAspectCrop
                    }
                }

                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    x: player.thumbnail !== "" ? 68 : 0
                    width: parent.width - x
                    spacing: 2

                    Label {
                        width: parent.width
                        text: player.title
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: lyrics.settings.textColor
                        font: lyrics.settings.popupTitleFont
                    }

                    Label {
                        width: parent.width
                        text: [player.artist, player.albumTitle].filter(text => text !== "").join(" — ")
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: lyrics.settings.secondaryTextColor
                        font: lyrics.settings.popupSmallFont
                    }
                }
            }

            Rectangle {
                id: modeRow

                anchors.top: headerRow.bottom
                anchors.topMargin: 12
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: 14
                anchors.rightMargin: 14
                height: 30
                radius: 9
                color: Qt.alpha(lyrics.settings.textColor, 0.08)

                Row {
                    anchors.fill: parent

                    Repeater {
                        model: [{ "id": "original", "label": "Original" }, { "id": "romanized", "label": "Romanized" }, { "id": "translated", "label": "Translated" }]

                        delegate: Item {
                            required property var modelData

                            readonly property bool selected: modelData.id === lyrics.displayMode

                            width: parent.width / 3
                            height: parent.height

                            Rectangle {
                                anchors.fill: parent
                                anchors.margins: 2
                                radius: 7
                                color: selected ? lyrics.settings.accentColor : "transparent"

                                Behavior on color {
                                    ColorAnimation { duration: 150; easing.type: Easing.OutCubic }
                                }
                            }

                            Label {
                                anchors.centerIn: parent
                                text: modelData.label
                                color: selected ? lyrics.settings.textOnAccentColor : lyrics.settings.secondaryTextColor
                                font.pixelSize: 12
                                font.weight: selected ? 600 : 400
                            }

                            TapHandler {
                                cursorShape: Qt.PointingHandCursor
                                onTapped: {
                                    lyrics.displayMode = modelData.id
                                    if (modelData.id === "translated")
                                        lyrics.fetchTranslations()
                                    else if (modelData.id === "romanized")
                                        lyrics.fetchRomanized()
                                }
                            }
                        }
                    }
                }
            }

            Label {
                id: popupStatus

                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.margins: 14
                visible: lyrics.fetchState === "loading" || lyrics.fetchState === "none" || lyrics.translating
                text: lyrics.translating ? "Translating…" : lyrics.fetchState === "loading" ? "Fetching lyrics…" : "No lyrics found for this track."
                color: lyrics.settings.secondaryTextColor
                font: lyrics.settings.popupSmallFont
            }

            ListView {
                id: lineList

                anchors.top: modeRow.bottom
                anchors.topMargin: 8
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: popupStatus.visible ? popupStatus.top : parent.bottom
                anchors.bottomMargin: popupStatus.visible ? 8 : 14
                anchors.leftMargin: 14
                anchors.rightMargin: 14
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: lyrics.displayMode === "romanized" && lyrics.romPlain.length > 0 ? lyrics.romPlain
                    : lyrics.displayMode === "romanized" && lyrics.romSynced.length > 0 ? lyrics.romSynced
                    : lyrics.displayMode === "translated" && lyrics.transPlain.length > 0 ? lyrics.transPlain
                    : lyrics.displayMode === "translated" && lyrics.transSynced.length > 0 ? lyrics.transSynced
                    : lyrics.synced.length > 0 ? lyrics.synced : lyrics.plain
                onMovementStarted: {
                    followAnim.stop()
                    lyrics.lastScrollAt = Date.now()
                }

                delegate: Item {
                    required property int index
                    required property var modelData

                    readonly property bool current: index === lyrics.effectiveIndex()
                    readonly property string line: typeof modelData === "string" ? modelData : modelData.text
                    readonly property int dist: Math.abs(index - lyrics.effectiveIndex())
                    // Fade a line out as its centre approaches a list edge that
                    // still has lines beyond it (the opacity Behavior smooths it)
                    readonly property real edgeFade: {
                        let fade = 1
                        const centre = y - lineList.contentY + height / 2
                        if (lineList.contentY > 4)
                            fade = Math.min(fade, Math.max(0, Math.min(1, centre / 36)))
                        if (lineList.contentY < lineList.contentHeight - lineList.height - 4)
                            fade = Math.min(fade, Math.max(0, Math.min(1, (lineList.height - centre) / 36)))
                        return fade
                    }
                    property real fontSize: current ? 15 : 13

                    width: lineList.width
                    height: lineLabel.implicitHeight + 10

                    Behavior on fontSize {
                        NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
                    }

                    Label {
                        id: lineLabel

                        anchors.left: parent.left
                        anchors.leftMargin: current ? 2 : 8
                        anchors.right: parent.right
                        anchors.rightMargin: 8
                        y: 5
                        text: lyrics.displayMode === "romanized" && lyrics.romPlain.length === 0 && lyrics.romSynced.length === 0 ? lyrics.romanizeLine(parent.line)
                            : lyrics.displayMode === "translated" && lyrics.transPlain.length === 0 && lyrics.transSynced.length === 0 ? lyrics.displayLine(parent.line, parent.index)
                            : parent.line
                        textFormat: Text.PlainText
                        wrapMode: parent.current ? Text.Wrap : Text.NoWrap
                        elide: parent.current ? Text.ElideNone : Text.ElideRight
                        color: parent.current ? lyrics.settings.accentColor : lyrics.settings.secondaryTextColor
                        font.pixelSize: parent.fontSize
                        font.weight: parent.current ? 600 : 400
                        opacity: (parent.dist === 0 ? 1 : parent.dist === 1 ? 0.8 : parent.dist === 2 ? 0.62 : 0.45) * parent.edgeFade

                        Behavior on opacity {
                            NumberAnimation { duration: 300; easing.type: Easing.OutCubic }
                        }
                        Behavior on anchors.leftMargin {
                            NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
                        }
                    }

                    TapHandler {
                        cursorShape: Qt.PointingHandCursor
                        onTapped: {
                            if (typeof modelData === "object" && modelData !== null && typeof modelData.time === "number" && modelData.time === modelData.time)
                                player.seek(modelData.time)
                        }
                    }
                }
            }

            // Where in the song the lines have got to
            Item {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: 3
                visible: player.duration > 0

                Rectangle {
                    anchors.fill: parent
                    color: lyrics.settings.secondaryTextColor
                    opacity: 0.25
                }

                Rectangle {
                    height: parent.height
                    width: parent.width * Math.max(0, Math.min(1, lyrics.elapsedSec / player.duration))
                    color: lyrics.settings.accentColor
                }
            }
        }
    }
}
