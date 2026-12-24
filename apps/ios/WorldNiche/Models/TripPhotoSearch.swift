import Foundation

/// Finds the photos that belong to one visit. An imported visit keeps only the
/// last day its photos were seen on, and a remembered date can be off by a few
/// days. So the saved date is read as a day in or near the trip, and the photos
/// around it show how long the trip was. Nothing found here is ever saved.
nonisolated struct TripPhotoSearch: Sendable, Equatable {
    enum Place: Sendable, Equatable {
        /// The photo has no location.
        case none
        /// Its location is on no country's shape, such as a beach or a border.
        case uncertain
        case country(String)
    }

    struct Photo: Sendable {
        let date: Date
        let place: Place
        var day: Int { Int((date.timeIntervalSince1970 / 86400).rounded(.down)) }
    }

    let visit: TravelVisit
    /// Other visits to the same country, which may own some of the photos.
    let others: [TravelVisit]

    init(_ visit: TravelVisit, among visits: [TravelVisit]) {
        self.visit = visit
        others = visits.filter { $0.id != visit.id && $0.countryId == visit.countryId }
    }

    /// Without a day, the trip is a good guess at best.
    var isCertain: Bool { visit.day != nil }

    /// As loose as the travel replay, so no trip it found is cut short here.
    private static let gap = 90
    /// How far a remembered date may be from the nearest photo of the trip.
    private static let reach = 14
    /// Enough on each side to see a whole stay, and to tell a trip from home.
    private static let margin = 180
    /// A photo without a location belongs with its neighbors for this long.
    private static let company: TimeInterval = 7 * 86400
    /// Covers the way there and back, whatever the time zone.
    private static let travel: TimeInterval = 12 * 3600

    private var length: Int? { visit.durationDays.flatMap { (1...36500).contains($0) ? $0 : nil } }
    private static func window(_ visit: TravelVisit) -> PhotoVisitWindow? {
        PhotoVisitWindow(DateComponents(year: visit.year, month: visit.month, day: visit.day))
    }

    /// The part of the library to read. Nil means all of it.
    var range: DateInterval? {
        guard let window = Self.window(visit) else { return nil }
        let margin = Self.margin + (length ?? 0)
        return DateInterval(start: Date(timeIntervalSince1970: Double(window.first - margin) * 86400),
                            end: Date(timeIntervalSince1970: Double(window.last + 1 + margin) * 86400))
    }

    // MARK: Finding the trip

    /// One stay in the country, in UTC days that have photos.
    private struct Stay {
        var days: [Int]
        var first: Int { days[0] }
        var last: Int { days[days.count - 1] }
        func distance(to window: PhotoVisitWindow) -> Int { max(0, first - window.last, window.first - last) }
    }

    /// Positions of the trip's photos. Give them oldest first, without screenshots.
    func find(in photos: [Photo]) -> [Int] {
        var counts = [Int: Int](), observed = Set<Int>()
        for photo in photos {
            guard case .country(let country) = photo.place else { continue }
            observed.insert(photo.day)
            if country == visit.countryId { counts[photo.day, default: 0] += 1 }
        }
        let days = counts.keys.sorted()
        let stays = Self.stays(days, among: observed)
        // The replay's own idea of home. A stay there has no beginning or end.
        let isHome = days.count >= 45 && days.count * 2 > observed.count && days.last! - days[0] >= 180
        func endless(_ stay: Stay) -> Bool { isHome && stay.last - stay.first > 45 }

        let rivals = others.filter { $0.day != nil }.compactMap(Self.window)
        let claimed = Set(rivals.compactMap { Self.nearest(to: $0, in: stays) })
        /// Prefer stays that no other visit accounts for.
        func unclaimed(_ indices: [Int]) -> [Stay] {
            let free = indices.filter { !claimed.contains($0) }
            return (free.isEmpty ? indices : free).map { stays[$0] }
        }

        guard let window = Self.window(visit) else {
            guard !isHome else { return [] }
            let logged = Int(visit.createdAt / 86400)
            let earlier = unclaimed(stays.indices.filter { stays[$0].first <= logged })
            // A photo or two may be a stop between flights.
            let stay = earlier.last { $0.days.reduce(0) { $0 + counts[$1]! } > 2 } ?? earlier.last
            return stay.map { pick($0.first...$0.last, from: photos) } ?? []
        }

        guard window.precise else {
            let found = unclaimed(stays.indices.filter { stays[$0].distance(to: window) == 0 })
            if found.isEmpty { return visit.month == nil ? [] : unplaced(window.first...window.last, in: photos) }
            return found.flatMap { stay in
                pick(endless(stay) ? max(stay.first, window.first)...min(stay.last, window.last) : stay.first...stay.last, from: photos)
            }
        }

        let day = window.first
        if let length {
            // An import saves the last day, while a person usually enters the first.
            let after = day...(day + length - 1), before = (day - length + 1)...day
            let ahead = days.count { after.contains($0) }, behind = days.count { before.contains($0) }
            if ahead + behind > 0 {
                let span = behind > ahead ? before : after
                return pick((span.lowerBound - 2)...(span.upperBound + 2), from: photos)
            }
        }
        guard let index = Self.nearest(to: window, in: stays, besides: rivals) else {
            return unplaced(length.map { day...(day + $0 - 1) } ?? (day - 3)...(day + 3), in: photos)
        }
        var stay = stays[index]
        if endless(stay) { return pick((day - Self.reach)...(day + Self.reach), from: photos) }
        for rival in rivals where rival.first != day && Self.nearest(to: rival, in: stays) == index {
            stay = Self.part(of: stay, near: day, awayFrom: rival.first)
        }
        return pick(stay.first...stay.last, from: photos)
    }

    /// Split with the same rule that suggests the visits in the first place.
    private static func stays(_ days: [Int], among observed: Set<Int>) -> [Stay] {
        let timeline = PhotoCountryScan.Timeline(observed, gap: gap)
        var stays = [Stay]()
        for day in days {
            if let last = stays.last?.last, timeline.separation(from: last, to: day) == nil {
                stays[stays.count - 1].days.append(day)
            } else {
                stays.append(Stay(days: [day]))
            }
        }
        return stays
    }

    /// The stay a dated visit describes. One that is closer to another visit is not it.
    private static func nearest(to window: PhotoVisitWindow, in stays: [Stay], besides rivals: [PhotoVisitWindow] = []) -> Int? {
        stays.indices.filter { index in
            let distance = stays[index].distance(to: window)
            return distance <= reach && !rivals.contains { stays[index].distance(to: $0) < distance }
        }.min { stays[$0].distance(to: window) < stays[$1].distance(to: window) }
    }

    /// Two visits can share one stay when nothing was photographed in between.
    /// Part them at the longest pause, or right after the earlier one, because
    /// imports save the last day of a trip.
    private static func part(of stay: Stay, near day: Int, awayFrom other: Int) -> Stay {
        let early = min(day, other), late = max(day, other)
        var pause: (from: Int, to: Int)?
        for (from, to) in zip(stay.days, stay.days.dropFirst()) where to > early && from < late {
            if pause.map({ to - from > $0.to - $0.from }) ?? true { pause = (from, to) }
        }
        guard let pause else { return stay }
        return Stay(days: stay.days.filter { day < other ? $0 <= pause.from : $0 >= pause.to })
    }

    // MARK: Choosing the photos

    /// Everything taken in the country on these days, with the photos around
    /// them whose place is unknown. Photos known to be from elsewhere stay out.
    private func pick(_ days: ClosedRange<Int>, from photos: [Photo]) -> [Int] {
        func isOwn(_ index: Int) -> Bool {
            photos[index].place == .country(visit.countryId) && days.contains(photos[index].day)
        }
        guard let first = photos.indices.first(where: isOwn), let last = photos.indices.last(where: isOwn) else { return [] }
        let trip = photos[first].date.addingTimeInterval(-Self.travel)...photos[last].date.addingTimeInterval(Self.travel)
        var next = [Int?](repeating: nil, count: photos.count), known: Int?
        for index in photos.indices.reversed() {
            if case .country = photos[index].place { known = index }
            next[index] = known
        }
        known = nil
        return photos.indices.filter { index in
            let photo = photos[index]
            switch photo.place {
            case .country:
                known = index
                return isOwn(index)
            case .uncertain:
                return (first...last).contains(index)
            case .none:
                guard trip.contains(photo.date) else { return false }
                // The closest photo with a known place decides.
                func pause(_ other: Int) -> TimeInterval { abs(photos[other].date.timeIntervalSince(photo.date)) }
                guard let near = [known, next[index]].compactMap({ $0 }).min(by: { pause($0) < pause($1) }) else { return false }
                return isOwn(near) && pause(near) <= Self.company
            }
        }
    }

    /// Nothing places the trip, so go by the dates. Leave out photos known to be from elsewhere.
    private func unplaced(_ days: ClosedRange<Int>, in photos: [Photo]) -> [Int] {
        photos.indices.filter { index in
            if case .country(let country) = photos[index].place, country != visit.countryId { return false }
            return days.contains(photos[index].day)
        }
    }
}
