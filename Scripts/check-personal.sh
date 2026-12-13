#!/bin/bash
# Use dedicated simulators. Both schemes use the same app identifier.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# != 2 || "$1" == "$2" || -z "$1" || -z "$2" ]]; then
    echo 'Usage: Scripts/check-personal.sh FULL_SIMULATOR_UDID PERSONAL_SIMULATOR_UDID' >&2
    exit 2
fi
run_dir="$PWD/build/checks/$(date +%Y%m%d-%H%M%S)-$$"
mkdir -p "$run_dir"
failed=0
Scripts/check-app.sh "$run_dir/mac" || failed=1
run_phone_tests() {
    local scheme="$1" device="$2" label="$3"
    xcodebuild test -project iOS/LifeOS.xcodeproj -scheme "$scheme" \
        -destination "platform=iOS Simulator,id=$device" -parallel-testing-enabled NO \
        -derivedDataPath "$PWD/build/checks/derived-$label" \
        -resultBundlePath "$run_dir/$label.xcresult" || failed=1
}
run_phone_tests "LifeOS Personal" "$2" personal
run_phone_tests "LifeOS" "$1" full
echo "Verification artifacts in $run_dir"
exit "$failed"
