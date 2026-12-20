#!/bin/bash
# Builds KeySwitch.app in the build/ folder (no Xcode needed).
#   ./scripts/build-app.sh            — build only
#   ./scripts/build-app.sh --install  — build, copy to /Applications and launch
#   ./scripts/build-app.sh --zip      — build and pack build/KeySwitch.zip for GitHub Releases
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
BIN="$(swift build -c release --show-bin-path)/KeySwitch"

APP="build/KeySwitch.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/KeySwitch"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Ad-hoc signature (no certificate). macOS ties permissions to the signature,
# so after a rebuild you may need to grant permissions again.
codesign --force --sign - --identifier com.alexelcodes.keyswitch "$APP"
echo "Built: $(pwd)/$APP"

if [[ "${1:-}" == "--install" ]]; then
    DEST="/Applications/KeySwitch.app"
    pkill -f "$DEST/Contents/MacOS/KeySwitch" 2>/dev/null && sleep 1 || true
    rm -rf "$DEST"
    cp -R "$APP" "$DEST"
    open "$DEST"
    echo "Installed and launched: $DEST"
fi

if [[ "${1:-}" == "--zip" ]]; then
    ZIP="build/KeySwitch.zip"
    rm -f "$ZIP"
    ditto -c -k --keepParent "$APP" "$ZIP"
    echo "Packed: $(pwd)/$ZIP"
fi
