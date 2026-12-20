#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export PKG_CONFIG_PATH="${PKG_CONFIG_PATH:-}:/opt/homebrew/lib/pkgconfig"

swift build -c release --product WipeWipeApp
BIN_DIR="$(swift build -c release --show-bin-path)"

APP=build/WipeWipe.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN_DIR/WipeWipeApp" "$APP/Contents/MacOS/WipeWipe"
cp Resources/Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
echo "Built $APP"
