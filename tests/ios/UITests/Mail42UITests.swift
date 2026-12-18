import XCTest
import ObjectiveC

/// Mail42 hat Dauer-Animationen (Funke, Nebel, Umlaufbahn). XCUITest wartet vor jedem Schritt, bis die
/// App „ruhig“ ist, und hängt dann bei jedem Tippen bis zur Zeitgrenze. Das Warten wird hier (nur im
/// Test, nicht in der App) abgeschaltet; die Tests warten stattdessen gezielt auf Elemente.
private let skipQuiescence: Void = {
    guard let cls = NSClassFromString("XCUIApplicationProcess") else { return }
    let one: @convention(block) (AnyObject, Bool) -> Void = { _, _ in }
    let two: @convention(block) (AnyObject, Bool, Bool) -> Void = { _, _, _ in }
    for (name, block) in [("waitForQuiescenceIncludingAnimationsIdle:", one as Any),
                          ("waitForQuiescenceIncludingAnimationsIdle:isPreEvent:", two as Any)] {
        let sel = NSSelectorFromString(name)
        guard let m = class_getInstanceMethod(cls, sel) else { continue }
        method_setImplementation(m, imp_implementationWithBlock(block))
    }
}()

/// Klick-Tests der iPhone-App mit Beispielmails (nächtlich, siehe tests/README.md).
/// Bedient die App wie ein Mensch und prüft nach jedem Schritt, dass sie noch läuft.
final class Mail42UITests: XCTestCase {
    let subject = "Angebot Videoüberwachung Lagerhalle"
    var app: XCUIApplication!

    override func setUp() {
        _ = skipQuiescence
        continueAfterFailure = false
    }

    override func tearDown() {
        if let app, app.state != .runningForeground {
            XCTFail("App läuft nicht mehr (abgestürzt?)")
        }
        if (testRun?.totalFailureCount ?? 0) > 0, let app {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "Fehler \(name)"
            shot.lifetime = .keepAlways
            add(shot)
            print("ZU SEHEN: " + visibleLabels().prefix(60).joined(separator: " | "))
        }
    }

    // MARK: Hilfen

    func launch(_ args: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["--demo", "--no-intro"] + args
        app.launch()
        sleep(2)
    }

    /// Erstes Element, dessen Beschriftung zum Muster passt (regulärer Ausdruck, ohne Groß/klein).
    func el(_ pattern: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label MATCHES[c] %@", ".*(\(pattern)).*")).firstMatch
    }

    func exact(_ label: String) -> XCUIElement {
        let q = app.descendants(matching: .any).matching(NSPredicate(format: "label ==[c] %@", label))
        let b = q.matching(NSPredicate(format: "elementType == %d", XCUIElement.ElementType.button.rawValue)).firstMatch
        return b.exists ? b : q.firstMatch
    }

    @discardableResult
    func see(_ pattern: String, _ timeout: TimeInterval = 10, _ why: String) -> XCUIElement {
        let e = el(pattern)
        XCTAssertTrue(e.waitForExistence(timeout: timeout), why)
        return e
    }

