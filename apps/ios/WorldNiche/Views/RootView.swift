import SwiftUI

struct RootView: View {
    let owner: UUID
    @Binding var passportEventPending: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isEnabled) private var canPresent
    @Environment(SocialStore.self) private var social
    @Environment(DiscoveryJournal.self) private var journal
    @State private var selectedTab = RootTab.discover
    @State private var tour = WelcomeTour()
    @State private var intro: IntroProgress.Presentation?
    @State private var notificationQuiz = false
    @State private var quizRequest: UUID?
    @State private var quizAfterEditing = false
    @State private var openPage = OpenCountryPage()
    private let notifications = QuizNotifications.shared

    var body: some View {
        ZStack {
            switch intro {
            case nil:
                if waitingForProfile {
                    ProfileView()
                } else {
                    ProgressView().accessibilityLabel("Loading your profile")
                }
            case .upgrade:
                UpgradeWelcome(skip: { finishIntro() }, guide: {
                    dismissWelcome()
                    tour.start(upgrade: true)
                }, viewPassport: {
                    selectedTab = .passport
                    finishIntro()
                })
                .transition(.opacity)
            case .introduction:
                FirstProfile(explore: { finishIntro() }, guide: { finishIntro(); tour.start() }, openJournal: {
                    selectedTab = .journal
                    finishIntro()
                })
            case .finished:
                TabView(selection: $selectedTab) {
                    Tab("Explore", systemImage: "globe.europe.africa", value: RootTab.discover) {
                        ExploreView(showQuiz: $notificationQuiz, quizRequest: quizRequest)
                    }
                    Tab("Journal", systemImage: "book.closed", value: RootTab.journal) { privateJournal { TravelJournalView { selectedTab = .passport } } }
                    Tab("Passport", systemImage: "person.text.rectangle", value: RootTab.passport) { privateJournal { PassportView() } }
                    Tab("Profile", systemImage: "person.crop.circle", value: RootTab.profile) { ProfileView() }
                }
                .allowsHitTesting(tour.stop == nil)
                .accessibilityHidden(tour.stop != nil)
                // Closing the Profile photo shortens the page, which could leave the bar minimized at the top.
                .tabBarMinimizeBehavior(selectedTab == .profile ? .never : .onScrollDown)
                .safeAreaInset(edge: .top) {
                    if quizAfterEditing && tour.stop == nil {
                        HStack {
                            Button.haptic("Open daily quiz", systemImage: "questionmark.circle") { openReminder() }
                                .accessibilityIdentifier("resumeQuizReminder")
                            Spacer()
                            Button.haptic("Dismiss reminder", systemImage: "xmark") { quizAfterEditing = false }
                                .labelStyle(.iconOnly).frame(width: 44, height: 44)
                        }
                        .font(.headline).foregroundStyle(Palette.pine)
                        .padding(.horizontal, 20).background(Palette.card)
                    }
                }
                .onChange(of: notificationQuiz) { _, open in
                    if open { quizAfterEditing = false }
                }
                .task(id: selectedTab) {
                    // A failed first sync remounts the empty journal. Refresh on tab entry only.
                    if selectedTab == .journal { await social.syncTravel() }
                    // Where next should know the new favorites by the time someone spins.
                    if selectedTab == .discover { social.travel.finishChangingStars() }
                }
                .onChange(of: selectedTab, initial: true) { _, tab in
                    switch tab {
                    case .discover: Telemetry.shared.record(.discoverOpened)
                    case .passport: break
                    case .journal: Telemetry.shared.record(.journalOpened)
                    case .profile: Telemetry.shared.record(.profileOpened)
                    }
                }
            }
        }
        .overlay {
            if let stop = tour.stop { TourOverlay(stop: stop) }
        }
        .environment(tour)
        .environment(openPage)
        .sheet(isPresented: Binding(get: { offersTrips }, set: {
            // Something that takes over the screen closes this too. Only a person can decline.
            if !$0, offersTrips { social.firstReplay.decline() }
        })) {
            ReplayOfferView(trips: social.firstReplay.offer(for: owner), seen: !social.friends.isEmpty) {
                selectedTab = .journal
            }
        }
        .onChange(of: tour.stop) { previous, stop in
            if let stop { selectedTab = stop.tab }
            else if previous != nil {
                selectedTab = tour.destination
                if tour.isUpgrade, social.activeOwner == owner { social.introProgress.complete(for: owner) }
            }
        }
        .task { social.claimFirstReplay() }
        .task(id: social.whereNextRefreshID) { social.scheduleWhereNextRefresh() }
        .task(id: scenePhase) {
            if scenePhase == .active { social.scheduleWhereNextRefresh() }
            // A newly attached scene can still be inactive on its first appearance.
            if scenePhase != .background { await notifications.refresh(social) }
        }
        .onChange(of: canPresent && !waitingForProfile ? notifications.openQuiz : nil, initial: true) { _, request in
            guard request != nil, social.activeOwner == owner else { return }
            passportEventPending = false
            notifications.openQuiz = nil
            if notificationQuiz {
                // A fresh reminder can replace an open result from yesterday.
                social.quiz.tick()
                quizRequest = request
                return
            }
            // Keep the current editor and its draft intact. Offer the quiz when the user returns.
            if hasOpenEditor || intro == .introduction || social.presentsInvitation || offersTrips {
                quizAfterEditing = true
            } else {
                openReminder()
            }
        }
        .onChange(of: waitingForProfile, initial: true) { _, waiting in
            guard !waiting, social.activeOwner == owner else { return }
            let welcome = social.introProgress.begin(
                for: owner, restoredSession: !social.startedWithApple, hasProfile: social.profile != nil,
                // Trips the first replay just saved don't make someone a returning traveler.
                hasJournal: !journal.snapshot.entries.isEmpty || journal.snapshot.localImport != nil
                    || (!social.travel.visits.isEmpty && social.firstReplay.packed(for: owner) == nil),
                interrupted: social.presentsInvitation || notifications.openQuiz != nil || notificationQuiz
            )
            if intro == nil { intro = welcome }
        }
        .onChange(of: social.presentsInvitation) { _, presenting in
            if presenting {
                passportEventPending = false
                interruptIntro()
            }
        }
        .onChange(of: passportEventPending && canPresent && scenePhase == .active && !waitingForProfile,
                  initial: true) { _, ready in
            guard ready else { return }
            // Consume once. Never dismiss an editor or switch tabs later behind the user's back.
            passportEventPending = false
            guard social.activeOwner == owner, !social.presentsInvitation,
                  notifications.openQuiz == nil, !notificationQuiz, !hasOpenEditor else { return }
            tour.interrupt(destination: .passport)
            intro = .finished
            openPage.close?()
            selectedTab = .passport
        }
    }

    private func openReminder() {
        guard social.activeOwner == owner else { return }
        quizAfterEditing = false
        interruptIntro()
        openPage.close?()
        selectedTab = .discover
        notificationQuiz = true
        Telemetry.shared.record(.reminderOpened)
    }

    /// Trips from a replay watched before signing in to an account with a Journal.
    private var offersTrips: Bool {
        intro == .finished && tour.stop == nil && canPresent && !social.presentsInvitation && !notificationQuiz
            && !social.firstReplay.offer(for: owner).isEmpty
    }

    private var hasOpenEditor: Bool {
        // Profile setup is inline. Other editors use sheets or full-screen covers.
        if selectedTab == .profile && social.needsProfileSetup && tour.stop == nil { return true }
        return UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.contains {
            guard let presented = $0.keyWindow?.rootViewController?.presentedViewController else { return false }
            // The Journal's country page has nothing to lose, unless something is open on top of it.
            return openPage.close == nil || presented.presentedViewController != nil
        }
    }

    // Interactive Apple sign-in publishes the workspace before its profile.
    // A restored session can open immediately, even when offline.
    private var waitingForProfile: Bool {
        social.startedWithApple && !social.hasLoadedProfile && social.profile == nil
    }

    @ViewBuilder
    private func privateJournal<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        let travel = social.travel
        if !travel.isAvailable || (travel.visits.isEmpty && !travel.canAddSelectedCountries && travel.isSyncing) {
            ScrollView {
                if let message = travel.errorMessage {
                    ContentUnavailableView("Journal unavailable", systemImage: "book.closed",
                                           description: Text(message))
                } else {
                    ProgressView().accessibilityLabel("Loading journal").padding()
                }
            }
            .refreshable {
                if travel.isAvailable { await social.syncTravel() }
                else { await social.refresh() }
            }
            .background(Palette.paper)
        } else {
            content().id(travel.workspaceID)
        }
    }

    private func finishIntro() {
        guard social.activeOwner == owner else { return }
        social.introProgress.complete(for: owner)
        dismissWelcome()
    }

    private func dismissWelcome() {
        withAnimation(intro == .upgrade && !reduceMotion ? .easeOut(duration: 0.28) : nil) {
            intro = .finished
        }
    }

    private func interruptIntro() {
        tour.interrupt()
        intro = .finished
    }

}

