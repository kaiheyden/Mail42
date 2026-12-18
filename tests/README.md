# Nächtliche Tests

Automatische Tests, die jede Nacht die aktuellen Stände aller Apps prüfen. Sie laufen getrennt von
den Bau-Abläufen der Apps (android.yml, ios.yml, mac.yml, build.yml), ändern deren Code nicht und
blockieren keine Testversion. Ergebnisse stehen in GitHub unter **Actions** in den Abläufen
„Nachttest …“ (Zusammenfassung oben in jedem Lauf, Bilder und Protokolle als Download).

| Ablauf | Was | Wogegen |
|---|---|---|
| `nacht-kern.yml` | alle Kern-Tests + echter Mail-Kreislauf (`tests/core/e2e_mail.rs`) | Kern auf dem Android-, iPhone-, Mac- und Windows-Zweig |
| `nacht-android.yml` | Klick-Tests (`tests/android/klicktest.py`), Dauertest 60 min | veröffentlichte Testversion `testversion-android` |
| `nacht-ios.yml` | Klick-Tests (XCUITest, `tests/ios/`) im Simulator | aktueller iPhone-Zweig, nur Simulator, nie TestFlight |
| `nacht-mac.yml` | jede Ansicht, Tastatur-Bedienung, Dauertest 60 min (`tests/mac/klicktest.sh`) | veröffentlichte Testversion `testversion-mac` |

Windows hat seine Klick-Tests schon im eigenen Bau (build.yml).

## Test-Mailserver

`tests/server/start.sh` startet einen Dovecot (IMAP, ohne Verschlüsselung, nur für Tests) mit den
Benutzern `kai@`, `anna@`, `gross@test.example` (Passwort `geheim`). Befehlszeilen sind wie bei
Strato auf 20 KB begrenzt, damit Fehler wie „Command line too long“ (16.12.2026) auffallen.
Der Mail-Kreislauf-Test bringt seinen eigenen kleinen Postausgangsserver mit, der jede Mail
wirklich in den Posteingang des Empfängers legt.

Lokal:

    PORT=1144 tests/server/start.sh
    cp tests/core/e2e_mail.rs core/tests/
    MAIL42_TEST_E2E=127.0.0.1:1144 cargo test -p mail42-core --test e2e_mail -- --nocapture

## Klick-Tests

- **Android:** nur adb und uiautomator, keine Änderung an der App. `klicktest.py erkunden` gibt alle
  Texte der wichtigsten Bildschirme aus (Hilfe beim Schreiben neuer Tests); `M42_ONLY=Suche` wählt Tests aus.
- **iPhone:** `project-tests.yml` bindet `apps/ios/project.yml` ein und fügt nur das Test-Ziel hinzu.
- **Mac:** startet jede Ansicht über die Startoptionen (`--view=…`) und bedient die App über
  Tastenkürzel und die Bedienungshilfen von macOS.

Ein echtes Konto per Oberfläche einrichten geht im Emulator nicht: Die App verlangt (richtig)
verschlüsselte Verbindungen mit gültigem Zertifikat. Senden, Empfangen, Antworten, Verschieben,
Entwürfe und Anhänge prüft deshalb der Kern-Test, den alle Apps gemeinsam nutzen.
