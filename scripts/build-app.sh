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
# A stable identity keeps privacy permissions across rebuilds; ad-hoc signing loses them every time.
IDENTITY="Realtime HUD Local"
if security find-certificate -c "$IDENTITY" >/dev/null 2>&1; then
    codesign --force --sign "$IDENTITY" "$APP"
else
    echo "No '$IDENTITY' identity (run scripts/create-signing-cert.sh); signing ad-hoc"
    codesign --force --sign - "$APP"
fi
echo "Built: $APP"

# --install copies the app to /Applications so it opens from Spotlight and can launch at login.
if [[ "${1:-}" == "--install" ]]; then
    pkill -f "Realtime HUD.app/Contents/MacOS/RealtimeHUD" || true
    rm -rf "/Applications/Realtime HUD.app"
    cp -R "$APP" "/Applications/Realtime HUD.app"
    echo "Installed: /Applications/Realtime HUD.app"
    if [[ -f .env ]]; then
        mkdir -p ~/.config/realtime-hud
        install -m 600 .env ~/.config/realtime-hud/.env
        echo "Copied .env to ~/.config/realtime-hud/.env"
    fi
fi
