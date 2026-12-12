import XCTest

final class TravelUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor private func launch(_ mode: String = "travel", account: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-worldniche-skip-intro", "-worldniche-reading-fixture", "ready",
                               account ? "-worldniche-social-fixture" : "-worldniche-journal-fixture", mode]
        app.launch()
        XCTAssertTrue(app.buttons["landingCountry"].waitForExistence(timeout: 15))
        if ProcessInfo.processInfo.environment["WORLDNICHE_UI_TEST_DISPLAY_ID"] == "3" {
            XCTAssertGreaterThan(min(app.frame.width, app.frame.height), 600, "Use the unfolded Duo display")
        }
        return app
    }

    @MainActor private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.exists || element.waitForExistence(timeout: 6), "\(element)", file: file, line: line)
        element.tap()
    }

    @MainActor private func capture(_ title: String, _ view: XCUIElement) {
        let image = XCTAttachment(screenshot: view.screenshot())
        image.name = title
        image.lifetime = .keepAlways
        add(image)
    }

    @MainActor func testEmptyJournalAllowsManualVisitWhenTravelSyncIsUnavailable() {
        let app = launch("legacy-travel", account: true)
        tap(app.buttons["Journal"].firstMatch)
        let refresh = app.buttons["refreshTravel"]
        XCTAssertTrue(refresh.waitForExistence(timeout: 6))
        tap(refresh)
        XCTAssertTrue(refresh.waitForExistence(timeout: 6))
        // The fixture returns a missing RPC after half a second. A remount must not start another pull.
        XCTAssertFalse(refresh.waitForNonExistence(timeout: 1.5))
        XCTAssertTrue(app.staticTexts["Where have you been?"].exists)
        tap(app.buttons["journalLogVisit"])
        tap(app.buttons["pickVisitCountry"])
        let search = app.searchFields.firstMatch
        tap(search)
        search.typeText("Tokyo")
        tap(app.buttons["countryRow_JP"])
        tap(app.buttons["saveVisit"])
        XCTAssertTrue(app.buttons["editVisit_JP"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["Your changes are saved on this device. Try syncing again when connected."].waitForExistence(timeout: 6))
    }

    @MainActor func testPassportCountsRepeatVisitsAndUnknownDates() {
        let app = launch()
        tap(app.buttons["Passport"].firstMatch)
        let visits = app.staticTexts["passportVisits"]
        XCTAssertTrue(visits.waitForExistence(timeout: 6))
        XCTAssertEqual(visits.label, "7")
        XCTAssertEqual(app.staticTexts["passportCountries"].label, "6")
        capture("Lifetime passport", app.scrollViews["passportScroll"])
        tap(app.buttons["passportPeriod"])
        tap(app.buttons["2025"])
        XCTAssertEqual(visits.label, "3")
        XCTAssertEqual(app.staticTexts["passportCountries"].label, "2")
        tap(app.buttons["stamp_FR"])
        XCTAssertEqual(app.buttons.matching(identifier: "editVisit_FR").count, 2)
        tap(app.buttons["Done"])
        tap(app.buttons["sharePassport"])
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS '2 countries'")).firstMatch.waitForExistence(timeout: 4))
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Lyon'")).firstMatch.exists)
    }

    @MainActor func testReadingIsSeparateFromVisitsAndLogEditDelete() {
        let app = launch("reset")
        tap(app.buttons["Passport"].firstMatch)
        XCTAssertEqual(app.staticTexts["passportVisits"].label, "0")
        tap(app.buttons["Explore"].firstMatch)
        tap(app.buttons["landingCountry"])
        tap(app.buttons["countryLogVisit"])
        tap(app.buttons["visitRating5"])
        tap(app.buttons["saveVisit"])
        XCTAssertTrue(app.descendants(matching: .any)["countryVisitCount"].firstMatch.waitForExistence(timeout: 4))
        tap(app.navigationBars["A little more local"].buttons["Close"])
        tap(app.buttons["Journal"].firstMatch)
        tap(app.buttons["editVisit_MA"])
        let place = app.textFields["visitCity"]
        tap(place)
        place.typeText("Rabat")
        tap(app.buttons["saveVisit"])
        XCTAssertTrue(app.staticTexts["Rabat"].waitForExistence(timeout: 6))
        app.terminate()
        let resumed = launch("resume")
        tap(resumed.buttons["Journal"].firstMatch)
        XCTAssertTrue(resumed.staticTexts["Rabat"].waitForExistence(timeout: 6))
        tap(resumed.buttons["editVisit_MA"])
        let form = resumed.descendants(matching: .any)["visitForm"].firstMatch
        for _ in 0..<4 where !resumed.buttons["deleteVisit"].isHittable { form.swipeUp() }
        tap(resumed.buttons["deleteVisit"])
        tap(resumed.alerts.buttons["Delete"])
        XCTAssertTrue(resumed.staticTexts["Where have you been?"].waitForExistence(timeout: 6))
        tap(resumed.buttons["Explore"].firstMatch)
        tap(resumed.buttons["openSaved"])
        XCTAssertTrue(resumed.buttons["journalNote_MA"].waitForExistence(timeout: 6))
    }

    @MainActor func testJournalRankingAndPhotoPrivacy() {
        let app = launch()
        tap(app.buttons["Journal"].firstMatch)
        capture("Journal timeline", app.scrollViews["visitTimeline"])
        tap(app.buttons["Rank countries"])
        XCTAssertFalse(app.buttons["rankCountry_FR"].exists)
        tap(app.buttons["rankOptions_FR"])
        tap(app.buttons["Move to first"])
        XCTAssertTrue(app.descendants(matching: .any)["rank_1_FR"].firstMatch.waitForExistence(timeout: 5))
        tap(app.buttons["rankCountry_MA"])
        capture("Private country order", app.buttons["rankOptions_MA"])
        app.terminate()
        let second = launch("resume")
        tap(second.buttons["Journal"].firstMatch)
        tap(second.buttons["Rank countries"])
        XCTAssertTrue(second.descendants(matching: .any)["rank_1_FR"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(second.buttons["rankOptions_MA"].exists)
        tap(second.buttons["Timeline"])
        tap(second.buttons["visitShare_JP"])
        tap(second.buttons["makePostcard"])
        let preview = second.images["postcardPreview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 8))
        XCTAssertTrue(preview.label.contains("0 photos"))
        tap(second.buttons["postcardPhoto0"])
        XCTAssertTrue(preview.label.contains("1 photo."))
        XCTAssertFalse(preview.label.contains("Kyoto"))
        capture("Selected photo preview", preview)
        tap(second.buttons["closePostcard"])
        tap(second.buttons["visitPhotos_JP"])
        tap(second.buttons["rotateVisitPhoto"])
        tap(second.buttons["removeVisitPhoto"])
        tap(second.alerts.buttons["Remove photo"])
        XCTAssertFalse(second.buttons["removeVisitPhoto"].exists)
    }

    @MainActor func testJournalSearchAndPersonalSuggestions() {
        let app = launch("reading-reset")
        tap(app.buttons["Journal"].firstMatch)
        tap(app.buttons["journalLogVisit"])
        tap(app.buttons["pickVisitCountry"])
        let search = app.searchFields.firstMatch
        tap(search)
        search.typeText("Tokyo")
        tap(app.buttons["countryRow_JP"])
        tap(app.buttons["visitPrecision"])
        tap(app.buttons["Year"])
        tap(app.buttons["saveVisit"])
        XCTAssertTrue(app.buttons["editVisit_JP"].waitForExistence(timeout: 6))
        tap(app.buttons["Explore"].firstMatch)
        tap(app.buttons["whereNext"])
        tap(app.buttons["suggestionPreferences"])
        tap(app.buttons["interest_Food"])
        tap(app.buttons["applySuggestions"])
        let pick = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'suggestedCountry_'")).firstMatch
        XCTAssertTrue(pick.waitForExistence(timeout: 8))
        XCTAssertNotEqual(pick.identifier, "suggestedCountry_JP")
        capture("Personal suggestions", pick)
    }

    @MainActor func testJournalReviewAndSelectedFriendPostcard() {
        let app = launch("marketing", account: true)
        tap(app.buttons["landingCountry"])
        tap(app.buttons["countryLogVisit"])
        tap(app.buttons["saveVisit"])
        tap(app.navigationBars["A little more local"].buttons["Close"])
        tap(app.buttons["Journal"].firstMatch)
        tap(app.buttons["visitReview_MA"])
        tap(app.buttons["writeReview"])
        tap(app.buttons["reviewStars5"])
        tap(app.buttons["reviewTrip"])
        tap(app.buttons["Solo"])
        tap(app.buttons["reviewHighlight"])
        tap(app.buttons["Food"])
        let publish = app.buttons["publishReview"]
        if !publish.isHittable { app.swipeUp() }
        tap(publish)
        tap(app.buttons["deleteReview"])
        tap(app.buttons["Delete review"])
        XCTAssertTrue(app.buttons["writeReview"].waitForExistence(timeout: 6))
        tap(app.navigationBars["Traveler reviews"].buttons["Close"])
        tap(app.buttons["visitShare_MA"])
        tap(app.buttons["sendPostcard"])
        tap(app.buttons["chooseFriend-33333333-3333-4333-8333-333333333333"])
        if !app.buttons["sharePostcard"].isHittable { app.buttons["chooseFriend-33333333-3333-4333-8333-333333333333"].swipeUp() }
        tap(app.buttons["sharePostcard"])
        XCTAssertTrue(app.staticTexts["Postcard shared"].waitForExistence(timeout: 6))
        tap(app.buttons["Close"].firstMatch)
        tap(app.buttons["friendPostcards"])
        tap(app.buttons["Sent"])
        tap(app.buttons["revokePostcard"])
        tap(app.buttons["Stop sharing"])
        XCTAssertTrue(app.staticTexts["Sharing stopped."].waitForExistence(timeout: 6))
    }
}
