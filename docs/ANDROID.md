# Mail42 für Android

## Installieren (Testversion)

1. Auf dem Telefon diesen Link öffnen:
   https://github.com/kaiheyden/mail42/releases/download/testversion-android/Mail42.apk
2. Die Datei herunterladen und in der Benachrichtigung oder unter „Downloads“ antippen.
3. Android fragt beim ersten Mal, ob der Browser (z. B. Chrome) Apps installieren darf:
   „Einstellungen“ antippen, „Aus dieser Quelle zulassen“ einschalten, zurück, „Installieren“.
4. Play Protect warnt eventuell, weil die App nicht aus dem Play Store kommt: „Trotzdem installieren“
   (manchmal unter „Weitere Details“ versteckt).
5. Für ein Update einfach dieselbe Datei neu laden und installieren. Mails und Konten bleiben erhalten.

Voraussetzung: Android 8 oder neuer.

## Was drin ist

Gleicher Kern wie unter Windows und auf dem Mac (core/), Oberfläche in Kotlin + Jetpack Compose,
fürs Telefon gedacht:

- Intro „42“ mit Start-Knopf, Startseite mit Kacheln wie im Leitstand
- Mailliste (luftig oder kompakt, Einstellungen → Aussehen): nach rechts wischen = Archivieren, nach links = Löschen (mit „Rückgängig“),
  langes Drücken oder Tippen auf das kleine Handtuch vorn = Markieren, nach unten ziehen = Abgleich
- Ordner, Konten und Kategorien im Menü links, Suche, Filter Alle/Ungelesen/Wichtig
- Lesen mit Schutz vor Bildern aus dem Internet, Warnungen, Einladungen, Anhänge, Newsletter abmelden
- Schreiben, Antworten, Weiterleiten, Anhänge, Später senden, Senden rückgängig, Entwürfe
- Neue Mails werden etwa alle 15 Minuten im Hintergrund geholt und gemeldet
- Gemeinsame Postfächer: „Ich übernehme“, „Erledigt“, „Wieder offen“ und Kategorien (lange auf eine Mail drücken, dann ⋮ oder in der Mail ⋮). Liegt als Kennzeichen am Server, Windows und Mac sehen dasselbe. Warnung, wenn jemand anderes die Mail schon bearbeitet. Eigener Name unter Einstellungen.
- Spiel „Keine Panik“ hinter der 42: quer halten, Finger aufs Feld, das Schiff folgt und feuert

## Bauen

GitHub baut die App bei jeder Änderung an apps/android/ oder core/ (.github/workflows/android.yml),
startet sie im Emulator, macht Bildschirmfotos und legt die APK unter dem festen Link oben ab.

Lokal (mit Android-SDK, NDK und cargo-ndk):

    apps/android/generate-bindings.sh
    cargo ndk -t arm64-v8a -t x86_64 --platform 26 -o apps/android/app/src/main/jniLibs build -p mail42-core --release
    cd apps/android && gradle :app:assembleRelease

Startoptionen für Tests: `adb shell am start -n de.klug.mail42/.MainActivity --ez demo true --es view list --es theme dark`
(view: home, list, selection, message, compose, settings, intro, game, welcome, account).

## Bekannte Grenzen

- Passwörter liegen in der Datenbank der App im geschützten App-Bereich (andere Apps kommen nicht heran),
  noch nicht im Android-Schlüsselspeicher.
- Signatur: GitHub erzeugt einmal einen festen Schlüssel und hält ihn im Cache. Geht der verloren
  (nach längerer Pause), muss die App einmal deinstalliert und neu installiert werden. Dauerhaft lösen:
  Schlüssel als Repo-Geheimnis MAIL42_ANDROID_KEYSTORE hinterlegen (siehe android.yml).
- Anmeldung bei Microsoft und Google (OAuth) ist im Kern vorbereitet, auf Android noch nicht eingebaut.
- Kontakte und Anhang-Übersicht gibt es auf Android noch nicht. Der Kalender ist da wie unter Windows: Monat, Woche und Tag mit Stundenraster (Termine lange drücken und ziehen), Suche, Erinnerungen (auch bei geschlossener App als Benachrichtigung mit „In 5 Minuten“ und „OK“), Teilnehmer einladen, einzelne Termine einer Serie, Terminfrage in Mails. Anmeldung über Microsoft und Google im Browser ist da (sobald die IT die Kennung unter Einstellungen eingetragen hat); Google-Kalender über die Kontoanmeldung fehlt auf Android noch.
