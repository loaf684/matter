# matter

A personal [YASB](https://github.com/amnweb/yasb) 3 configuration — an Apple-style frosted-glass top bar for Windows, with custom QML widgets for the taskbar, clock/calendar/timer, control panel, lyrics and more.

![matter bar](screenshots/bar.png)

## Requirements

- Windows 10/11
- YASB 3.0.0 Dev (developed against `1e1a221c`). The config uses YASB 3's QML widget/settings APIs and services — it is not compatible with YASB 1.x widget configuration.
- Fonts: [Google Sans Flex](https://fonts.google.com/specimen/Google+Sans+Flex) for bar/popup text and [Lucide](https://lucide.dev) for icon glyphs in the custom widgets. Segoe Fluent Icons ships with Windows.

## Install

1. Clone this repository (or copy its contents).
2. Point `YASB_CONFIG_HOME` at this folder, or copy `config.yaml`, `layouts/`, `themes/` and `widgets/` into your YASB config home.
3. Adjust personal paths: the Wallpapers widget's `folders` setting points at `C:\MyFiles\Images\Wallpaper\A` and `B` — change them to your own wallpaper folders (or leave empty to use your Pictures folder).
4. Restart YASB.

## What's on the bar

### Left

- **Clock** — time and date. Click for a calendar popup that highlights Indonesian national holidays and joint leave (*cuti bersama*; 2026–2027 built in, more years fetched on demand). Right-click for a countdown timer popup with presets, a custom time field, and a looping alarm sound when it finishes.
- **Wallpapers** — wallpaper gallery picker with fan-out thumbnails and sweep/zoom/hyperspeed transitions.
- **Lyrics** — the current lyric line of what's playing, synced from LRCLIB (plain lyrics from lyrics.ovh as fallback). Click for the full lyrics; only shows while music is playing.

### Center

- **Taskbar** — pinned and open apps with macOS-style magnification on hover, window previews, grouping with a window-count badge, and status indicators. Drag icons sideways to rearrange them; the pinned order persists. Left-click activates, right-click opens the app menu (including *End task*).

### Right

- **Systray** — YASB's system tray widget with custom settings.
- **Bluetooth** — Bluetooth popup with your paired devices.
- **Network** — YASB's Network widget with custom state icons.
- **ControlPanel** — custom quick-settings popup: display brightness, a gamma dimmer that persists, night light toggle, volume slider with a **sound output device dropdown**, power mode buttons, and a battery status line.
- **BatteryIcon** — horizontal battery with the charge percentage inside the body, a charging bolt, and a low-battery warning color.
- **Notifications** — YASB's notifications widget with custom settings.

The repo also contains a **Volume** widget (YASB core, settings only) that isn't placed on the default bar — the ControlPanel handles volume instead.

## Theme and layout

- `themes/unified.qml` — one look for the whole bar: deep blue-charcoal surfaces, a white text scale, a single blue accent (`#5EA0FF`), and 12px corners on popups and menus, with dark/light variants.
- `layouts/macbar.qml` — frosted-glass top bar: a near-transparent tint over the backdrop blur with a hairline along the bar's inner edge (`padding: 12`, `spacing: 10`). Per-side padding (`leftPadding`, `rightPadding`, `topPadding`, `bottomPadding`) is available on `BarBase` if you want extra inset.
- `config.yaml` — a single 32px top bar on the primary screen with space reserved, always on top, hidden on fullscreen, and backdrop blur enabled.

## Windows helper scripts

Some widgets shell out to small PowerShell scripts, always launched hidden through a `wscript` `.vbs` launcher so no console window flashes:

- `widgets/ControlPanel/gamma.ps1` — gamma dimmer behind the ControlPanel slider.
- `widgets/ControlPanel/nightlight.ps1` — night light toggle; `nightlight-backup.reg` restores the original night light registry values.
- `widgets/Clock/timer-ring.ps1` — looping alarm sound for the countdown timer (plays Windows' `Alarm02.wav` until dismissed).

## Structure

```
config.yaml            bar definitions (single top bar, slots per widget row)
layouts/
  macbar.qml           frosted-glass top bar layout
themes/
  unified.qml          colors, bar, popup and menu styling
widgets/
  BatteryIcon/         battery pill with in-body percentage
  Bluetooth/           Bluetooth popup
  Clock/               clock, calendar, holidays, countdown timer (+ alarm scripts)
  ControlPanel/        brightness, dimmer, night light, volume/device, power mode
  Lyrics/              synced lyrics line + full-lyrics popup
  Network/             core Network widget, custom settings
  Notifications/       core Notifications widget, custom settings
  Systray/             core Systray widget, custom settings
  Taskbar/             magnifying taskbar (+ previews), drag-to-rearrange
  Volume/              core Volume widget, custom settings (not on the bar)
  Wallpapers/          wallpaper gallery picker
screenshots/
  bar.png              screenshot of the bar
```

## Notes

- Taskbar pinned order is stored by YASB itself at `%LOCALAPPDATA%\YASB\services\taskbar\pins.json` — that file is not part of this repo.
- `yasb.log` is gitignored.
