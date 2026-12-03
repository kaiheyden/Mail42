# Browse42

Ein schlanker, ruhiger Browser im Stil von Mail42. Bedienung wie Chrome, eigenes Aussehen.
Webseiten zeigt die Engine des Systems an (Windows: Microsoft Edge WebView2), die Oberfläche ist eigen.

- `windows/Browse42.App` – Windows-Oberfläche (WinUI 3, .NET 8)
- `windows/installer` – Installationsprogramm (Inno Setup), ergibt eine Datei `Browse42-Setup.exe`
- Build: `.github/workflows/browse42.yml`, Testversion unter
  `releases/download/testversion-browse42/Browse42-Setup.exe`

Startoptionen für Tests: `--url=<Adresse>`, `--theme=light|dark`, `--maximized`, `--serioes`, `--data-dir=<Ordner>`.

Tastenkürzel: Strg+T neuer Tab, Strg+W Tab schließen, Strg+L Adresszeile, F5 neu laden,
Alt+Pfeil zurück/vor, Strg+Tab nächster Tab.
