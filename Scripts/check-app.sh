#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
artifacts="${1:-$PWD/build/checks/$(date +%Y%m%d-%H%M%S)}"
mkdir -p "$artifacts"
artifacts="$(cd "$artifacts" && pwd)"
failed=0
swift test || failed=1
bundle_dir="$(mktemp -d "${TMPDIR:-/tmp}/LifeOS-check.XXXXXXXX")"
cleanup() {
    if [[ -d "$bundle_dir/LifeOS.app" ]]; then
        /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$bundle_dir/LifeOS.app" >/dev/null 2>&1 || true
    fi
    rm -rf "$bundle_dir"
}
trap cleanup EXIT
LIFEOS_BUILD_OUTPUT="$bundle_dir" Scripts/build-app.sh debug
# Keep Launch Services and the status popover independent of the installed app.
check_id="app.lifeos.planner.windowcheck.$(uuidgen)"
plutil -replace CFBundleIdentifier -string "$check_id" "$bundle_dir/LifeOS.app/Contents/Info.plist"
codesign --force --sign - --identifier "$check_id" "$bundle_dir/LifeOS.app"
binary="$bundle_dir/LifeOS.app/Contents/MacOS/LifeOS"
open -n -W --stdout "$bundle_dir/window.log" --stderr "$bundle_dir/window-errors.log" "$bundle_dir/LifeOS.app" --args --demo --window-check "$artifacts/screenshots" || failed=1
cat "$bundle_dir/window-errors.log" >&2
cat "$bundle_dir/window.log"
grep -Fqx 'Native window checks passed.' "$bundle_dir/window.log" || failed=1
python3 Scripts/check-mcp.py "$binary" || failed=1
if (( failed )); then exit 1; fi
echo "Passed. Screenshots: $artifacts/screenshots"
