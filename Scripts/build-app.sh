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
cp Resources/Info.plist "$app/Contents/Info.plist"
if [[ ! -f "$app/Contents/Resources/LifeOS.icns" || Scripts/icon.swift -nt "$app/Contents/Resources/LifeOS.icns" ]]; then
    swift Scripts/icon.swift "$PWD/build/LifeOS.iconset"
    iconutil -c icns "$PWD/build/LifeOS.iconset" -o "$app/Contents/Resources/LifeOS.icns"
fi
sign_options=(--force)
if [[ -n "${LIFEOS_APP_GROUP:-}" && -n "${LIFEOS_SIGN_IDENTITY:-}" ]]; then
    Scripts/build-widget.sh
    sign_options+=(--entitlements build/app.entitlements)
elif [[ -d "$app/Contents/PlugIns/LifeOSToday.appex" ]]; then
    echo "Rebuilding a widget-enabled app requires LIFEOS_APP_GROUP and LIFEOS_SIGN_IDENTITY." >&2
    exit 1
fi
codesign "${sign_options[@]}" --sign "${LIFEOS_SIGN_IDENTITY:--}" --identifier app.lifeos.planner "$app"
codesign --verify --strict "$app"
echo "$app"
