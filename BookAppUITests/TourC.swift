import XCTest

/// Screenshot tour of the reader (Read / Speed / Listen, its sheets, every
/// page theme, bold word starts) and Settings. Saves a PNG per screen when
/// `SCREENSHOT_DIR` is set; doubles as a navigation check.
@MainActor
final class TourC: XCTestCase {

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
    }

    private var dir: String? { ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] }

    private func shot(_ name: String) {
        guard let dir else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-uitesting"]
        app.launch()
        return app
    }

    private func openReader(_ app: XCUIApplication) {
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
        let readingCTA = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "reading")
        ).firstMatch
        XCTAssert(readingCTA.waitForExistence(timeout: 6), "Book detail didn't render its reading CTA")
        readingCTA.tap()
        XCTAssert(app.buttons["reader.mode.read"].waitForExistence(timeout: 8), "Reader didn't open")
    }

    /// Small drag in the page so text sits under both edge fades.
    private func nudgePage(_ app: XCUIApplication, by dy: CGFloat = -0.22) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55 + dy))
        start.press(forDuration: 0.05, thenDragTo: end)
        sleep(1)
    }

    private func openReaderSettings(_ app: XCUIApplication) {
        app.buttons["Reader settings"].tap()
        XCTAssert(app.navigationBars["Reading style"].waitForExistence(timeout: 5), "Reading style sheet didn't open")
    }

    private func setTheme(_ app: XCUIApplication, _ theme: String) {
        openReaderSettings(app)
        app.buttons["reader.settings.theme.\(theme)"].tap()
        app.buttons["Done"].tap()
        sleep(1)
    }

    private func setBionic(_ app: XCUIApplication, on: Bool) {
        openReaderSettings(app)
        let toggle = app.switches["reader.settings.bionic"]
        XCTAssert(toggle.waitForExistence(timeout: 4), "Bold word starts toggle missing")
        if !toggle.isHittable { app.swipeUp() }
        if (toggle.value as? String == "1") != on {
            let knob = toggle.switches.firstMatch
            if knob.exists { knob.tap() } else {
                toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
            }
        }
        XCTAssertEqual(toggle.value as? String, on ? "1" : "0", "Bold word starts didn't toggle")
        app.buttons["Done"].tap()
        sleep(1)
    }

    func testSettingsTour() {
        let app = launch()
        let tabBar = app.tabBars.firstMatch
        XCTAssert(tabBar.waitForExistence(timeout: 15))
        tabBar.buttons["Settings"].tap()
        XCTAssert(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        shot("01-settings")
        app.swipeUp()
        shot("02-settings-2")
        app.swipeUp()
        shot("03-settings-3")
        app.swipeUp()
        shot("04-settings-4")
        app.swipeDown(); app.swipeDown(); app.swipeDown()

        app.buttons["settings.readingStyle"].tap()
        XCTAssert(app.navigationBars["Reading style"].waitForExistence(timeout: 5), "Reading style didn't open from Settings")
        shot("05-settings-reading-style")
        app.buttons["Done"].tap()

        app.buttons["settings.listen"].tap()
        XCTAssert(app.navigationBars["Listen"].waitForExistence(timeout: 5), "Listen settings didn't open from Settings")
        shot("06-settings-listen")
        app.buttons["Done"].tap()
        XCTAssert(app.navigationBars["Settings"].waitForExistence(timeout: 5))
    }

    func testReaderTour() {
        let app = launch()
        openReader(app)
        setTheme(app, "light")
        shot("10-reader-top")
        nudgePage(app)
        shot("11-reader")

        openReaderSettings(app)
        shot("12-reading-style-sheet")
        app.swipeUp()
        shot("13-reading-style-sheet-2")
        app.swipeUp()
        shot("14-reading-style-sheet-3")
        app.buttons["Done"].tap()

        setBionic(app, on: true)
        shot("15-bionic-light")
        for theme in ["sepia", "dark", "black"] {
            setTheme(app, theme)
            shot("16-bionic-\(theme)")
        }
        setBionic(app, on: false)
        shot("17-black")
        setTheme(app, "sepia")
        shot("18-sepia")
        setTheme(app, "light")

        app.buttons["Hide controls"].tap()
        sleep(1)
        shot("19-chrome-hidden")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssert(app.buttons["reader.mode.read"].waitForExistence(timeout: 4), "Tapping the page didn't bring the controls back")

        app.buttons["Chapters"].tap()
        XCTAssert(app.navigationBars["Chapters"].waitForExistence(timeout: 5), "Chapters didn't open")
        shot("20-chapters")
        app.buttons["Done"].tap()

        app.buttons["reader.mode.listen"].tap()
        XCTAssert(app.buttons["reader.listen.playPause"].waitForExistence(timeout: 5))
        sleep(3)
        shot("21-listen")
        app.buttons["reader.listen.voiceSettings"].tap()
        XCTAssert(app.navigationBars["Listen"].waitForExistence(timeout: 5))
        shot("22-listen-sheet")
        app.swipeUp()
        shot("23-listen-sheet-2")
        app.swipeUp()
        shot("24-listen-sheet-3")
        app.buttons["Done"].tap()

        app.buttons["reader.mode.speed"].tap()
        XCTAssert(app.buttons["reader.speed.playPause"].waitForExistence(timeout: 5))
        sleep(2)
        shot("25-speed")
        app.buttons["reader.speed.playPause"].tap()

        setTheme(app, "dark")
        shot("26-speed-dark")
        app.buttons["reader.mode.listen"].tap()
        sleep(3)
        shot("27-listen-dark")
        app.buttons["reader.mode.read"].tap()
        setTheme(app, "light")
    }
}
