import Foundation

/// One local key per feature. A date is the earliest next offer. A saved
/// refusal stays in effect until the person changes their mind in Settings.
struct ReminderOfferPolicy {
    private static let postVisitCooldown: TimeInterval = 48 * 60 * 60
    private let key: String
    private let defaults: UserDefaults
    private let cooldown: TimeInterval

    init(key: String, defaults: UserDefaults = .standard, cooldown: TimeInterval = 14 * 24 * 60 * 60) {
        self.key = key
        self.defaults = defaults
        self.cooldown = cooldown
    }

    static func postVisit(defaults: UserDefaults = .standard) -> Self {
        Self(key: "niche.reminders.postVisitOffer", defaults: defaults, cooldown: postVisitCooldown)
    }

    static func postVisitBackground(defaults: UserDefaults = .standard) -> Self {
        Self(key: "niche.reminders.postVisitBackgroundOffer", defaults: defaults, cooldown: postVisitCooldown)
    }

    func canOffer(now: Date = .now) -> Bool {
        guard let choice = defaults.object(forKey: key) else { return true }
        guard let next = choice as? Date else { return false }
        return now >= next
    }

    /// Record when shown, so navigating away also takes a break.
    func snooze(now: Date = .now) {
        guard canOffer(now: now) else { return }
        defaults.set(now.addingTimeInterval(cooldown), forKey: key)
    }

    func decline() { defaults.set(false, forKey: key) }
    func reset() { defaults.removeObject(forKey: key) }
}
