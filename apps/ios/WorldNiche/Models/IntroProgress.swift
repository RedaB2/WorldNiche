import Foundation

struct IntroProgress {
    enum Presentation: String { case introduction, upgrade, finished }

    private let defaults: UserDefaults
    private var skipsPresentation = false
    private var ignoresExistingActivity = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // The old intro flag was device-wide. Only the validated account can
    // decide which welcome to show, including on a shared device.
    private func key(_ owner: UUID) -> String { "niche.intro.v2.\(owner.uuidString)" }

    /// Someone has signed in on this device since it was set up or restored.
    var hasSignedInBefore: Bool {
        defaults.dictionaryRepresentation().keys.contains { $0.hasPrefix("niche.intro.v2.") }
    }

    func begin(for owner: UUID, restoredSession: Bool, hasProfile: Bool, hasJournal: Bool,
               interrupted: Bool) -> Presentation {
        guard !skipsPresentation else { return .finished }
        let welcome: Presentation
        if let saved = defaults.string(forKey: key(owner)), let previous = Presentation(rawValue: saved) {
            welcome = previous
        } else {
            let returning = restoredSession || hasProfile || hasJournal
            welcome = returning && !ignoresExistingActivity ? .upgrade : .introduction
            // An interrupted first sign-in becomes a restored session on relaunch.
            // Remember the route without counting an interruption as completion.
            defaults.set(welcome.rawValue, forKey: key(owner))
        }
        return interrupted ? .finished : welcome
    }

    func complete(for owner: UUID) {
        defaults.set(Presentation.finished.rawValue, forKey: key(owner))
    }

    func erase(for owner: UUID) {
        defaults.removeObject(forKey: key(owner))
    }

    static func appProgress(defaults: UserDefaults, arguments: [String] = ProcessInfo.processInfo.arguments) -> IntroProgress {
        var progress = IntroProgress(defaults: defaults)
        #if DEBUG && targetEnvironment(simulator)
        if let index = arguments.firstIndex(of: "-worldniche-intro-fixture"), arguments.indices.contains(index + 1) {
            let mode = arguments[index + 1]
            let suite = "io.worldniche.app.intro-ui-fixture"
            if let fixture = UserDefaults(suiteName: suite) {
                if mode == "fresh" || mode == "upgrade" { fixture.removePersistentDomain(forName: suite) }
                if mode == "upgrade" { fixture.set(true, forKey: "niche.introCompleted.v1") }
                progress = IntroProgress(defaults: fixture)
                progress.ignoresExistingActivity = mode == "fresh" || mode == "resume"
            }
        }
        progress.skipsPresentation = arguments.contains("-worldniche-skip-intro")
        #endif
        return progress
    }
}
