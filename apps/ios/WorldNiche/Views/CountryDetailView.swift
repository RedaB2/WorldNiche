import SwiftUI

extension View {
    /// Keep the native Link action and never inspect its destination.
    func recordLinkTap(_ event: AnalyticsEvent) -> some View {
        environment(\.openURL, OpenURLAction { _ in
            Telemetry.shared.record(event)
            return .systemAction
        })
    }
}

struct CountryDetailView: View {
    let country: Country
    @Environment(\.dismiss) private var dismiss
    @Environment(DiscoveryJournal.self) private var journal
    @Environment(SocialStore.self) private var social
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var factCatalog: HistoricalFactCatalog
    @State private var workspaceID: UUID?
    @State private var currentProgress = CountryReadingProgress()
    @State private var hasAppeared = false
    @State private var scrollPhase = ScrollPhase.idle
    @State private var bottomPull = false
    @State private var showsGlobe = true
    @State private var globeResetToken = 0
    @State private var music: FeedSnapshot<MusicTrack>?
    @State private var musicLoading = true
    @State private var musicRequestID = UUID()
    @State private var musicRefreshID = 0
    @State private var showCompanion = false
    @State private var showVisit = false
    @State private var noteDraft: JournalNoteDraft?
    @State private var share = false
    @State private var refreshID = 0
    private static let feedService = DiscoveryFeedService()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    countryHeader
                    historicalFactSection
                    musicSection
                    CountryFriendsView(country: country)
                    CountryExplorationFinish(country: country, ready: readingProgress.isReady,
                        explored: isExplored, pulling: bottomPull && scrollPhase == .interacting,
                        onComplete: {
                            guard ownsReading else { return }
                            saveReadingProgress()
                            if journal.completeExploration(country) {
                                Telemetry.shared.record(.explorationCompleted)
                            }
                        })
                }
                .padding(24)
                .padding(.bottom, 80)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("countryReadingScroll")
            .onScrollPhaseChange { _, phase in
                scrollPhase = phase
                if phase == .idle { saveReadingProgress() }
            }
            .onScrollGeometryChange(for: Double.self) { geometry in
                CountryReadingProgress.scrollFraction(offset: geometry.contentOffset.y,
                    contentHeight: geometry.contentSize.height, viewportHeight: geometry.containerSize.height,
                    topInset: geometry.contentInsets.top)
            } action: { _, fraction in
                guard scenePhase == .active, !showCompanion, !isExplored,
                      scrollPhase == .interacting || scrollPhase == .decelerating else { return }
                var progress = readingProgress
                progress.record(fraction)
                currentProgress = progress
                // Keep the bar continuous while coalescing persistent writes to whole percentages.
                if Int(progress.fraction * 100) > Int(journal.readingProgress(for: country.id).fraction * 100) {
                    saveReadingProgress()
                }
            }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                // SwiftUI's container size already excludes its content insets.
                let end = max(-geometry.contentInsets.top,
                    geometry.contentSize.height - geometry.containerSize.height - geometry.contentInsets.top)
                return geometry.contentOffset.y - end > 44
            } action: { _, pulling in bottomPull = pulling }
            .onDisappear { saveReadingProgress() }
            .onChange(of: scenePhase) { _, phase in if phase != .active { saveReadingProgress() } }
            .safeAreaInset(edge: .top, spacing: 0) {
                CountryReadingHeader(progress: readingProgress, explored: isExplored)
            }
            .background(Palette.paper)
            .navigationTitle("A little more local")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button.haptic("Close", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly)
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button.haptic(journal.savedIDs.contains(country.id) ? "Unsave country" : "Save country", systemImage: journal.savedIDs.contains(country.id) ? "bookmark.fill" : "bookmark") {
                        guard ownsReading else { return }
                        journal.toggleSaved(country)
                        Telemetry.shared.record(journal.savedIDs.contains(country.id) ? .bookmarkAdded : .bookmarkRemoved)
                    }.labelStyle(.iconOnly).accessibilityIdentifier("saveCountry")
                    Button.haptic("Share", systemImage: "square.and.arrow.up") { share = true }
                        .labelStyle(.iconOnly).accessibilityIdentifier("shareCountry")
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button.haptic {
                    Telemetry.shared.record(.companionOpened)
                    showCompanion = true
                } label: {
                    HStack {
                        Image(systemName: "sparkle")
                        Text("Ask Niche").fontWeight(.medium)
                        Spacer()
                    }
                    .scaledFont(size: 14)
                    .padding(.horizontal, 20).padding(.vertical, 18)
                    .foregroundStyle(Palette.pine)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
                .accessibilityIdentifier("askNiche")
                .padding(.horizontal, 24).padding(.bottom, 8)
            }
            .sheet(isPresented: $showVisit) { VisitEditor(country: country) }
            .sheet(item: $noteDraft) { JournalNoteView(note: $0) }
            .task { await social.refreshCountryRatings() }
            .fullScreenCover(isPresented: $share) {
                CountryShareStudio(country: country, fact: displayedFact)
            }
            .onChange(of: social.travel.workspaceID) {
                showVisit = false
                noteDraft = nil
                showCompanion = false
                dismiss()
            }
            .sheet(isPresented: $showCompanion) {
                CompanionView(country: country, fact: displayedFact, music: music)
                    .id(displayedFact)
            }
            .onAppear {
                if workspaceID == nil { workspaceID = social.travel.workspaceID }
                selectFact()
                guard ownsReading, !hasAppeared else { return }
                hasAppeared = true
                Telemetry.shared.record(.countryOpened)
            }
            .onChange(of: facts) { selectFact() }
            .onChange(of: showCompanion) { _, visible in
                if !visible { selectFact() }
            }
            .task(id: "\(country.id)-music-\(musicRefreshID)-\(refreshID)") {
                await loadMusic(forceRefresh: musicRefreshID > 0 || refreshID > 0)
            }
            .refreshLiveContent {
                if !showCompanion { selectFact() }
                refreshID += 1
            }
            .refreshSocialProfiles(enabled: social.isSignedIn)
            .refreshable {
                selectFact(advance: true)
                async let chart: Void = loadMusic(forceRefresh: true)
                await factCatalog.refresh(force: true)
                await chart
            }
        }
    }

    private var isExplored: Bool { journal.visitedIDs.contains(country.id) }
    private var facts: [HistoricalFact] { factCatalog[country.id] }
    private var displayedFact: HistoricalFact? { journal.displayedFact(for: country, from: facts) }

    private var readingProgress: CountryReadingProgress {
        var progress = currentProgress
        progress.record(journal.readingProgress(for: country.id).fraction)
        return progress
    }

    // A disappearing sheet can still receive scroll and catalog callbacks
    // after sign-out has replaced the account's journal.
    private var ownsReading: Bool {
        workspaceID == social.travel.workspaceID && social.activeOwner != nil && social.activeOwner == journal.owner
    }

    private func selectFact(advance: Bool = false) {
        guard ownsReading else { return }
        journal.selectFact(for: country, from: facts, advance: advance)
    }

    private func saveReadingProgress() {
        guard ownsReading else { return }
        journal.saveReadingProgress(readingProgress, for: country)
    }

    @ViewBuilder
    private var historicalFactSection: some View {
        if let fact = displayedFact {
            VStack(alignment: .leading, spacing: 12) {
                Eyebrow(text: "A little history")
                Text(fact.title)
                    .scaledFont(size: 26, design: .serif).foregroundStyle(Palette.pine)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("historicalFactTitle")
                Text(fact.body)
                    .scaledFont(size: 16).lineSpacing(5).foregroundStyle(Palette.pine)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("historicalFactBody")
                if facts.count > 1, let index = facts.firstIndex(of: fact) {
                    HStack {
                        Text("Fact \(index + 1) of \(facts.count)")
                            .scaledFont(size: 12).foregroundStyle(Palette.muted)
                            .accessibilityIdentifier("historicalFactPosition")
                        Spacer()
                        Button.haptic("Next fact", systemImage: "arrow.right") {
                            Telemetry.shared.record(.factAdvanced)
                            selectFact(advance: true)
                        }
                        .scaledFont(size: 13, weight: .medium)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("nextHistoricalFact")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .editorialCard()
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Eyebrow(text: "A little history")
                Text("There’s no reviewed fact for \(country.name) at the moment.")
                    .scaledFont(size: 15).foregroundStyle(Palette.muted)
                    .accessibilityIdentifier("historicalFactUnavailable")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .editorialCard()
        }
    }

    private func loadMusic(forceRefresh: Bool) async {
        #if DEBUG && targetEnvironment(simulator)
        if CountryReadingFixture.mode != nil {
            music = CountryReadingFixture.music()
            musicLoading = false
            return
        }
        #endif
        let requestID = UUID()
        musicRequestID = requestID
        musicLoading = true
        let result = await Self.feedService.fetchMusic(for: country, forceRefresh: forceRefresh)
        if !Task.isCancelled && musicRequestID == requestID {
            if result.failure != music?.failure {
                switch result.failure {
                case .unavailable: Telemetry.shared.failure(.musicLoad, kind: .unavailable)
                case .network: Telemetry.shared.failure(.musicLoad, kind: .network)
                case .invalidResponse: Telemetry.shared.failure(.musicLoad, kind: .invalidResponse)
                case .cancelled, nil: break
                }
            }
            music = result
            musicLoading = false
        }
    }

    private var countryHeader: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Eyebrow(text: "\(country.region) · \(country.id)")
                Spacer()
                Text(country.flag).scaledFont(size: 44)
            }
            Text(country.name)
                .scaledFont(size: 48, weight: .regular, design: .serif)
                .tracking(-2).foregroundStyle(Palette.pine)
                .accessibilityIdentifier("countryTitle")
            travelActions
            Text(country.overview)
                .scaledFont(size: 16).lineSpacing(5).foregroundStyle(Palette.pine)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityIdentifier("countryOverview")
            if let label = country.populationCaption {
                Label(label, systemImage: "person.2")
                    .scaledFont(size: 14, weight: .medium)
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("countryPopulation")
            }
            countryLocation
            Rectangle().fill(Palette.line).frame(height: 1).padding(.top, 8)
        }
    }

    private var travelActions: some View {
        let count = social.travel.visits.lazy.filter { $0.countryId == country.id }.count
        let note = journal.note(for: country.id)
        return VStack(alignment: .leading, spacing: 6) {
            if count > 0 {
                Label(count == 1 ? "1 visit" : "\(count) visits", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(Palette.clay).font(.footnote.weight(.semibold))
                    .accessibilityIdentifier("countryVisitCount")
            }
            travelerStars
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { actions(hasVisited: count > 0, hasNote: !note.isEmpty) }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 6) { actions(hasVisited: count > 0, hasNote: !note.isEmpty) }
            }
        }.font(.subheadline.weight(.medium))
    }

    /// What travelers think, and what you thought if you have been.
    @ViewBuilder private var travelerStars: some View {
        let average = social.countryRatings[country.id]
        let mine = social.travel.countries.first { $0.id == country.id }?.stars
        if average != nil || mine != nil {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { stars(average, mine) }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 4) { stars(average, mine) }
            }
            .font(.footnote).foregroundStyle(Palette.muted)
        }
    }

    @ViewBuilder private func stars(_ average: CountryRating?, _ mine: Int?) -> some View {
        if let average { CountryAverage(rating: average) }
        if let mine {
            HStack(spacing: 5) {
                Text("You").accessibilityHidden(true)
                StarLevel(stars: mine, size: 11.5)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("You gave it \(CountryStars.spoken(mine))")
            .accessibilityIdentifier("countryOwnStars")
        }
    }

    @ViewBuilder
    private func actions(hasVisited: Bool, hasNote: Bool) -> some View {
        Button.haptic(hasVisited ? "Log again" : "Log visit", systemImage: "plus") { showVisit = true }
            .buttonStyle(.borderedProminent).tint(Palette.forest).foregroundStyle(.white).buttonBorderShape(.capsule)
            .frame(minHeight: 44).accessibilityIdentifier("countryLogVisit")
        Button.haptic(hasNote ? "Edit note" : "Note", systemImage: "square.and.pencil") {
            noteDraft = JournalNoteDraft(country, journal: journal, social: social)
        }
            .frame(minHeight: 44).accessibilityIdentifier("countryNote")
    }

    private var countryLocation: some View {
        VStack(spacing: 0) {
            HStack {
                Button.haptic {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
                        showsGlobe.toggle()
                    }
                } label: {
                    Label(showsGlobe ? "Hide globe" : "Show on globe", systemImage: "globe.europe.africa")
                        .scaledFont(size: 13, weight: .medium)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("toggleCountryGlobe")
                .accessibilityValue(showsGlobe ? "Expanded" : "Collapsed")
                Spacer()
                if showsGlobe {
                    Button.haptic { globeResetToken += 1 } label: {
                        Image(systemName: "location")
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                        .accessibilityLabel("Recenter")
                        .accessibilityHint("Return to \(country.name)")
                        .accessibilityIdentifier("recenterCountryGlobe")
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.pine)

            if showsGlobe {
                WorldGlobeView(countries: [country], selectedCountry: country, spinToken: 0,
                    resetToken: globeResetToken, allowsCountrySelection: false, mode: .location,
                    onSelect: { _ in })
                    .frame(height: 250)
                    .frame(maxWidth: 420)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("countryLocationGlobe")
                    .accessibilityAction(named: "Recenter") { globeResetToken += 1 }
                Text("Drag to explore")
                    .scaledFont(size: 11)
                    .foregroundStyle(Palette.muted)
                    .padding(.top, 4)
                    .accessibilityHidden(true)
            }
        }
    }

    private var musicSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionHeading("On repeat", subtitle: "\(music?.items.first?.provider.rawValue.uppercased() ?? "MUSIC CHART") · \(country.name.uppercased())", icon: "waveform")
            if let music, let provider = music.items.first?.provider {
                VStack(spacing: 0) {
                    ForEach(Array(music.items.prefix(5).enumerated()), id: \.element.id) { index, track in
                        Link(destination: track.url) {
                            musicRow(track, rank: index + 1)
                        }
                        .accessibilityIdentifier("musicTrack-\(index)")
                        .recordLinkTap(.musicTapped)
                        if index < min(music.items.count, 5) - 1 { Divider().overlay(Palette.line) }
                    }
                }
                Text(provider.chartDescription)
                    .scaledFont(size: 11).lineSpacing(3).foregroundStyle(Palette.muted)
                if provider == .tuneping {
                    Text("Tap a song to see its recording details on MusicBrainz.")
                        .scaledFont(size: 12).foregroundStyle(Palette.muted)
                    Link("Data by Tuneping", destination: URL(string: "https://tuneping.com")!)
                        .scaledFont(size: 13, weight: .medium)
                        .recordLinkTap(.sourceTapped)
                }
                updatedLabel(music.fetchedAt)
            } else if musicLoading {
                loadingRow("Finding the local soundtrack…").accessibilityIdentifier("musicLoading")
            } else {
                unavailable(music?.unavailable ?? "A chart isn’t available for this country right now.", retryID: "retryMusic") {
                    Telemetry.shared.record(.musicRetried)
                    musicRefreshID += 1
                }
            }
        }
    }

    private func musicRow(_ track: MusicTrack, rank: Int) -> some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                              : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            HStack(spacing: 12) {
                Text(String(format: "%02d", rank))
                    .scaledFont(size: 14, weight: .medium, design: .monospaced)
                    .foregroundStyle(Palette.muted).fixedSize()
                    .accessibilityLabel("Rank \(rank)")
                AsyncImage(url: track.artworkURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    ZStack { Palette.pine.opacity(0.08); Image(systemName: "music.note").foregroundStyle(Palette.pine) }
                }
                .frame(width: 49, height: 49).clipShape(RoundedRectangle(cornerRadius: 9))
                .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(track.title).scaledFont(size: 14, weight: .medium).foregroundStyle(Palette.pine)
                    .lineLimit(type.isAccessibilitySize ? nil : 2)
                Text(track.artist).scaledFont(size: 12).foregroundStyle(Palette.muted)
                    .lineLimit(type.isAccessibilitySize ? nil : 2)
                if let sample = track.radioSample {
                    Text(sample).scaledFont(size: 11).foregroundStyle(Palette.muted)
                }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 10)
        .contentShape(.rect)
    }

    private func sectionHeading(_ title: String, subtitle: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).scaledFont(size: 28, design: .serif).tracking(-0.5)
                Spacer()
                Image(systemName: icon).scaledFont(size: 19, weight: .light).foregroundStyle(Palette.clay)
            }.foregroundStyle(Palette.pine)
            Eyebrow(text: subtitle)
        }
    }

    private func unavailable(_ message: String, retryID: String, retry: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(message).scaledFont(size: 13).foregroundStyle(Palette.muted)
            Button.haptic("Try again", action: retry).scaledFont(size: 12, weight: .semibold)
                .accessibilityIdentifier(retryID)
        }.frame(maxWidth: .infinity, alignment: .leading).editorialCard()
    }

    private func loadingRow(_ title: String) -> some View {
        HStack(spacing: 12) { ProgressView(); Text(title).scaledFont(size: 13).foregroundStyle(Palette.muted) }
            .frame(maxWidth: .infinity, alignment: .leading).editorialCard()
    }

    private func updatedLabel(_ date: Date) -> some View {
        Text("Checked \(date.formatted(date: .abbreviated, time: .shortened))")
            .scaledFont(size: 11, design: .monospaced).foregroundStyle(Palette.muted)
    }
}
