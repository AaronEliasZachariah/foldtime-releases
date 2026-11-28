#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
family="$1"
device="$(xcrun simctl list devices available -j | python3 -c 'import sys,json; wanted=sys.argv[1]; choices=[(k,v) for k,devices in json.load(sys.stdin)["devices"].items() if ".iOS-" in k for v in devices if v.get("isAvailable") and v["name"].startswith(wanted)]; print(sorted(choices,key=lambda x:tuple(map(int,x[0].split(".iOS-")[-1].split("-"))),reverse=True)[0][1]["udid"])' "$family")"
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
app="$RUNNER_TEMP/SiteProbe.app"
mkdir -p "$app"
cp web-checks.js "$app/"
/usr/libexec/PlistBuddy -c 'Add CFBundleIdentifier string org.webacceptance.siteprobe' -c 'Add CFBundleName string SiteProbe' -c 'Add CFBundleExecutable string SiteProbe' -c 'Add CFBundlePackageType string APPL' -c 'Add CFBundleVersion string 1' -c 'Add CFBundleShortVersionString string 1' -c 'Add MinimumOSVersion string 17.0' -c 'Add UIDeviceFamily array' -c 'Add UIDeviceFamily:0 integer 1' -c 'Add UIDeviceFamily:1 integer 2' -c 'Add UILaunchScreen dict' "$app/Info.plist"
xcrun --sdk iphonesimulator swiftc -parse-as-library -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" -target "$(uname -m)-apple-ios17.0-simulator" AppleProbe.swift -o "$app/SiteProbe"
codesign -s - --force "$app"
xcrun simctl install "$device" "$app"
xcrun simctl launch "$device" org.webacceptance.siteprobe
dir="$(xcrun simctl get_app_container "$device" org.webacceptance.siteprobe data)/Documents"
for attempt in $(seq 1 100); do [ ! -s "$dir/result.json" ] || break; sleep 2; done
cat "$dir/result.json"
python3 -c 'import json,sys; assert json.load(open(sys.argv[1]))["ok"]' "$dir/result.json"
