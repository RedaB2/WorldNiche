import SwiftUI

struct AnalyticsPreferences: View {
    var onboarding = false
    private let telemetry = Telemetry.shared

    var body: some View {
        List {
            Section {
                Toggle("Share usage and crashes", isOn: Binding(
                    get: { telemetry.enabled },
                    set: { value in
                        telemetry.consent(value)
                        if value && onboarding { telemetry.record(.onboardingStarted) }
                    }
                ))
                .accessibilityIdentifier("analyticsConsent")
            } footer: {
                Text("Optional. Help us find where people get stuck and fix crashes. Your choice is separate from sharing with friends and profile checks.")
            }.paperRows()
            Section {
                Label("Selected screens and actions, such as opening the country library or saving a note.", systemImage: "hand.tap")
                Label("Error categories, crash stack addresses, app build, iOS version, device class and time.", systemImage: "stethoscope")
                Label("Random IDs for measuring app sessions and returns, and your signed-in status.", systemImage: "person.crop.circle")
            } header: { PaperSectionTitle("What PostHog receives") }
            .paperRows()
            Section {
                Text("No notes, names, searches, photos, countries, location or conversation text. No screen recordings or ad tracking.")
            } header: { PaperSectionTitle("What stays out") }
            .paperRows()
            Section {
                Text("Turning this off stops new reports and clears pending reports and random IDs here. It can’t recall reports already sent. Signing out or switching accounts turns sharing off.")
                Link("Privacy policy", destination: URL(string: "https://worldniche.app/privacy")!)
            } header: { PaperSectionTitle("Your choice") }
            .paperRows()
        }
        .listRowSpacing(4)
        .paperList()
        .navigationTitle("Usage & diagnostics")
    }
}
