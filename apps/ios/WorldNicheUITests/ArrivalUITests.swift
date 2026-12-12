import XCTest

final class ArrivalUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor private func settings(_ mode: String, account: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-worldniche-skip-intro", "-worldniche-reading-fixture", "ready",
                               "-worldniche-arrivals", mode] +
            (account ? ["-worldniche-social-fixture", "quiz"] : ["-worldniche-journal-fixture", "reading-reset"])
        app.launch()
        let profile = app.buttons["Profile"].firstMatch
        XCTAssertTrue(profile.waitForExistence(timeout: 15))
        if ProcessInfo.processInfo.environment["WORLDNICHE_UI_TEST_DISPLAY_ID"] == "3" {
            XCTAssertGreaterThan(min(app.frame.width, app.frame.height), 600)
        }
        profile.tap()
        app.buttons["profileSettings"].tap()
        XCTAssertTrue(app.switches["arrivalReminders"].firstMatch.waitForExistence(timeout: 10))
        return app
    }

    @MainActor private func toggle(_ element: XCUIElement) {
        let control = element.switches.firstMatch
        if control.exists { control.tap() } else { element.tap() }
    }

    @MainActor private func capture(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor func testDeniedKeepsQuizIndependent() {
        let app = settings("denied", account: true)
        XCTAssertTrue(app.buttons["arrivalLocationSettings"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.switches["arrivalReminders"].firstMatch.isEnabled)
        let quiz = app.switches["Daily quiz reminder"].firstMatch
        XCTAssertTrue(quiz.isEnabled)
        XCTAssertEqual(quiz.value as? String, "0")
        XCTAssertFalse(app.switches["arrivalBackground"].firstMatch.exists)
    }

    @MainActor func testCancelBeforePermissions() {
        let app = settings("unsupported")
        let arrival = app.switches["arrivalReminders"].firstMatch
        toggle(arrival)
        XCTAssertTrue(app.alerts.buttons["Cancel"].waitForExistence(timeout: 5))
        app.alerts.buttons["Cancel"].tap()
        XCTAssertEqual(arrival.value as? String, "0")
        XCTAssertFalse(app.switches["arrivalBackground"].firstMatch.exists)
        XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists)
    }

    // Dedicated synthetic simulators only. This test intentionally responds to
    // system permission dialogs and must never run on the developer's library.
    @MainActor func testSystemArrival() throws {
        let environment = ProcessInfo.processInfo.environment
        let run = environment["WORLDNICHE_ARRIVAL_TEST"] ?? ""
        try XCTSkipUnless(["background", "cold", "deny", "live", "cancel", "off"].contains(run)
            && environment["SIMULATOR_UDID"] != nil, "Use a fresh disposable simulator with a simulated location.")
        let app = settings(run == "live" ? "live" : (run == "cold" ? "simulated-cold" : "simulated"))
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let system = springboard.alerts.firstMatch
        let arrival = app.switches["arrivalReminders"].firstMatch
        XCTAssertEqual(arrival.value as? String, "0")
        NSLog("DEMO_BEGIN")
        Thread.sleep(forTimeInterval: 1.3)
        toggle(arrival)
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 6))
        capture("Before system permission", app)
        app.alerts.firstMatch.buttons["Continue"].firstMatch.tap()
        XCTAssertTrue(system.waitForExistence(timeout: 10))
        let deny = system.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Don'")).firstMatch
        if run == "deny" {
            deny.tap()
            XCTAssertTrue(app.buttons["arrivalLocationSettings"].waitForExistence(timeout: 6))
            XCTAssertEqual(arrival.value as? String, "0")
            return
        }
        let allow = system.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Using'")).firstMatch
        XCTAssertTrue(allow.waitForExistence(timeout: 8))
        Thread.sleep(forTimeInterval: 0.8)
        allow.tap()
        let notifications = system.buttons["Allow"].firstMatch
        if notifications.waitForExistence(timeout: 6) { notifications.tap() }
        let enabled = expectation(for: NSPredicate(format: "value == '1'"), evaluatedWith: arrival)
        wait(for: [enabled], timeout: 7)
        XCTAssertEqual(app.switches["Daily quiz reminder"].firstMatch.value as? String, "0")
        let background = app.switches["arrivalBackground"].firstMatch
        if background.waitForExistence(timeout: 3) {
            toggle(background)
            app.alerts.firstMatch.buttons["Continue"].firstMatch.tap()
            let always = system.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Always'")).firstMatch
            if always.waitForExistence(timeout: 5) { always.tap() }
        }
        capture("Arrival settings", app)
        if run == "live" {
            app.buttons["Done"].firstMatch.tap()
            app.buttons["Passport"].firstMatch.tap()
            XCTAssertEqual(app.staticTexts["passportVisits"].label, "0")
            NSLog("BASELINE_READY")
            Thread.sleep(forTimeInterval: 6)
            XCUIDevice.shared.press(.home)
            NSLog("BACKGROUND_CHANGE")
            Thread.sleep(forTimeInterval: 12)
            app.activate()
            Thread.sleep(forTimeInterval: 8)
        } else {
            let action = app.buttons["simulateArrival"]
            if !action.isHittable { app.swipeUp() }
            action.tap()
            Thread.sleep(forTimeInterval: 1)
            if run == "off" { toggle(arrival) }
            app.buttons["Done"].firstMatch.tap()
            app.buttons["Passport"].firstMatch.tap()
            XCTAssertEqual(app.staticTexts["passportVisits"].label, "0")
            XCUIDevice.shared.press(.home)
            if run == "cold" { app.terminate() }
        }
        let banner = springboard.staticTexts["In France?"].firstMatch
        if run == "off" {
            XCTAssertFalse(banner.waitForExistence(timeout: 10))
            app.activate()
            XCTAssertEqual(app.staticTexts["passportVisits"].label, "0")
            return
        }
        XCTAssertTrue(banner.waitForExistence(timeout: 14))
        capture("System arrival notification", springboard)
        banner.tap()
        XCTAssertTrue(app.staticTexts["France"].firstMatch.waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons["saveVisit"].exists)
        capture("France visit before saving", app)
        if run == "cancel" {
            app.buttons["cancelVisit"].tap()
            XCTAssertEqual(app.staticTexts["passportVisits"].label, "0")
            return
        }
        Thread.sleep(forTimeInterval: 1)
        app.buttons["saveVisit"].tap()
        if app.buttons["Done"].firstMatch.exists { app.buttons["Done"].firstMatch.tap() }
        if app.buttons["introSkip"].exists { app.buttons["introSkip"].tap() }
        app.buttons["Passport"].firstMatch.tap()
        XCTAssertTrue(app.buttons["stamp_FR"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.staticTexts["passportVisits"].label, "1")
        capture("After explicit save", app)
        Thread.sleep(forTimeInterval: 2)
        NSLog("DEMO_END")
        Thread.sleep(forTimeInterval: 1)
    }
}
