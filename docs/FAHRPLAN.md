# Fahrplan für Mail42

Stand: 30.11.2026. Reihenfolge von Kai so freigegeben. Was fertig ist, steht im README.

## 1. Grundfunktionen (läuft)

1. **Aufräumen:** Löschen, Archivieren, Verschieben, Entf-Taste, mehrere Mails markieren, Rechtsklick-Menü, Rückgängig.
2. **Schreiben:** Neue Mail, Antworten, Allen antworten, Weiterleiten, Anhänge, Entwürfe, Signatur (SMTP).
3. **Komfort:** Mails in Ordner ziehen, Sortieren, Tastenkürzel wie in Outlook, Benachrichtigungen, Drucken.

## 2. Sicherheitsgrundlagen (vor dem Pilot mit den Kollegen)

- Bilder und Tracking aus dem Internet sind standardmäßig blockiert, pro Absender freischaltbar. Eingebaut.
- Phishing-Warnungen: Prüfergebnisse des Servers (SPF, DKIM, DMARC), Links, die woanders hinführen als angezeigt, fremde Absender, die sich als Kollegen ausgeben. Eingebaut.
- Gefährliche Anhänge (ausführbare Dateien, Makros) werden gewarnt oder gesperrt. Ein erster Schutz ist eingebaut: Solche Dateien öffnet Mail42 nicht direkt, PDFs zeigt der eingebaute Betrachter.
- Mails werden abgeschottet und ohne Skripte angezeigt (gibt es schon, siehe ARCHITEKTUR.md).
- Moderne Anmeldung (OAuth2 mit zweitem Faktor) für Microsoft 365 und Google. Eingebaut. Damit sie nutzbar ist, muss die Firma Mail42 einmal beim Anbieter eintragen, siehe ANMELDUNG-MICROSOFT-GOOGLE.md. Mit einem echten Postfach ist sie noch nicht erprobt.
- Signierte App mit sicheren automatischen Updates.
- Updates kommen vom eigenen Server (Strato, dort laufen auch der Mail-MCP und der Leitstand) und werden zentral verwaltet: Kai gibt eine Version frei, die Apps der Kollegen holen sie sich selbst. Jedes Update ist signiert und wird vor dem Einspielen geprüft. Ist der Server nicht erreichbar, läuft die App normal weiter. Schrittweise Freigabe (erst ein Testrechner, dann alle) und Zurückrollen auf die vorige Version. Später über denselben Weg zentrale Vorgaben für alle Arbeitsplätze.

## 3. Verschlüsselung und Datenschutz (direkt danach)

- OpenPGP und S/MIME: Signieren, Verschlüsseln, Schlüssel verwalten, Schlüssel von Kontakten automatisch übernehmen, automatisch verschlüsseln, wenn der Schlüssel des Empfängers bekannt ist, klares Schloss-Symbol.
- Verschlüsselter lokaler Speicher.
- Regeln für die KI: verschlüsselte oder vertrauliche Mails gehen nur an eine lokale KI.
- Zentrale Vorgaben für die Firma.
- Absturzberichte ohne Mail-Inhalte.

## 4. Gemeinsame Postfächer (z. B. info@)

- Kategorien und Bearbeitungsstand liegen auf dem Server (IMAP-Schlagwörter, bei Exchange Kategorien), damit alle dasselbe sehen. Der Kern speichert Kategorien bereits so.
- „In Bearbeitung von …“, Zuweisen, Schutz vor doppelten Antworten.
- Live-Anzeige „Simone hat die Mail gerade offen“ über einen kleinen Echtzeit-Dienst auf dem eigenen Server, mit IMAP-Markierung als Rückfall.

## Außerdem geplant

Echte KI-Anbindung (Claude oder lokale KI, abschaltbar), Anbindung des firmeneigenen Mail-Servers (Vorlagen, Kontakte, geplantes Senden), Exchange/Microsoft 365, sofortige Zustellung (IMAP IDLE), Mac-App, später Android und iOS.
