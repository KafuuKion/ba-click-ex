# BA Click for macOS

A native macOS (**Swift + Metal**) **Blue Archive** click effect and cursor trail overlay, built with original game textures and an adaptive Metal compute bloom pipeline.

> Forked from [HarryHello/ba-click-mac](https://github.com/HarryHello/ba-click-mac) (originally inspired by [ba-click-fx](https://github.com/CialloKing/ba-click-fx)). Current version: **v2.3.0** · [Compare with upstream](https://github.com/HarryHello/ba-click-mac/compare/main...KafuuKion:ba-click-mac:main)

---

## Key Differences from Upstream & Main Features

### 1. v2.x High-Efficiency Architecture / 架构级低功耗与高性能重构
- **Compute Bloom & Minimal Geometry**: Consolidates bloom prefilter, downsample, and upsample into a single Metal Compute Command Encoder with `rg11b10Float` HDR targets, analytic polar ring quads (6 vertices per ring instead of 4,608), 32-byte compacted `TexturedVertex`, and tight bounding-quad bloom compositing.
- **On-Demand Motion Wake**: Unloads global mouse-move monitors while the vsync `CADisplayLink` is active and stops rendering cleanly when idle (`~0%` idle CPU, `~5%` active trail CPU on Apple Silicon).
- **PID-Diffing Capture Detection**: Uses incremental `proc_listallpids` caching instead of repeated full process enumeration, eliminating capture-monitor CPU overhead.

### 2. Visual & HiDPI Rendering Enhancements / 视觉与分辨率适配优化
- **Alias-Free Diagonal Outer Glow**: Uses 2× logical-resolution HDR scene supersampling, the 13-tap Jimenez downsample filter, and 9-tap tent upsampling/compositing to eliminate stair-stepped glow aliasing along shallow diagonal cursor paths (`1°–30°`, `60°–89°`).
- **Refresh-Rate-Locked Continuous Slow Trail**: Appends live cursor samples at the configured refresh rate (`30/60/120/240 Hz`) regardless of how slowly the pointer moves, keeping trails unbroken and continuously attached to the cursor.
- **Centripetal Catmull-Rom Trail Smoothing**: Optional **Smooth Trail Curves** (`尾迹平滑`) switch interpolates curved cursor paths and circular strokes without loops, cusps, or extra memory allocation.
- **True Logical-Point Display Scaling**: Scales effects in logical display points (`1.0×`) instead of fixed physical pixel height normalization, so rendered size adapts naturally across different HiDPI display modes (e.g., `1920×1080 HiDPI` vs `3840×2160 HiDPI`).
- **Decoupled Highlight & Outer Glow Controls**: Independent **Click Highlight Intensity**, **Trail Highlight Intensity**, **Click Glow Intensity**, **Trail Glow Intensity**, **Glow Spread Radius**, and **Overall Glow Strength**.

### 3. Advanced Color System & Presets / 颜色系统与预设管理
- **Color Presets (`颜色预设`)**: Save complete color snapshots (all per-part colors, button overrides, and global HSV offset), rename them (numeric defaults), update in place, or switch presets **without altering any size, timing, or behavior settings**.
- **Global HSV Color Offset (`全局颜色偏移`)**: Shift Hue (`-180°…180°`), Saturation (`-1…+1`), and Brightness (`-1…+1`) across all effects non-destructively without editing individual part colors.
- **Per-Part Independent Colors**: Configure Trail, Glow, Click Disk, Click Ring, and Particles independently using Original, Solid, Gradient, Weighted Random palettes, or Random Hue (with saturation, brightness, and sample stride).
- **Right/Middle-Click Overrides & Continuous Hold Effects**: Independent right/middle-click color modes including HSV Offset with per-button toggles to apply offsets smoothly to particles and trails while held; optional continuous particles while holding (`0–5×` rate) and hold-only modes for trail or particles.
- **System Color Picker + Unified Hex Input**: Native `NSColorWell` paired with `#RRGGBB` text input and full clipboard/undo shortcuts (`⌘A/C/X/V/Z/⇧⌘Z`) across all panel fields.

### 4. macOS Integration & Customization / 系统集成与定制能力
- **Custom SVG Particle Themes**: Import SVGs with per-asset enable toggles, spawn weights, size multipliers, and rotation angles.
- **Screenshot & Capture Friendly**: Excluded from captures (`sharingType = .none`), positioned at window level `103` to avoid Snipaste window detection, and automatically steps out of the window stack when macOS screenshot UI opens.
- **Reorganized Native Glass Panel**: Grouped by feature (`General`, `Color Presets`, `Global Color Offset`, `Click Effect`, `Click Disk`, `Click Ring`, `Trail`, `Glow`, `Particles`, `Particle Theme`, `Updates`); reopening the app surfaces settings directly without spawning duplicate overlays.
- **Utility Controls**: Per-app disable list (with `.app` drag-and-drop), AC-power-only battery saver, optional click statistics counter, Launch at Login, `zh` / `en` / `ja` localization, and GitHub Releases self-updater pointed at this repository.

---

## Install & Build / 安装与构建

### Prebuilt Releases
Download `arm64` (Apple Silicon) or `x64` (Intel) DMGs from [GitHub Releases](https://github.com/KafuuKion/ba-click-mac/releases/latest), drag **BA Click** into `/Applications`, and allow the self-signed app on first launch (**Right-click → Open**, or **System Settings → Privacy & Security → Open Anyway**).

- Requires **macOS 14+** with Metal support.

### Build from Source & Test
```bash
./build.sh --app    # Build build/BaClickMac.app
./build.sh          # Build CLI binary at .build/ba-click-mac
./test.sh           # Run unit & shader compilation tests
```

User settings are persisted automatically via the settings panel to `~/Library/Application Support/BA Click/settings.json` (existing `~/.ba-click-mac-settings.json` is migrated automatically; a local `settings.json` override beside the binary or working directory takes precedence if present).
