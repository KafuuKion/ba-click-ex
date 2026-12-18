#!/bin/bash
# Build native Light/Dark adaptive macOS icon assets from an Icon Composer
# .icon package (icons/AppIcon.icon) plus the monochrome menu bar template:
#   - Resources/Assets.car (native macOS Light + Dark adaptive AppIcon)
#   - Resources/AppIcon.icns (legacy/fallback icon bundle)
#   - assets/icon-light.png & assets/icon-dark.png (256x256 README previews)
#   - Resources/bar_icon_22.png & Resources/bar_icon_44.png (from icons/bar_icon.svg)
#
# Usage: ./tools/build-icon.sh [path/to/AppIcon.icon]
set -euo pipefail
cd "$(dirname "$0")/.."

ICON="${1:-icons/AppIcon.icon}"
if [ ! -f "$ICON/icon.json" ]; then
  echo "error: $ICON is not an Icon Composer .icon package" >&2
  exit 1
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/out" "$TMP/AppIcon.icon"
cp -R "$ICON"/. "$TMP/AppIcon.icon/"

# Compile native Light + Dark Assets.car and fallback AppIcon.icns via actool.
xcrun actool "$TMP/AppIcon.icon" \
  --compile "$TMP/out" \
  --output-format human-readable-text \
  --notices --warnings --errors \
  --output-partial-info-plist "$TMP/partial.plist" \
  --app-icon AppIcon \
  --include-all-app-icons \
  --enable-on-demand-resources NO \
  --development-region en \
  --target-device mac \
  --minimum-deployment-target 14.0 \
  --platform macosx >/dev/null

cp "$TMP/out/Assets.car" Resources/Assets.car
cp "$TMP/out/AppIcon.icns" Resources/AppIcon.icns
echo "✅ Resources/Assets.car & Resources/AppIcon.icns from $ICON"

# Export crisp squircle Light/Dark renditions for README if ictool is available.
ICT=""
for candidate in \
  "/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool" \
  "/Applications/Icon Composer.app/Contents/Executables/ictool"; do
  if [ -x "$candidate" ]; then
    ICT="$candidate"
    break
  fi
done

if [ -n "$ICT" ]; then
  "$ICT" "$TMP/AppIcon.icon" --export-image --output-file assets/icon-light.png --platform macOS --rendition Default --width 128 --height 128 --scale 2 >/dev/null
  "$ICT" "$TMP/AppIcon.icon" --export-image --output-file assets/icon-dark.png --platform macOS --rendition Dark --width 128 --height 128 --scale 2 >/dev/null
  echo "✅ assets/icon-light.png & assets/icon-dark.png"
else
  echo "⚠️  ictool not found; skipped assets/icon-{light,dark}.png export" >&2
fi

# Rasterize menu bar template PNGs (22x22 1x, 44x44 2x) from icons/bar_icon.svg.
if [ -f "icons/bar_icon.svg" ]; then
  swift - icons/bar_icon.svg Resources/bar_icon_22.png Resources/bar_icon_44.png <<'SWIFT'
import AppKit
import Foundation

let args = CommandLine.arguments
let svgURL = URL(fileURLWithPath: args[1])
guard let image = NSImage(contentsOf: svgURL) else {
    fputs("error: failed to load \(svgURL.path)\n", stderr)
    exit(1)
}

func render(size: Int, to path: String) {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let rect = NSRect(x: 0, y: 0, width: size, height: size)
    NSColor.clear.setFill()
    rect.fill()
    image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
    NSColor.black.setFill()
    rect.fill(using: .sourceIn)
    NSGraphicsContext.restoreGraphicsState()
    let data = rep.representation(using: .png, properties: [:])!
    try! data.write(to: URL(fileURLWithPath: path))
}

render(size: 22, to: args[2])
render(size: 44, to: args[3])
SWIFT
  echo "✅ Resources/bar_icon_22.png & Resources/bar_icon_44.png"
fi
