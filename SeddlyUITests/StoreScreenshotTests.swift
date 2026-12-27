import XCTest

/// The App Store's screenshots, in the order store-listing/screenshots.md gives
/// them. Run by scripts/export-screenshots.sh on a 6.9 inch iPhone and a 13 inch
/// iPad, and skipped everywhere else: set TEST_RUNNER_SEDDLY_SCREENSHOTS=1 to
/// take them.
@MainActor
final class StoreScreenshotTests: XCTestCase {
    private let app = XCUIApplication()
    private var count = 0

    /// Made-up commitments on Pro+, so nothing is held back by the Free plan.
    private let demo = ["--uitesting", "--demo-data", "--demo-tier", "proPlus", "-hasCompletedOnboarding", "YES"]

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override func setUp() async throws {
        // xcodebuild hands TEST_RUNNER_ variables to the tests without the prefix.
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["SEDDLY_SCREENSHOTS"] == "1",
            "Store screenshots are taken by scripts/export-screenshots.sh"
        )
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    func testStoreScreenshots() throws {
        // On iPad the commitment opens beside the list, which is emptier without one.
        launch(demo)
        let heater = row("Fix the heater")
        assertAppears(heater)
        if isPad { open(heater) }
        shoot("ledger")

        open(row("Brightline Movers"))
        shoot("detail")

        // On iPhone the timeline highlights the row the profile was opened
        // from, so that is the oldest one, out of sight. On iPad it isn't.
        launch(demo)
        assertAppears(row("Fix the heater"))
        if isPad {
            open(row("Fix the heater"))
        } else {
            search("gutters")
            open(row("Clear the gutters"))
        }
        let from = app.buttons.matching(NSPredicate(format: "label CONTAINS 'From' AND label CONTAINS 'Northside Rentals'"))
            .firstMatch
        assertAppears(from)
        from.tap()
        assertAppears(element("person.score"))
        shoot("profile")

        launch(demo)
        assertAppears(row("Fix the heater"))
        let review = element("ledger.notice.action")
        assertAppears(review)
        review.tap()
        assertAppears(app.buttons["review.keep"])
        shoot("review")

        // The Free plan, as someone deciding whether to upgrade sees it.
        launch(["--uitesting", "--sample-data", "--demo-plans", "-hasCompletedOnboarding", "YES"])
        assertAppears(row("Fix the heater"))
        tab("Settings").tap()
        let subscription = element("settings.subscription")
        assertAppears(subscription)
        subscription.tap()
        assertAppears(app.buttons["plans.buy"])
        shoot("plans")

        launch(demo + ["--demo-dark"])
        let darkHeater = row("Fix the heater")
        assertAppears(darkHeater)
        if isPad { open(darkHeater) }
        shoot("ledger-dark")
    }

    // MARK: - Helpers

    private func launch(_ arguments: [String]) {
        app.terminate()
        app.launchArguments = arguments
        app.launch()
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func row(_ text: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'ledger.row' AND label CONTAINS %@", text)).firstMatch
    }

    /// On iPad the tabs sit in a floating bar at the top, which isn't a tab bar
    /// to XCUITest.
    private func tab(_ name: String) -> XCUIElement {
        let inTabBar = app.tabBars.buttons[name]
        return inTabBar.exists ? inTabBar : app.buttons[name].firstMatch
    }

    private func search(_ text: String) {
        let field = app.searchFields.firstMatch
        if !field.exists { app.swipeDown() }
        assertAppears(field)
        field.tap()
        field.typeText(text)
    }

    private func open(_ row: XCUIElement) {
        assertAppears(row)
        for _ in 0..<3 where !row.isHittable { app.swipeUp(velocity: .slow) }
        row.tap()
        assertAppears(app.buttons["detail.edit"])
    }

    private func assertAppears(_ element: XCUIElement, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 30), "Missing \(element)", line: line)
    }

    /// Named "01-ledger" and so on; the script files them by that name.
    private func shoot(_ screen: String) {
        count += 1
        let attachment = XCTAttachment(screenshot: settledScreenshot())
        attachment.name = String(format: "%02d-%@", count, screen)
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Waits until two looks in a row are the same, so no animation is caught
    /// halfway.
    private func settledScreenshot(attempts: Int = 8) -> XCUIScreenshot {
        var last = XCUIScreen.main.screenshot()
        for _ in 1..<attempts {
            RunLoop.current.run(until: .now.addingTimeInterval(0.3))
            let next = XCUIScreen.main.screenshot()
            if next.pngRepresentation == last.pngRepresentation { return next }
            last = next
        }
        return last
    }
}
