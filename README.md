<p align="center">
  <img src="assets/icon.png" alt="matter icon" width="120" height="120" />
</p>

<h1 align="center">matter</h1>

<p align="center">
  An Apple-style frosted-glass top bar for Windows built on <a href="https://github.com/amnweb/yasb">YASB 3</a> — with dynamic Material You accents via Matugen, switchable icon packs, macOS Dock taskbar magnification, Control Center, live lyrics, and a full Wallpapers manager with Wallpaper Engine (Installed + Steam Workshop) and Wallhaven integration.
</p>

![matter bar](screenshots/bar.png)

![Wallpapers manager](screenshots/wallpaper-manager.png)

<p align="center"><img src="screenshots/lyrics.png" alt="Lyrics popup with sync offset controls" width="420"></p>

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

1. Clone this repository (or copy its contents).
2. Point `YASB_CONFIG_HOME` at this folder, or copy `config.yaml`, `layouts/`, `themes/`, and `widgets/` into your YASB config home.
3. Open the Wallpapers manager by hovering the right edge of your screen for 1 second or pressing `Ctrl+Alt+W`, then configure local folders, hover delay, transitions, or an optional Wallhaven API key in **Settings** (`⚙`).
4. *(Optional)* Make sure `matugen` is available on your `PATH` to enable dynamic wallpaper-based accent colors.
5. Restart YASB.

## What's on the bar

### Left

