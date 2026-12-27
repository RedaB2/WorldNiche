import XCTest
import UIKit

extension XCUIApplication {
    @MainActor
    func launchDiscovery(largeText: Bool = false) {
        launchArguments = ["-worldniche-skip-intro", "-worldniche-social-fixture", "existing-private",
                           "-worldniche-reading-fixture", "ready"]
        if largeText { launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXL"] }
        launch()
        XCTAssertTrue(buttons["landingCountry"].waitForExistence(timeout: 10))
    }

    @MainActor
    func revealJunPassport() -> XCUIElement {
        let friend = buttons["friend-33333333-3333-4333-8333-333333333333"]
        for _ in 0..<5 where !friend.isHittable || friend.frame.maxY > frame.maxY - 100 { swipeUp() }
        XCTAssertTrue(friend.isHittable)
        return friend
    }
}

final class WorldNicheUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testDiscoverGuidanceAppearsAboveInteractiveGlobe() throws {
        let app = XCUIApplication()
        app.launchDiscovery()
        app.buttons["Explore"].firstMatch.tap()
        assertDiscoverGuidanceOrdering(app)
        let globe = app.descendants(matching: .any)["interactiveGlobe"].firstMatch
        XCTAssertEqual(globe.label, "Interactive world globe")
        XCTAssertTrue(globe.isHittable)
        globe.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.45))
            .press(forDuration: 0.05, thenDragTo: globe.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.45)))
        XCTAssertTrue(globe.isHittable)
        capture("Discover guidance above globe", app: app)
        let landing = app.buttons["landingCountry"]
        XCTAssertTrue(landing.isHittable)
        landing.tap()
        XCTAssertTrue(app.staticTexts["countryTitle"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["countryTitle"].label, "Morocco")
    }

    @MainActor
    func testDiscoverGuidanceLargeTextKeepsCountryControlsAccessible() throws {
        let app = XCUIApplication()
        app.launchDiscovery(largeText: true)
        app.buttons["Explore"].firstMatch.tap()
        assertDiscoverGuidanceOrdering(app)
        let guidance = app.staticTexts["discoverGuidance"]
        let contentBounds = app.scrollViews.firstMatch.frame
        XCTAssertGreaterThanOrEqual(guidance.frame.minX, contentBounds.minX)
        XCTAssertLessThanOrEqual(guidance.frame.maxX, contentBounds.maxX)
        capture("Discover guidance with large text", app: app)
        let spin = app.buttons["spinButton"]
        if !spin.isHittable {
            // A swipe starting inside SceneKit rotates the globe. Start on
            // the guidance to exercise the surrounding page's scroll gesture.
            XCTAssertTrue(guidance.isHittable)
            guidance.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)))
        }
        XCTAssertTrue(spin.isHittable)
        let landing = app.buttons["landingCountry"]
        let original = landing.label
        spin.tap()
        XCTAssertTrue(app.staticTexts["matchReason"].waitForExistence(timeout: 8))
        XCTAssertNotEqual(landing.label, original)
        // The unfolded Duo can report portrait app bounds for a landscape window.
        // The title's coordinates are in the window's orientation.
        let window = app.windows.firstMatch.frame
        if landing.frame.minY < window.minY {
            app.staticTexts["matchReason"].swipeDown()
        }
        let destination = landing.label
        XCTAssertTrue(landing.isEnabled)
        capture("Destination after landing with large text", app: app)
        XCTAssertTrue(window.contains(landing.frame), "\(destination) at \(landing.frame) outside \(window)")
        // Exercise the visible title itself at the larger size.
        landing.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.staticTexts["countryTitle"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["countryTitle"].label, destination)
    }

    @MainActor
    private func assertDiscoverGuidanceOrdering(_ app: XCUIApplication) {
        let headline = app.staticTexts["discoverHeadline"]
        let guidance = app.staticTexts["discoverGuidance"]
        let globe = app.descendants(matching: .any)["interactiveGlobe"].firstMatch
        XCTAssertTrue(headline.waitForExistence(timeout: 10))
        XCTAssertTrue(guidance.exists)
        XCTAssertEqual(app.staticTexts.matching(identifier: "discoverGuidance").count, 1)
        let landing = app.buttons["landingCountry"]
        XCTAssertEqual(headline.label, "NORTHERN AFRICA")
        XCTAssertTrue(landing.label.contains("Morocco"))
        XCTAssertEqual(guidance.label, "32.0° N · 5.0° W")
        XCTAssertTrue(globe.exists)
        XCTAssertGreaterThan(guidance.frame.height, 0)
        XCTAssertLessThanOrEqual(headline.frame.maxY, landing.frame.minY)
        XCTAssertLessThanOrEqual(landing.frame.maxY, guidance.frame.minY)
        if globe.frame.minX >= guidance.frame.maxX {
            XCTAssertGreaterThan(globe.frame.width, 0)
        } else {
            XCTAssertLessThanOrEqual(guidance.frame.maxY, globe.frame.minY)
        }
    }

    @MainActor
    func testProfileSaveShowsChosenNameWithoutReviewPrompts() throws {
        let app = openProfileFixture("approval")
        editFixtureName(app, name: "Mira Rose")
        XCTAssertTrue(app.staticTexts["profileName"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["profileName"].label, "Mira Rose")
        XCTAssertTrue(app.staticTexts["profileSaveConfirmation"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.staticTexts["profileSaveConfirmation"].label, "Profile saved.")
        XCTAssertEqual(app.staticTexts["profileName"].label, "Mira Rose")
        capture("Saved profile without review prompts", app: app)
    }

    @MainActor
    func testProfileCheckFailureKeepsSavedNameWithoutExtraPrompts() throws {
        let app = openProfileFixture("retry")
        editFixtureName(app, name: "Mira Rose")
        XCTAssertEqual(app.staticTexts["profileName"].label, "Mira Rose")
        let confirmation = app.staticTexts["profileSaveConfirmation"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        XCTAssertEqual(confirmation.label, "Profile saved.")
        app.buttons["profileSettings"].tap()
        app.navigationBars["Settings"].buttons["Done"].tap()
        XCTAssertEqual(app.staticTexts["profileName"].label, "Mira Rose")
        XCTAssertEqual(confirmation.label, "Profile saved.")
        capture("Saved profile survives a failed check without extra prompts", app: app)
    }

    @MainActor
    func testRememberedPrivacyChoiceDoesNotPromptOnEdits() throws {
        let app = openProfileFixture("manual")
        editFixtureName(app, name: "Mira Rose")
        XCTAssertEqual(app.staticTexts["profileName"].label, "Mira Rose")
        app.buttons["profileSettings"].tap()
        let choice = app.switches["automaticProfileChecks"]
        let settings = app.collectionViews.firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 6))
        for _ in 0..<4 where !choice.exists || !choice.isHittable { settings.swipeUp() }
        XCTAssertTrue(choice.exists && choice.isHittable)
        XCTAssertEqual(choice.value as? String, "0")
        capture("Remembered profile privacy choice", app: app)
    }

    @MainActor
    func testOpenFriendProfileRefreshesApprovedNameAutomatically() throws {
        let app = openProfileFixture("friend")
        let friend = app.buttons["friend-33333333-3333-4333-8333-333333333333"]
        for _ in 0..<4 where !friend.isHittable { app.swipeUp() }
        XCTAssertTrue(friend.waitForExistence(timeout: 8))
        XCTAssertTrue(friend.label.contains("Jun"))
        XCTAssertFalse(friend.label.contains("Jun Updated"))
        friend.tap()
        XCTAssertTrue(app.navigationBars["Friend"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Jun Updated"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.staticTexts["Jun"].exists)
        capture("Friend approval appears without manual refresh", app: app)
    }

    @MainActor
    func testFriendPhotoRecoversAfterTemporaryOutageWithoutNavigation() throws {
        let app = openProfileFixture("photo")
        let friend = app.revealJunPassport()
        // The fixture rejects both initial image requests, then serves the
        // same immutable photo path. A successful retry paints a red avatar.
        let recovered = NSPredicate { _, _ in
            MainActor.assumeIsolated { friend.hasFriendPhoto(.red) }
        }
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: recovered, object: app)], timeout: 20)
        let coverImage = friend.screenshot().image
        let coverCapture = XCTAttachment(image: coverImage)
        coverCapture.name = "Recovered friend photo on Passport cover"
        coverCapture.lifetime = .keepAlways
        add(coverCapture)
        capture("Friend photo recovery screen", app: app)
        XCTAssertEqual(result, .completed, "Cover frame: \(friend.frame), screenshot size: \(coverImage.size), orientation: \(coverImage.imageOrientation.rawValue)")
        XCTAssertTrue(app.navigationBars["Profile"].exists)
        capture("Friend photo recovers on the same visible screen", app: app)
    }

    @MainActor
    private func openProfileFixture(_ mode: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-worldniche-skip-intro", "-worldniche-social-fixture", mode]
        app.launch()
        let tab = app.tabBars.buttons["Profile"]
        let destination = tab.exists ? tab : app.buttons.matching(NSPredicate(format: "label == %@", "Profile")).firstMatch
        XCTAssertTrue(destination.waitForExistence(timeout: 8), "Profile must be available in the native navigation.")
        XCTAssertTrue(destination.isHittable)
        destination.tap()
        XCTAssertTrue(app.buttons["editProfile"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["profileName"].label, "Mira")
        return app
    }

    @MainActor
    private func editFixtureName(_ app: XCUIApplication, name: String) {
        app.buttons["editProfile"].tap()
        let field = app.textFields["profileNameField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: (field.value as? String ?? "").count) + name)
        app.buttons["saveProfile"].tap()
        XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "OpenAI")).firstMatch.exists)
    }

    @MainActor
    func testInvitationSheetFromWarmAndColdURLLaunch() throws {
        let app = XCUIApplication()
        // Invalid input should still be dismissible once signed in.
        // The synthetic launch below exercises a pending link during restoration.
        let url = try XCTUnwrap(URL(string: "worldniche://invite/not-a-valid-token"))
        app.launchDiscovery()
        app.open(url)
        assertInvitationRemainsInteractive(app)

        app.terminate()
        app.launchArguments.append("-worldniche-test-invite")
        app.launch()
        assertInvitationRemainsInteractive(app)
    }

    @MainActor
    private func assertInvitationRemainsInteractive(_ app: XCUIApplication) {
        let navigation = app.navigationBars["Friend invitation"]
        XCTAssertTrue(navigation.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["invitationError"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.state, .runningForeground)
        navigation.buttons["Close"].tap()
        XCTAssertTrue(app.buttons["landingCountry"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testCountryDiscoveryAndSavedJournal() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-worldniche-skip-intro", "-worldniche-journal-fixture", "reading-reset",
                               "-worldniche-reading-fixture", "ready"]
        app.launch()
        let landing = app.buttons["landingCountry"]
        XCTAssertTrue(landing.waitForExistence(timeout: 15))
        capture("Discover", app: app)
        let original = landing.label
        app.buttons["spinButton"].tap()
        XCTAssertTrue(app.staticTexts["matchReason"].waitForExistence(timeout: 8))
        XCTAssertNotEqual(landing.label, original)
        landing.tap()
        XCTAssertTrue(app.staticTexts["countryTitle"].waitForExistence(timeout: 10))
        let country = app.staticTexts["countryTitle"].label
        let save = app.buttons["saveCountry"]
        if save.label == "Unsave country" { save.tap() }
        save.tap()
        XCTAssertEqual(save.label, "Unsave country")
        capture("Country", app: app)
        waitForCompanion(app)
        app.buttons["askNiche"].tap()
        XCTAssertTrue(app.navigationBars["Ask Niche"].waitForExistence(timeout: 8))
        capture("Ask Niche", app: app)
        app.buttons["Close companion"].tap()
        app.buttons["Close"].firstMatch.tap()
        app.buttons["openSaved"].tap()
        XCTAssertTrue(app.buttons.containing(.staticText, identifier: country).firstMatch.waitForExistence(timeout: 5))
        capture("Journal", app: app)
        app.terminate()
        app.launchArguments = ["-worldniche-skip-intro", "-worldniche-journal-fixture", "resume",
                               "-worldniche-reading-fixture", "ready"]
        app.launch()
        app.buttons["openSaved"].tap()
        XCTAssertTrue(app.buttons.containing(.staticText, identifier: country).firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor
    func testAtlasSearch() throws {
        let app = XCUIApplication()
        app.launchDiscovery()
        app.buttons["countrySearch"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 6))
        search.tap()
        search.typeText("Japan")
        let country = app.buttons.containing(.staticText, identifier: "Japan").firstMatch
        XCTAssertTrue(country.waitForExistence(timeout: 5))
        country.tap()
        XCTAssertTrue(app.staticTexts["countryTitle"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["countryTitle"].label, "Japan")
        capture("Japan", app: app)
    }

    @MainActor
    func testAtlasRegionFiltersAndLargeText() throws {
        let app = XCUIApplication()
        app.launchDiscovery(largeText: true)
        app.buttons["countrySearch"].tap()
        let america = app.buttons["Americas"]
        if !america.isHittable { app.scrollViews["regionFilter"].swipeLeft() }
        america.tap()
        XCTAssertTrue(app.buttons.containing(.staticText, identifier: "Antigua and Barbuda").firstMatch.waitForExistence(timeout: 5))
        let oceania = app.buttons["Oceania"]
        if !oceania.isHittable { app.scrollViews["regionFilter"].swipeLeft() }
        oceania.tap()
        XCTAssertTrue(app.buttons.containing(.staticText, identifier: "Australia").firstMatch.waitForExistence(timeout: 5))
        capture("Atlas accessibility text", app: app)
    }

    @MainActor
    func testCompanionRespondsWhenModelIsAvailable() throws {
        let app = XCUIApplication()
        app.launchDiscovery()
        app.buttons["landingCountry"].tap()
        waitForCompanion(app)
        app.buttons["askNiche"].tap()
        let input = app.descendants(matching: .any)["questionInput"].firstMatch
        guard input.waitForExistence(timeout: 8) else {
            throw XCTSkip("Apple Intelligence is unavailable on this simulator; availability UI remains accessible.")
        }
        input.tap()
        input.typeText("Give me one simple question I can ask about the historical fact shown here.")
        app.buttons["Send question"].tap()
        let responseAppeared = app.staticTexts["assistantMessage"].firstMatch.waitForExistence(timeout: 45)
        capture("Companion response state", app: app)
        XCTAssertTrue(responseAppeared, app.debugDescription)
        let message = app.staticTexts["assistantMessage"].firstMatch.label
        XCTAssertGreaterThan(message.count, 10)
        capture("Companion response", app: app)
    }

    @MainActor
    private func waitForCompanion(_ app: XCUIApplication) {
        let button = app.buttons["askNiche"]
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: button)
        waitForExpectations(timeout: 45)
    }

    @MainActor
    private func capture(_ name: String, app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

extension XCUIElement {
    enum FixturePhotoColor { case red, blue }

    @MainActor
    func hasFriendPhoto(_ color: FixturePhotoColor) -> Bool {
        let screenshot = self.screenshot().image
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let image = UIGraphicsImageRenderer(size: screenshot.size, format: format).image { _ in
            screenshot.draw(in: CGRect(origin: .zero, size: screenshot.size))
        }
        guard let cgImage = image.cgImage else { return false }
        // The portrait is centered just above the cover midpoint. Duo snapshots
        // can store rotated pixels even when their image orientation is up.
        for (x, y) in [(0.5, 0.39), (0.5, 0.61), (0.39, 0.5), (0.61, 0.5)] {
            let rect = CGRect(x: CGFloat(cgImage.width) * x, y: CGFloat(cgImage.height) * y, width: 1, height: 1)
            guard let pixel = cgImage.cropping(to: rect) else { continue }
            var rgba = [UInt8](repeating: 0, count: 4)
            let rendered = rgba.withUnsafeMutableBytes { buffer in
                guard let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                              bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                return true
            }
            guard rendered, rgba[1] < 40 else { continue }
            switch color {
            case .red where rgba[0] > 220 && rgba[2] < 40: return true
            case .blue where rgba[2] > 220 && rgba[0] < 40: return true
            default: continue
            }
        }
        return false
    }
}
