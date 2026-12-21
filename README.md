# FrogBuddy

A native macOS 2.5D/3D floating desk-pet frog built with **Swift**, **AppKit**, **SceneKit (Metal)**, and **SwiftUI**. FrogBuddy perches on **Antigravity's** text box, message bubbles, and live UI text lines — walking toward your cursor, roaming autonomously, playing cute animations, and opening a real **3D silver-white spatial door** to teleport between words and bubbles across the interface.

## Features

- **2.5D Articulated 3D Frog + 2D Classic Fallback**:
  - Seamless sculpted clay frog with implanted hind legs (zero mesh clipping), compact articulated front paws, depth-free thin white silhouette outline, and a view-space locked top-right catchlight shader that stays crisp at every 360° angle.
  - 4 matching pastel-clay 3D wardrobe accessories (**Pastel Ribbon**, **Twin Sprout**, **Lily-Pad Hat**, **Pastel Mini Crown**).
- **Real 3D Silver-White Spatial Door (`Traveling Frog`)**:
  - Pure SceneKit PBR brushed silver-white doorway with sculpted crown cornice, hinged 3D paneled door leaf, chrome doorknobs on both sides, gentle starlight interior, and isolated door lighting (`categoryBitMask`) that never glares onto the frog.
  - True 3D depth-mask occlusion so FrogBuddy physically turns, hops across the threshold **into** the open 3D door, and emerges **out of** the exit door onto a random text bubble or word line in Antigravity.
- **Live Antigravity UI Tracking & Click-Through**:
  - Dynamically tracks Antigravity's text box width/height, user message bubbles, and visible text lines via macOS Accessibility (`AXUIElement`) with O(1) fast refresh.
  - 60 Hz visible-body-only `ignoresMouseEvents` passthrough + polite cursor stand-off so FrogBuddy never blocks clicks inside Antigravity.
- **Physics & Autonomous Life**:
  - Fast gravity drop with height-adaptive mochi bounces (low drop → 1 bounce, high drop → 2 bounces), autonomous roaming & mini-hop patrols, and 6 interactive tricks (*Wave Hello*, *Happy 360° Spin*, *Tippy-Taps*, *Cozy Wiggle*, *Curious Head-Tilt*, *Cozy Nap*).
- **Native Apple macOS Settings UI (`FrogBuddy Studio`)**:
  - Two-column `NavigationSplitView` with live draggable 360° 3D turntable preview, adaptive Light/Dark Mode materials, and menu bar controls.

## Requirements

- macOS 13.0+ (Apple Silicon or Intel)
- Xcode Command Line Tools (`swiftc`, `codesign`, `hdiutil`)

## Quick Start

### 1. Build `FrogBuddy.app`
```bash
chmod +x Scripts/build.sh Scripts/package_dmg.sh
./Scripts/build.sh
open build/FrogBuddy.app
```

### 2. Package a macOS `.dmg` Installer
```bash
./Scripts/package_dmg.sh
# Outputs dist/FrogBuddy.dmg
```

### 3. Run Automated Tests
```bash
swift Tests/run_tests.swift
```

## Preserving Accessibility Permission Across Rebuilds

macOS tracks **ad-hoc signed** (`codesign --sign -`) apps by per-build binary hash (`cdhash`), which resets Accessibility permission on every recompile. To keep your Accessibility permission automatically across future rebuilds:

1. Create a local self-signed **Code Signing** certificate (e.g., `"FrogBuddy Local Dev"`) in Keychain Access or a local build keychain (never commit `.key` / `.p12` / `.keychain-db` files — they are git-ignored).
2. Build with your persistent signing identity and bundle ID:
   ```bash
   BUNDLE_ID=com.yourname.frogbuddy SIGN_IDENTITY="FrogBuddy Local Dev" ./Scripts/build.sh
   ```
3. Install `FrogBuddy.app` to `/Applications` and enable it once in **System Settings → Privacy & Security → Accessibility** (or **System & App Protection Override** on newer macOS).

## Project Structure

```text
FrogBuddy/
├── Sources/FrogBuddy/
│   ├── main.swift        # App lifecycle, AX scanner, 60 FPS physics, 3D frog rig, & portal state machine
│   ├── PortalFX.swift    # Pure 3D PBR silver-white door rig, depth-mask occlusion, & remote portal window
│   └── StudioUI.swift    # Native macOS SwiftUI Settings window & 360° interactive 3D preview
├── Resources/
│   ├── Info.plist        # App bundle metadata & Accessibility usage description
│   ├── AppIcon.icns      # Custom Orbital Horizon app icon
│   ├── frog.png          # 2D Classic fallback sprite
│   └── frog_parts/       # Articulated 3D OBJ/MTL meshes & pastel clay textures
├── Scripts/
│   ├── build.sh          # Strict (-warnings-as-errors) compiler & codesign script
│   └── package_dmg.sh    # Compressed UDZO macOS DMG packager
├── Tests/
│   └── run_tests.swift   # Automated invariant, shader falloff, physics, & resource tests
├── .gitignore
├── LICENSE
└── README.md
```

## License

MIT — see [LICENSE](LICENSE).
