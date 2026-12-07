import XCTest

/// Screenshot tour of the shelves, Remixes and Search. Saves a PNG per
/// screen when `SCREENSHOT_DIR` is set; doubles as a navigation check.
@MainActor
final class TourA: XCTestCase {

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

    private func waitForShelves(_ app: XCUIApplication) {
        XCTAssert(app.tabBars.firstMatch.waitForExistence(timeout: 15))
        XCTAssert(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "The Big Ideas in")).firstMatch
            .waitForExistence(timeout: 30), "Shelves never filled")
    }

    func testTour() {
        var app = launch()
        waitForShelves(app)
        let tabBar = app.tabBars.firstMatch

        // Open a book and read a little so the continue card has something to show.
        tabBar.buttons["Search"].tap()
        let field = app.searchFields.firstMatch
        XCTAssert(field.waitForExistence(timeout: 10))
        shot("06-search-browse")
        field.tap()
        field.typeText("habit")
        let result = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "The Big Ideas in")).firstMatch
        XCTAssert(result.waitForExistence(timeout: 20))
        shot("07-search-results")
        field.typeText("zzzq")
        sleep(1)
        shot("08-search-none")
        // Replace the query with a known title.
        let clear = app.buttons["Clear text"]
        if clear.exists { clear.tap() }
        field.typeText("Thinking")
        let book = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Thinking, Fast")).firstMatch
        XCTAssert(book.waitForExistence(timeout: 20))
        book.tap()
        let cta = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "reading")).firstMatch
        XCTAssert(cta.waitForExistence(timeout: 8))
        cta.tap()
        XCTAssert(app.buttons["reader.mode.read"].waitForExistence(timeout: 8))
        app.swipeUp()
        app.swipeUp()
        sleep(2)

        // Relaunch: progress is saved, the home screen now has a continue card.
        app.terminate()
        app = launch()
        waitForShelves(app)
        sleep(1)
        shot("01-summaries")
        app.swipeUp(velocity: .slow)
        sleep(1)
        shot("02-summaries-scrolled")
        app.swipeUp()
        sleep(1)
        shot("03-summaries-bottom")
        app.swipeDown()
        app.swipeDown()

        // A whole shelf.
        let shelf = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Psychology,")).firstMatch
        if shelf.waitForExistence(timeout: 5) {
            shelf.tap()
            sleep(1)
            shot("04-category")
            app.navigationBars.buttons.firstMatch.tap()
        }

        app.tabBars.buttons["Remixes"].tap()
        XCTAssert(app.staticTexts["Nothing remixed yet"].waitForExistence(timeout: 5)
                  || app.staticTexts["Remixes"].exists)
        sleep(1)
        shot("05-remixes")
        let newRemix = app.buttons["New remix"]
        if newRemix.exists {
            newRemix.tap()
            if app.buttons["Cancel"].waitForExistence(timeout: 5) {
                sleep(1)
                shot("09-remix-picker")
                app.buttons["Cancel"].tap()
            }
        }
    }

    /// The Remixes list with sample rows (nothing is saved).
    func testRemixesPreview() {
        let app = XCUIApplication()
        app.launchArguments += ["-uitesting", "-previewRemixes"]
        app.launch()
        waitForShelves(app)
        app.tabBars.buttons["Remixes"].tap()
        XCTAssert(app.staticTexts["Remixes"].waitForExistence(timeout: 5))
        sleep(1)
        shot("10-remixes-filled")
    }
}
