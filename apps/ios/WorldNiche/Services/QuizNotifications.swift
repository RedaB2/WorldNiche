import UIKit
import UserNotifications
import Observation

@MainActor @Observable
final class QuizNotifications {
    static let shared = QuizNotifications()
    private let defaults: UserDefaults
    private let center = UNUserNotificationCenter.current()
    private var preference: Bool?
    private static let ownerKey = "niche.reminder.owner"
    private var preferenceOwner: UUID?
    var enabled: Bool { preference == true && preferenceOwner != nil && preferenceOwner == social?.activeOwner }
    private var offers: ReminderOfferPolicy {
        ReminderOfferPolicy(key: "niche.reminder.quizOffer", defaults: defaults)
    }
    private(set) var blocked = false
    private var permissionRequest: UUID?
    var working: Bool { permissionRequest != nil }
    private(set) var message: String?
    var openQuiz: UUID?
    private var token: String?
    private var revision = 0
    private var syncing = false
    private weak var social: SocialStore?
    private var retryTask: Task<Void, Never>?
    private var installation: UUID {
        if let raw = defaults.string(forKey: "niche.reminder.installation"), let id = UUID(uuidString: raw) { return id }
        let id = UUID()
        defaults.set(id.uuidString, forKey: "niche.reminder.installation")
        return id
    }

    private init() {
        #if DEBUG && targetEnvironment(simulator)
        defaults = SocialUITestFixture.reminderDefaults ?? .standard
        #else
        defaults = .standard
        #endif
        // Version 1.1 left this key absent until the person chose a preference.
        preference = defaults.object(forKey: "niche.reminder.enabled") as? Bool
    }

    // Capture the previous app's workspace before restoration can select a
    // different account. Guest opt-ins never become account permissions.
    func prepareForLaunch(_ social: SocialStore) {
        self.social = social
        guard preference == true else { return }
        if let saved = defaults.string(forKey: Self.ownerKey) {
            preferenceOwner = UUID(uuidString: saved)
        } else {
            preferenceOwner = social.quiz.owner
            defaults.set(preferenceOwner?.uuidString ?? "guest", forKey: Self.ownerKey)
        }
    }

    func refresh(_ social: SocialStore) async {
        self.social = social
        guard let owner = social.activeOwner, social.api != nil, !working else { return }
        if preference == true && preferenceOwner != owner { clearPreference(); return }
        if preference == nil {
            await synchronize()
            return
        }
        let settings = await center.notificationSettings()
        guard !Task.isCancelled, !working, social.activeOwner == owner else { return }
        blocked = settings.authorizationStatus == .denied
        if blocked || (enabled && settings.authorizationStatus == .notDetermined) {
            setPreference(false)
        } else if enabled && !social.deletionPending && [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) {
            UIApplication.shared.registerForRemoteNotifications()
        }
        await synchronize()
    }

    func canSuggest(_ social: SocialStore) -> Bool {
        preference == nil && !working && !blocked && social.api != nil && social.quiz.today != nil
            && !social.deletionPending && !social.presentsInvitation
    }

    /// Called only by a visible quiz result or streak. Inspect the shared iOS
    /// permission without asking for access. Only the button may request it.
    func beginOffer(_ social: SocialStore) async -> Bool {
        guard canSuggest(social), offers.canOffer() else { return false }
        let owner = social.quiz.owner
        let day = social.quiz.day
        let settings = await center.notificationSettings()
        guard !Task.isCancelled, owner == social.quiz.owner, day == social.quiz.day,
              canSuggest(social), offers.canOffer() else { return false }
        if settings.authorizationStatus == .denied {
            blocked = true
            setPreference(false)
            return false
        }
        offers.snooze()
        return true
    }

