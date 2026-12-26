import SwiftUI

/// Right after a first sign-in. The Journal fills with the trips from the
/// replay, then a profile comes together on one card. Every step can wait.
struct FirstProfile: View {
    let explore: () -> Void
    let guide: () -> Void
    let openJournal: () -> Void
    @Environment(SocialStore.self) private var social
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var heightClass

    private enum Step: Int { case packing, card, favorites, checks, done }
    @State private var step = Step.packing
    @State private var landed = 0
    @State private var waited = false
    @State private var name = ""
    @State private var photo = ProfilePhotoDraft()
    @State private var favorites: [Country] = []
    @State private var saving = false
    @State private var saveError: String?
    @State private var stampsPending = false
    @State private var slam = 0
    @State private var showAnalytics = false
    @State private var replay = false
    @FocusState private var nameFocused: Bool

    private var owner: UUID? { social.activeOwner }
    private var packed: Int { owner.flatMap(social.firstReplay.packed) ?? 0 }
    private var countries: [Country] { PassportSummary(social.travel.visits).stamps.map(\.country) }
    private var positions: [String: Int] {
        let codes = countries.map(\.id).sorted()
        return Dictionary(uniqueKeysWithValues: zip(codes, codes.indices))
    }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var validName: Bool { ProfileIdentity.validationMessage(for: name) == nil }
    private var scrollActions: Bool {
        (step == .checks || step == .done) && (typeSize.isAccessibilitySize || heightClass == .compact)
    }
    private var needsConsent: Bool { social.profile?.profileCheckConsentRecorded != true }

