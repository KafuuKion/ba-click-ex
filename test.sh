#!/bin/bash
# Build and run the unit tests (BAEval / ParticleSystem / FXSettings).
# Compiles all sources except main.swift (which launches the app) plus the
# test harness, then runs the resulting binary.
set -euo pipefail
cd "$(dirname "$0")"

mkdir -p .build

SRCS=$(ls Sources/BaClickEX/*.swift | grep -v '/main\.swift$')

swiftc \
  -module-cache-path .build/module-cache \
  -o .build/ba-click-ex-tests \
  $SRCS Tests/main.swift \
  -framework AppKit \
  -framework Metal \
  -framework MetalKit \
  -framework CoreGraphics \
  -framework QuartzCore \
  -framework IOKit \
  -framework ServiceManagement \
  -framework ApplicationServices \
  -framework Carbon

# Isolate from the user's real settings/lock files: FXSettings.appSupportDirectory()
# honors $HOME so ~/Library/Application Support/BA Click EX/settings.json is
# never touched. Running with a throwaway HOME makes the test hermetic.
TEST_HOME="$(mktemp -d)"
trap 'rm -rf "$TEST_HOME"' EXIT

HOME="$TEST_HOME" .build/ba-click-ex-tests
