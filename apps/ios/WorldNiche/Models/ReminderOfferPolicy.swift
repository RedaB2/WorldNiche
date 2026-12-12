import Foundation

/// One local key per feature. A date is the earliest next offer. A saved
/// refusal stays in effect until the person changes their mind in Settings.
struct ReminderOfferPolicy {
    static let cooldown: TimeInterval = 14 * 24 * 60 * 60
    private let key: String
    private let defaults: UserDefaults

    init(key: String, defaults: UserDefaults = .standard) {
        self.key = key
        self.defaults = defaults
    }

    func canOffer(now: Date = .now) -> Bool {
        guard let choice = defaults.object(forKey: key) else { return true }
        guard let next = choice as? Date else { return false }
        return now >= next
    }

    /// Record when shown, so navigating away also takes a break.
    func snooze(now: Date = .now) {
        guard canOffer(now: now) else { return }
        defaults.set(now.addingTimeInterval(Self.cooldown), forKey: key)
    }

    func decline() { defaults.set(false, forKey: key) }
    func reset() { defaults.removeObject(forKey: key) }
}
