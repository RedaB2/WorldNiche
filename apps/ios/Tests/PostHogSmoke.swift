import Foundation
import SwiftUI

/// Disposable simulator target. Never compiled into the WorldNiche app.
@main struct Probe: App {
    var body: some Scene {
        WindowGroup {
            Text("Synthetic PostHog smoke").task {
                do {
                    try await Self.run()
                    exit(0)
                } catch {
                    exit(1)
                }
            }
        }
    }

    @inline(never)
    static func syntheticTrap() {
        fatalError("synthetic-private-error")
    }

    @MainActor static func run() async throws {
        let mode = CommandLine.arguments[1]
        let port = Int(CommandLine.arguments[2])!
        let receipt = URL.temporaryDirectory.appending(path: mode).path
        let transport = PostHogTransport()
        var context = [
            "wn_version": "1.2", "wn_build": "42", "wn_device": "phone", "wn_os": "27.0",
            "wn_actor": UUID().uuidString, "wn_session": UUID().uuidString, "wn_audience": "guest",
            "wn_schema": "1", "wn_environment": "production", "unexpected": "synthetic-private-input"
        ]
        transport.start(projectToken: "worldnicheSynthetic", host: "http://127.0.0.1:\(port)", context: context)
        if mode != "recover" {
            transport.capture("wn_session_started", active: false)
            transport.capture("wn_journal_opened", active: true)
            transport.capture("wn_failure", active: false, operation: "journal_sync", kind: "network")
            transport.capture("wn_failure", active: false, operation: "synthetic-private-input", kind: "network")
            transport.capture("wn_synthetic-private-input", active: true)
            context["wn_actor"] = UUID().uuidString
            context["wn_session"] = UUID().uuidString
            context["wn_audience"] = "account"
            context["wn_build"] = "43"
            transport.update(context: context)
            transport.capture("wn_quiz_requested", active: true)
        }
        if mode == "revoke" {
            let sdk = URL.applicationSupportDirectory.appending(path: Bundle.main.bundleIdentifier!)
                .appending(path: "worldnicheSynthetic/posthog.queueFolder.uuid")
            while (try? FileManager.default.contentsOfDirectory(atPath: sdk.path).count) != 4 {
                try await Task.sleep(for: .milliseconds(25))
            }
            transport.stop()
            transport.capture("wn_country_opened", active: true)
            while FileManager.default.fileExists(atPath: sdk.path) {
                try await Task.sleep(for: .milliseconds(25))
            }
        } else {
            while !FileManager.default.fileExists(atPath: receipt) {
                transport.flush()
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        try await Task.sleep(for: .milliseconds(350))
        if mode == "crash" { syntheticTrap() }
    }
}
