import XCTest

final class AnalyticsUITests: XCTestCase {
    @MainActor
    func testOptionalConsentPersistsAndCanBeWithdrawn() {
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
        choice.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(choice.value as? String, "1")
        app.buttons["Done"].tap()
        app.buttons["introSkip"].tap()
        let profile = app.buttons.matching(NSPredicate(format: "label == %@", "Profile")).firstMatch
        XCTAssertTrue(profile.waitForExistence(timeout: 8))
        app.terminate()
        app.launchArguments = ["-worldniche-social-fixture", "signup", "-worldniche-intro-previews-fixture", "ready",
                               "-worldniche-intro-fixture", "resume", "-worldniche-analytics-fixture"]
        app.launch()
        XCTAssertTrue(profile.waitForExistence(timeout: 8))
        profile.tap()
        let settings = app.buttons["setupSettings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 8))
        let preferences = app.buttons["settingsAnalytics"].firstMatch
        for _ in 0..<5 where !preferences.isHittable { app.collectionViews.firstMatch.swipeUp() }
        XCTAssertTrue(preferences.wait(for: \.isHittable, toEqual: true, timeout: 5))
        preferences.tap()
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        XCTAssertEqual(choice.value as? String, "1")
        choice.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(choice.value as? String, "0")
        app.terminate()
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
