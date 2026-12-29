# Browse42

Ein klarer, ruhiger Browser im Stil von Mail42. Bedienung wie Chrome, eigenes Aussehen.

- `desktop/` – Mac und Windows: eigene Oberfläche auf echtem Chromium (Electron)
- `android/` – Android: eigene App auf dem Chromium des Handys (System-WebView)

## Desktop

```
cd browse42/desktop
npm ci
npm start            # startet den Browser
npm test             # Tests der Logik
npm run test:e2e     # bedient den echten Browser (Linux: davor `xvfb-run -a`)
```

`src/main` steuert Fenster, Tabs, Speicher und Schutz. `src/ui` ist die Oberfläche: `shell` (Tabs und Leiste),
`overlay` (Vorschläge und Rückfragen über der Seite), `page` (Startseite, Verlauf, Einstellungen …).
`src/preload/page.js` läuft abgeschottet neben jeder Webseite und erkennt Anmeldefelder.

Daten liegen nur auf dem Computer (Mac: `~/Library/Application Support/browse42`, Windows: `%APPDATA%\browse42`).
Passwörter sind mit dem Schlüssel des Systems verschlüsselt (Schlüsselbund, Windows-Anmeldung).

Chromium steckt fest in der App. Sicherheitsupdates kommen deshalb nur mit einer neuen Browse42-Version:
`electron` in `package.json` regelmäßig anheben.

Build und Testversion: `.github/workflows/browse42.yml`.
