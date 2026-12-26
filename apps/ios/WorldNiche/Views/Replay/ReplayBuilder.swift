import SwiftUI

/// Searches the photo library, or takes saved visits, and prepares a replay.
/// Its progress drives the opening animation.
@MainActor @Observable
final class ReplayBuilder {
    enum Stage: Equatable { case idle, asking, building, playing, denied, restricted, empty, failed }

    /// Long enough to follow, even when the work takes no time at all.
    static let shortest = 3.4

    private(set) var stage = Stage.idle
    private(set) var found = ReplayTrips()
    private(set) var show: ReplayShow?
    private(set) var painter: ReplayPainter?
    private(set) var world: ReplayWorld?
    private(set) var falling: [CGImage] = []
    private(set) var started = Date.now
    private(set) var limited = false
    private(set) var checked = 0
    private(set) var total = 0
    private var headline = ""
    private var detail = ""
    /// Where the globe was when the opening began.
    private(set) var longitude = 18.0
    @ObservationIgnored private var work: Task<Void, Never>?
    /// A search that was stopped may still report progress for a moment.
    @ObservationIgnored private var run = 0
    @ObservationIgnored private var pictures: [UUID: CGImage] = [:]

    #if DEBUG && targetEnvironment(simulator)
    @ObservationIgnored private let fixture = PhotoImportFixture.make()
    #endif

    private var access: PhotoCountryAccess {
        #if DEBUG && targetEnvironment(simulator)
        if let fixture { return fixture.access }
        #endif
        return PhotoCountryLibrary.access
    }

    func loadWorld() async { world = await ReplayShow.world() }

    func cancel() {
        work?.cancel()
        work = nil
        if stage == .building || stage == .asking { stage = .idle }
    }

    /// What the opening says at a moment. The counter always finishes on the real total.
    func words(at time: Double) -> (String, String) {
        if !headline.isEmpty { return (headline, detail) }
        guard total > 0 else { return ("Looking back", "Opening your photos") }
        let shown = min(Double(checked), Double(total) * ReplayStory.part(time, 0.4, 2.2))
        return (Int(shown).formatted(), total == 1 ? "photo checked for places" : "photos checked for places")
    }

    // MARK: From photos

    func searchPhotos(from longitude: Double, keeping saved: [ReplayTrip]) {
        guard stage != .building, stage != .asking else { return }
        self.longitude = longitude
        work?.cancel()
        work = Task { [weak self] in
            // Skipping can come before this has even started.
            guard let self, !Task.isCancelled else { return }
            var permission = access
            if permission == .undecided {
                stage = .asking
                permission = await PhotoCountryLibrary.requestAccess()
                guard !Task.isCancelled else { return }
            }
            switch permission {
            case .undecided: stage = .idle; return
            case .denied: stage = .denied; return
            case .restricted: stage = .restricted; return
            case .limited, .full: break
            }
            limited = permission == .limited
            pictures.removeAll()
            falling.removeAll()
            begin()
            do {
                let report = try await scan()
                try Task.checkCancellation()
                let result = await ReplayTrips.search(report, keeping: saved)
                try Task.checkCancellation()
                found = result.choices
                guard !result.selected.isEmpty else {
                    try await hold(1.8)
                    stage = .empty
                    return
                }
                try await prepare(result.selected)
            } catch {
                if !Task.isCancelled { stage = access == .denied ? .denied : .failed }
            }
        }
    }

    func chooseMore(from presenter: UIViewController) async {
        #if DEBUG && targetEnvironment(simulator)
        if let fixture { fixture.manageSelection(); return }
        #endif
        guard access == .limited else { return }
        await SystemPhotoLibrary().chooseMore(from: presenter)
    }

    private func scan() async throws -> PhotoCountryReport {
        let run = self.run
        let progress: @Sendable (Int, Int) -> Void = { [weak self] count, total in
            Task { @MainActor in
                guard let self, self.stage == .building, self.run == run else { return }
                self.checked = max(self.checked, count)
                self.total = total
            }
        }
        #if DEBUG && targetEnvironment(simulator)
        if let fixture {
            falling = (0..<8).compactMap(PhotoImportFixture.picture)
            return try await fixture.scan(excluding: [], progress: progress)
        }
        #endif
        // Two stays in one country are only told apart by a long gap, so a
        // resident's holiday photos don't become a trip every month.
        async let report = PhotoCountryLibrary.scan(excluding: [], gap: 90, progress: progress)
        async let recent = ReplayPhotos.recent()
        let pictures = await recent
        try Task.checkCancellation()
        falling = pictures
        return try await report
    }

