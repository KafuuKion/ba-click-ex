#!/bin/bash
# Build the ba-click-ex overlay.
#   ./build.sh            -> command-line binary at .build/ba-click-ex
#   ./build.sh --app      -> double-clickable app bundle at build/BA Click EX.app
#   ./build.sh --release  -> signed arm64 + x64 DMGs at build/release/
#
# Release signing uses the local self-signed identity "BA Click EX Signing"
# (or first "Apple Development:" identity when absent; override with
# BA_CLICK_EX_SIGN_IDENTITY) and the version from BA_CLICK_EX_VERSION
# (default 3.1.2). DMGs are NOT notarized — self-signed/dev certificates cannot
# be notarized, so first launch shows the standard "unidentified developer"
# prompt on other machines (right-click -> Open to bypass).
#
# For reproducibility, --release can import the .p12 into a throwaway signing
# keychain instead of relying on the login keychain ACL:
#   BA_CLICK_EX_P12=/path/to/signing.p12 BA_CLICK_EX_P12_PASSWORD=... ./build.sh --release
# If BA_CLICK_EX_P12 is unset, the identity is looked up in the default keychains.
# Set BA_CLICK_EX_HEADLESS_DMG=1 to package DMGs without opening Finder windows.
set -euo pipefail
cd "$(dirname "$0")"

# Keep in sync with AppInfo.fallbackVersion. Feature group +0.1; bugfix / in-version iteration +0.0.1.
VERSION="${BA_CLICK_EX_VERSION:-3.1.2}"
SIGN_IDENTITY="${BA_CLICK_EX_SIGN_IDENTITY:-BA Click EX Signing}"
# macOS 14 is the floor: the primary render driver is a CADisplayLink
# (the macOS 13 Timer fallback stays in the code but is no longer a target).
DEPLOY_TARGET="14.0"
FRAMEWORKS="-framework AppKit -framework Metal -framework MetalKit -framework CoreGraphics -framework QuartzCore -framework IOKit -framework ServiceManagement -framework ApplicationServices -framework Carbon"

copy_runtime_resources() {
  local dest="$1"
  mkdir -p "$dest"
  cp \
    Resources/AppIcon.icns \
    Resources/Assets.car \
    Resources/bar_icon_22.png \
    Resources/bar_icon_44.png \
    Resources/circle.rgba \
    Resources/ring.raw \
    Resources/trail.rgba \
    Resources/triangle.rgba \
    "$dest/"
}

MODE="${1:-}"

# Write a versioned Info.plist into an app bundle root ($1).
write_info_plist() {
  cat > "$1/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>BaClickEX</string>
    <key>CFBundleIdentifier</key>
    <string>local.ba-click-ex</string>
    <key>CFBundleName</key>
    <string>BA Click EX</string>
    <key>CFBundleDisplayName</key>
    <string>BA Click EX</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIconName</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>$DEPLOY_TARGET</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF
}

