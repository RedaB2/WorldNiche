import SwiftUI

/// Keep one SceneKit view alive from the first frame through the first preview.
/// The root decides when an account is required. Only the welcome path plays
/// the complete sequence, and a tap can finish it early.
struct WorldOpening: View {
    let launching: Bool
    let showWelcome: Bool
    let finished: () -> Void
    @Environment(SocialStore.self) private var social
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var rendered = false
    @State private var minimumMet = false
    @State private var step = WelcomeStep.mark

    private enum Action { case wait, finish, assemble }

    private var action: Action {
        guard launching, !social.resolvingSession else { return .wait }
        if reduceMotion || voiceOver || typeSize.isAccessibilitySize || social.hasPendingInvitation
            || social.deletionPending || social.errorMessage != nil { return .finish }
        guard minimumMet else { return .wait }
        // The replay has its own welcome. Hand over from the opening globe.
        if social.offersFirstReplay { return .finish }
        return rendered && showWelcome ? .assemble : .finish
    }

    var body: some View {
        AccountGate(showWelcome: showWelcome, step: launching ? step : .complete, firstFrame: { rendered = true })
            .overlay {
                if launching && showWelcome && step < .dots {
                    Color.clear.contentShape(Rectangle()).onTapGesture(perform: finished)
                        .accessibilityHidden(true)
                        // Release the first preview tap as soon as its dots appear.
                        .transition(.identity)
                }
            }
            .task(id: launching && scene == .active ? rendered : nil) {
                guard launching, scene == .active, !minimumMet else { return }
                // Start the clock from the first visible frame. Do not hold
                // sign-in or a restored session if rendering is unavailable.
                do { try await Task.sleep(for: .milliseconds(rendered ? 800 : 2200)) }
                catch { return }
                minimumMet = true
            }
            .task(id: action) {
                switch action {
                case .wait: return
                case .finish: finished()
                case .assemble:
                    for cue in WelcomeStep.sequence {
                        do { try await Task.sleep(for: .milliseconds(cue.delay)) }
                        catch { return }
                        withAnimation(cue.motion) { step = cue.step }
                    }
                    // Keep the final bounce separate from the app transition.
                    do { try await Task.sleep(for: .milliseconds(640)) }
                    catch { return }
                    finished()
                }
            }
            .onChange(of: scene) { _, phase in
                if launching, phase == .background, step != .mark { finished() }
            }
    }
}

enum WelcomeStep: Int, Comparable {
    case mark, tuck, place, heading, caption, dots, apple, privacy, license, support, complete

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    /// Milliseconds since the preceding cue. Overlap the landings so the
    /// button is usable before the last link finishes settling.
    static let sequence: [(step: Self, delay: Int, motion: Animation)] = [
        (.tuck,       0, .easeInOut(duration: 0.62)),
        (.place,    580, .spring(duration: 1.05, bounce: 0.15)),
        (.heading,  690, .spring(duration: 0.67, bounce: 0.32)),
        (.caption,  290, .spring(duration: 0.62, bounce: 0.21)),
        (.dots,     310, .spring(duration: 0.54, bounce: 0.4)),
        (.apple,    320, .spring(duration: 0.66, bounce: 0.28)),
        (.privacy,  370, .spring(duration: 0.55, bounce: 0.34)),
        (.license,  220, .spring(duration: 0.55, bounce: 0.34)),
        (.support,  220, .spring(duration: 0.55, bounce: 0.34)),
        (.complete, 320, .spring(duration: 0.72, bounce: 0.26))
    ]
}

extension View {
    func welcomeArrival(_ arrived: Bool, fromY: CGFloat = -22) -> some View {
        opacity(arrived ? 1 : 0)
            .scaleEffect(arrived ? 1 : 0.92)
            .offset(y: arrived ? 0 : fromY)
            .allowsHitTesting(arrived)
            .accessibilityHidden(!arrived)
    }
}

/// These examples are local illustrations. No account content is loaded here.
struct WelcomeArtwork: View {
    let wide: Bool
    let compact: Bool
    let stage: CGSize
    let step: WelcomeStep
    let firstFrame: () -> Void
    @State private var page = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let stories = [
        ("Where next?", "Spin the globe for a trip inspired by your favorite places."),
        ("Fill your Passport", "Turn trips from your photos into stamps. See where friends have been."),
        ("Hang up your travels", "Give each country its stars and keep the ones you love on the top string.")
    ]

