#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
configuration="${1:-release}"
swift build -c "$configuration"
products="$(swift build -c "$configuration" --show-bin-path)"
app="${LIFEOS_BUILD_OUTPUT:-$PWD/build/Products.noindex}/LifeOS.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$products/LifeOS" "$app/Contents/MacOS/LifeOS.next"
mv -f "$app/Contents/MacOS/LifeOS.next" "$app/Contents/MacOS/LifeOS"
cp Server/lifeos.py "$app/Contents/Resources/lifeos-list-server.py"
cp Resources/Info.plist "$app/Contents/Info.plist"
if [[ -n "${LIFEOS_MICROSOFT_CLIENT_ID:-}" ]]; then
    plutil -insert LifeOSMicrosoftClientID -string "$LIFEOS_MICROSOFT_CLIENT_ID" "$app/Contents/Info.plist"
fi
if [[ ! -f "$app/Contents/Resources/LifeOS.icns" || Scripts/icon.swift -nt "$app/Contents/Resources/LifeOS.icns" ]]; then
    swift Scripts/icon.swift "$PWD/build/LifeOS.iconset"
    iconutil -c icns "$PWD/build/LifeOS.iconset" -o "$app/Contents/Resources/LifeOS.icns"
fi
if [[ -d "$app/Contents/PlugIns/LifeOSToday.appex" ]]; then
    rm -rf "$app/Contents/PlugIns/LifeOSToday.appex"
fi
codesign --force --sign "${LIFEOS_SIGN_IDENTITY:--}" --identifier app.lifeos.planner "$app"
codesign --verify --strict "$app"
echo "$app"
