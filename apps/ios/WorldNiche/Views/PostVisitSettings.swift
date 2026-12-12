import SwiftUI
import UIKit

struct PostVisitSettings: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.openURL) private var openURL
    @State private var setup = false
    @State private var confirmBackground = false
    private let reminders = PostVisitReminders.shared

    var body: some View {
        Section {
            Toggle("Post-visit reminders", isOn: Binding(
                get: { reminders.enabled },
                set: { value in
                    if value { setup = true }
                    else { reminders.turnOff() }
                }
            ))
            .accessibilityIdentifier("postVisitReminders")
            .disabled(!reminders.enabled && (!reminders.ready || reminders.busy || blocked))
            .sheet(isPresented: $setup) { PostVisitSetup() }

            if let code = reminders.home, let country = CountryRepository.country(id: code) {
                Button { setup = true } label: {
                    HStack {
                        Text("Home country")
                        Spacer()
                        Text("\(country.flag) \(country.name)").foregroundStyle(Palette.muted)
                        Image(systemName: "chevron.right").font(.caption)
                    }
                }.accessibilityIdentifier("changeHome")
            }

            if reminders.ready && !reminders.busy {
                if reminders.enabled && !blocked && reminders.supportsBackground {
                    backgroundToggle
                }
                if reminders.locationAccess == .denied || waitingForAlways {
                    Button.haptic("Open location settings", systemImage: "location") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .accessibilityIdentifier("postVisitLocationSettings")
                }
                if reminders.notificationsDenied && reminders.locationAccess != .restricted {
                    Button.haptic("Open notification settings", systemImage: "bell") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                    }
                    .accessibilityIdentifier("postVisitNotificationSettings")
                }
            }
        } header: {
            Text("Travel")
        } footer: {
            Text(status)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("postVisitStatus")
        }
        .onChange(of: social.travel.workspaceID) {
            setup = false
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
        .accessibilityIdentifier("postVisitBackground")
        .alert("Check in the background?", isPresented: $confirmBackground) {
            Button("Continue") { reminders.requestBackground() }
                .accessibilityIdentifier("postVisitEnableBackground")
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
        if reminders.notificationsDenied { return "Allow notifications in Settings to use post-visit reminders." }
        if waitingForAlways {
            return "Checks run only while WorldNiche is open. Choose Always in location settings for background checks."
        }
        if let message = reminders.errorMessage { return message }
        if !reminders.enabled {
            return "Get a private nudge after leaving a country. Choose your home country to leave it out."
        }
        let mode = reminders.backgroundEnabled
            ? "WorldNiche can also check for departures in the background."
            : "WorldNiche checks for departures only while open."
        let accuracy = reminders.reducedAccuracy ? " Approximate location may miss a border crossing." : ""
        return mode + " Reminders are for past stops, excluding home. The country can appear on your Lock Screen." + accuracy
    }
}

/// Home is always an explicit choice, including for someone starting abroad.
struct PostVisitSetup: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(SocialStore.self) private var social
    @State private var choice: String?
    @State private var choosing = false
    private let reminders = PostVisitReminders.shared
    private let didConfirm: () -> Void

    init(didConfirm: @escaping () -> Void = {}) {
        self.didConfirm = didConfirm
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Image(systemName: "suitcase.rolling.fill")
                        .font(.largeTitle).foregroundStyle(Palette.clay)
                        .accessibilityHidden(true)
                    Text("Remember the places you leave.")
                        .scaledFont(size: 32, design: .serif)
                    Text("After a longer stop abroad, get a reminder to save that visit once you’re in another country. You decide what goes in your journal.")
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Home country").font(.headline)
                        Text("We’ll skip home, even if you’re already traveling.").foregroundStyle(Palette.muted)
                            .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                        Button { choosing = true } label: {
                            HStack {
                                if let choice, let country = CountryRepository.country(id: choice) {
                                    Text(country.flag)
                                    Text(country.name)
                                } else {
                                    Text("Choose your home country")
                                }
                                Spacer()
                                Image(systemName: "chevron.down").font(.caption)
                            }
                            .frame(minHeight: 44)
                        }.accessibilityIdentifier("chooseHomeCountry")
                    }.editorialCard()
                    if reminders.enabled {
                        Text("Changing home clears recent suggestions and starts fresh.")
                    } else {
                        Label("While the app is open, approximate location is matched on your device. Coordinates aren’t saved. Background checks are a separate choice.", systemImage: "location")
                        Label("A notification may show the country on your Lock Screen.", systemImage: "bell")
                    }
                }
                .font(.subheadline).padding(24).frame(maxWidth: 530).frame(maxWidth: .infinity)
            }
            .background(Palette.paper).foregroundStyle(Palette.pine)
            .safeAreaInset(edge: .bottom) {
                Button {
                    guard let choice, phase == .active else { return }
                    didConfirm()
                    reminders.setHome(choice)
                    dismiss()
                } label: {
                    Text(reminders.enabled ? "Save home country" : "Turn on reminders")
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 35)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .tint(Palette.forest).foregroundStyle(.white)
                .disabled(choice == nil || choice == reminders.home || !reminders.ready || reminders.busy || phase != .active)
                .accessibilityIdentifier("postVisitEnable")
                .padding().frame(maxWidth: 520).background(Palette.paper)
            }
            .navigationTitle("Post-visit reminders").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.accessibilityIdentifier("postVisitCancel")
                }
            }
            .sheet(isPresented: $choosing) { HomePicker(choice: $choice) }
            .onAppear { if choice == nil { choice = reminders.home } }
            .onChange(of: social.travel.workspaceID) { dismiss() }
        }
    }
}