struct ExploreView: View {
    @Environment(WelcomeTour.self) private var tour: WelcomeTour?
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(SocialStore.self) private var social
    @ScaledMetric(relativeTo: .largeTitle) private var countrySize: CGFloat = 51
    @Binding var showQuiz: Bool
    let quizRequest: UUID?
    @State private var showStreak = false
    @State private var nextCountry: Country?
    @State private var completedQuizDay: String?
    @State private var selected = CountryRepository.country(id: "MA") ?? CountryRepository.countries[0]
    @State private var spinToken = 0
    @State private var globeResetToken = 0
    @State private var hasTouchedGlobe = false
    @Environment(\.scenePhase) private var scenePhase
    private enum SpinPhase { case idle, waiting, landing }
    @State private var spinPhase = SpinPhase.idle
    private var isSpinning: Bool { spinPhase != .idle }
    @State private var detail: Country?
    @State private var showAbout = false
    @State private var library: DiscoveryCollection?
    @State private var suggestions = false
    @State private var deck = DiscoveryDeck()
    @State private var match: PlaceSuggestion?
    @State private var personalMatch = false
    @State private var signals: [String: ReviewSignal] = [:]
    private struct PersonalRequest: Identifiable {
        enum Action { case spin, like, pass }
        let action: Action
        let workspace: UUID
        var id: UUID { workspace }
    }
    @State private var personalRequest: PersonalRequest?
    @State private var failedToSave = false
    @State private var exhausted = false
    @State private var lastOption = false
    @State private var seed = Int.random(in: 1...1_000_000)

