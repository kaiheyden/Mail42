#!/usr/bin/env bash
# Läuft im Emulator: erst die Tests, dann startet genau die APK, die auch ausgeliefert wird.
set -uo pipefail
mkdir -p fotos
adb shell settings put global hide_error_dialogs 1
adb install -r apk/pruef.apk && adb install -r apk/tests.apk || exit 1
(cd browse42/desktop && npm ci --omit=dev --ignore-scripts --no-audit --no-fund >/dev/null && exec node test/gegenstelle.js) >gegenstelle.txt 2>&1 & gegen=$!
for i in $(seq 40); do grep -q bereit gegenstelle.txt && break; sleep 1; done
adb logcat -c
timeout 900 adb shell am instrument -w de.klug.browse42.test/androidx.test.runner.AndroidJUnitRunner | tee ergebnis.txt
adb pull /sdcard/Android/data/de.klug.browse42/files/. fotos/ >/dev/null
kill $gegen; pkill -f gegenstelle.js; cat gegenstelle.txt
grep -q "^OK (" ergebnis.txt; tests=$?
[ $tests = 0 ] || adb logcat -d | grep -E "AndroidRuntime|chromium|Browse42|FATAL" | tail -80
adb uninstall de.klug.browse42.test >/dev/null; adb uninstall de.klug.browse42 >/dev/null

adb install apk/Browse42.apk || exit 1
adb shell am start -W -n de.klug.browse42/.MainActivity; sleep 6; adb exec-out screencap -p > fotos/auslieferung-start.png
adb shell am start -W -a android.intent.action.VIEW -d https://de.wikipedia.org/wiki/42 de.klug.browse42; sleep 15; adb exec-out screencap -p > fotos/auslieferung-wikipedia.png
# Bilder auch ins Protokoll, damit man sie ohne Herunterladen ansehen kann.
for f in fotos/*.jpg fotos/auslieferung*.png; do [ -f "$f" ] && echo "B42FOTO $(basename "$f") $(base64 -w0 "$f")"; done
if ! adb shell pidof de.klug.browse42 >/dev/null; then echo "::error::Die Auslieferung ist abgestürzt"; adb logcat -d | grep AndroidRuntime | tail -40; exit 1; fi
exit $tests
