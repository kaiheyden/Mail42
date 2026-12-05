# Anmeldung über Microsoft 365 und Google einrichten

Für die IT. Einmal pro Firma, etwa 15 Minuten je Anbieter. Für den eigenen Mailserver ist nichts davon nötig.

## Worum es geht

Microsoft 365 und Google lassen Mailprogramme nicht mehr mit dem normalen Passwort an das Postfach. Stattdessen meldet sich der Nutzer im Browser beim Anbieter an (mit zweitem Faktor, wenn eingerichtet) und erlaubt Mail42 den Zugriff auf seine Mails. Mail42 sieht das Passwort nie. Es bekommt einen Schlüssel, der nur für Mail gilt, im Schlüsselbund von Windows liegt und beim Anbieter jederzeit widerrufen werden kann.

Damit der Anbieter weiß, welches Programm da fragt, muss Mail42 dort einmal eingetragen werden. Dabei entsteht eine Kennung (Client-ID). Sie kommt in Mail42 unter Einstellungen, „Anmeldung über Microsoft und Google“. Solange das Feld leer ist, bietet Mail42 diesen Anmeldeweg nicht an. Später verteilt der zentrale Update-Server die Kennung an alle Arbeitsplätze.

Die Kennung ist kein Geheimnis. Sie allein gibt niemandem Zugriff auf ein Postfach.

## Microsoft 365

1. Im Microsoft Entra Admin Center unter „App-Registrierungen“ eine neue Registrierung anlegen. Name: Mail42.
2. Unterstützte Kontotypen: „Konten in einem beliebigen Organisationsverzeichnis und persönliche Microsoft-Konten“. Mail42 nutzt die allgemeine Anmeldeadresse von Microsoft, eine Registrierung nur für den eigenen Mandanten funktioniert damit nicht.
3. Umleitungs-URI: Plattform „Mobilgerät- und Desktopanwendungen“, Adresse `http://localhost`.
4. Unter „API-Berechtigungen“ bei Microsoft Graph diese delegierten Berechtigungen hinzufügen: `IMAP.AccessAsUser.All`, `SMTP.Send`, `offline_access`. Danach die Administratorzustimmung für die Firma erteilen, dann wird kein Kollege einzeln gefragt.
5. Die „Anwendungs-ID (Client)“ aus der Übersicht in Mail42 eintragen. Ein Clientgeheimnis wird nicht gebraucht und sollte nicht angelegt werden.

Zu prüfen im Exchange Admin Center: IMAP muss für die Postfächer erlaubt sein, und für das Senden „Authentifiziertes SMTP“ (in neuen Mandanten ist das oft abgeschaltet).

## Google

1. In der Google Cloud Console ein Projekt anlegen, zum Beispiel „Mail42“.
2. Zustimmungsbildschirm (OAuth consent screen) einrichten. Mit Google Workspace den Typ „Intern“ wählen, dann ist keine Prüfung durch Google nötig. Als Bereiche `https://mail.google.com/`, `https://www.googleapis.com/auth/calendar` und `https://www.googleapis.com/auth/carddav` eintragen. Die beiden letzten sind für Kalender und Kontakte; ohne sie laufen die Mails trotzdem.
3. Unter „APIs und Dienste“ die „CalDAV API“ und die API für Kontakte (in der Liste „CardDAV API“ oder „People API“) für das Projekt einschalten, sonst lehnt Google Kalender und Kontakte ab.
4. Unter „Anmeldedaten“ eine „OAuth-Client-ID“ vom Typ „Desktop-App“ anlegen.
5. Client-ID und Clientschlüssel in Mail42 eintragen. Bei Desktop-Programmen gilt dieser Schlüssel bei Google nicht als Geheimnis.

Hinweis für private Adressen (gmail.com): Ohne Workspace gibt es nur den Typ „Extern“. Ungeprüft läuft er im Testmodus, dann müssen die Adressen als Testnutzer eingetragen sein und die Anmeldung läuft nach sieben Tagen ab. Für einzelne private Postfächer ist ein App-Passwort von Google der einfachere Weg: in Mail42 als normales Konto mit diesem Passwort anlegen.

Kalender und Kontakte von Google: Im Kalender unter „Server verbinden“ steht für jedes Google-Konto ein Knopf „Verbinden“. Mail42 benutzt dafür die Anmeldung des Mailkontos (CalDAV und CardDAV), ein zweites Passwort gibt es nicht. Konten, die vor dem 03.12.2026 angemeldet wurden, haben die Erlaubnis für Kalender und Kontakte noch nicht: einmal mit derselben Adresse über „Konto hinzufügen“ neu anmelden. Stand: gebaut und mit einem nachgebauten Server geprüft, aber noch nicht mit einem echten Google-Konto gelaufen.

## Was Mail42 dabei tut

- Öffnet den Standardbrowser mit der Anmeldeseite des Anbieters.
- Nimmt die Antwort auf einer Adresse entgegen, die nur vom eigenen Rechner aus erreichbar ist (`localhost`, jedes Mal ein anderer freier Port), und prüft, dass sie zu genau dieser Anmeldung gehört (PKCE und Zustandswert nach RFC 8252 und RFC 7636).
- Legt den dauerhaften Schlüssel im Schlüsselbund ab. Die kurzlebigen Schlüssel (etwa eine Stunde) bleiben nur im Arbeitsspeicher und werden bei Bedarf erneuert.
- Wird der Zugriff beim Anbieter widerrufen oder läuft er ab, meldet Mail42 das. Mit derselben Adresse über „Konto hinzufügen“ neu anmelden, das Konto und seine Mails bleiben erhalten.
