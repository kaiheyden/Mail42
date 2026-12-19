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
# Keine Hängt-Meldungen anderer Apps (etwa des Startbildschirms) über den Bildschirmfotos.
adb shell settings put global hide_error_dialogs 1

fail=0
shot() {
  local name="$1"; shift
  # Jeder Schritt mit Zeitlimit: ein hängender Emulator soll den Bau nicht eine halbe Stunde aufhalten.
  # Nach „pm clear“ räumt Android die alte Aufgabe verzögert ab und kann dabei den neuen Start
  # gleich wieder beenden. Deshalb kurz warten und notfalls ein zweites Mal starten.
  for attempt in 1 2; do
    timeout 30 adb shell am force-stop de.klug.mail42
    timeout 60 adb shell pm clear de.klug.mail42 >/dev/null || echo "pm clear hing ($name)"
    sleep 3
    timeout 15 adb logcat -c
    timeout 60 adb shell am start -W -n de.klug.mail42/.MainActivity --ez demo true "$@" >/dev/null || echo "Start hing ($name)"
    sleep "${WAIT:-6}"
    timeout 30 adb shell pidof de.klug.mail42 >/dev/null && break
    echo "Zweiter Versuch ($name)"
  done
  if ! timeout 30 adb shell pidof de.klug.mail42 >/dev/null; then
    echo "::error::Mail42 läuft nicht mehr (Ansicht $name)"
    timeout 30 adb logcat -d -t 4000 | grep -E "AndroidRuntime: (FATAL|Process|[a-zA-Z_.$]+(Exception|Error)|Caused)" | head -20
    timeout 30 adb logcat -d -t 2000 | grep -iE "AndroidRuntime|Mail42|fatal|jna|uniffi|DEBUG|crash|ANR|chromium|WebView|libc|lowmemory|ActivityManager.*mail42|Process.*mail42" | tail -120
    fail=1
    return
  fi
  timeout 15 adb shell am broadcast -a android.intent.action.CLOSE_SYSTEM_DIALOGS >/dev/null 2>&1
  timeout 60 adb exec-out screencap -p > "screenshots/$name.png"
  echo "M42SHOT-BEGIN $name"
  base64 -w 0 "screenshots/$name.png"; echo
  echo "M42SHOT-END $name"
}

