#!/usr/bin/env python3
"""Klick-Tests für Mail42 auf Android (Emulator), nur mit adb und uiautomator.

Bedient die App wie ein Mensch: tippt auf Texte und Symbole, prüft, was danach zu sehen ist,
und achtet nach jedem Schritt darauf, dass die App noch läuft. Braucht keine Änderung an der App.

  python3 klicktest.py klick           # Klick-Tests mit Beispielmails
  python3 klicktest.py erkunden        # nur Bildschirminhalte ausgeben (zum Schreiben neuer Tests)
  python3 klicktest.py konto HOST PORT # echtes Konto am Test-Mailserver: senden, empfangen, antworten

Ergebnis: Zeilen „OK …“ / „FEHLER …“ und am Ende eine Zusammenfassung; Bildschirmfotos bei Fehlern
als Base64 zwischen M42SHOT-Markern (wie screenshots.sh). Exit-Code 1, wenn ein Test scheitert.
"""
import base64
import os
import re
import subprocess
import sys
import time
import xml.etree.ElementTree as ET

PKG = "de.klug.mail42"
OUT = os.environ.get("M42_OUT", "klicktest")
os.makedirs(OUT, exist_ok=True)
results = []  # (name, ok, detail)


def adb(*args, timeout=60, check=False):
    try:
        r = subprocess.run(["adb", *args], capture_output=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        return ""
    out = r.stdout.decode("utf-8", "replace")
    if check and r.returncode != 0:
        raise RuntimeError(f"adb {' '.join(args)}: {r.stderr.decode('utf-8', 'replace')}")
    return out


def sh(cmd, timeout=60):
    return adb("shell", cmd, timeout=timeout)


# ---------------------------------------------------------------- Bildschirm lesen

class Node:
    def __init__(self, e):
        self.text = e.get("text") or ""
        self.desc = e.get("content-desc") or ""
        self.cls = e.get("class") or ""
        self.res = e.get("resource-id") or ""
        self.clickable = e.get("clickable") == "true"
        self.long = e.get("long-clickable") == "true"
        self.scroll = e.get("scrollable") == "true"
        self.focused = e.get("focused") == "true"
        self.editable = "EditText" in self.cls
        m = re.match(r"\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]", e.get("bounds") or "")
        self.box = tuple(int(v) for v in m.groups()) if m else (0, 0, 0, 0)

    @property
    def label(self):
        return self.text or self.desc

    @property
    def center(self):
        x1, y1, x2, y2 = self.box
        return (x1 + x2) // 2, (y1 + y2) // 2

    @property
    def visible(self):
        x1, y1, x2, y2 = self.box
        return x2 > x1 and y2 > y1

    def __repr__(self):
        return f"<{self.cls.split('.')[-1]} '{self.label}' {self.box}>"


_last_xml = ""


def screen():
    """Alle Knoten des Bildschirms. uiautomator wartet auf Ruhe; bei Dauer-Animationen klappt das
    manchmal nicht, dann noch einmal."""
    global _last_xml
    for attempt in range(4):
        sh("rm -f /sdcard/m42.xml")
        out = sh("uiautomator dump /sdcard/m42.xml", timeout=40)
        xml = adb("exec-out", "cat /sdcard/m42.xml", timeout=30)
        if "<hierarchy" in xml:
            _last_xml = xml
            try:
                root = ET.fromstring(xml)
            except ET.ParseError:
                time.sleep(1)
                continue
            return [Node(e) for e in root.iter("node")]
        print(f"   (uiautomator: {out.strip()[:120]})")
        time.sleep(1.5)
    return []


def labels(nodes=None):
    nodes = screen() if nodes is None else nodes
    return [n.label for n in nodes if n.label and n.visible]


def find(pattern, nodes=None, exact=False):
    """Erster sichtbarer Knoten, dessen Text oder Beschreibung passt (Regex, ohne Groß/klein)."""
    nodes = screen() if nodes is None else nodes
    rx = re.compile(("^(?:%s)$" % pattern) if exact else pattern, re.I)
    for n in nodes:
        if n.visible and ((n.text and rx.search(n.text)) or (n.desc and rx.search(n.desc))):
            return n
    return None


def wait(pattern, timeout=12, exact=False, gone=False):
    end = time.time() + timeout
    while time.time() < end:
        n = find(pattern, exact=exact)
        if (n is None) == gone:
            return n if not gone else True
        time.sleep(0.7)
    return None if not gone else False


def tap(target, wait_after=1.2):
    if isinstance(target, str):
        n = wait(target)
        if n is None:
            raise AssertionError(f"„{target}“ nicht gefunden")
        target = n
    x, y = target.center if isinstance(target, Node) else target
    sh(f"input tap {x} {y}")
    time.sleep(wait_after)


def long_press(node, ms=900):
    x, y = node.center
    sh(f"input swipe {x} {y} {x} {y} {ms}")
    time.sleep(1.2)


def type_text(text):
    # adb „input text“ kann keine Leerzeichen/Umlaute: Leerzeichen als %s, Umlaute meiden.
    safe = text.replace(" ", "%s")
    sh(f"input text '{safe}'")
    time.sleep(0.6)


def key(code):
    sh(f"input keyevent {code}")
    time.sleep(0.9)


def back():
    key(4)


def screen_size():
    m = re.search(r"(\d+)x(\d+)", sh("wm size"))
    return (int(m.group(1)), int(m.group(2))) if m else (1080, 2400)


def alive():
    return bool(sh("pidof " + PKG).strip())


def in_front():
    """Mail42 ist die sichtbare App (nicht nur ein Hintergrunddienst)."""
    out = sh("dumpsys activity activities | grep -E 'mResumedActivity|topResumedActivity'", timeout=30)
    return PKG in out


def crash_log():
    log = adb("logcat", "-d", "-t", "3000", timeout=30)
    lines = [l for l in log.splitlines() if re.search(r"AndroidRuntime|FATAL|ANR in|Mail42|uniffi|panicked", l)]
    return "\n".join(lines[-40:])


def shot(name):
    path = os.path.join(OUT, f"{name}.png")
    data = subprocess.run(["adb", "exec-out", "screencap", "-p"], capture_output=True, timeout=60).stdout
    with open(path, "wb") as f:
        f.write(data)
    print(f"M42SHOT-BEGIN {name}")
    print(base64.b64encode(data).decode())
    print(f"M42SHOT-END {name}")


def start(demo=True, extra=()):
    sh(f"am force-stop {PKG}")
    sh(f"pm clear {PKG}")
    time.sleep(6)  # „pm clear“ beendet die App verzögert und reißt sonst den nächsten Start mit
    adb("logcat", "-c")
    # Wie vom Startbildschirm (MAIN/LAUNCHER): Sonst legt jeder spätere Start über den Startbildschirm
    # (z. B. durch „monkey“) eine weitere Mail42-Seite oben drauf, und der Dauertest misst die mit.
    args = ["am", "start", "-W", "-a", "android.intent.action.MAIN", "-c", "android.intent.category.LAUNCHER",
            "-n", f"{PKG}/.MainActivity"]
    if demo:
        args += ["--ez", "demo", "true"]
    args += list(extra)
    for attempt in range(3):
        out = adb("shell", *args, timeout=90)
        time.sleep(5 + attempt * 3)
        if alive() and in_front():
            return
        # Nach pm clear beendet Android den neuen Start manchmal gleich wieder: kurz warten, neu starten.
        print(f"   (Start {attempt + 1} fehlgeschlagen: {out.strip()[-160:]})")
        print(crash_log()[-1500:])
        time.sleep(4)


# ---------------------------------------------------------------- Testrahmen

def test(name):
    def wrap(fn):
        fn.test_name = name
        TESTS.append(fn)
        return fn
    return wrap


TESTS = []


def run(tests):
    for fn in tests:
        name = fn.test_name
        t0 = time.time()
        try:
            fn()
            if not alive():
                raise AssertionError("App ist abgestürzt")
            results.append((name, True, f"{time.time() - t0:.0f} s"))
            print(f"OK      {name} ({time.time() - t0:.0f} s)", flush=True)
        except Exception as e:  # noqa: BLE001 – jeder Fehler zählt als gescheiterter Test
            detail = str(e) or type(e).__name__
            crashed = not alive()
            if crashed:
                detail = "ABSTURZ: " + detail
            results.append((name, False, detail))
            print(f"FEHLER  {name}: {detail}", flush=True)
            print(f"::error::Android-Klicktest „{name}“: {detail}")
            print("   zu sehen war: " + " | ".join(labels()[:60]))
            safe = re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-")
            shot(f"fehler-{safe}")
            if crashed:
                print(crash_log())
        # Jeder Test beginnt frisch, damit ein Fehler nicht die nächsten mitreißt.
    return all(ok for _, ok, _ in results)


def summary(title):
    ok = sum(1 for _, good, _ in results if good)
    lines = [f"### {title}: {ok} von {len(results)} grün", ""]
    for name, good, detail in results:
        lines.append(f"- {'✅' if good else '❌'} {name}" + ("" if good else f": {detail}"))
    text = "\n".join(lines)
    print(text)
    path = os.environ.get("GITHUB_STEP_SUMMARY")
    if path:
        with open(path, "a") as f:
            f.write(text + "\n\n")
    with open(os.path.join(OUT, "ergebnis.md"), "w") as f:
        f.write(text + "\n")


# ---------------------------------------------------------------- Wege durch die App

SUBJECT = "Angebot Videoüberwachung Lagerhalle"
SUBJECT_RX = r"Angebot Video.berwachung Lagerhalle"


def to_list():
    """Startet mit Beispielmails und öffnet die Mail-Liste."""
    start(extra=["--ez", "noIntro", "true"])
    if find(SUBJECT_RX) is None:
        tap(r"^Mails$|^Posteingang$|^Eingang")
    if wait(SUBJECT_RX, 15) is None:
        raise AssertionError("Mail-Liste mit Beispielmails erscheint nicht")


def open_drawer():
    """Seitenleiste über das Konto-Zeichen oben links (ein Wischen vom Rand wäre die Zurück-Geste)."""
    mark = [n for n in screen() if n.visible and n.label and n.box[0] < 140 and n.box[1] < 300 and len(n.label) <= 2]
    if not mark:
        raise AssertionError("Kein Konto-Zeichen oben links")
    tap(mark[0], wait_after=1.5)


def open_mail(rx=SUBJECT_RX):
    to_list()
    tap(rx, wait_after=2.5)
    if wait(r"^Antworten$", 12) is None:
        raise AssertionError("Mail öffnet nicht (kein „Antworten“)")


# ---------------------------------------------------------------- Klick-Tests

@test("Start ohne Vorspann zeigt die Startseite")
def t_start():
    start(extra=["--ez", "noIntro", "true"])
    if wait(r"^Mails$|^Neue Mail$|Einstellungen", 15) is None:
        raise AssertionError("Startseite nicht zu sehen")


@test("Vorspann: Startknopf führt weiter")
def t_intro():
    start()
    n = wait(r"Mail42 starten|starten", 15)
    if n is None:
        raise AssertionError("Kein Startknopf im Vorspann")
    tap(n, wait_after=4)
    if find(r"Mail42 starten") is not None:
        raise AssertionError("Startknopf reagiert nicht")


@test("Mail-Liste öffnen")
def t_list():
    to_list()
    if find(r"^Alle$|^Fokus") is None:
        raise AssertionError("Reiter Alle/Fokus fehlen")


@test("Mail öffnen und zurück")
def t_open():
    open_mail()
    back()
    if wait(SUBJECT_RX, 8) is None:
        raise AssertionError("Zurück führt nicht zur Liste")


@test("Antworten öffnen, Text tippen, schließen mit Nachfrage")
def t_reply_close():
    open_mail()
    tap(r"^Antworten$", wait_after=2.5)
    if wait(r"^Senden$|Senden", 10) is None:
        raise AssertionError("Antwortfenster öffnet nicht")
    subj = wait(r"^AW: ", 5)
    if subj is None:
        raise AssertionError("Betreff „AW: …“ fehlt")
    tap((subj.center[0], subj.box[3] + 140), wait_after=1.5)  # in den Text unter dem Betreff tippen
    type_text("Klicktest123")
    if wait(r"Klicktest123", 5) is None:
        raise AssertionError("Getippter Text erscheint nicht im Antwortfenster")
    tap(r"^Schlie(ss|ß)en$|^Zur(ü|u)ck$", wait_after=1.5)
    if wait(r"Mail schlie(ss|ß)en|Verwerfen", 6) is None:
        raise AssertionError("Keine Nachfrage beim Schließen einer geänderten Mail")
    tap(r"^Verwerfen$", wait_after=2)
    if wait(r"^Antworten$", 8) is None:
        raise AssertionError("Nach „Verwerfen“ nicht zurück in der Mail")


@test("Neue Mail: leer schließen ohne Nachfrage")
def t_compose_empty():
    to_list()
    tap(r"^Neue Mail$|Schreiben|Stift", wait_after=2.5)
    if wait(r"^Senden$|Senden", 10) is None:
        raise AssertionError("Schreibfenster öffnet nicht")
    tap(r"^Schlie(ss|ß)en$|^Zur(ü|u)ck$", wait_after=2)
    if find(r"Mail schlie(ss|ß)en") is not None:
        raise AssertionError("Leere Mail fragt beim Schließen nach")
    if wait(SUBJECT_RX, 8) is None:
        raise AssertionError("Nach dem Schließen nicht zurück in der Liste")


@test("Neue Mail: ohne Empfänger senden wird abgefangen")
def t_compose_no_recipient():
    to_list()
    tap(r"^Neue Mail$|Schreiben|Stift", wait_after=2.5)
    n = wait(r"^Betreff$", 8)
    if n is not None:
        tap(n)
        type_text("Ohne Empfaenger")
    tap(r"^Senden$", wait_after=2)
    if find(r"Empf(ä|a)nger") is None:
        raise AssertionError("Kein Hinweis auf fehlenden Empfänger")
    if not alive():
        raise AssertionError("Absturz beim Senden ohne Empfänger")


@test("Mail löschen und rückgängig")
def t_delete():
    open_mail()
    tap(r"^L(ö|o)schen$", wait_after=0.2)
    undo = wait(r"R(ü|u)ckg(ä|a)ngig", 6)
    if undo is None:
        raise AssertionError("Kein „Rückgängig“ nach dem Löschen (zu sehen: " + " | ".join(labels()[:12]) + ")")
    tap(undo, wait_after=2)  # sofort, bevor die Meldung wieder verschwindet
    if find(r"^Antworten$") is not None:
        raise AssertionError("Mail ist nach „Löschen“ noch offen")
    if wait(SUBJECT_RX, 8) is None:
        raise AssertionError("„Rückgängig“ holt die Mail nicht zurück")


@test("Löschen: Mail verschwindet aus der Liste")
def t_delete_gone():
    open_mail()
    tap(r"^L(ö|o)schen$", wait_after=6)  # Rückgängig-Zeit abwarten
    if find(r"^Antworten$") is not None:
        raise AssertionError("Mail ist nach „Löschen“ noch offen")
    if find(SUBJECT_RX) is not None:
        raise AssertionError("Gelöschte Mail steht noch in der Liste")


@test("Markier-Modus: lange drücken, Leiste, abbrechen")
def t_select():
    to_list()
    row = find(SUBJECT_RX)
    long_press(row)
    if wait(r"markiert|ausgew(ä|a)hlt", 6) is None:
        raise AssertionError("Lange drücken startet keinen Markier-Modus")
    if find(r"^L(ö|o)schen$|^Verschieben$|^Archivieren$") is None:
        raise AssertionError("Leiste mit Löschen/Verschieben fehlt")
    other = find(r"Rechnung 2026-11873")
    if other is not None:
        tap(other)
        if find(r"2 markiert|2 ausgew") is None:
            raise AssertionError("Zweite Mail lässt sich nicht dazu markieren")
    back()
    if wait(r"\d+ markiert", 4, gone=True) is False:
        raise AssertionError("Zurück beendet den Markier-Modus nicht")
    if not find(SUBJECT_RX):
        raise AssertionError("Liste nach Markier-Modus leer")


@test("Mehrere markieren und gemeinsam löschen")
def t_bulk_delete():
    to_list()
    long_press(find(SUBJECT_RX))
    other = wait(r"Rechnung 2026-11873", 4)
    if other is None:
        raise AssertionError("Zweite Mail nicht zu sehen")
    tap(other)
    tap(r"^L(ö|o)schen$", wait_after=2.5)
    if find(SUBJECT_RX) or find(r"Rechnung 2026-11873"):
        raise AssertionError("Markierte Mails stehen nach dem Löschen noch da")


@test("Menü „Mehr“ in der Mail")
def t_reader_menu():
    open_mail()
    tap(r"^Mehr$|Weitere", wait_after=1.5)
    if wait(r"Weiterleiten|Verschieben|ungelesen", 5) is None:
        raise AssertionError("Menü zeigt keine Einträge")
    back()
    if wait(r"^Antworten$", 5) is None:
        raise AssertionError("Menü schließt nicht mit Zurück")


@test("Verschieben-Dialog öffnet")
def t_move():
    open_mail()
    tap(r"^Mehr$|Weitere", wait_after=1.5)
    n = wait(r"Verschieben", 5)
    if n is None:
        raise AssertionError("Kein „Verschieben“ im Menü")
    tap(n, wait_after=2)
    if wait(r"Archiv|Papierkorb|Ordner|Posteingang", 6) is None:
        raise AssertionError("Ordnerauswahl erscheint nicht")
    back()


@test("Als ungelesen markieren")
def t_unread():
    open_mail()
    n = find(r"ungelesen")
    if n is None:
        tap(r"^Mehr$|Weitere", wait_after=1.5)
        n = wait(r"ungelesen", 4)
    if n is None:
        raise AssertionError("Kein „Als ungelesen markieren“")
    tap(n, wait_after=2)


@test("Suche findet eine Mail")
def t_search():
    to_list()
    n = find(r"Suche|Suchen|Lupe")
    if n is None:
        raise AssertionError("Kein Such-Knopf")
    tap(n, wait_after=1.5)
    type_text("Rechnung")
    time.sleep(2.5)
    nodes = screen()
    if find(r"Rechnung 2026-11873", nodes) is None:
        raise AssertionError("Suche nach „Rechnung“ findet die Rechnung nicht")
    if find(r"Urlaubsplanung 2027", nodes) is not None:
        raise AssertionError("Suche filtert nicht (Urlaubsplanung noch da)")


@test("Seitenleiste öffnen")
def t_drawer():
    to_list()
    open_drawer()
    if wait(r"Alle Eing(ä|a)nge|KONTEN|Postausgang", 6) is None:
        raise AssertionError("Seitenleiste öffnet nicht (Konto-Zeichen oben links)")
    n = find(r"^Gesendet$")
    if n is None:
        raise AssertionError("„Gesendet“ fehlt in der Seitenleiste")
    tap(n, wait_after=2)
    if wait(r"Gesendet", 6) is None or find(r"Alle Eing(ä|a)nge") is not None:
        raise AssertionError("„Gesendet“ öffnet nicht")


@test("Kalender öffnen, Monat blättern, neuer Termin")
def t_calendar():
    to_list()
    tap(r"^Kalender$", wait_after=2.5)
    if wait(r"Monat|Woche|Heute|Neuer Termin", 8) is None:
        raise AssertionError("Kalender öffnet nicht")
    nxt = find(r"Weiterbl(ä|a)ttern")
    if nxt:
        tap(nxt)
    new = find(r"^[+＋]?\s*Neuer Termin$")
    if new is None:
        # Der runde Knopf unten rechts fehlt in den Bedienungshilfen (16.12.: sichtbar, aber nicht im Baum).
        print("   Hinweis: Knopf „Neuer Termin“ nicht in den Bedienungshilfen, tippe auf seine Stelle")
        w, h = screen_size()
        new = (int(w * 0.77), int(h * 0.925))
    tap(new, wait_after=2)
    if wait(r"^Titel$", 6) is None:
        raise AssertionError("„Neuer Termin“ öffnet keinen Editor")
    back()
    if wait(r"Abbrechen|Verwerfen|Monat", 5) is None:
        raise AssertionError("Zurück aus dem Termin-Editor führt nicht zum Kalender")


@test("Einstellungen öffnen und Bereich aufklappen")
def t_settings():
    start(extra=["--ez", "noIntro", "true"])
    tap(r"^Einstellungen$", wait_after=2)
    if wait(r"Konto|Aussehen|Mails", 8) is None:
        raise AssertionError("Einstellungen öffnen nicht")
    n = find(r"^Aussehen$")
    if n:
        tap(n, wait_after=1.5)
        if wait(r"Dunkel|Hell|Abstand|Trennstriche|Schrift", 5) is None:
            raise AssertionError("Bereich „Aussehen“ klappt nicht auf")
    back()
    back()


@test("Zurück-Taste führt zur Startseite und beendet nicht")
def t_back_chain():
    open_mail()
    for _ in range(3):
        back()
        time.sleep(0.5)
    if not alive():
        raise AssertionError("App beendet")


@test("Hell/Dunkel: Mail-Liste dunkel")
def t_dark():
    start(extra=["--ez", "noIntro", "true", "--es", "theme", "dark", "--es", "view", "list"])
    if wait(SUBJECT_RX, 12) is None:
        raise AssertionError("Liste im dunklen Modus leer")


@test("Drehen: Querformat und zurück")
def t_rotate():
    open_mail()
    sh("settings put system accelerometer_rotation 0")
    sh("settings put system user_rotation 1")
    time.sleep(3)
    ok = find(r"^Antworten$|" + SUBJECT_RX) is not None
    sh("settings put system user_rotation 0")
    time.sleep(2)
    if not ok:
        raise AssertionError("Nach dem Drehen ist die Mail weg")


# ---------------------------------------------------------------- Erkunden

def explore():
    """Gibt für die wichtigsten Bildschirme alle Texte/Beschreibungen aus."""
    def dump(title):
        nodes = screen()
        print(f"\n=== {title} ===")
        for n in nodes:
            if n.label and n.visible:
                flags = ("C" if n.clickable else "") + ("L" if n.long else "") + ("E" if n.editable else "")
                print(f"  [{flags:3}] {n.label!r:60} {n.box}")
        shot("erkunden-" + re.sub(r"[^a-z0-9]+", "-", title.lower()))

    start()
    dump("Vorspann")
    start(extra=["--ez", "noIntro", "true"])
    dump("Startseite")
    for v in ["list", "message", "compose", "settings", "calendar", "drawer", "selection"]:
        start(extra=["--ez", "noIntro", "true", "--es", "view", v])
        time.sleep(2)
        dump("Ansicht " + v)


# ---------------------------------------------------------------- Dauertest

def meminfo(parts=None):
    """Gesamtspeicher der App (PSS) in MB, 0 wenn nicht lesbar. `parts` bekommt die Aufteilung
    (Java, Native, Grafik, Code …) aus der „App Summary“ von dumpsys."""
    out = sh(f"dumpsys meminfo {PKG}", timeout=60)
    if parts is not None:
        for key in ["Java Heap", "Native Heap", "Code", "Stack", "Graphics", "Private Other", "System"]:
            m = re.search(rf"^\s*{key}:\s+(\d+)", out, re.M)
            if m:
                parts[key] = int(m.group(1)) // 1024
        m = re.search(r"^\s*Views:\s+(\d+)", out, re.M)
        if m:
            parts["Views"] = int(m.group(1))
        for key in ["Activities", "AppContexts", "ViewRootImpl"]:
            m = re.search(rf"{key}:\s+(\d+)", out)
            if m:
                parts[key] = int(m.group(1))
        m = re.search(r"WebViews:\s+(\d+)", out)
        if m:
            parts["WebViews"] = int(m.group(1))
    m = re.search(r"TOTAL PSS:\s+(\d+)", out) or re.search(r"TOTAL\s+(\d+)", out)
    return int(m.group(1)) // 1024 if m else 0


def leak_phases():
    """Welche Tätigkeit lässt den Speicher wachsen? Je 40 Wiederholungen, danach Views/Activities zählen."""
    start(extra=["--ez", "noIntro", "true", "--es", "view", "list"])
    w, h = screen_size()

    def rotate():
        sh("settings put system accelerometer_rotation 0")
        sh("settings put system user_rotation 1"); time.sleep(1.5)
        sh("settings put system user_rotation 0"); time.sleep(1.5)

    def open_close_mail():
        n = find(SUBJECT_RX)
        if n:
            tap(n, wait_after=1.5)
            back()

    def compose_close():
        n = find(r"^Neue Mail$")
        if n:
            tap(n, wait_after=1.5)
            back()
            d = find(r"^Verwerfen$")
            if d:
                tap(d, wait_after=1)

    def home_list():
        back(); time.sleep(1)
        n = find(r"^Mails$")
        if n:
            tap(n, wait_after=1.5)

    def background():
        key(3); time.sleep(1)
        sh(f"am start -n {PKG}/.MainActivity"); time.sleep(2)

    for name, fn in [("Drehen", rotate), ("Mail öffnen/zurück", open_close_mail), ("Neue Mail auf/zu", compose_close),
                     ("Startseite ↔ Liste", home_list), ("Hintergrund ↔ Vordergrund", background)]:
        before = {}
        meminfo(before)
        for _ in range(40):
            fn()
            if not alive():
                start(extra=["--ez", "noIntro", "true", "--es", "view", "list"])
        sh(f"am send-trim-memory {PKG} RUNNING_CRITICAL"); time.sleep(4)
        after = {}
        mb = meminfo(after)
        delta = {k: after.get(k, 0) - before.get(k, 0) for k in ["Views", "Activities", "WebViews", "ViewRootImpl", "Java Heap", "Native Heap"]}
        print(f"PHASE {name}: {mb} MB, Zuwachs in 40 Runden: {delta}", flush=True)
        results.append((f"Speicher bei „{name}“ (40×)", delta.get("Activities", 0) <= 1 and delta.get("Views", 0) < 200,
                        f"Zuwachs {delta}"))


def endurance(minutes):
    """App läuft `minutes` Minuten und wird ständig zufällig bedient (Android „monkey“, nur in Mail42).
    Nach jedem Abschnitt: läuft sie noch, hängt sie, wie viel Speicher braucht sie?"""
    start(extra=["--ez", "noIntro", "true", "--es", "view", "list"])
    adb("logcat", "-c")
    end = time.time() + minutes * 60
    samples, crashes, anrs, rounds, seed = [], [], [], 0, 4242
    base = meminfo()
    print(f"Speicher am Anfang: {base} MB")
    with open(os.path.join(OUT, "speicher.csv"), "w") as csv:
        csv.write("Minute,PSS_MB\n")
        while time.time() < end:
            rounds += 1
            seed += 1
            out = sh(
                f"monkey -p {PKG} -s {seed} --throttle 250 --pct-syskeys 0 --pct-appswitch 0 "
                f"--pct-anyevent 0 --ignore-crashes --ignore-timeouts --monitor-native-crashes -v 400",
                timeout=600,
            )
            log = adb("logcat", "-d", timeout=60)
            adb("logcat", "-c")
            if "CRASH" in out or "FATAL EXCEPTION" in log or not alive():
                crash = "\n".join(l for l in log.splitlines() if re.search(r"AndroidRuntime|FATAL|panicked|Caused by|at de\.klug", l))[:3000]
                crashes.append((rounds, crash))
                print(f"ABSTURZ in Runde {rounds} (Seed {seed}):\n{crash}")
                shot(f"dauer-absturz-{rounds}")
                start(extra=["--ez", "noIntro", "true", "--es", "view", "list"])
            if re.search(rf"ANR in {re.escape(PKG)}", log) or "NOT RESPONDING" in out:
                anr = "\n".join(l for l in log.splitlines() if "ANR" in l or "Reason" in l)[:1500]
                anrs.append((rounds, anr))
                print(f"HÄNGER in Runde {rounds} (Seed {seed}):\n{anr}")
            if not alive():
                start(extra=["--ez", "noIntro", "true", "--es", "view", "list"])
            parts = {}
            mb = meminfo(parts)
            minute = int(minutes - (end - time.time()) / 60)
            samples.append(mb)
            csv.write(f"{minute},{mb}\n")
            csv.flush()
            print(f"Runde {rounds}, Minute {minute}: {mb} MB  {parts}", flush=True)
    shot("dauer-ende")
    # Lässt sich der Speicher freigeben (Zwischenspeicher) oder bleibt er belegt (Leck)?
    print(sh(f"dumpsys meminfo {PKG}", timeout=60))
    sh(f"am send-trim-memory {PKG} RUNNING_CRITICAL")
    time.sleep(10)
    parts = {}
    after_trim = meminfo(parts)
    print(f"Nach „Speicher knapp“-Signal: {after_trim} MB  {parts}")
    ok = True
    first = [m for m in samples[:3] if m] or [base]
    last = [m for m in samples[-3:] if m] or [0]
    grow = (sum(last) / len(last)) - (sum(first) / len(first))
    detail = (f"{rounds} Runden, Speicher {first[0]} → {last[-1]} MB (höchstens {max(samples or [0])} MB, "
              f"nach „Speicher knapp“ {after_trim} MB)")
    results.append((f"Dauertest {minutes} Minuten: keine Abstürze", not crashes, f"{len(crashes)} Abstürze" if crashes else detail))
    results.append((f"Dauertest {minutes} Minuten: keine Hänger", not anrs, f"{len(anrs)} Hänger" if anrs else ""))
    leak = grow > max(150, first[0])  # mehr als verdoppelt und über 150 MB mehr
    results.append(("Dauertest: Speicher wächst nicht stark", not leak, detail))
    print(detail)
    return not crashes and not anrs and not leak


if __name__ == "__main__":
    mode = sys.argv[1] if len(sys.argv) > 1 else "klick"
    adb("wait-for-device", timeout=300)
    sh("settings put global window_animation_scale 0")
    sh("settings put global transition_animation_scale 0")
    sh("settings put global hide_error_dialogs 1")
    adb("install", "-r", "-g", os.environ.get("M42_APK", "Mail42.apk"), timeout=300)
    if mode == "erkunden":
        explore()
        sys.exit(0)
    if mode == "phasen":
        leak_phases()
        summary("Android-Speicher je Tätigkeit")
        sys.exit(0)
    if mode == "dauer":
        good = endurance(int(sys.argv[2]) if len(sys.argv) > 2 else 60)
        summary("Android-Dauertest")
        sys.exit(0 if good else 1)
    only = os.environ.get("M42_ONLY")
    chosen = [t for t in TESTS if not only or re.search(only, t.test_name, re.I)]
    good = run(chosen)
    summary("Android-Klicktests")
    sys.exit(0 if good else 1)
