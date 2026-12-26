import SwiftUI
import AuthenticationServices

@main
struct WorldNicheApp: App {
    @UIApplicationDelegateAdaptor(QuizAppDelegate.self) private var quizDelegate
    @State private var journal: DiscoveryJournal
    @State private var social: SocialStore
    @StateObject private var factCatalog = HistoricalFactCatalog.shared
    @State private var catalogRefreshID = 0
    @State private var sharedPassport: PassportRoute?
    @State private var pendingPassport: PassportRoute?
    @State private var passportEventPending = false
    @State private var launching = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if DEBUG && targetEnvironment(simulator)
        if let fixture = SocialUITestFixture.make() {
            _journal = State(initialValue: fixture.journal)
            _social = State(initialValue: fixture.social)
            quizDelegate.social = fixture.social
            return
        }
        #endif
        let journal = DiscoveryJournal()
        _journal = State(initialValue: journal)
        let store = SocialStore(journal: journal, onLocalErase: {
            QuizNotifications.shared.clearPreference()
            PostVisitReminders.shared.reset()
        }, appleCredentialIsAuthorized: { userID in
            guard let state = try? await AppleSignInCoordinator.credentialState(forUserID: userID) else { return nil }
            if state == .revoked || state == .notFound { return false }
            return state == .authorized ? true : nil
        })
        _social = State(initialValue: store)
        quizDelegate.social = store
    }

    private var showWelcome: Bool {
        !social.resolvingSession && social.activeOwner == nil && !(social.isSignedIn && social.deletionPending)
    }

    private var showReplay: Bool { showWelcome && social.firstReplay.isOpen && !social.hasPendingInvitation }

    @ViewBuilder private var sessionContent: some View {
        if !social.resolvingSession, let owner = social.activeOwner {
            if social.guestImport.shouldOffer(to: owner) {
                GuestImportView().id(owner)
            } else {
                signedIn(owner: owner).id(owner)
            }
        } else if !social.resolvingSession && social.isSignedIn && social.deletionPending {
            ProfileSettingsView()
        }
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                Palette.paper.ignoresSafeArea()
                // Only the restored workspace waits for the globe. Welcome
                // needs its own interactive root while its controls appear.
                sessionContent
                    .disabled(launching)
                    .allowsHitTesting(!launching)
                    .accessibilityHidden(launching)
                if launching || showWelcome {
                    WorldOpening(launching: launching, showWelcome: showWelcome && !showReplay) {
                        let fade = Animation.easeOut(duration: reduceMotion ? 0.15 : 0.28)
                        let replays = showWelcome && social.offersFirstReplay
                        withAnimation(showWelcome && !replays ? nil : fade) {
                            if replays { social.firstReplay.open() }
                            launching = false
                        }
                    }
                    .accessibilityHidden(showReplay)
                    .transition(.opacity)
                }
                if showReplay && !launching { ReplayWelcome().transition(.opacity) }
            }
                .environment(journal)
                .environment(social)
                .environmentObject(factCatalog)
                .tint(Palette.pine)
                .task {
                    #if DEBUG && targetEnvironment(simulator)
                    await SocialUITestFixture.deliverLaunchActions(to: social)
                    #endif
                    await restoreSession()
                }
                .onChange(of: scenePhase, initial: true) { previous, phase in
                    social.updateInvitationScene(phase == .active ? .active : phase == .background ? .background : .inactive)
                    if phase == .active { social.firstReplay.expire() }
                    if phase != .inactive { Telemetry.shared.setForeground(phase == .active) }
                    if phase == .active && previous != phase {
                        Task {
                            await restoreSession()
                            await social.resumeInvitation()
                        }
                    }
                }
                .onChange(of: social.activeOwner) { previous, current in
                    if current != nil { social.firstReplay.close() }
                    if previous != nil && previous != current {
                        sharedPassport = nil
                        pendingPassport = nil
                        passportEventPending = false
                        QuizNotifications.shared.endSession()
                        PostVisitReminders.shared.reset()
                    }
                }
                .onChange(of: social.resolvingSession) { _, resolving in
                    if !resolving && social.activeOwner == nil {
                        QuizNotifications.shared.openQuiz = nil
                        // A locked Keychain or a failed restore is not a sign-out.
                        // Keep the owner's opt-in and queued stops for the next launch.
                        Task {
                            guard let api = social.api, await api.storageUnavailable == false,
                                  await api.currentUserID() == nil, social.activeOwner == nil,
                                  !social.isBusy else { return }
                            QuizNotifications.shared.endSession()
                            PostVisitReminders.shared.reset()
                        }
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: ASAuthorizationAppleIDProvider.credentialRevokedNotification)) { _ in
                    Task { await checkAppleAuthorization() }
                }
                .onChange(of: social.isBusy) { _, busy in
                    if !busy { Task { await social.resumeInvitation() } }
                }
                .onChange(of: pendingPassport?.id, initial: true) { _, _ in presentPendingPassport() }
                .onChange(of: launching) { _, _ in presentPendingPassport() }
                .onChange(of: social.activeOwner) { _, _ in presentPendingPassport() }
                .onChange(of: social.presentsInvitation) { _, _ in presentPendingPassport() }
                .fullScreenCover(item: $sharedPassport) { route in
                    if social.activeOwner != nil { SharedPassportView(route: route).id(route.id) }
                }
                .onOpenURL(perform: open)
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    if let url = activity.webpageURL { open(url) }
                }
        }
    }

    private func presentPendingPassport() {
        guard !launching, social.activeOwner != nil, !social.presentsInvitation,
              let route = pendingPassport else { return }
        sharedPassport = route
        pendingPassport = nil
    }

    private func open(_ url: URL) {
        #if DEBUG && targetEnvironment(simulator)
        if SocialUITestFixture.isActive, url.absoluteString == "worldniche-event://test-quiz-reminder" {
            QuizNotifications.shared.openQuiz = UUID()
            return
        }
        #endif
        switch AppLink(url) {
        case .passportEvent:
            guard !social.deletionPending, !social.presentsInvitation, QuizNotifications.shared.openQuiz == nil,
                  sharedPassport == nil, pendingPassport == nil else { return }
            passportEventPending = true
        case .sharedPassport(let route):
            passportEventPending = false
            pendingPassport = route
        case .invitation:
            passportEventPending = false
            Task { await social.openInvitation(url) }
        case nil:
            break
        }
    }

    private func signedIn(owner: UUID) -> some View {
        RootView(owner: owner, passportEventPending: $passportEventPending)
            .modifier(PostVisitLifecycle(social: social))
            .modifier(FriendInvitationPresentation(owner: owner))
            .onChange(of: social.initialPhotoPaths, initial: true) { _, _ in social.prefetchProfilePhotos() }
            .task(id: catalogRefreshID) {
                #if DEBUG && targetEnvironment(simulator)
                if SocialUITestFixture.isActive { return }
                #endif
                await factCatalog.refresh()
            }
            .refreshLiveContent { catalogRefreshID += 1 }
            .task(id: scenePhase) {
                guard scenePhase != .background, social.activeOwner == owner else { return }
                await social.quiz.refresh(api: social.api)
                await QuizNotifications.shared.synchronize()
            }
            .task(id: social.quiz.today?.day) { await QuizNotifications.shared.synchronize() }
            .task {
                while !Task.isCancelled && social.activeOwner == owner {
                    let tomorrow = QuizClock.calendar.startOfDay(for: Date()).addingTimeInterval(86400)
                    do { try await Task.sleep(for: .seconds(max(1, tomorrow.timeIntervalSinceNow))) } catch { return }
                    guard social.activeOwner == owner else { return }
                    await social.quiz.refresh(api: social.api)
                }
            }
            .task(id: journal.revision) {
                try? await Task.sleep(for: .milliseconds(750))
                if !Task.isCancelled && social.activeOwner == owner { await social.synchronizeExploration() }
            }
    }

    private func restoreSession() async {
        await social.refresh()
    }

    private func checkAppleAuthorization() async {
        guard let userID = social.appleUserID else { return }
        // A network failure leaves the saved session intact. Only a definitive
        // Apple revocation or missing credential requires a new sign-in.
        guard let state = try? await AppleSignInCoordinator.credentialState(forUserID: userID) else { return }
        if state == .revoked || state == .notFound {
            await social.invalidateAppleSession(userID: userID)
        }
    }
}

