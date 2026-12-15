import Foundation

@main
struct IntroChecks {
    static func main() {
        let suite = "worldniche-intro-checks.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let progress = IntroProgress(defaults: defaults)
        var checks = 0
        func expect(_ value: Bool, _ message: String) {
            precondition(value, message)
            checks += 1
        }
        func start(_ owner: UUID, restored: Bool = false, profile: Bool = false,
                   journal: Bool = false, interrupted: Bool = false) -> IntroProgress.Presentation {
            IntroProgress(defaults: defaults).begin(for: owner, restoredSession: restored, hasProfile: profile,
                                                    hasJournal: journal, interrupted: interrupted)
        }

        let existing = UUID()
        let firstSignIn = UUID()
        defaults.set(true, forKey: "niche.introCompleted.v1")
        defaults.set(false, forKey: "existing-sharing-choice")
        defaults.set(["MA"], forKey: "niche.visited")
        expect(start(existing, restored: true, interrupted: true) == .finished, "An invitation or quiz opens first")
        expect(start(existing, restored: true) == .upgrade, "An interruption leaves the upgrade available")
        expect(start(existing, restored: true) == .upgrade, "A relaunch before choosing an action resumes the upgrade")
        expect(start(firstSignIn) == .introduction, "Another account's old intro cannot suppress a new welcome")
        expect(start(firstSignIn, restored: true) == .introduction, "An incomplete first sign-in stays a first run")
        progress.complete(for: existing)
        expect(start(existing, restored: true) == .finished, "A completed upgrade stays dismissed after relaunch")
        expect(start(existing, profile: true) == .finished, "Signing back in does not repeat the upgrade")
        expect(start(firstSignIn) == .introduction, "Completion is private to each account")
        progress.complete(for: firstSignIn)
        expect(start(firstSignIn, restored: true) == .finished, "A new account never gets both introductions")
        progress.erase(for: existing)
        expect(start(existing, profile: true) == .upgrade, "Local erasure removes the owner's receipt")
        expect(start(firstSignIn, restored: true) == .finished, "Erasure preserves another account's receipt")
        expect(defaults.bool(forKey: "niche.introCompleted.v1"), "Legacy progress is unchanged")
        expect(defaults.stringArray(forKey: "niche.visited") == ["MA"], "Completion preserves exploration")
        expect(defaults.object(forKey: "existing-sharing-choice") as? Bool == false, "Completion preserves a privacy choice")
        defaults.removeObject(forKey: "niche.introCompleted.v1")
        expect(start(UUID(), profile: true) == .upgrade, "A returning Apple profile needs no local intro flag")
        expect(start(UUID(), journal: true) == .upgrade, "Earlier journal activity qualifies without a profile")
        expect(start(UUID(), restored: true) == .upgrade, "Offline session restoration does not need a profile lookup")
        expect(start(UUID()) == .introduction, "A new account sees the original introduction")
        print("\(checks) intro checks passed")
    }
}
