#!/usr/bin/env bash
# Startet Mail42 im Android-Emulator mit Beispielmails, prüft, dass die App läuft, und macht Bildschirmfotos.
# Die Fotos landen in screenshots/ und als Base64 zwischen M42SHOT-Markern im Protokoll
# (so lassen sie sich ansehen, ohne Artefakte herunterzuladen).
set -uo pipefail
apk="$1"
mkdir -p screenshots
adb install -r "$apk" || exit 1
adb shell settings put global window_animation_scale 0
adb shell settings put global transition_animation_scale 0
adb shell settings put global animator_duration_scale 1

fail=0
shot() {
  local name="$1"; shift
  # Jeder Schritt mit Zeitlimit: ein hängender Emulator soll den Bau nicht eine halbe Stunde aufhalten.
  timeout 30 adb shell am force-stop de.klug.mail42
  timeout 60 adb shell pm clear de.klug.mail42 >/dev/null || echo "pm clear hing ($name)"
  timeout 15 adb logcat -c
  timeout 60 adb shell am start -W -n de.klug.mail42/.MainActivity --ez demo true "$@" >/dev/null || echo "Start hing ($name)"
  sleep "${WAIT:-6}"
  if ! timeout 30 adb shell pidof de.klug.mail42 >/dev/null; then
    echo "::error::Mail42 läuft nicht mehr (Ansicht $name)"
    timeout 30 adb logcat -d -t 2000 | grep -iE "AndroidRuntime|Mail42|fatal|jna|uniffi|DEBUG|crash|ANR|chromium|WebView|libc|lowmemory|ActivityManager.*mail42|Process.*mail42" | tail -120
    fail=1
    return
  fi
  timeout 60 adb exec-out screencap -p > "screenshots/$name.png"
  echo "M42SHOT-BEGIN $name"
  base64 -w 0 "screenshots/$name.png"; echo
  echo "M42SHOT-END $name"
}

WAIT=9 shot intro --es view intro
shot home --ez noIntro true --es theme dark
shot home-hell --ez noIntro true --es theme light
shot liste --es view list --es theme light
shot liste-dunkel --es view list --es theme dark
shot auswahl --es view selection --es theme light
WAIT=8 shot mail --es view message --es theme light
shot schreiben --es view compose --es theme light
shot team --es view team --es theme light
shot einstellungen --es view settings --es theme light
shot willkommen --es view welcome --es theme light
shot konto --es view account --es theme light
WAIT=8 shot spiel --es view game
exit $fail
