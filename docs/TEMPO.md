# Tempo-Messung Mail42 (14.12.2026)

Ziel (Kai): mindestens so schnell wie Outlook und Thunderbird, auf allen Geräten.

## So misst man

- Kern mit vielen Mails (3 Konten, 57.900 Mails, 9.357 mit Inhalt, 259 MB):
  `cargo test -p mail42-core --release --lib perf -- --ignored --nocapture`
- Abgleich gegen einen echten IMAP-Server (6.000 Mails im Posteingang) mit Mobilfunk-Verzögerung
  (40 ms je Richtung): `scripts/test-imap-server.sh`, Postfach füllen, dann
  `MAIL42_TEST_IMAP=127.0.0.1:1143:kai@test.example:geheim cargo test -p mail42-core --release --test perf_imap -- --ignored --nocapture`

Gemessen im Linux-Container (4 Kerne). Ein Handy ist etwa 1,5- bis 3-mal langsamer.

## Ergebnis Kern (Median)

| Vorgang | Zeit |
|---|---|
| Speicher öffnen | 0,5 ms |
| Startseite (home) | 136 ms |
| Seitenleiste (sidebar) | 90 ms |
| Seitenleiste Favoriten | 109 ms |
| Liste Alle Eingänge (5.000 Zeilen, ~1,6 MB über die Brücke) | 53 ms |
| Ordnerwechsel (Konto-Eingang / Gesendet / Archiv 3.000) | 70 / 45 / 39 ms |
| Mail öffnen, Inhalt schon gespeichert | 1–5 ms |
| Suche „Alarmanlage“ in Alle Eingänge (mit und ohne Index) | 90 ms |
| Suchindex komplett aufbauen | 10 s, Schritte bis 156 ms |
| Liste, während Abgleich + Index laufen | 155 ms, bis 228 ms |
| Mail öffnen, während Abgleich + Index laufen | bis 145 ms |

Bausteine: `list(Unread, 100000).len()` nur zum Zählen 35 ms, `list(Flagged, …)` 18 ms,
`threads::assign` 12 ms, rohe Liste 5.000 Zeilen 26 ms, 200 Zeilen 1,3 ms.

## Ergebnis Abgleich (80 ms Hin und zurück)

| Vorgang | Zeit |
|---|---|
| Erster Abgleich Posteingang (5.000 Mails) | 5,6 s |
| Abgleich Posteingang, nichts Neues | 0,5 s |
| Abgleich alles, nichts Neues | 0,8 s |
| Abgleich Posteingang mit 1 neuen Mail | 1,8 s |
| Alte Mail öffnen (Inhalt vom Server) | 0,4 s |
| Suche auf dem Server | 1,0 s |

## Größte Bremsen

1. Jeder Abgleich und jede alte Mail baut eine neue Verbindung auf (Verbinden, Anmelden, Ordner wählen).
   Eine neue Mail braucht 1,8 s bis in die Liste, weil danach auch der Status aller 5.000 bekannten Mails
   neu geholt wird (ohne CONDSTORE).
2. Eine einzige Datenbanksperre für alles: Abgleich und Suchindex halten die Liste und das Öffnen auf.
3. Startseite, Seitenleiste und Liste laufen beim Start nacheinander (~400 ms Kern, auf dem Handy mehr) und
   holen ganze Listen nur zum Zählen. Die Liste schickt immer 5.000 Zeilen auf einmal über die Brücke.
4. Ältere Mails (außer den neuesten 500 je Eingang) haben keinen gespeicherten Inhalt: Öffnen wartet auf den
   Server, Suche im Text findet sie nicht.
5. Suche: Volltextindex hilft nicht, weil die Suche zusätzlich mit LIKE durch alle Vorschauen geht.

## Nach der Tempo-Basis (14.12.2026, immer an)

| Vorgang | vorher | nachher |
|---|---|---|
| Neue Mail bis in die Liste (80 ms Netz) | 1,8 s | 0,5 s |
| Abgleich Posteingang, nichts Neues | 0,49 s | 0,09 s |
| Abgleich alles, nichts Neues | 0,82 s | 0,42 s |
| Alte Mail öffnen (Inhalt vom Server) | 0,40 s | 0,17 s |
| Alte Mail öffnen nach dem Vorladen | 0,40 s | 0,001 s |
| Liste: erste 200 Mails (`messages_first`) | 53 ms (alle 5.000) | 11 ms |
| Startseite (`home`) | 136 ms | 43–49 ms |
| Seitenleiste | 90 ms | 11 ms |
| Mail öffnen, während Abgleich + Index laufen | bis 145 ms | bis 18 ms |

Vorladen: 4.494 ältere Inhalte (172 MB) in 34 s bei 80 ms Netz, im Hintergrund, auf dem Handy nur ohne
Datenvolumen. Startseite: Teil-Indizes für Ungelesenes, Markiertes, Einladungen, Rechnungen und ungelesene Mails je
Ordner (`TEMPO_INDEXES` in store.rs, ohne eigene Datenbankstufe), „Braucht dich“ und Entwürfe nur einmal berechnet.
Offen: die ganze Liste mit 5.000 Zeilen braucht rund 45 ms (die App zeigt vorher die ersten 200).

## Runde 3 (17.12.2026, Kai „Ja bauen“)

Nach großen Schreibvorgängen (Index-Aufbau, Vorladen) wurde die Lese-Verbindung rund dreimal langsamer als die
Schreib-Verbindung. `PRAGMA mmap_size=256 MB` auf beiden Verbindungen behebt das (`perf::measure_reader_after_index`):

| Nach dem Index-Aufbau | vorher | nachher |
|---|---|---|
| Liste Alle Eingänge, 5.000 Zeilen (Lese-Verbindung) | 49,9 ms | 14,5 ms |
| Suche ohne Treffer „Überall“ (Lese-Verbindung) | 103,5 ms | 26,2 ms |
| `messages` „Überall“ ohne Treffer | 120 ms | 44 ms |
| `messages` Alle Eingänge | 88,5 ms | 40 ms |

Was Android nach jeder Aktion abfragte (`perf::measure_refresh_parts`): Startseite 36 ms, ganze Liste 37 ms
(plus Übergabe und Sortieren von 5.000 Zeilen in Kotlin), Seitenleiste 8 ms, Rest unter 6 ms. Jetzt: Startseite nur,
wenn sie sichtbar ist; Liste in Teilen (300, 900, 2.700, 5.000 beim Scrollen, `messages_first` 300 Zeilen ≈ 9 ms),
Reiterzahlen über `list_counts`. Mails öffnen in einem vorgewärmten WebView (`MailWebPool.kt`).
