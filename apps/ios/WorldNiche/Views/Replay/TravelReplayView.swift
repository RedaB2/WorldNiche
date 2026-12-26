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
                GeometryReader { geometry in
                    ScrollView {
                        VStack(spacing: 20) {
                            Image(systemName: "globe").font(.system(size: 44, weight: .light))
                                .foregroundStyle(Color(cgColor: ReplayPainter.gold)).accessibilityHidden(true)
                            Text("Couldn’t build your replay").scaledFont(size: 33, design: .serif)
                                .foregroundStyle(.white).accessibilityAddTraits(.isHeader)
                            Button.haptic("Try again", action: build).buttonStyle(ReplayGoldButton())
                        }
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 380).padding(.horizontal, 28).padding(.vertical, 20)
                        .frame(maxWidth: .infinity, minHeight: max(0, geometry.size.height - 56))
                    }
                    .scrollBounceBehavior(.basedOnSize).padding(.top, 56)
                }
            default: ReplayBuildingView(builder: builder)
            }
        }
        .overlay(alignment: .top) {
            HStack {
                if builder.stage == .playing { ReplaySoundButton() }
                Spacer()
                if builder.stage == .playing, clock?.ended == false {
                    Button.haptic("Skip") { if let clock { clock.seek(clock.story.finale) } }
                        .buttonStyle(ReplayPill(dark: true)).accessibilityIdentifier("replaySkipAhead")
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
                }
                .menuStyle(.button).buttonStyle(ReplayPill(dark: true))
                .accessibilityIdentifier("replayPeriod")
                Button.haptic { clock?.seek(0) } label: { Label("Watch again", systemImage: "arrow.counterclockwise") }
                    .buttonStyle(ReplayPill(dark: true)).accessibilityIdentifier("replayAgain")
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
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("niche.replay.sound") private var sound = true
    @State private var photos = true
    @State private var progress: Double?
    @State private var file: SharedVideo?
    @State private var failed = false
    @State private var work: Task<Void, Never>?
    @State private var started = Date.now

    private struct SharedVideo: Identifiable { let url: URL; var id: URL { url } }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                let wide = geometry.size.width > 600 && !typeSize.isAccessibilitySize
                let layout = wide ? AnyLayout(HStackLayout(spacing: 24)) : AnyLayout(VStackLayout(spacing: 18))
                ScrollView {
                    layout {
                        preview
                            .frame(height: max(180, min(540, geometry.size.height * (wide ? 0.9 : 0.55))))
                        review
                    }
                    .padding(.horizontal, 20).padding(.vertical, 14)
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { exportButton }
            .foregroundStyle(Palette.pine).background(Palette.paper)
            .navigationTitle("Your video").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button(sound ? "Remove sound" : "Add sound", systemImage: sound ? "speaker.wave.2" : "speaker.slash") { sound.toggle() }
                        .disabled(progress != nil).accessibilityIdentifier("replayShareSound")
                }
            }
        }
        .alert("Couldn’t make the video", isPresented: $failed) { Button("OK", role: .cancel) {} } message: {
            Text("Check that this device has free space, then try again.")
        }
        .sheet(item: $file) { ReplayActivitySheet(url: $0.url) }
        .onDisappear { work?.cancel() }
    }

    private var painter: ReplayPainter? {
        var painter = show.share
        painter?.showsPhotos = photos
        return painter
    }

    private var contents: ReplayVideoContents? {
        guard let painter else { return nil }
        return ReplayVideoContents(story: painter.story, names: painter.names, photos: Set(painter.art.photos.keys))
    }

    @ViewBuilder private var review: some View {
        if let contents {
            VStack(alignment: .leading, spacing: 14) {
                if contents.stops.contains(where: \.photo) {
                    Toggle("Show my photos", isOn: $photos).font(.body.weight(.medium))
                        .tint(Palette.forest).disabled(progress != nil).accessibilityIdentifier("replaySharePhotos")
                    Divider()
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text([contents.years, photos ? contents.photoCount : "No photos"].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.subheadline.weight(.medium)).foregroundStyle(Palette.clay)
                    ForEach(contents.stops) { stop in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(stop.place).font(.body.weight(.medium))
                                Text(stop.date).font(.subheadline).foregroundStyle(Palette.muted)
                            }
                            Spacer(minLength: 0)
                            if photos, let image = show.art.photos[stop.id] {
                                Image(decorative: image, scale: 1).resizable().scaledToFill()
                                    .frame(width: 56, height: 44).clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }
                    if !contents.otherCountries.isEmpty {
                        Text(contents.globe).font(.footnote).foregroundStyle(Palette.muted)
                    }
                }
                .accessibilityHidden(true)
            }
            .fixedSize(horizontal: false, vertical: true)
            .editorialCard().frame(maxWidth: 440)
        }
    }

    private var exportButton: some View {
        Button.haptic(action: export) {
            Group {
                if let progress {
                    VStack(spacing: 6) {
                        Text("Making your video")
                        ProgressView(value: progress).tint(.white).frame(maxWidth: 160)
                    }
                } else { Label("Share video", systemImage: "square.and.arrow.up") }
            }
            .font(.headline).multilineTextAlignment(.center).padding(.horizontal, 20).padding(.vertical, 8)
            .frame(maxWidth: 420, minHeight: 54)
            .foregroundStyle(.white).background(Palette.forest, in: Capsule())
        }
        .buttonStyle(.plain).disabled(progress != nil)
        .accessibilityIdentifier("replayExport")
        .padding(.horizontal, 20).padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(Palette.paper)
    }

    @ViewBuilder private var preview: some View {
        if let painter = painter {
            // With less motion, every stop is still shown, one picture at a time.
            let stills = painter.story.stops.map { min($0.leaves - 0.25, $0.arrives + 1) } + [painter.story.duration]
            TimelineView(.animation(minimumInterval: reduceMotion ? 0.5 : 1 / 30, paused: progress != nil)) { timeline in
                let length = painter.story.duration + 1
                let time = reduceMotion ? stills[Int(max(0, timeline.date.timeIntervalSince(started)) / 2.5) % stills.count] : min(painter.story.duration, timeline.date.timeIntervalSince(started).truncatingRemainder(dividingBy: length))
                Canvas(opaque: true) { graphics, size in
                    graphics.withCGContext { painter.draw(time, spin: painter.drift(time), twinkle: reduceMotion ? 0 : time, in: $0, size: size) }
                }
            }
            .aspectRatio(9 / 16, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 22))
            .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
            .accessibilityElement()
            .accessibilityLabel("Preview of your video. " + description(of: painter))
            .accessibilityIdentifier("replaySharePreview")
        }
    }

    private func description(of painter: ReplayPainter) -> String {
        let images = painter.showsPhotos ? Set(painter.art.photos.keys) : []
        return ReplayVideoContents(story: painter.story, names: painter.names, photos: images).summary
    }

    private func export() {
        guard progress == nil, let owner = social.activeOwner, let painter = painter else { return }
        let url = social.replayVideoURL
        progress = 0
        work = Task {
            defer { progress = nil }
            do {
                try await ReplayVideo.render(painter, to: url, sound: sound) { value in Task { @MainActor in if progress != nil { progress = value } } }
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