WAIT=9 shot intro --es view intro
shot home --ez noIntro true --es theme dark
shot home-hell --ez noIntro true --es theme light
shot kacheln --es view kacheln --es theme dark
shot liste --es view list --es theme light
shot abholen --es view syncing --es theme light
shot kopf-offen --es view kopf-offen --es theme light
shot liste-dunkel --es view list --es theme dark
shot auswahl --es view selection --es theme light
shot reiter --es view reiter --es theme light
shot offline --es view offline --es theme light
# Rollen messen (Kai 19.12.: „ruckelig?“): Liste öffnen, Zähler zurücksetzen, mehrmals wischen, Bildzeiten ausgeben.
WAIT=20 shot rollen-start --es view rollen --es theme light
timeout 15 adb shell dumpsys gfxinfo de.klug.mail42 reset >/dev/null
for i in 1 2 3 4 5 6; do timeout 10 adb shell input swipe 540 1900 540 600 250; sleep 0.6; done
for i in 1 2 3; do timeout 10 adb shell input swipe 540 600 540 1900 250; sleep 0.6; done
echo "M42ROLLEN-BEGIN"
timeout 20 adb shell dumpsys gfxinfo de.klug.mail42 | grep -E "Total frames|Janky frames|percentile|Number (Missed|Slow|Frame deadline)" | head -20
echo "M42ROLLEN-END"
shot striche-kraeftig --es view striche --es theme light
shot striche-kraeftig-dunkel --es view striche --es theme dark
# Meldung neuer Mails mit „Löschen“ und „Antworten“: Erlaubnis geben, Meldung auslösen, Leiste aufziehen.
timeout 30 adb shell am force-stop de.klug.mail42
timeout 60 adb shell pm clear de.klug.mail42 >/dev/null
sleep 3
timeout 30 adb shell pm grant de.klug.mail42 android.permission.POST_NOTIFICATIONS
timeout 60 adb shell am start -W -n de.klug.mail42/.MainActivity --ez demo true --es view meldung --es theme light >/dev/null
sleep 9
timeout 15 adb shell cmd statusbar expand-notifications
sleep 3
timeout 60 adb exec-out screencap -p > "screenshots/meldung.png"
echo "M42SHOT-BEGIN meldung"; base64 -w 0 "screenshots/meldung.png"; echo; echo "M42SHOT-END meldung"
timeout 15 adb shell cmd statusbar collapse
shot office --es view office --es theme light
WAIT=12 shot office-spaet --es view office --es theme dark
shot konto-bearbeiten --es view konto-bearbeiten --es theme light
shot liste-mittel --es view list --es theme light --es density medium
shot liste-kompakt --es view list --es theme light --es density compact
shot auswahl-kompakt --es view selection --es theme dark --es density compact
WAIT=8 shot mail --es view message --es theme light
WAIT=8 shot aufbereitet --es view aufbereitet --es theme light
WAIT=8 shot liste-ki --es view liste-ki --es theme light
shot postausgang --es view postausgang --es theme light
WAIT=12 shot ki-mails --es view ki-mails --es theme light
WAIT=10 shot aufraeumen --es view aufraeumen --es theme light
shot aufraeumen-start --es view aufraeumen-start --es theme light
shot aufraeumen-denken --es view aufraeumen-denken --es theme light
shot schreiben --es view compose --es theme light
shot schreiben-an --es view schreiben-an --es theme light
WAIT=9 shot antwort --es view antwort --es theme light
# Fehlersuche 15.12.: beim ersten Lauf zeigte das Bild den Startbildschirm des Telefons.
timeout 30 adb shell dumpsys activity activities | grep -iE "mail42|mResumedActivity|topResumed" | head -8
timeout 30 adb logcat -d -t 3000 | grep -iE "AndroidRuntime|FATAL|ActivityTaskManager.*mail42|Mail42|chromium.*(crash|gone)|WebView" | tail -40
shot team --es view team --es theme light
shot einstellungen --es view settings --es theme light
shot filter --es view filter --es theme light
shot einstellungen-offen --es view settings-open --es theme light
shot kalender --es view calendar --es theme light
shot kalender-dunkel --es view calendar --es theme dark
shot termin --es view event --es theme light
shot woche --es view week --es theme light
shot tag --es view day --es theme light
shot erinnerung --es view reminder --es theme light
shot terminfrage --es view hint --es theme light
WAIT=7 shot terminfrage-kalender --es view hint-kalender --es theme light
shot seitenleiste --es view drawer --es theme light
shot serioes --es view home --es theme light --es fun serious
shot intro-serioes --es view intro --es fun serious
shot willkommen --es view welcome --es theme light
shot konto --es view account --es theme light
WAIT=8 shot spiel --es view game
WAIT=8 shot spiel-boss --es view spiel-boss
WAIT=8 shot spiel-wahnsinn --es view spiel-wahnsinn
WAIT=6 shot bigthought --es view bigthought
WAIT=8 shot widgets --es view widgets --es theme dark
# Zuletzt: das Intro mitten im Rollen der Ziffern
shot angeheftet --es view angeheftet --es theme light
WAIT=7 shot verlauf --es view verlauf --es theme light
WAIT=7 shot chat --es view chat --es theme light
WAIT=7 shot chat-dunkel --es view chat --es theme dark
WAIT=7 shot verlauf-offen --es view verlauf-offen --es theme light
WAIT=5 shot anhang-suche --es view anhang-suche --es theme light
WAIT=6 shot regel --es view regel --es theme light
WAIT=6 shot regeln --es view regeln --es theme light
WAIT=6 shot kontakte --es view kontakte --es theme light
WAIT=6 shot suche --es view suche --es theme light
WAIT=8 shot suche-ki --es view suche-ki --es theme light
WAIT=6 shot kontakt --es view kontakt --es theme light
WAIT=7 shot anhaenge --es view anhaenge --es theme light
WAIT=7 shot pdf --es view pdf --es theme light
WAIT=8 shot ablage --es view ablage --es theme light
WAIT=8 shot ablage-liste --es view ablage-liste --es theme light
WAIT=2 shot intro-rollen --es view intro
# Tablet quer (Kai, 12.12.2026): Bildschirm des Emulators umstellen, Seitenleiste + Liste + Lesefenster.
adb shell wm size 2560x1600 || true
adb shell wm density 320 || true
sleep 3
WAIT=8 shot tablet --es view list --es theme light
WAIT=8 shot tablet-mail --es view message --es theme light
WAIT=8 shot tablet-dunkel --es view message --es theme dark
WAIT=8 shot tablet-unten --es view unten --es theme light
WAIT=8 shot tablet-unten-dunkel --es view unten --es theme dark
adb shell wm size 1600x2560 || true
sleep 3
WAIT=8 shot tablet-hoch --es view message --es theme light
WAIT=8 shot tablet-hoch-unten --es view unten --es theme light
adb shell wm size reset || true
adb shell wm density reset || true
exit $fail
