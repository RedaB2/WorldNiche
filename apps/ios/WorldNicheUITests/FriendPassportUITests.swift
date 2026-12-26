import XCTest

final class FriendPassportUITests: XCTestCase {
    private let jun = "friend-33333333-3333-4333-8333-333333333333"
    private let lina = "friend-44444444-4444-4444-8444-444444444444"
    private let sam = "friend-55555555-5555-4555-8555-555555555555"
    private let selected = "The baker drew a map to her favorite garden on our paper bag."

    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor private func profile(_ fixture: String = "passports") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-worldniche-skip-intro", "-worldniche-social-fixture", fixture,
                               "-worldniche-reading-fixture", "ready"]
        app.launch()
        if ProcessInfo.processInfo.environment["WORLDNICHE_UI_TEST_DISPLAY_ID"] == "3" {
            XCTAssertGreaterThan(min(app.frame.width, app.frame.height), 600, "Use the unfolded Duo")
        }
        tap(app.buttons["Profile"].firstMatch)
        XCTAssertTrue(app.buttons[jun].waitForExistence(timeout: 12))
        XCTAssertFalse(app.staticTexts["Explored together"].exists)
        return app
    }

    @MainActor private func tap(_ target: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(target.waitForExistence(timeout: 8), "Missing \(target)", file: file, line: line)
        target.tap()
    }

    @MainActor private func capture(_ title: String, in app: XCUIApplication) {
        let image = XCTAttachment(screenshot: app.scrollViews["friendPassportScroll"].screenshot())
        image.name = title
        image.lifetime = .keepAlways
        add(image)
    }

    @MainActor func testOpeningInvitationConnectsWithoutConfirmation() throws {
        let app = XCUIApplication()
        let fixture = ["-worldniche-skip-intro", "-worldniche-social-fixture", "passports",
                       "-worldniche-reading-fixture", "ready"]
        app.launchArguments = fixture + ["-worldniche-test-invite"]
        app.launch()
        let banner = app.staticTexts["friendConnectedBanner"]
        XCTAssertTrue(banner.waitForExistence(timeout: 10))
        XCTAssertTrue(banner.waitForNonExistence(timeout: 8))

        // Only the URL delivers the second invitation. Keep its banner up for the tap.
        app.terminate()
        app.launchArguments = fixture + ["-worldniche-hold-friend-banner"]
        let link = try XCTUnwrap(URL(string: "worldniche://invite/" + String(repeating: "b", count: 64)))
        app.open(link)
        if ProcessInfo.processInfo.environment["WORLDNICHE_UI_TEST_DISPLAY_ID"] == "3" {
            XCTAssertGreaterThan(min(app.frame.width, app.frame.height), 600, "Use the unfolded Duo")
        }
        XCTAssertTrue(banner.waitForExistence(timeout: 8))
        XCTAssertEqual(banner.label, "You’re friends with Jun")
        XCTAssertFalse(app.navigationBars["Friend invitation"].exists)
        XCTAssertFalse(app.buttons["connectFriend"].exists)
        tap(app.buttons["dismissFriendBanner"])
        XCTAssertTrue(banner.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["Friend invitation"].exists)
    }

    @MainActor func testConnectedCountriesAndExplorationAreAutomatic() {
        let app = profile()
        XCTAssertTrue(app.staticTexts["friendSharingDisclosure"].exists)
        let junRow = app.buttons[jun]
        let hasCounts = NSPredicate(format: "label CONTAINS %@", "7 visited, 24 explored")
        XCTAssertTrue(app.buttons.matching(hasCounts).firstMatch.waitForExistence(timeout: 8))
        tap(junRow)
        let counts = app.descendants(matching: .any)["sharedVisitTotals"].firstMatch
        XCTAssertTrue(counts.waitForExistence(timeout: 8))
        XCTAssertEqual(counts.label, "7 visited, 24 explored")
        XCTAssertFalse(app.buttons["sharePassportVisit"].exists)
        XCTAssertFalse(app.staticTexts["Nov 2026"].exists)
        XCTAssertTrue(app.staticTexts["Country stamps"].exists)
        XCTAssertFalse(app.buttons["What Jun sees"].exists)
        let content = app.descendants(matching: .any)
        let featured = content["friendFeaturedStamps"].firstMatch
        XCTAssertEqual(featured.label, "Featured stamps, Portugal, Morocco")
        XCTAssertTrue(content["friendCountry_MA"].firstMatch.label.contains("Both visited"))
        XCTAssertFalse(content["friendCountry_IS"].firstMatch.label.contains("Both visited"))
        capture("Connected passport", in: app)

        tap(app.buttons["Both visited"])
        XCTAssertTrue(counts.wait(for: \.label, toEqual: "1 country in common", timeout: 6))
        XCTAssertEqual(content["friendPassportMap"].firstMatch.label, "Morocco")
        XCTAssertTrue(content["friendCountry_MA"].firstMatch.exists)
        XCTAssertFalse(content["friendCountry_IS"].firstMatch.exists)
        XCTAssertFalse(content["friendCountry_JP"].firstMatch.exists)
        XCTAssertFalse(featured.exists)
        capture("Both visited", in: app)
        tap(app.buttons["Jun’s passport"])
        XCTAssertTrue(counts.wait(for: \.label, toEqual: "7 visited, 24 explored", timeout: 6))
        XCTAssertFalse(app.buttons["sendExcerpt_JP"].exists)
        XCTAssertFalse(app.staticTexts["Kyoto"].exists)
        XCTAssertFalse(app.staticTexts["May 2026"].exists)
        XCTAssertFalse(app.staticTexts[selected].exists)
        XCTAssertTrue(app.buttons["Friend options"].exists)
    }

    @MainActor func testBothVisitedEmptyWhenNoGrantedOverlap() {
        let app = profile()
        tap(app.buttons[lina])
        let counts = app.descendants(matching: .any)["sharedVisitTotals"].firstMatch
        XCTAssertTrue(counts.wait(for: \.label, toEqual: "3 visited, 16 explored", timeout: 8))
        tap(app.buttons["Both visited"])
        XCTAssertTrue(counts.wait(for: \.label, toEqual: "0 countries in common", timeout: 6))
        XCTAssertTrue(app.staticTexts["No shared stamps yet"].exists)
        XCTAssertFalse(app.staticTexts["Country stamps"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["friendFeaturedStamps"].exists)
        XCTAssertFalse(app.buttons["sharePassportVisit"].exists)
        capture("No countries in common", in: app)
    }

    @MainActor func testShareSelectedVisitPreviewExcerptAndStopSharing() {
        let app = profile("passports-manual")
        tap(app.buttons[jun])
        let counts = app.staticTexts["sharedVisitTotals"]
        XCTAssertTrue(counts.waitForExistence(timeout: 8))
        XCTAssertEqual(counts.label, "7 countries · 8 visits")
        XCTAssertTrue(app.staticTexts["Nov 2026"].exists)
        XCTAssertTrue(app.staticTexts["Portugal"].exists)
        tap(app.buttons["sharePassportVisit"])
        tap(app.buttons.matching(identifier: "stampVisit_JP").firstMatch)
        XCTAssertTrue(app.buttons["No date"].isSelected)
        tap(app.buttons["May 2026"])
        tap(app.buttons["stampStyle_Food"])
        tap(app.buttons["stampPreview"])
        XCTAssertTrue(app.buttons["stampSubmit"].waitForExistence(timeout: 6))
        let card = app.descendants(matching: .any)["stampPreviewCard"].firstMatch
        XCTAssertTrue(card.staticTexts["May 2026"].exists)
        XCTAssertTrue(card.staticTexts["Food"].exists)
        XCTAssertFalse(card.staticTexts["Art"].exists)
        XCTAssertFalse(card.staticTexts[selected].exists)
        tap(app.buttons["stampSubmit"])
        let stop = app.buttons["stopStamp_JP"]
        XCTAssertTrue(stop.waitForExistence(timeout: 8))
        XCTAssertEqual(counts.label, "7 countries · 8 visits")
        XCTAssertTrue(app.descendants(matching: .any)["manageSharedVisits"].firstMatch.exists)
        XCTAssertFalse(app.buttons["What Jun sees"].exists)
        XCTAssertFalse(app.staticTexts["Kyoto"].exists)
        tap(app.buttons["sendExcerpt_JP"])
        let preview = app.buttons["excerptPreview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 6))
        XCTAssertFalse(preview.isEnabled)
        tap(app.buttons["stampExcerpt_1"])
        tap(preview)
        let text = app.staticTexts["excerptText"]
        XCTAssertTrue(text.waitForExistence(timeout: 6))
        XCTAssertEqual(text.label, selected)
        XCTAssertTrue(app.buttons["excerptShare"].exists)
        if ProcessInfo.processInfo.environment["WORLDNICHE_EXCERPT_SHEET"] == "1" {
            tap(app.buttons["excerptShare"])
            let sheet = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Copy' OR label == 'Save to Files'")).firstMatch
            XCTAssertTrue(sheet.waitForExistence(timeout: 10))
            // Dismiss the native activity sheet without choosing an app or recipient.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
            XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        }
        tap(app.navigationBars["Preview"].buttons.firstMatch)
        tap(app.buttons["Close"])
        tap(stop)
        // The confirmation can be a popover. Exclude the identically labelled row beneath it.
        let confirmation = NSPredicate(format: "label == 'Stop sharing' AND identifier != 'stopStamp_JP'")
        tap(app.buttons.matching(confirmation).firstMatch)
        XCTAssertTrue(app.staticTexts["passportNotice"].waitForExistence(timeout: 6))
        XCTAssertFalse(stop.exists)
        XCTAssertFalse(app.descendants(matching: .any)["manageSharedVisits"].firstMatch.exists)
        XCTAssertEqual(counts.label, "7 countries · 8 visits")
    }

    @MainActor func testLegacyReaderHasNoTravelAndCanStillManageFriendship() {
        let app = profile()
        let row = app.buttons[sam]
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        XCTAssertFalse(row.label.contains("Private passport"))
        tap(row)
        let empty = app.staticTexts["No stamps to show"]
        XCTAssertTrue(empty.waitForExistence(timeout: 6))
        XCTAssertFalse(app.descendants(matching: .any)["sharedVisitTotals"].exists)
        XCTAssertFalse(app.staticTexts["Japan"].exists)
        XCTAssertFalse(app.staticTexts["Morocco"].exists)
        XCTAssertFalse(app.buttons["What Sam sees"].exists)
        XCTAssertFalse(app.buttons["Both visited"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["friendFeaturedStamps"].exists)
        XCTAssertTrue(app.buttons["sharePassportVisit"].exists)
        tap(app.buttons["Friend options"])
        for option in ["Report profile", "Remove friend", "Block person"] {
            XCTAssertTrue(app.buttons[option].waitForExistence(timeout: 4))
        }
    }

    @MainActor func testUnavailableServiceNeverFallsBackToReadings() {
        for mode in ["passports-old", "passports-offline"] {
            let app = profile(mode)
            tap(app.buttons[jun])
            let unavailable = app.descendants(matching: .any)["friendPassportUnavailable"].firstMatch
            XCTAssertTrue(unavailable.waitForExistence(timeout: 8))
            XCTAssertFalse(app.buttons["Try again"].exists)
            XCTAssertFalse(app.descendants(matching: .any)["sharedVisitTotals"].exists)
            XCTAssertFalse(app.buttons["sharePassportVisit"].exists)
            XCTAssertTrue(app.buttons["Friend options"].exists)
            app.terminate()
        }
    }
}
