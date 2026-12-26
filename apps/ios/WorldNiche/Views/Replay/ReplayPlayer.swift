import AVFoundation
import SwiftUI

@MainActor @Observable
final class ReplayClock {
    private(set) var story: ReplayStory
    private var anchor = Date.now
    private var base = 0.0
    private var suspended = false
    #if DEBUG && targetEnvironment(simulator)
    private static let holdForSkip = ProcessInfo.processInfo.arguments.contains("-worldniche-replay-hold-for-skip")
    #endif

    var paused: Bool {
        #if DEBUG && targetEnvironment(simulator)
        // Keep the controls available across slow UI queries, including after Watch again.
        // Only a seek to the finale should let the ending play in this test.
        if Self.holdForSkip && base < story.finale { return true }
        #endif
        return suspended
    }

    /// Counts every jump, so cues can start again from the right moment.
    private(set) var run = 0
    private(set) var ended = false
    var dragged = ReplayPainter.Spin()

    init(_ story: ReplayStory, still: Bool) {
        self.story = story
        if still { base = story.duration; ended = true }
    }

    func time(at date: Date = .now) -> Double { paused ? base : base + max(0, date.timeIntervalSince(anchor)) }

    func seek(_ time: Double) {
        base = time
        anchor = .now
        ended = time >= story.finale + 0.7
        dragged = .init()
        run += 1
    }

    func pause(_ value: Bool) {
        guard value != suspended else { return }
        base = time()
        anchor = .now
        suspended = value
        run += 1
    }

    fileprivate func finish() { ended = true }
}

/// Plays a story full screen. `ending` holds the buttons under the totals.
struct ReplayPlayer<Ending: View>: View {
    let painter: ReplayPainter
    let clock: ReplayClock
    @ViewBuilder let ending: () -> Ending
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scene
    @AppStorage("niche.replay.sound") private var sound = true
    @State private var player: AVAudioPlayer?
    @State private var beat = 0
    @State private var touch: Date?
    @GestureState private var holding = false
    @State private var dragStart = ReplayPainter.Spin()

