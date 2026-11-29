#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
artifacts="${1:-$PWD/build/checks/$(date +%Y%m%d-%H%M%S)}"
mkdir -p "$artifacts"
artifacts="$(cd "$artifacts" && pwd)"
swift test
bundle_dir="$(mktemp -d "${TMPDIR:-/tmp}/LifeOS-check.XXXXXXXX")"
cleanup() {
    if [[ -d "$bundle_dir/LifeOS.app" ]]; then
        /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$bundle_dir/LifeOS.app" >/dev/null 2>&1 || true
    fi
    rm -rf "$bundle_dir"
}
trap cleanup EXIT
LIFEOS_BUILD_OUTPUT="$bundle_dir" Scripts/build-app.sh debug
binary="$bundle_dir/LifeOS.app/Contents/MacOS/LifeOS"
open -n -W --stdout "$bundle_dir/window.log" --stderr "$bundle_dir/window-errors.log" "$bundle_dir/LifeOS.app" --args --demo --window-check "$artifacts/screenshots"
cat "$bundle_dir/window-errors.log" >&2
cat "$bundle_dir/window.log"
grep -Fqx 'Native window checks passed.' "$bundle_dir/window.log"
python3 Scripts/check-mcp.py "$binary"
swiftc -typecheck -swift-version 5 -parse-as-library -application-extension -target "$(uname -m)-apple-macos26.0" Widget/TodayWidget.swift
echo "Passed. Screenshots: $artifacts/screenshots"
