import SwiftUI
import UIKit

struct PostVisitSettings: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var type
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
                    let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading))
                                                         : AnyLayout(HStackLayout())
                    layout {
                        Text("Home country").frame(maxWidth: .infinity, alignment: .leading)
                        Text("\(country.flag) \(country.name)").foregroundStyle(Palette.muted)
                        if !type.isAccessibilitySize { Image(systemName: "chevron.right").font(.caption) }
                    }
                }.accessibilityIdentifier("changeHome")
            }

            if reminders.ready && !reminders.busy {
                if reminders.enabled && !blocked && reminders.supportsBackground {
                    backgroundToggle
                }
                if reminders.locationAccess == .denied || reminders.waitingForAlways {
                    LocationSettingsButton()
                }
                if reminders.notificationsDenied && reminders.locationAccess != .restricted {
                    Button.haptic("Open notification settings", systemImage: "bell") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                    }
                    .accessibilityIdentifier("postVisitNotificationSettings")
                }
            }
        } header: {
            PaperSectionTitle("Travel")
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
        Toggle(reminders.waitingForAlways ? "Background requested" : "Check in background", isOn: Binding(
            get: { reminders.backgroundEnabled || reminders.waitingForAlways },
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
        if reminders.waitingForAlways {
            return "Checks run only while WorldNiche is open. Choose Always in location settings for background checks."
        }
        if let message = reminders.errorMessage { return message }
        if !reminders.enabled {
            return "Get reminders after leaving a country. Home is excluded."
        }
        let mode = reminders.backgroundEnabled
            ? "WorldNiche can also check for departures in the background."
            : "WorldNiche checks for departures only while open."
        let accuracy = reminders.reducedAccuracy ? " Approximate location may miss a border crossing." : ""
        return mode + " Reminders are for past stops, excluding home. The country can appear on your Lock Screen." + accuracy
    }
}

private struct LocationSettingsButton: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button.haptic("Open location settings", systemImage: "location") {
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        }
        .accessibilityIdentifier("postVisitLocationSettings")
    }
}

/// Home is always an explicit choice, including for someone starting abroad.
struct PostVisitSetup: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var type
    @Environment(SocialStore.self) private var social
    @State private var choice: String?
    @State private var choosing = false
    @ScaledMetric(relativeTo: .subheadline) private var setupHeight: CGFloat = 580
    private let reminders = PostVisitReminders.shared
    private let didConfirm: () -> Void

    init(didConfirm: @escaping () -> Void = {}) {
        self.didConfirm = didConfirm
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !reminders.enabled {
                        Label {
                            Text("After a longer stay abroad, get a reminder when you leave the country. Only you can save a visit.")
                                .font(.body).fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "suitcase.rolling.fill").foregroundStyle(Palette.clay)
                        }
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        PaperSectionTitle("Home country")
                        Text("We skip home, even if you’re already abroad.").foregroundStyle(Palette.muted)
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
                        Label("While open, WorldNiche checks approximate location on this device. Coordinates aren’t saved. After setup, you can also turn on reminders while the app is closed.", systemImage: "location")
                        Label("A notification may show the country on your Lock Screen.", systemImage: "bell")
                    }
                    if type.isAccessibilitySize { confirmHome }
                }
                .font(.subheadline).padding(.horizontal, 24).padding(.vertical, 16)
                .frame(maxWidth: 530).frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(Palette.paper).foregroundStyle(Palette.pine)
            .safeAreaInset(edge: .bottom) {
                if !type.isAccessibilitySize {
                    confirmHome.padding(.horizontal, 24).padding(.vertical, 12).frame(maxWidth: 530).background(Palette.paper)
                }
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
        .presentationDetents(reminders.enabled ? [.medium, .large] : [.height(setupHeight), .large])
        .presentationDragIndicator(.visible)
    }

    private var confirmHome: some View {
        let canSave = choice != nil && choice != reminders.home && reminders.ready && !reminders.busy && phase == .active
        return Button {
            guard let choice, phase == .active else { return }
            didConfirm()
            reminders.setHome(choice)
            dismiss()
        } label: {
            Text(reminders.enabled ? "Save home country" : "Turn on reminders")
                .font(.headline).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent).controlSize(.large).buttonBorderShape(.capsule)
        .tint(Palette.forest).foregroundStyle(canSave ? .white : Palette.pine)
        .disabled(!canSave)
        .accessibilityIdentifier("postVisitEnable")
    }
}

private struct HomePicker: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var choice: String?
    @State private var search = ""

    private var matches: [Country] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return CountryRepository.countries.filter {
            term.isEmpty || $0.name.localizedStandardContains(term) || $0.id == term.uppercased()
        }
    }

    var body: some View {
        NavigationStack {
            List {
                let countries = matches
                if countries.isEmpty {
                    Section {
                        PaperNotice(symbol: "magnifyingglass", title: "No countries found",
                                    detail: "Try another spelling or a two-letter country code.")
                        Button("Clear search") { search = "" }
                            .accessibilityIdentifier("clearHomeSearch")
                    }.paperRows()
                }
                ForEach(countries) { country in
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
                }.paperRows()
            }
            .paperList()
            .scrollDismissesKeyboard(.interactively)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Country")
            .navigationTitle("Home country")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

struct ReminderPreferences: View {
    @Environment(\.dismiss) private var dismiss
    var includeQuiz = false

    var body: some View {
        NavigationStack {
            Form {
                PostVisitSettings().paperRows()
                if includeQuiz { QuizReminderSettings().paperRows() }
            }
            .paperList()
            .navigationTitle("Reminders")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier(includeQuiz ? "upgradeRemindersDone" : "postVisitPreferencesDone")
                }
            }
        }
    }
}

