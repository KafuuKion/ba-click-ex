#!/bin/bash
# Build and run the unit tests (BAEval / ParticleSystem / FXSettings).
# Compiles all sources except main.swift (which launches the app) plus the
# test harness, then runs the resulting binary.
set -euo pipefail
cd "$(dirname "$0")"

mkdir -p .build

SRCS=$(ls Sources/BaClickMac/*.swift | grep -v '/main\.swift$')

swiftc \
  -module-cache-path .build/module-cache \
  -o .build/baclick-tests \
  $SRCS Tests/main.swift \
  -framework AppKit \
  -framework Metal \
  -framework MetalKit \
  -framework MetalPerformanceShaders \
  -framework CoreGraphics \
  -framework QuartzCore \
  -framework IOKit \
  -framework ServiceManagement \
  -framework ApplicationServices \
  -framework Carbon

# Isolate from the user's real settings/lock files: FXSettings.appSupportDirectory()
# and FXSettings.legacyHomeSettingsURL() honor $HOME so neither
# ~/Library/Application Support/BA Click/settings.json nor legacy
# ~/.ba-click-mac-settings.json is touched. Running with a throwaway HOME
# makes the test hermetic.
TEST_HOME="$(mktemp -d)"
trap 'rm -rf "$TEST_HOME"' EXIT

HOME="$TEST_HOME" .build/baclick-tests
