<p align="center">
  <img src="assets/icon.png" alt="matter icon" width="120" height="120" />
</p>

<h1 align="center">matter</h1>

<p align="center">
  A frosted-glass desktop top bar for Windows built on <a href="https://github.com/amnweb/yasb">YASB 3</a>, featuring dynamic Material You theming, switchable icon packs, live Weather, macOS Dock taskbar magnification, Control Center, word-synced karaoke Lyrics, and an integrated Wallpapers &amp; Media browser.
</p>

![matter bar](screenshots/bar.png)

![Wallpapers manager and pinned karaoke lyrics](screenshots/wallpaper-manager.jpg)

<p align="center">
  <img src="screenshots/lyrics.jpg" alt="Lyrics popup with karaoke word sync, Romanized and Translated tabs, and pin toggle" width="420" />
</p>

## Install

### Quick Install (PowerShell, no admin required)

```powershell
irm https://raw.githubusercontent.com/loaf684/matter/main/install.ps1 | iex
```

This script downloads `matter` to `%USERPROFILE%\.config\matter`, installs the required fonts (**Google Sans Flex** and **Material Symbols Rounded** Outline & Filled) for your user account, sets `YASB_CONFIG_HOME`, installs optional Python preview/cutout dependencies, compiles the native Wallpapers bridges, configures non-interfering Wallpaper Engine settings when detected, and restarts YASB.

<details>
<summary>Manual installation</summary>

