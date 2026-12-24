import XCTest

/// Pictures and a recording for the Tango Mike portfolio page, on a sample library of public-domain books
/// (showcase/Books, drawn scans). No Claude key, so nothing is sent. Run by .github/workflows/showcase-media.yml.
final class ShowcaseTests: XCTestCase {
    let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = true
        app.launchArguments = ["-tipsShown", "(firstPage,scannedPages,chooseVoice)", "-appearance", "light"]
        app.launch()
        sleep(5)
    }

    private func save(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func scroll(up: Bool = true) {
        let a = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.7 : 0.35))
        let b = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.35 : 0.7))
        a.press(forDuration: 0.05, thenDragTo: b, withVelocity: 280, thenHoldForDuration: 0.1)
        sleep(1)
    }

    /// Taps the first match that can be reached, scrolling to look for it.
    @discardableResult
    private func tap(_ text: String, exact: Bool = true, tries: Int = 4) -> Bool {
        let p = NSPredicate(format: exact ? "label == %@" : "label CONTAINS[c] %@", text)
        for i in 0...tries {
            for q in [app.buttons, app.staticTexts, app.otherElements] {
                let hits = q.matching(p).allElementsBoundByIndex
                if let e = hits.first(where: { $0.exists && $0.isHittable }) { e.tap(); sleep(2); return true }
            }
            if i < tries { scroll() }
        }
        save("missing-\(text.prefix(20))")
        return false
    }

    func testPictures() {
        save("home")
        app.tabBars.buttons["Library"].tap(); sleep(2); save("library")
        app.tabBars.buttons["Notes"].tap(); sleep(2); save("notes")
        app.tabBars.buttons["You"].tap(); sleep(2); save("you")
        app.tabBars.buttons["Home"].tap(); sleep(1)
        if tap("Read", tries: 1) {
            save("reader")
            print(app.debugDescription)
        }
    }

    func testBook() {
        app.open(URL(string: "tolstoy://book/374EA2E6-0BED-5A5D-9980-CCFF7B16A382")!)
        sleep(4); save("book-1")
        scroll(); save("book-2"); scroll(); save("book-3"); scroll(); save("book-4")
        if tap("Talks", exact: false, tries: 1) { sleep(1); save("chat") }
    }

    func testPrinted() {
        if tap("Read", tries: 1) {
            sleep(1)
            for name in ["More", "Reading options", "Options"] where app.buttons[name].firstMatch.exists { app.buttons[name].firstMatch.tap(); break }
            sleep(1); save("reader-menu")
            if tap("The printed pages", tries: 0) { sleep(3); save("printed") }
        }
    }

    /// The recorded walk: an unread scan is read on the phone with Apple's Vision, for real, then opened.
    func testTour() {
        sleep(1)
        app.open(URL(string: "tolstoy://book/E6D92AF6-6364-551F-890C-E4255216E649")!)
        sleep(4); save("scan-before")
        if tap("Read on iPhone, free") {
            sleep(14); save("scan-after")
            scroll(up: false)
            if tap("Read", tries: 1) { sleep(3); save("scan-text"); scroll(); sleep(2) }
        }
    }
}
