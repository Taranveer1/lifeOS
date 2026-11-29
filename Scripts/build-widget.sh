#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="${LIFEOS_BUILD_OUTPUT:-$PWD/build/Products.noindex}/LifeOS.app"
widget="$app/Contents/PlugIns/LifeOSToday.appex"
mkdir -p "$widget/Contents/MacOS"
architecture="$(uname -m)"
swiftc -O -swift-version 5 -parse-as-library -application-extension -target "$architecture-apple-macos26.0" Widget/TodayWidget.swift -o "$widget/Contents/MacOS/LifeOSToday"
cp Widget/Info.plist "$widget/Contents/Info.plist"
plutil -insert LifeOSWidgetGroup -string "$LIFEOS_APP_GROUP" "$widget/Contents/Info.plist"
plutil -insert LifeOSWidgetGroup -string "$LIFEOS_APP_GROUP" "$app/Contents/Info.plist"
for target in app widget; do
    file="$PWD/build/$target.entitlements"
    plutil -create xml1 "$file"
    plutil -insert com\\.apple\\.security\\.application-groups -json '[]' "$file"
    plutil -insert com\\.apple\\.security\\.application-groups.0 -string "$LIFEOS_APP_GROUP" "$file"
done
plutil -insert com\\.apple\\.security\\.app-sandbox -bool YES build/widget.entitlements
codesign --force --sign "$LIFEOS_SIGN_IDENTITY" --entitlements build/widget.entitlements "$widget"