    var body: some View {
        let centered = step < .place
        let behind = step == .tuck
        let height: CGFloat = compact ? 166 : wide ? 222 : 246
        let markSize = min(286, stage.width * 0.65, stage.height * 0.54)
        let middle = CGPoint(x: stage.width / 2, y: stage.height / 2 - 32)
        VStack(spacing: compact ? 10 : 18) {
            Text("WorldNiche")
                .scaledFont(size: 40, weight: .medium, design: .serif)
                .tracking(-1.2).lineLimit(1).minimumScaleFactor(0.55)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("welcomeBrand")
                // Slip the wordmark behind the sphere before it reappears
                // above. The measured destination also works in two columns.
                .visualEffect { view, geometry in
                    let frame = geometry.frame(in: .named("welcomeStage"))
                    let below = markSize / (2 * GlobeViewport.initialScale) + 36
                    return view.scaleEffect(behind ? 0.48 : 1)
                        .offset(x: centered ? middle.x - frame.midX : 0,
                                y: centered ? middle.y + (behind ? 0 : below) - frame.midY : 0)
                }
            TabView(selection: $page) {
                WorldGlobeView(countries: CountryRepository.countries, selectedCountry: nil,
                               spinToken: 0, allowsCountrySelection: false, mode: .opening, firstFrame: firstFrame, onSelect: { _ in })
                    .allowsHitTesting(false).padding(5).tag(0)
                samplePassport.tag(1)
                sampleJournal.tag(2)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: height)
            .visualEffect { view, geometry in
                let frame = geometry.frame(in: .named("welcomeStage"))
                return view.scaleEffect(centered ? markSize / (height - 10) : 1)
                    .offset(x: centered ? middle.x - frame.midX : 0,
                            y: centered ? middle.y - frame.midY : 0)
            }
            .zIndex(1)
            .allowsHitTesting(step >= .dots)
            .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text(stories[page].0).font(.title2.bold()).accessibilityIdentifier("welcomeTitle")
                    .welcomeArrival(step >= .heading, fromY: -38)
                Text(stories[page].1).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 316)
                    .welcomeArrival(step >= .caption)
            }
            .frame(minHeight: 88, alignment: .top)
            Button {
                withAnimation(reduceMotion ? nil : .snappy) { page = (page + 1) % stories.count }
            } label: {
                HStack(spacing: 7) {
                    ForEach(stories.indices, id: \.self) { index in
                        Capsule().fill(page == index ? Palette.pine : Palette.pine.opacity(0.22))
                            .frame(width: page == index ? 24 : 7, height: 7)
                    }
                }.frame(width: 120, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("Next preview")
            .accessibilityValue("\(page + 1) of \(stories.count)")
            .accessibilityIdentifier("welcomeNext")
            .padding(.vertical, -10)
            .welcomeArrival(step >= .dots, fromY: -16)
        }
    }

    private var samplePassport: some View {
        VStack(spacing: 10) {
            HStack {
                Image("AppLogo").renderingMode(.template).resizable().scaledToFit().frame(width: 24)
                Text("PASSPORT").font(.system(size: 13, weight: .semibold, design: .monospaced)).tracking(3)
                Spacer()
                Image(systemName: "airplane")
            }
            PassportMap(countries: ["MA", "BR", "JP", "GR", "CA"].compactMap { CountryRepository.country(id: $0) })
        }
        .foregroundStyle(PassportMap.gold).padding(16).frame(maxWidth: compact ? 240 : 300)
        .background(Palette.forest, in: RoundedRectangle(cornerRadius: 20))
        .rotationEffect(.degrees(-5))
    }

    private var sampleJournal: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let stamp = min(width * 0.26, geometry.size.height * 0.48)
            let drop = (geometry.size.height - stamp * 128 / 108) / 2
            let pins = [CGPoint(x: width * 0.18, y: drop - 5),
                        CGPoint(x: width * 0.5, y: drop + 9),
                        CGPoint(x: width * 0.82, y: drop - 5)]
            ZStack(alignment: .topLeading) {
                StarLevel(stars: 5, size: 14)
                    .dynamicTypeSize(.medium)
                    .frame(width: width)
                    .offset(y: drop - 34)
                StringPath(points: [CGPoint(x: 0, y: drop - 22)] + pins + [CGPoint(x: width, y: drop - 22)])
                    .stroke(Twine.onPaper, lineWidth: 2)
                ForEach(Array(["JP", "MA", "IT"].enumerated()), id: \.offset) { index, code in
                    if let country = CountryRepository.country(id: code) {
                        StampFace(country: country, index: index, width: stamp, date: "", isSelected: false, isLoose: false)
                            .rotationEffect(.degrees([-9.0, 3.0, 8.0][index]), anchor: .top)
                            .offset(x: pins[index].x - stamp / 2, y: pins[index].y + 5)
                    }
                }
            }
        }
        .frame(maxWidth: 356)
    }
}
