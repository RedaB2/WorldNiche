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
    @ObservationIgnored private var workspace: String?
    @ObservationIgnored private var foreground = false

    private struct Identity: Codable {
        let workspace: String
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

    // This local boundary never enters the transport. Only the validated foreground
    // workspace may restore consent. A location wake has no foreground session.
    func validatedWorkspace(_ value: String?) {
        if let previous = identity?.workspace ?? workspace, previous != value { reset() }
        let returning = workspace == nil
        workspace = value
        guard let value else {
            if enabled || defaults.data(forKey: Self.key) != nil { reset() }
            return
        }
        if enabled {
            if foreground && returning { touch() }
            return
        }
        guard let data = defaults.data(forKey: Self.key) else { return }
        guard available, let saved = try? JSONDecoder().decode(Identity.self, from: data),
              saved.workspace == value else { reset(); return }
        if foreground { begin(saved) }
    }

    func consent(_ value: Bool) {
        if !value { reset(); return }
        guard foreground, workspace != nil, !enabled else { return }
        begin(nil)
    }

    private func reset() {
        enabled = false
        identity = nil
        defaults.removeObject(forKey: Self.key)
        transport?.stop()
    }

    func setForeground(_ value: Bool) {
        guard value != foreground else { return }
        foreground = value
        if value {
            if let workspace { validatedWorkspace(workspace) }
        } else {
            // Wait for the next session check before resuming a returning account.
            workspace = nil
            if enabled { transport?.flush() }
        }
    }

    func record(_ event: AnalyticsEvent) {
        guard enabled, foreground, workspace != nil else { return }
        touch()
        transport?.capture("wn_" + event.rawValue, active: event.isActive, operation: "", kind: "")
    }

    func failure(_ operation: AnalyticsOperation, kind: AnalyticsFailure) {
        guard enabled, foreground, workspace != nil else { return }
        touch()
        transport?.capture("wn_failure", active: false, operation: operation.rawValue, kind: kind.rawValue)
    }

    private func begin(_ saved: Identity?) {
        guard let workspace, foreground, let configuration, let transport else { return }
        let date = now()
        var current = saved ?? Identity(workspace: workspace, actor: UUID(), session: UUID(), lastSeen: date)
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
                     "wn_audience": "account"]) { _, new in new }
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
