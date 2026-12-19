#!/bin/bash
# Собирает KeySwitch.app в папке build/ (без Xcode).
#   ./scripts/build-app.sh            — только собрать
#   ./scripts/build-app.sh --install  — собрать, положить в /Applications и запустить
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

# Подпись без сертификата (ad-hoc). macOS привязывает разрешения к подписи,
# поэтому после пересборки разрешения, возможно, придётся выдать заново.
codesign --force --sign - --identifier com.alexelcodes.keyswitch "$APP"
echo "Собрано: $(pwd)/$APP"

if [[ "${1:-}" == "--install" ]]; then
    DEST="/Applications/KeySwitch.app"
    pkill -f "$DEST/Contents/MacOS/KeySwitch" 2>/dev/null && sleep 1 || true
    rm -rf "$DEST"
    cp -R "$APP" "$DEST"
    open "$DEST"
    echo "Установлено и запущено: $DEST"
fi