    var body: some View {
        VStack(spacing: 0) {
            top
            GeometryReader { geometry in
                ScrollView {
                    Group {
                        if social.hasLoadedProfile {
                            switch step {
                            case .packing: packing
                            case .card:
                                ProfileSetupCard(name: $name, focused: $nameFocused, countries: countries, stamps: [], photo: photo)
                            case .favorites: choosing
                            case .checks: checks
                            case .done: done
                            }
                        } else {
                            ProfileLoadStatus()
                        }
                    }
                    .padding(.horizontal, 26).padding(.vertical, 12)
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity, minHeight: scrollActions ? 0 : geometry.size.height)
                    if scrollActions { controls }
                }
                .id(step)
                .transition(reduceMotion ? .opacity : .asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                                                  removal: .move(edge: .leading).combined(with: .opacity)))
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
            }
            // Keep the stamp grid's hit area out from under the fixed buttons.
            if social.hasLoadedProfile && !scrollActions { controls }
        }
        .foregroundStyle(Palette.pine)
        .background(Palette.paper.ignoresSafeArea())
        .profileNameFeedback(name, focused: step == .card && nameFocused)
        .sensoryFeedback(.impact(weight: .medium), trigger: slam)
        .task(id: social.hasLoadedProfile) {
            // An interrupted first sign-in may resume before the profile request returns.
            if social.hasLoadedProfile { await unpack() }
        }
        .task(id: photo.selection) { await photo.load(in: social) }
        .fullScreenCover(isPresented: $replay) { TravelReplayView(finished: true) }
        .sheet(isPresented: $showAnalytics) {
            NavigationStack {
                AnalyticsPreferences(onboarding: true)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showAnalytics = false } } }
            }
        }
    }

    private var top: some View {
        HStack {
            if Telemetry.shared.available, step == .packing || step == .card {
                Button.haptic("Usage & diagnostics") { showAnalytics = true }
                    .font(.footnote).frame(minHeight: 44).accessibilityIdentifier("introAnalytics")
            }
            Spacer()
            if step != .done {
                Button.haptic("Later") {
                    Telemetry.shared.record(.onboardingSkipped)
                    explore()
                }
                .font(.subheadline.weight(.medium)).frame(minWidth: 44, minHeight: 44)
                .disabled(saving)
                .accessibilityIdentifier("introSkip")
            }
        }
        .padding(.horizontal, 24)
    }

    // MARK: Trips

    private var packing: some View {
        let shown = Array(countries.prefix(9)), missing = countries.count - shown.count
        return VStack(spacing: 24) {
            if countries.isEmpty {
                ProgressView().controlSize(.large).accessibilityLabel("Opening your Journal")
                heading("Opening your Journal", nil)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 12) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, country in
                        StampBookArtwork(country: country, index: positions[country.id] ?? 0)
                            .scaleEffect(index < landed ? 1 : 2.2)
                            .opacity(index < landed ? 1 : 0)
                    }
                }
                .frame(maxWidth: 330)
                heading(packed == 1 ? "1 trip, packed." : "\(max(packed, social.travel.visits.count)) trips, packed.",
                        missing > 0 ? "Your Journal is ready, with \(missing) more \(missing == 1 ? "country" : "countries") inside." : "Your Journal is ready. Only you can see it.")
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("journalPacked")
            }
        }
    }

    /// Wait for the first sync, then let the stamps land one by one.
    private func unpack() async {
        guard step == .packing else { return }
        name = social.suggestedProfileName
        let expects = owner.map(social.firstReplay.isWaiting) ?? false
        if expects || packed > 0 {
            for _ in 0..<100 where countries.isEmpty && owner.map({ social.firstReplay.offer(for: $0).isEmpty }) == true {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
        }
        guard !countries.isEmpty else { move(to: .card); return }
        for index in 0..<min(9, countries.count) {
            do { try await Task.sleep(for: .milliseconds(reduceMotion ? 0 : index == 0 ? 350 : 130)) } catch { return }
            withAnimation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0.35)) { landed = index + 1 }
            if !reduceMotion { slam += 1 }
        }
        waited = true
    }

    // MARK: Profile

    private func preview(_ stamps: [Country]) -> some View {
        ProfilePreview(name: trimmedName, countries: countries, stamps: stamps, photo: photo)
    }

    private var choosing: some View {
        VStack(spacing: 18) {
            heading("Pick your two favorites", "They hang on your profile. Change them anytime.")
            preview(favorites)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 120 : 76), spacing: 10)], spacing: 12) {
                ForEach(countries) { country in
                    let place = favorites.firstIndex(of: country)
                    Button {
                        toggle(country)
                    } label: {
                        StampBookArtwork(country: country, index: positions[country.id] ?? 0)
                            .opacity(place == nil && favorites.count == 2 ? 0.45 : 1)
                            .overlay(alignment: .topTrailing) {
                                if let place {
                                    Text("\(place + 1)").font(.caption.bold()).foregroundStyle(.white)
                                        .padding(5).frame(minWidth: 24, minHeight: 24)
                                        .background(Palette.clayFill, in: Circle()).accessibilityHidden(true)
                                        .transition(.scale.combined(with: .opacity))
                                }
                            }
                            .scaleEffect(place == nil ? 1 : 1.05)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(country.name)
                    .accessibilityAddTraits(place == nil ? [] : .isSelected)
                    .accessibilityIdentifier("favorite_\(country.id)")
                }
            }
        }
    }

    private func toggle(_ country: Country) {
        withAnimation(reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.4)) {
            if let index = favorites.firstIndex(of: country) { favorites.remove(at: index) }
            else {
                // A third choice takes the place of the second.
                if favorites.count == 2 { favorites.removeLast() }
                favorites.append(country)
            }
        }
        slam += 1
    }

    private var checks: some View {
        VStack(spacing: 22) {
            preview(favorites)
            heading("One last thing", nil)
            if needsConsent { ProfileCheckDisclosure() }
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 18))
            layout {
                Link("Community guidelines", destination: social.communityURL).frame(minHeight: 44)
                if let url = social.privacyPolicyURL { Link("Privacy", destination: url).frame(minHeight: 44) }
            }.font(.footnote.weight(.medium)).frame(minHeight: 44)
        }
    }

    private func save(checks: Bool) {
        guard !saving, validName, !photo.loading else { return }
        saving = true
        let workspace = social.travel.workspaceID
        Task {
            defer { saving = false }
            await social.completeProfileSetup(name: trimmedName, sharing: nil, photoData: photo.data,
                                              removePhoto: photo.removePhoto, automaticChecks: checks)
            guard workspace == social.travel.workspaceID else { return }
            guard social.hasLoadedProfile, !social.needsProfileSetup, social.errorMessage == nil else {
                saveError = social.errorMessage ?? "We couldn’t save your profile. Please try again."
                return
            }
            // Closing the app from here on doesn't start the setup over.
            if let owner { social.introProgress.complete(for: owner) }
            if favorites.count == 2 {
                stampsPending = await !social.saveProfileStamps(favorites.map(\.id))
                // Stamps can be chosen again in Profile. Don't hold up the rest.
                social.errorMessage = nil
            }
            guard workspace == social.travel.workspaceID else { return }
            Telemetry.shared.record(.onboardingCompleted)
            move(to: .done)
        }
    }

    private var done: some View {
        VStack(spacing: 22) {
            preview(favorites)
            heading("Welcome aboard, \(trimmedName).",
                    stampsPending ? "Your favorites didn’t save. Choose them again in Profile."
                        : countries.isEmpty ? "Log a trip to earn your first stamp." : "Your profile is ready, and your trips are in your Journal.")
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("profileReady")
        }
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: 8) {
            if let saveError, step == .checks { ProfileStatusMessage(message: saveError) }
            switch step {
            case .packing:
                primary("Make my profile", "introContinue", enabled: waited) { move(to: .card) }
            case .card:
                primary("Next", "introContinue", enabled: validName && !photo.loading) {
                    nameFocused = false
                    move(to: countries.count >= 2 ? .favorites : .checks)
                }
            case .favorites:
                primary(favorites.count == 2 ? "Looks good" : "Pick \(2 - favorites.count) more", "introContinue", enabled: favorites.count == 2) { move(to: .checks) }
                back(.card)
            case .checks:
                ProfileCheckActions(needsConsent: needsConsent, saving: saving, enabled: !social.isBusy) { allow in
                    save(checks: needsConsent ? allow : social.profile?.automaticProfileChecksEnabled == true)
                }
                if !saving { back(countries.count >= 2 ? .favorites : .card) }
            case .done:
                if countries.isEmpty { primary("Start exploring", "introExplore", enabled: true, action: explore) }
                else {
                    primary("Share my replay", "introShareReplay", enabled: true) { replay = true }
                    Button.haptic("Open my Journal", action: openJournal)
                        .font(.subheadline.weight(.semibold)).frame(minHeight: 44).accessibilityIdentifier("introJournal")
                }
                Button.haptic("Take the tour", action: guide)
                    .font(.subheadline.weight(.medium)).frame(minHeight: 44).accessibilityIdentifier("introContinueExploring")
            }
        }
        .frame(maxWidth: 430).frame(maxWidth: .infinity)
        .padding(.horizontal, 24).padding(.top, 12).padding(.bottom, 12)
        .background(Palette.paper)
    }

    private func primary(_ title: String, _ id: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button.haptic(action: action) { Text(title) }
            .buttonStyle(ProfilePrimaryButton()).disabled(!enabled).accessibilityIdentifier(id)
    }

    private func back(_ previous: Step) -> some View {
        Button.haptic("Back") { move(to: previous) }
            .font(.subheadline).foregroundStyle(Palette.muted).frame(minWidth: 88, minHeight: 44)
            .accessibilityIdentifier("introBack")
    }

    private func move(to next: Step) {
        saveError = nil
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.38)) { step = next }
    }

    private func heading(_ title: String, _ detail: String?) -> some View {
        VStack(spacing: 8) {
            Text(title).scaledFont(size: 33, design: .serif).tracking(-0.8).accessibilityAddTraits(.isHeader)
            if let detail { Text(detail).foregroundStyle(Palette.muted) }
        }
        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
    }
}
