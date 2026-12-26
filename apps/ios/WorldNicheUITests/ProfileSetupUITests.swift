import XCTest

final class ProfileSetupUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testAddFriendShowsPersonalInvitationPreview() {
        let app = XCUIApplication()
        app.launchArguments = ["-worldniche-skip-intro", "-worldniche-social-fixture", "existing-private"]
        app.launch()
        openProfileDestination(app)
        let addFriend = app.buttons["inviteFriend"]
        XCTAssertTrue(addFriend.waitForExistence(timeout: 10))
        for _ in 0..<5 where !addFriend.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertEqual(addFriend.label, "Add a friend")
        XCTAssertTrue(addFriend.isHittable)
        addFriend.tap()
        XCTAssertTrue(app.otherElements.matching(identifier: "LP.CaptionBar.TopCaption").firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(app.otherElements["LP.CaptionBar.TopCaption"].label, "Connect Passports with Mira")
        capture("Add a friend with a personal link preview", app)
    }

    @MainActor
    func testFriendPreviewKeepsApprovedNameDuringProfileReview() {
        let app = XCUIApplication()
        app.launchArguments = ["-worldniche-skip-intro", "-worldniche-social-fixture", "existing-private"]
        app.launch()
        openProfileDestination(app)
        XCTAssertTrue(app.buttons["editProfile"].waitForExistence(timeout: 10))
        app.buttons["editProfile"].tap()
        let name = app.textFields["profileNameField"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        app.buttons["clearProfileName"].tap()
        name.typeText("Mira Updated")
        app.buttons["saveProfile"].tap()
        let addFriend = app.buttons["inviteFriend"]
        XCTAssertTrue(addFriend.waitForExistence(timeout: 10))
        for _ in 0..<5 where !addFriend.isHittable { app.scrollViews.firstMatch.swipeUp() }
        addFriend.tap()
        XCTAssertTrue(app.otherElements.matching(identifier: "LP.CaptionBar.TopCaption").firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(app.otherElements["LP.CaptionBar.TopCaption"].label, "Connect Passports with Mira")
        capture("Friend preview uses approved name", app)
    }

    @MainActor
    func testChosenNameOptionalPhotoAndRememberedConsent() {
        let app = openSetup()
        let name = app.textFields["profileNameField"]
        XCTAssertEqual(name.value as? String, "Your name")
        XCTAssertTrue(app.descendants(matching: .any)["profilePreview"].firstMatch.exists)
        for _ in 0..<7 where !app.buttons["completeProfileSetup"].exists { form(in: app).swipeUp() }
        XCTAssertTrue(app.buttons["completeProfileSetup"].exists)
        XCTAssertFalse(app.buttons["completeProfileSetup"].isEnabled)
        XCTAssertFalse(app.staticTexts["Explorer"].exists)
        for _ in 0..<7 where !name.isHittable { form(in: app).swipeDown() }
        XCTAssertTrue(name.isHittable)
        name.tap()
        name.typeText("Explorer")
        let warning = app.staticTexts["profileNameError"]
        XCTAssertTrue(warning.waitForExistence(timeout: 4))
        if app.keyboards.firstMatch.exists {
            XCTAssertLessThanOrEqual(warning.frame.maxY, app.keyboards.firstMatch.frame.minY)
        }
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "Mira Sun")
        XCTAssertFalse(app.staticTexts["profileNameError"].exists)
        dismissNameKeyboard(name, in: app)
        let sharing = app.switches["profileSharingToggle"]
        reveal(sharing, in: app)
        XCTAssertEqual(sharing.value as? String, "0")
        sharing.switches.firstMatch.tap()
        XCTAssertEqual(sharing.value as? String, "1")
        let consent = app.staticTexts["signupProfileConsent"]
        reveal(consent, in: app)
        XCTAssertTrue(consent.label.contains("OpenAI"))
        reveal(app.buttons["completeProfileWithoutChecks"], in: app)
        let finish = app.buttons["completeProfileSetup"]
        reveal(finish, in: app)
        capture("Chosen profile with one-time consent", app)
        finish.tap()
        XCTAssertTrue(app.buttons["editProfile"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["profileName"].label, "Mira Sun")
        XCTAssertFalse(app.staticTexts["Explorer"].exists)
        XCTAssertFalse(app.buttons["removeProfilePhoto"].exists)
        capture("Profile uses initials without a photo", app)

        app.buttons["editProfile"].tap()
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        assertNormalEditHasNoConsentControls(app)
        // On compact phones the field can be hittable through the translucent
        // toolbar after scrolling to the bottom. Tap only once it's below Save.
        let save = app.buttons["saveProfile"]
        // Duo can report an invalid activation point for an offscreen field.
        // Scroll it back below the toolbar before asking for a hit point.
        for _ in 0..<7 {
            if name.exists, !name.frame.isEmpty, name.frame.minY >= save.frame.maxY, name.isHittable { break }
            form(in: app).swipeDown()
        }
        XCTAssertTrue(name.isHittable)
        XCTAssertGreaterThanOrEqual(name.frame.minY, save.frame.maxY)
        name.tap()
        app.buttons["clearProfileName"].tap()
        name.typeText("Mira Moon")
        XCTAssertEqual(name.value as? String, "Mira Moon")
        save.tap()
        XCTAssertTrue(app.buttons["editProfile"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["profileName"].label, "Mira Moon")
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "OpenAI")).firstMatch.exists)
        app.buttons["profileSettings"].tap()
        let shared = app.switches["settingsSharingToggle"]
        reveal(shared, in: app)
        XCTAssertEqual(shared.value as? String, "1")
        let remembered = app.switches["automaticProfileChecks"]
        reveal(remembered, in: app)
        XCTAssertEqual(remembered.value as? String, "1")
    }