    // MARK: From the Journal

    func replay(_ visits: [TravelVisit], photos: TravelPhotoStore) {
        work?.cancel()
        work = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            begin()
            let trips = visits.map(ReplayTrip.init)
            headline = "Packing your trips"
            detail = trips.count == 1 ? "1 trip from your Journal" : "\(trips.count) trips from your Journal"
            let loaded = await ReplayShow.world()
            guard !Task.isCancelled else { return }
            guard let world = loaded else { stage = .failed; return }
            // A photo someone chose for a visit always comes first.
            var chosen = [UUID: CGImage]()
            for trip in ReplayShow.featured(trips, in: world) {
                guard let item = photos.items(for: trip.id).first, let data = await photos.thumbnail(for: item.id),
                      let image = UIImage(data: data).flatMap(ReplayPhotos.upright) else { continue }
                chosen[trip.id] = image
            }
            guard !Task.isCancelled else { return }
            pictures = chosen
            falling = Array(pictures.values.prefix(12))
            do { try await prepare(trips) } catch { if !Task.isCancelled { stage = .failed } }
        }
    }

    // MARK: Both

    private func begin() {
        run += 1
        checked = 0
        total = 0
        headline = ""
        detail = ""
        started = .now
        stage = .building
    }

    /// Change the list and play it from the start. Photos already chosen stay.
    func change(to trips: [ReplayTrip]) {
        work?.cancel()
        work = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            begin()
            headline = "Packing your trips"
            detail = trips.count == 1 ? "1 trip" : "\(trips.count) trips"
            do { try await prepare(trips) } catch { if !Task.isCancelled { stage = .failed } }
        }
    }

    private func prepare(_ trips: [ReplayTrip]) async throws {
        let loaded = await ReplayShow.world()
        try Task.checkCancellation()
        guard let world = loaded else { throw CocoaError(.fileReadCorruptFile) }
        self.world = world
        let wanted = ReplayShow.featured(trips, in: world).filter { pictures[$0.id] == nil }
        #if DEBUG && targetEnvironment(simulator)
        if fixture != nil {
            for (index, trip) in wanted.enumerated() { pictures[trip.id] = PhotoImportFixture.picture(index) }
        } else { try await add(wanted) }
        #else
        try await add(wanted)
        #endif
        guard let show = ReplayShow(trips, world: world, photos: pictures) else { throw CocoaError(.fileReadCorruptFile) }
        if headline.isEmpty {
            try await hold(2.2)
            let count = trips.count { !$0.isHome }
            headline = count == 1 ? "1 trip found" : "\(count.formatted()) trips found"
            detail = show.painter(.full)?.story.years ?? ""
            try await Task.sleep(for: .seconds(1.2))
        }
        try await hold(Self.shortest)
        self.show = show
        // Take over from wherever the globe has turned to.
        painter = show.painter(.full, from: ReplayPainter.longitude(at: Date.now.timeIntervalSince(started), from: longitude))
        stage = painter == nil ? .failed : .playing
    }

    private func add(_ trips: [ReplayTrip]) async throws {
        let new = await ReplayPhotos.pictures(for: trips)
        try Task.checkCancellation()
        pictures.merge(new) { old, _ in old }
    }

    private func hold(_ seconds: Double) async throws {
        let left = seconds - Date.now.timeIntervalSince(started)
        if left > 0 { try await Task.sleep(for: .seconds(left)) }
        try Task.checkCancellation()
    }
}

/// The opening, while a replay is being built.
struct ReplayBuildingView: View {
    let builder: ReplayBuilder
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 0.25 : nil)) { timeline in
            let time = max(0, timeline.date.timeIntervalSince(builder.started)), words = builder.words(at: time)
            Canvas(opaque: true) { graphics, size in
                guard let world = builder.world else { return }
                graphics.withCGContext { context in
                    ReplayPainter.building(reduceMotion ? min(time, 3) : time, from: builder.longitude, world: world,
                                           falling: reduceMotion ? [] : builder.falling, title: words.0, detail: words.1, in: context, size: size)
                }
            }
        }
        .ignoresSafeArea()
        .background(Color(cgColor: ReplayPainter.dark).ignoresSafeArea())
        .accessibilityElement()
        .accessibilityLabel("Building your replay")
        .accessibilityAddTraits(.updatesFrequently)
        .accessibilityIdentifier("replayBuilding")
    }
}
