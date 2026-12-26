import Foundation

/// A stop in a travel replay. Dates come from a saved visit or a photo scan.
/// It never holds coordinates, a photo identifier or journal text.
nonisolated struct ReplayTrip: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    let country: String
    var year: Int?
    var month: Int?
    var day: Int?
    var city = ""
    var isHome = false
    /// First and last day with photos, counted from 1970. A stay is one trip,
    /// whichever of its days the Journal already has.
    var firstDay: Int?
    var lastDay: Int?

    /// Oldest first. A trip without a year opens the story, since it can't be placed in it.
    static func chronological(_ lhs: Self, _ rhs: Self) -> Bool {
        let left = (lhs.isHome ? 0 : 1, lhs.year ?? 0, lhs.month ?? 0, lhs.day ?? 0)
        let right = (rhs.isHome ? 0 : 1, rhs.year ?? 0, rhs.month ?? 0, rhs.day ?? 0)
        if left != right { return left < right }
        return lhs.country == rhs.country ? lhs.id.uuidString < rhs.id.uuidString : lhs.country < rhs.country
    }
}

nonisolated struct ReplayPlace: Sendable {
    let latitude: Double
    let longitude: Double
    /// Widest side of the main landmass, in degrees. Small countries get a closer look.
    var extent = 12.0
}

nonisolated struct ReplayCamera: Equatable, Sendable {
    var latitude: Double
    var longitude: Double
    /// Globe radius in points on a 393 point wide screen.
    var radius: Double
}

/// Describe the actual share cut. Countries without close-ups still light up
/// on the globe. Only photos in close-ups appear in the video.
nonisolated struct ReplayVideoContents {
    struct Stop: Identifiable {
        let id: UUID
        let place: String
        let date: String
        let photo: Bool
    }

    let stops: [Stop]
    let otherCountries: [String]
    let years: String

    init(story: ReplayStory, names: [String: String], photos: Set<UUID>) {
        years = story.years
        stops = story.stops.map { stop in
            let trip = stop.trip, country = names[trip.country] ?? trip.country
            let city = trip.city.trimmingCharacters(in: .whitespacesAndNewlines)
            return Stop(id: trip.id, place: city.isEmpty ? country : "\(city), \(country)",
                        date: trip.dateLabel, photo: photos.contains(trip.id))
        }
        let featured = Set(story.stops.map(\.trip.country))
        otherCountries = story.stamps.filter { !featured.contains($0.country) }.map { names[$0.country] ?? $0.country }
    }

    var photoCount: String {
        let count = stops.count(where: \.photo)
        return count == 0 ? "No photos" : count == 1 ? "1 photo" : "\(count) photos"
    }

    var globe: String {
        guard !otherCountries.isEmpty else { return "" }
        return "The globe also shows " + otherCountries.formatted(.list(type: .and)) + "."
    }

    var summary: String {
        let places = stops.map { "\($0.place), \($0.date)" + ($0.photo ? ", with a photo." : ".") }
        return ([years, photoCount].filter { !$0.isEmpty }.map { $0 + "." } + places + [globe])
            .joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }
}