struct PostVisitOffer: View {
    private typealias Offer = PostVisitReminders.Offer
    var inExplore = false
    @Environment(\.isEnabled) private var canPresent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(WelcomeTour.self) private var tour: WelcomeTour?
    @Environment(SocialStore.self) private var social
    @Environment(\.scenePhase) private var phase
    @State private var showing: Offer?
    @State private var setup = false
    @State private var preferences = false
    @State private var showPreferences = false
    private let reminders = PostVisitReminders.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !inExplore, reminders.enabled, !reminders.suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Label("Did you visit?", systemImage: "suitcase").font(.headline)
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
            } else if let showing, showing == eligible {
                offerCard(showing)
                    .transition(.opacity)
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
                        if reminders.waitingForAlways {
                            LocationSettingsButton().buttonStyle(.bordered)
                        } else {
                            Button("Reminder settings") { showPreferences = true }
                                .buttonStyle(.bordered)
                                .accessibilityIdentifier("postVisitOfferSettings")
                        }
                    }
                }.editorialCard()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
        .task(id: eligible) {
            // iOS can briefly deactivate the scene as permission alerts close.
            guard phase != .inactive else { return }
            guard let eligible else { showing = nil; return }
            guard showing != eligible else { return }
            let available = await reminders.canOffer(eligible)
            guard !Task.isCancelled else { return }
            showing = available ? eligible : nil
        }
        .onChange(of: phase) {
            if phase == .background { showing = nil }
        }
        .onDisappear {
            // The tab can retain its state while another tab is selected.
            showing = nil
            if !setup && !showPreferences && !reminders.busy { preferences = false }
        }
        .sheet(isPresented: $setup) {
            PostVisitSetup { preferences = true }
        }
        .sheet(isPresented: $showPreferences, onDismiss: { preferences = false }) {
            ReminderPreferences()
        }
    }

    private var eligible: Offer? {
        guard phase == .active, canPresent, tour?.stop == nil, !social.presentsInvitation,
              !setup, !showPreferences, let offer = reminders.eligibleOffer else { return nil }
        return preferences && offer == .setup ? nil : offer
    }

    private func offerCard(_ kind: Offer) -> some View {
        let background = kind == .background
        return VStack(alignment: .leading, spacing: 4) {
            Label {
                if background {
                    Text(preferences ? "Post-visit reminders are on" : "Get reminders while the app is closed")
                } else {
                    Text("Remember your next trip")
                }
            } icon: {
                Image(systemName: background ? "location.circle" : "bell.badge").foregroundStyle(Palette.clay)
            }
            .font(.subheadline.bold()).accessibilityAddTraits(.isHeader)
            .fixedSize(horizontal: false, vertical: true)
            .onScrollVisibilityChange(threshold: 0.5) { visible in
                if visible { kind.policy.snooze() }
            }
            Text(background
                 ? "With Always location access, this device can check for departures even when WorldNiche is closed."
                 : "Get a reminder to add a Passport stamp when you leave a country. We skip your home country.")
                .font(.footnote).foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { choices(kind) }
                    .fixedSize(horizontal: true, vertical: false)
                VStack(spacing: 8) { choices(kind) }
            }
            .font(.subheadline.weight(.semibold))
            .controlSize(.large)
            .buttonBorderShape(.capsule)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .foregroundStyle(Palette.pine)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Palette.line, lineWidth: 0.7))
        .padding(.vertical, 4)
    }

    @ViewBuilder private func choices(_ kind: Offer) -> some View {
        let background = kind == .background
        Button.haptic {
            kind.policy.snooze()
            if background {
                preferences = true
                reminders.requestBackground()
            } else {
                showing = nil
                setup = true
            }
        } label: {
            Text(background ? "Check in background" : "Set up reminders").frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent).tint(Palette.forest).foregroundStyle(.white)
        .accessibilityIdentifier(background ? "postVisitBackgroundOffer" : "postVisitOffer")
        Button.haptic {
            kind.policy.snooze()
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.28)) {
                preferences = false
                showing = nil
            }
        } label: {
            Text("Not now").frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered).tint(Palette.pine)
        .accessibilityHint("Wait two days before asking again.")
        .accessibilityIdentifier(background ? "postVisitBackgroundLater" : "postVisitLater")
    }

    private var guidance: String? {
        if reminders.notificationsDenied { return "Allow notifications in iOS Settings to receive reminders." }
        if reminders.locationAccess == .restricted { return "Location access is restricted on this device." }
        if reminders.locationAccess == .denied { return "Allow location access in iOS Settings to check for departures." }
        if reminders.waitingForAlways {
            return "Checks run only while WorldNiche is open. Choose Always in location settings for background checks."
        }
        if reminders.backgroundEnabled { return "Background checks are on." }
        return reminders.errorMessage
    }
}
