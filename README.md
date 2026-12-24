# DeskBar

Lightweight native macOS menu bar utility combining **external monitor DDC/CI control** and **Yeelight Screen Light Bar (Front + Back)** in a single minimal popover.

> Personal fork of [ajeygore/LG-Controls](https://github.com/ajeygore/LG-Controls), with Yeelight LAN protocol inspiration from [Keprun/YeelightBar](https://github.com/Keprun/YeelightBar).

---

## Features

### External Monitor (DDC/CI)
- **Brightness** & **Volume / Mute** with smooth Control Center–style sliders (`CleanSlider`, zero tick marks).
- **Dynamic media key interception (`CGEventTap`)**:
  - Automatically **disables** key interception when no external monitor is connected, keeping native macOS Brightness / Volume / `F1–F12` behavior untouched.
  - When an external monitor is connected, respects the **`Fn`** modifier (`!event.flags.contains(.maskSecondaryFn)`), so `Fn + F1–F12` stay standard function keys.
  - Prompts for Accessibility permission automatically if missing while a monitor is attached.
- Brightness keys follow the display under the cursor; Volume/Mute follow the active audio output.

### Yeelight Screen Light Bar (LAN Control)
- **Automatic discovery** (SSDP multicast + `/24` TCP `55443` subnet scan) with saved IP caching and manual IP edit by clicking the status label.
- **Front Light**: On/Off toggle, Brightness slider (`1–100%`), Color Temperature slider (`2700K–6500K`) with warm→cool gradient track.
- **Back Light**: On/Off toggle, Brightness slider (`1–100%`), Hue rainbow slider.
- **Back Light Modes** (via right-click menu on the menu bar icon → **Back Light Mode**):
  - `Static Color`
  - `Screen Sync` (Ambilight via `ScreenCaptureKit`)
  - `Music Sync` (system audio reactivity via `ScreenCaptureKit`)
  - Built-in firmware Color Flow presets: `Rainbow Flow`, `Sunset Glow`, `Ocean Calm`, `Cyber Neon`, `Warm Breath`

### Clean Unified UI
- Consistent `SectionHeader` for both **Display** and **Light Bar**, each with its own status dot and refresh button.
- Minimal footer-free popover (`Quit` and `Open Floating Window` live in the right-click context menu).

---

## Build & Install

Requires macOS 13+ (Apple Silicon recommended) and Xcode Command Line Tools.

```bash
git clone https://github.com/23nikitasorokin/LG-Controls.git
cd LG-Controls
./Scripts/build.sh
cp -R "build/LG Control.app" "/Applications/LG Control.app"
open "/Applications/LG Control.app"
```

---

## Permissions (macOS)

- **Accessibility** (*Privacy & Security → Accessibility*): required only for hardware brightness/volume keys when an external monitor is connected.
- **Local Network** (*Privacy & Security → Local Network*): required to discover and control the Yeelight lamp on your LAN.
- **Screen Recording** (*Privacy & Security → Screen Recording*): required only for `Screen Sync` and `Music Sync`.

---

## Credits

- Base DDC/CI monitor control: [ajeygore/LG-Controls](https://github.com/ajeygore/LG-Controls)
- Yeelight LAN protocol & sync reference: [Keprun/YeelightBar](https://github.com/Keprun/YeelightBar)
