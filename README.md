<p align="center">
  <img src="assets/icon.png" alt="matter icon" width="120" height="120" />
</p>

<h1 align="center">matter</h1>

<p align="center">
  An Apple-style frosted-glass top bar for Windows built on <a href="https://github.com/amnweb/yasb">YASB 3</a> — with dynamic Material You accents via Matugen, switchable icon packs, macOS Dock taskbar magnification, Control Center, live lyrics, and a Wallpaper Engine–ready wallpaper picker.
</p>

![matter bar](screenshots/bar.png)

## Requirements

- Windows 10/11
- **YASB 3.0.0 Dev** — uses YASB 3's QML widget/settings APIs and services (not compatible with YASB 1.x).
- **Fonts**:
  - [Google Sans Flex](https://fonts.google.com/specimen/Google+Sans+Flex) (variable font, rendered with `ROND: 60`) for bar and popup text.
  - [Material Symbols Rounded](https://fonts.google.com/icons) (Outline & Filled) for the default icon pack. `themes/unified.qml` also supports switching `iconPack` to [Phosphor](https://phosphoricons.com) (`"phosphor"`) or [Lucide](https://lucide.dev) (`"lucide"`).
  - Segoe Fluent Icons (ships with Windows).
- **Optional**:
  - [Matugen](https://github.com/InioX/matugen) (`matugen` on `PATH`) for automatic Material You accent colors extracted from your wallpaper (falls back cleanly to `#5EA0FF` when absent).
  - [Wallpaper Engine](https://store.steampowered.com/app/431960/Wallpaper_Engine/) for live Scene/Video/Web wallpaper detection, switching, and Matugen syncing in the Wallpapers picker.

## Install

1. Clone this repository (or copy its contents).
2. Point `YASB_CONFIG_HOME` at this folder, or copy `config.yaml`, `layouts/`, `themes/`, and `widgets/` into your YASB config home.
3. Add or change wallpaper folders directly inside the Wallpapers picker (`+ Add` or the **Folders & Sources** drawer), or edit the default `folders` list in `widgets/Wallpapers/Wallpapers.qml`.
4. *(Optional)* Make sure `matugen` is available on your `PATH` to enable dynamic wallpaper-based accent colors.
5. Restart YASB.

## What's on the bar

### Left

- **Clock** — bold time and date (`HH:mm  ddd, d MMM`). Left-click opens a calendar popup highlighting Indonesian national holidays (*libur nasional*) and joint leave (*cuti bersama*; 2026–2027 built in, newer years fetched on demand). Right-click opens a countdown timer popup with presets, a custom duration field, and a looping alarm sound.
- **Wallpapers** — frosted-glass wallpaper gallery (`Ctrl+Alt+W`) with custom folder management (`+ Add` native folder picker and **Folders & Sources** drawer), search, favorites, sorting, compact/comfortable grid density, an inspector preview pane, and `sweep`/`zoom`/`hyperspeed` static transitions. Integrates with **Wallpaper Engine** to detect subscribed Workshop (`431960`), `myprojects`, and optional built-in wallpapers, hide unsubscribed Workshop items automatically, play animated GIF previews, cleanly switch between live and static wallpapers, and trigger **Matugen** retheming from both static and live wallpapers.
- **Lyrics** — shows the live synced lyric line of the current track on the bar (sourced from LRCLIB, with lyrics.ovh fallback), hidden when nothing is playing. Click for a frosted-glass popup with a Now Playing card (rounded album art + Previous / Play-Pause / Next controls), **Original / Romanized / Translated** switcher, smooth auto-scrolling & mouse-wheel scrollable lyrics with a floating **Sync** pill, and a seekable progress bar.

### Center

- **Taskbar** — pinned and open apps with macOS Dock-style hover magnification, live window previews with desktop peek, app grouping with window-count badges, and dynamic-accent active indicators. Drag icons horizontally to reorder (persisted by YASB). Left-click activates, middle-click launches a new instance, and right-click opens the app context menu (including *End task*).

### Right

- **Systray** — YASB's system tray with a full-size bar chevron and crisp `16×16` app tray icons.
- **Bluetooth** — uniform monochrome bar icon (matching neighboring bar icons across off, on, and connected states) with a live-polled paired/nearby devices popup, battery percentages, and quick connect/disconnect controls.
- **Network** — YASB's Network widget with unified theme icons and frosted-glass popup.
- **ControlPanel** (*Control Center*) — quick-settings popup featuring display brightness, a persistent driver-level gamma dimmer, Windows Night Light toggle & warmth strength slider, master output volume with an **output device picker** and **per-app volume mixer**, microphone volume with an **input device picker**, Windows power mode selector, and battery status.
- **BatteryIcon** — compact horizontal battery capsule with the charge percentage inside the body, a charging bolt, low-battery warning color, and a details popup with screen/sleep timeout presets.
- **Notifications** — YASB's notifications widget with unified frosted-glass styling and unread indicator.

The repo also includes a **Volume** widget (YASB core, settings only) not placed on the default bar — Control Center handles audio instead.

## Theme and layout

- `themes/unified.qml` — one look for the whole bar, popups, and menus: Apple-style frosted-glass surfaces, white text scale, **Google Sans Flex** (`ROND: 60`), switchable `iconPack` (`"material"` default, `"phosphor"`, `"lucide"`), 12px popup/menu radii, dark/light variants, and live dynamic accent loading from `themes/matugen-colors.json` (fallback `#5EA0FF`).
- `layouts/macbar.qml` — frosted-glass top bar with backdrop blur and a subtle bottom hairline (`padding: 12`, `spacing: 10`).
- `config.yaml` — a single 32px top bar on the primary screen with reserved space, always on top, hide on fullscreen, and backdrop blur enabled.

## Windows helper scripts

Helper PowerShell scripts are launched silently via `wscript` `.vbs` wrappers (or hidden processes) so no console window flashes:

- `themes/matugen.ps1` (+ `matugen.vbs`) — runs `matugen` on static or active Wallpaper Engine preview images and writes `themes/matugen-colors.json` atomically.
- `widgets/Wallpapers/wallpaper-engine.ps1` — discovers Wallpaper Engine installs and active Steam Workshop subscriptions, switches/stops live wallpapers cleanly, and resolves preview thumbnails for Matugen.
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
  Bluetooth/             Bluetooth popup with live device status
  Clock/                 clock, calendar, Indonesian holidays, countdown timer (+ alarm scripts)
  ControlPanel/          Control Center (display, dimmer, night light, output/mic/app audio, power)
  Lyrics/                live synced lyric line + Original/Romanized/Translated popup
  Network/               core Network widget, custom settings
  Notifications/         core Notifications widget, custom settings
  Systray/               core Systray widget, custom settings
  Taskbar/               magnifying taskbar (+ live previews), drag-to-rearrange
  Volume/                core Volume widget, custom settings (not on the bar)
  Wallpapers/            wallpaper gallery picker + Wallpaper Engine helper script
screenshots/
  bar.png                screenshot of the bar
```

## Notes

- Taskbar pinned order is stored by YASB at `%LOCALAPPDATA%\YASB\services\taskbar\pins.json` (not part of this repo).
- Wallpaper favorites, custom folders, and Control Center dimmer state persist in YASB's widget data directory.
- `yasb.log` and `themes/matugen-colors.json*` are gitignored.
