# Updates vom eigenen Server

Mail42 holt neue Versionen von einem Ordner auf dem eigenen Server der Firma. Die Firma entscheidet, welche Version die Arbeitsplätze bekommen. Niemand sonst kann den Rechnern eine Version unterschieben, weil jede Freigabe unterschrieben ist und Mail42 die Unterschrift prüft, bevor irgendetwas installiert wird.

## So läuft es ab

1. Kurz nach dem Start und über „Einstellungen, Updates, Jetzt nach Updates suchen“ fragt Mail42 den Server nach der Freigabe für seinen Kanal.
2. Ist eine andere Version freigegeben, bietet Mail42 sie an. Nach „Installieren und neu starten“ lädt Mail42 die Installationsdatei, prüft Größe und Prüfsumme gegen die unterschriebene Freigabe, installiert ohne Rückfragen und startet wieder. Am Mac tauscht Mail42 dafür `Mail42.app` im Programme-Ordner gegen die neue Version aus; klappt das nicht, bleibt die alte Version unverändert.
3. Ist der Server nicht erreichbar oder stimmt etwas nicht, passiert nichts und Mail42 läuft normal weiter.

Windows und Mac haben getrennte Freigaben im selben Ordner: Windows liest `stabil.json` mit einer `Mail42-Setup-….exe`, der Mac liest `stabil-mac.json` mit einer `Mail42-….dmg`. Ein Mac nimmt nie eine Windows-Datei an und umgekehrt.

Es gibt zwei Kanäle: „stabil“ für alle und „test“ für einen Testrechner, der Freigaben zuerst bekommt. Zurückrollen geht genauso wie ein Update: die vorige Version wird mit einer höheren Freigabenummer erneut freigegeben.

## Was einmalig einzurichten ist

1. **Schlüssel erzeugen** (auf einem Rechner der Firma, nicht im Build):
   `mail42-freigabe schluessel mail42-update.key`
   Das Programm zeigt den öffentlichen Schlüssel an. Die Datei `mail42-update.key` ist geheim und gehört an einen sicheren Ort (zum Beispiel einen USB-Stick im Tresor), nicht auf den Server und nicht ins Repository.
2. **Öffentlichen Schlüssel einbauen:** im GitHub-Repository unter Settings, Secrets and variables, Actions, Variables die Variable `MAIL42_UPDATE_KEY` mit dem öffentlichen Schlüssel anlegen. Ab dem nächsten Build ist er fest in Mail42 eingebaut. Ohne diese Variable sucht Mail42 nicht nach Updates.
3. **Ordner auf dem Server anlegen**, der über https erreichbar ist, und seine Adresse in Mail42 unter „Einstellungen, Updates“ eintragen.

## Eine Version freigeben

```
mail42-freigabe freigeben mail42-update.key stabil 12 0.1.57 Mail42-Setup.exe ./ausgabe "Was neu ist"
```

- `stabil` oder `test` ist der Kanal.
- `12` ist die Freigabenummer. Sie muss bei jeder Freigabe größer werden. Mail42 nimmt keine Freigabe mit einer kleineren Nummer an als die zuletzt gesehene, damit niemand eine alte Freigabe erneut einspielen kann.
- `0.1.57` ist die Version der Installationsdatei (steht in Mail42 unter „Einstellungen, Über Mail42“).

Im Ordner `ausgabe` liegen danach drei Dateien: `stabil.json`, `stabil.json.sig` und die Installationsdatei. Alle drei kommen in den Update-Ordner auf dem Server.

Für den Mac genauso, nur mit der .dmg-Datei:

```
mail42-freigabe freigeben mail42-update.key stabil 13 0.1.58 Mail42.dmg ./ausgabe "Was neu ist"
```

Das ergibt `stabil-mac.json`, `stabil-mac.json.sig` und `Mail42-0.1.58.dmg`. Die Freigabenummer zählt für beide Systeme gemeinsam weiter. Am Mac muss Mail42 im Programme-Ordner liegen, damit es sich selbst austauschen kann.

## Was noch fehlt

- Ein Code-Signing-Zertifikat für die Installationsdatei, damit Windows beim ersten Installieren nicht warnt (am Mac entsprechend eine Apple-Entwickler-ID mit Beglaubigung). Das ist unabhängig von der Unterschrift der Updates.
- Zentrale Vorgaben für alle Arbeitsplätze über denselben Weg.
