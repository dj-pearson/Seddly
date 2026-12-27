#!/usr/bin/env bash
# Takes the App Store screenshots with StoreScreenshotTests and files them as
# store-listing/screenshots/<device>/<nn>-<screen>.png, checking each is the size the
# App Store takes for that device. Needs a Mac with Xcode, XcodeGen and these simulators:
#
#   xcrun simctl create "SD iPhone 6.9" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max
#   xcrun simctl create "SD iPad 13" com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB
#
# Usage: scripts/export-screenshots.sh [iphone|ipad ...]   (both by default)
#   DERIVED_DATA   where xcodebuild builds (default: build/DerivedData)
#   SKIP_BUILD=1   reuse what's already built there
#
# The build is signed ad hoc, so the App Group and the Keychain work without a team.
# One simulator runs at a time, and each is shut down afterwards.
set -euo pipefail

cd "$(dirname "$0")/.."
DERIVED_DATA=${DERIVED_DATA:-build/DerivedData}
WORK=$(mktemp -d "${TMPDIR:-/tmp}/sd-screenshots.XXXXXX")
failed=0
# Kept when something failed, for its logs and results.
trap 'if [ $? = 0 ]; then rm -rf "$WORK"; else echo "Logs and results are in $WORK" >&2; fi' EXIT

# device key -> simulator name, folder, portrait size
simulator() { case $1 in iphone) echo "SD iPhone 6.9" ;; ipad) echo "SD iPad 13" ;; *) return 1 ;; esac; }
folder() { case $1 in iphone) echo "iphone-6.9" ;; ipad) echo "ipad-13" ;; esac; }
size() { case $1 in iphone) echo "1320x2868" ;; ipad) echo "2064x2752" ;; esac; }

DEVICES=("$@")
[ ${#DEVICES[@]} -gt 0 ] || DEVICES=(iphone ipad)
for device in "${DEVICES[@]}"; do
    simulator "$device" >/dev/null || { echo "Unknown device '$device': use iphone or ipad" >&2; exit 2; }
    xcrun simctl list devices available | grep -qF "$(simulator "$device") (" \
        || { echo "No simulator named '$(simulator "$device")'; see the top of $0" >&2; exit 2; }
done

SIGNING=(CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER=)
if [ "${SKIP_BUILD:-}" != 1 ]; then
    echo "Building..."
    xcodegen generate --quiet
    xcodebuild build-for-testing -project Seddly.xcodeproj -scheme Seddly -configuration Debug \
        -destination "generic/platform=iOS Simulator" -derivedDataPath "$DERIVED_DATA" "${SIGNING[@]}" -quiet
fi

for device in "${DEVICES[@]}"; do
    name=$(simulator "$device")
    out="store-listing/screenshots/$(folder "$device")"
    result="$WORK/$device.xcresult"
    echo "Taking the $name screenshots..."

    xcrun simctl boot "$name" 2>/dev/null || true
    xcrun simctl bootstatus "$name" -b >/dev/null
    xcrun simctl ui "$name" appearance light
    xcrun simctl status_bar "$name" override --time 9:41 --dataNetwork wifi --wifiMode active --wifiBars 3 \
        --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100
    # xcodebuild hands TEST_RUNNER_ variables to the tests without the prefix.
    status=0
    TEST_RUNNER_SEDDLY_SCREENSHOTS=1 xcodebuild test-without-building -project Seddly.xcodeproj -scheme Seddly \
        -destination "platform=iOS Simulator,name=$name" -derivedDataPath "$DERIVED_DATA" "${SIGNING[@]}" \
        -only-testing:SeddlyUITests/StoreScreenshotTests -resultBundlePath "$result" \
        > "$WORK/$device.log" 2>&1 || status=$?
    xcrun simctl status_bar "$name" clear || true
    xcrun simctl shutdown "$name" || true
    if [ "$status" != 0 ]; then
        grep -E "error:|Test Case .* failed" "$WORK/$device.log" >&2 || tail -20 "$WORK/$device.log" >&2
        echo "The $name screenshots failed; nothing in $out was changed" >&2
        failed=1
        continue
    fi

    xcrun xcresulttool export attachments --path "$result" --output-path "$WORK/$device"
    rm -rf "$out"
    mkdir -p "$out"
    # The manifest maps each exported file to the name the test gave it. xcresulttool
    # can insert a UUID into that name where it has a '.', so match the "nn-screen" part.
    python3 -I - "$WORK/$device" "$out" <<'EOF'
import json, re, shutil, sys
source, target = sys.argv[1:]
found = 0
for test in json.load(open(f"{source}/manifest.json")):
    for attachment in test.get("attachments", []):
        name = attachment.get("suggestedHumanReadableName", "")
        match = re.match(r"(\d\d-[a-z0-9-]+?)(?:_\d+)?(?:_[0-9A-F-]{36})?(?:\.png)?$", name)
        if not match:
            continue
        shutil.copy(f"{source}/{attachment['exportedFileName']}", f"{target}/{match.group(1)}.png")
        found += 1
if not found:
    sys.exit(f"No screenshots in {source}/manifest.json")
EOF

    want=$(size "$device")
    for png in "$out"/*.png; do
        got=$(sips -g pixelWidth -g pixelHeight "$png" | awk '/pixelWidth/ {w=$2} /pixelHeight/ {h=$2} END {print w "x" h}')
        if [ "$got" != "$want" ]; then
            echo "$png is $got; the App Store wants $want" >&2
            failed=1
        fi
    done
    echo "$(ls "$out" | wc -l | tr -d ' ') screenshots in $out"
done
exit $failed
