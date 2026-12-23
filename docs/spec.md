# LumaBar Specification

## Overview
LumaBar is a native macOS menu bar application built with SwiftUI and AppKit (zero third-party dependencies, packaged via SwiftPM and an `.app` assembly script without requiring Xcode.app).

**Target Environment**: macOS 15.0+ (Apple Silicon).  
**Bundle Identifier**: `com.lumabar.app` (`LSUIElement = true`, non-sandboxed, ad-hoc signed for local builds).

## Scope
**Included**
- Resolution, HiDPI, and refresh rate switching with deduplication, drag-commit preview, and a 10-second revert confirmation guard.
- Rotation (`0°`, `90°`, `180°`, `270°`), main display switching, and mirroring.
- Brightness, contrast, color/tone tuning, and monitor audio volume/mute control:
  - Built-in displays: `DisplayServices` native brightness.
  - External displays: Apple Silicon `IOAVService` DDC/CI (VCP `0x10`, `0x12`, `0x14`, `0x16`, `0x18`, `0x1A`, `0x62`, `0x87`, `0x8D`) with EDID matching for multi-display setups.
  - Software color & tone tuning: 256-entry monotonic RGB LUT via `CGSetDisplayTransferByTable` supporting highlights, shadows, whites, blacks, S-curve contrast, tint (green/magenta), color temperature (2700K–9500K), gamma (0.60–1.60), quick color modes, and per-channel RGB gain with a live curve preview.
  - ColorSync ICC profile listing, switching, and factory-default restoration per display.
  - Software dimming fallback: Gamma transfer adjustment plus click-through dimming overlay window.
- Soft disconnect and reconnect via `SLSConfigureDisplayEnabled` with a single-display safety guard (only allowed when >= 2 active displays are online).
- Display blackout overlay with guaranteed `Esc` key rescue.
- Presets saved to `~/Library/Application Support/LumaBar/presets.json`.
- Optional global media key interception (`CGEventTap` for `NX_SYSDEFINED`) with an on-screen display (OSD) pill when Accessibility permission is granted.

**Explicitly Excluded**
- Virtual / dummy displays.

## Architecture
- `Sources/DisplayCore/`: Engine library (private API dynamic loader, models, DDC protocol codec & async I2C controller, display mode logic, overlay/blackout/OSD controller, preset persistence, media key interceptor, `DisplayManager`).
- `Sources/DisplayApp/`: Menu bar host (`NSStatusItem` + `NSPopover`) and SwiftUI popover UI.
- `Tests/DisplayCoreSelfTest/`: Zero-dependency executable assertion suite for DDC packet framing, checksum/reply verification, EDID parsing, mode deduplication/sorting, dimming reverse-mapping, LUT monotonicity, safety guards, and preset persistence.
- `scripts/generate_icon.swift` & `scripts/build_app.sh`: Icon generation (`iconutil`) and `.app` bundle packaging/signing.

## Safety Guards
1. **Resolution & rotation revert timer**: 10-second countdown; preserves original target during repeated switches and automatically reverts if not explicitly confirmed.
2. **Soft disconnect guard**: Disabled whenever active online display count < 2.
3. **Blackout rescue**: Global and local `Esc` key monitor immediately clears all blackout overlays.
4. **Clean termination & wake recovery**: Restores ColorSync gamma tables and removes callbacks/observers on exit; refreshes DDC handles and LUTs after system wake.
5. **ICC calibration preservation**: Calls `CGDisplayRestoreColorSyncSettings()` when all online displays are neutral rather than overwriting ICC `vcgt` tables with a linear LUT.
