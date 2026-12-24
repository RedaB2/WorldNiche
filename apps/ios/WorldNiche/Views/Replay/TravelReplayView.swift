import SwiftUI

/// Any year, or everything, for someone who already has a Journal.
struct TravelReplayView: View {
    @State var year: Int?
    /// Someone who has just watched it can go straight to the end and share.
    var finished = false
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.scenePhase) private var scene
    @State private var builder = ReplayBuilder()
    @State private var clock: ReplayClock?
    @State private var workspace: UUID?
    @State private var sharing: ReplayShow?

    private var summary: PassportSummary { PassportSummary(social.travel.visits, year: year) }

    var body: some View {
        ZStack {
            Color(cgColor: ReplayPainter.dark).ignoresSafeArea()
            switch builder.stage {
            case .playing:
                if let painter = builder.painter, let clock {
                    ReplayPlayer(painter: painter, clock: clock) { ending }
                }
            case .failed, .denied, .restricted, .empty:
                ContentUnavailableView {
                    Label("Couldn’t build your replay", systemImage: "globe")
                } actions: { Button("Try again", action: build) }
                .foregroundStyle(.white)
            default: ReplayBuildingView(builder: builder)
            }
        }
        .overlay(alignment: .top) {
            HStack {
                if builder.stage == .playing { ReplaySoundButton() }
                Spacer()
                if builder.stage == .playing, clock?.ended == false {
                    Button.haptic("Skip") { if let clock { clock.seek(clock.story.finale) } }
                        .modifier(ReplayPill(dark: true)).accessibilityIdentifier("replaySkipAhead")
                }
                ReplayIcon("Close replay", symbol: "xmark") { dismiss() }.accessibilityIdentifier("replayClose")
            }
            .padding(.horizontal, 16).padding(.top, 12)
        }
        .statusBarHidden()
        .task {
            guard workspace == nil else { return }
            workspace = social.travel.workspaceID
            await builder.loadWorld()
            build()
        }
        .onChange(of: builder.stage) { _, stage in
            if stage == .playing, let story = builder.painter?.story { clock = ReplayClock(story, still: finished && year == nil || reduceMotion || voiceOver) }
        }
        .onChange(of: social.travel.workspaceID) { dismiss() }
        .onChange(of: scene) { _, phase in
            if phase == .active, builder.stage == .idle, workspace != nil { build() }
            if phase == .background { builder.cancel() }
        }
        .onDisappear { builder.cancel() }
        .sheet(item: $sharing) { ReplayShareView(show: $0) }
    }

    private func build() {
        let visits = summary.visits
        guard !visits.isEmpty else { dismiss(); return }
        clock = nil
        builder.replay(visits, photos: social.travel.photos)
    }

    private var ending: some View {
        VStack(spacing: 10) {
            Button.haptic { sharing = builder.show } label: {
                Label("Share video", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(ReplayGoldButton()).accessibilityIdentifier("replayShare")
            HStack(spacing: 14) {
                Menu {
                    Picker("Period", selection: Binding(get: { summary.year }, set: { year = $0; build() })) {
                        Text("All time").tag(Int?.none)
                        ForEach(summary.years, id: \.self) { Text(String($0)).tag(Int?.some($0)) }
                    }
                } label: {
                    HStack { Text(summary.year.map(String.init) ?? "All time"); Image(systemName: "chevron.down").font(.caption2) }
                        .modifier(ReplayPill(dark: true))
                }
                .accessibilityIdentifier("replayPeriod")
                Button.haptic { clock?.seek(0) } label: { Label("Watch again", systemImage: "arrow.counterclockwise") }
                    .modifier(ReplayPill(dark: true)).accessibilityIdentifier("replayAgain")
            }
        }
        .foregroundStyle(.white)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

/// See the exact video before it leaves the app.
struct ReplayShareView: View {
    let show: ReplayShow
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var photos = true
    @State private var progress: Double?
    @State private var file: SharedVideo?
    @State private var failed = false
    @State private var work: Task<Void, Never>?
    @State private var started = Date.now

    private struct SharedVideo: Identifiable { let url: URL; var id: URL { url } }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                preview
                if !show.art.photos.isEmpty {
                    Toggle("Show my photos", isOn: $photos).font(.body.weight(.medium))
                        .tint(Palette.forest).frame(maxWidth: 360)
                        .disabled(progress != nil).accessibilityIdentifier("replaySharePhotos")
                }
                Button.haptic(action: export) {
                    Group {
                        if let progress {
                            HStack(spacing: 12) {
                                ProgressView(value: progress).tint(.white).frame(width: 120)
                                Text("Making your video").monospacedDigit()
                            }
                        } else { Label("Share video", systemImage: "square.and.arrow.up") }
                    }
                    .font(.headline).frame(maxWidth: 420, minHeight: 54)
                    .foregroundStyle(.white).background(Palette.forest, in: Capsule())
                }
                // Keep the progress readable. A second tap does nothing.
                .buttonStyle(.plain).allowsHitTesting(progress == nil)
                .accessibilityIdentifier("replayExport")
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(Palette.pine).background(Palette.paper)
            .navigationTitle("Your video").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .alert("Couldn’t make the video", isPresented: $failed) { Button("OK", role: .cancel) {} } message: {
            Text("Check that this device has free space, then try again.")
        }
        .sheet(item: $file) { ReplayActivitySheet(url: $0.url) }
        .onDisappear { work?.cancel() }
    }

    @ViewBuilder private var preview: some View {
        if let painter = show.painter(.share, photos: photos) {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || progress != nil)) { timeline in
                let length = painter.story.duration + 1
                let time = reduceMotion ? painter.story.duration : min(painter.story.duration, timeline.date.timeIntervalSince(started).truncatingRemainder(dividingBy: length))
                Canvas(opaque: true) { graphics, size in
                    graphics.withCGContext { painter.draw(time, spin: painter.drift(time), twinkle: time, in: $0, size: size) }
                }
            }
            .aspectRatio(9 / 16, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 22))
            .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
            .accessibilityElement().accessibilityLabel("Preview of your video").accessibilityIdentifier("replaySharePreview")
        }
    }

    private func export() {
        guard progress == nil, let owner = social.activeOwner, let painter = show.painter(.share, photos: photos) else { return }
        let url = social.replayVideoURL
        progress = 0
        work = Task {
            defer { progress = nil }
            do {
                try await ReplayVideo.render(painter, to: url) { value in Task { @MainActor in if progress != nil { progress = value } } }
                guard !Task.isCancelled, social.activeOwner == owner else { return }
                file = SharedVideo(url: url)
            } catch { if !Task.isCancelled { failed = true } }
        }
    }
}

private struct ReplayActivitySheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
