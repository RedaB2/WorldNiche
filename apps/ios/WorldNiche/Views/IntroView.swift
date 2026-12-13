import SwiftUI

struct IntroView: View {
    let explore: () -> Void
    let guide: () -> Void
    let viewPassport: () -> Void
    @Environment(SocialStore.self) private var social
    @State private var findingVisits = false
    let createProfile: () -> Void
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var page = 0
    @State private var showAnalytics = false
    @State private var hasAppeared = false
    @State private var previews = IntroPreviewStore()
    @Environment(DiscoveryJournal.self) private var journal
    @EnvironmentObject private var factCatalog: HistoricalFactCatalog

    private var reduceMotion: Bool {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-worldniche-intro-reduced-motion") { return true }
        #endif
        return systemReduceMotion
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if page > 0 {
                    Button.haptic("Back", systemImage: "chevron.left") { move(to: page - 1) }
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                        .accessibilityIdentifier("introBack")
                } else {
                    Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
                }
                if page == 0 && Telemetry.shared.available {
                    Button.haptic("Usage & diagnostics") { showAnalytics = true }
                        .font(.footnote)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("introAnalytics")
                }
                Spacer()
                Button.haptic("Skip") {
                    Telemetry.shared.record(.onboardingSkipped)
                    explore()
                }
                    .font(.subheadline.weight(.medium))
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityIdentifier("introSkip")
            }
            .padding(.horizontal, 24)

