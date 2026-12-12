import Foundation
import Observation
#if os(iOS)
import UIKit
#endif

@MainActor
protocol AnalyticsTransport: AnyObject {
    func start(projectToken: String, host: String, context: [String: String])
    func update(context: [String: String])
    func capture(_ name: String, active: Bool, operation: String, kind: String)
    func flush()
    func stop()
}

struct AnalyticsConfiguration {
    let projectToken: String
    let host: String

    // A single approved App Store build, with no runtime switch for enabling a rollout.
    static func release(_ info: [String: Any]) -> Self? {
        guard let approved = info["AnalyticsApprovedBuild"] as? String, !approved.isEmpty,
              approved == info["CFBundleVersion"] as? String,
              let token = info["AnalyticsProjectToken"] as? String,
              token.wholeMatch(of: /phc_[a-zA-Z0-9_-]{20,128}/) != nil,
              let region = info["AnalyticsRegion"] as? String, ["us", "eu"].contains(region)
        else { return nil }
        return Self(projectToken: token, host: "https://\(region).i.posthog.com")
    }
}

@MainActor @Observable
final class Telemetry {
    static let shared = makeAppTelemetry()
    private(set) var enabled = false
    var available: Bool { configuration != nil }
    private let configuration: AnalyticsConfiguration?
    private let transport: AnalyticsTransport?
    private let defaults: UserDefaults
    private let app: [String: String]
    private let now: () -> Date
    private static let key = "niche.analytics.v1"
    @ObservationIgnored private var identity: Identity?
    @ObservationIgnored private var account = false
    @ObservationIgnored private var foreground = true

    private struct Identity: Codable {
        let account: Bool
        let actor: UUID
        var session: UUID
        var lastSeen: Date
    }

    init(defaults: UserDefaults, configuration: AnalyticsConfiguration?, transport: AnalyticsTransport?,
         app: [String: String], now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.configuration = configuration
        self.transport = transport
        self.app = app
        self.now = now
    }

    // No account or Apple identifier ever crosses this interface.
    func launch(account: Bool) {
        self.account = account
        guard !enabled, let data = defaults.data(forKey: Self.key) else { return }
        guard available, let saved = try? JSONDecoder().decode(Identity.self, from: data),
              saved.account == account else { reset(); return }
        begin(saved)
    }

    func consent(_ value: Bool) {
        guard enabled != value else { return }
        if value { begin(nil) } else { reset() }
    }

    func reset() {
        enabled = false
        identity = nil
        defaults.removeObject(forKey: Self.key)
        transport?.stop()
    }

    // A guest choosing sign-in keeps the device preference, never the guest identifier.
    // Leaving an account, including switching directly to another, revokes consent.
    func changeWorkspace(account: Bool) {
        let leaving = self.account
        self.account = account
        guard enabled else { return }
        if leaving { reset() }
        else if account { begin(nil) }
    }

    func setForeground(_ value: Bool) {
        guard value != foreground else { return }
        foreground = value
        guard enabled else { return }
        if value { touch() } else { transport?.flush() }
    }

    func record(_ event: AnalyticsEvent) {
        guard enabled, foreground else { return }
        touch()
        transport?.capture("wn_" + event.rawValue, active: event.isActive, operation: "", kind: "")
    }

    func failure(_ operation: AnalyticsOperation, kind: AnalyticsFailure) {
        guard enabled, foreground else { return }
        touch()
        transport?.capture("wn_failure", active: false, operation: operation.rawValue, kind: kind.rawValue)
    }

    private func begin(_ saved: Identity?) {
        guard let configuration, let transport else { return }
        let date = now()
        var current = saved ?? Identity(account: account, actor: UUID(), session: UUID(), lastSeen: date)
        let newSession = saved == nil || expired(current, date)
        if newSession { current.session = UUID() }
        current.lastSeen = date
        persist(current)
        if enabled { transport.update(context: context(current)) }
        else { transport.start(projectToken: configuration.projectToken, host: configuration.host, context: context(current)) }
        enabled = true
        if newSession { started() }
    }

    private func touch() {
        guard var current = identity else { return }
        let date = now()
        if expired(current, date) {
            current.session = UUID()
            transport?.update(context: context(current))
            started()
        }
        current.lastSeen = date
        persist(current)
    }

    private func started() {
        transport?.capture("wn_session_started", active: false, operation: "", kind: "")
    }

    private func expired(_ current: Identity, _ date: Date) -> Bool {
        !(0..<1800).contains(date.timeIntervalSince(current.lastSeen))
    }

    private func persist(_ current: Identity) {
        identity = current
        defaults.set(try? JSONEncoder().encode(current), forKey: Self.key)
    }

    private func context(_ current: Identity) -> [String: String] {
        app.merging(["wn_schema": "1", "wn_environment": "production",
                     "wn_actor": current.actor.uuidString, "wn_session": current.session.uuidString,
                     "wn_audience": current.account ? "account" : "guest"]) { _, new in new }
    }

    private static func makeAppTelemetry() -> Telemetry {
        #if os(iOS) && !DEBUG && !targetEnvironment(simulator)
        let info = Bundle.main.infoDictionary ?? [:]
        let process = ProcessInfo.processInfo
        let testing = process.environment["XCTestConfigurationFilePath"] != nil
            || process.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
            || process.arguments.contains { $0.hasPrefix("-worldniche-") }
        let config = testing ? nil : AnalyticsConfiguration.release(info)
        var hardware = utsname()
        uname(&hardware)
        let model = withUnsafeBytes(of: &hardware.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let device = model == "iPhone19,4" ? "duo" : UIDevice.current.userInterfaceIdiom == .pad ? "tablet" : "phone"
        return Telemetry(defaults: .standard, configuration: config, transport: PostHogTransport(),
                         app: ["wn_version": info["CFBundleShortVersionString"] as? String ?? "0",
                               "wn_build": info["CFBundleVersion"] as? String ?? "0",
                               "wn_os": UIDevice.current.systemVersion, "wn_device": device])
        #elseif DEBUG && targetEnvironment(simulator)
        if processIsAnalyticsFixture, let store = UserDefaults(suiteName: "io.worldniche.analytics-fixture") {
            if ProcessInfo.processInfo.arguments.contains("fresh") {
                store.removeObject(forKey: key)
            }
            return Telemetry(defaults: store, configuration: .init(projectToken: "", host: ""),
                             transport: AnalyticsFixture(), app: [:])
        }
        #endif
        return Telemetry(defaults: .standard, configuration: nil, transport: nil, app: [:])
    }
}

#if DEBUG && targetEnvironment(simulator)
private let processIsAnalyticsFixture = ProcessInfo.processInfo.arguments.contains("-worldniche-analytics-fixture")

@MainActor private final class AnalyticsFixture: AnalyticsTransport {
    func start(projectToken: String, host: String, context: [String: String]) {}
    func update(context: [String: String]) {}
    func capture(_ name: String, active: Bool, operation: String, kind: String) {}
    func flush() {}
    func stop() {}
}
#endif
