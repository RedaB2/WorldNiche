/// Only these actions can leave the app. Never include the item acted on,
/// the view's title, a link, user input or a server response.
enum AnalyticsEvent: String, CaseIterable, Sendable {
    case onboardingStarted = "onboarding_started"
    case onboardingDiscoveries = "onboarding_discoveries"
    case onboardingFriends = "onboarding_friends"
    case onboardingCompleted = "onboarding_completed"
    case onboardingSkipped = "onboarding_skipped"
    case discoverOpened = "discover_opened"
    case globeSpun = "globe_spun"
    case globeSelected = "globe_selected"
    case globeCardTapped = "globe_card_tapped"
    case atlasOpened = "atlas_opened"
    case atlasFiltered = "atlas_filtered"
    case atlasSearched = "atlas_searched"
    case atlasSelected = "atlas_selected"
    case countryOpened = "country_opened"
    case factAdvanced = "fact_advanced"
    case sourceTapped = "source_tapped"
    case musicTapped = "music_tapped"
    case musicRetried = "music_retried"
    case explorationCompleted = "exploration_completed"
    case companionOpened = "companion_opened"
    case companionSubmitted = "companion_submitted"
    case quizRequested = "quiz_requested"
    case reminderOpened = "reminder_opened"
    case quizOpened = "quiz_opened"
    case quizSubmitted = "quiz_submitted"
    case quizCompleted = "quiz_completed"
    case quizRetried = "quiz_retried"
    case streakOpened = "streak_opened"
    case bookmarkAdded = "bookmark_added"
    case bookmarkRemoved = "bookmark_removed"
    case journalOpened = "journal_opened"
    case journalSelected = "journal_selected"
    case journalSyncRetried = "journal_sync_retried"
    case noteOpened = "note_opened"
    case noteSaved = "note_saved"
    case profileOpened = "profile_opened"
    case signInOpened = "sign_in_opened"
    case signedIn = "signed_in"
    case profileSetupCompleted = "profile_setup_completed"
    case friendOpened = "friend_opened"
    case inviteRequested = "invite_requested"
    case inviteCreated = "invite_created"
    case inviteOpened = "invite_opened"
    case inviteRetried = "invite_retried"
    case inviteAccepted = "invite_accepted"

    /// Count intentional feature use. Startup, onboarding, identity changes,
    /// automatic navigation and background work cannot make a user active.
    var isActive: Bool {
        switch self {
        case .globeSpun, .globeSelected, .globeCardTapped, .atlasOpened, .atlasFiltered,
             .atlasSearched, .atlasSelected, .countryOpened, .factAdvanced, .sourceTapped,
             .musicTapped, .musicRetried, .explorationCompleted, .companionOpened,
             .companionSubmitted, .quizRequested, .quizSubmitted, .quizCompleted,
             .quizRetried, .streakOpened, .bookmarkAdded, .bookmarkRemoved, .journalOpened,
             .journalSelected, .journalSyncRetried, .noteOpened, .noteSaved, .friendOpened,
             .inviteRequested, .inviteRetried:
            true
        case .onboardingStarted, .onboardingDiscoveries, .onboardingFriends, .onboardingCompleted,
             .onboardingSkipped, .discoverOpened, .reminderOpened, .quizOpened, .profileOpened,
             .signInOpened, .signedIn, .profileSetupCompleted,
             .inviteCreated, .inviteOpened, .inviteAccepted:
            false
        }
    }
}

enum AnalyticsOperation: String, CaseIterable, Sendable {
    case authentication
    case deletion
    case profileLoad = "profile_load"
    case profileSave = "profile_save"
    case journalSync = "journal_sync"
    case inviteCreate = "invite_create"
    case inviteRedeem = "invite_redeem"
    case quizLoad = "quiz_load"
    case quizSubmit = "quiz_submit"
    case quizStandings = "quiz_standings"
    case quizReminder = "quiz_reminder"
    case musicLoad = "music_load"
    case companion
}

enum AnalyticsFailure: String, CaseIterable, Sendable {
    case unavailable
    case network
    case invalidResponse = "invalid_response"
    case denied
    case rateLimited = "rate_limited"
    case storage
    case unknown
}
