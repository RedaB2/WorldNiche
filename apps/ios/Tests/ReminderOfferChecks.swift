import Foundation

@main
struct ReminderOfferChecks {
    static func main() {
        let suite = "io.worldniche.tests.reminders." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let quiz = ReminderOfferPolicy(key: "niche.reminder.quizOffer", defaults: defaults)
        let postVisit = ReminderOfferPolicy.postVisit(defaults: defaults)
        let background = ReminderOfferPolicy.postVisitBackground(defaults: defaults)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let due = now.addingTimeInterval(14 * 86_400)
        precondition(quiz.canOffer(now: now))
        quiz.snooze(now: now)
        precondition(!quiz.canOffer(now: now))
        precondition(postVisit.canOffer(now: now))

        // An earlier version already promised a 14-day break. Honor that date.
        defaults.set(due, forKey: "niche.reminders.postVisitOffer")
        postVisit.snooze(now: now)
        precondition(!postVisit.canOffer(now: due.addingTimeInterval(-1)))
        precondition(postVisit.canOffer(now: due))

        let saved = UserDefaults(suiteName: suite)!
        let reopened = ReminderOfferPolicy(key: "niche.reminder.quizOffer", defaults: saved)
        precondition(!reopened.canOffer(now: due.addingTimeInterval(-1)))
        precondition(reopened.canOffer(now: due))
        reopened.snooze(now: due)
        precondition(!quiz.canOffer(now: due))

        postVisit.snooze(now: due)
        precondition(background.canOffer(now: due))
        background.snooze(now: due)
        let next = due.addingTimeInterval(48 * 3_600)
        let savedPostVisit = ReminderOfferPolicy.postVisit(defaults: saved)
        let savedBackground = ReminderOfferPolicy.postVisitBackground(defaults: saved)
        for policy in [savedPostVisit, savedBackground] {
            precondition(!policy.canOffer(now: next.addingTimeInterval(-1)))
            precondition(policy.canOffer(now: next))
        }
        precondition(!quiz.canOffer(now: next))

        postVisit.decline()
        postVisit.snooze(now: next)
        precondition(!savedPostVisit.canOffer(now: .distantFuture))
        precondition(savedBackground.canOffer(now: next))
        background.decline()
        background.snooze(now: next)
        precondition(!savedBackground.canOffer(now: .distantFuture))
        quiz.decline()
        precondition(!reopened.canOffer(now: .distantFuture))
        reopened.reset()
        precondition(quiz.canOffer(now: now))
        precondition(!postVisit.canOffer(now: .distantFuture))
        precondition(!background.canOffer(now: .distantFuture))
        print("Reminder offers passed 48-hour and 14-day cooldown, relaunch, refusal, reset and separation checks.")
    }
}
