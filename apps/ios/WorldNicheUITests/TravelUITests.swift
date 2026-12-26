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

    @MainActor private func logTokyo(_ app: XCUIApplication, year: Bool = false) {
        tap(app.buttons["passportLogVisit"])
        tap(app.buttons["pickVisitCountry"])
        // The picker focuses search on presentation. Typing into the focused field
        // avoids re-querying the whole country list while the keyboard appears.
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 6))
        app.typeText("Tokyo")
        tap(app.buttons["countryRow_JP"])
        if year {
            tap(app.buttons["visitPrecision"])
            tap(app.buttons["Year"])
        }
        tap(app.buttons["saveVisit"])
        XCTAssertTrue(app.buttons["stamp_JP"].waitForExistence(timeout: 6))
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
        let empty = app.descendants(matching: .any)["emptyTravelJournal"].firstMatch
        let offline = app.staticTexts["Couldn’t check for updates. Try again when connected."]
        XCTAssertTrue(empty.waitForExistence(timeout: 6))
        XCTAssertTrue(offline.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["refreshTravel"].exists)
        app.scrollViews["journalStrings"].firstMatch.swipeDown()
        // A failed refresh must not immediately start another pull.
        XCTAssertTrue(offline.waitForExistence(timeout: 6))
        XCTAssertFalse(empty.waitForNonExistence(timeout: 1.5))
        tap(app.buttons["journalFirstVisit"])
        logTokyo(app)
        tap(app.buttons["Journal"].firstMatch)
        Stamps.expect("JP", "Not rated yet", in: app)
        XCTAssertTrue(app.staticTexts["Your changes are saved on this device. Try syncing again when connected."].waitForExistence(timeout: 6))
    }

    @MainActor func testReviewConflictingVisitKeepsChosenVersion() {
        let app = launch("travel-conflict", account: true)
        tap(app.buttons["Passport"].firstMatch)
        let compare = app.buttons["Compare edits"]
        tap(compare)
        XCTAssertTrue(app.navigationBars["Review changes"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["A morning at the pottery studio."].exists)
        XCTAssertTrue(app.staticTexts["We met the artist by the river."].exists)
        XCTAssertTrue(app.buttons["Keep account version"].exists)
        capture("Compare visit edits", app)
        tap(app.buttons["Use this device’s edit"])
        XCTAssertTrue(app.navigationBars["Review changes"].waitForNonExistence(timeout: 6))
        XCTAssertFalse(compare.exists)
        tap(app.buttons["stamp_JP"])
        XCTAssertTrue(visit("JP", containing: "Kyoto", in: app).waitForExistence(timeout: 6))
    }

    @MainActor func testPassportEventPreservesVisitDraft() {
        let app = launch()
        let event = URL(string: "worldniche-event://passport")!
        tap(app.buttons["Journal"].firstMatch)
        Stamps.open("JP", in: app)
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

    @MainActor func testPassportStampScrolling() {
        let app = launch("journal-60")
        let duo = ProcessInfo.processInfo.environment["WORLDNICHE_UI_TEST_DISPLAY_ID"] == "3"
        if duo {
            // The inner display is a quarter turn from the phone.
            let before = XCUIDevice.shared.orientation
            XCUIDevice.shared.orientation = .portraitUpsideDown
            addTeardownBlock { @MainActor in
                XCUIDevice.shared.orientation = before.isValidInterfaceOrientation ? before : .landscapeLeft
            }
        }
        let passport = app.buttons["Passport"].firstMatch
        XCTAssertTrue(passport.wait(for: \.isHittable, toEqual: true, timeout: 6))
        passport.tap()
        let map = app.buttons["passportMap"]
        let scroll = app.scrollViews["passportScroll"]
        XCTAssertTrue(map.wait(for: \.isHittable, toEqual: true, timeout: 6))
        let mapFrame = map.frame
        if duo || (app.frame.width >= 750 && app.frame.height > 600) {
            let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'stamp_'")).firstMatch
            XCTAssertTrue(first.wait(for: \.isHittable, toEqual: true, timeout: 8))
            let stamp = app.buttons[first.identifier]
            let title = app.staticTexts["Country stamps"]
            let titleFrame = title.frame
            scroll.swipeUp()
            XCTAssertFalse(stamp.isHittable)
            XCTAssertEqual(map.frame, mapFrame)
            XCTAssertEqual(title.frame, titleFrame)
            XCTAssertTrue(app.buttons["passportPeriod"].isHittable)
            XCTAssertTrue(app.buttons["passportLogVisit"].isHittable)
        } else {
            scroll.swipeUp()
            XCTAssertLessThan(map.frame.minY, mapFrame.minY)
            if app.frame.width < 600 {
                XCUIDevice.shared.orientation = .landscapeLeft
                defer { XCUIDevice.shared.orientation = .portrait }
                XCTAssertTrue(scroll.buttons["passportMap"].waitForExistence(timeout: 6))
            }
        }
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
        // The same page as Journal, whatever year Passport shows.
        XCTAssertEqual(app.staticTexts["countryPageName"].label, "France")
        XCTAssertTrue(app.buttons["logAnotherVisit"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "editVisit_FR").count, 2)
        XCTAssertFalse(app.buttons["Rank countries"].exists)
        Stamps.rate(4, in: app)
        XCTAssertTrue(app.staticTexts["countryRank"].wait(for: \.label, toEqual: "Your no. 3", timeout: 6))
        tap(app.buttons["closeCountryPage"])
        tap(app.buttons["sharePassport"])
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS '2 countries'")).firstMatch.waitForExistence(timeout: 4))
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Lyon'")).firstMatch.exists)
        tap(app.buttons["closeStudio"])
        // An undated visit belongs to Lifetime, even when added while viewing 2025.
        logTokyo(app)
        XCTAssertTrue(visits.wait(for: \.label, toEqual: "8", timeout: 6))
    }

    @MainActor func testStarsSetInPassportShowOnTheStrings() {
        let app = launch()
        tap(app.buttons["Passport"].firstMatch)
        XCTAssertFalse(app.buttons["passportRanking"].exists)
        let scroll = app.scrollViews["passportScroll"], france = app.buttons["stamp_FR"]
        XCTAssertTrue(app.buttons["stamp_JP"].waitForExistence(timeout: 6))
        // Stamps further down exist only once they are near the screen.
        for _ in 0..<5 where !(france.exists && france.frame.midY < app.frame.height * 0.75) { scroll.swipeUp(velocity: .slow) }
        tap(france)
        XCTAssertTrue(app.staticTexts["countryPageName"].waitForExistence(timeout: 6))
        Stamps.rate(5, in: app)
        XCTAssertTrue(app.staticTexts["countryRank"].wait(for: \.label, toEqual: "Your no. 1", timeout: 6))
        tap(app.buttons["closeCountryPage"])
        // Scrolling down shrinks the tab bar to the current tab.
        if !app.buttons["Journal"].firstMatch.exists { scroll.swipeDown() }
        tap(app.buttons["Journal"].firstMatch)
        Stamps.expectOrder(["FR", "JP", "MA", "BR"], in: app)
        Stamps.expect("FR", "5 stars", in: app)
    }

    @MainActor private func rateInEditor(_ stars: Int, _ app: XCUIApplication) {
        let control = app.descendants(matching: .any)["countryStars"].firstMatch
        XCTAssertTrue(app.buttons["saveVisit"].waitForExistence(timeout: 6))
        let form = app.descendants(matching: .any)["visitForm"].firstMatch
        for _ in 0..<3 where !(control.exists && control.isHittable) { form.swipeUp(velocity: .slow) }
        // The whole row answers for the stars in a form. They sit 51 points apart in its middle.
        control.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: Double(stars - 3) * 51, dy: 0)).tap()
        XCTAssertEqual(control.value as? String, stars == 1 ? "1 star" : "\(stars) stars")
    }

    @MainActor func testReadingIsSeparateFromVisitsAndLogEditDelete() {
        let app = launch("reset")
        tap(app.buttons["Passport"].firstMatch)
        XCTAssertEqual(app.staticTexts["passportVisits"].label, "0")
        tap(app.buttons["passportMap"])
        XCTAssertTrue(app.buttons["mapLogVisit"].waitForExistence(timeout: 6))
        capture("Empty Passport map", app)
        tap(app.buttons["mapLogVisit"])
        tap(app.buttons["cancelVisit"])
        tap(app.buttons["Done"])
        XCTAssertEqual(app.staticTexts["passportVisits"].label, "0")
        tap(app.buttons["Explore"].firstMatch)
        tap(app.buttons["landingCountry"])
        tap(app.buttons["countryLogVisit"])
        rateInEditor(5, app)
        tap(app.buttons["saveVisit"])
        XCTAssertTrue(app.descendants(matching: .any)["countryVisitCount"].firstMatch.waitForExistence(timeout: 4))
        tap(app.navigationBars["A little more local"].buttons["Close"])
        tap(app.buttons["Journal"].firstMatch)
        Stamps.expect("MA", "5 stars", in: app)
        Stamps.open("MA", in: app)
        tap(app.buttons["editVisit_MA"])
        let place = app.textFields["visitCity"]
        tap(place)
        place.typeText("Rabat")
        let days = app.textFields["visitDuration"]
        tap(days)
        days.typeText("0")
        XCTAssertFalse(app.buttons["saveVisit"].isEnabled)
        XCTAssertTrue(app.staticTexts["Enter 1 to 36,500 days."].waitForExistence(timeout: 5))
        days.typeText(XCUIKeyboardKey.delete.rawValue + "2")
        if app.keyboards.firstMatch.exists { tap(app.buttons["visitKeyboardDone"]) }
        XCTAssertTrue(app.buttons["saveVisit"].isEnabled)
        tap(app.buttons["saveVisit"])
        XCTAssertTrue(visit("MA", containing: "Rabat", in: app).waitForExistence(timeout: 6))
        app.terminate()
        let resumed = launch("resume")
        tap(resumed.buttons["Journal"].firstMatch)
        Stamps.open("MA", in: resumed)
        XCTAssertTrue(visit("MA", containing: "Rabat", in: resumed).waitForExistence(timeout: 6))
        tap(resumed.buttons["editVisit_MA"])
        let form = resumed.descendants(matching: .any)["visitForm"].firstMatch
        for _ in 0..<4 where !resumed.buttons["deleteVisit"].isHittable { form.swipeUp() }
        tap(resumed.buttons["deleteVisit"])
        tap(resumed.alerts.buttons["Delete"])
        XCTAssertTrue(resumed.descendants(matching: .any)["emptyTravelJournal"].firstMatch.waitForExistence(timeout: 6))
        tap(resumed.buttons["Explore"].firstMatch)
        tap(resumed.buttons["openSaved"])
        XCTAssertTrue(resumed.buttons["journalNote_MA"].waitForExistence(timeout: 6))
    }

    @MainActor func testDeleteOneVisitOrTheWholeCountry() {
        let app = launch("travel-repeat")
        tap(app.buttons["Journal"].firstMatch)
        Stamps.open("FR", in: app)
        Stamps.rate(4, in: app)
        Stamps.expect("FR", "4 stars", in: app)
        let lyon = visit("FR", containing: "Lyon", in: app)
        XCTAssertTrue(lyon.waitForExistence(timeout: 6))
        lyon.press(forDuration: 0.9)
        tap(app.buttons["deleteOne_FR"].firstMatch)
        XCTAssertTrue(app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS 'manually'")).firstMatch.exists)
        tap(app.alerts.buttons["Delete"])
        XCTAssertTrue(lyon.waitForNonExistence(timeout: 6))
        XCTAssertTrue(visit("FR", containing: "Paris", in: app).exists)
        Stamps.expect("FR", "4 stars", in: app)
        tap(app.buttons["countryMenu"])
        tap(app.buttons["deleteCountry"])
        XCTAssertTrue(app.alerts.staticTexts["Delete 2 visits to France?"].exists)
        tap(app.alerts.buttons["Delete"])
        XCTAssertTrue(Stamps.stamp("FR", in: app).waitForNonExistence(timeout: 6))
        XCTAssertTrue(Stamps.stamp("JP", in: app).waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["closeCountryPage"].exists)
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
        stamp.press(forDuration: 1.4)
        tap(app.buttons["deleteStamp_FR"])
        XCTAssertTrue(app.alerts.staticTexts["Delete 2 visits to France in 2025?"].exists)
        tap(app.alerts.buttons["Cancel"])
        XCTAssertEqual(app.staticTexts["passportVisits"].label, "2")
        stamp.press(forDuration: 1.4)
        tap(app.buttons["deleteStamp_FR"])
        tap(app.alerts.buttons["Delete"])
        let remaining = app.buttons.matching(NSPredicate(format: "identifier == 'stamp_FR' AND label CONTAINS '2024'")).firstMatch
        XCTAssertTrue(remaining.waitForExistence(timeout: 6))
        XCTAssertEqual(app.staticTexts["passportCountries"].label, "2")
        tap(app.buttons["Journal"].firstMatch)
        Stamps.open("FR", in: app)
        XCTAssertTrue(visit("FR", containing: "Nice", in: app).waitForExistence(timeout: 6))
        XCTAssertFalse(visit("FR", containing: "Lyon", in: app).exists)
        XCTAssertFalse(visit("FR", containing: "Paris", in: app).exists)
    }

    @MainActor func testPostcardSharesOnlyChosenPhotos() {
        let app = launch()
        tap(app.buttons["Journal"].firstMatch)
        Stamps.open("JP", in: app)
        tap(app.buttons["visitShare_JP"])
        tap(app.buttons["makePostcard"])
        let preview = app.images["postcardPreview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 8))
        XCTAssertTrue(preview.label.contains("0 photos"))
        tap(app.buttons["postcardPhoto0"])
        XCTAssertTrue(preview.label.contains("1 photo."))
        XCTAssertFalse(preview.label.contains("Kyoto"))
        capture("Selected photo preview", preview)
        tap(app.buttons["closePostcard"])
        tap(app.buttons["visitPhoto_0"])
        tap(app.buttons["rotateVisitPhoto"])
        tap(app.buttons["removeVisitPhoto"])
        tap(app.alerts.buttons["Remove photo"])
        XCTAssertFalse(app.buttons["removeVisitPhoto"].exists)
    }

    @MainActor func testPersonalSuggestionLeavesOutVisitedCountries() {
        let app = launch("where-next", account: true)
        tap(app.buttons["Passport"].firstMatch)
        logTokyo(app, year: true)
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
        let japan = Stamps.stamp("JP", in: app)
        XCTAssertTrue(japan.waitForExistence(timeout: 6))
        // France has no stars yet. Carry it to the front of the top string.
        // On its side the Duo pushes that string off the top, so hold nearer the edge to scroll back to it.
        let window = app.windows.firstMatch, isWide = window.frame.width > window.frame.height
        let front = window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: japan.frame.minX - 20, dy: isWide ? 60 : max(105, japan.frame.midY - 40)))
        Stamps.hold("FR", to: front, for: 2, in: app)
        Stamps.expect("FR", "Your number 1,", in: app)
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

    @MainActor func testSelectedFriendPostcardCanBeStopped() {
        let app = launch("marketing", account: true)
        tap(app.buttons["landingCountry"])
        tap(app.buttons["countryLogVisit"])
        rateInEditor(3, app)
        tap(app.buttons["saveVisit"])
        XCTAssertTrue(app.descendants(matching: .any)["countryOwnStars"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["countryReviews"].exists)
        tap(app.navigationBars["A little more local"].buttons["Close"])
        tap(app.buttons["Journal"].firstMatch)
        Stamps.expect("MA", "3 stars", in: app)
        XCTAssertFalse(app.buttons["friendPostcards"].exists)
        Stamps.open("MA", in: app)
        tap(app.buttons["visitShare_MA"])
        tap(app.buttons["sendPostcard"])
        tap(app.buttons["chooseFriend-33333333-3333-4333-8333-333333333333"])
        if !app.buttons["sharePostcard"].isHittable { app.buttons["chooseFriend-33333333-3333-4333-8333-333333333333"].swipeUp() }
        tap(app.buttons["sharePostcard"])
        XCTAssertTrue(app.staticTexts["Postcard shared"].waitForExistence(timeout: 6))
        tap(app.buttons["closeFriendShare"])
        Stamps.close(app)
        tap(app.buttons["Profile"].firstMatch)
        tap(app.buttons["profilePostcards"])
        tap(app.buttons["Sent"])
        tap(app.buttons["revokePostcard"])
        tap(app.buttons["Stop sharing"])
        XCTAssertTrue(app.staticTexts["Sharing stopped."].waitForExistence(timeout: 6))
    }
}