/// The whole replay as a function of time. The screen and the shared video
/// draw the same story, and a tap can land on any moment.
nonisolated struct ReplayStory: Sendable {
    enum Cut: Sendable {
        /// In the app. Nine close-ups at most, in about half a minute.
        case full
        /// A 15 second video. Four close-ups at most.
        case share

        var closeUps: Int { self == .full ? 9 : 4 }
        var opening: Double { self == .full ? 0.15 : 1.4 }
        var landing: Double { self == .full ? 1.65 : 1.35 }
        var flight: Double { self == .full ? 1 : 0.8 }
        /// Every flight and landing together. Longer histories are squeezed into it.
        var budget: Double { self == .full ? 27.5 : 10.2 }
        var ending: Double { self == .full ? 2.8 : 3.4 }
    }

    struct Stop: Sendable {
        let trip: ReplayTrip
        /// Position among every trip in the story, starting at zero.
        let index: Int
        /// 1 for a first visit, 2 for a return.
        let visit: Int
        let angle: Double
        /// Trips between the last close-up and this one light up on the way.
        let passing: Range<Int>
        fileprivate(set) var departs = 0.0
        fileprivate(set) var arrives = 0.0
        fileprivate(set) var leaves = 0.0
        fileprivate let from: ReplayCamera
        fileprivate let to: ReplayCamera
    }

    struct Stamp: Sendable {
        let country: String
        /// First moment the country is lit.
        let lit: Double
        /// Whether the first visit has a close-up, where the stamp is pressed.
        let pressed: Bool
    }

    let cut: Cut
    let trips: [ReplayTrip]
    let stops: [Stop]
    /// One stamp per country, in the order they are collected.
    let stamps: [Stamp]
    let finale: Double
    let duration: Double
    let continents: Int
    private let places: [String: ReplayPlace]
    private let start: ReplayCamera

    var countries: Int { stamps.count }
    var tripCount: Int { trips.count { !$0.isHome } }
    /// Share of the 195 countries in the catalog, never rounded down to nothing.
    var worldShare: Int { stamps.isEmpty ? 0 : max(1, Int((Double(stamps.count) / 195 * 100).rounded())) }

    var years: String {
        let known = trips.compactMap(\.year)
        guard let first = known.min(), let last = known.max() else { return "" }
        return first == last ? String(first) : "\(first) to \(last)"
    }

    /// Set when every trip belongs to one year.
    var singleYear: Int? {
        let known = Set(trips.map(\.year))
        return known.count == 1 ? known.first ?? nil : nil
    }

    init?(_ history: [ReplayTrip], cut: Cut, places: [String: ReplayPlace], startLongitude: Double = -20,
          continents: (String) -> String = { $0 }) {
        let trips = history.filter { places[$0.country] != nil }.sorted(by: ReplayTrip.chronological)
        guard !trips.isEmpty else { return nil }
        self.cut = cut
        self.trips = trips
        self.places = places
        start = ReplayCamera(latitude: 1, longitude: startLongitude, radius: 172)

        let chosen = Self.closeUps(trips, limit: cut.closeUps)
        var visits = [String: Int](), numbers = [Int]()
        for trip in trips {
            visits[trip.country, default: 0] += 1
            numbers.append(visits[trip.country]!)
        }
        var stops = [Stop](), camera = start, position: ReplayPlace?, next = 0
        for index in chosen {
            let trip = trips[index], place = places[trip.country]!
            // Keep every flight on its shorter side by unwrapping the longitude.
            let turn = (place.longitude - camera.longitude).remainder(dividingBy: 360)
            let radius = min(430, max(205, 370 - 85 * log(max(place.extent, 1) / 9)))
            let target = ReplayCamera(latitude: place.latitude, longitude: camera.longitude + turn, radius: radius)
            let origin = position ?? ReplayPlace(latitude: start.latitude, longitude: startLongitude)
            stops.append(Stop(trip: trip, index: index, visit: numbers[index], angle: Self.angle(origin, place),
                              passing: next..<index, from: camera, to: target))
            next = index + 1
            camera = target
            position = place
        }

        // Fit any history into the same length. A short one keeps a relaxed pace.
        var flights = stops.map { (1 + $0.angle / 180 * 0.95 + ($0.passing.isEmpty ? 0 : 0.35)) * cut.flight }
        var landing = cut.landing
        let raw = flights.reduce(0, +) + landing * Double(stops.count)
        let squeeze = min(1, cut.budget / raw)
        flights = flights.map { $0 * squeeze }
        landing *= squeeze
        var clock = cut.opening
        for index in stops.indices {
            stops[index].departs = clock
            stops[index].arrives = clock + flights[index]
            clock = stops[index].arrives + landing
            stops[index].leaves = clock
        }
        self.stops = stops
        finale = clock
        duration = clock + cut.ending

        var stamps = [Stamp](), seen = Set<String>()
        for stop in stops {
            for index in stop.passing where seen.insert(trips[index].country).inserted {
                stamps.append(Stamp(country: trips[index].country, lit: Self.passes(index, stop), pressed: false))
            }
            if seen.insert(stop.trip.country).inserted {
                stamps.append(Stamp(country: stop.trip.country, lit: stop.arrives - 0.12, pressed: true))
            }
        }
        self.stamps = stamps
        self.continents = Set(stamps.map { continents($0.country) }).count
    }

    /// Spread the close-ups over the whole story. In each part prefer a first
    /// visit, and always open and close with the first and latest trips.
    private static func closeUps(_ trips: [ReplayTrip], limit: Int) -> [Int] {
        guard trips.count > limit else { return Array(trips.indices) }
        var first = Set<String>(), isNew = [Bool]()
        for trip in trips { isNew.append(first.insert(trip.country).inserted) }
        var used = Set([trips[0].country, trips[trips.count - 1].country])
        var chosen = [0]
        let inner = 1..<(trips.count - 1), parts = limit - 2
        for part in 0..<parts {
            let lower = inner.lowerBound + inner.count * part / parts
            let upper = inner.lowerBound + inner.count * (part + 1) / parts
            let best = (lower..<upper).max { a, b in
                func score(_ i: Int) -> Int {
                    (used.contains(trips[i].country) ? 0 : 4) + (isNew[i] ? 2 : 0) + (trips[i].year == nil ? 0 : 1)
                }
                return (score(a), b) < (score(b), a)
            }
            if let best { chosen.append(best); used.insert(trips[best].country) }
        }
        return chosen + [trips.count - 1]
    }

    private static func angle(_ a: ReplayPlace, _ b: ReplayPlace) -> Double {
        let r = Double.pi / 180
        let c = sin(a.latitude * r) * sin(b.latitude * r)
            + cos(a.latitude * r) * cos(b.latitude * r) * cos((a.longitude - b.longitude) * r)
        return acos(min(1, max(-1, c))) / r
    }

    private static func passes(_ index: Int, _ stop: Stop) -> Double {
        let step = Double(index - stop.passing.lowerBound + 1) / Double(stop.passing.count + 1)
        return stop.departs + (stop.arrives - stop.departs) * (0.1 + 0.75 * step)
    }

    /// When a trip is reached, whether or not it has a close-up.
    func reached(_ index: Int) -> Double {
        for stop in stops {
            if stop.index == index { return stop.arrives }
            if stop.passing.contains(index) { return Self.passes(index, stop) }
        }
        return finale
    }

    func stop(at time: Double) -> Stop { stops.first { time < $0.leaves } ?? stops[stops.count - 1] }

    func tripsReached(at time: Double) -> Int {
        guard time < finale else { return trips.count }
        let current = stop(at: time)
        if time >= current.arrives { return current.index + 1 }
        return current.passing.lowerBound + current.passing.count { Self.passes($0, current) <= time }
    }

    /// The latest known year on the way to a stop. It never runs backwards.
    func year(at time: Double) -> Int? {
        trips.prefix(max(1, tripsReached(at: time))).last { $0.year != nil }?.year
    }

    func place(_ country: String) -> ReplayPlace? { places[country] }

    /// A point on the line between two close-ups. The line bows toward the pole.
    func route(_ stop: Stop, at progress: Double) -> (latitude: Double, longitude: Double) {
        let bow = sin(.pi * progress) * min(16, stop.angle * 0.14)
        return (Self.mix(stop.from.latitude, stop.to.latitude, progress) + bow,
                Self.mix(stop.from.longitude, stop.to.longitude, progress))
    }

    func camera(at time: Double) -> ReplayCamera {
        func tilt(_ latitude: Double) -> Double { min(44, max(-50, latitude - 11)) }
        if time >= finale {
            let last = stops[stops.count - 1].to, progress = min(1, (time - finale) / 2), e = 1 - pow(1 - progress, 3)
            // Turn on to a view of the Atlantic, where most maps have something lit.
            let turn = 160 + (last.longitude + 50 - 160).truncatingRemainder(dividingBy: 360)
            return ReplayCamera(latitude: Self.mix(tilt(last.latitude), 14, e),
                                longitude: last.longitude - (turn < 60 ? turn + 360 : turn) * e,
                                radius: Self.zoom(last.radius * 1.05, 132, Self.ease(min(1, (time - finale) / 1.3))))
        }
        let stop = stop(at: time)
        let flight = Self.ease(Self.part(time, stop.departs, stop.arrives))
        let e = pow(flight, 1.18), point = route(stop, at: e)
        let opening = stop.passing.lowerBound == 0 && stop.index == stops[0].index
        let from = opening ? stop.from.latitude : tilt(stop.from.latitude)
        let near = opening ? stop.from.radius : stop.from.radius * 1.05
        // Pull back over the middle of a long flight.
        let middle = (log(near) + log(stop.to.radius)) / 2
        let dip = max(0, middle - log(163)) * min(1, max(stop.angle, stop.passing.isEmpty ? 0 : 60) / 75)
        let radius = exp(Self.mix(log(near), log(stop.to.radius), e) - dip * sin(.pi * e))
        return ReplayCamera(latitude: Self.mix(from, tilt(stop.to.latitude), e) + sin(.pi * e) * 5,
                            longitude: point.longitude,
                            radius: radius * (1 + 0.05 * Self.part(time, stop.arrives, stop.leaves)))
    }

    /// The start of the next or previous close-up. The ending is the last one.
    func jump(from time: Double, forward: Bool) -> Double {
        if time >= finale { return forward ? time : stops[stops.count - 1].departs }
        let index = stops.firstIndex { time < $0.leaves } ?? 0
        if forward { return stops[index].leaves }
        return time - stops[index].departs > 1.2 || index == 0 ? stops[index].departs : stops[index - 1].departs
    }

    static func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
    static func part(_ t: Double, _ a: Double, _ b: Double) -> Double { b > a ? min(1, max(0, (t - a) / (b - a))) : (t < a ? 0 : 1) }
    static func ease(_ t: Double) -> Double { t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2 }
    private static func zoom(_ a: Double, _ b: Double, _ t: Double) -> Double { exp(mix(log(a), log(b), t)) }
}