    var body: some View {
        GeometryReader { geometry in
            let safe = geometry.safeAreaInsets
            let layout = ReplayLayout(CGSize(width: geometry.size.width + safe.leading + safe.trailing,
                                             height: geometry.size.height + safe.top + safe.bottom))
            ZStack(alignment: .topLeading) {
                TimelineView(.animation(paused: clock.paused || scene == .background)) { timeline in
                    let time = clock.time(at: timeline.date)
                    Canvas(opaque: true) { graphics, size in
                        graphics.withCGContext { context in
                            var spin = reduceMotion ? ReplayPainter.Spin() : painter.drift(time)
                            spin.longitude += clock.dragged.longitude
                            spin.latitude += clock.dragged.latitude
                            painter.draw(time, spin: spin, twinkle: reduceMotion ? 0 : time, in: context, size: size)
                        }
                    }
                }
                .contentShape(Rectangle())
                .gesture(touches(layout))
                .accessibilityElement()
                .accessibilityLabel(summary)
                .accessibilityIdentifier("replayStage")
                .accessibilityAdjustableAction { direction in
                    clock.seek(clock.story.jump(from: clock.time(), forward: direction == .increment))
                }
                if clock.ended {
                    // The canvas is full bleed. Keep real controls clear of the
                    // home indicator, even with a long sign-in error or in landscape.
                    let actions = layout.actions.intersection(CGRect(origin: CGPoint(x: safe.leading, y: safe.top), size: geometry.size))
                    if !actions.isEmpty {
                        ScrollView {
                            ending().fixedSize(horizontal: false, vertical: true)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .frame(width: actions.width, height: actions.height, alignment: .top)
                        .offset(x: actions.minX, y: actions.minY)
                        .transition(.opacity)
                    }
                }
            }
            .frame(width: layout.size.width, height: layout.size.height)
            .offset(x: -safe.leading, y: -safe.top)
        }
        .animation(.easeOut(duration: 0.35), value: clock.ended)
        .sensoryFeedback(.impact(weight: .heavy), trigger: beat)
        .task(id: cueID) { await follow() }
        .task {
            let story = painter.story
            let data = await Task.detached(priority: .userInitiated) { ReplaySound(story).wave }.value
            guard !Task.isCancelled else { return }
            // Mix with music that is already playing, and stay quiet in Silent mode.
            try? AVAudioSession.sharedInstance().setCategory(.ambient)
            player = try? AVAudioPlayer(data: data)
            player?.prepareToPlay()
            hear()
        }
        .onChange(of: cueID) { hear() }
        // A call, a fold or leaving the app can end a touch without telling the gesture.
        .onChange(of: holding) { _, held in if !held { release() } }
        .onChange(of: scene) { _, phase in
            // Come back to the same moment, not to one that passed unseen.
            if phase != .active { clock.pause(true) } else if !holding { release() }
        }
        .onDisappear { player?.stop() }
    }

    private struct Cue: Hashable { let run: Int, paused: Bool, sound: Bool, active: Bool }
    private var cueID: Cue { Cue(run: clock.run, paused: clock.paused, sound: sound, active: scene == .active) }

    private var summary: String {
        let story = painter.story
        let trips = story.tripCount == 1 ? "1 trip" : "\(story.tripCount) trips"
        let countries = story.countries == 1 ? "1 country" : "\(story.countries) countries"
        return "Your travel replay. \(trips) to \(countries). \(story.years)"
    }

    private func hear() {
        guard let player else { return }
        let time = clock.time()
        guard sound, !clock.paused, scene == .active, time < player.duration - 0.05 else { player.pause(); return }
        player.currentTime = time
        player.play()
    }

    /// Haptics and the ending follow the clock, not the frame rate.
    private func follow() async {
        guard !clock.paused, scene == .active else { return }
        var cues = clock.story.stops.flatMap { stop in
            [stop.arrives + ReplayPainter.hit] + (stop.visit > 1 ? [stop.arrives + ReplayPainter.hit + 0.42] : [])
        }.filter { $0 > clock.time() }
        cues.append(clock.story.finale + 0.7)
        for (index, cue) in cues.enumerated() {
            let wait = cue - clock.time()
            if wait > 0 { do { try await Task.sleep(for: .seconds(wait)) } catch { return } }
            if index == cues.count - 1 { clock.finish() } else { beat += 1 }
        }
    }

    private func release() {
        touch = nil
        clock.pause(false)
    }

    /// Tap the right side for the next trip and the left for the one before.
    /// Hold to pause. Once the story is over, drag to turn the globe.
    private func touches(_ layout: ReplayLayout) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($holding) { _, held, _ in held = true }
            .onChanged { value in
                if touch == nil {
                    touch = .now
                    dragStart = clock.dragged
                    if !clock.ended { clock.pause(true) }
                }
                guard clock.ended else { return }
                clock.dragged.longitude = dragStart.longitude - value.translation.width * 0.4
                clock.dragged.latitude = min(60, max(-60, dragStart.latitude + value.translation.height * 0.3))
            }
            .onEnded { value in
                let quick = touch.map { Date.now.timeIntervalSince($0) < 0.3 } ?? false
                release()
                guard quick, !clock.ended, hypot(value.translation.width, value.translation.height) < 12 else { return }
                clock.seek(clock.story.jump(from: clock.time(), forward: value.startLocation.x > layout.size.width * 0.3))
            }
    }
}

struct ReplaySoundButton: View {
    @AppStorage("niche.replay.sound") private var sound = true

    var body: some View {
        ReplayIcon(sound ? "Mute" : "Turn sound on", symbol: sound ? "speaker.wave.2" : "speaker.slash") { sound.toggle() }
            .accessibilityIdentifier("replaySound")
    }
}

struct ReplayIcon: View {
    let title: String
    let symbol: String
    let action: () -> Void

    init(_ title: String, symbol: String, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.action = action
    }

    var body: some View {
        Button.haptic(action: action) {
            // The replay underneath takes any touch these buttons don't claim.
            Image(systemName: symbol).font(.system(size: 17, weight: .medium)).frame(width: 44, height: 44)
                .foregroundStyle(.white)
                .background(.black.opacity(0.22), in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// The gold button used once a replay is over.
struct ReplayGoldButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16).padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(Palette.forest)
            .background(Color(cgColor: ReplayPainter.gold), in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}
