import XCTest

/// Drives the real app. `--uitesting` starts it with an empty store in memory
/// and default settings, so tests don't depend on each other.
final class SeddlyUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func launch(onboarded: Bool = true, samples: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting"]
        if samples { app.launchArguments.append("--sample-data") }
        // `-key value` overrides a stored setting. Without it, the app must be
        // able to change the setting itself.
        if onboarded { app.launchArguments += ["-hasCompletedOnboarding", "YES"] }
        app.launch()
        return app
    }

    @MainActor
    /// Taps until the field has the keyboard, then types. On a busy simulator
    /// the first tap can land before the field is ready to take focus.
    private func type(_ text: String, into field: XCUIElement) {
        for _ in 0..<3 {
            field.tap()
            if (field.value(forKey: "hasKeyboardFocus") as? Bool) == true { break }
            _ = field.waitForExistence(timeout: 1)
        }
        field.typeText(text)
    }

    /// On iPad the tabs sit in a floating bar at the top, which isn't a tab bar
    /// to XCUITest, so fall back to any button with that name.
    private func tab(_ name: String, in app: XCUIApplication) -> XCUIElement {
        let inTabBar = app.tabBars.buttons[name]
        return inTabBar.exists ? inTabBar : app.buttons[name].firstMatch
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    @MainActor
    private func row(_ text: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'ledger.row' AND label CONTAINS %@", text)).firstMatch
    }

    @MainActor
    private func assertAppears(_ element: XCUIElement, _ message: String = "", line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), message, line: line)
    }

    @MainActor
    func testOnboardingEndsInAnEmptyLedger() {
        let app = launch(onboarded: false)
        for _ in 1...3 {
            assertAppears(app.buttons["onboarding.continue"])
            app.buttons["onboarding.continue"].tap()
        }
        assertAppears(app.buttons["Choose photo access"])
        app.buttons["onboarding.notNow"].tap()
        assertAppears(app.buttons["Turn on reminders"])
        app.buttons["onboarding.notNow"].tap()
        assertAppears(element("ledger.empty.add", in: app))
    }

    @MainActor
    func testAddedCommitmentAppearsInLedger() {
        let app = launch()
        let add = element("ledger.empty.add", in: app)
        assertAppears(add)
        add.tap()

        let name = element("entry.name", in: app)
        assertAppears(name)
        type("Harbor Repairs", into: name)
        let promise = element("entry.summary", in: app)
        type("Refund the order", into: promise)
        app.buttons["entry.save"].tap()

        assertAppears(row("Harbor Repairs", in: app), "The saved commitment should be in the ledger")
        XCTAssertTrue(row("Refund the order", in: app).exists)
    }

    @MainActor
    func testFulfillingCanBeUndone() {
        let app = launch(samples: true)
        let heater = row("Fix the heater", in: app)
        assertAppears(heater)
        XCTAssertTrue(heater.label.contains("Overdue"))

        heater.swipeRight()
        app.buttons["Fulfilled"].firstMatch.tap()
        let undo = app.buttons["Undo"]
        assertAppears(undo)
        XCTAssertFalse(row("Fix the heater", in: app).label.contains("Overdue"))

        undo.tap()
        let overdue = NSPredicate(format: "label CONTAINS 'Overdue'")
        expectation(for: overdue, evaluatedWith: row("Fix the heater", in: app))
        waitForExpectations(timeout: 5)
    }

    @MainActor
    func testLastRowScrollsClearOfTheReviewBar() {
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting", "--demo-data", "--demo-tier", "proPlus", "-hasCompletedOnboarding", "YES"]
        app.launch()
        let notice = element("ledger.notice", in: app)
        assertAppears(notice)
        let list = element("ledger.list", in: app)
        assertAppears(list)
        for _ in 0..<4 { list.swipeUp(velocity: .fast) }

        // At the end of the list nothing is below the last row, which stops
        // short of the bar (and of the tab bar under it).
        let rows = app.descendants(matching: .any).matching(identifier: "ledger.row").allElementsBoundByIndex
        let last = rows.filter(\.exists).map(\.frame).max { $0.maxY < $1.maxY }
        guard let last else { return XCTFail("No rows") }
        XCTAssertLessThanOrEqual(last.maxY + 8, notice.frame.minY, "The review bar covers the last row")
    }

    @MainActor
    func testSearchNarrowsTheLedger() {
        let app = launch(samples: true)
        assertAppears(row("Fix the heater", in: app))
        let search = app.searchFields.firstMatch
        if !search.exists { app.swipeDown() }
        assertAppears(search)
        type("lease", into: search)
        assertAppears(row("Send the signed lease", in: app))
        XCTAssertFalse(row("Fix the heater", in: app).exists)
        XCTAssertEqual(element("ledger.results", in: app).label, "Showing 1 of 3")
    }

    @MainActor
    func testDetailLeadsToThePersonAndTheirScore() {
        let app = launch(samples: true)
        let heater = row("Fix the heater", in: app)
        assertAppears(heater)
        heater.tap()
        assertAppears(app.buttons["detail.edit"])

        app.buttons.matching(NSPredicate(format: "label CONTAINS 'From' AND label CONTAINS 'Northside Rentals'"))
            .firstMatch.tap()
        let score = element("person.score", in: app)
        assertAppears(score)
        XCTAssertTrue(score.label.contains("50%"), score.label)
        XCTAssertTrue(score.label.contains("1 of 2 finished or missed commitments were fulfilled"), score.label)
    }

    @MainActor
    func testFreePlanSaysWhatItHides() {
        let app = launch(samples: true)
        assertAppears(row("Fix the heater", in: app))
        XCTAssertFalse(row("Refund the deposit", in: app).exists)
        let hidden = element("ledger.hiddenItems", in: app)
        if !hidden.exists { app.swipeUp() }
        assertAppears(hidden)
        app.buttons["See plans"].firstMatch.tap()
        assertAppears(app.navigationBars["Plans"])
    }

    @MainActor
    func testDeletingAllDataEmptiesTheLedger() {
        let app = launch(samples: true)
        assertAppears(row("Fix the heater", in: app))
        tab("Settings", in: app).tap()
        // AI analysis comes with Pro, so its switches must not appear here.
        assertAppears(element("settings.subscription", in: app))
        XCTAssertFalse(element("settings.sendWithoutAsking", in: app).exists)

        let delete = element("settings.delete", in: app)
        for _ in 0..<6 where !delete.isHittable { app.swipeUp() }
        delete.tap()
        app.alerts.buttons["Delete everything"].tap()
        assertAppears(app.alerts["Everything is deleted"])
        app.alerts.buttons["OK"].tap()
        tab("Ledger", in: app).tap()
        assertAppears(element("ledger.empty.add", in: app))
    }

    @MainActor
    func testLinkToMissingItemExplainsItself() throws {
        let app = launch()
        let link = try XCTUnwrap(URL(string: "seddly://commitment/00000000-0000-0000-0000-000000000000"))
        app.open(link)
        let alert = app.alerts["Can't open this link"]
        assertAppears(alert)
        alert.buttons["OK"].tap()
        XCTAssertEqual(app.state, .runningForeground)
    }
}
