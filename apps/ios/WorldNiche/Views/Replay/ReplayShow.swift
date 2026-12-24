import SwiftUI

/// Everything needed to play a set of trips, in the app or as a video.
@MainActor struct ReplayShow: Identifiable {
    let id = UUID()
    let trips: [ReplayTrip]
    let world: ReplayWorld
    private(set) var art = ReplayArt()
    /// The share screen redraws often, so its version is laid out once.
    private(set) var share: ReplayPainter?

    private static let regions = Dictionary(uniqueKeysWithValues: CountryRepository.countries.map { ($0.id, $0.travelRegion) })
    private static let names = Dictionary(uniqueKeysWithValues: CountryRepository.countries.map { ($0.id, $0.name) })
    private static var loading: Task<ReplayWorld?, Never>?

    /// The outlines are prepared once, away from the main thread.
    static func world() async -> ReplayWorld? {
        if loading == nil {
            let centers = Dictionary(uniqueKeysWithValues: CountryRepository.countries.map { ($0.id, (latitude: $0.latitude, longitude: $0.longitude)) })
            loading = Task.detached(priority: .userInitiated) {
                guard let url = Bundle.main.url(forResource: "GlobeCountries", withExtension: "geojson"),
                      let data = try? Data(contentsOf: url) else { return nil }
                return try? ReplayWorld(geography: data, centers: centers)
            }
        }
        return await loading?.value
    }

    /// The trips that get a close-up in either version, so only those need a photo.
    static func featured(_ trips: [ReplayTrip], in world: ReplayWorld) -> [ReplayTrip] {
        let stories = [ReplayStory.Cut.full, .share].compactMap { ReplayStory(trips, cut: $0, places: world.places) }
        var seen = Set<UUID>()
        return stories.flatMap(\.stops).map(\.trip).filter { seen.insert($0.id).inserted }
    }

    init?(_ trips: [ReplayTrip], world: ReplayWorld, photos: [UUID: CGImage]) {
        guard ReplayStory(trips, cut: .full, places: world.places) != nil else { return nil }
        // Sorted once. Every version of the story starts from the same list.
        self.trips = trips.sorted(by: ReplayTrip.chronological)
        self.world = world
        art.photos = photos
        // The Passport gives each country its color by position in its code order.
        let codes = Set(trips.map(\.country)).sorted()
        for cut in [ReplayStory.Cut.full, .share] {
            guard let painter = painter(cut) else { continue }
            for code in Set(painter.shelf.map(\.country)) where art.stamps[code] == nil {
                guard let country = CountryRepository.country(id: code), let index = codes.firstIndex(of: code) else { continue }
                art.stamps[code] = StampBookArtwork.sprite(country, index: index, scale: 3)
            }
        }
        art.logo = Self.logo
        share = painter(.share)
    }

    func painter(_ cut: ReplayStory.Cut, from longitude: Double = -20, photos: Bool = true) -> ReplayPainter? {
        guard let story = ReplayStory(trips, cut: cut, places: world.places, startLongitude: longitude,
                                      continents: { Self.regions[$0] ?? $0 }) else { return nil }
        var painter = ReplayPainter(world: world, story: story, art: art, names: Self.names)
        painter.showsPhotos = photos
        return painter
    }

    private static let logo: CGImage? = {
        guard let mark = UIImage(named: "AppLogo") else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: 128, height: 128)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(bounds: bounds, format: format).image { context in
            let fit = min(bounds.width / mark.size.width, bounds.height / mark.size.height)
            let size = CGSize(width: mark.size.width * fit, height: mark.size.height * fit)
            mark.draw(in: CGRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2, width: size.width, height: size.height))
            UIColor(cgColor: ReplayPainter.gold).setFill()
            context.fill(bounds, blendMode: .sourceIn)
        }.cgImage
    }()
}