    @MainActor
    func testSetupAllowsSharingOffAndDecliningAutomaticChecks() {
        let app = openSetup()
        let name = app.textFields["profileNameField"]
        name.tap(); name.typeText("Mira Lake")
        dismissNameKeyboard(name, in: app)
        let sharing = app.switches["profileSharingToggle"]
        reveal(sharing, in: app)
        XCTAssertEqual(sharing.value as? String, "0")
        let sharingControl = sharing.switches.firstMatch
        XCTAssertTrue(sharingControl.exists)
        sharingControl.tap()
        XCTAssertEqual(sharing.value as? String, "1")
        sharingControl.tap()
        XCTAssertEqual(sharing.value as? String, "0")
        let consent = app.staticTexts["signupProfileConsent"]
        reveal(consent, in: app)
        XCTAssertTrue(consent.label.contains("OpenAI"))
        let finish = app.buttons["completeProfileWithoutChecks"]
        reveal(finish, in: app); finish.tap()
        XCTAssertTrue(app.buttons["editProfile"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["profileName"].label, "Mira Lake")
        app.buttons["profileSettings"].tap()
        let savedSharing = app.switches["settingsSharingToggle"]
        reveal(savedSharing, in: app)
        XCTAssertEqual(savedSharing.value as? String, "0")
        let savedConsent = app.switches["automaticProfileChecks"]
        reveal(savedConsent, in: app)
        XCTAssertEqual(savedConsent.value as? String, "0")
        capture("Signup preserves both privacy choices", app)
    }

    @MainActor
    func testExistingProfileKeepsSharingAndConsentOff() {
        let app = XCUIApplication()
        app.launchArguments = ["-worldniche-skip-intro", "-worldniche-social-fixture", "existing-private"]
        app.launch()
        openProfileDestination(app)
        XCTAssertTrue(app.buttons["editProfile"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["completeProfileSetup"].exists)
        app.buttons["profileSettings"].tap()
        let sharing = app.switches["settingsSharingToggle"]
        reveal(sharing, in: app)
        XCTAssertEqual(sharing.value as? String, "0")
        let consent = app.switches["automaticProfileChecks"]
        reveal(consent, in: app)
        XCTAssertEqual(consent.value as? String, "0")
        app.navigationBars["Settings"].buttons["Done"].tap()
        app.buttons["editProfile"].tap()
        XCTAssertTrue(app.textFields["profileNameField"].waitForExistence(timeout: 5))
        assertNormalEditHasNoConsentControls(app)
    }

    @MainActor
    func testLargeTextSignupKeepsNameSharingAndBothChoicesReachable() {
        let app = openSetup(extraArguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXL"])
        let name = app.textFields["profileNameField"]
        reveal(name, in: app)
        assertHorizontalBounds(name, in: app)
        name.tap(); name.typeText("Mira Bloom")
        dismissNameKeyboard(name, in: app)
        XCTAssertEqual(name.value as? String, "Mira Bloom")

        let sharing = app.switches["profileSharingToggle"]
        reveal(sharing, in: app)
        XCTAssertEqual(sharing.value as? String, "0")
        assertHorizontalBounds(sharing, in: app)

        let disclosure = app.staticTexts["signupProfileConsent"]
        reveal(disclosure, in: app)
        XCTAssertTrue(disclosure.label.contains("OpenAI"))
        assertHorizontalBounds(disclosure, in: app)
        let agree = app.buttons["completeProfileSetup"]
        reveal(agree, in: app)
        XCTAssertTrue(agree.isEnabled)
        XCTAssertEqual(agree.label, "Allow automatic checks")
        assertHorizontalBounds(agree, in: app)
        let decline = app.buttons["completeProfileWithoutChecks"]
        reveal(decline, in: app)
        XCTAssertTrue(decline.isEnabled)
        assertHorizontalBounds(decline, in: app)
        capture("Large text signup choices remain accessible", app)
        decline.tap()
        XCTAssertTrue(app.buttons["editProfile"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["profileName"].label, "Mira Bloom")
    }

    @MainActor
    func testPhotoPickerCanBeCancelledWithoutLosingChosenName() {
        let app = openSetup()
        let name = app.textFields["profileNameField"]
        name.tap(); name.typeText("Mira Sky")
        dismissNameKeyboard(name, in: app)
        let picker = app.buttons["chooseProfilePhoto"]
        reveal(picker, in: app); picker.tap()
        let cancel = app.buttons["Cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 8))
        cancel.tap()
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, "Mira Sky")
        XCTAssertFalse(app.buttons["removeProfilePhoto"].exists)
    }

    @MainActor
    func testStampShelfUpdatesPreviewAndSaves() {
        let app = openShelf("passports-shelf")
        let left = app.buttons["profileStamp_left"]
        let right = app.buttons["profileStamp_right"]
        XCTAssertTrue(left.waitForExistence(timeout: 8))
        XCTAssertEqual(left.value as? String, "Japan")
        XCTAssertEqual(right.value as? String, "Morocco")
        XCTAssertTrue(app.buttons["profilePostcards"].isHittable)
        XCTAssertTrue(app.buttons["inviteFriend"].exists)
        capture("Stamp shelf and Friends", app)

        right.tap()
        let rightPreview = app.buttons["previewStamp_right"]
        let leftPreview = app.buttons["previewStamp_left"]
        XCTAssertTrue(app.buttons["chooseStamp_MA"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["chooseStamp_MA"].isSelected)
        capture("Customize stamp shelf", app)
        app.buttons["chooseStamp_JP"].tap()
        XCTAssertEqual(leftPreview.value as? String, "Morocco")
        XCTAssertEqual(rightPreview.value as? String, "Japan")
        app.buttons["chooseStamp_MA"].tap()
        leftPreview.tap()
        app.buttons["chooseStamp_IT"].tap()
        XCTAssertEqual(leftPreview.value as? String, "Italy")
        XCTAssertEqual(rightPreview.value as? String, "Morocco")
        let fox = app.buttons["portrait_Fox"]
        reveal(fox, in: app)
        fox.tap()
        XCTAssertTrue(fox.isSelected)
        let name = app.textFields["profileNameField"]
        name.tap()
        app.buttons["clearProfileName"].tap()
        name.typeText("Hana")
        dismissNameKeyboard(name, in: app)
        capture("Live portrait and stamp preview", app)
        app.buttons["saveProfile"].tap()
        XCTAssertTrue(left.waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["profileName"].label, "Hana")
        XCTAssertEqual(left.value as? String, "Italy")
        XCTAssertEqual(right.value as? String, "Morocco")
        capture("Updated shelf", app)

        app.buttons["profilePostcards"].tap()
        XCTAssertTrue(app.navigationBars["Postcards"].waitForExistence(timeout: 5))
        app.navigationBars["Postcards"].buttons["Close"].tap()
        XCTAssertTrue(left.waitForExistence(timeout: 6))
        left.tap()
        XCTAssertTrue(app.buttons["chooseStamp_IT"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["chooseStamp_IT"].isSelected)
        app.buttons["chooseStamp_BR"].tap()
        app.navigationBars["Customize profile"].buttons["Cancel"].tap()
        XCTAssertTrue(left.waitForExistence(timeout: 6))
        XCTAssertEqual(left.value as? String, "Italy")
    }

    @MainActor
    func testOwnerAndFriendPhotosSurviveRelaunchWithoutDownloads() {
        let first = openShelf("photo-cache")
        waitForRedPortrait(in: first)
        let jun = first.revealJunPassport()
        let loaded = NSPredicate { _, _ in
            MainActor.assumeIsolated { jun.hasFriendPhoto(.blue) }
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: loaded, object: first)], timeout: 20), .completed)
        first.terminate()

        // The server still confirms both paths, but every image request now fails.
        // Check the first available frames of each element without waiting for color.
        let relaunched = openShelf("photo-cache-resume")
        let portrait = relaunched.buttons["editProfilePortrait"]
        XCTAssertTrue(portrait.waitForExistence(timeout: 6))
        XCTAssertTrue(hasRedPhoto(portrait), "The owner's photo should be present when Profile opens")
        XCTAssertTrue(relaunched.revealJunPassport().hasFriendPhoto(.blue), "Jun's Passport cover should show his cached photo")
        capture("Profile photos after relaunch without downloads", relaunched)
    }

    @MainActor
    func testProfilePhotoStaysWhenReturningToTheTab() {
        let app = openShelf("passports-shelf", extraArguments: ["-worldniche-owner-photo-once"])
        let portrait = app.buttons["editProfilePortrait"]
        waitForRedPortrait(in: app)
        for visit in 1...2 {
            let passport = app.tabBars.buttons["Passport"]
            (passport.exists ? passport : app.buttons.matching(NSPredicate(format: "label == %@", "Passport")).firstMatch).tap()
            XCTAssertTrue(portrait.waitForNonExistence(timeout: 5))
            openProfileDestination(app)
            XCTAssertTrue(portrait.waitForExistence(timeout: 5))
            XCTAssertTrue(hasRedPhoto(portrait), "Visit \(visit) must show the cached photo at once")
            capture("Photo on return \(visit)", app)
        }
    }

    @MainActor
    private func waitForRedPortrait(in app: XCUIApplication) {
        let portrait = app.buttons["editProfilePortrait"]
        XCTAssertTrue(portrait.waitForExistence(timeout: 6))
        // The photo may already be visible by the time XCTest takes its first screenshot.
        let loaded = NSPredicate { _, _ in
            MainActor.assumeIsolated { self.hasRedPhoto(portrait) }
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: loaded, object: app)], timeout: 25), .completed)
    }

