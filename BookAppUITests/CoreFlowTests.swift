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

    /// Library → search → book detail. Same deterministic route as
    /// `ReaderListenFlowTests` (shelf cards can sit off-screen).
    private func openBookDetail(_ app: XCUIApplication) {
        let searchField = app.textFields.firstMatch
        XCTAssert(searchField.waitForExistence(timeout: 15), "Library search field didn't render")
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

    func testAppHasOnlyLibraryAndSettingsTabs() {
        let app = launch()
        let tabBar = app.tabBars.firstMatch
        XCTAssert(tabBar.waitForExistence(timeout: 15), "Tab bar didn't render")
        XCTAssert(tabBar.buttons["Library"].exists)
        XCTAssert(tabBar.buttons["Settings"].exists)
        XCTAssertEqual(tabBar.buttons.count, 2, "Unexpected tabs: \(tabBar.buttons.allElementsBoundByIndex.map(\.label))")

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

    func testRestyleOpensFromBookDetail() {
        let app = launch()
        openBookDetail(app)
        let restyle = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "Restyle")
        ).firstMatch
        XCTAssert(restyle.waitForExistence(timeout: 6), "Book detail has no Restyle row")
        restyle.tap()
        XCTAssert(app.navigationBars["Transform"].waitForExistence(timeout: 6), "Restyle studio didn't open")

        // Removed features must not be reachable from the book page.
        for gone in ["Remember", "Key learnings", "Action plan", "Cards"] {
            XCTAssertFalse(app.buttons[gone].exists, "\(gone) is still on screen")
        }
    }
}
