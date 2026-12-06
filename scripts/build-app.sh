#!/bin/zsh
# Builds build/Realtime HUD.app from the Swift package (no Xcode needed).
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
APP="build/Realtime HUD.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/RealtimeHUD "$APP/Contents/MacOS/RealtimeHUD"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# Ad-hoc signature: macOS asks for microphone / screen-audio permission again after each rebuild.
codesign --force --sign - "$APP"
echo "Built: $APP"
