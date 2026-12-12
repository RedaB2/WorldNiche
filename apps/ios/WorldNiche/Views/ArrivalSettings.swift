import SwiftUI
import UIKit

struct ArrivalSettings: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @State private var confirmArrival = false
    @State private var confirmBackground = false
    private let reminders = ArrivalReminders.shared

    var body: some View {
        Section {
            Toggle("Arrival reminders", isOn: Binding(
                get: { reminders.enabled },
                set: { value in
                    if value { confirmArrival = true }
                    else { reminders.disable() }
                }
            ))
            .accessibilityIdentifier("arrivalReminders")
            .disabled(!reminders.enabled && (!reminders.ready || reminders.busy || blocked))
            .alert("Turn on arrival reminders?", isPresented: $confirmArrival) {
                Button("Continue") { reminders.enable() }
                    .accessibilityIdentifier("arrivalEnable")
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("While open, WorldNiche uses your location to check your country on this device. About 20 minutes after a change, a reminder may show the country on your Lock Screen, even if you’ve closed the app. You decide whether to log a visit.")
            }

            if reminders.ready && !reminders.busy {
                if reminders.enabled && !blocked && reminders.supportsBackground {
                    backgroundToggle
                }
                if reminders.locationAccess == .denied || waitingForAlways {
                    Button.haptic("Open location settings", systemImage: "location") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .accessibilityIdentifier("arrivalLocationSettings")
                }
                if reminders.notificationsDenied && reminders.locationAccess != .restricted {
                    Button.haptic("Open notification settings", systemImage: "bell") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                    }
                    .accessibilityIdentifier("arrivalNotificationSettings")
                }
            }
        } header: {
            Text("Travel")
        } footer: {
            Text(status)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("arrivalStatus")
        }
        .onAppear { reminders.refresh() }
        .onChange(of: phase) {
            if phase == .active && !reminders.enabled && !reminders.busy { reminders.refresh() }
        }
        .onChange(of: social.travel.workspaceID) {
            confirmArrival = false
            confirmBackground = false
        }
    }

    private var backgroundToggle: some View {
        Toggle(waitingForAlways ? "Background requested" : "Check in background", isOn: Binding(
            get: { reminders.backgroundEnabled || waitingForAlways },
            set: { value in
                if value { confirmBackground = true }
                else { reminders.disableBackground() }
            }
        ))
        .accessibilityIdentifier("arrivalBackground")
        .alert("Check in the background?", isPresented: $confirmBackground) {
            Button("Continue") { reminders.requestBackground() }
                .accessibilityIdentifier("arrivalEnableBackground")
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("With Always location access, iOS can wake WorldNiche after a significant location change. Checks stay on this device. iOS may delay or miss a change.")
        }
    }

    private var blocked: Bool {
        reminders.locationAccess == .denied || reminders.locationAccess == .restricted || reminders.notificationsDenied
    }

    private var waitingForAlways: Bool {
        reminders.enabled && reminders.backgroundRequested && !reminders.backgroundEnabled
            && reminders.locationAccess == .whileUsing && reminders.supportsBackground
    }

    private var status: String {
        if !reminders.ready { return "Open your journal to finish setting up reminders." }
        if reminders.busy { return "Checking permissions…" }
        if reminders.locationAccess == .restricted { return "Location access is restricted on this device." }
        if reminders.locationAccess == .denied {
            return reminders.notificationsDenied
                ? "Allow location while using WorldNiche and turn on notifications in Settings."
                : "Choose While Using the App for WorldNiche in location settings."
        }
        if reminders.notificationsDenied { return "Allow notifications in Settings to use arrival reminders." }
        if waitingForAlways {
            return "Checks run only while WorldNiche is open. Choose Always in location settings for background checks."
        }
        if let message = reminders.errorMessage { return message }
        if !reminders.enabled {
            return "Visiting a country you haven’t logged? Get a reminder to add it to your journal."
        }
        let mode = reminders.backgroundEnabled
            ? "WorldNiche can also detect arrivals in the background."
            : "WorldNiche checks for arrivals only while open."
        let accuracy = reminders.reducedAccuracy ? " Approximate location may miss a border crossing." : ""
        return mode + " A reminder may arrive about 20 minutes later, even after you close the app." + accuracy
    }
}