            GeometryReader { geometry in
                TabView(selection: $page) {
                    globePage(size: geometry.size)
                        .tag(0)
                        .accessibilityHidden(page != 0)
                    discoveriesPage(wide: usesWideLayout(geometry.size))
                        .tag(1)
                        .accessibilityHidden(page != 1)
                    friendsPage(size: geometry.size)
                        .tag(2)
                        .accessibilityHidden(page != 2)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
            }
        }
        .background(Palette.paper.ignoresSafeArea())
        .foregroundStyle(Palette.pine)
        .safeAreaInset(edge: .bottom, spacing: 0) { controls }
        .fullScreenCover(isPresented: $findingVisits) {
            PhotoCountryReview(completed: viewPassport)
        }
        .onAppear {
            guard !hasAppeared else { return }
            hasAppeared = true
            Telemetry.shared.record(.onboardingStarted)
        }
        .onChange(of: page) { _, index in
            if index == 1 { Telemetry.shared.record(.onboardingDiscoveries) }
            if index == 2 { Telemetry.shared.record(.onboardingFriends) }
        }
        .sheet(isPresented: $showAnalytics) {
            NavigationStack {
                AnalyticsPreferences(onboarding: true)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showAnalytics = false }
                        }
                    }
            }
        }
        .onDisappear { previews.cancelLoading() }
    }

    private var controls: some View {
        VStack(spacing: 8) {
            HStack(spacing: 7) {
                ForEach(0..<3) { index in
                    Capsule().fill(index == page ? Palette.pine : Palette.line)
                        .frame(width: index == page ? 20 : 6, height: 6)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Step \(page + 1) of 3")
            .accessibilityIdentifier("introProgress")

            if page == 2 {
                Button.haptic {
                    Telemetry.shared.record(.onboardingCompleted)
                    guide()
                } label: {
                    Text("Take the tour").frame(maxWidth: .infinity, minHeight: 30)
                }
                .buttonStyle(.glassProminent).tint(Palette.forest)
                .controlSize(.large)
                .accessibilityIdentifier("introContinueExploring")
                Button.haptic("Set up profile") {
                    Telemetry.shared.record(.onboardingCompleted)
                    createProfile()
                }
                .font(.subheadline.weight(.medium))
                .frame(minHeight: 44)
                .accessibilityIdentifier("introAccountEntry")
            } else if page == 0 && social.travel.visits.isEmpty {
                Button.haptic { findingVisits = true } label: {
                    Label("Find visits in Photos", systemImage: "photo.on.rectangle.angled")
                        .fontWeight(.semibold)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .foregroundStyle(.white)
                }
                .buttonStyle(.glassProminent).tint(Palette.forest)
                .controlSize(.large)
                .accessibilityIdentifier("introFindVisits")
                Button.haptic("Continue") { move(to: 1) }
                    .font(.subheadline.weight(.medium))
                    .frame(minWidth: 120, minHeight: 44)
                    .accessibilityIdentifier("introContinue")
            } else {
                Button.haptic { move(to: page + 1) } label: {
                    Text("Continue").frame(maxWidth: .infinity, minHeight: 30)
                }
                .buttonStyle(.glassProminent).tint(Palette.forest)
                .controlSize(.large)
                .accessibilityIdentifier("introContinue")
            }
        }
        .frame(maxWidth: 430)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.top, 16)
        .padding(.bottom, 12)
        .background(Palette.paper)
    }

    private func usesWideLayout(_ size: CGSize) -> Bool {
        size.width >= 720 && size.width > size.height * 1.3 && !dynamicTypeSize.isAccessibilitySize
    }

    private func globePage(size: CGSize) -> some View {
        let wide = usesWideLayout(size)
        return ScrollView {
            Group {
                if wide {
                    HStack(spacing: 36) {
                        globeIntroduction
                            .frame(maxWidth: 390)
                        demoGlobe(height: max(220, min(320, size.height - 72)))
                            .frame(maxWidth: 360)
                    }
                    .frame(minHeight: max(0, size.height - 32))
                } else {
                    VStack(spacing: 20) {
                        globeIntroduction
                        demoGlobe(height: max(180, min(320, size.height * 0.45)))
                    }
                }
            }
            .padding(.top, 12)
            .padding(.bottom, 20)
            .padding(.horizontal, 28)
            .frame(maxWidth: wide ? 900 : 560)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .accessibilityIdentifier("introScroll0")
    }

    private var globeIntroduction: some View {
        VStack(spacing: 12) {
            Label("PASSPORT", systemImage: "person.text.rectangle")
                .font(.caption.monospaced().weight(.semibold)).tracking(2).foregroundStyle(Palette.clay)
            introduction(title: "Where have you been?",
                         detail: "Turn past trips into Passport stamps. Choose the visits you want to keep, then rank your favorites.", index: 0)
        }
    }

    private func demoGlobe(height: CGFloat) -> some View {
        VStack(spacing: 20) {
            WorldGlobeView(countries: CountryRepository.countries, selectedCountry: nil, spinToken: 0,
                           allowsCountrySelection: false, onSelect: { _ in })
                .frame(height: height)
                .accessibilityIdentifier("introDemoGlobe")
        }
    }

    private func discoveriesPage(wide: Bool) -> some View {
        ScrollView {
            VStack(spacing: 28) {
                introduction(title: "Find your next trip.",
                             detail: "Spin Where next? for ideas shaped by your rankings. Tap a country to explore its stories and sounds.", index: 1)
                VStack(spacing: 12) {
                    discoverySection(.overview, title: "A country through time", symbol: "globe")
                    discoverySection(.history, title: "A detail from its past", symbol: "book.pages")
                    discoverySection(.music, title: "A song to bring home", symbol: "music.note")
                }
            }
            .padding(.top, 20)
            .padding(.horizontal, 28)
            .padding(.bottom, 20)
            .frame(maxWidth: wide ? 680 : 560)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .accessibilityIdentifier("introScroll1")
    }

    private func friendsPage(size: CGSize) -> some View {
        let wide = usesWideLayout(size)
        return ScrollView {
            Group {
                if wide {
                    HStack(spacing: 36) {
                        friendsIntroduction.frame(maxWidth: 370)
                        invitationPreview.frame(maxWidth: 430)
                    }
                    .frame(minHeight: max(0, size.height - 40))
                } else {
                    VStack(spacing: 28) {
                        friendsIntroduction
                        invitationPreview
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, wide ? 20 : 32)
            .padding(.bottom, 20)
            .frame(maxWidth: wide ? 900 : 560)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .accessibilityIdentifier("introScroll2")
    }

    private var friendsIntroduction: some View {
        introduction(title: "Where have your\nfriends been?",
                     detail: "Connect to compare Passports, swap postcards and see where your travels overlap.", index: 2)
    }

    private var invitationPreview: some View {
        VStack(spacing: 28) {
            IntroFriendConnection(isActive: page == 2, reduceMotion: reduceMotion)
                .frame(height: dynamicTypeSize.isAccessibilitySize ? 280 : 240)
        }
    }

    private func introduction(title: String, detail: String, index: Int) -> some View {
        VStack(spacing: 18) {
            Text(title)
                .scaledFont(size: 38, design: .serif)
                .tracking(-1)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("introTitle\(index)")
            Text(detail)
                .font(.body)
                .foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center)
    }

    private func discoverySection(_ category: IntroPreviewCategory, title: String, symbol: String) -> some View {
        let expanded = previews.expanded == category
        return VStack(spacing: 0) {
            Button.haptic {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                    previews.toggle(category)
                }
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: symbol).font(.title3).frame(width: 28)
                        .accessibilityHidden(true)
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: expanded ? "minus" : "plus")
                        .font(.caption.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .padding(16)
                .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .accessibilityHint(expanded ? "Hide this preview." : "Show a preview from the United States.")
            .accessibilityIdentifier(buttonID(category))
            if expanded {
                VStack(alignment: .leading, spacing: 14) {
                    Divider().overlay(Palette.line)
                    switch category {
                    case .music: musicPreview
                    case .overview: overviewPreview
                    case .history: historyPreview
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(contentID(category))
                .transition(.opacity)
            }
        }
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Palette.line, lineWidth: 0.7))
    }

    @ViewBuilder
    private var musicPreview: some View {
        let provider = previews.tracks.first?.provider
        previewHeading("On repeat in the United States", source: provider?.rawValue ?? "Music chart")
        if previews.musicLoading {
            ProgressView("Finding what’s playing…").font(.subheadline)
        } else if previews.musicUnavailable {
            previewRetry("The chart couldn’t load. Try again when you’re connected.", id: "introMusicRetry", action: previews.retryMusic)
        } else {
            ForEach(Array(previews.tracks.enumerated()), id: \.element.id) { index, track in
                HStack(alignment: .center, spacing: 10) {
                    Text("\(index + 1)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Palette.muted)
                        .frame(width: 16)
                    AsyncImage(url: track.artworkURL) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        RoundedRectangle(cornerRadius: 7).fill(Palette.line)
                            .overlay(Image(systemName: "music.note").foregroundStyle(Palette.pine))
                    }
                    .frame(width: 42, height: 42)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.title).font(.subheadline.weight(.medium))
                        Text(track.artist).font(.caption).foregroundStyle(Palette.muted)
                        if let sample = track.radioSample {
                            Text(sample).font(.caption2).foregroundStyle(Palette.muted)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("introTrack\(index)")
            }
            if provider == .tuneping {
                Text(MusicChartProvider.tuneping.chartDescription).font(.caption).foregroundStyle(Palette.muted)
                Link("Data by Tuneping", destination: URL(string: "https://tuneping.com")!)
                    .font(.caption.weight(.medium))
            }
            if let fetchedAt = previews.musicFetchedAt, !previews.tracks.isEmpty {
                Text("Checked \(fetchedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption2).foregroundStyle(Palette.muted)
            }
        }
    }

    @ViewBuilder
    private var overviewPreview: some View {
        if let country = CountryRepository.country(id: "US") {
            previewHeading(country.name, source: "At a glance")
            Text(country.overview).font(.subheadline)
                .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            if let label = country.populationCaption {
                Text(label)
                    .font(.subheadline.weight(.medium))
                    .accessibilityIdentifier("introCountryPopulation")
            }
        }
    }

    @ViewBuilder
    private var historyPreview: some View {
        if let country = CountryRepository.country(id: "US") {
            let facts = factCatalog[country.id]
            let workspace = social.travel.workspaceID
            Group {
                if let fact = journal.displayedFact(for: country, from: facts) {
                    previewHeading(fact.title, source: "United States")
                    Text(fact.body).font(.subheadline)
                        .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    if facts.count > 1 {
                        Button.haptic("Next fact", systemImage: "arrow.right") {
                            guard workspace == social.travel.workspaceID, social.activeOwner != nil else { return }
                            journal.selectFact(for: country, from: facts, advance: true)
                        }
                        .font(.subheadline.weight(.medium))
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("introNextHistoricalFact")
                    }
                } else {
                    Text("A historical fact is unavailable for this country.").font(.subheadline)
                }
            }
            .onChange(of: facts, initial: true) { _, updated in
                guard workspace == social.travel.workspaceID, social.activeOwner != nil else { return }
                journal.selectFact(for: country, from: updated)
            }
        }
    }

    private func previewHeading(_ title: String, source: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.semibold))
            Text(source).font(.caption).foregroundStyle(Palette.muted)
        }
    }

    private func previewRetry(_ message: String, id: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(message).font(.subheadline).foregroundStyle(Palette.muted)
            Button.haptic("Try again", action: action)
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
                .accessibilityIdentifier(id)
        }
    }

    private func buttonID(_ category: IntroPreviewCategory) -> String {
        switch category {
        case .music: "introMusicPreview"
        case .overview: "introOverviewPreview"
        case .history: "introHistoryPreview"
        }
    }

    private func contentID(_ category: IntroPreviewCategory) -> String {
        switch category {
        case .music: "introMusicContent"
        case .overview: "introOverviewContent"
        case .history: "introHistoryContent"
        }
    }

    private func move(to nextPage: Int) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { page = nextPage }
    }
}

private struct IntroFriendConnection: View {
    let isActive: Bool
    let reduceMotion: Bool
    @State private var beganAt = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || !isActive)) { context in
            let elapsed = max(0, context.date.timeIntervalSince(beganAt)).truncatingRemainder(dividingBy: 6)
            let travel = min(1, max(0, (elapsed - 0.7) / 2.4))
            let connected = reduceMotion || elapsed >= 3.1
            VStack(spacing: 26) {
                HStack(alignment: .center, spacing: 12) {
                    friend("Ari", image: "IntroAvatarA", connected: connected)
                    GeometryReader { geometry in
                        let distance = max(0, geometry.size.width - 30)
                        ZStack {
                            Capsule().fill(Palette.pine.opacity(connected ? 0.35 : 0.12))
                                .frame(height: 2)
                            Image(systemName: reduceMotion ? "link" : "envelope.fill")
                                .font(.system(size: 18, weight: .medium))
                                .foregroundStyle(Palette.pine)
                                .frame(width: 38, height: 38)
                                .background(Palette.card, in: Circle())
                                .overlay(Circle().stroke(Palette.line, lineWidth: 1))
                                .offset(x: reduceMotion ? 0 : (travel - 0.5) * distance)
                                .opacity(reduceMotion || elapsed < 3.1 ? 1 : 0)
                        }
                        .frame(width: geometry.size.width, height: geometry.size.height)
                    }
                    .frame(height: 90)
                    friend("Sam", image: "IntroAvatarB", connected: connected)
                }
                Text(connected ? "You’re connected" : "An invite is on its way")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Palette.muted)
                    .contentTransition(.opacity)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: 430, maxHeight: .infinity)
            .frame(maxWidth: .infinity)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("An invitation connects two friends")
        .accessibilityValue(reduceMotion ? "Connected" : "Invitation animation")
        .accessibilityIdentifier("introInviteAnimation")
        .onChange(of: isActive) { _, active in
            if active { beganAt = Date() }
        }
    }

    private func friend(_ name: String, image: String, connected: Bool) -> some View {
        VStack(spacing: 10) {
            Image(image)
                .resizable().scaledToFit()
                .frame(width: 100, height: 100)
                .offset(y: 12)
                .frame(width: 100, height: 100)
                .background(Palette.card, in: Circle())
                .clipShape(Circle())
                .overlay(Circle().stroke(Palette.pine.opacity(connected ? 0.35 : 0.12), lineWidth: 2))
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 25, height: 25)
                        .background(Palette.forest, in: Circle())
                        .opacity(connected ? 1 : 0)
                }
            Text(name).font(.subheadline.weight(.medium))
        }
        .frame(width: 100)
    }
}
