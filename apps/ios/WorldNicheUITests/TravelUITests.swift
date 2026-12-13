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

    @MainActor private func visit(_ country: String, containing text: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "editVisit_" + country, text)).firstMatch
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
        let empty = app.scrollViews["emptyTravelJournal"]
        let offline = app.staticTexts["Couldn’t check for updates. Try again when connected."]
        XCTAssertTrue(empty.waitForExistence(timeout: 6))
        XCTAssertTrue(offline.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["refreshTravel"].exists)
        empty.swipeDown()
        // A failed refresh must not immediately start another pull.
        XCTAssertTrue(offline.waitForExistence(timeout: 6))
        XCTAssertFalse(empty.waitForNonExistence(timeout: 1.5))
        XCTAssertTrue(app.staticTexts["Where have you been?"].exists)
        tap(app.buttons["journalLogVisit"])
        tap(app.buttons["pickVisitCountry"])
        let search = app.searchFields.firstMatch
        tap(search)
        search.typeText("Tokyo")
        tap(app.buttons["countryRow_JP"])
        tap(app.buttons["saveVisit"])
        tap(app.buttons["skipNewRanking"])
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
        tap(app.buttons["saveNewRanking"])
        XCTAssertTrue(app.descendants(matching: .any)["countryVisitCount"].firstMatch.waitForExistence(timeout: 4))
        tap(app.navigationBars["A little more local"].buttons["Close"])
        tap(app.buttons["Journal"].firstMatch)
        tap(app.buttons["editVisit_MA"])
        let place = app.textFields["visitCity"]
        tap(place)
        place.typeText("Rabat")
        tap(app.buttons["saveVisit"])
        XCTAssertTrue(visit("MA", containing: "Rabat", in: app).waitForExistence(timeout: 6))
        app.terminate()
        let resumed = launch("resume")
        tap(resumed.buttons["Journal"].firstMatch)
        XCTAssertTrue(visit("MA", containing: "Rabat", in: resumed).waitForExistence(timeout: 6))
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

    @MainActor func testSwipeDeletesOneVisitOrTheWholeCountry() {
        let app = launch("travel-repeat")
        tap(app.buttons["Journal"].firstMatch)
        let lyon = visit("FR", containing: "Lyon", in: app)
        XCTAssertTrue(lyon.waitForExistence(timeout: 6))
        lyon.swipeLeft()
        tap(app.buttons["deleteOne_FR"].firstMatch)
        XCTAssertTrue(app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS 'manually'")).firstMatch.exists)
        tap(app.alerts.buttons["Delete"])
        XCTAssertTrue(lyon.waitForNonExistence(timeout: 6))
        XCTAssertTrue(visit("FR", containing: "Paris", in: app).exists)
        tap(app.buttons["Rank countries"])
        let france = app.descendants(matching: .any)["rank_1_FR"].firstMatch
        XCTAssertTrue(france.waitForExistence(timeout: 6))
        france.swipeLeft()
        tap(app.buttons["unrank_FR"])
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertTrue(app.descendants(matching: .any)["rank_1_JP"].firstMatch.waitForExistence(timeout: 6))
        tap(app.buttons["rankCountry_FR"])
        let moved = app.descendants(matching: .any)["rank_2_FR"].firstMatch
        XCTAssertTrue(moved.waitForExistence(timeout: 6))
        moved.swipeLeft()
        tap(app.buttons["deleteCountry_FR"])
        XCTAssertTrue(app.alerts.staticTexts["Delete 2 visits to France?"].exists)
        tap(app.alerts.buttons["Delete"])
        XCTAssertTrue(app.descendants(matching: .any)["rank_1_JP"].firstMatch.waitForExistence(timeout: 6))
        tap(app.buttons["Passport"].firstMatch)
        XCTAssertEqual(app.staticTexts["passportVisits"].label, "1")
        XCTAssertFalse(app.buttons["stamp_FR"].exists)
    }

    @MainActor func testStampDeletionOnlyAffectsSelectedYear() {
        let app = launch("travel-repeat")
        tap(app.buttons["Passport"].firstMatch)
        tap(app.buttons["passportPeriod"])
        tap(app.buttons["2025"])
        let stamp = app.buttons["stamp_FR"]
        XCTAssertTrue(stamp.waitForExistence(timeout: 6))
        if !stamp.isHittable { app.scrollViews["passportScroll"].swipeUp() }
        stamp.press(forDuration: 0.85)
        tap(app.buttons["deleteStamp_FR"])
        XCTAssertTrue(app.alerts.staticTexts["Delete 2 visits to France in 2025?"].exists)
        tap(app.alerts.buttons["Cancel"])
        XCTAssertEqual(app.staticTexts["passportVisits"].label, "2")
        stamp.press(forDuration: 0.85)
        tap(app.buttons["deleteStamp_FR"])
        tap(app.alerts.buttons["Delete"])
        let remaining = app.buttons.matching(NSPredicate(format: "identifier == 'stamp_FR' AND label CONTAINS '2024'")).firstMatch
        XCTAssertTrue(remaining.waitForExistence(timeout: 6))
        XCTAssertEqual(app.staticTexts["passportCountries"].label, "2")
        tap(app.buttons["Journal"].firstMatch)
        XCTAssertTrue(visit("FR", containing: "Nice", in: app).waitForExistence(timeout: 6))
        XCTAssertFalse(visit("FR", containing: "Lyon", in: app).exists)
        XCTAssertFalse(visit("FR", containing: "Paris", in: app).exists)
    }

    @MainActor func testJournalRankingAndPhotoPrivacy() {
        let app = launch()
        tap(app.buttons["Journal"].firstMatch)
        capture("Journal timeline", app.descendants(matching: .any)["visitTimeline"].firstMatch)
        tap(app.buttons["Rank countries"])
        XCTAssertFalse(app.buttons["rankCountry_FR"].exists)
        RankingGesture.move("FR", before: "JP", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["rank_1_FR"].firstMatch.waitForExistence(timeout: 5))
        tap(app.buttons["rankCountry_MA"])
        let morocco = app.descendants(matching: .any)["rank_3_MA"].firstMatch
        XCTAssertTrue(morocco.waitForExistence(timeout: 6))
        capture("Private country order", morocco)
        app.terminate()
        let second = launch("resume")
        tap(second.buttons["Journal"].firstMatch)
        tap(second.buttons["Rank countries"])
        XCTAssertTrue(second.descendants(matching: .any)["rank_1_FR"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(second.descendants(matching: .any)["rank_3_MA"].firstMatch.exists)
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
        tap(app.buttons["skipNewRanking"])
        XCTAssertTrue(app.buttons["editVisit_JP"].waitForExistence(timeout: 6))
        tap(app.buttons["Explore"].firstMatch)
        tap(app.buttons["suggestionPreferences"])
        tap(app.buttons["skipStyle"])
        tap(app.buttons["showInterests"])
        tap(app.buttons["interest_Food"])
        tap(app.buttons["applySuggestions"])
        tap(app.buttons["spinButton"])
        XCTAssertTrue(app.staticTexts["matchReason"].waitForExistence(timeout: 8))
        let pick = app.buttons["landingCountry"]
        XCTAssertFalse(pick.label.contains("Japan"))
        capture("Personal suggestion", app)
    }

    @MainActor private func chooseStyle(_ app: XCUIApplication, choices: [String]) {
        tap(app.buttons["suggestionPreferences"])
        for choice in choices {
            tap(app.buttons["choose_\(choice)"])
        }
        XCTAssertTrue(app.staticTexts["travelPersona"].waitForExistence(timeout: 5))
    }

    @MainActor func testWhereNextFromAnEmptyPassport() {
        let app = launch("reading-reset")
        let spin = app.buttons["spinButton"]
        XCTAssertEqual(spin.label, "Where next?")
        XCTAssertFalse(app.buttons["whereNext"].exists)
        chooseStyle(app, choices: ["linger", "wander", "quiet", "streets"])
        XCTAssertEqual(app.staticTexts["travelPersona"].label, "The Regular")
        XCTAssertTrue(app.staticTexts["pickPrivacy"].label.contains("no personal data"))
        XCTAssertEqual(app.buttons["applySuggestions"].label, "Personalize on this device")
        capture("Travel style", app)
        tap(app.buttons["applySuggestions"])
        tap(spin)
        let reason = app.staticTexts["matchReason"]
        XCTAssertTrue(reason.waitForExistence(timeout: 8))
        let landing = app.buttons["landingCountry"]
        let first = landing.label
        XCTAssertTrue(["Portugal", "Vietnam", "Italy"].contains(where: first.contains), first)
        XCTAssertFalse(reason.label.isEmpty)
        XCTAssertFalse(app.staticTexts["countryTitle"].exists)
        XCTAssertFalse(app.staticTexts["pickSource"].exists)
        capture("First match", app)
        tap(landing)
        XCTAssertTrue(app.staticTexts["countryTitle"].waitForExistence(timeout: 8))
        XCTAssertTrue(first.contains(app.staticTexts["countryTitle"].label))
        tap(app.navigationBars["A little more local"].buttons["Close"])
        tap(spin)
        XCTAssertTrue(reason.waitForExistence(timeout: 8))
        XCTAssertNotEqual(first, landing.label)
        capture("Spin again", app)
        tap(app.buttons["likePick"])
        XCTAssertEqual(app.buttons["likePick"].label, "Undo like")
        let passed = landing.label
        tap(app.buttons["passPick"])
        XCTAssertTrue(reason.waitForExistence(timeout: 8))
        XCTAssertNotEqual(passed, landing.label)
        tap(app.buttons["Passport"].firstMatch)
        XCTAssertTrue(app.staticTexts["passportVisits"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.staticTexts["passportVisits"].label, "0")
        tap(app.buttons["Explore"].firstMatch)
        tap(app.buttons["suggestionPreferences"])
        let reset = app.buttons["resetStyle"]
        if !reset.isHittable { app.swipeUp() }
        tap(reset)
        tap(app.buttons["Turn off and erase"])
        XCTAssertTrue(spin.wait(for: \.label, toEqual: "Where next?", timeout: 6))
        XCTAssertFalse(reason.exists)
    }

    @MainActor func testWhereNextOfflineFeedbackRequiresConsent() {
        let app = launch("gate-offline", account: true)
        tap(app.buttons["spinButton"])
        let reason = app.staticTexts["matchReason"]
        XCTAssertTrue(reason.waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["pickSource"].label, "AI-curated collection")
        let original = app.buttons["landingCountry"].label
        tap(app.buttons["likePick"])
        tap(app.alerts.buttons["Cancel"])
        XCTAssertEqual(app.buttons["likePick"].label, "More like this")
        tap(app.buttons["passPick"])
        tap(app.alerts.buttons["Personalize"])
        XCTAssertTrue(reason.waitForExistence(timeout: 8))
        let next = app.buttons["landingCountry"].label
        XCTAssertNotEqual(original, next)
        for visited in ["France", "Japan", "Brazil", "United States", "New Zealand", "Morocco"] {
            XCTAssertFalse(next.contains(visited))
        }
        XCTAssertFalse(app.staticTexts["pickSource"].exists)
        app.terminate()
        let resumed = launch("gate-resume", account: true)
        tap(resumed.buttons["suggestionPreferences"])
        XCTAssertTrue(resumed.buttons["clearFeedback"].waitForExistence(timeout: 6))
        XCTAssertFalse(resumed.staticTexts["aiStatus"].exists)
    }

    @MainActor func testWhereNextCloudIsSeparateAndRevocable() {
        let app = launch("where-next", account: true)
        chooseStyle(app, choices: ["roam", "plan", "social", "wild"])
        XCTAssertEqual(app.staticTexts["travelPersona"].label, "The Expedition Leader")
        let personalize = app.buttons["aiPreferences"]
        XCTAssertEqual(personalize.label, "Personalize with OpenAI")
        XCTAssertFalse(app.buttons["grantAI"].exists)
        tap(personalize)
        let disclosure = app.staticTexts["aiDisclosure"]
        XCTAssertTrue(disclosure.waitForExistence(timeout: 6))
        XCTAssertTrue(disclosure.label.contains("visited and ranked countries"))
        XCTAssertTrue(disclosure.label.contains("notes and photos stay out"))
        XCTAssertEqual(app.buttons["grantAI"].label, "Allow OpenAI and save")
        tap(app.buttons["cancelAI"])
        XCTAssertTrue(personalize.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertFalse(app.staticTexts["aiStatus"].exists)
        XCTAssertEqual(personalize.label, "Personalize with OpenAI")
        tap(personalize)
        tap(app.buttons["grantAI"])
        let edit = app.buttons["suggestionPreferences"]
        XCTAssertTrue(edit.wait(for: \.isHittable, toEqual: true, timeout: 6))
        tap(edit)
        XCTAssertTrue(app.staticTexts["aiStatus"].wait(for: \.label, toEqual: "Simulated AI picks", timeout: 12))
        tap(app.buttons["applySuggestions"])
        tap(app.buttons["spinButton"])
        XCTAssertTrue(app.staticTexts["pickSource"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["pickSource"].label, "Simulated AI pick")
        XCTAssertTrue(app.buttons["landingCountry"].label.contains("Slovenia"))
        tap(edit)
        XCTAssertTrue(personalize.wait(for: \.label, toEqual: "Manage OpenAI personalization", timeout: 6))
        tap(personalize)
        XCTAssertTrue(app.buttons["revokeAI"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["grantAI"].exists)
        tap(app.buttons["revokeAI"])
        XCTAssertTrue(app.buttons["applySuggestions"].wait(for: \.label, toEqual: "Save changes on this device", timeout: 6))
        tap(app.buttons["applySuggestions"])
        tap(app.buttons["spinButton"])
        XCTAssertTrue(app.staticTexts["matchReason"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["pickSource"].exists)
    }

    @MainActor func testJournalReviewAndSelectedFriendPostcard() {
        let app = launch("marketing", account: true)
        tap(app.buttons["landingCountry"])
        tap(app.buttons["countryLogVisit"])
        tap(app.buttons["visitRating3"])
        tap(app.buttons["saveVisit"])
        tap(app.buttons["skipNewRanking"])
        tap(app.navigationBars["A little more local"].buttons["Close"])
        tap(app.buttons["Journal"].firstMatch)
        let privateRating = visit("MA", containing: "My rating 3/5", in: app)
        XCTAssertTrue(privateRating.waitForExistence(timeout: 6))
        tap(app.buttons["visitStar_MA_4"])
        XCTAssertTrue(app.buttons["reviewStars4"].wait(for: \.isSelected, toEqual: true, timeout: 6))
        XCTAssertFalse(app.buttons["publishReview"].isEnabled)
        tap(app.buttons["reviewStars5"])
        tap(app.buttons["reviewTrip"])
        tap(app.buttons["Solo"])
        tap(app.buttons["reviewHighlight"])
        tap(app.buttons["Food"])
        let publish = app.buttons["publishReview"]
        if !publish.isHittable { app.swipeUp() }
        tap(publish)
        XCTAssertTrue(app.buttons["editReview"].waitForExistence(timeout: 6))
        tap(app.navigationBars["Traveler reviews"].buttons["Close"])
        XCTAssertTrue(app.buttons["visitStar_MA_5"].wait(for: \.isSelected, toEqual: true, timeout: 6))
        XCTAssertTrue(privateRating.exists)
        tap(app.buttons["visitStar_MA_2"])
        XCTAssertTrue(app.buttons["reviewStars2"].wait(for: \.isSelected, toEqual: true, timeout: 6))
        XCTAssertEqual(publish.label, "Publish changes")
        tap(publish)
        XCTAssertTrue(app.buttons["editReview"].waitForExistence(timeout: 6))
        tap(app.navigationBars["Traveler reviews"].buttons["Close"])
        XCTAssertTrue(app.buttons["visitStar_MA_2"].wait(for: \.isSelected, toEqual: true, timeout: 6))
        XCTAssertTrue(privateRating.exists)
        tap(app.buttons["visitStar_MA_1"])
        XCTAssertTrue(app.buttons["reviewStars1"].wait(for: \.isSelected, toEqual: true, timeout: 6))
        tap(app.navigationBars["Edit review"].buttons["Cancel"])
        tap(app.buttons["deleteReview"])
        tap(app.buttons["Delete review"])
        XCTAssertTrue(app.buttons["writeReview"].waitForExistence(timeout: 6))
        tap(app.navigationBars["Traveler reviews"].buttons["Close"])
        XCTAssertTrue(app.buttons["visitStar_MA_2"].wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertFalse(app.buttons["visitStar_MA_2"].isSelected)
        XCTAssertTrue(privateRating.exists)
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