enum Palette {
    static let paper = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.09, green: 0.13, blue: 0.12, alpha: 1) : UIColor(red: 0.965, green: 0.957, blue: 0.925, alpha: 1) })
    static let card = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.13, green: 0.18, blue: 0.16, alpha: 1) : UIColor(red: 0.997, green: 0.991, blue: 0.969, alpha: 1) })
    static let pine = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.77, green: 0.86, blue: 0.76, alpha: 1) : UIColor(red: 0.13, green: 0.24, blue: 0.20, alpha: 1) })
    static let forest = Color(red: 0.13, green: 0.24, blue: 0.20)
    static let muted = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.65, green: 0.71, blue: 0.66, alpha: 1) : UIColor(red: 0.365, green: 0.42, blue: 0.365, alpha: 1) })
    static let clay = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.92, green: 0.54, blue: 0.39, alpha: 1) : UIColor(red: 0.655, green: 0.30, blue: 0.175, alpha: 1) })
    /// Clay behind white text or marks, the same in light and dark.
    static let clayFill = Color(red: 0.655, green: 0.30, blue: 0.175)
    static let line = pine.opacity(0.12)
}

extension View {
    /// Revalidate visible content on return, every 15 minutes, and at local midnight.
    func refreshLiveContent(perform action: @escaping () -> Void) -> some View {
        modifier(LiveRefreshModifier(action: action))
    }

    func scaledFont(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> some View {
        modifier(ScaledAppFont(size: size, weight: weight, design: design))
    }

    func editorialCard() -> some View {
        padding(22)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24).stroke(Palette.line, lineWidth: 0.7))
    }
}

private struct LiveRefreshModifier: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    let action: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { action() }
            }
            .task {
                while !Task.isCancelled {
                    let now = Date()
                    let midnight = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now)) ?? now.addingTimeInterval(900)
                    do { try await Task.sleep(for: .seconds(max(1, min(900, midnight.timeIntervalSince(now))))) }
                    catch { return }
                    guard !Task.isCancelled else { return }
                    if scenePhase == .active { action() }
                }
            }
    }
}

private struct ScaledAppFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    let weight: Font.Weight
    let design: Font.Design

    init(size: CGFloat, weight: Font.Weight, design: Font.Design) {
        _size = ScaledMetric(wrappedValue: max(11, size), relativeTo: size >= 28 ? .largeTitle : size >= 20 ? .title2 : size >= 14 ? .body : .caption)
        self.weight = weight
        self.design = design
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight, design: design))
    }
}

struct Eyebrow: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .scaledFont(size: 11, weight: .semibold, design: .monospaced)
            .tracking(2)
            .foregroundStyle(Palette.muted)
    }
}
