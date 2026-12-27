import UIKit
import XCTest

final class AdaptiveLayoutUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    override func tearDown() async throws {
        await MainActor.run {
            XCUIDevice.shared.orientation = .portrait
            XCUIApplication().terminate()
        }
        try await super.tearDown()
    }

    @MainActor
    func testDiscoverStaysInPlaceWhenItFits() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchDiscovery()
        waitUntilHittable(app.staticTexts["discoverHeadline"])
        if ProcessInfo.processInfo.environment["WORLDNICHE_UI_TEST_DISPLAY_ID"] == "3" {
            XCTAssertGreaterThan(min(app.frame.width, app.frame.height), 600, "Use the Duo’s inner display.")
        }
        assertDiscoverStaysInPlace(app, pose: "initial")
        // Phones with bottom tabs also exercise the short landscape layout.
        // On the folded Duo, the system puts the tabs along the side.
        if app.frame.width < app.frame.height && app.frame.width < 600 && app.tabBars.buttons["Explore"].exists {
            rotate(.landscapeLeft, app: app)
            assertDiscoverStaysInPlace(app, pose: "landscape")
        }
    }

    @MainActor
    private func assertDiscoverStaysInPlace(_ app: XCUIApplication, pose: String) {
        let headline = app.staticTexts["discoverHeadline"]
        let spin = app.buttons["spinButton"]
        XCTAssertTrue(spin.isHittable)
        let headlineY = headline.frame.minY
        let spinY = spin.frame.maxY
        let page = app.scrollViews.containing(.staticText, identifier: "discoverHeadline").firstMatch
        capture("Discover \(pose) before vertical drag", in: page)
        let start = headline.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.9))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -120)))
        XCTAssertEqual(headline.frame.minY, headlineY, accuracy: 1)
        XCTAssertEqual(spin.frame.maxY, spinY, accuracy: 1)
        XCTAssertTrue(app.buttons["landingCountry"].isHittable)
        capture("Discover \(pose) after vertical drag", in: page)
    }

    @MainActor
    func testAboutShowsAppVersionBelowCredits() throws {
        let app = XCUIApplication()
        app.launchDiscovery()
        app.buttons["About WorldNiche"].tap()
        let version = app.staticTexts["appVersion"]
        let credit = app.links["websiteSources"]
        let scroll = app.scrollViews.containing(.staticText, identifier: "appVersion").firstMatch
        for _ in 0..<8 where !version.isHittable { scroll.swipeUp() }
        XCTAssertTrue(version.isHittable)
        let expected = try XCTUnwrap(Bundle(for: Self.self).object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        XCTAssertEqual(version.label, "WorldNiche · \(expected)")
        XCTAssertTrue(credit.exists)
        XCTAssertLessThan(credit.frame.maxY, version.frame.minY)
        capture("About version footer", in: scroll)
    }

    @MainActor
    func testCountryDetailPreservesSelectionAndBookmarkThroughRotation() throws {
        let app = XCUIApplication()
        app.launchDiscovery()
        rotate(.portrait, app: app)
        app.buttons["Explore"].firstMatch.tap()
        let landing = app.buttons["landingCountry"]
        XCTAssertTrue(landing.waitForExistence(timeout: 10))
        waitUntilHittable(landing)
        landing.tap()

        let title = app.staticTexts["countryTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        XCTAssertEqual(title.label, "Morocco")
        let save = app.buttons["saveCountry"]
        waitUntilHittable(save)
        let originalLabel = save.label
        XCTAssertTrue(["Save country", "Unsave country"].contains(originalLabel))
        let changedLabel = originalLabel == "Save country" ? "Unsave country" : "Save country"
        save.tap()
        waitForLabel(changedLabel, on: save)
        // Restore the existing journal choice even if a rotation assertion fails.
        defer {
            if save.exists, save.isHittable, save.label == changedLabel { save.tap() }
        }

        rotate(.landscapeLeft, app: app)
        assertCountryRemainsOpen("Morocco", bookmark: changedLabel, app: app)
        capture("Country and bookmark after landscape rotation", in: app)

        rotate(.portrait, app: app)
        assertCountryRemainsOpen("Morocco", bookmark: changedLabel, app: app)
        capture("Country and bookmark restored to portrait", in: app)
        save.tap()
        waitForLabel(originalLabel, on: save)
        app.navigationBars["A little more local"].buttons["Close"].tap()
        waitUntilHittable(landing)
        XCTAssertTrue(landing.label.contains("Morocco"))
    }

    @MainActor
    func testAtlasCapitalSearchAndCountryPresentationInLandscapeWithLargeText() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchDiscovery(largeText: true)
        app.buttons["countrySearch"].tap()
        rotate(.landscapeLeft, app: app)

        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        for _ in 0..<3 where !search.isHittable { app.swipeDown() }
        waitUntilHittable(search)
        search.tap()
        // Search by the capital so this also exercises the Atlas filter.
        search.typeText("Tokyo\n")
        let japan = app.buttons.containing(.staticText, identifier: "Japan").firstMatch
        XCTAssertTrue(japan.waitForExistence(timeout: 8))
        for _ in 0..<5 where !japan.isHittable { app.swipeUp() }
        waitUntilHittable(japan)
        capture("Atlas capital search in landscape with large text", in: app)
        japan.tap()

        let title = app.staticTexts["countryTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        XCTAssertEqual(title.label, "Japan")
        for _ in 0..<4 where !title.isHittable { app.swipeUp() }
        waitUntilHittable(title)
        XCTAssertGreaterThan(title.frame.width, 0)
        XCTAssertGreaterThanOrEqual(title.frame.minX, app.frame.minX)
        XCTAssertLessThanOrEqual(title.frame.maxX, app.frame.maxX)
        let close = app.navigationBars["A little more local"].buttons["Close"]
        waitUntilHittable(close)
        waitUntilHittable(app.buttons["saveCountry"])
        capture("Country presentation in landscape with large text", in: app)
        close.tap()

        XCTAssertTrue(app.navigationBars["Countries"].waitForExistence(timeout: 5))
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        XCTAssertEqual(search.value as? String, "Tokyo")
        XCTAssertTrue(japan.exists)
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThan(window.width, window.height)
    }

    @MainActor
    func testGlobePinchExtendsZoomAndStillSelectsTheVisibleCountry() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchDiscovery()
        app.buttons["Explore"].firstMatch.tap()
        let globe = app.descendants(matching: .any)["interactiveGlobe"].firstMatch
        XCTAssertTrue(globe.waitForExistence(timeout: 10))
        waitUntilHittable(globe)
        XCTAssertEqual(globe.value as? String, "100% zoom")
        globe.pinch(withScale: 1.35, velocity: 1)
        let zoomed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", "100% zoom"), object: globe)
        XCTAssertEqual(XCTWaiter.wait(for: [zoomed], timeout: 5), .completed)

        // Repeated gestures reach the new limit and cannot overshoot it.
        globe.pinch(withScale: 2, velocity: 1)
        globe.pinch(withScale: 2, velocity: 1)
        waitForValue("400% zoom", on: globe)
        globe.pinch(withScale: 1.3, velocity: 1)
        XCTAssertEqual(globe.value as? String, "400% zoom")
        capture("Globe at maximum zoom", in: app)

        // Tap the rendered surface, rather than the overlaid country button,
        // to exercise SceneKit hit testing after the camera has zoomed.
        globe.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let title = app.staticTexts["countryTitle"]
        XCTAssertFalse(title.exists)
        let selectedName = app.buttons["landingCountry"].label
        app.buttons["landingCountry"].tap()
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        XCTAssertTrue(selectedName.contains(title.label))
        app.buttons["Close"].firstMatch.tap()
        waitUntilHittable(globe)
        XCTAssertEqual(globe.value as? String, "400% zoom")

        // XCTest's default pinch center can miss the planet after the Duo
        // sidebar shifts the content. Use the visible surface for each pinch.
        for _ in 0..<3 {
            let point = CGPoint(x: globe.frame.midX, y: globe.frame.midY)
            XCTAssertNil(GlobeTestGestures.moveFirst(CGPoint(x: point.x - 60, y: point.y),
                second: CGPoint(x: point.x + 60, y: point.y),
                toFirst: CGPoint(x: point.x - 24, y: point.y),
                toSecond: CGPoint(x: point.x + 24, y: point.y), duration: 0.7))
        }
        waitForValue("72% zoom", on: globe)
        capture("Globe retains its original zoom-out limit", in: app)
    }

    @MainActor
    private func assertCountryRemainsOpen(_ name: String, bookmark: String, app: XCUIApplication) {
        XCTAssertTrue(app.navigationBars["A little more local"].exists)
        XCTAssertEqual(app.staticTexts["countryTitle"].label, name)
        let save = app.buttons["saveCountry"]
        waitUntilHittable(save)
        XCTAssertEqual(save.label, bookmark)
        waitUntilHittable(app.navigationBars["A little more local"].buttons["Close"])
    }

    @MainActor
    private func rotate(_ orientation: UIDeviceOrientation, app: XCUIApplication) {
        // The inner Duo screen is landscape in the device's portrait pose.
        let inner = ProcessInfo.processInfo.environment["WORLDNICHE_UI_TEST_DISPLAY_ID"] == "3"
        let landscape = orientation.isLandscape
        XCUIDevice.shared.orientation = inner ? (landscape ? .portrait : .landscapeLeft) : orientation
        let geometry = NSPredicate { _, _ in
            MainActor.assumeIsolated {
                // While a form sheet is presented the app frame can describe the sheet.
                let window = app.windows.firstMatch.frame
                return landscape ? window.width > window.height : window.height > window.width
            }
        }
        let settled = XCTNSPredicateExpectation(predicate: geometry, object: app)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 10), .completed,
                       "The app window must resize to the requested orientation. Window \(app.windows.firstMatch.frame), app \(app.frame)")
    }

    @MainActor
    private func waitUntilHittable(_ element: XCUIElement) {
        let hittable = NSPredicate { _, _ in
            MainActor.assumeIsolated { element.exists && element.isHittable }
        }
        let ready = XCTNSPredicateExpectation(predicate: hittable, object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed,
                       "Expected an accessible control: \(element)")
    }

    @MainActor
    private func waitForLabel(_ label: String, on element: XCUIElement) {
        let updated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: 5), .completed)
    }

    @MainActor
    private func waitForValue(_ value: String, on element: XCUIElement) {
        let updated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: 5), .completed)
    }

    @MainActor
    private func capture(_ name: String, in element: XCUIElement) {
        let attachment = XCTAttachment(screenshot: element.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
