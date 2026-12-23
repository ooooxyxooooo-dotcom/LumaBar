# LumaBar

[English](README.md) · [简体中文](README.zh-CN.md)

A lightweight, native macOS menu bar display manager built with **SwiftUI + AppKit**, zero third-party dependencies, and no Xcode project required.

LumaBar brings Apple Silicon **DDC/CI hardware control**, **HiDPI resolution switching**, **256-entry RGB tone-curve LUT color tuning**, **ColorSync ICC profile management**, **blackout rescue**, and **display presets** into a fast, unobtrusive menu bar popover.

## Features

- **Hardware DDC/CI Control (Apple Silicon `IOAVService`)**
  - Brightness (`0x10`), Contrast (`0x12`), Volume (`0x62`), Mute (`0x8D`), Sharpness (`0x87`)
  - Color Preset (`0x14`: sRGB / 5000K / 6500K / 7500K / 9300K / User) & RGB Gain (`0x16` / `0x18` / `0x1A`)
  - Multi-monitor EDID matching, async non-blocking probing, 50 ms write coalescing, and write-protection guard against stale readbacks
- **256-Entry Tone-Curve LUT Color Tuning**
  - Live RGB curve preview
  - Quick presets: Standard, Reading, Warm Eye-Care, Night, Cinema, Cool
  - Sliders for Color Temperature (2700K–9500K), Highlights, Shadows, Gamma, Whites, Blacks, S-Curve Contrast, Tint (Green ↔ Magenta), and per-channel RGB gain
  - Preserves ColorSync ICC `vcgt` calibration automatically when all displays are neutral
- **ColorSync ICC Profiles**
  - Lists all installed display (`mntr`) profiles per monitor with one-click switching and factory-default restoration
- **Resolution, HiDPI & Layout**
  - Deduplicated logical resolution slider with commit-on-release preview (prevents flicker mid-drag)
  - HiDPI-only filter, refresh rate pills, rotation (`0°` / `90°` / `180°` / `270°`), main display, and mirroring
  - 10-second revert confirmation guard preserving the original mode across rapid changes
- **Safety & Productivity**
  - **Display Blackout** with guaranteed global & local `Esc` key rescue
  - **Soft Disconnect / Reconnect** (automatically disabled when only 1 active display is online)
  - **Presets** saved to `~/Library/Application Support/LumaBar/presets.json`
  - **Optional Media Key Interception** (`F1`/`F2` brightness and monitor volume keys with frosted OSD pill)
  - **Sleep/Wake Recovery** automatically refreshes DDC handles and reapplies LUTs/overlays

## Requirements

- macOS 15.0+ (Apple Silicon recommended for `IOAVService` DDC/CI)
- Swift Command Line Tools (`xcode-select --install`); **Xcode.app is not required**

## Build & Run

```bash
# Run zero-dependency core self-tests
swift run DisplayCoreSelfTest

# Build, generate AppIcon.icns, package, and ad-hoc sign dist/LumaBar.app
bash scripts/build_app.sh

# Launch
open dist/LumaBar.app
```

To install into Applications:

```bash
cp -R dist/LumaBar.app /Applications/LumaBar.app
```

## Permissions & Notes

- **Non-sandboxed** by design because DDC/CI I2C (`IOAVService`) and private display APIs (`DisplayServices`, `SkyLight`) are blocked inside App Sandbox.
- **Accessibility permission** is only needed if you enable global hardware brightness/volume key interception in Settings.
- **Launch at Login** requires placing the app in `/Applications`.
- Virtual / dummy displays are intentionally out of scope.

## License

[MIT](LICENSE)