- **Clock** — bold time and date (`HH:mm  ddd, d MMM`). Left-click opens a calendar popup highlighting Indonesian national holidays (*libur nasional*) and joint leave (*cuti bersama*; 2026–2027 built in, newer years fetched on demand). Right-click opens a countdown timer popup with presets, a custom duration field, mouse-wheel duration adjustment (scroll ±1 min, `Shift` ±5 min), and a looping alarm sound.
- **Wallpapers** *(hidden from bar; opens via 1s right-edge screen hover or `Ctrl+Alt+W`)* — centered frosted-glass wallpaper manager featuring an uncropped true-size hero preview (`Space` fullscreen lightbox), a 5-column virtualized grid with persistent per-tab scroll memory and smooth infinite scroll, **multi-select & batch actions** (`Select`, hover checkboxes, `Ctrl+Click`, `Shift+Click`, `Ctrl+A` for bulk Favorite, Save, Subscribe/Unsubscribe, Hide/Restore), and `sweep`/`zoom`/`hyperspeed` static transitions:
  - **Wallpaper Engine** (*Installed* & *Steam Workshop*): browse, search, filter, subscribe/unsubscribe on Steam Workshop with live download progress; click the **`👤 <author> · <N>`** pill (or right-click / paste a Steam profile URL) to **browse all published wallpapers by any author**; control playback/audio (mute/pause persisted and re-applied on boot — Wallpaper Engine autostarts first — and on every switch, so pause/mute are universal); a static choice is remembered across boots (Wallpaper Engine autostart synced off, any WE autostart cover stopped gracefully at boot and the static image re-asserted directly — no blank transition, and WE is never force-killed on boot/static paths); tweak per-wallpaper live settings (persisted local overrides, re-applied on boot/switch and cached so reopening the preview doesn't reload them) and global Wallpaper Engine settings; in-flight downloads appear under **Installed** with live progress before they finish installing; applying closes the preview popup (also after download-finish auto-apply; toggleable in Settings → **Close preview after applying wallpaper**); context menus dismiss on any outside click; auto-hide unsubscribed Workshop items; and retheme **Matugen** from live wallpapers.
  - **Wallhaven**: complete sorting/filtering (`Relevance`, `Toplist` + range, `Hot`, `Latest`, `Random`, `Views`, `Favs`, categories, purity, `At least`/`Exact` resolution, wide/ultrawide/portrait/square ratios, 29-color swatch picker, AI Art filter), highlighted **Artist / Model / Character** tags with direct `id:<tagId>` click-to-search, permanent **Save** to Gallery, and an auto-cleaned temporary cache (keeps only the active applied file so disk usage never bloats).
  - **Gallery**, **Favorites**, and **Settings** (`⚙`): local folder library (`+ Add Folder`, `Default`/`A–Z`/`Newest` sorting), unified Favorites deduplicated canonically across Wallhaven, Gallery, and Wallpaper Engine, and non-destructive Hide/Restore in the universal **Hidden** tab, opened from the 👁 + count pill left of the Settings gear (next to Select) with **All / Wallpaper Engine / Wallhaven / Gallery** source filters — hidden favorites keep their star in Hidden, and hidden items are excluded from Favorites and other browse lists even when favorited. Plus Matugen/transition/hover settings.
- **Lyrics** — shows the live synced lyric line of the current track on the bar (sourced from LRCLIB, with lyrics.ovh fallback), hidden when nothing is playing. Click for a frosted-glass popup with a Now Playing card (rounded album art + Previous / Play-Pause / Next controls), **Original / Romanized / Translated** switcher (auto-translates on track switch), wall-clock synced auto-scrolling with a floating **Sync** pill, **« earlier / later »** sync-offset controls above the seek bar (tap/hold ±0.10s steps, click the value to reset, persisted across reloads), and a seekable progress bar.

### Center

- **Taskbar** — pinned and open apps (`21px` icons) with macOS Dock-style hover magnification, live window previews with desktop peek, app grouping with window-count badges, and dynamic-accent active indicators. Drag icons horizontally to reorder (persisted by YASB). Left-click activates, middle-click launches a new instance, and right-click opens the app context menu (including *End task*).

### Right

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
- `widgets/Wallpapers/we-steam-bridge.cs` — native x64 C# bridge (auto-compiled on first run to `%LOCALAPPDATA%\YASB\data\Wallpapers\we-steam-bridge.exe`) handling fast Steam Workshop queries, author profile browsing & persona resolution (`ISteamUGC` + `ISteamFriends`), subscribe/unsubscribe/download progress, Wallpaper Engine CLI control, and DPI-aware outside-click dismissal.
- `widgets/ControlPanel/gamma.ps1` (+ `gamma.vbs`) — persistent software gamma ramp dimmer.
- `widgets/ControlPanel/nightlight.ps1` (+ `nightlight-backup.reg`) — Windows Night Light toggle and color temperature control.
- `widgets/Clock/timer-ring.ps1` (+ `timer-ring.vbs`) — looping alarm sound for the countdown timer (`Alarm02.wav`).

## Structure

```text
assets/
  icon.png               matter theme icon (README)
config.yaml              bar definitions (single top bar, widget slots)
layouts/
  macbar.qml             frosted-glass top bar layout
themes/
  unified.qml            colors, Matugen palette loader, icon packs, bar/popup/menu styling
  matugen.ps1/.vbs       dynamic Material You palette sync
widgets/
  BatteryIcon/           compact battery capsule with in-body percentage & timeout popup
  Bluetooth/             monochrome Bluetooth bar icon + on-demand WinRT devices popup
  Clock/                 clock, calendar, Indonesian holidays, countdown timer (+ alarm scripts)
  ControlPanel/          Control Center (display, dimmer, night light, output/mic/app audio, power)
  Lyrics/                live synced lyric line + Original/Romanized/Translated popup
  Network/               core Network widget, custom settings
  Notifications/         core Notifications widget, custom settings
  Systray/               core Systray widget, custom settings
  Taskbar/               magnifying taskbar (+ live previews), drag-to-rearrange
  Volume/                core Volume widget, custom settings (not on the bar)
  Wallpapers/            Wallpapers manager (Wallpaper Engine + Workshop, Wallhaven, Gallery, Favorites)
screenshots/
  bar.png                screenshot of the bar
  wallpaper-manager.png  Wallpapers manager (Workshop browse + hero preview)
  lyrics.png             Lyrics popup with sync offset controls
```

## Notes

- Taskbar pinned order is stored by YASB at `%LOCALAPPDATA%\YASB\services\taskbar\pins.json` (not part of this repo).
- Wallpapers local state — Wallhaven API key (`wallhaven.json`), deduplicated favorites, custom folders, hidden list, per-wallpaper Wallpaper Engine overrides, auto-pruned Wallhaven cache, and the compiled `we-steam-bridge.exe` — lives strictly under `%LOCALAPPDATA%\YASB\data\Wallpapers\` (outside git).
- `yasb.log` and `themes/matugen-colors.json*` are gitignored.
