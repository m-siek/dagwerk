import XCTest

#if os(iOS)
/// The sidebar's parent nodes (Products / Stock / Repeating) carry both a
/// selection of their own — every vendor at once — and a list of per-vendor
/// children. A plain `DisclosureGroup` label row *is* the expand toggle on
/// iPadOS, which made the parent's own list unreachable by touch; see
/// `RootView.sidebarParent`.
final class SidebarNavigationUITests: XCTestCase {

    private func dismissStrongPasswordSheet(_ app: XCUIApplication) {
        let close = app.buttons["xmark"]
        if close.waitForExistence(timeout: 2) { close.tap(); sleep(1) }
    }

    /// Needs a freshly erased simulator: the first-run screen creates the
    /// admin and lands straight in the app, so no login is involved.
    private func completeFirstRunSetup(_ app: XCUIApplication) throws {
        guard app.buttons["Einrichten"].waitForExistence(timeout: 20) else {
            throw XCTSkip("needs a freshly erased simulator (xcrun simctl erase)")
        }
        let name = app.textFields.element(boundBy: 0)
        name.tap(); sleep(1); name.typeText("Tester")
        let pw1 = app.secureTextFields.element(boundBy: 0)
        pw1.tap(); dismissStrongPasswordSheet(app); pw1.typeText("abcd")
        let pw2 = app.secureTextFields.element(boundBy: 1)
        pw2.tap(); dismissStrongPasswordSheet(app); pw2.typeText("abcd")
        app.buttons["Einrichten"].tap()
        sleep(6)
    }

    private func createVendor(_ app: XCUIApplication, named vendorName: String) {
        app.staticTexts["Lieferanten"].tap(); sleep(2)
        app.buttons["Neuer Lieferant"].tap(); sleep(2)
        let company = app.textFields.element(boundBy: 0)
        company.tap(); sleep(1); company.typeText(vendorName)
        app.buttons["Speichern"].tap(); sleep(3)
    }

    @MainActor
    func testTouchingAParentNodeOpensItsOwnListInsteadOfOnlyExpanding() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        try completeFirstRunSetup(app)

        let vendorName = "Testlieferant"
        createVendor(app, named: vendorName)

        // Touching the row must show the node's own list — every vendor at
        // once — and must NOT expand it. This is the regression: a
        // DisclosureGroup label row only expands.
        app.staticTexts["Produkte"].tap()
        sleep(2)
        XCTAssertTrue(app.navigationBars["Produkte"].waitForExistence(timeout: 5),
                      "touching the Products row must open the all-vendors product list")
        XCTAssertFalse(app.staticTexts[vendorName].exists,
                       "touching the row must not expand the node")

        // Expanding is a control of its own, and leaves the selection alone.
        let expand = app.buttons["Aufklappen"]
        XCTAssertTrue(expand.waitForExistence(timeout: 5),
                      "a parent node with children needs its own expand control")
        expand.tap()
        sleep(2)
        XCTAssertTrue(app.staticTexts[vendorName].waitForExistence(timeout: 5),
                      "the chevron must reveal the per-vendor children")
        XCTAssertTrue(app.navigationBars["Produkte"].exists,
                      "expanding must not move the selection off the parent")
    }
}
#endif
