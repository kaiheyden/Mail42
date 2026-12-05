# Auftrag aus Mail

Über einer geöffneten Mail steht der Knopf „Auftrag“. Mail42 liest aus der Kundenmail heraus, was ein
Auftrag braucht, und zeigt es zum Prüfen und Ändern:

- Kunde, Firma, E-Mail, Telefon, Anschrift. Steht der Absender im Adressbuch, gelten dessen Angaben.
  Sonst sucht Mail42 in der Signatur der Mail (Rechtsform wie „GmbH“, Zeile mit Postleitzahl, „Tel.“).
- Betreff und Anliegen. Das Anliegen ist der Text der Mail ohne die zitierten älteren Mails.
- Eingang und die Namen der Anhänge.

Danach gibt es zwei Wege.

## Weg 1: Für ES Office kopieren (geht sofort)

Der Auftrag liegt als lesbarer Text in der Zwischenablage und wird in ES Office mit Strg+V eingefügt,
zum Beispiel in die Notiz eines neuen Vorgangs:

```
Kunde: Anna Schmidt
Firma: Bau Schmidt GmbH
E-Mail: anna.schmidt@bau-schmidt.example
Telefon: +49 6101 555-0123
Anschrift: Industriestraße 12, 61118 Bad Vilbel
Betreff: Störung Alarmanlage
Eingang: Dienstag, 1. Dezember 2026 um 19:46
Anhänge: Foto.jpg

Anliegen:
Hallo Herr Muster, …
```

ES Office (es2000) hat keine Schnittstelle, die Mail42 von außen ansprechen kann. Ein direkter Weg
wäre nur über den Leitstand als Vermittler möglich, oder über einen Import, den ES Office selbst anbietet.

## Weg 2: An den Leitstand senden (ein Klick, braucht eine Annahmestelle im Leitstand)

Mail42 ist fertig vorbereitet. Im Dialog „Auftrag aus Mail“ unter „Übergabe an den Leitstand einrichten“
werden einmal die Adresse und der Zugangsschlüssel eingetragen. Der Schlüssel liegt danach im
Schlüsselbund von Windows, nicht in einer Datei.

**Was der Leitstand dafür braucht:** eine Adresse, die Aufträge annimmt. Mehr nicht.

```
POST https://<leitstand>/api/auftraege
Authorization: Bearer <Zugangsschlüssel>
Content-Type: application/json; charset=utf-8

{
  "quelle": "mail42",
  "version": "0.1.0",
  "kunde": {
    "name": "Anna Schmidt",
    "firma": "Bau Schmidt GmbH",
    "email": "anna.schmidt@bau-schmidt.example",
    "telefon": "+49 6101 555-0123",
    "anschrift": "Industriestraße 12, 61118 Bad Vilbel"
  },
  "betreff": "Störung Alarmanlage",
  "text": "Hallo Herr Muster, …",
  "eingang": "2026-12-01T19:46:00+01:00",
  "nachricht_id": "<abc123@bau-schmidt.example>",
  "anhaenge": ["Foto.jpg"]
}
```

Regeln für die Annahmestelle:

- Antwort `200` oder `201` heißt angenommen. Steht in der Antwort `{"nummer": "A-2026-0412"}`
  (oder `auftragsnummer` oder `id`), zeigt Mail42 „Auftrag A-2026-0412 im Leitstand angelegt“.
- Antwort `401` oder `403`: Mail42 meldet „Der Leitstand hat den Zugangsschlüssel abgelehnt“.
- Jede andere Antwort: Mail42 zeigt die Fehlernummer und die ersten 200 Zeichen der Antwort.
- `nachricht_id` ist die Kennung der Mail. Damit kann der Leitstand erkennen, wenn dieselbe Mail
  zweimal übergeben wird.
- Mail42 sendet nur an Adressen mit `https://`, damit nichts unverschlüsselt über das Netz geht.
- Anhänge werden bisher nur mit Namen genannt, nicht mitgeschickt. Sollen die Dateien mit in den
  Auftrag, braucht die Annahmestelle einen zweiten Schritt zum Hochladen. Das ist der nächste Ausbau.

Geprüft ist die Übergabe mit einem Testserver im Kern (Anfrage, Schlüssel, Antwort mit Nummer,
abgelehnter Schlüssel). Gegen den echten Leitstand ist sie noch nicht gelaufen, weil es die
Annahmestelle dort noch nicht gibt.