1. Install **YASB 3.0.0 Dev** from [amnweb/yasb releases](https://github.com/amnweb/yasb/releases).
2. Clone this repository and run `.\install.ps1`, or set `YASB_CONFIG_HOME` to the cloned folder and install [Google Sans Flex](https://fonts.google.com/specimen/Google+Sans+Flex) and [Material Symbols Rounded](https://fonts.google.com/icons) (Outline & Filled).
3. *(Optional)* Install [Matugen](https://github.com/InioX/matugen) (`cargo install matugen` or `scoop install matugen`) for automatic wallpaper-derived accent colors.
4. Restart YASB.

</details>

## Requirements

- **Windows 10 / 11**
- **[YASB 3.0.0 Dev](https://github.com/amnweb/yasb/releases)** (not compatible with YASB 1.x / 2.x)
- **Fonts** *(installed automatically by `install.ps1`)*:
  - [Google Sans Flex](https://fonts.google.com/specimen/Google+Sans+Flex)
  - [Material Symbols Rounded](https://fonts.google.com/icons) (Outline & Filled), or switch `iconPack` in `themes/unified.qml` to [Phosphor](https://phosphoricons.com) or [Lucide](https://lucide.dev)
- **Optional**:
  - [Matugen](https://github.com/InioX/matugen) on `PATH` for dynamic Material You accents (falls back to `#5EA0FF` when absent)
  - [Wallpaper Engine](https://store.steampowered.com/app/431960/Wallpaper_Engine/) + Steam for live Scene/Video/Web wallpapers and Workshop browsing
  - Personal API keys / accounts (Wallhaven, Danbooru, Pawchive) configured inside **Wallpapers → Settings** and stored locally outside git

## Features

### Left Bar

- **Clock** — Time and date (`HH:mm  ddd, d MMM`). Left-click opens a calendar with automatic region-based public holiday highlights; right-click opens a countdown timer with presets, scroll-wheel duration adjustment, and alarm sound.
- **Weather** — Live condition icon, feels-like temperature, and current sky condition. Supports Windows Location Services (GPS/Wi-Fi) with IP fallback, city search, coordinate/Google Maps pinning, and °C/°F toggle. Click for a detailed Open-Meteo forecast & Air Quality popup (24-hour strip, wind/humidity/UV/AQI/pressure/visibility grid, daylight progress, and 7-day forecast).
- **Wallpapers & Media** *(hidden from bar; opens via right-edge hover, `Ctrl+Alt+W`, or `Ctrl+Alt+M`)* — Frosted-glass Desktop Wallpaper Picker & full Wallpapers/Media manager with animated Wallpaper Engine previews, true-size preview (`Space` fullscreen), multi-select batch actions, GPU subject-aware & category-scoped Random transitions, and automatic Matugen re-theming:
  - **Wallpaper Engine**: Browse Installed & Steam Workshop wallpapers with animated in-card previews, filter by rating/type/tags, view author profiles, subscribe/unsubscribe with live download progress, adjust playback/audio/per-wallpaper properties, and one-click **Optimize for Matter** compatibility tuning.
  - **Wallhaven**: Full search, sorting, resolution/aspect/color filters, uploader profiles, favorites, and saving to your local gallery.
  - **Gallery & Favorites**: Manage local wallpaper folders, favorites, and hidden items across all sources.
  - **Danbooru & Pawchive**: Browse artwork, pools, creators, and tags with optional account sync, built-in Secure DNS (DoH), native video/audio playback, downloads, and direct set-as-wallpaper support.

### Center Bar

- **Taskbar** — Magnifying macOS Dock-style app icons with live window previews, desktop peek, app grouping badges, drag-to-reorder pinning, and dynamic accent indicators.

### Right Bar

- **Lyrics** — Live synced lyrics for the active media session (hidden when idle), powered by **LyricsPlus** (word/syllable sync) with **LRCLIB** and **lyrics.ovh** fallback. Includes:
  - Centered 60 FPS word-sweep karaoke animation in both the popup and a **pinned 3-row floating overlay** below the bar.
  - **Original / Romanized / Translated** tabs with fast batched translation and Kanji/Hanzi/Hangul-aware romanization.
  - Album art, transport controls, seekable progress bar, mouse-wheel scrolling with auto-resync, and per-track sync offset (`« earlier / later »`).
- **Systray** — System tray chevron with crisp `16×16` app icons.
- **Bluetooth** — Monochrome status icon with an on-demand WinRT device manager popup (battery levels and quick connect/disconnect).
- **Network** — Unified network status and popup.
- **Control Center** — Display brightness, software gamma dimmer, Windows Night Light toggle & warmth slider, one-click Sleep Screen, master volume with output device picker, per-app volume mixer, microphone input picker, power mode selector, and battery summary.
- **Battery** — Compact horizontal battery capsule with in-body percentage, charging indicator, and screen/sleep timeout presets.
- **Notifications** — Unified notifications center with unread indicator.

## Controls & Shortcuts

| Action | Trigger |
| --- | --- |
| Open Desktop Wallpaper Picker | Hover right screen edge *(when desktop is visible)* or press `Ctrl+Alt+W` |
| Open Wallpapers & Media Manager | Press `Ctrl+Alt+M` |
| Open Matter Settings | Press `Ctrl+Alt+S` |
| Sleep Screen (turn off display) | Click **Sleep Screen** in Control Center or press `Ctrl+Alt+D` *(customizable in Matter Settings)* |
| Calendar / Countdown Timer | Left-click / Right-click **Clock** |
| Weather popup / Bar mode / Refresh | Left-click / Middle-click / Right-click **Weather** |
| Lyrics popup / Pin 3-row overlay | Left-click / Middle-click **Lyrics** |
| Reorder pinned apps / Launch new instance | Drag / Middle-click **Taskbar** icon |

## Customization

- **Icon packs**: Edit `iconPack` in `themes/unified.qml` (`"material"`, `"phosphor"`, or `"lucide"`).
- **Layout & bar slots**: Edit `config.yaml` and `layouts/macbar.qml`.
- **Matter Settings & accounts**: Press `Ctrl+Alt+S` (or open **Wallpapers → Settings (`⚙`)**) to configure bar appearance, widget toggles, Sleep Screen hotkey, Desktop View Style, transition styles (Smart Auto, category-scoped Random, or specific styles), local folders, Wallpaper Engine compatibility, and optional API keys or logins.

## Wallpaper Engine Setup

For the smoothest live previews, instant transitions, and clean static ↔ live wallpaper handoff, `install.ps1` automatically configures Wallpaper Engine's compatibility settings when detected (pass `-SkipWallpaperEngineConfig` to opt out). You can also apply or re-check them anytime inside **Wallpapers → Settings → Wallpaper Engine → Optimize for Matter** without affecting your FPS, graphics quality, audio, or other app rules.

If you prefer to configure Wallpaper Engine manually, use these settings:

| Wallpaper Engine Setting | Recommended Value | Why |
| --- | --- | --- |
| **General → Appearance → Wallpaper browser transition** | **None** *(or **None (reduce flicker)**, `0 ms`)* | Prevents WE's built-in fade overlay from stalling or double-fading behind Matter's transitions |
| **General → Windows → Override wallpaper image** | **Off** | Prevents WE from overwriting Windows' static wallpaper and breaking static ↔ live handoff |
| **General → Windows → Adjust Windows color** | **Disabled** | Stops WE from overwriting Windows accent colors and clashing with Matugen theming |
| **General → Windows → Remove Windows Slideshow fade** | **Off** | Prevents WE from interfering with Windows static wallpaper transitions |
| **Performance → Playback → Other application focused** | **Keep running** | Keeps live wallpapers running while interacting with Matter or other windows |
| **Performance → Playback → Other application maximized / fullscreen** | **Pause** *(avoid **Stop**)* | Saves GPU without destroying the wallpaper window or causing reload flashes |
| **Performance → Playback → Application rules** | **`yasb.exe` → Keep running** *(Is fullscreen, Is maximized, Is focused)* | Prevents Matter's fullscreen Desktop Picker, Wallpapers Manager, and Transition Overlay from pausing or stopping Wallpaper Engine |

## Project Structure

```text
assets/             Theme icon
config.yaml         Bar layout, screen, and widget slot definitions
install.ps1         One-command Windows installer
layouts/
  macbar.qml        Frosted-glass top bar layout
themes/
  unified.qml       Unified theme, icon packs, and Matugen color loader
  matugen.ps1/.vbs  Dynamic Material You palette generator
widgets/
  BatteryIcon/      Battery capsule & power timeout popup
  Bluetooth/        On-demand WinRT Bluetooth devices popup
  Clock/            Clock, holiday calendar & countdown timer
  ControlPanel/     Control Center (display, sleep screen, night light, audio mixer, power)
  Lyrics/           Word-synced karaoke lyrics & pinned overlay
  Network/          Network widget settings
  Notifications/    Notifications widget settings
  Systray/          System tray settings
  Taskbar/          Magnifying taskbar & live window previews
  Volume/           Volume widget settings (optional)
  Wallpapers/       Wallpaper Engine, Wallhaven, Gallery, Danbooru & Pawchive
  Weather/          Auto-location weather & forecast popup
screenshots/        README preview screenshots
```

## Notes

- All personal settings, credentials, favorites, caches, and compiled native helpers are stored locally under `%LOCALAPPDATA%\YASB\data\` (never tracked by git).
- `yasb.log` and `themes/matugen-colors.json*` are gitignored.