    /// Check the middle of the portrait, away from the frame and edit button.
    @MainActor
    private func hasRedPhoto(_ element: XCUIElement) -> Bool {
        let image = element.screenshot().image
        var rgba = [UInt8](repeating: 0, count: 4)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let middle = CGSize(width: image.size.width * 0.4, height: image.size.height * 0.4)
        let crop = UIGraphicsImageRenderer(size: middle, format: format).image { _ in
            image.draw(at: CGPoint(x: -image.size.width * 0.3, y: -image.size.height * 0.3))
        }
        guard let pixels = crop.cgImage else { return false }
        rgba.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            context.interpolationQuality = .medium
            context.draw(pixels, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return rgba[0] > 220 && rgba[1] < 40 && rgba[2] < 40
    }

    @MainActor
    func testStampShelfCancelAndSingleVisit() {
        let app = openShelf("passports-single")
        let left = app.buttons["profileStamp_left"]
        XCTAssertTrue(left.waitForExistence(timeout: 6))
        XCTAssertEqual(left.value as? String, "Japan")
        XCTAssertFalse(app.buttons["profileStamp_right"].exists)
        capture("First stamp on the shelf", app)
        app.buttons["editProfilePortrait"].tap()
        XCTAssertTrue(app.staticTexts["profileStampHint"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["chooseStamp_JP"].exists)
        let bear = app.buttons["portrait_Bear"]
        reveal(bear, in: app)
        bear.tap()
        XCTAssertTrue(bear.isSelected)
        app.buttons["removeProfilePhoto"].tap()
        XCTAssertTrue(app.buttons["portrait_initials"].isSelected)
        app.navigationBars["Customize profile"].buttons["Cancel"].tap()
        XCTAssertTrue(left.waitForExistence(timeout: 6))
        app.buttons["editProfile"].tap()
        XCTAssertTrue(app.buttons["removeProfilePhoto"].waitForExistence(timeout: 6))
    }

    @MainActor
    func testEmptyStampShelfAtLargeText() {
        let app = openShelf("passports-empty", largeText: true)
        XCTAssertFalse(app.buttons["profileStamp_left"].exists)
        XCTAssertFalse(app.buttons["profileStamp_right"].exists)
        let edit = app.buttons["editProfile"]
        assertHorizontalBounds(edit, in: app)
        capture("Large text profile with empty shelf", app)
        edit.tap()
        let hint = app.staticTexts["profileStampHint"]
        XCTAssertTrue(hint.waitForExistence(timeout: 6))
        assertHorizontalBounds(hint, in: app)
        XCTAssertFalse(app.buttons["chooseStamp_JP"].exists)
        let photo = app.buttons["chooseProfilePhoto"]
        reveal(photo, in: app)
        assertHorizontalBounds(photo, in: app)
        capture("Large text portrait choices", app)
    }

    @MainActor
    func testPullHangsBothStampsAndClosesAgain() {
        let app = openShelf("passports-shelf")
        let left = app.buttons["profileStamp_left"], right = app.buttons["profileStamp_right"]
        let portrait = app.buttons["editProfilePortrait"]
        XCTAssertTrue(left.waitForExistence(timeout: 8))
        XCTAssertEqual(portrait.label, "Edit portrait")
        let shelfWidth = portrait.frame.width
        pullProfile(app)
        capture("Two stamps on the string", app)
        XCTAssertGreaterThan(portrait.frame.width, shelfWidth * 2)
        XCTAssertEqual(app.staticTexts["profileSummary"].label, "5 countries · 5 visits")
        for item in [left, right, app.buttons["editProfile"], app.buttons["profileSettings"]] {
            assertHorizontalBounds(item, in: app)
            XCTAssertTrue(item.isHittable, item.debugDescription)
        }
        XCTAssertLessThan(left.frame.maxX, right.frame.minX)

        right.tap()
        XCTAssertTrue(app.buttons["chooseStamp_MA"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["chooseStamp_MA"].isSelected)
        app.buttons["chooseStamp_BR"].tap()
        app.buttons["saveProfile"].tap()
        XCTAssertTrue(right.waitForExistence(timeout: 8))
        XCTAssertEqual(right.value as? String, "Brazil")
        XCTAssertEqual(portrait.label, "Close portrait")

        portrait.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        waitForPortrait("Edit portrait", in: app)
        XCTAssertEqual(portrait.frame.width, shelfWidth, accuracy: 2)
        pullProfile(app)
        // One upward drag puts the shelf back and leaves the page at the top.
        let page = app.scrollViews.firstMatch
        page.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.75))
            .press(forDuration: 0.05, thenDragTo: page.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.45)))
        waitForPortrait("Edit portrait", in: app)
        XCTAssertTrue(left.isHittable)
        capture("Shelf restored", app)
    }

    @MainActor
    func testPullWithOneStampAndNoVisits() {
        var app = openShelf("passports-single")
        XCTAssertTrue(app.buttons["profileStamp_left"].waitForExistence(timeout: 8))
        pullProfile(app)
        capture("One stamp on the string", app)
        XCTAssertEqual(app.staticTexts["profileSummary"].label, "1 country · 1 visit")
        XCTAssertTrue(app.buttons["profileStamp_left"].isHittable)
        XCTAssertFalse(app.buttons["profileStamp_right"].exists)

        app = openShelf("passports-empty")
        XCTAssertFalse(app.buttons["logFirstVisit"].exists)
        pullProfile(app)
        capture("Empty string", app)
        XCTAssertEqual(app.staticTexts["profileSummary"].label, "No visits yet")
        let log = app.buttons["logFirstVisit"]
        XCTAssertTrue(log.isHittable)
        XCTAssertTrue(app.buttons["editProfile"].exists)
        log.tap()
        XCTAssertTrue(app.navigationBars["Log visit"].waitForExistence(timeout: 6), app.debugDescription)
    }

    @MainActor
    func testFlickingStampsAndDoubleTapNeverOpenTheEditor() {
        let app = openShelf("passports-shelf")
        let portrait = app.buttons["editProfilePortrait"], left = app.buttons["profileStamp_left"]
        XCTAssertTrue(left.waitForExistence(timeout: 8))
        pullProfile(app)
        for (item, distance) in [(portrait, 120.0), (left, 45.0), (left, 130.0)] {
            let start = item.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.45))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: distance, dy: 4)))
            XCTAssertFalse(app.buttons["saveProfile"].waitForExistence(timeout: 1.5))
            XCTAssertEqual(portrait.label, "Close portrait")
        }
        portrait.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).doubleTap()
        waitForPortrait("Edit portrait", in: app)
        XCTAssertFalse(app.buttons["saveProfile"].exists)
        XCTAssertTrue(left.isHittable)
    }

    @MainActor
    func testLargeTextKeepsOpenProfileActionsReachable() {
        let app = openShelf("passports-empty", largeText: true)
        pullProfile(app)
        for id in ["logFirstVisit", "editProfile"] {
            let button = app.buttons[id]
            let page = app.scrollViews.firstMatch
            for _ in 0..<8 where !button.isHittable {
                page.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.6))
                    .press(forDuration: 0.05, thenDragTo: page.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)),
                           withVelocity: .slow, thenHoldForDuration: 0.2)
            }
            XCTAssertTrue(button.isHittable, id)
            XCTAssertEqual(app.buttons["editProfilePortrait"].label, "Close portrait")
        }
        capture("Large text open profile", app)
    }

    @MainActor
    private func pullProfile(_ app: XCUIApplication) {
        let page = app.scrollViews.firstMatch
        page.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.45))
            .press(forDuration: 0.05, thenDragTo: page.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.95)))
        waitForPortrait("Close portrait", in: app)
    }

    @MainActor
    private func waitForPortrait(_ label: String, in app: XCUIApplication) {
        let portrait = app.buttons["editProfilePortrait"]
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: portrait)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 6), .completed, app.debugDescription)
        // Let the photo reach its size before reading frames.
        _ = app.wait(for: .notRunning, timeout: 2)
    }

    @MainActor
    func testChooseFromAllVisitedStamps() {
        let app = openShelf("passports-many")
        let left = app.buttons["profileStamp_left"]
        XCTAssertTrue(left.waitForExistence(timeout: 6))
        left.tap()
        let all = app.buttons["allProfileStamps"]
        XCTAssertTrue(all.waitForExistence(timeout: 6))
        reveal(all, in: app)
        all.tap()
        let lebanon = app.buttons["chooseStamp_LB"]
        XCTAssertTrue(lebanon.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["chooseStamp_IS"].exists)
        lebanon.tap()
        XCTAssertTrue(app.buttons["previewStamp_left"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["previewStamp_left"].value as? String, "Lebanon")
        app.buttons["saveProfile"].tap()
        XCTAssertTrue(left.waitForExistence(timeout: 8))
        XCTAssertEqual(left.value as? String, "Lebanon")
        XCTAssertEqual(app.staticTexts["profileName"].label, "Mira")
    }

    @MainActor
    private func openShelf(_ fixture: String, largeText: Bool = false, extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-worldniche-skip-intro", "-worldniche-social-fixture", fixture,
                               "-worldniche-reading-fixture", "ready"] + extraArguments
        if largeText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXL"]
        }
        app.launch()
        openProfileDestination(app)
        XCTAssertTrue(app.buttons["editProfile"].waitForExistence(timeout: 10))
        return app
    }

    @MainActor
    private func openSetup(extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-worldniche-skip-intro", "-worldniche-social-fixture", "signup"] + extraArguments
        app.launch()
        openProfileDestination(app)
        XCTAssertTrue(app.navigationBars["Your profile"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.textFields["profileNameField"].exists)
        return app
    }

    @MainActor
    private func openProfileDestination(_ app: XCUIApplication) {
        let tab = app.tabBars.buttons["Profile"]
        let destination = tab.exists ? tab : app.buttons.matching(NSPredicate(format: "label == %@", "Profile")).firstMatch
        XCTAssertTrue(destination.waitForExistence(timeout: 8), "Profile must be available in the native navigation.")
        XCTAssertTrue(destination.isHittable)
        destination.tap()
    }

    @MainActor
    private func assertNormalEditHasNoConsentControls(_ app: XCUIApplication) {
        for _ in 0..<4 { form(in: app).swipeUp() }
        XCTAssertFalse(app.staticTexts["signupProfileConsent"].exists)
        XCTAssertFalse(app.buttons["completeProfileSetup"].exists)
        XCTAssertFalse(app.buttons["completeProfileWithoutChecks"].exists)
        XCTAssertFalse(app.switches["automaticProfileChecks"].exists)
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "OpenAI")).firstMatch.exists)
    }

    @MainActor
    private func assertHorizontalBounds(_ element: XCUIElement, in app: XCUIApplication) {
        let window = app.windows.containing(.any, identifier: element.identifier).firstMatch
        XCTAssertTrue(window.exists, app.debugDescription)
        XCTAssertGreaterThan(window.frame.width, 0)
        XCTAssertGreaterThan(element.frame.width, 0)
        XCTAssertGreaterThanOrEqual(element.frame.minX, window.frame.minX)
        XCTAssertLessThanOrEqual(element.frame.maxX, window.frame.maxX)
    }

    @MainActor
    private func form(in app: XCUIApplication) -> XCUIElement {
        let forms = app.collectionViews.allElementsBoundByIndex
        let active = forms.first { $0.isHittable } ?? app.collectionViews.firstMatch
        XCTAssertTrue(active.exists, app.debugDescription)
        return active
    }

    @MainActor
    private func dismissNameKeyboard(_ name: XCUIElement, in app: XCUIApplication) {
        name.typeText("\n")
        let hidden = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            MainActor.assumeIsolated { app.keyboards.count == 0 }
        }, object: app)
        XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: 5), .completed)
    }

    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<7 where !element.isHittable { form(in: app).swipeUp() }
        XCTAssertTrue(element.isHittable)
    }

    @MainActor
    private func capture(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways
        add(attachment)
    }
}
