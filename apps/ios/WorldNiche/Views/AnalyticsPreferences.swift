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
            }
            Section("What PostHog receives") {
                Label("Selected screens and actions, such as opening Atlas or saving a note.", systemImage: "hand.tap")
                Label("Error categories, crash stack addresses, app build, iOS version, device class and time.", systemImage: "stethoscope")
                Label("Random IDs for measuring visits and returns, and whether you’re signed in.", systemImage: "person.crop.circle")
            }
            Section("What stays out") {
                Text("No notes, names, searches, photos, countries, location or conversation text. No screen recordings or ad tracking.")
            }
            Section("Your choice") {
                Text("Turning this off stops new reports and clears pending reports and random IDs here. It can’t recall reports already sent. Signing in changes IDs. Signing out turns sharing off.")
                Link("Privacy policy", destination: URL(string: "https://worldniche.app/privacy")!)
            }
        }
        .listRowSpacing(4)
        .scrollContentBackground(.hidden)
        .background(Palette.paper)
        .navigationTitle("Usage & diagnostics")
        .navigationBarTitleDisplayMode(.inline)
    }
}
