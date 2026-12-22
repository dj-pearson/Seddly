import XCTest

final class SeddlyUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// Launch arguments of the form `-key value` override stored settings.
    @MainActor
    private func launch(onboarded: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-hasCompletedOnboarding", onboarded ? "YES" : "NO"]
        app.launch()
        return app
    }

    @MainActor
    func testFirstLaunchShowsOnboarding() {
        let app = launch(onboarded: false)
        XCTAssertTrue(app.staticTexts["Step 1 of 5"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Skip"].exists)
    }

    @MainActor
    func testAddedCommitmentAppearsInLedger() {
        let app = launch(onboarded: true)
        let name = "Test \(UUID().uuidString.prefix(8))"

        let add = app.buttons["Add commitment"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()

        let nameField = app.textFields["Person or company name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap()
        nameField.typeText(name)

        // A text field that grows is a text view to the accessibility system.
        let promise = app.descendants(matching: .any)["Describe the commitment"].firstMatch
        XCTAssertTrue(promise.waitForExistence(timeout: 5))
        promise.tap()
        promise.typeText("Will refund the order")

        app.buttons["Save"].tap()
        let entry = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10), "The saved commitment should appear in the ledger")
    }

    @MainActor
    func testLinkToMissingItemExplainsItself() throws {
        let app = launch(onboarded: true)
        let link = try XCTUnwrap(URL(string: "seddly://commitment/00000000-0000-0000-0000-000000000000"))
        app.open(link)

        let alert = app.alerts["Can't open this link"]
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        alert.buttons["OK"].tap()
        XCTAssertEqual(app.state, .runningForeground)
    }
}