case "$MODE" in
  "")
    copy_runtime_resources .build/Resources
    swiftc \
      -O \
      -module-cache-path .build/module-cache \
      -o .build/ba-click-ex \
      Sources/BaClickEX/*.swift \
      $FRAMEWORKS
    echo "✅ Built .build/ba-click-ex"
    echo "Run with: ./.build/ba-click-ex"
    ;;

  --app)
    APP="build/BA Click EX.app"
    rm -rf "$APP"
    mkdir -p "$APP/Contents/MacOS"
    copy_runtime_resources "$APP/Contents/Resources"
    swiftc \
      -O \
      -module-cache-path .build/module-cache \
      -o "$APP/Contents/MacOS/BaClickEX" \
      Sources/BaClickEX/*.swift \
      $FRAMEWORKS
    write_info_plist "$APP"
    APP_SIGN_IDENTITY="-"
    IDENTITIES="$(security find-identity -v -p codesigning 2>/dev/null || true)"
    if [ -n "${BA_CLICK_EX_SIGN_IDENTITY:-}" ] && printf '%s\n' "$IDENTITIES" | grep -qF "\"$BA_CLICK_EX_SIGN_IDENTITY\""; then
      APP_SIGN_IDENTITY="$BA_CLICK_EX_SIGN_IDENTITY"
    elif printf '%s\n' "$IDENTITIES" | grep -qF '"BA Click EX Signing"'; then
      APP_SIGN_IDENTITY="BA Click EX Signing"
    else
      APPLE_DEV_ID="$(printf '%s\n' "$IDENTITIES" | sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' | head -n 1)"
      if [ -n "$APPLE_DEV_ID" ]; then
        APP_SIGN_IDENTITY="$APPLE_DEV_ID"
      fi
    fi
    if [ "$APP_SIGN_IDENTITY" != "-" ]; then
      if codesign --force --sign "$APP_SIGN_IDENTITY" "$APP/Contents/MacOS/BaClickEX" >/dev/null 2>&1 &&
         codesign --force --sign "$APP_SIGN_IDENTITY" "$APP" >/dev/null 2>&1; then
        echo "✍️  Signed $APP with: $APP_SIGN_IDENTITY"
      else
        codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true
        echo "⚠️  Certificate signing failed; signed $APP ad-hoc" >&2
      fi
    else
      codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true
      echo "⚠️  No code-signing certificate found; signed $APP ad-hoc"
    fi
    echo "✅ Built $APP"
    echo "Run with: open \"$APP\""
    ;;

  --release)
    RELEASE=build/release
    rm -rf "$RELEASE"
    mkdir -p "$RELEASE"

    # Throwaway signing keychain so codesign never depends on the login
    # keychain ACL (self-signed certs usually sit there without a codesign
    # partition list). Cleaned up after all DMGs are built.
    TMP_KEYCHAIN=""
    SIGN_ARGS=()
    if [ -n "${BA_CLICK_EX_P12:-}" ]; then
      TMP_KEYCHAIN="$RELEASE/signing.keychain-db"
      KC_PW="$(uuidgen)"
      echo "🔐 Creating throwaway signing keychain..."
      security create-keychain -p "$KC_PW" "$TMP_KEYCHAIN"
      security set-keychain-settings -lut 3600 "$TMP_KEYCHAIN"
      security unlock-keychain -p "$KC_PW" "$TMP_KEYCHAIN"
      security import "$BA_CLICK_EX_P12" \
        -k "$TMP_KEYCHAIN" \
        -P "${BA_CLICK_EX_P12_PASSWORD:-}" \
        -T /usr/bin/codesign
      security set-key-partition-list \
        -S apple-tool:,apple:,codesign: \
        -s -k "$KC_PW" "$TMP_KEYCHAIN"
      security find-identity -v -p codesigning "$TMP_KEYCHAIN"
      SIGN_ARGS=(--keychain "$TMP_KEYCHAIN")
    elif [ -z "${BA_CLICK_EX_SIGN_IDENTITY:-}" ]; then
      IDENTITIES="$(security find-identity -v -p codesigning 2>/dev/null || true)"
      if ! printf '%s\n' "$IDENTITIES" | grep -qF '"BA Click EX Signing"'; then
        APPLE_DEV_ID="$(printf '%s\n' "$IDENTITIES" | sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' | head -n 1)"
        if [ -n "$APPLE_DEV_ID" ]; then
          SIGN_IDENTITY="$APPLE_DEV_ID"
        fi
      fi
    fi

    echo "🔑 Signing identity: $SIGN_IDENTITY"
    echo "📦 Version: $VERSION"

    for SPEC in "arm64 arm64" "x64 x86_64"; do
      read -r ARCH TRIPLE <<< "$SPEC"
      APP="$RELEASE/$ARCH/BA Click EX.app"
      mkdir -p "$APP/Contents/MacOS"
      copy_runtime_resources "$APP/Contents/Resources"
      echo "⚙️  Building $ARCH ($TRIPLE-apple-macos$DEPLOY_TARGET)..."
      swiftc \
        -O \
        -target "$TRIPLE-apple-macos$DEPLOY_TARGET" \
        -module-cache-path ".build/module-cache-$ARCH" \
        -o "$APP/Contents/MacOS/BaClickEX" \
        Sources/BaClickEX/*.swift \
        $FRAMEWORKS
      write_info_plist "$APP"
      echo "✍️  Signing $ARCH app..."
      # ${arr[@]+…} keeps bash 3.2 happy: an empty SIGN_ARGS expands to
      # nothing instead of tripping "unbound variable" under set -u.
      codesign ${SIGN_ARGS[@]+"${SIGN_ARGS[@]}"} --force --sign "$SIGN_IDENTITY" "$APP/Contents/MacOS/BaClickEX"
      codesign ${SIGN_ARGS[@]+"${SIGN_ARGS[@]}"} --force --sign "$SIGN_IDENTITY" "$APP"
      codesign --verify --strict --verbose=2 "$APP" >/dev/null
      if [ "${BA_CLICK_EX_HEADLESS_DMG:-0}" = "1" ]; then
        echo "💿 Building $ARCH DMG (headless)..."
        STAGE_DIR="$RELEASE/$ARCH/stage"
        rm -rf "$STAGE_DIR"
        mkdir -p "$STAGE_DIR"
        ditto "$APP" "$STAGE_DIR/BA Click EX.app"
        ln -s /Applications "$STAGE_DIR/Applications"
        hdiutil create -ov -volname "BA Click EX" -srcfolder "$STAGE_DIR" -format UDZO "$RELEASE/BA-Click-EX-$VERSION-$ARCH.dmg" >/dev/null
        rm -rf "$STAGE_DIR"
      else
        # Polished installer DMG: stage a read-write image, lay out its window
        # via Finder (640x360, 128px icons, app + Applications centered side by
        # side), then compress. Requires Finder automation permission; when
        # denied the DMG still builds with the default window layout.
        echo "💿 Building $ARCH DMG (large centered icons)..."
        STAGE_DMG="$RELEASE/dmg-stage-$ARCH.dmg"
        rm -f "$STAGE_DMG"
        hdiutil create -ov -volname "BA Click EX" -size 96m -fs "HFS+J" "$STAGE_DMG" >/dev/null
        MOUNT_DIR=$(hdiutil attach "$STAGE_DMG" -nobrowse | sed -n 's/^.*\(\/Volumes\/.*\)$/\1/p' | head -1)
        cp -R "$APP" "$MOUNT_DIR/"
        ln -s /Applications "$MOUNT_DIR/Applications"
        mkdir -p "$MOUNT_DIR/.background"
        cp Resources/dmg-background.jpg "$MOUNT_DIR/.background/background.jpg"
        # Finder needs a beat to register the freshly attached volume; a stale
        # /Volumes entry also mounts it as "BA Click EX 1", so pass the ACTUAL
        # volume name to the AppleScript.
        sleep 2
        VOLNAME=$(basename "$MOUNT_DIR")

        if osascript <<APPLESCRIPT >/dev/null 2>&1; then
tell application "Finder"
	tell disk "$VOLNAME"
		open
		set current view of container window to icon view
		set toolbar visible of container window to false
		set statusbar visible of container window to false
		set bounds of container window to {240, 160, 880, 520}
		set viewOptions to icon view options of container window
		set arrangement of viewOptions to not arranged
		set icon size of viewOptions to 128
		set background picture of viewOptions to file ".background:background.jpg"
		set position of item "BA Click EX.app" of container window to {170, 145}
		set position of item "Applications" of container window to {470, 145}
		close
		open
		update
	end tell
end tell
APPLESCRIPT
          sleep 3
          sync
        else
          echo "⚠️  Finder automation unavailable — DMG keeps the default window layout" >&2
          sleep 1
        fi

        hdiutil detach "$MOUNT_DIR" >/dev/null
        hdiutil convert "$STAGE_DMG" -format UDZO -o "$RELEASE/BA-Click-EX-$VERSION-$ARCH.dmg" >/dev/null
        rm -f "$STAGE_DMG"
      fi
    done

    if [ -n "$TMP_KEYCHAIN" ]; then
      security delete-keychain "$TMP_KEYCHAIN" >/dev/null 2>&1 || true
    fi

    echo "✅ Built signed DMGs:"
    ls -lh "$RELEASE"/*.dmg
    echo "Drag BA Click EX.app into /Applications to install."
    ;;

  *)
    echo "Unknown mode: $MODE" >&2
    echo "Usage: ./build.sh [--app|--release]" >&2
    exit 1
    ;;
esac
