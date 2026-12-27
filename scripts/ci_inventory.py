"""Reviewed UI test identifiers. Every test has an explicit hosted or local assignment."""
import re
from pathlib import Path


# XCTest files may contain several classes and extensions. Read declarations in
# source order, ignoring comments and string literals. This runs on Linux too.
_DECLARATION = re.compile(
    r'//[^\n]*|/\*.*?\*/|""".*?"""|"(?:\\.|[^"\\])*"'
    r'|\b(?:class|extension)\s+(\w+)|\bfunc\s+`?(test\w*)`?\s*\(\s*\)',
    re.DOTALL,
)


def _declared(sources):
    tests = set()
    for source in sources:
        suite = None
        for declaration in _DECLARATION.finditer(source):
            owner, method = declaration.groups()
            if owner:
                suite = owner
            if method:
                identifier = f"{suite}/{method}"
                if not suite or identifier in tests:
                    raise ValueError(f"Ambiguous UI test declaration: {identifier}")
                tests.add(identifier)
    return tests


def inventory(root: Path) -> dict[str, set[str]]:
    """Return Class/testMethod groups after validating the checked-out XCTest sources."""
    ios = root / "apps/ios"
    sources = (path.read_text() for path in (ios / "WorldNicheUITests").rglob("*.swift"))
    declared = _declared(sources)
    app = ios / "WorldNiche"
    # Tie each additional suite to production code so deleting its test file fails validation.
    accounts = (app / "Views/AccountGate.swift").is_file()
    travel = (app / "Models/TravelVisit.swift").is_file()
    analytics = (app / "Models/AnalyticsEvent.swift").is_file()
    reminders = "QuizReminderUITests" if any(t.startswith("QuizReminderUITests/") for t in declared) else "DailyQuizUITests"

    groups = {name: set() for name in (
        "globe", "onboarding", "replay", "journal", "profile", "settings", "friends", "quiz", "permission",
        "reading", "travel", "photo", "account", "analytics", "full", "local",
    )}

    def add(suite, labels, *methods):
        for label in labels.split():
            groups[label].update(f"{suite}/{method}" for method in methods)

    # Full is the hosted regression baseline. Keep first-launch permission distinct
    # from ordinary quiz interactions so only its lane needs untouched system state.
    add(reminders, "full permission", "testFirstLaunchQuizReminderPermission")
    add(reminders, "full settings", "testPreviouslyDisabledQuizReminderStaysOff")
    add("DailyQuizUITests", "full quiz",
        "testDailyQuizRevealAndFriendsStreak",
        "testQuizTicketAndResultWithLargeText",
        "testWrongGuessStillEarnsStreak")
    add("CountryReadingUITests", "full reading",
        "testRadioChartShowsStationSampleAndProviderCredit",
        "testOverviewHistoricalSourceAndChartAcrossCountries",
        "testNextFactPersistsAndMatchesTheCompanionSourceWhenMusicIsUnavailable")
    add("JournalUITests", "full journal",
        "testMarketingJournalShowsSeveralSavedPlacesAndNotes",
        "testNoteSaveRelaunchEditCancelAndErase",
        "testNoteEditorAndJournalWorkWithLargeText")
    add("JournalUITests", "full profile friends", "testMarketingProfileLoadsOwnerAndFriend")
    add("ProfileSetupUITests", "full profile friends photo", "testOwnerAndFriendPhotosSurviveRelaunchWithoutDownloads")
    add("FriendPassportUITests", "friends travel",
        "testPocketPassportNavigation",
        "testSinglePocketPassport",
        "testEmptyPocketPassports",
        "testBothVisitedEmptyWhenNoGrantedOverlap",
        "testConnectedCountriesAndExplorationAreAutomatic",
        "testOpeningInvitationConnectsWithoutConfirmation",
        "testShareSelectedVisitPreviewExcerptAndStopSharing",
        "testLegacyReaderHasNoTravelAndCanStillManageFriendship",
        "testUnavailableServiceNeverFallsBackToReadings")
    add("ProfileSetupUITests", "full friends",
        "testProfilePhotoStaysWhenReturningToTheTab",
        "testStampShelfUpdatesPreviewAndSaves",
        "testStampShelfCancelAndSingleVisit",
        "testPullHangsBothStampsAndClosesAgain",
        "testPullWithOneStampAndNoVisits",
        "testFlickingStampsAndDoubleTapNeverOpenTheEditor",
        "testLargeTextKeepsOpenProfileActionsReachable",
        "testEmptyStampShelfAtLargeText",
        "testChooseFromAllVisitedStamps",
        "testAddFriendShowsPersonalInvitationPreview",
        "testFriendPreviewKeepsApprovedNameDuringProfileReview")
    add("ProfileSetupUITests", "full profile settings",
        "testSetupAllowsSharingOffAndDecliningAutomaticChecks",
        "testExistingProfileKeepsSharingAndConsentOff")
    add("ProfileSetupUITests", "full profile",
        "testChosenNameOptionalPhotoAndRememberedConsent",
        "testLargeTextSignupKeepsNameSharingAndBothChoicesReachable")
    add("ProfileSetupUITests", "full profile photo", "testPhotoPickerCanBeCancelledWithoutLosingChosenName")

    if analytics:
        add("AnalyticsUITests", "full analytics",
            "testOptionalConsentPersistsAndCanBeWithdrawn",
            "testOrdinaryDebugBuildCannotEnableCollection")
    if travel:
        add("PassportStudioUITests", "travel", "testCardSelectionAndPrivateLinkReview",
            "testScrollFromPreviewToShareWithLargeText")
        add("PassportStudioUITests", "local", "testIsolatedPassportLinkRoundTrip", "testAppleFetchesSyntheticPreview")
        add("LocalShareUITests", "travel", "testPostcardUsesOnlySelectedMemoryText")
        add("LocalShareUITests", "reading", "testCountryCardKeepsSourceAndCanHideReading")
        add("LocalShareUITests", "quiz", "testQuizChallengeKeepsStreakOptionalAndAnswerPrivate")
        add("TravelUITests", "full travel",
            "testReviewConflictingVisitKeepsChosenVersion",
            "testPassportEventPreservesVisitDraft",
            "testEmptyJournalAllowsManualVisitWhenTravelSyncIsUnavailable",
            "testPassportStampScrolling",
            "testPassportCountsRepeatVisitsAndUnknownDates",
            "testReadingIsSeparateFromVisitsAndLogEditDelete",
            "testDeleteOneVisitOrTheWholeCountry",
            "testStampDeletionOnlyAffectsSelectedYear",
            "testPostcardSharesOnlyChosenPhotos",
            "testStarsSetInPassportShowOnTheStrings",
            "testPersonalSuggestionLeavesOutVisitedCountries",
            "testSelectedFriendPostcardCanBeStopped",
            "testWhereNextFromAnEmptyPassport",
            "testWhereNextOfflineFeedbackRequiresConsent",
            "testWhereNextDeclineKeepsSpinsShared",
            "testWhereNextCloudIsSeparateAndRevocable")
        add("JournalLineUITests", "full journal travel",
            "testTapStarsMovesTheStampAndTappingAgainClears",
            "testDragToAnotherLevel",
            "testHoldingStillChangesNothing",
            "testChangingTheCountryLeavesItsStarsAlone",
            "testDragToReorderWithinALevel",
            "testDragToNotRatedAndBackUp",
            "testEmptyJournalOpensPassportToLog",
            "testLargeTextListKeepsEveryActionReachable",
            "testRatingWithoutTheAverageServiceStaysQuiet")
        add("JournalLineUITests", "full photo", "testAddPhotosToAVisitAndRemoveOne", "testPickerOffersTheWholeTrip")
        # Long journals, held drags near an edge, three launches in a row and the page
        # that only an unfolded screen keeps beside the strings stay local.
        add("JournalLineUITests", "local",
            "testScrollingNeverLiftsAStamp",
            "testBusyJournalMovesAStampFarAway",
            "testPhotoAccessStatesAndRetry",
            "testReducedMotionStillMovesStamps",
            "testPageKeepsItsCountryWhenItsStarsDrop",
            "testStarsNoteLeavesAfterTheFirstRating",
            "testPhotoDeletedWhileChoosing")
        add("PhotoImportUITests", "full photo", "testConfirmOnlySelectedVisitsAndRescan")
        add("PhotoImportUITests", "photo",
            "testReturnVisitsShareOneStampAndRescanCleanly",
            "testPassportRepairsUndatedVisitAfterRelaunch",
            "testLimitedRemovalsAndEmptyResult",
            "testDeniedAndRestrictedKeepManualEntry")
        add("PhotoImportUITests", "local",
            "testPassportPhotoAccess",
            "testInterruptedAndLocationlessScansSaveNothing")
        add("RankingSyncUITests", "local", "testPrivateRankingSurvivesSyncAndRelaunch")
        # System post-visit scenarios require an explicit permission mode and simulated location.
        add("PostVisitUITests", "local",
            "testDeniedKeepsQuizIndependent",
            "testCancelBeforePermissions",
            "testSystemPostVisit")
    if accounts:
        add("AccountGateUITests", "full account",
            "testPassportEventWaitsForSignInAndGuestDecision",
            "testAppleOnlyColdStartAndLegalLinks",
            "testCancellationAndFailureStayLocked",
            "testProfileLoadCanRetryWithoutSigningInAgain",
            "testDeniedSessionsAndNotificationCannotRestorePrivateScreens",
            "testSignOutAndDifferentAccountHideOwnerData")
        add("AccountGateUITests", "full",
            "testAppleOnlySignInAndLinksAtAccessibilitySize",
            "testMissingConfigurationKeepsLegalAccess",
            "testWarmAndPendingInvitationCannotBypassSignIn",
            "testRestoredSessionCanOpenQuizNotification",
            "testInvitationAllowsDecliningProfileWithoutLosingPrivateAccess",
            "testImportPrivateGuestVisitsIntoPassport",
            "testDeferImportThenResumeFromSettings",
            "testOfflineReturnKeepsPrivateEdits",
            "testSyntheticDeletionRequiresConfirmationThenLocks",
            "testAccountControlsAvailableBeforeProfileSetup")
        add("IntroUITests", "onboarding",
            "testColdPassportEventDefersUpgradeAndWarmLinkInterruptsTour",
            "testPassportEventYieldsToQuizAndInvitation",
            "testSkipIntroAfterSignInStaysDismissed",
            "testFirstProfileWithoutTripsOffersTheTour",
            "testUpgradeTourReviewsRemindersAndEndsInPassportOnce",
            "testQuizNotificationDefersUpgradeAndPassportShortcut")
        add("IntroUITests", "local",
            "testWelcomeAndGuidedTour",
            "testUpgradeLargeTextSkipStaysDismissed",
            "testReturningAppleProfileResumesInterruptedTour",
            "testInterruptedFirstProfileResumesWithoutReauthentication",
            "testIntroLargeTextKeepsSkipAndExploreReachable")
        add("ReplayUITests", "full replay onboarding",
            "testReplayFillsTheJournalAndLeadsToAProfile",
            "testSkippingGoesToSignInAndTheWelcomeStaysAway")
        add("ReplayUITests", "full replay",
            "testReplayAnyYearAndShareTheVideo",
            "testButtonsAnswerAcrossTheirWholeShape",
            "testExistingJournalIsOnlyOfferedMissingTrips",
            "testDeletedAccountLeavesNothingBehind")
        add("ReplayUITests", "replay",
            "testTripsCanBeLeftOutOfTheJournal",
            "testEditedTripsAreTheOnlyOnesSaved",
            "testRelaunchBeforeSignInKeepsTheTrips",
            "testSearchesWithoutTripsStillReachSignIn",
            "testSkipStopsASlowSearch",
            "testFailedSignInStaysOnTheReplay",
            "testInvitationComesBeforeTheReplay",
            "testHundredsOfTripsStillFinishOnTime",
            "testLargeTextKeepsEveryStepReachable")
    else:
        add("WorldNicheUITests", "account",
            "testAppleIsTheOnlySignInOption",
            "testAppleOnlySignInWithLargeTextRemainsAccessible")
        add("IntroUITests", "onboarding",
            "testSkipIntroExploresWithoutAnAccountAndStaysDismissed",
            "testIntroExplainsDiscoveryAndAllowsGuestCompletion")
        add("IntroUITests", "local",
            "testIntroSignupOpensNativeSignInAndCancellationKeepsAppAvailable",
            "testIntroLargeTextKeepsSkipAndGuestActionsReachable")

    add("GlobeInteractionUITests", "globe",
        "testCountryTapsPreviewWithoutMovingTheGlobeOrOpeningDetails",
        "testResetAppearsOnlyAfterTouchingVisibleGlobe")

    # Wider local phone and Duo coverage includes layout, custom touch gestures,
    # media capture and the availability-dependent Apple Intelligence check.
    add("AdaptiveLayoutUITests", "local",
        "testDiscoverStaysInPlaceWhenItFits",
        "testAboutShowsAppVersionBelowCredits",
        "testCountryDetailPreservesSelectionAndBookmarkThroughRotation",
        "testAtlasCapitalSearchAndCountryPresentationInLandscapeWithLargeText",
        "testGlobePinchExtendsZoomAndStillSelectsTheVisibleCountry")
    add("CountryLocationUITests", "local",
        "testAtlasGlobeRotatesWithAFixedPinAndRecenters",
        "testHideShowAndCountryChangesRestoreTheCorrectLocation",
        "testLocationControlsAndPageScrollingWithLargeText")
    add("CountryReadingUITests", "local",
        "testOnlySharedVisitsAppearBelowTheChart",
        "testTakeMeSomewhereRequiresCompletionAndSharesProgressWithAtlas",
        "testScrollProgressOnlyIncreasesAndSurvivesRelaunch",
        "testReadHoldCancelCompleteAndReopen",
        "testPullAndHoldCompletesOnlyAfterReading",
        "testUnavailableChartKeepsReadingAndCompletionAvailable",
        "testLargeTextReadingAndCompletion")
    add("GlobeInteractionUITests", "local",
        "testHorizontalSweepDoesNotPullTowardAPole",
        "testOneFingerLimbDragKeepsThePlanetCentered",
        "testOneFingerSpinsPreserveAnOffscreenMaximumZoomFrame",
        "testFingerCountTransitionsOnlyTranslateDuringTwoFingerMovement",
        "testEuropeanCountriesAtMaximumZoomAndTwoFingerRepositioning",
        "testMovingPinchAnchorAndPredictableOneFingerRotation",
        "testGlobeCenterCanLeaveTheViewAndResetRecoversIt",
        "testOceanAndTransparentCornersDoNotSelectCountries",
        "testSpinFromPannedGlobeLandsOnTappableDestination",
        "testTransparentCornerLeavesPageScrollingAvailable",
        "testExplorationDemo",
        "testZoomedSweepsAndCircularReversalsKeepPredictableOrientation",
        "testTouchInterruptsResetWithoutCompletingItsCameraMovement")
    add("WorldNicheUITests", "settings", "testRememberedPrivacyChoiceDoesNotPromptOnEdits")
    add("WorldNicheUITests", "local",
        "testDiscoverGuidanceAppearsAboveInteractiveGlobe",
        "testDiscoverGuidanceLargeTextKeepsCountryControlsAccessible",
        "testProfileSaveShowsChosenNameWithoutReviewPrompts",
        "testProfileCheckFailureKeepsSavedNameWithoutExtraPrompts",
        "testOpenFriendProfileRefreshesApprovedNameAutomatically",
        "testFriendPhotoRecoversAfterTemporaryOutageWithoutNavigation",
        "testInvitationSheetFromWarmAndColdURLLaunch",
        "testCountryDiscoveryAndSavedJournal",
        "testAtlasSearch",
        "testAtlasRegionFiltersAndLargeText",
        "testCompanionRespondsWhenModelIsAvailable")

    mapped = set().union(*groups.values())
    if mapped != declared:
        raise ValueError(f"Update scripts/ci_inventory.py. Unmapped UI tests: {sorted(declared - mapped)}. "
                         f"Missing UI tests: {sorted(mapped - declared)}.")
    return groups
