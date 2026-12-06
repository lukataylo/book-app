import XCTest

/// Smoke tests for the core loop: find a summary, read it, listen to it,
/// speed-read it, restyle it. One test per surface so a failure names the
/// broken screen.
@MainActor
final class CoreFlowTests: XCTestCase {

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-uitesting"]
        app.launch()
        return app
    }

    /// Search tab → book detail. Deterministic (shelf cards can sit off-screen).
    private func openBookDetail(_ app: XCUIApplication) {
        // Search has its own tab; results are full-width cards.
        let searchTab = app.tabBars.buttons["Search"]
        XCTAssert(searchTab.waitForExistence(timeout: 15), "Search tab didn't render")
        searchTab.tap()
        let searchField = app.searchFields.firstMatch
        XCTAssert(searchField.waitForExistence(timeout: 10), "Search field didn't render")
        searchField.tap()
        searchField.typeText("Atomic Habits")
        let result = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "The Big Ideas in Atomic Habits")
        ).firstMatch
        XCTAssert(result.waitForExistence(timeout: 20), "Search didn't surface the seeded catalog title")
        result.tap()
    }

    private func openReader(_ app: XCUIApplication) {
        openBookDetail(app)
        let readingCTA = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "reading")
        ).firstMatch
        XCTAssert(readingCTA.waitForExistence(timeout: 6), "Book detail didn't render its reading CTA")
        readingCTA.tap()
        XCTAssert(app.buttons["reader.mode.read"].waitForExistence(timeout: 6), "Reader didn't open")
    }

    func testTabsAreSummariesRemixesSettingsAndSearch() {
        let app = launch()
        let tabBar = app.tabBars.firstMatch
        XCTAssert(tabBar.waitForExistence(timeout: 15), "Tab bar didn't render")
        for name in ["Summaries", "Remixes", "Settings", "Search"] {
            XCTAssert(tabBar.buttons[name].exists, "\(name) tab missing")
        }
        XCTAssertEqual(tabBar.buttons.count, 4, "Unexpected tabs: \(tabBar.buttons.allElementsBoundByIndex.map(\.label))")

        tabBar.buttons["Remixes"].tap()
        XCTAssert(app.staticTexts["Nothing remixed yet"].waitForExistence(timeout: 5), "Remixes empty state missing")
        app.buttons["Browse summaries"].tap()
        XCTAssert(app.staticTexts["Summaries"].waitForExistence(timeout: 5), "Browse didn't return to Summaries")

        tabBar.buttons["Settings"].tap()
        XCTAssert(app.navigationBars["Settings"].waitForExistence(timeout: 5), "Settings didn't open")
    }

    func testReaderSwitchesBetweenReadSpeedAndListen() {
        let app = launch()
        openReader(app)

        app.buttons["reader.mode.speed"].tap()
        let speedPlay = app.buttons["reader.speed.playPause"]
        XCTAssert(speedPlay.waitForExistence(timeout: 4), "Speed mode didn't show its transport")
        speedPlay.tap()   // start
        speedPlay.tap()   // pause

        app.buttons["reader.mode.listen"].tap()
        XCTAssert(app.buttons["reader.listen.playPause"].waitForExistence(timeout: 4),
                  "Listen mode didn't show its transport")
        app.buttons["reader.listen.next"].tap()
        app.buttons["reader.listen.previous"].tap()
        app.buttons["reader.listen.rate"].tap()
        XCTAssert(app.buttons["Pause narration"].waitForExistence(timeout: 3),
                  "Narration stopped after skip / rate change")

        app.buttons["reader.mode.read"].tap()
        XCTAssertFalse(app.buttons["reader.listen.playPause"].waitForExistence(timeout: 1.5),
                       "Listen transport still visible in Read mode")
    }

    func testListenSheetOffersTheNeuralVoice() {
        let app = launch()
        openReader(app)
        app.buttons["reader.mode.listen"].tap()

        let voiceSettings = app.buttons["reader.listen.voiceSettings"]
        XCTAssert(voiceSettings.waitForExistence(timeout: 4), "Voice settings button missing")
        voiceSettings.tap()

        XCTAssert(app.navigationBars["Listen"].waitForExistence(timeout: 5), "Listen sheet didn't open")
        // Fresh install: the download offer. (If a previous run installed
        // the model, the toggle is shown instead.)
        let download = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Download neural voice")
        ).firstMatch
        let toggle = app.switches["Use neural voice"]
        XCTAssert(download.waitForExistence(timeout: 5) || toggle.exists,
                  "Listen sheet doesn't offer the neural voice")
        XCTAssert(app.staticTexts["System voice"].exists || app.staticTexts["SYSTEM VOICE"].exists,
                  "System voice section missing")

        app.buttons["Done"].tap()
        XCTAssert(app.buttons["reader.listen.playPause"].waitForExistence(timeout: 4))
    }

    func testRemixOpensFromBookDetail() {
        let app = launch()
        openBookDetail(app)
        let remix = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "Remix this book")
        ).firstMatch
        XCTAssert(remix.waitForExistence(timeout: 6), "Book page has no remix row")
        if !remix.isHittable { app.swipeUp() }
        remix.tap()
        XCTAssert(app.navigationBars["Remix"].waitForExistence(timeout: 6), "Remix studio didn't open")
    }

    func testBookPageListenButtonStartsNarration() {
        let app = launch()
        openBookDetail(app)
        let listen = app.buttons["Listen"]
        XCTAssert(listen.waitForExistence(timeout: 6), "Book page has no Listen button")
        listen.tap()
        XCTAssert(app.buttons["Pause narration"].waitForExistence(timeout: 10),
                  "Opening in Listen mode didn't start narration")
    }

    /// Walks the main screens and saves a screenshot of each when
    /// `SCREENSHOT_DIR` is set. Doubles as an end-to-end navigation check.
    func testScreenshotTour() {
        let app = launch()
        let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"]
        func shot(_ name: String) {
            guard let dir else { return }
            let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
        }
        let tabBar = app.tabBars.firstMatch
        XCTAssert(tabBar.waitForExistence(timeout: 15))
        XCTAssert(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "The Big Ideas in")).firstMatch
            .waitForExistence(timeout: 30), "Shelves never filled")
        shot("01-summaries")
        app.swipeUp()
        shot("02-summaries-scrolled")

        tabBar.buttons["Remixes"].tap()
        XCTAssert(app.staticTexts["Remixes"].waitForExistence(timeout: 5))
        shot("03-remixes")

        tabBar.buttons["Search"].tap()
        XCTAssert(app.staticTexts["Browse shelves"].waitForExistence(timeout: 5)
                  || app.staticTexts["BROWSE SHELVES"].exists)
        shot("04-search")

        tabBar.buttons["Settings"].tap()
        XCTAssert(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        shot("05-settings")

        openBookDetail(app)
        XCTAssert(app.buttons["Listen"].waitForExistence(timeout: 6))
        shot("06-book")
        app.swipeUp()
        shot("07-book-scrolled")
        app.swipeDown()

        app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "reading")).firstMatch.tap()
        XCTAssert(app.buttons["reader.mode.read"].waitForExistence(timeout: 8))
        shot("08-reader")
        app.buttons["reader.mode.listen"].tap()
        XCTAssert(app.buttons["reader.listen.playPause"].waitForExistence(timeout: 5))
        shot("09-listen")
        app.buttons["reader.listen.voiceSettings"].tap()
        XCTAssert(app.navigationBars["Listen"].waitForExistence(timeout: 5))
        shot("10-listen-sheet")
        app.buttons["Done"].tap()
        app.buttons["reader.mode.speed"].tap()
        XCTAssert(app.buttons["reader.speed.playPause"].waitForExistence(timeout: 5))
        shot("11-speed")
    }
}
