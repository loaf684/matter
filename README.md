<p align="center">
  <img src="assets/icon.png" alt="matter icon" width="120" height="120" />
</p>

<h1 align="center">matter</h1>

<p align="center">
  An Apple-style frosted-glass top bar for Windows built on <a href="https://github.com/amnweb/yasb">YASB 3</a> — with dynamic Material You accents via Matugen, switchable icon packs, live Weather, macOS Dock taskbar magnification, Control Center, word-synced karaoke &amp; pinned Lyrics, and an all-in-one Wallpapers &amp; Media manager (Wallpaper Engine + Steam Workshop, Wallhaven, Local Gallery, Danbooru, and Pawchive).
</p>

![matter bar](screenshots/bar.png)

![Wallpapers manager and pinned karaoke lyrics](screenshots/wallpaper-manager.jpg)

<p align="center"><img src="screenshots/lyrics.jpg" alt="Lyrics popup with karaoke word sync, Romanized/Translated tabs, and pin toggle" width="420"></p>

## Requirements

- Windows 10/11
- **YASB 3.0.0 Dev** — uses YASB 3's QML widget/settings APIs and services (not compatible with YASB 1.x).
- **Fonts**:
  - [Google Sans Flex](https://fonts.google.com/specimen/Google+Sans+Flex) (variable font, rendered with `ROND: 60`) for bar and popup text.
  - [Material Symbols Rounded](https://fonts.google.com/icons) (Outline & Filled) for the default icon pack. `themes/unified.qml` also supports switching `iconPack` to [Phosphor](https://phosphoricons.com) (`"phosphor"`) or [Lucide](https://lucide.dev) (`"lucide"`).
  - Segoe Fluent Icons (ships with Windows).
- **Optional**:
  - [Matugen](https://github.com/InioX/matugen) (`matugen` on `PATH`) for automatic Material You accent colors extracted from your wallpaper (falls back cleanly to `#5EA0FF` when absent).
  - [Wallpaper Engine](https://store.steampowered.com/app/431960/Wallpaper_Engine/) + Steam for live Scene/Video/Web wallpapers, built-in Steam Workshop browsing/subscribing, live per-wallpaper & global settings, and Matugen palette syncing.
  - A personal [Wallhaven](https://wallhaven.cc/settings/account) API key (entered in the Wallpapers **Settings** tab and stored locally outside git) for NSFW/higher-limit Wallhaven browsing.

## Install

### Quick Install (recommended — PowerShell, no admin required)

```powershell
irm https://raw.githubusercontent.com/loaf684/matter/main/install.ps1 | iex
```

The installer automatically:
- Clones or downloads `matter` to `%USERPROFILE%\.config\matter` (backs up any existing folder first).
- Downloads and installs **Google Sans Flex** and **Material Symbols Rounded** (Outline & Filled) per-user directly from Google Fonts.
- Sets `YASB_CONFIG_HOME` so YASB and `matugen` helper scripts resolve cleanly.
- Checks for **YASB 3** and optional **Matugen**, then restarts YASB.

<details>
<summary>Manual install / already cloned</summary>

1. Clone this repository and run `.\install.ps1` inside the folder (installs fonts, points `YASB_CONFIG_HOME` at the clone, and restarts YASB), **or** set `YASB_CONFIG_HOME` manually and install [Google Sans Flex](https://fonts.google.com/specimen/Google+Sans+Flex) + [Material Symbols Rounded](https://fonts.google.com/icons) (Outline & Filled).
2. *(Optional)* Make sure `matugen` is on your `PATH` (`cargo install matugen` or `scoop install matugen`) for dynamic wallpaper-based accent colors.
3. Open the Wallpapers manager by hovering the right edge of your screen for 1 second or pressing `Ctrl+Alt+W` to add local wallpaper folders or configure **Settings** (`⚙`).

</details>

## What's on the bar

### Left

- **Clock** — bold time and date (`HH:mm  ddd, d MMM`). Left-click opens a calendar popup that automatically detects your Windows country/region (`HKCU\Control Panel\International\Geo`, or optional `holidayCountry` setting) and highlights public holidays worldwide via Nager.Date + Google Calendar public holiday feeds (with built-in SKB 3 Menteri + *cuti bersama* fallback when in Indonesia), displaying holiday names cleanly on holiday dates and the full date on normal dates. Right-click opens a countdown timer popup with presets, a custom duration field, mouse-wheel duration adjustment (scroll ±1 min, `Shift` ±5 min), and a looping alarm sound.
- **Weather** — live condition icon, feels-like temperature, and current condition label beside the Clock (middle-click cycles **Full** / **Temp** / **Icon** modes, right-click refreshes). Auto-detects location via Windows Location Services (GPS/Wi-Fi, preserving accurate fixes without downgrading to IP) with IP geolocation fallback, plus inline city search, Google Maps URL / coordinate pinning, and °C/°F toggle persisted locally. Clicking opens a detailed Open-Meteo Forecast + Air Quality popup with a 24-hour strip, 3×2 atmospheric grid (Wind + gusts, Humidity + dew point, UV Index, US AQI + PM2.5, Pressure, Visibility + cloud cover), Sunrise/Sunset daylight progress bar, and 7-day forecast.
- **Wallpapers** *(hidden from bar; opens via 1s right-edge screen hover or `Ctrl+Alt+W`)* — centered frosted-glass wallpaper manager (compact balanced width by default, configurable Compact / Balanced / Wide in Settings) featuring an uncropped true-size hero preview (`Space` fullscreen lightbox), a responsive virtualized grid with persistent per-tab scroll memory and smooth infinite scroll, **multi-select & batch actions** (`Select`, hover checkboxes, `Ctrl+Click`, `Shift+Click`, `Ctrl+A` for bulk Favorite, Save, Subscribe/Unsubscribe, Hide/Restore), and `sweep`/`zoom`/`hyperspeed` static transitions:
  - **Wallpaper Engine** (*Installed*, *Workshop* & *Hidden*): browse, search, individually toggle age ratings (`SFW` / `Q` / `18+`), wallpaper types (`Scene` / `Video` / `Web` / `App`), and genre/tag chips (all enabled by default — click any tag to hide/exclude it); subscribe/unsubscribe on Steam Workshop with live download progress; click the **`👤 <author> · <N>`** pill (or right-click / paste a Steam profile URL) to **browse all published wallpapers by any author** with **Most Sub**, Recent, Popular, and Top Rated sorting (`× Close`, `Esc`, or Mouse Back returns cleanly to your previous tab and scroll without leaving the profile stuck open); control playback/audio (mute/pause persisted and re-applied on boot — Wallpaper Engine autostarts first — and on every switch); a static choice is remembered across boots (Wallpaper Engine autostart synced off, any WE autostart cover stopped gracefully at boot and the static image re-asserted directly — no blank transition, and WE is never force-killed on boot/static paths); tweak per-wallpaper live settings (persisted local overrides, re-applied on boot/switch and cached) and global Wallpaper Engine settings; in-flight downloads appear under **Installed** with live progress; applying closes the preview popup (toggleable in Settings); and retheme **Matugen** from live wallpapers.
  - **Wallhaven**: complete sorting/filtering (`Relevance`, `Toplist` + range, `Hot`, `Latest`, `Random`, `Views`, `Favs`, categories, purity, `At least`/`Exact` resolution, wide/ultrawide/portrait/square ratios, 29-color swatch picker, AI Art filter), built-in **Hidden** view (`← Browse` / scoped **Restore all**), uploader profile browsing with clean `× Close` returning to the prior tab/page without leaving the profile open, highlighted **Artist / Model / Character** tags with direct `id:<tagId>` click-to-search, permanent **Save** to Gallery, and an auto-cleaned temporary cache (keeps only the active applied file so disk usage never bloats).
  - **Gallery**, **Favorites**, and **Settings** (`⚙`): local folder library (`+ Add Folder`, `Default`/`A–Z`/`Newest` sorting) with a built-in **Hidden** pill in the folder bar, unified Favorites deduplicated canonically across Wallhaven, Gallery, and Wallpaper Engine, and non-destructive per-tab Hide/Restore (integrated directly into **Wallpaper Engine**, **Wallhaven**, and **Gallery**). Settings (`⚙`) uses a 4-category sidebar: **General & Theme** (Matugen palette, transitions, hover delay, popup width, and **Visible Tabs** toggles to hide/show individual top tabs), **Wallpaper Engine**, **Accounts** (Wallhaven API key, Danbooru login, Pawchive login), and **Folders & Storage** (local folders, Wallhaven & media download folders, and temporary cache cleanup).
  - **Booru (`danbooru.donmai.us`)**: full-width uncropped artwork grid with live color-coded tag autocomplete, automatic Secure DNS (DoH — no proxy needed), individual `G / S / Q / E` rating toggles, Sort (`Newest`, `Score`, `Favs`, `Hot`, `Random`, `Wide`, `Portrait`) and Media filters (`All`, `Img`, `GIF`, `Vid`), Popular/Curated/Most Viewed with Day/Week/Month & date stepper, Pools + Pool Reader, Artists browser with Pin/Hide Artist (`× Close` restores your previous view), Username + API Key login with Favorites, Favorite Groups, Upvote/Downvote, Saved Searches, inline Wiki, Parent/Children/Pixiv links, Copy Tags, Account & Local Blacklist with inline **Filter: On/Off** & account sync, native progressive video playback, clear button-state download/apply indicators (`✓ Downloaded` / `✓ Applied`), and unified Set as Wallpaper using the shared auto-cleaning temporary wallpaper cache (cleanly stops Wallpaper Engine + Matugen sync).
  - **Pawchive (`pawchive.pw`)**: defaults to Popular (`Recent` / `Day` / `Week` / `Month` + date stepper), searchable 100k+ Creators directory (cached TSV index for sub-second search, service filter & sort), Global Tags, Random Post/Creator, SHA-256 Hash & File Lookup, full Creator Profile (Posts, Creator Tags, Announcements, Linked Accounts, Fanbox Fancards + clean `× Close`), full multi-attachment Post Lightbox (carousel, native progressive video & audio streaming via MFPlay, Download / Download All with clean `✓ Downloaded` / `✓ Applied` button feedback, unified Set as Wallpaper via the auto-cleaning temporary cache + Matugen sync, links, tags, revisions, comments, prev/next, flag), **Hide Creators**, and **Pawchive Account Login** (username/password or session cookie) with **account-synced Favorite Creators & Posts**.

### Center

- **Taskbar** — pinned and open apps (`21px` icons) with macOS Dock-style hover magnification, live window previews with desktop peek, app grouping with window-count badges, and dynamic-accent active indicators. Drag icons horizontally to reorder (persisted by YASB). Left-click activates, middle-click launches a new instance, and right-click opens the app context menu (including *End task*).

### Right

- **Lyrics** — right-aligned live lyric line + music icon beside Systray (hides bar text while pinned, hidden when nothing is playing). Fetches word/syllable-synced lyrics from **LyricsPlus** (Apple/Musixmatch) with **LRCLIB** (including Enhanced LRC) and **lyrics.ovh** fallback. Click for a frosted-glass popup with a Now Playing card (rounded album art, playback controls, and **Pin** button), **Original / Romanized / Translated** tabs with fast batched Kanji/Hanzi/Hangul-aware romanization & translation, centered 60 FPS Spicy-Lyrics-style word-sweep karaoke animation, mouse-wheel scrolling with a floating **Sync** pill, per-track **« earlier / later »** sync-offset controls (resets automatically on track change), and a seekable progress bar. Middle-click or click **Pin** to float a compact 3-row karaoke overlay centered below the bar.

- **Systray** — YASB's system tray with a full-size bar chevron and crisp `16×16` app tray icons.
- **Bluetooth** — uniform monochrome bar icon (matching neighboring bar icons across off, on, and connected states) with an on-demand WinRT devices popup (scans only while open to keep idle CPU under 0.5%), battery percentages, and quick connect/disconnect controls.
- **Network** — YASB's Network widget with unified theme icons and frosted-glass popup.
- **ControlPanel** (*Control Center*) — quick-settings popup featuring live display brightness, a persistent driver-level gamma dimmer, Windows Night Light toggle & warmth strength slider, master output volume with an **output device picker** and **real-time per-app volume mixer**, microphone volume with an **input device picker**, Windows power mode selector, and battery status.
- **BatteryIcon** — compact horizontal battery capsule with a centered charge percentage inside the body, an external right-side pulsing charging bolt, low-battery warning color, and a details popup with screen/sleep timeout presets.
- **Notifications** — YASB's notifications widget with unified frosted-glass styling and unread indicator.

The repo also includes a **Volume** widget (YASB core, settings only) not placed on the default bar — Control Center handles audio instead.

## Theme and layout

- `themes/unified.qml` — one look for the whole bar, popups, and menus: Apple-style frosted-glass surfaces, white text scale, **Google Sans Flex** (`ROND: 60`), switchable `iconPack` (`"material"` default, `"phosphor"`, `"lucide"`), 12px popup/menu radii, dark/light variants, and live dynamic accent loading from `themes/matugen-colors.json` (fallback `#5EA0FF`).
- `layouts/macbar.qml` — frosted-glass top bar with backdrop blur and a subtle bottom hairline (`padding: 12`, `spacing: 10`).
- `config.yaml` — a single 32px top bar on the primary screen with reserved space, always on top, hide on fullscreen, and backdrop blur enabled.

## Windows helper scripts

Helper PowerShell scripts are launched silently via `wscript` `.vbs` wrappers (or hidden processes) so no console window flashes:

- `themes/matugen.ps1` (+ `matugen.vbs`) — runs `matugen` on static or active Wallpaper Engine preview images and writes `themes/matugen-colors.json` atomically.
- `widgets/Wallpapers/wallpaper-engine.ps1` — discovers Wallpaper Engine installs and active Steam Workshop subscriptions, reads/applies per-wallpaper & global settings, switches/stops live wallpapers cleanly, and resolves preview thumbnails for Matugen.
- `widgets/Wallpapers/we-steam-bridge.cs` — native x64 C# bridge (auto-compiled on first run to `%LOCALAPPDATA%\YASB\data\Wallpapers\we-steam-bridge.exe`) handling fast Steam Workshop queries, author profile browsing & Most Subscribed sorting (`ISteamUGC` + `ISteamFriends`), subscribe/unsubscribe/download progress, Wallpaper Engine CLI control & fast active-window probing, and DPI-aware outside-click dismissal.
- `widgets/Wallpapers/media-bridge.cs` (+ `ensure-bridge.ps1`) — native x64 C# bridge (auto-compiled lazily on first open of the Booru/Pawchive tabs to `%LOCALAPPDATA%\YASB\data\MediaBrowser\media-bridge.exe`) handling Pawchive & Booru APIs, Auto Secure DNS (DoH), account sessions/favorites sync, cached Pawchive creators index, downloads, and progressive loopback video/audio streaming via MFPlay.
- `widgets/ControlPanel/gamma.ps1` (+ `gamma.vbs`) — persistent software gamma ramp dimmer.
- `widgets/ControlPanel/nightlight.ps1` — Windows Night Light toggle and color temperature control (registry backup stored locally in `%LOCALAPPDATA%\YASB\data\ControlPanel\`).
- `widgets/Clock/timer-ring.ps1` (+ `timer-ring.vbs`) — looping alarm sound for the countdown timer (`Alarm02.wav`).

## Structure

```text
assets/
  icon.png               matter theme icon (README)
config.yaml              bar definitions (single top bar, widget slots)
install.ps1              one-command Windows installer (repo, Google Fonts, YASB_CONFIG_HOME)
layouts/
  macbar.qml             frosted-glass top bar layout
themes/
  unified.qml            colors, Matugen palette loader, icon packs, bar/popup/menu styling
  matugen.ps1/.vbs       dynamic Material You palette sync
widgets/
  BatteryIcon/           compact battery capsule with in-body percentage & timeout popup
  Bluetooth/             monochrome Bluetooth bar icon + on-demand WinRT devices popup
  Clock/                 clock, calendar (auto country holidays worldwide), countdown timer (+ alarm scripts)
  ControlPanel/          Control Center (display, dimmer, night light, output/mic/app audio, power)
  Lyrics/                word-synced karaoke lyrics, pinned 3-row overlay, Original/Romanized/Translated popup
  Network/               core Network widget, custom settings
  Notifications/         core Notifications widget, custom settings
  Systray/               core Systray widget, custom settings
  Taskbar/               magnifying taskbar (+ live previews), drag-to-rearrange
  Volume/                core Volume widget, custom settings (not on the bar)
  Wallpapers/            Wallpapers manager (Wallpaper Engine + Workshop, Wallhaven, Gallery, Booru, Pawchive, Favorites)
  Weather/               auto-location weather (feels-like bar display + detailed forecast & AQI popup)
screenshots/
  bar.png                screenshot of the bar
  wallpaper-manager.jpg  Wallpapers manager + pinned 3-row karaoke lyrics overlay
  lyrics.jpg             Lyrics popup with karaoke word sync, Romanized/Translated tabs, and pin toggle
```

## Notes

- Taskbar pinned order is stored by YASB at `%LOCALAPPDATA%\YASB\services\taskbar\pins.json` (not part of this repo).
- Wallpapers local state — Wallhaven API keys, Booru/Pawchive credentials, favorites, custom folders, hidden lists, per-wallpaper Wallpaper Engine overrides, caches, and compiled native C# bridges — lives strictly under `%LOCALAPPDATA%\YASB\data\` (outside git).
- `yasb.log` and `themes/matugen-colors.json*` are gitignored.
