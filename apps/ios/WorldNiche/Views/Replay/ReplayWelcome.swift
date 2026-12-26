import SwiftUI

/// The first thing a new person sees. Their trips come first, the account
/// second. Skipping is always one tap away, and nothing can be shared yet.
struct ReplayWelcome: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scene
    @Environment(\.openURL) private var openURL
    @State private var builder = ReplayBuilder()
    @State private var clock: ReplayClock?
    @State private var opened = Date.now
    @State private var editing = false
    @State private var anchor = UIView()
    @State private var managing = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var height

    var body: some View {
        ZStack {
            switch builder.stage {
            case .idle, .asking: invitation
            case .building: ReplayBuildingView(builder: builder)
            case .playing:
                if let painter = builder.painter, let clock {
                    ReplayPlayer(painter: painter, clock: clock) { signIn }
                } else { Color(cgColor: ReplayPainter.dark).ignoresSafeArea() }
            case .denied, .restricted, .empty, .failed: recovery
            }
        }
        .overlay(alignment: .top) {
            if builder.stage == .playing || builder.stage == .building { controls }
        }
        .statusBarHidden(builder.stage == .playing || builder.stage == .building)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: builder.stage == .building)
        .task {
            await builder.loadWorld()
            Telemetry.shared.record(.onboardingStarted)
        }
        .onChange(of: builder.stage) { _, stage in
            guard stage == .playing, let story = builder.painter?.story, let show = builder.show else { return }
            clock = ReplayClock(story, still: reduceMotion || voiceOver)
            if social.firstReplay.trips != show.trips { social.firstReplay.keep(show.trips) }
        }
        .onChange(of: scene) { _, phase in
            if phase == .background, builder.stage == .building { builder.cancel() }
            if phase == .active, builder.stage == .denied, PhotoCountryLibrary.access != .denied { search() }
        }
        .sheet(isPresented: $editing) {
            ReplayTripEditor(found: builder.found, chosen: Set(builder.show?.trips.map(\.id) ?? [])) { trips in
                editing = false
                clock = nil
                // Leaving while it rebuilds must not bring back what was removed.
                social.firstReplay.keep(trips)
                builder.change(to: ReplayTrips.settled(trips))
            }
        }
        .onDisappear { builder.cancel() }
    }

    private func longitude(_ date: Date) -> Double { 18 - (reduceMotion ? 0 : 9 * date.timeIntervalSince(opened)) }
    private func search() {
        social.firstReplay.expire()
        builder.searchPhotos(from: longitude(.now), keeping: social.firstReplay.trips)
    }
    private func leave() {
        Telemetry.shared.record(.onboardingSkipped)
        builder.cancel()
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { social.firstReplay.close() }
    }

    @ViewBuilder private var controls: some View {
        HStack {
            if builder.stage == .playing { ReplaySoundButton() }
            Spacer()
            if builder.stage == .playing {
                if clock?.ended != true {
                    Button.haptic("Skip") { if let clock { clock.seek(clock.story.finale) } }
                        .accessibilityIdentifier("replaySkipAhead")
                        .buttonStyle(ReplayPill(dark: true))
                } else {
                    ReplayIcon("Close replay", symbol: "xmark", action: leave).accessibilityIdentifier("replayClose")
                }
            } else {
                Button.haptic("Skip", action: leave)
                    .accessibilityIdentifier("replaySkip")
                    .buttonStyle(ReplayPill(dark: builder.stage == .building))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    // MARK: Before

    private var invitation: some View {
        VStack(spacing: 0) {
            controls
            GeometryReader { geometry in
                let size = geometry.size
                let wide = size.width >= 560 && size.width > size.height
                HStack(spacing: 0) {
                    if wide { globe.frame(width: size.width * 0.46).padding(.leading, 16) }
                    ScrollView {
                        VStack(spacing: 14) {
                            Text("Every trip you’ve\never taken.")
                                .scaledFont(size: 39, design: .serif).tracking(-1.2)
                                .accessibilityAddTraits(.isHeader)
                                .accessibilityIdentifier("replayTitle")
                            Text("It’s already in your photos.").font(.body).foregroundStyle(Palette.muted)
                            if !wide {
                                Spacer(minLength: 0)
                                globe.frame(height: min(350, size.height * (typeSize.isAccessibilitySize ? 0.28 : 0.43)))
                                Spacer(minLength: 0)
                            }
                            Button.haptic(action: search) {
                                Text("Show me my world").font(.headline)
                                    .padding(.horizontal, 16).padding(.vertical, 10)
                                    .frame(maxWidth: .infinity, minHeight: 56)
                                    .foregroundStyle(.white).background(Palette.forest, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(builder.stage == .asking)
                            .accessibilityIdentifier("replayStart")
                            Text("Photos are read on this iPhone and never uploaded.")
                                .font(.footnote).foregroundStyle(Palette.muted)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, wide ? 18 : 28)
                        .padding(.top, 8).padding(.bottom, 20)
                        .frame(maxWidth: 460, minHeight: size.height)
                        .frame(maxWidth: .infinity)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
                .multilineTextAlignment(.center)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .foregroundStyle(Palette.pine)
        .background(Palette.paper.ignoresSafeArea())
    }

    private var globe: some View {
        TimelineView(.animation(paused: reduceMotion || scene != .active)) { timeline in
            Canvas { graphics, size in
                guard let world = builder.world else { return }
                graphics.withCGContext {
                    ReplayPainter.welcome(longitude(timeline.date), world: world, dark: scheme == .dark, in: $0, size: size)
                }
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: After

    private var signIn: some View {
        let short = height == .compact
        return VStack(spacing: short ? 2 : 6) {
            AppleAccountButton(dark: true)
                .frame(height: short ? 44 : 50)
                .clipShape(Capsule())
                .accessibilityIdentifier("replayApple")
            if !social.isAppleSignInAvailable {
                Text(SocialError.notConfigured.localizedDescription).font(.footnote)
                    .accessibilityIdentifier("appleSignInNotConfigured")
            } else if social.isBusy {
                HStack(spacing: 8) {
                    ProgressView().tint(.white)
                    Text("Signing in…").font(.footnote)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("replaySigningIn")
            } else if let message = social.errorMessage {
                Text(message).font(.footnote).accessibilityIdentifier("accountError")
            } else {
                Text(journalMessage)
                    .font(.footnote).foregroundStyle(.white.opacity(0.75))
                    .accessibilityIdentifier("replayKeep")
            }
            HStack(spacing: 0) {
                Button.haptic("Edit trips") { editing = true }.accessibilityIdentifier("replayEdit")
                Button.haptic("Watch again") { clock?.seek(0) }.accessibilityIdentifier("replayAgain")
                if let privacy = social.privacyPolicyURL { Link("Privacy", destination: privacy) }
            }
            .buttonStyle(ReplayLink())
            .disabled(social.isBusy)
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(.white)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private var journalMessage: String {
        guard social.firstReplay.keepsTrips else { return "Nothing from this replay will be added to your Journal." }
        let tripCount = builder.show?.trips.count { !$0.isHome } ?? 0
        if tripCount == 0 { return "Your home stamp goes into your private Journal." }
        return tripCount == 1 ? "Your trip goes straight into your private Journal."
            : "All \(tripCount) trips go straight into your private Journal."
    }

    private var recovery: some View {
        let words: (String, String, String) = switch builder.stage {
        case .denied: ("photo.on.rectangle.angled", "Photos are off", "Allow access in Settings to see your replay. You can also add trips by hand later.")
        case .restricted: ("lock", "Photos aren’t available", "This device doesn’t allow it. You can add trips by hand instead.")
        case .empty where builder.limited: ("photo.badge.plus", "Your first stamp is waiting", "We didn’t find trips in the photos you selected. Choose more photos or add trips by hand later.")
        case .empty: ("airplane.departure", "Your first stamp is waiting", "We didn’t find trips in these photos. Start with the next one, or add past trips by hand.")
        default: ("arrow.clockwise", "That didn’t work", "Something interrupted the search. Your photos are unchanged.")
        }
        return GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 16) {
                    Spacer(minLength: 0)
                    Image(systemName: words.0).font(.system(size: 44, weight: .light)).foregroundStyle(Palette.clay).accessibilityHidden(true)
                    Text(words.1).scaledFont(size: 33, design: .serif).tracking(-0.8).accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("replayMessage")
                    Text(words.2).font(.callout).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 12)
                    Button.haptic(action: leave) {
                        Text("Continue").font(.headline).padding(.vertical, 10).frame(maxWidth: .infinity, minHeight: 56)
                            .foregroundStyle(.white).background(Palette.forest, in: Capsule())
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("replayContinue")
                    if builder.stage == .denied {
                        Button.haptic("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }.frame(minHeight: 44)
                    } else if builder.stage == .failed {
                        Button.haptic("Try again", action: search).frame(minHeight: 44)
                    }
                    if builder.limited && (builder.stage == .empty || builder.stage == .failed) {
                        Button.haptic("Choose more photos", action: managePhotos)
                            .font(.subheadline.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minHeight: 44).accessibilityIdentifier("replayChoosePhotos")
                            .background(PickerHost(anchor: anchor).frame(width: 1, height: 1).allowsHitTesting(false))
                    }
                }
                .disabled(managing)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28).padding(.vertical, 20)
                .frame(maxWidth: 460, minHeight: geometry.size.height)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .foregroundStyle(Palette.pine)
        .background(Palette.paper.ignoresSafeArea())
    }

    private func managePhotos() {
        guard !managing, var presenter = anchor.window?.rootViewController else { return }
        while let presented = presenter.presentedViewController { presenter = presented }
        managing = true
        Task {
            await builder.chooseMore(from: presenter)
            managing = false
            guard social.firstReplay.isOpen else { return }
            search()
        }
    }

}

struct ReplayPill: ButtonStyle {
    let dark: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(.medium))
            .foregroundStyle(dark ? .white : Palette.pine)
            .padding(.horizontal, 16).frame(minHeight: 44)
            .background(dark ? .black.opacity(0.22) : Palette.pine.opacity(0.07), in: Capsule())
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// Plain words that are as easy to hit as a button.
struct ReplayLink: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(.medium))
            .padding(.horizontal, 11).frame(minHeight: 44)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : enabled ? 1 : 0.5)
    }
}

/// Choose what counts before anything is saved.
struct ReplayTripEditor: View {
    let found: ReplayTrips
    var title = "Your trips"
    var action = "Update replay"
    var note: String?
    let done: ([ReplayTrip]) -> Void
    @State private var chosen: Set<UUID>
    @Environment(\.dismiss) private var dismiss

    init(found: ReplayTrips, chosen: Set<UUID>, title: String = "Your trips", action: String = "Update replay",
         note: String? = nil, done: @escaping ([ReplayTrip]) -> Void) {
        self.found = found
        self.title = title
        self.action = action
        self.note = note
        self.done = done
        _chosen = State(initialValue: chosen)
    }

    private var everything: [ReplayTrip] { [found.home].compactMap { $0 } + found.trips + found.stopovers }

    var body: some View {
        NavigationStack {
            List {
                Section { ForEach(found.trips.reversed()) { row($0) } } footer: { if let note { Text(note) } }
                if !found.stopovers.isEmpty {
                    Section("Maybe just passing through") { ForEach(found.stopovers.reversed()) { row($0) } }
                }
                if let home = found.home {
                    Section { row(home) } header: { Text("Where you live") } footer: { Text("Adds a stamp for it, without a date.") }
                }
            }
            .paperList()
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action) { done(everything.filter { chosen.contains($0.id) }) }
                        .disabled(!everything.contains { chosen.contains($0.id) })
                        .accessibilityIdentifier("replayEditDone")
                }
            }
        }
    }

    private func row(_ trip: ReplayTrip) -> some View {
        let country = CountryRepository.country(id: trip.country), on = chosen.contains(trip.id)
        return Button.haptic {
            if on { chosen.remove(trip.id) } else { chosen.insert(trip.id) }
        } label: {
            HStack(spacing: 14) {
                Text(country?.flag ?? "").font(.title2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(country?.name ?? trip.country).font(.body.weight(.medium))
                    Text(trip.dateLabel).font(.subheadline).foregroundStyle(Palette.muted)
                }
                Spacer()
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3)
                    .foregroundStyle(on ? Palette.clay : Palette.muted.opacity(0.5))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(Palette.pine)
        .paperRows()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("replayTrip_\(trip.country)")
    }
}

/// For an account that already has a Journal. Nothing is added without a tap.
struct ReplayOfferView: View {
    let trips: [ReplayTrip]
    /// Connected friends see the countries in this Journal.
    var seen = false
    let added: () -> Void
    @Environment(SocialStore.self) private var social
    @State private var failed = false

    var body: some View {
        ReplayTripEditor(found: ReplayTrips(trips: trips), chosen: Set(trips.map(\.id)),
                         title: trips.count == 1 ? "1 trip isn’t in your Journal" : "\(trips.count) trips aren’t in your Journal", action: "Add",
                         note: seen ? "Connected friends see the countries you add." : nil) { chosen in
            if social.firstReplay.accept(chosen, in: social.travel) { added() } else { failed = true }
        }
        .alert("Couldn’t add these trips", isPresented: $failed) { Button("OK", role: .cancel) {} } message: {
            Text(social.travel.errorMessage ?? "Your Journal changed. Try again.")
        }
    }
}