    func gone(_ pattern: String, _ timeout: TimeInterval = 4) -> Bool {
        let e = el(pattern)
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if !e.exists { return true }
            usleep(300_000)
        }
        return !e.exists
    }

    func tapLabel(_ label: String, _ timeout: TimeInterval = 8) {
        let e = exact(label)
        XCTAssertTrue(e.waitForExistence(timeout: timeout), "„\(label)“ nicht gefunden")
        e.tap()
    }

    func alive() { XCTAssertEqual(app.state, .runningForeground, "App ist abgestürzt") }

    func visibleLabels() -> [String] {
        guard let app else { return [] }
        // Aus der Textform des Baums: Einzelabfragen je Element scheitern, wenn sich die Ansicht gerade ändert.
        let text = app.debugDescription
        let re = try! NSRegularExpression(pattern: "label: '([^']+)'")
        return re.matches(in: text, range: NSRange(text.startIndex..., in: text)).prefix(400).compactMap {
            Range($0.range(at: 1), in: text).map { String(text[$0]) }
        }
    }

    func toList() {
        launch(["--view=list"])
        see("Angebot Video", 20, "Mail-Liste mit Beispielmails erscheint nicht")
    }

    func openMail() {
        toList()
        el("Angebot Videoüberwachung Lagerhalle").tap()
        see("^Antworten$", 10, "Mail öffnet nicht (kein „Antworten“)")
    }

    // MARK: Tests

    func test01_StartseiteErscheint() {
        launch()
        see("Neue Mail|Mails|Einstellungen", 20, "Startseite nicht zu sehen")
        alive()
    }

    func test02_VorspannStartknopf() {
        app = XCUIApplication()
        app.launchArguments = ["--demo"]
        app.launch()
        let start = see("Mail42 starten", 20, "Kein Startknopf im Vorspann")
        // Der Knopf nimmt Tippen erst an, wenn der Vorspann durch ist (gut 6 s, so gewollt).
        sleep(8)
        start.tap()
        see("Neue Mail", 20, "Nach „Mail42 starten“ erscheint die Startseite nicht")
        alive()
    }

    func test03_MailOeffnenUndZurueck() {
        openMail()
        tapLabel("Zurück")
        see("Angebot Video", 8, "Zurück führt nicht zur Liste")
        alive()
    }

    func test04_AntwortenSchliessenFragtNach() {
        openMail()
        el("^Antworten$").tap()
        see("Senden", 10, "Antwortfenster öffnet nicht")
        // In den Textbereich tippen (Schreibfeld ist eine Webansicht), dann schreiben.
        // Den Betreff ergänzen (der Text darunter ist eine Webansicht, deren Fokus XCUITest nicht kennt).
        let subjectField = app.textFields.matching(NSPredicate(format: "value BEGINSWITH[c] 'AW'")).firstMatch
        let field = subjectField.waitForExistence(timeout: 4) ? subjectField : app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 4), "Kein Eingabefeld im Antwortfenster")
        field.tap()
        sleep(1)
        field.typeText(" Klicktest")
        tapLabel("Schließen")
        see("Verwerfen", 6, "Keine Nachfrage beim Schließen einer geänderten Mail")
        el("^Verwerfen$").tap()
        see("^Antworten$", 8, "Nach „Verwerfen“ nicht zurück in der Mail")
        alive()
    }

    func test05_NeueMailLeerSchliessen() {
        toList()
        tapLabel("Neue Mail")
        see("Senden", 10, "Schreibfenster öffnet nicht")
        tapLabel("Schließen")
        XCTAssertFalse(el("Mail schließen").waitForExistence(timeout: 2), "Leere Mail fragt beim Schließen nach")
        see("Angebot Video", 8, "Nach dem Schließen nicht zurück in der Liste")
        alive()
    }

    func test06_SendenOhneEmpfaenger() {
        toList()
        tapLabel("Neue Mail")
        see("Senden", 10, "Schreibfenster öffnet nicht")
        // Ohne Empfänger ist „Senden“ gesperrt (so gewollt).
        XCTAssertFalse(exact("Senden").isEnabled, "„Senden“ geht ohne Empfänger")
        alive()
    }

    func test07_LoeschenUndRueckgaengig() {
        openMail()
        tapLabel("Löschen")
        XCTAssertTrue(gone("^Antworten$", 6), "Mail ist nach „Löschen“ noch offen")
        let undo = see("Rückgängig", 6, "Kein „Rückgängig“ nach dem Löschen")
        undo.tap()
        sleep(2)
        // Nach dem Löschen zeigt die App manchmal gleich die nächste Mail: dann zurück zur Liste.
        let back = exact("Zurück")
        if back.exists { back.tap() }
        see("Angebot Video", 8, "„Rückgängig“ holt die Mail nicht zurück")
        alive()
    }

    func test08_MarkierModus() {
        toList()
        el("Angebot Videoüberwachung Lagerhalle").press(forDuration: 1.0)
        see("markiert", 6, "Lange drücken startet keinen Markier-Modus")
        el("Rechnung 2026-11873").tap()
        see("2 markiert", 4, "Zweite Mail lässt sich nicht dazu markieren")
        alive()
    }

    func test99_MehrereLoeschen() {
        toList()
        el("Angebot Videoüberwachung Lagerhalle").press(forDuration: 1.0)
        see("markiert", 6, "Kein Markier-Modus")
        el("Rechnung 2026-11873").tap()
        let trash = app.buttons.matching(NSPredicate(format: "label IN %@", ["Löschen", "Trash"])).firstMatch
        XCTAssertTrue(trash.waitForExistence(timeout: 6), "Kein „Löschen“ in der Leiste")
        trash.tap()
        XCTAssertTrue(gone("Rechnung 2026-11873", 6), "Markierte Mails stehen nach dem Löschen noch da")
        alive()
    }

    func test10_MenueMehrInDerMail() {
        openMail()
        // Das „···“-Menü hat keine eigene Beschriftung; das System nennt es „More“ bzw. „Mehr“.
        let more = app.buttons.matching(NSPredicate(format: "label IN %@", ["Mehr", "More", "Weitere"])).firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 6), "„···“-Menü nicht gefunden")
        more.tap()
        see("Verschieben|ungelesen|Anheften", 6, "Menü zeigt keine Einträge")
        alive()
    }

    func test11_Suche() {
        toList()
        tapLabel("Suchen")
        app.typeText("Rechnung")
        see("Rechnung 2026-11873", 8, "Suche findet die Rechnung nicht")
        XCTAssertTrue(gone("Urlaubsplanung 2027", 6), "Suche filtert nicht")
        alive()
    }

    func test12_Ordner() {
        toList()
        let ordner = exact("Ordner")
        if ordner.waitForExistence(timeout: 4) { ordner.tap() } else { tapLabel("Konto wählen") }
        see("Alle Eingänge|KONTEN|Konten|Postausgang", 6, "Ordner/Konten öffnen nicht")
        alive()
    }

    func test13_Kalender() {
        toList()
        tapLabel("Kalender")
        see("Monat|Woche|Heute|Neuer Termin", 10, "Kalender öffnet nicht")
        let next = exact("Weiterblättern")
        if next.exists { next.tap() }
        alive()
    }

    func test14_Einstellungen() {
        launch()
        tapLabel("Einstellungen", 15)
        see("Konto|Aussehen|Mails", 8, "Einstellungen öffnen nicht")
        let look = exact("Aussehen")
        if look.exists {
            look.tap()
            see("Dunkel|Hell|Abstand|Trennstriche|Schrift", 6, "Bereich „Aussehen“ klappt nicht auf")
        }
        alive()
    }

    func test15_DunklerModus() {
        launch(["--view=list", "--theme=dark"])
        see("Angebot Video", 20, "Liste im dunklen Modus leer")
        alive()
    }
}