private struct HomePicker: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var choice: String?
    @State private var search = ""
    var body: some View {
        NavigationStack {
            List {
                ForEach(CountryRepository.countries.filter {
                    search.isEmpty || $0.name.localizedStandardContains(search) || $0.id == search.uppercased()
                }) { country in
                    Button {
                        choice = country.id
                        dismiss()
                    } label: {
                        HStack {
                            Text(country.flag).font(.title2)
                            Text(country.name)
                            Spacer()
                            if country.id == choice { Image(systemName: "checkmark") }
                        }.frame(minHeight: 36)
                    }.accessibilityIdentifier("home_\(country.id)")
                }
            }
            .scrollContentBackground(.hidden).background(Palette.paper)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Country")
            .navigationTitle("Home country").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

struct PostVisitOffer: View {
    @Environment(\.scenePhase) private var phase
    @State private var showing = false
    @State private var setup = false
    @State private var preferences = false
    @State private var showPreferences = false
    private let reminders = PostVisitReminders.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if reminders.enabled, !reminders.suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Label("Recent stops", systemImage: "suitcase").font(.headline)
                    Text("Did you visit?").font(.subheadline).foregroundStyle(Palette.muted)
                    ForEach(reminders.suggestions) { stop in
                        if let country = CountryRepository.country(id: stop.countryID) {
                            HStack {
                                Button {
                                    reminders.open(stop.notificationID)
                                } label: {
                                    HStack {
                                        Text(country.flag)
                                        Text(country.name).fontWeight(.medium)
                                        Spacer()
                                        Image(systemName: "plus.circle")
                                    }.frame(minHeight: 44)
                                }
                                .accessibilityLabel("Log visit to \(country.name)")
                                .accessibilityIdentifier("recentStop_\(country.id)")
                                Button { reminders.discard(stop) } label: {
                                    Image(systemName: "xmark").frame(width: 44, height: 44)
                                }
                                .accessibilityLabel("Dismiss \(country.name)")
                            }
                        }
                    }
                }.editorialCard()
            } else if showing && eligible {
                VStack(alignment: .leading, spacing: 10) {
                    Label("A nudge after your trip?", systemImage: "bell.badge").font(.headline)
                    Text("Get a reminder to add a stamp after you leave a country. Pick home to skip it.")
                        .font(.subheadline).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    Button("Set up post-visit reminders") {
                        showing = false
                        setup = true
                    }
                        .font(.subheadline.bold()).buttonStyle(.borderedProminent).tint(Palette.forest)
                        .foregroundStyle(.white).accessibilityIdentifier("postVisitOffer")
                    HStack {
                        Button("Not now") { showing = false }
                        Spacer()
                        Button("No thanks") { reminders.declineOffer(); showing = false }
                    }.frame(minHeight: 44).font(.subheadline)
                }.editorialCard()
            } else if preferences && reminders.ready {
                VStack(alignment: .leading, spacing: 10) {
                    if reminders.busy || phase != .active { ProgressView("Checking permissions…") }
                    else {
                        Text(reminders.enabled ? "Post-visit reminders are on" : "Finish setting up reminders")
                            .font(.headline)
                        if let guidance {
                            Text(guidance).font(.subheadline).foregroundStyle(Palette.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Button("Reminder settings") { showPreferences = true }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("postVisitOfferSettings")
                    }
                }.editorialCard()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: eligible) {
            guard eligible else { showing = false; return }
            guard !showing, await reminders.canOffer(), !Task.isCancelled else { return }
            showing = true
        }
        .onDisappear {
            // The tab can retain its state while another tab is selected.
            showing = false
            if !setup && !showPreferences && !reminders.busy { preferences = false }
        }
        .sheet(isPresented: $setup) {
            PostVisitSetup { preferences = true }
        }
        .sheet(isPresented: $showPreferences, onDismiss: { preferences = false }) {
            NavigationStack {
                Form { PostVisitSettings() }
                    .navigationTitle("Reminders")
                    .toolbar { ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showPreferences = false }
                    } }
            }
        }
    }

    private var eligible: Bool {
        phase == .active && reminders.ready && !reminders.enabled && !reminders.busy &&
            !reminders.notificationsDenied && reminders.locationAccess != .denied &&
            reminders.locationAccess != .restricted && !setup && !preferences && !showPreferences
    }

    private var guidance: String? {
        if reminders.notificationsDenied { return "Allow notifications in iOS Settings to receive reminders." }
        if reminders.locationAccess == .restricted { return "Location access is restricted on this device." }
        if reminders.locationAccess == .denied { return "Allow location access in iOS Settings to check for departures." }
        if reminders.enabled && reminders.supportsBackground && !reminders.backgroundEnabled {
            return "Checks run while WorldNiche is open. You can also turn on background checks in Reminder settings."
        }
        return reminders.errorMessage
    }
}
