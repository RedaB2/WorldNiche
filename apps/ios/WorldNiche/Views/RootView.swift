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
                    Tab("Explore", systemImage: "globe.europe.africa", value: RootTab.discover) { ExploreView(showQuiz: $notificationQuiz) }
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
            guard !notificationQuiz else { return }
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
    @Binding var showQuiz: Bool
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

    private var usesColumns: Bool { (verticalSizeClass == .compact || horizontalSizeClass == .regular) && !dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        let canOffer = detail == nil && !showQuiz && !showStreak && !showAbout && !suggestions && library == nil
        let quizOffer = canOffer && completedQuizDay == social.quiz.day && QuizNotifications.shared.canSuggest(social)
        let visitOffer = canOffer && !quizOffer && personalRequest == nil && !isSpinning && match == nil
        NavigationStack {
            GeometryReader { geometry in
                ScrollViewReader { scroll in
                    ScrollView {
                        sections {
                            masthead
                            heading.padding(.top, 12)
                            searchControls.id(TourStop.search).tourTarget(.search).padding(.top, 16)
                            quickActions.padding(.top, 6)
                            if quizOffer {
                                QuizReminderOffer()
                            } else if visitOffer && !dynamicTypeSize.isAccessibilitySize {
                                PostVisitOffer(inExplore: true)
                            }

                            HStack(spacing: 6) {
                                Image(systemName: "hand.draw").accessibilityHidden(true)
                                Text("Drag to turn. Pinch to zoom. Pan with two fingers.")
                                    .accessibilityIdentifier("discoverGuidance")
                            }
                            .scaledFont(size: 12)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .foregroundStyle(Palette.muted)
                            .padding(.top, 6)
                        } destination: {
                            globe(preferredHeight: max(200, min(geometry.size.width - 30, usesColumns ? 400 : 355)))
                                .layoutPriority(-1)
                                .padding(.horizontal, usesColumns ? 0 : -26)
                                .padding(.top, 2)

                            spinControls.id(TourStop.spin).padding(.bottom, usesColumns ? 8 : 24)
                            if visitOffer && dynamicTypeSize.isAccessibilitySize { PostVisitOffer(inExplore: true) }
                        }
                        .frame(idealHeight: dynamicTypeSize.isAccessibilitySize ? nil : geometry.size.height)
                        .padding(.horizontal, 26)
                        .frame(maxWidth: usesColumns ? .infinity : 620)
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
            .background(Palette.paper)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $detail) { CountryDetailView(country: $0) }
            .onChange(of: showQuiz, initial: true) { _, open in
                if open { Telemetry.shared.record(.quizOpened) }
            }
            .sheet(isPresented: $showQuiz, onDismiss: {
                if let country = nextCountry { clearMatch(); selected = country; detail = country; nextCountry = nil }
                // The answer first takes you to its country. Offer a reminder
                // inline on return, without interrupting that transition.
                completedQuizDay = social.quiz.today?.day
            }) {
                DailyQuizView { country in nextCountry = country; showQuiz = false }
                    .id(social.quiz.owner)
                    .id(social.quiz.day)
            }
            .sheet(isPresented: $showStreak) { QuizStreakView() }
            .onChange(of: social.quiz.owner) { completedQuizDay = nil }
            .sheet(isPresented: $showAbout) { AboutView() }
            .sheet(item: $library) { initial in
                DiscoveryLibrary(initial: initial) { clearMatch(); selected = $0 }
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
                clearMatch()
                selected = CountryRepository.country(id: "MA") ?? CountryRepository.countries[0]
            }
            .onChange(of: social.whereNextAIEnabled) { _, enabled in
                if !enabled && personalMatch { clearMatch(); deck = DiscoveryDeck() }
            }
            .onChange(of: social.travel.rankedCountryIDs) {
                if social.whereNextAIEnabled {
                    deck = DiscoveryDeck()
                    // An in-flight spin can wait for the updated shortlist.
                    if spinPhase != .waiting { clearMatch() }
                }
            }
            .onChange(of: social.travel.visits) {
                if let match, preferences != nil, lastOption || social.travel.visits.contains(where: { $0.countryId == match.id }) {
                    clearMatch()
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

    private func sections<Heading: View, Destination: View>(
        @ViewBuilder heading: () -> Heading, @ViewBuilder destination: () -> Destination
    ) -> some View {
        let layout = usesColumns ? AnyLayout(HStackLayout(spacing: 24)) : AnyLayout(VStackLayout(spacing: 0))
        return layout {
            VStack(spacing: 0, content: heading)
                .frame(maxWidth: .infinity)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0, content: destination)
                .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private var heading: some View {
        if let match, !isSpinning {
            VStack(spacing: 5) {
                Text(match.country.name)
                    .scaledFont(size: 30, design: .serif)
                    .tracking(-0.6)
                    .accessibilityAddTraits(.isHeader)
                Text(match.reason)
                    .scaledFont(size: 16)
                    .accessibilityIdentifier("matchReason")
                if let cost = match.cost, preferences?.budget != nil {
                    Text(cost).font(.footnote).foregroundStyle(Palette.muted)
                }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(Palette.pine)
            .frame(maxWidth: .infinity, minHeight: 80)
            .transition(.opacity)
        } else {
            Text("The world is full\nof little wonders.")
                .scaledFont(size: 34, weight: .regular, design: .serif)
                .fixedSize(horizontal: false, vertical: true)
                .tracking(-1.5)
                .lineSpacing(-2)
                .multilineTextAlignment(.center)
                .foregroundStyle(Palette.pine)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("discoverHeadline")
                .frame(maxWidth: .infinity)
        }
    }

    private var spinControls: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                if match != nil && !isSpinning { reaction(like: false) }
                Button {
                    if lastOption && !isSpinning { suggestions = true }
                    else if social.shouldOfferPersonalPicks {
                        personalRequest = PersonalRequest(action: .spin, workspace: social.travel.workspaceID)
                    } else { spin() }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: isSpinning ? "globe.europe.africa" : (lastOption ? "safari" : "shuffle"))
                            .accessibilityHidden(true)
                        Text(isSpinning ? "Spinning…" : (lastOption ? "Edit style" : (match == nil ? "Where next?" : "Spin again")))
                            .scaledFont(size: 17, weight: .semibold)
                    }
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 57)
                    .foregroundStyle(isSpinning ? Color.primary : .white)
                    .background(isSpinning ? Color(uiColor: .systemGray4) : Palette.forest, in: Capsule())
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: false, vertical: true)
                .disabled(isSpinning)
                .accessibilityIdentifier("spinButton")
                .tourTarget(.spin)
                .sensoryFeedback(.impact(weight: .light), trigger: spinToken)
                if match != nil && !isSpinning { reaction(like: true) }
            }
            if let match, !isSpinning, let settings = preferences,
               !settings.interests.isEmpty, SuggestionCompanion.available {
                StoryPicker(country: match.country, settings: settings).id(match.id)
            }
        }
        .task(id: spinDelay) {
            guard let delay = spinDelay else { return }
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            if spinPhase == .waiting { drawPick() }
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
        case .landing: .seconds(2)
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
                .font(.title3)
                .foregroundStyle(liked ? Palette.clay : Palette.pine)
                .frame(width: 48, height: 48)
        }
        .buttonStyle(.glass).buttonBorderShape(.circle)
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
        if social.isGeneratingWhereNext {
            clearMatch()
            spinPhase = .waiting
        } else {
            drawPick()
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
        spinToken += 1
    }

    private func clearMatch() {
        personalMatch = false
        match = nil
        lastOption = false
        spinPhase = .idle
    }

    private func finishSpin() {
        guard spinPhase == .landing, let match else { return }
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) { spinPhase = .idle }
        AccessibilityNotification.Announcement("\(match.country.name). \(match.reason)").post()
    }

    private var searchControls: some View {
        HStack(spacing: 10) {
            Button.haptic {
                Telemetry.shared.record(.atlasOpened)
                library = .all
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                    Text("Country or capital")
                    Spacer(minLength: 0)
                }
                .font(.body)
                .foregroundStyle(Palette.pine)
                .padding(.horizontal, 18).frame(minHeight: 48)
                .background(Palette.card, in: Capsule())
                .overlay(Capsule().stroke(Palette.line))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Search countries or capitals")
            .accessibilityIdentifier("countrySearch")
            Button.haptic { library = .saved } label: {
                Image(systemName: "bookmark").frame(width: 44, height: 44)
            }
            .buttonStyle(.glass).buttonBorderShape(.circle)
            .accessibilityLabel("Saved countries, notes and discoveries")
            .accessibilityIdentifier("openSaved")
        }
    }

    private var quickActions: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            if social.quiz.today == nil {
                Button.haptic {
                    Telemetry.shared.record(.quizRequested)
                    showQuiz = true
                } label: {
                    Label("Daily quiz", systemImage: "questionmark.circle")
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("dailyQuiz")
                if !dynamicTypeSize.isAccessibilitySize { Divider().frame(height: 16) }
            }
            Button.haptic { suggestions = true } label: {
                let persona = preferences?.persona
                Label(persona?.title ?? "Travel style", systemImage: persona?.symbol ?? "safari")
                    .frame(minHeight: 44)
            }
            .accessibilityIdentifier("suggestionPreferences")
            .accessibilityHint("Edit your travel style and private recommendations.")
        }
        .buttonStyle(.plain).foregroundStyle(Palette.pine)
        .scaledFont(size: 15, weight: .semibold)
    }

    private var masthead: some View {
        ZStack {
            Image("AppLogo")
                .renderingMode(.template)
                .resizable().scaledToFit()
                .frame(width: 52, height: 52)
                .accessibilityLabel("WorldNiche")
            HStack {
                Button.haptic {
                    Telemetry.shared.record(.streakOpened)
                    showStreak = true
                } label: {
                    Label("\(social.quiz.streak)", systemImage: "flame.fill")
                        .font(.headline.monospacedDigit()).foregroundStyle(Palette.clay)
                        .padding(.horizontal, 10).frame(minHeight: 44)
                }
                .buttonStyle(.glass)
                .accessibilityLabel("\(social.quiz.streak)-day streak")
                .accessibilityIdentifier("quizStreak")
                Spacer()
                Button.haptic { showAbout = true } label: {
                    Image(systemName: "info")
                        .scaledFont(size: 14, weight: .medium)
                        .frame(width: 38, height: 38)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityLabel("About WorldNiche")
            }
        }
        .foregroundStyle(Palette.pine)
        .padding(.top, 12)
    }

    private func globe(preferredHeight: CGFloat) -> some View {
        ZStack(alignment: .bottom) {
            WorldGlobeView(countries: CountryRepository.countries, selectedCountry: selected,
                           spinToken: spinToken, resetToken: globeResetToken,
                           awaitingPick: spinPhase == .waiting && !reduceMotion,
                           onInteraction: { hasTouchedGlobe = true },
                           onSpinFinished: finishSpin) { country in
                clearMatch()
                Telemetry.shared.record(.globeSelected)
                selected = country
            }
            .allowsHitTesting(!isSpinning)
            .accessibilityLabel("Interactive world globe")
            .accessibilityIdentifier("interactiveGlobe")
            .frame(minHeight: 160, idealHeight: preferredHeight, maxHeight: preferredHeight)

            Button.haptic {
                Telemetry.shared.record(.globeCardTapped)
                detail = selected
            } label: {
                HStack(spacing: 12) {
                    Text(selected.flag).scaledFont(size: 26)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(selected.name).scaledFont(size: 16, weight: .semibold, design: .serif)
                        Text(match == nil ? selected.region.uppercased() : "EXPLORE  ↗")
                            .scaledFont(size: 11, weight: .medium, design: .monospaced).tracking(1.5)
                    }
                }
                .foregroundStyle(Palette.pine)
                .padding(.horizontal, 18).padding(.vertical, 12)
                .glassEffect(.regular, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .opacity(isSpinning ? 0 : 1)
            .allowsHitTesting(!isSpinning)
            .accessibilityHidden(isSpinning)
            .accessibilityIdentifier("landingCountry")
            .accessibilityHint("Opens discoveries from \(selected.name).")
            .padding(.bottom, 13)
        }
        .overlay(alignment: .topTrailing) {
            if hasTouchedGlobe && !isSpinning {
                Button.haptic {
                    hasTouchedGlobe = false
                    globeResetToken += 1
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .foregroundStyle(Palette.pine)
                .accessibilityLabel("Reset globe view")
                .accessibilityHint("Zooms out and centers \(selected.name).")
                .accessibilityIdentifier("resetGlobe")
                .padding(.trailing, 24).padding(.top, 18)
            }
        }
    }
}

/// The country page open over the Journal strings, so a link can close it.
@MainActor @Observable
final class OpenCountryPage {
    @ObservationIgnored var close: (() -> Void)?
}
