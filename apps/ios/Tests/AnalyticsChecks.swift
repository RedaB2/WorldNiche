import Foundation

@MainActor private final class Spy: AnalyticsTransport {
    var starts = 0, stops = 0, flushes = 0
    var context: [String: String] = [:]
    var events: [(String, Bool, String, String)] = []
    func start(projectToken: String, host: String, context: [String: String]) {
        starts += 1
        self.context = context
    }
    func update(context: [String: String]) { self.context = context }
    func capture(_ name: String, active: Bool, operation: String, kind: String) {
        events.append((name, active, operation, kind))
    }
    func flush() { flushes += 1 }
    func stop() { stops += 1 }
}

@main struct AnalyticsChecks {
    @MainActor static func main() throws {
        let schema: [String: Any] = [
            "events": Dictionary(uniqueKeysWithValues: AnalyticsEvent.allCases.map { ($0.rawValue, $0.isActive) }),
            "operations": AnalyticsOperation.allCases.map(\.rawValue),
            "failures": AnalyticsFailure.allCases.map(\.rawValue),
            "crashes": ["SIGABRT", "SIGILL", "SIGTRAP", "SIGSEGV", "SIGBUS", "SIGFPE", "SIGSYS", "SIGQUIT",
                        "SwiftTrap", "NSException", "MachException", "OutOfMemory", "Fatal"]
        ]
        let data = try JSONSerialization.data(withJSONObject: schema, options: [.sortedKeys, .prettyPrinted])
        if CommandLine.arguments.contains("--schema") {
            print(String(decoding: data, as: UTF8.self))
            return
        }
        let expected = try Data(contentsOf: URL(fileURLWithPath: "tools/analytics/schema.json"))
        precondition(data + Data([10]) == expected, "Run bash apps/ios/Scripts/test_analytics.sh --schema > tools/analytics/schema.json")
        let suite = "wn.test." + UUID().uuidString
        let store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        let config = AnalyticsConfiguration(projectToken: "", host: "")
        var settings = ["AnalyticsProjectToken": "phc_" + String(repeating: "0", count: 24),
                        "AnalyticsRegion": "eu", "AnalyticsApprovedBuild": "19", "CFBundleVersion": "19"]
        precondition(AnalyticsConfiguration.release(settings)?.host == "https://eu.i.posthog.com")
        for (key, value) in [("AnalyticsProjectToken", "phx_" + String(repeating: "0", count: 24)),
                             ("AnalyticsRegion", "example.org"), ("AnalyticsApprovedBuild", "18")] {
            var invalid = settings
            invalid[key] = value
            precondition(AnalyticsConfiguration.release(invalid) == nil)
        }
        settings.removeAll()
        precondition(AnalyticsConfiguration.release(settings) == nil)
        let spy = Spy()
        var date = Date(timeIntervalSince1970: 86400 - 1)
        func instance(_ available: Bool = true) -> Telemetry {
            Telemetry(defaults: store, configuration: available ? config : nil, transport: spy, app: [:], now: { date })
        }
        let disabled = instance(false)
        disabled.setForeground(true)
        disabled.validatedWorkspace("A")
        disabled.consent(true)
        disabled.record(.countryOpened)
        let account = instance()
        account.setForeground(true)
        account.consent(true)
        account.validatedWorkspace("A")
        account.record(.quizRequested)
        account.failure(.profileLoad, kind: .unknown)
        precondition(spy.starts == 0 && spy.events.isEmpty)
        account.consent(true)
        account.consent(true)
        let initial = spy.context
        precondition(spy.starts == 1 && spy.events.count == 1 && spy.events.first?.0 == "wn_session_started")
        precondition(initial["wn_audience"] == "account" && initial["wn_actor"] != initial["wn_session"])
        precondition(!initial.values.contains("A"))
        account.record(.discoverOpened)
        precondition(!spy.events.last!.1)
        account.setForeground(false)
        account.record(.countryOpened)
        precondition(spy.events.count == 2 && spy.flushes == 1)
        date.addTimeInterval(2)
        let relaunched = instance()
        relaunched.validatedWorkspace("A")
        relaunched.record(.quizSubmitted)
        precondition(spy.starts == 1 && spy.events.count == 2)
        relaunched.setForeground(true)
        precondition(spy.starts == 2 && spy.events.count == 2 && spy.context == initial)
        relaunched.record(.quizSubmitted)
        precondition(spy.events.last!.1)
        date.addTimeInterval(1800)
        relaunched.failure(.journalSync, kind: .network)
        precondition(spy.context["wn_session"] != initial["wn_session"] && spy.context["wn_actor"] == initial["wn_actor"])
        precondition(spy.events.count == 5 && spy.events.last! == ("wn_failure", false, "journal_sync", "network"))
        // A different validated account cannot restore consent from disk, even on a cold start.
        let other = instance()
        other.setForeground(true)
        other.validatedWorkspace("B")
        precondition(!other.enabled && spy.stops == 1 && spy.starts == 2)
        other.consent(true)
        precondition(spy.context["wn_actor"] != initial["wn_actor"])
        other.validatedWorkspace("A")
        precondition(!other.enabled && spy.stops == 2)
        other.consent(true)
        other.consent(false)
        let count = spy.events.count
        other.record(.noteSaved)
        other.failure(.quizLoad, kind: .network)
        let optedOut = instance()
        optedOut.setForeground(true)
        optedOut.validatedWorkspace("A")
        precondition(!optedOut.enabled && spy.events.count == count && spy.stops == 3)
        optedOut.consent(true)
        let revoked = instance()
        revoked.validatedWorkspace(nil)
        revoked.setForeground(true)
        revoked.validatedWorkspace("A")
        precondition(!revoked.enabled && spy.stops == 4 && spy.events.count == count + 1)
        // Background location wake after inactivity must never start another session.
        revoked.consent(true)
        revoked.setForeground(false)
        date.addTimeInterval(1800)
        let beforeReturn = spy.events.count
        revoked.setForeground(true)
        revoked.record(.quizRequested)
        revoked.failure(.journalSync, kind: .network)
        precondition(spy.events.count == beforeReturn)
        revoked.validatedWorkspace("A")
        precondition(spy.events.count == beforeReturn + 1 && spy.events.last?.0 == "wn_session_started")
        revoked.setForeground(false)
        let wake = instance()
        let starts = spy.starts
        date.addTimeInterval(3600)
        wake.validatedWorkspace("A")
        wake.record(.discoverOpened)
        precondition(!wake.enabled && spy.starts == starts)
        wake.validatedWorkspace(nil)
        wake.setForeground(true)
        precondition(spy.starts == starts)
        print("PASS: analytics schema, configuration, opt-in, session boundaries, workspace rotation, errors and purge.")
    }
}
