import Foundation

@main
struct ReminderOfferChecks {
    static func main() {
        let suite = "io.worldniche.tests.reminders." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let quiz = ReminderOfferPolicy(key: "quiz", defaults: defaults)
        let postVisit = ReminderOfferPolicy(key: "postVisit", defaults: defaults)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let due = now.addingTimeInterval(14 * 86_400)
        precondition(quiz.canOffer(now: now))
        quiz.snooze(now: now)
        precondition(!quiz.canOffer(now: now))
        precondition(postVisit.canOffer(now: now))

        let reopened = ReminderOfferPolicy(key: "quiz", defaults: UserDefaults(suiteName: suite)!)
        precondition(!reopened.canOffer(now: due.addingTimeInterval(-1)))
        precondition(reopened.canOffer(now: due))
        reopened.snooze(now: due)
        precondition(!quiz.canOffer(now: due))

        postVisit.decline()
        postVisit.snooze(now: due)
        precondition(!postVisit.canOffer(now: .distantFuture))
        quiz.decline()
        precondition(!reopened.canOffer(now: .distantFuture))
        reopened.reset()
        precondition(quiz.canOffer(now: now))
        precondition(!postVisit.canOffer(now: .distantFuture))
        print("Reminder offers passed cooldown, relaunch, refusal, reset and feature separation checks.")
    }
}
