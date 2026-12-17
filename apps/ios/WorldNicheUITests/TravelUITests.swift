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

    @MainActor func testPassportEventPreservesVisitDraft() {
        let app = launch()
        let event = URL(string: "worldniche-event://passport")!
        tap(app.buttons["Journal"].firstMatch)
        tap(app.buttons["editVisit_JP"])
        let place = app.textFields["visitCity"]
        tap(place)
        place.typeText(" Station")
        XCUIDevice.shared.system.open(event)
        XCTAssertEqual(place.value as? String, "Kyoto Station")
        tap(app.buttons["cancelVisit"])
        XCTAssertTrue(visit("JP", containing: "Kyoto", in: app).wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCUIDevice.shared.system.open(event)
        XCTAssertTrue(app.staticTexts["passportVisits"].wait(for: \.label, toEqual: "7", timeout: 8))
        XCTAssertEqual(app.staticTexts["passportCountries"].label, "6")
    }

    @MainActor func testPassportCountsRepeatVisitsAndUnknownDates() {
        let app = launch()
        tap(app.buttons["Passport"].firstMatch)
        let visits = app.staticTexts["passportVisits"]
        XCTAssertTrue(visits.waitForExistence(timeout: 6))
        XCTAssertEqual(visits.label, "7")
        XCTAssertEqual(app.staticTexts["passportCountries"].label, "6")
        let scroll = app.scrollViews["passportScroll"]
        capture("Lifetime passport", scroll)
        scroll.swipeUp()
        let france = app.buttons["stamp_FR"]
        XCTAssertTrue(france.label.contains("France"))
        XCTAssertTrue(france.label.contains("2 visits"))
        XCTAssertTrue(france.label.contains("13 NOV 2025"))
        XCTAssertTrue(app.buttons["stamp_NZ"].label.contains("DATE UNKNOWN"))
        capture("Country stamps", app)
        scroll.swipeDown()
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
        let app = launch("where-next", account: true)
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
        tap(app.buttons["grantAI"])
        XCTAssertTrue(app.staticTexts["matchReason"].waitForExistence(timeout: 12))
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
        let app = launch("where-next", account: true)
        let spin = app.buttons["spinButton"]
        XCTAssertEqual(spin.label, "Where next?")
        XCTAssertFalse(app.buttons["whereNext"].exists)
        chooseStyle(app, choices: ["linger", "wander", "quiet", "streets"])
        XCTAssertEqual(app.staticTexts["travelPersona"].label, "The Regular")
        XCTAssertFalse(app.buttons["Personalize on this device"].exists)
        XCTAssertEqual(app.buttons["applySuggestions"].label, "Personalize")
        capture("Travel style", app)
        tap(app.buttons["applySuggestions"])
        tap(app.buttons["grantAI"])
        let reason = app.staticTexts["matchReason"]
        XCTAssertTrue(reason.waitForExistence(timeout: 12))
        let landing = app.buttons["landingCountry"]
        let first = landing.label
        XCTAssertTrue(first.contains("Slovenia"), first)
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
        tap(app.buttons["Clear style"])
        XCTAssertTrue(spin.wait(for: \.label, toEqual: "Where next?", timeout: 6))
        XCTAssertFalse(reason.exists)
    }

    @MainActor func testWhereNextOfflineFeedbackRequiresConsent() {
        let app = launch("gate-offline", account: true)
        tap(app.buttons["spinButton"])
        let reason = app.staticTexts["matchReason"]
        XCTAssertTrue(reason.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["pickSource"].exists)
        let original = app.buttons["landingCountry"].label
        tap(app.buttons["likePick"])
        tap(app.buttons["cancelAI"])
        XCTAssertEqual(app.buttons["likePick"].label, "More like this")
        tap(app.buttons["passPick"])
        tap(app.buttons["grantAI"])
        XCTAssertTrue(reason.waitForExistence(timeout: 8))
        XCTAssertNotEqual(original, app.buttons["landingCountry"].label)
        XCTAssertFalse(app.staticTexts["personalPicksNotice"].exists)
        XCTAssertFalse(app.staticTexts["Connect to turn on personal picks."].exists)
        XCTAssertFalse(app.staticTexts["pickSource"].exists)
        app.terminate()
        let resumed = launch("gate-resume", account: true)
        tap(resumed.buttons["suggestionPreferences"])
        XCTAssertTrue(resumed.buttons["clearFeedback"].waitForExistence(timeout: 6))
        XCTAssertEqual(resumed.buttons["applySuggestions"].label, "Personalize")
        XCTAssertFalse(resumed.staticTexts["aiStatus"].exists)
    }

    @MainActor func testWhereNextDeclineKeepsSpinsShared() {
        let app = launch("where-next-visits", account: true)
        let spin = app.buttons["spinButton"]
        XCTAssertTrue(spin.wait(for: \.isHittable, toEqual: true, timeout: 8))
        tap(spin)
        tap(app.buttons["cancelAI"])
        let reason = app.staticTexts["matchReason"]
        XCTAssertTrue(reason.waitForExistence(timeout: 8))
        let first = app.buttons["landingCountry"].label
        tap(spin)
        XCTAssertTrue(reason.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["aiDisclosure"].exists)
        XCTAssertNotEqual(first, app.buttons["landingCountry"].label)
        tap(app.buttons["suggestionPreferences"])
        tap(app.buttons["skipStyle"])
        tap(app.buttons["applySuggestions"])
        tap(app.buttons["grantAI"])
        XCTAssertTrue(spin.wait(for: \.label, toEqual: "Spinning…", timeout: 6))
        XCTAssertTrue(reason.waitForExistence(timeout: 12))
        XCTAssertFalse(app.buttons["landingCountry"].label.contains("Japan"))
        tap(app.buttons["suggestionPreferences"])
        XCTAssertTrue(app.buttons["applySuggestions"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.buttons["applySuggestions"].label, "Save changes")
    }

    @MainActor func testWhereNextCloudIsSeparateAndRevocable() {
        let app = launch("where-next-ranked", account: true)
        let spin = app.buttons["spinButton"]
        XCTAssertFalse(app.buttons["useRankings"].exists)
        XCTAssertTrue(spin.wait(for: \.isHittable, toEqual: true, timeout: 8))
        tap(spin)
        let disclosure = app.staticTexts["aiDisclosure"]
        XCTAssertTrue(disclosure.waitForExistence(timeout: 6))
        XCTAssertTrue(disclosure.label.contains("OpenAI"))
        XCTAssertTrue(disclosure.label.contains("rankings"))
        let details = app.staticTexts["picksDataDetails"]
        XCTAssertFalse(details.exists)
        capture("Personal picks permission", app)
        tap(app.buttons["picksData"])
        XCTAssertTrue(details.waitForExistence(timeout: 6))
        XCTAssertTrue(details.label.contains("OpenAI"))
        XCTAssertTrue(details.label.contains("rankings"))
        XCTAssertTrue(details.label.contains("ratings"))
        capture("Personal picks disclosure", app)
        tap(app.buttons["picksData"])
        XCTAssertTrue(details.waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.descendants(matching: .any)["picksPrivacy"].firstMatch.exists)
        XCTAssertEqual(app.buttons["grantAI"].label, "Allow")
        tap(app.buttons["grantAI"])
        XCTAssertTrue(spin.wait(for: \.label, toEqual: "Spinning…", timeout: 6))
        XCTAssertFalse(spin.isEnabled)
        XCTAssertFalse(app.staticTexts["personalPicksNotice"].exists)
        let reason = app.staticTexts["matchReason"]
        XCTAssertTrue(reason.waitForExistence(timeout: 12))
        XCTAssertTrue(spin.isEnabled)
        XCTAssertTrue(app.buttons["landingCountry"].label.contains("South Korea"))
        XCTAssertFalse(app.staticTexts["pickSource"].exists)
        capture("Japan ranked first", app)
        tap(app.buttons["Journal"].firstMatch)
        tap(app.buttons["Rank countries"])
        let elements = app.descendants(matching: .any)
        let france = elements["rank_2_FR"].firstMatch
        XCTAssertTrue(france.waitForExistence(timeout: 6))
        // Earlier ranking lists support the same long press on the row itself.
        let handles = elements["rankHandle_FR"].firstMatch.exists
        let source = handles ? elements["rankHandle_FR"].firstMatch : france
        let target = elements[handles ? "rankHandle_JP" : "rank_1_JP"].firstMatch
        let start = source.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
        start.press(forDuration: 0.75, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(elements["rank_1_FR"].firstMatch.waitForExistence(timeout: 5))
        tap(app.buttons["Explore"].firstMatch)
        XCTAssertTrue(spin.wait(for: \.isHittable, toEqual: true, timeout: 6))
        // Watch through the two-second refresh debounce before requesting the next pick.
        XCTAssertFalse(app.staticTexts["personalPicksNotice"].waitForExistence(timeout: 3))
        XCTAssertEqual(spin.label, "Where next?")
        XCTAssertFalse(reason.exists)
        tap(spin)
        XCTAssertTrue(reason.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["landingCountry"].label.contains("Slovenia"))
        capture("France ranked first", app)
        tap(app.buttons["suggestionPreferences"])
        tap(app.buttons["pickOptions"])
        tap(app.buttons["revokeAI"])
        XCTAssertTrue(spin.wait(for: \.isHittable, toEqual: true, timeout: 6))
        tap(spin)
        XCTAssertTrue(reason.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["pickSource"].exists)
        tap(app.buttons["likePick"])
        XCTAssertTrue(disclosure.waitForExistence(timeout: 6))
        tap(app.buttons["cancelAI"])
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
