import XCTest

final class AnalyticsUITests: XCTestCase {
    @MainActor
    func testOptionalConsentPersistsAndCanBeWithdrawn() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-worldniche-social-fixture", "signup", "-worldniche-intro-previews-fixture", "ready",
                               "-worldniche-intro-fixture", "fresh", "-worldniche-analytics-fixture"]
        app.launch()
        let choice = app.switches["analyticsConsent"].firstMatch
        XCTAssertTrue(app.buttons["introAnalytics"].waitForExistence(timeout: 10))
        if ProcessInfo.processInfo.environment["WORLDNICHE_UI_TEST_DISPLAY_ID"] == "3" {
            XCTAssertGreaterThan(min(app.frame.width, app.frame.height), 600, "Use the inner display")
        }
        app.buttons["introAnalytics"].tap()
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        XCTAssertEqual(choice.value as? String, "0")
        toggle(choice, expecting: "1")
        app.buttons["Done"].tap()
        app.buttons["introSkip"].tap()
        let profile = app.buttons.matching(NSPredicate(format: "label == %@", "Profile")).firstMatch
        XCTAssertTrue(profile.waitForExistence(timeout: 8))
        app.terminate()
        app.launchArguments = ["-worldniche-social-fixture", "signup", "-worldniche-intro-previews-fixture", "ready",
                               "-worldniche-intro-fixture", "resume", "-worldniche-analytics-fixture"]
        try withdrawConsent(in: app)
        let restored = openUsageSettings(in: app)
        XCTAssertEqual(restored.value as? String, "0", "Opt-out must survive another launch")
        app.terminate()
    }

    @MainActor
    private func openUsageSettings(in app: XCUIApplication) -> XCUIElement {
        app.launch()
        let profile = app.buttons.matching(NSPredicate(format: "label == %@", "Profile")).firstMatch
        XCTAssertTrue(profile.waitForExistence(timeout: 10))
        profile.tap()
        let settings = app.buttons["setupSettings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 8))
        let preferences = app.buttons["settingsAnalytics"].firstMatch
        for _ in 0..<5 {
            if preferences.isHittable { break }
            app.collectionViews.firstMatch.swipeUp()
        }
        XCTAssertTrue(preferences.wait(for: \.isHittable, toEqual: true, timeout: 5))
        preferences.tap()
        XCTAssertTrue(app.navigationBars["Usage & diagnostics"].waitForExistence(timeout: 10))
        let row = app.switches["analyticsConsent"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        return row
    }

    @MainActor
    private func withdrawConsent(in app: XCUIApplication) throws {
        let choice = openUsageSettings(in: app)
        // Read the persisted row before resolving its nested switch. Fetching
        // the parent again after a child lookup can stall the hosted simulator.
        let before = try choice.snapshot()
        XCTAssertEqual(before.value as? String, "1")
        let control = choice.switches.firstMatch
        if control.exists {
            // On the hosted simulator a brief tap left the Settings switch on.
            // Move the thumb once and verify that both accessibility values change.
            XCTAssertTrue(control.wait(for: \.isHittable, toEqual: true, timeout: 10))
            XCTAssertEqual(control.value as? String, "1")
            let on = control.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5))
            let off = control.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5))
            on.press(forDuration: 0.35, thenDragTo: off, withVelocity: .slow, thenHoldForDuration: 0.2)
            let changed = expectation(for: NSPredicate(format: "value == '0'"), evaluatedWith: choice)
            wait(for: [changed], timeout: 10)
            XCTAssertEqual(choice.value as? String, "0")
            XCTAssertEqual(control.value as? String, "0")
            app.terminate()
            return
        }
        // Some OS versions expose only the row.
        toggle(choice, expecting: "0")
        app.terminate()
    }

    @MainActor
    private func toggle(_ row: XCUIElement, expecting value: String) {
        // SwiftUI can expose the whole list row and the switch separately.
        let control = row.switches.firstMatch
        let target = control.exists ? control : row
        XCTAssertTrue(target.wait(for: \.isHittable, toEqual: true, timeout: 5))
        target.tap()
        let changed = expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: row)
        wait(for: [changed], timeout: 5)
        XCTAssertEqual(row.value as? String, value)
    }

    @MainActor
    func testOrdinaryDebugBuildCannotEnableCollection() {
        let app = XCUIApplication()
        app.launchArguments = ["-worldniche-social-fixture", "signup", "-worldniche-intro-previews-fixture", "ready",
                               "-worldniche-intro-fixture", "fresh"]
        app.launch()
        XCTAssertTrue(app.buttons["introSkip"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["introAnalytics"].exists)
    }
}
