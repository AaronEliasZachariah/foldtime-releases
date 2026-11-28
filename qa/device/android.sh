#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
root="$PWD"
base="$RUNNER_TEMP/probe"
mkdir -p "$base/assets" "$base/classes" "$base/dex"
cp web-checks.js "$base/assets/"
tools="$ANDROID_HOME/build-tools/35.0.0"
platform="$ANDROID_HOME/platforms/android-35/android.jar"
"$tools/aapt2" link -o "$base/base.apk" --manifest AndroidManifest.xml -I "$platform" -A "$base/assets"
javac -source 11 -target 11 -classpath "$platform" -d "$base/classes" AndroidProbe.java
jar cf "$base/probe.jar" -C "$base/classes" .
"$tools/d8" --min-api 33 --lib "$platform" --output "$base/dex" "$base/probe.jar"
(cd "$base/dex" && zip -q "$base/base.apk" classes.dex)
"$tools/zipalign" -f 4 "$base/base.apk" "$base/aligned.apk"
keytool -genkeypair -keystore "$base/debug.p12" -storepass android -keypass android -alias test -keyalg RSA -dname 'CN=Emulator Test' -validity 1 >/dev/null
"$tools/apksigner" sign --ks "$base/debug.p12" --ks-pass pass:android --out "$base/probe.apk" "$base/aligned.apk"
adb install "$base/probe.apk"
adb shell getprop ro.build.fingerprint
adb shell dumpsys SurfaceFlinger | grep -m1 'GLES:' || true
adb shell am start -n org.webacceptance.siteprobe/.AndroidProbe
for attempt in $(seq 1 90); do
  if adb shell run-as org.webacceptance.siteprobe test -s files/result.json; then break; fi
  sleep 2
done
adb exec-out run-as org.webacceptance.siteprobe cat files/result.json > "$base/result.json"
cat "$base/result.json"
python3 -c 'import json,sys; assert json.load(open(sys.argv[1]))["ok"]' "$base/result.json"