    func setEnabled(_ value: Bool, social: SocialStore) async {
        self.social = social
        message = nil
        if !value {
            clearPreference()
            return
        }
        guard !working, social.api != nil, let owner = social.activeOwner else { return }
        let request = UUID()
        permissionRequest = request
        defer { if permissionRequest == request { permissionRequest = nil } }
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound])
            guard permissionRequest == request, social.activeOwner == owner else { return }
            blocked = !granted
            setPreference(granted)
            if granted { UIApplication.shared.registerForRemoteNotifications() }
        } catch {
            if permissionRequest == request {
                message = "Couldn’t request notification permission. Please try again."
                if !Task.isCancelled { Telemetry.shared.failure(.quizReminder, kind: .unavailable) }
            }
            return
        }
        await synchronize()
    }

    private func setPreference(_ value: Bool) {
        let owner = value ? social?.activeOwner : nil
        guard !value || owner != nil, preference != value || preferenceOwner != owner else { return }
        revision += 1
        if preference == true || value { defaults.set(true, forKey: "niche.reminder.needsSync") }
        preference = value
        preferenceOwner = owner
        defaults.set(value, forKey: "niche.reminder.enabled")
        defaults.set(owner?.uuidString, forKey: Self.ownerKey)
    }

    func endSession() {
        openQuiz = nil
        permissionRequest = nil
        if preference == true || defaults.bool(forKey: "niche.reminder.needsSync") { clearPreference() }
    }

    func clearPreference() {
        permissionRequest = nil
        setPreference(false)
        if defaults.bool(forKey: "niche.reminder.needsSync") {
            Task {
                let notifications = await center.deliveredNotifications()
                let quiz = notifications.filter { $0.request.content.userInfo["quizDay"] != nil }
                center.removeDeliveredNotifications(withIdentifiers: quiz.map { $0.request.identifier })
            }
            UIApplication.shared.unregisterForRemoteNotifications()
            Task { await synchronize() }
        }
    }

    func receivedToken(_ data: Data) {
        token = data.map { String(format: "%02x", $0) }.joined()
        Task { await synchronize() }
    }

    func registrationFailed() {
        if enabled {
            if message == nil { Telemetry.shared.failure(.quizReminder, kind: .unavailable) }
            message = "Couldn’t connect to Apple Push Notifications. Reopen the app to retry."
        }
    }

    // Serialize preference changes so a slow enable request cannot win after an opt-out.
    func synchronize() async {
        revision += 1
        guard !syncing else { return }
        syncing = true
        defer { syncing = false }
        while let social, let api = social.api {
            let version = revision
            guard preference != true || enabled else { return }
            let wantsPush = enabled
            guard wantsPush || defaults.bool(forKey: "niche.reminder.needsSync") else { return }
            guard !wantsPush || token != nil else { return }
            #if DEBUG
            let sandbox = true
            #else
            let sandbox = false
            #endif
            do {
                try await api.setQuizReminder(installation: installation, token: token, sandbox: sandbox,
                    zone: TimeZone.current.identifier, enabled: wantsPush, completed: wantsPush ? social.quiz.today?.day : nil,
                    owner: wantsPush ? preferenceOwner : nil)
                if revision == version {
                    defaults.set(false, forKey: "niche.reminder.needsSync")
                    message = nil
                    retryTask?.cancel()
                    return
                }
            } catch {
                if revision == version {
                    if message == nil && !Task.isCancelled { Telemetry.shared.failure(.quizReminder, kind: .unavailable) }
                    message = "Reminder settings are waiting to sync."
                    defaults.set(true, forKey: "niche.reminder.needsSync")
                    retryTask?.cancel()
                    retryTask = Task {
                        do { try await Task.sleep(for: .seconds(60)) } catch { return }
                        await synchronize()
                    }
                    return
                }
            }
        }
    }
}

final class QuizAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    weak var social: SocialStore?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        if let social { QuizNotifications.shared.prepareForLaunch(social) }
        let reminders = PostVisitReminders.shared
        reminders.launch()
        // A significant-change wake may have neither a launch option nor a scene.
        // Resolve the existing local workspace without initiating a network sync.
        if reminders.enabled, let social {
            Task { await reminders.restoreLocalWorkspace(social) }
        }
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        QuizNotifications.shared.receivedToken(deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        QuizNotifications.shared.registrationFailed()
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void) {
        let identifier = notification.request.identifier
        Task { @MainActor in
            guard PostVisitReminders.isPostVisit(identifier), PostVisitReminders.shared.shouldPresent(identifier) else {
                completionHandler([])
                return
            }
            completionHandler([.banner, .list, .sound])
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping @Sendable () -> Void) {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { completionHandler(); return }
        let identifier = response.notification.request.identifier
        let opensQuiz = response.notification.request.content.userInfo["quizDay"] != nil
        Task { @MainActor in
            guard self.social?.activeOwner != nil || self.social?.resolvingSession == true else {
                completionHandler()
                return
            }
            if PostVisitReminders.isPostVisit(identifier) { PostVisitReminders.shared.open(identifier) }
            else if opensQuiz { QuizNotifications.shared.openQuiz = UUID() }
            // UIKit updates its scene snapshot from this completion handler.
            completionHandler()
        }
    }
}