    private var savedStyle: SuggestionPreferences? {
        SuggestionPreferences.read(social.travel.suggestionSettings)
    }

    private var preferences: SuggestionPreferences? {
        social.whereNextAIEnabled ? savedStyle : nil
    }

    private var reviewOwner: UUID? {
        guard preferences != nil, social.isSignedIn, !social.deletionPending else { return nil }
        return social.travel.owner
    }

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        let canOffer = detail == nil && !showQuiz && !showStreak && !showAbout && !suggestions && library == nil
        let quizOffer = canOffer && completedQuizDay == social.quiz.day && QuizNotifications.shared.canSuggest(social)
        let visitOffer = canOffer && !quizOffer && personalRequest == nil && !isSpinning && match == nil
        NavigationStack {
            GeometryReader { geometry in
                ScrollViewReader { scroll in
                    ScrollView {
                        let compact = geometry.size.height < 520
                        let usesColumns = (verticalSizeClass == .compact || horizontalSizeClass == .regular)
                            && geometry.size.width >= geometry.size.height && !dynamicTypeSize.isAccessibilitySize
                        let layout = usesColumns ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                        layout {
                            VStack(spacing: 0) {
                                masthead
                                if usesColumns { Spacer(minLength: 8) }
                                heading(usesColumns: usesColumns).padding(.top, usesColumns ? 0 : (geometry.size.height >= 655 ? 24 : 10))
                                if quizOffer {
                                    QuizReminderOffer()
                                } else if visitOffer {
                                    PostVisitOffer(inExplore: true)
                                }
                                if usesColumns {
                                    Spacer(minLength: 8)
                                    ticket
                                }
                            }
                            .padding(.horizontal, 20)
                            .frame(maxWidth: usesColumns ? .infinity : 640)
                            .padding(.top, compact ? 4 : 6)
                            .frame(maxWidth: .infinity)
                            .fixedSize(horizontal: false, vertical: !usesColumns)
                            VStack(spacing: 0) {
                                globe(usesColumns: usesColumns)
                                    .frame(minHeight: compact ? 145 : 190, idealHeight: 285)
                                    .layoutPriority(-1)
                                spinControls.id(TourStop.spin).padding(.horizontal, 16)
                                if !usesColumns { ticket.frame(maxWidth: 465).padding(.top, 21).padding(.horizontal, 20) }
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .padding(.bottom, compact ? 4 : 14)
                        .frame(idealHeight: dynamicTypeSize.isAccessibilitySize ? nil : geometry.size.height)
                        .frame(maxWidth: usesColumns ? 1080 : .infinity)
                        .frame(maxWidth: .infinity)
                    }
                    .scrollBounceBehavior(.basedOnSize, axes: .vertical)
                    .scrollIndicators(.hidden)
                    .onChange(of: tour?.stop, initial: true) { _, stop in
                        if let stop, stop.tab == .discover {
                            scroll.scrollTo(stop, anchor: stop == .spin ? .bottom : .center)
                        }
                    }
                }
            }
            .background(CrossingSky())
            .toolbarColorScheme(.dark, for: .navigationBar, .tabBar)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $detail) { CountryDetailView(country: $0) }
            .onChange(of: showQuiz, initial: true) { _, open in
                if open && social.quiz.today == nil { Telemetry.shared.record(.quizOpened) }
            }
            .sheet(isPresented: $showQuiz, onDismiss: {
                if let country = nextCountry { focus(country); detail = country; nextCountry = nil }
                // If the player chose to explore, show the reminder on return.
                completedQuizDay = social.quiz.today?.day
            }) {
                DailyQuizView { country in nextCountry = country; showQuiz = false }
                    .id(social.quiz.owner)
                    .id(quizRequest)
            }
            .sheet(isPresented: $showStreak) { QuizStreakView() }
            .onChange(of: social.quiz.owner) { completedQuizDay = nil }
            .sheet(isPresented: $showAbout) { AboutView() }
            .sheet(item: $library) { initial in
                DiscoveryLibrary(initial: initial) { focus($0) }
                    .id(social.travel.owner)
            }
            .sheet(isPresented: $suggestions) {
                SuggestionSettingsView(current: savedStyle, workspace: social.travel.workspaceID) { showPick in
                    clearMatch()
                    deck = DiscoveryDeck()
                    if showPick { spin() }
                }
            }
            .onChange(of: social.travel.workspaceID) {
                suggestions = false
                personalRequest = nil
                deck = DiscoveryDeck()
                focus(CountryRepository.country(id: "MA") ?? CountryRepository.countries[0])
            }
            .onChange(of: social.whereNextAIEnabled) { _, enabled in
                if !enabled && personalMatch { withdrawMatch(); deck = DiscoveryDeck() }
            }
            .onChange(of: social.travel.rankedCountryIDs) {
                if social.whereNextAIEnabled {
                    deck = DiscoveryDeck()
                    // An in-flight spin can wait for the updated shortlist.
                    if spinPhase != .waiting { withdrawMatch() }
                }
            }
            .onChange(of: social.travel.visits) {
                if let match, preferences != nil, lastOption || social.travel.visits.contains(where: { $0.countryId == match.id }) {
                    withdrawMatch()
                }
            }
            .task(id: reviewOwner) {
                signals = [:]
                guard let owner = reviewOwner, let api = social.api,
                      let fresh = try? await api.reviewSignals(owner: owner),
                      !Task.isCancelled, reviewOwner == owner else { return }
                signals = fresh
            }
            .sheet(item: $personalRequest) { request in
                PersonalPicksPermission(workspace: request.workspace) {
                    personalRequest = nil
                    guard request.workspace == social.travel.workspaceID else { return }
                    let settings = savedStyle ?? SuggestionPreferences()
                    if request.action == .spin {
                        guard social.saveWhereNext(settings, workspace: request.workspace, grantAI: true) else {
                            failedToSave = true
                            return
                        }
                        clearMatch()
                        deck = DiscoveryDeck()
                        spin()
                    } else {
                        respond(request.action == .like, settings: settings, grantAI: true)
                    }
                } declined: {
                    if request.action == .spin, scenePhase == .active { spin() }
                }
            }
            .alert("Couldn’t save your preferences.", isPresented: $failedToSave) {
                Button("OK", role: .cancel) {}
            }
            .alert("No new places left", isPresented: $exhausted) {
                Button("Travel style") { suggestions = true }
                Button("Close", role: .cancel) {}
            } message: {
                Text("There are no more matches in this collection. Clear feedback in Travel style or explore the globe by hand.")
            }
        }
    }

