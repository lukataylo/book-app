import XCTest

/// Screenshot tour of the book page, the Remix studio and onboarding.
/// Saves a PNG per screen when `SCREENSHOT_DIR` is set; doubles as a
/// navigation check for those three surfaces.
@MainActor
final class TourB: XCTestCase {

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
    }

    private var dir: String? { ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] }
    private var suffix: String { ProcessInfo.processInfo.environment["SHOT_SUFFIX"] ?? "" }

    private func shot(_ name: String) {
        guard let dir else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name)\(suffix).png")
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
    }

    private func openBook(_ app: XCUIApplication, query: String, label: String) {
        let searchTab = app.tabBars.buttons["Search"]
        XCTAssert(searchTab.waitForExistence(timeout: 20), "Search tab didn't render")
        searchTab.tap()
        let field = app.searchFields.firstMatch
        XCTAssert(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(query)
        let result = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", label)).firstMatch
        XCTAssert(result.waitForExistence(timeout: 30), "Search didn't surface \(label)")
        result.tap()
        XCTAssert(app.buttons["Listen"].waitForExistence(timeout: 8), "Book page didn't open")
    }

    func testBookPageAndRemixStudio() {
        let app = XCUIApplication()
        app.launchArguments += ["-uitesting"]
        app.launch()

        openBook(app, query: "Atomic Habits", label: "The Big Ideas in Atomic Habits")
        sleep(1)
        shot("01-book")
        app.buttons["Quick take · 3 min"].firstMatch.tap()
        sleep(1)
        shot("02-book-quick-take")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Full summary")).firstMatch.tap()
        app.swipeUp()
        sleep(1)
        shot("03-book-scrolled")

        let remix = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Remix this book")).firstMatch
        XCTAssert(remix.waitForExistence(timeout: 6), "Book page has no remix row")
        remix.tap()
        XCTAssert(app.navigationBars["Remix"].waitForExistence(timeout: 6), "Remix studio didn't open")
        sleep(2)
        shot("04-remix-shorter")
        app.swipeUp()
        sleep(1)
        shot("05-remix-shorter-scrolled")
        app.swipeDown()

        let longer = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Longer")).firstMatch
        XCTAssert(longer.waitForExistence(timeout: 4), "Longer option missing")
        longer.tap()
        sleep(1)
        shot("06-remix-longer")

        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Another voice")).firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Leave out")).firstMatch.tap()
        sleep(1)
        shot("07-remix-all-top")
        // A short drag, so the voice card sits clear of the bars.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.32)))
        sleep(1)
        let voice = app.buttons["Spare and literary"]
        XCTAssert(voice.waitForExistence(timeout: 3), "Voice suggestions missing")
        voice.tap()
        sleep(1)
        shot("08-remix-all-middle")
        app.swipeUp()
        let theme = app.buttons["identity change"]
        if theme.waitForExistence(timeout: 3) { theme.tap() }
        sleep(1)
        shot("09-remix-all-chosen")
        app.swipeUp()
        let details = app.buttons["Details"]
        if details.waitForExistence(timeout: 3) { details.tap() }
        app.swipeUp()
        sleep(1)
        shot("10-remix-estimate")

        // A long title, to see how the page copes.
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        let field = app.searchFields.firstMatch
        if field.waitForExistence(timeout: 5) {
            field.tap()
            if app.buttons["Clear text"].exists { app.buttons["Clear text"].tap() }
            field.typeText("Nearly Everything")
            let long = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Nearly Everything")).firstMatch
            if long.waitForExistence(timeout: 20) {
                long.tap()
                if app.buttons["Listen"].waitForExistence(timeout: 8) {
                    sleep(1)
                    shot("11-book-long-title")
                }
            }
        }
    }

    /// Opens a book, reads a little, and comes back — the page should then
    /// show real progress.
    func testBookPageAfterReading() {
        let app = XCUIApplication()
        app.launchArguments += ["-uitesting"]
        app.launch()
        openBook(app, query: "Deep Work", label: "The Big Ideas in Deep Work")
        app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "reading")).firstMatch.tap()
        XCTAssert(app.buttons["reader.mode.read"].waitForExistence(timeout: 8), "Reader didn't open")
        for _ in 0..<4 { app.swipeUp() }
        sleep(2)
        // The reader hides its chrome while scrolling; a tap brings it back.
        if !app.navigationBars.buttons.firstMatch.isHittable { app.tap() }
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssert(app.buttons["Listen"].waitForExistence(timeout: 8), "Didn't return to the book page")
        sleep(1)
        shot("12-book-in-progress")
    }

    /// Onboarding only shows on a fresh install launched without `-uitesting`.
    func testOnboarding() {
        let app = XCUIApplication()
        app.launchArguments += ["-Onboarding.completed-v1", "NO"]
        app.launch()
        let next = app.buttons["Continue"]
        guard next.waitForExistence(timeout: 15) else {
            XCTFail("Onboarding didn't show")
            return
        }
        sleep(1)
        shot("20-onboarding-1")
        next.tap()
        sleep(1)
        shot("21-onboarding-2")
        next.tap()
        sleep(1)
        shot("22-onboarding-3")
        XCTAssert(app.buttons["Start reading"].exists, "Last panel has no finish button")
    }
}
