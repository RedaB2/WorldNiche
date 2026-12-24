import PhotosUI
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

    private enum Step: Int { case packing, card, favorites, checks, done }
    @State private var step = Step.packing
    @State private var landed = 0
    @State private var waited = false
    @State private var name = ""
    @State private var portrait: ProfilePortrait?
    @State private var photoData: Data?
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var photoLoading = false
    @State private var photoFailed = false
    @State private var favorites: [Country] = []
    @State private var saving = false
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
    private var validName: Bool { !trimmedName.isEmpty && trimmedName.caseInsensitiveCompare("Explorer") != .orderedSame }
    private var needsConsent: Bool { social.profile?.profileCheckConsentRecorded != true }

    var body: some View {
        VStack(spacing: 0) {
            top
            GeometryReader { geometry in
                ScrollView {
                    Group {
                        switch step {
                        case .packing: packing
                        case .card: card
                        case .favorites: choosing
                        case .checks: checks
                        case .done: done
                        }
                    }
                    .padding(.horizontal, 26).padding(.vertical, 12)
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                    .id(step)
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                                                      removal: .move(edge: .leading).combined(with: .opacity)))
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { controls }
        .foregroundStyle(Palette.pine)
        .background(Palette.paper.ignoresSafeArea())
        .sensoryFeedback(.impact(weight: .medium), trigger: slam)
        .task { await unpack() }
        .task(id: selectedPhoto) { await loadPhoto() }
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
        VStack(spacing: 6) {
            ProfileStampShelf(countries: countries, stamps: stamps) { size in
                ProfilePhotoAvatar(symbol: social.profile?.avatar ?? "globe", displayName: trimmedName,
                                   path: photoData == nil ? social.profile?.editableAvatarPath : nil,
                                   localID: photoData == nil ? social.profile?.localAvatarID : nil,
                                   previewData: photoData, size: size)
            }
            Text(trimmedName.isEmpty ? "Your name" : trimmedName)
                .scaledFont(size: 27, design: .serif).lineLimit(1).minimumScaleFactor(0.5)
                .opacity(trimmedName.isEmpty ? 0.35 : 1)
        }
        .padding(18)
        .frame(maxWidth: 400)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 26))
        .overlay(RoundedRectangle(cornerRadius: 26).stroke(Palette.line, lineWidth: 0.7))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Profile preview. \(trimmedName). \(stamps.map(\.name).joined(separator: ", "))")
    }

    private var card: some View {
        VStack(spacing: 20) {
            heading("Who’s the traveler?", "A nickname is fine.")
            preview([])
            TextField("Your name", text: $name)
                .textContentType(.nickname).textInputAutocapitalization(.words).submitLabel(.done)
                .focused($nameFocused).onSubmit { nameFocused = false }
                .font(.title3).multilineTextAlignment(.center)
                .padding(.horizontal, 18).frame(minHeight: 54)
                .background(Palette.card, in: Capsule())
                .overlay(Capsule().stroke(nameFocused ? Palette.pine : Palette.line))
                .accessibilityIdentifier("profileNameField")
                .onChange(of: name) { _, value in if value.count > 32 { name = String(value.prefix(32)) } }
            ProfilePortraitPicker(name: trimmedName, selection: portrait, hasPhoto: photoData != nil) { choice in
                nameFocused = false
                selectedPhoto = nil
                portrait = choice
                photoData = choice?.jpeg()
                photoFailed = false
            }
            .disabled(photoLoading)
            let photoTitle = photoLoading ? "Preparing your photo…" : "Use my own photo"
            PhotosPicker(selection: $selectedPhoto, matching: .images, preferredItemEncoding: .current) {
                Label(photoTitle, systemImage: "photo")
                    .font(.subheadline.weight(.medium)).frame(minHeight: 44)
            }
            .disabled(photoLoading).accessibilityIdentifier("chooseProfilePhoto")
            if photoFailed { ProfileStatusMessage(message: "We couldn’t open that photo. Please choose another one.") }
        }
    }

    private func loadPhoto() async {
        guard let picked = selectedPhoto else { photoLoading = false; return }
        photoLoading = true
        photoFailed = false
        defer { if selectedPhoto == picked { photoLoading = false } }
        do {
            guard let photo = try await picked.loadTransferable(type: SelectedAvatarPhoto.self), !Task.isCancelled else { return }
            portrait = nil
            photoData = photo.data
        } catch { if !Task.isCancelled { photoFailed = true } }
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
                                        .frame(width: 24, height: 24).background(Palette.clay, in: Circle())
                                        .transition(.scale.combined(with: .opacity))
                                }
                            }
                            .scaleEffect(place == nil ? 1 : 1.05)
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
            if needsConsent {
                Text(profileCheckDisclosure).font(.callout).foregroundStyle(Palette.muted)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("signupProfileConsent")
                Text("Without automatic checks, our team reviews updates. This may take longer.")
                    .font(.footnote).foregroundStyle(Palette.muted).multilineTextAlignment(.center)
            }
            HStack(spacing: 18) {
                Link("Community guidelines", destination: social.communityURL)
                if let url = social.privacyPolicyURL { Link("Privacy", destination: url) }
            }.font(.footnote.weight(.medium)).frame(minHeight: 44)
        }
    }

    private func save(checks: Bool) {
        guard !saving, validName, !photoLoading else { return }
        saving = true
        let workspace = social.travel.workspaceID
        Task {
            defer { saving = false }
            await social.completeProfileSetup(name: trimmedName, sharing: nil, photoData: photoData, automaticChecks: checks)
            guard workspace == social.travel.workspaceID, social.hasLoadedProfile, !social.needsProfileSetup, social.errorMessage == nil else { return }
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
            if let message = social.errorMessage, step == .checks { ProfileStatusMessage(message: message) }
            switch step {
            case .packing:
                primary("Make my profile", "introContinue", enabled: waited) { move(to: .card) }
            case .card:
                primary("Next", "introContinue", enabled: validName && !photoLoading) {
                    nameFocused = false
                    move(to: countries.count >= 2 ? .favorites : .checks)
                }
            case .favorites:
                primary(favorites.count == 2 ? "Looks good" : "Pick \(2 - favorites.count) more", "introContinue", enabled: favorites.count == 2) { move(to: .checks) }
                back(.card)
            case .checks:
                primary(saving ? "Saving…" : needsConsent ? "Allow automatic checks" : "Finish", "completeProfileSetup", enabled: !saving && !social.isBusy) {
                    save(checks: needsConsent || social.profile?.automaticProfileChecksEnabled == true)
                }
                if needsConsent {
                    Button.haptic("Continue without automatic checks") { save(checks: false) }
                        .font(.subheadline.weight(.medium)).frame(minHeight: 44).disabled(saving || social.isBusy)
                        .accessibilityIdentifier("completeProfileWithoutChecks")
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
        Button.haptic(action: action) {
            Text(title).font(.headline).frame(maxWidth: .infinity, minHeight: 54)
                .foregroundStyle(.white).background(Palette.forest.opacity(enabled ? 1 : 0.4), in: Capsule())
        }
        .buttonStyle(.plain).disabled(!enabled).accessibilityIdentifier(id)
    }

    private func back(_ previous: Step) -> some View {
        Button.haptic("Back") { move(to: previous) }
            .font(.subheadline).foregroundStyle(Palette.muted).frame(minWidth: 88, minHeight: 44)
            .accessibilityIdentifier("introBack")
    }

    private func move(to next: Step) {
        social.errorMessage = nil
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