    private func focus(_ country: Country) {
        clearMatch()
        selected = country
        hasTouchedGlobe = false
        globeResetToken += 1
    }

    private var coordinates: String {
        String(format: "%.1f° %@ · %.1f° %@", abs(selected.latitude), selected.latitude < 0 ? "S" : "N",
               abs(selected.longitude), selected.longitude < 0 ? "W" : "E")
    }

    private func heading(usesColumns: Bool) -> some View {
        // Keep the projection stationary when a tap swaps in a longer name.
        // Two lines of smaller type share the same space as one large title.
        let size = usesColumns ? countrySize * 0.8 : countrySize
        let accessible = dynamicTypeSize.isAccessibilitySize
        return VStack(spacing: 4) {
            Text(isSpinning ? "IN FLIGHT" : selected.region.uppercased())
                .scaledFont(size: 11, weight: .semibold, design: .monospaced).tracking(2.7)
                .foregroundStyle(Crossing.gold)
                .lineLimit(accessible ? 2 : 1).minimumScaleFactor(0.65)
                .accessibilityIdentifier("discoverHeadline")
            Button.haptic {
                Telemetry.shared.record(.globeCardTapped)
                detail = selected
            } label: {
                HStack(spacing: 9) {
                    Text(isSpinning ? "En route" : selected.name)
                        .font(.system(size: size, design: .serif))
                        .tracking(-1.6)
                        .lineLimit(selected.name.contains(" ") ? 2 : 1)
                        .minimumScaleFactor(0.38)
                        .foregroundStyle(Crossing.cream)
                        .contentTransition(.opacity)
                    if !isSpinning {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(Crossing.gold)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: max(44, size * 1.23))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isSpinning)
            .accessibilityLabel(isSpinning ? "En route" : selected.name)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("landingCountry")
            .accessibilityHint("Opens discoveries from \(selected.name).")
            ZStack(alignment: .top) {
                // Lay the pick out before it is revealed. The globe then keeps
                // one size from the start of the flight through the landing.
                if let match {
                    VStack(spacing: 2) {
                        Text(match.reason)
                            .scaledFont(size: 15)
                            .accessibilityIdentifier("matchReason")
                        if let cost = match.cost, preferences?.budget != nil {
                            Text(cost).font(.footnote)
                        }
                    }
                    .opacity(isSpinning ? 0 : 1)
                    .accessibilityHidden(isSpinning)
                }
                if match == nil || isSpinning {
                    Text(isSpinning ? "· · ·" : coordinates)
                        .scaledFont(size: 12, design: .monospaced).tracking(0.9)
                        .accessibilityIdentifier("discoverGuidance")
                }
            }
            .frame(minHeight: accessible || usesColumns ? nil : 36, alignment: .top)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: isSpinning)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(Crossing.muted)
        .padding(.bottom, accessible || usesColumns ? 6 : 0)
    }

    private var spinControls: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                if match != nil && !isSpinning && !dynamicTypeSize.isAccessibilitySize { reaction(like: false) }
                Button {
                    if lastOption && !isSpinning { suggestions = true }
                    else if social.shouldOfferPersonalPicks {
                        personalRequest = PersonalRequest(action: .spin, workspace: social.travel.workspaceID)
                    } else { spin() }
                } label: {
                    HStack(spacing: 10) {
                        if !dynamicTypeSize.isAccessibilitySize {
                            Image(systemName: isSpinning ? "globe.europe.africa" : (lastOption ? "safari" : "shuffle"))
                                .accessibilityHidden(true)
                        }
                        Text(isSpinning ? "Spinning…" : (lastOption ? "Edit style" : (match == nil ? "Where next?" : "Spin again")))
                            .scaledFont(size: 17, weight: .semibold)
                    }
                    .padding(.horizontal, 17).padding(.vertical, 9)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .foregroundStyle(Crossing.ink)
                    .background(Crossing.gold, in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.36)))
                    .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: false, vertical: true)
                .disabled(isSpinning)
                .accessibilityIdentifier("spinButton")
                .tourTarget(.spin)
                .sensoryFeedback(.impact(weight: .light), trigger: spinToken)
                if match != nil && !isSpinning && !dynamicTypeSize.isAccessibilitySize { reaction(like: true) }
                styleButton
            }
            .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : (match != nil && !isSpinning ? 365 : 254))
            Group {
                if dynamicTypeSize.isAccessibilitySize, match != nil {
                    HStack(spacing: 20) {
                        reaction(like: false)
                        reaction(like: true)
                    }
                }
                if let match, let settings = preferences,
                   !settings.interests.isEmpty, SuggestionCompanion.available {
                    StoryPicker(country: match.country, settings: settings).id(match.id).foregroundStyle(Crossing.cream)
                }
            }
            .opacity(isSpinning ? 0 : 1)
            .disabled(isSpinning)
            .accessibilityHidden(isSpinning)
        }
        .task(id: spinDelay) {
            guard let delay = spinDelay else { return }
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            if spinPhase == .waiting { withAnimation(reduceMotion ? nil : .smooth(duration: 0.45)) { drawPick() } }
            else { finishSpin() }
        }
        .onDisappear { cancelPendingSpin() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { cancelPendingSpin() }
        }
        .onChange(of: suggestions || library != nil || showQuiz || showStreak || showAbout) { _, presented in
            if presented { cancelPendingSpin() }
        }
    }

    // A response restarts the wait task with no delay. Bound the wait even if
    // the network stalls, and guard against a missed SceneKit completion.
    private var spinDelay: Duration? {
        switch spinPhase {
        case .idle: nil
        case .waiting: social.isGeneratingWhereNext ? .seconds(18) : .zero
        case .landing: .seconds(GlobeFlight.longestLanding + 3)
        }
    }

    private func cancelPendingSpin() {
        if spinPhase == .waiting { clearMatch() }
    }

    private func reaction(like: Bool) -> some View {
        let liked = like && preferences?.feedback[selected.id] == true
        return Button.haptic {
            if let settings = preferences { respond(like, settings: settings) }
            else { personalRequest = PersonalRequest(action: like ? .like : .pass, workspace: social.travel.workspaceID) }
        } label: {
            Image(systemName: like ? (liked ? "heart.fill" : "heart") : "hand.thumbsdown")
                .font(.system(size: 20))
                .foregroundStyle(liked ? Crossing.gold : Crossing.cream)
                .frame(width: 46, height: 46).background(Crossing.glass, in: Circle())
                .overlay(Circle().strokeBorder(Crossing.muted.opacity(0.45)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(like ? (liked ? "Undo like" : "More like this") : "Pass and spin again")
        .accessibilityIdentifier(like ? "likePick" : "passPick")
    }

    private func respond(_ like: Bool, settings: SuggestionPreferences, grantAI: Bool = false) {
        guard let match else { return }
        var next = settings
        next.feedback[match.id] = like && settings.feedback[match.id] == true ? nil : like
        guard social.saveWhereNext(next, workspace: social.travel.workspaceID, grantAI: grantAI) else {
            failedToSave = true
            return
        }
        if grantAI || !like || social.travel.visits.contains(where: { $0.countryId == match.id }) { spin() }
    }

    // Only an explicit request starts a spin. A background refresh, including
    // one caused by a ranking change, can supply the next pick but never opens it.
    private func spin() {
        guard !isSpinning else { return }
        // Anything making room for the flight moves with it.
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.45)) {
            if social.isGeneratingWhereNext {
                clearMatch()
                spinPhase = .waiting
                hasTouchedGlobe = false
            } else {
                drawPick()
            }
        }
    }

    private func drawPick() {
        let personal = social.whereNextAIIDs
        let ranked = TravelSuggestions.picks(preferences: preferences, visits: social.travel.visits,
                                              evidence: signals, modelIDs: personal, seed: seed)
        guard let pick = deck.draw(from: ranked, excluding: selected.id) else {
            clearMatch()
            exhausted = true
            return
        }
        Telemetry.shared.record(.globeSpun)
        lastOption = ranked.count == 1
        personalMatch = personal.contains(pick.id)
        match = pick
        spinPhase = .landing
        selected = pick.country
        hasTouchedGlobe = false
        spinToken += 1
    }

    private func clearMatch() {
        personalMatch = false
        match = nil
        lastOption = false
        spinPhase = .idle
    }

    /// Drop a pick that no longer applies. A plane already on its way still
    /// lands before the country is named.
    private func withdrawMatch() {
        let phase = spinPhase
        clearMatch()
        if phase == .landing { spinPhase = .landing }
    }

    private func finishSpin() {
        guard spinPhase == .landing else { return }
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) { spinPhase = .idle }
        AccessibilityNotification.Announcement(match.map { "\($0.country.name). \($0.reason)" } ?? selected.name).post()
    }

    private var masthead: some View {
        HStack(spacing: 8) {
            Button.haptic { showAbout = true } label: {
                HStack(spacing: 5) {
                    Image("AppLogo")
                        .renderingMode(.template)
                        .resizable().scaledToFit().frame(width: 42, height: 42)
                    Text("WorldNiche")
                        .font(.system(size: 22, weight: .semibold, design: .serif))
                        .tracking(-0.7).lineLimit(1).minimumScaleFactor(0.68)
                }
                .frame(minHeight: 44).foregroundStyle(Crossing.gold)
            }
            .accessibilityLabel("About WorldNiche")
            Spacer(minLength: 0)
            Button.haptic {
                Telemetry.shared.record(.atlasOpened)
                library = .all
            } label: { CrossingControl(icon: "magnifyingglass") }
            .accessibilityLabel("Search countries or capitals")
            .accessibilityIdentifier("countrySearch")
            .id(TourStop.search)
            .tourTarget(.search)
            Button.haptic { library = .saved } label: { CrossingControl(icon: "bookmark") }
                .accessibilityLabel("Saved countries, notes and discoveries")
                .accessibilityIdentifier("openSaved")
        }
        .buttonStyle(.plain)
    }

    private var ticket: some View {
        QuizTicket(quiz: social.quiz) {
            if social.quiz.today == nil { Telemetry.shared.record(.quizRequested) }
            showQuiz = true
        } streak: {
            Telemetry.shared.record(.streakOpened)
            showStreak = true
        }
    }

    private var styleButton: some View {
        Button.haptic { suggestions = true } label: {
            CrossingControl(icon: "slider.horizontal.3", size: 52)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(preferences?.persona?.title ?? "Travel style")
        .accessibilityIdentifier("suggestionPreferences")
        .accessibilityHint("Edit your travel style and private recommendations.")
    }

    private func globe(usesColumns: Bool) -> some View {
        GeometryReader { proxy in
            let height = usesColumns ? min(proxy.size.width, proxy.size.height)
                : min(proxy.size.width * 1.35, max(150, 2 * (proxy.size.height - 58)))
            WorldGlobeView(countries: CountryRepository.countries, selectedCountry: selected,
                           spinToken: spinToken, resetToken: globeResetToken,
                           awaitingPick: spinPhase == .waiting && !reduceMotion,
                           interactiveHeight: min(proxy.size.height, height * 0.82),
                           onInteraction: { hasTouchedGlobe = true },
                           onSpinFinished: finishSpin) { country in
                clearMatch()
                Telemetry.shared.record(.globeSelected)
                selected = country
            }
            .allowsHitTesting(!isSpinning)
            .accessibilityLabel("Interactive world globe")
            .accessibilityIdentifier("interactiveGlobe")
            .shadow(color: Crossing.muted.opacity(0.19), radius: 13, y: -4)
            .frame(height: height)
            .mask(LinearGradient(stops: [.init(color: .black, location: 0.51), .init(color: .clear, location: 0.87)],
                                 startPoint: .top, endPoint: .bottom))
            .frame(width: proxy.size.width, height: proxy.size.height,
                   alignment: usesColumns ? .center : .top)
            .contentShape(Rectangle())
        }
        .overlay(alignment: .topTrailing) {
            if hasTouchedGlobe && !isSpinning {
                Button.haptic {
                    hasTouchedGlobe = false
                    globeResetToken += 1
                } label: { CrossingControl(icon: "arrow.counterclockwise") }
                .buttonStyle(.plain)
                .accessibilityLabel("Reset globe view")
                .accessibilityHint("Zooms out and centers \(selected.name).")
                .accessibilityIdentifier("resetGlobe")
                .padding(.trailing, 20).padding(.top, 8)
            }
        }
    }

}

/// The country page open over the Journal strings, so a link can close it.
@MainActor @Observable
final class OpenCountryPage {
    @ObservationIgnored var close: (() -> Void)?
}
