import XCTest

/// Bedient die App wie ein Nutzer und legt Bildschirmfotos ab
final class PhotobookUITests: XCTestCase {
    private var App: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = .landscapeLeft }
        App = XCUIApplication()
        App.launchArguments = ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        // Zwei Simulatoren tauschen Fotobücher über einen Ordner des Testrechners aus, der iCloud ersetzt
        if name.contains("testSync") { App.launchArguments += ["-SyncFolder", "/tmp/photobook-sync"] }
        App.launch()
    }

    private func Shot(_ Name: String) {
        let Picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        Picture.name = Name
        Picture.lifetime = .keepAlways
        add(Picture)
    }

    private func El(_ Id: String) -> XCUIElement { App.descendants(matching: .any).matching(identifier: Id).firstMatch }

    /// Zieht ein Foto auf die Seite. Langsame Testrechner brauchen längeres Halten, daher mehrere Versuche.
    private func DragPhoto(_ PhotoId: String) {
        for (Attempt, Hold) in [1.2, 2.5, 4.0].enumerated() {
            El(PhotoId).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: Hold, thenDragTo: PageCenter, withVelocity: .slow, thenHoldForDuration: 1.5)
            if El("PagePhoto").waitForExistence(timeout: 12) {
                print("ZIEHEN \(PhotoId): Versuch \(Attempt + 1) erfolgreich")
                return
            }
            print("ZIEHEN \(PhotoId): Versuch \(Attempt + 1) ohne Erfolg")
        }
        XCTFail("Ziehen von \(PhotoId) gescheitert")
        El(PhotoId).tap()
        _ = El("PagePhoto").waitForExistence(timeout: 30)
    }

    private func NewBook(_ Format: String) {
        El("NewBook").tap()
        let Choice = App.buttons[Format].firstMatch
        XCTAssertTrue(Choice.waitForExistence(timeout: 30))
        sleep(1)
        Shot("format-\(Format)")
        Choice.tap()
    }

    private var PageCenter: XCUICoordinate { App.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.47, dy: 0.45)) }

    func testCreateBook() {
        XCTAssertTrue(El("NewBook").waitForExistence(timeout: 60))
        Shot("01-leer")
        NewBook("Hochformat")

        let Springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let Alert = Springboard.alerts.firstMatch
        // Auf langsamen Testrechnern erscheint die Zugriffsfrage erst spät
        for _ in 0..<20 where !El("Photo0").exists {
            if Alert.waitForExistence(timeout: 5) {
                Shot("02-zugriff")
                Alert.buttons.element(boundBy: 1).tap()
                break
            }
        }
        XCTAssertTrue(El("Photo0").waitForExistence(timeout: 90))
        sleep(5)
        Shot("03-neues-buch")

        // Titelseite: Foto ziehen, Titel schreiben
        DragPhoto("Photo0")
        El("PageText").tap()
        El("PageText").typeText("Unser Sommer 2026")
        sleep(2)
        Shot("04-titelseite-tastatur")

        // Neue Seite, Foto ziehen, Kommentar
        El("AddPage").tap()
        sleep(2)
        Shot("05-leere-seite")
        XCTAssertFalse(El("PagePhoto").exists)
        DragPhoto("Photo1")
        El("PageText").tap()
        let Comment = "Das ist ein längerer Kommentar zu diesem Foto. Er läuft über mehrere Zeilen, damit man prüfen kann, ob der Umbruch im Editor und im fertigen PDF übereinstimmt.\nNeue Zeile mit äöüß."
        El("PageText").typeText(Comment)
        sleep(2)
        XCTAssertEqual(El("PageText").value as? String, Comment, "Kein Zeichen darf verloren gehen")
        // Zweite Probe mit viel Text
        let More = String(repeating: " Der schnelle braune Fuchs springt über den faulen Hund.", count: 5)
        El("PageText").typeText(More)
        sleep(2)
        XCTAssertEqual(El("PageText").value as? String, Comment + More, "Kein Zeichen darf verloren gehen")
        sleep(2)
        Shot("06-seite-tastatur")

        // Antippen legt weitere Seiten an
        El("Photo2").tap()
        sleep(3)
        El("Photo3").tap()
        sleep(6)
        XCTAssertTrue(El("Page3").exists, "Antippen legt neue Seiten an")
        Shot("07-antippen")

        // Reihenfolge ändern
        App.buttons["Seite nach oben"].tap()
        sleep(2)
        Shot("08-verschoben")
        El("Page3").press(forDuration: 1.2, thenDragTo: El("Page1"), withVelocity: .slow, thenHoldForDuration: 1)
        sleep(2)
        Shot("09-gezogen")
        El("Page1").tap()
        sleep(4)
        Shot("10-seite2")

        // PDF
        El("CreatePdf").tap()
        XCTAssertTrue(App.buttons["Teilen"].waitForExistence(timeout: 60))
        sleep(3)
        Shot("11-pdf")
        App.buttons["Teilen"].firstMatch.tap()
        sleep(4)
        Shot("12-teilen")
    }

    /// Läuft nach testCreateBook: Ist das Buch nach einem Neustart noch da und bearbeitbar?
    func testReopenBook() {
        let Edit = App.buttons["Bearbeiten"].firstMatch
        XCTAssertTrue(Edit.waitForExistence(timeout: 60))
        sleep(2)
        Shot("20-startseite")
        Edit.tap()
        XCTAssertTrue(El("Page3").waitForExistence(timeout: 60))
        XCTAssertEqual(El("PageText").value as? String, "Unser Sommer 2026")
        El("Page2").tap()
        sleep(3)
        App.buttons["Seite löschen"].tap()
        XCTAssertTrue(App.alerts.firstMatch.waitForExistence(timeout: 20))
        Shot("21-seite-loeschen")
        App.alerts.firstMatch.buttons["Löschen"].tap()
        sleep(2)
        XCTAssertFalse(El("Page3").exists)
        XCUIDevice.shared.orientation = .portrait
        sleep(3)
        Shot("22-hochkant")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        App.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(App.buttons["Löschen"].firstMatch.waitForExistence(timeout: 60))
        App.buttons["Löschen"].firstMatch.tap()
        XCTAssertTrue(App.alerts.firstMatch.waitForExistence(timeout: 20))
        App.alerts.firstMatch.buttons["Löschen"].tap()
        sleep(2)
        XCTAssertFalse(App.buttons["Bearbeiten"].exists)
        Shot("23-geloescht")
    }

    /// iPad: Fotobuch anlegen und in den gemeinsamen Ordner geben
    func testSyncSend() {
        XCTAssertTrue(El("NewBook").waitForExistence(timeout: 60))
        NewBook("Hochformat")
        XCTAssertTrue(El("Photo1").waitForExistence(timeout: 90))
        El("PageText").tap()
        El("PageText").typeText("Vom iPad")
        El("AddPage").tap()
        sleep(1)
        El("Photo1").tap()
        XCTAssertTrue(El("PagePhoto").waitForExistence(timeout: 60))
        sleep(6)
        App.navigationBars.buttons.element(boundBy: 0).tap()
        sleep(5)
        Shot("50-abgleich-ipad")
        XCTAssertTrue((El("CloudMenu").value as? String ?? "").hasPrefix("Abgeglichen"))
    }

    /// iPhone: Fotobuch vom iPad erscheint, wird ergänzt und wieder gelöscht
    func testSyncReceive() {
        let Row = App.buttons.matching(NSPredicate(format: "label CONTAINS 'Vom iPad'")).firstMatch
        XCTAssertTrue(Row.waitForExistence(timeout: 60), "Fotobuch vom iPad erscheint")
        sleep(3)
        Shot("51-abgleich-iphone")
        Row.tap()
        sleep(3)
        App.swipeLeft()
        sleep(3)
        XCTAssertTrue(El("PagePhoto").exists)
        El("PageText").tap()
        El("PageText").typeText("Ergänzt auf dem iPhone")
        App.buttons["Fertig"].firstMatch.tap()
        sleep(4)
        Shot("52-abgleich-iphone-text")
        App.navigationBars.buttons.element(boundBy: 0).tap()
        sleep(4)
        El("CloudMenu").tap()
        sleep(2)
        Shot("53-abgleich-menue")
    }

    /// iPhone: Aufnahme (im Simulator ein Beispielbild), Text, Auswahl aus der Mediathek, Übersicht, PDF
    func testPhone() {
        XCTAssertTrue(El("NewBook").waitForExistence(timeout: 60))
        El("NewBook").tap()
        XCTAssertTrue(El("TakePhoto").waitForExistence(timeout: 30))
        sleep(2)
        Shot("40-iphone-neu")
        El("PageText").tap()
        El("PageText").typeText("Baustelle Nord")
        sleep(1)
        XCTAssertEqual(El("PageText").value as? String, "Baustelle Nord")
        App.buttons["Fertig"].firstMatch.tap()
        sleep(1)

        App.buttons["Neue Seite"].firstMatch.tap()
        sleep(2)
        El("TakePhoto").tap()
        let Alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if Alert.waitForExistence(timeout: 10) {
            Shot("41-iphone-standort")
            Alert.buttons.element(boundBy: 1).tap()
        }
        XCTAssertTrue(El("PagePhoto").waitForExistence(timeout: 60), "Aufnahme erscheint")
        sleep(6)
        El("PageText").tap()
        let Comment = "Riss an der Nordwand, etwa zwei Meter lang. Der Putz ist an mehreren Stellen abgeplatzt."
        El("PageText").typeText(Comment)
        sleep(2)
        XCTAssertEqual(El("PageText").value as? String, Comment, "Kein Zeichen darf verloren gehen")
        Shot("42-iphone-tastatur")
        App.buttons["Fertig"].firstMatch.tap()
        sleep(2)
        Shot("43-iphone-aufnahme")

        // Mehrere Fotos aus der Mediathek
        El("PickPhotos").tap()
        let Photos = App.images.matching(NSPredicate(format: "identifier == 'PXGGridLayout-Info'"))
        XCTAssertTrue(Photos.firstMatch.waitForExistence(timeout: 60), "Mediathek erscheint")
        sleep(3)
        Shot("44-iphone-mediathek")
        for Index in [1, 2] {
            Photos.element(boundBy: Index).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            sleep(1)
        }
        sleep(1)
        let Add = App.buttons.matching(NSPredicate(format: "label IN {'Hinzufügen', 'Fertig', 'Add', 'Done'}")).firstMatch
        if Add.waitForExistence(timeout: 5) && Add.isHittable {
            Add.tap()
        } else {
            // Häkchen oben rechts in der Auswahlansicht
            App.coordinate(withNormalizedOffset: CGVector(dx: 0.905, dy: 0.17)).tap()
        }
        sleep(12)
        Shot("45-iphone-gewaehlt")
        XCTAssertEqual(El("PageNumber").label, "Seite 3 von 4")
        App.swipeLeft()
        sleep(3)
        XCTAssertEqual(El("PageNumber").label, "Seite 4 von 4")
        Shot("46-iphone-gewischt")
        App.buttons["Seitenübersicht"].firstMatch.tap()
        XCTAssertTrue(El("Row3").waitForExistence(timeout: 20))
        sleep(2)
        Shot("47-iphone-uebersicht")
        El("Row1").tap()
        sleep(2)
        XCTAssertEqual(El("PageNumber").label, "Seite 2 von 4")
        App.buttons["PDF erstellen"].firstMatch.tap()
        XCTAssertTrue(App.buttons["Schließen"].waitForExistence(timeout: 60))
        sleep(5)
        Shot("48-iphone-pdf")
        App.buttons["Schließen"].firstMatch.tap()
        sleep(2)
        App.navigationBars.buttons.element(boundBy: 0).tap()
        sleep(3)
        Shot("49-iphone-startseite")
    }

    /// Hochformat randlos: Foto über die ganze Breite, Kommentar im Rest der Seite
    func testFullBook() {
        XCTAssertTrue(El("NewBook").waitForExistence(timeout: 60))
        NewBook("Hochformat randlos")
        XCTAssertTrue(El("Photo4").waitForExistence(timeout: 90))
        sleep(4)
        Shot("60-randlos-leer")
        El("Photo3").tap()
        XCTAssertTrue(El("PagePhoto").waitForExistence(timeout: 60))
        El("PageText").tap()
        El("PageText").typeText("Randlos")
        let Comment = "Ein Kommentar unter dem randlosen Foto. Er ist lang genug, um auch unter einem hochkant aufgenommenen Foto zwei Zeilen zu füllen."
        for Index in [3, 1, 2, 0] {
            El("AddPage").tap()
            sleep(2)
            El("Photo\(Index)").tap()
            XCTAssertTrue(El("PagePhoto").waitForExistence(timeout: 60))
            sleep(5)
            El("PageText").tap()
            El("PageText").typeText(Comment)
            sleep(2)
            XCTAssertEqual(El("PageText").value as? String, Comment, "Kein Zeichen darf verloren gehen")
            Shot("61-randlos-foto\(Index)")
        }
        El("CreatePdf").tap()
        XCTAssertTrue(App.buttons["Teilen"].waitForExistence(timeout: 60))
        sleep(4)
        Shot("62-randlos-pdf")
        App.buttons["Schließen"].firstMatch.tap()
        // Zweites Buch: Titelseite mit hochkant aufgenommenem Foto
        sleep(2)
        App.navigationBars.buttons.element(boundBy: 0).tap()
        sleep(2)
        NewBook("Hochformat randlos")
        XCTAssertTrue(El("Photo2").waitForExistence(timeout: 60))
        El("Photo2").tap()
        XCTAssertTrue(El("PagePhoto").waitForExistence(timeout: 60))
        El("PageText").tap()
        El("PageText").typeText("Hafen")
        sleep(5)
        Shot("63-randlos-titel-hoch")
        El("CreatePdf").tap()
        XCTAssertTrue(App.buttons["Teilen"].waitForExistence(timeout: 60))
        sleep(4)
    }

    /// Querformat: große Fotos, Infozeile auf dem Foto, kein Kommentar
    func testLandscapeBook() {
        XCTAssertTrue(El("NewBook").waitForExistence(timeout: 60))
        NewBook("Querformat")
        XCTAssertTrue(El("Photo4").waitForExistence(timeout: 90))
        sleep(4)
        Shot("30-quer-leer")
        El("Photo3").tap()
        XCTAssertTrue(El("PagePhoto").waitForExistence(timeout: 60))
        El("PageText").tap()
        El("PageText").typeText("Große Bilder")
        sleep(2)
        XCTAssertEqual(El("PageText").value as? String, "Große Bilder")
        Shot("31-quer-titel-tastatur")
        for Index in [3, 1, 2, 0, 4] {
            El("AddPage").tap()
            sleep(2)
            XCTAssertFalse(El("PageText").exists, "Im Querformat gibt es keinen Kommentar")
            El("Photo\(Index)").tap()
            XCTAssertTrue(El("PagePhoto").waitForExistence(timeout: 60))
            sleep(5)
            Shot("32-quer-foto\(Index)")
        }
        El("CreatePdf").tap()
        XCTAssertTrue(App.buttons["Teilen"].waitForExistence(timeout: 60))
        sleep(4)
        Shot("33-quer-pdf")
        App.buttons["Schließen"].firstMatch.tap()
        sleep(2)
        App.navigationBars.buttons.element(boundBy: 0).tap()
        sleep(3)
        Shot("34-quer-startseite")
    }
}
