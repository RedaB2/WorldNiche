import Foundation

/// Turn a photo scan into the trips a replay opens with. The person can still
/// change the list before any of it is saved.
nonisolated struct ReplayTrips: Sendable, Equatable {
    /// In the replay from the start.
    var trips = [ReplayTrip]()
    /// A photo or two on a single day in a large library. Probably an airport.
    var stopovers = [ReplayTrip]()
    /// Living somewhere is not a trip. Offer it once, without a date.
    var home: ReplayTrip?

    /// A fresh scan assigns new IDs. Keep the draft as the selection and offer
    /// any other stays, including ones removed earlier, only in Edit trips.
    func replaying(_ saved: [ReplayTrip]) -> (choices: ReplayTrips, selected: [ReplayTrip]) {
        guard !saved.isEmpty else {
            if trips.isEmpty { return (ReplayTrips(trips: stopovers, home: home), stopovers) }
            return (self, trips)
        }
        let additional = Self.settled(saved + trips + stopovers + [home].compactMap { $0 }).dropFirst(saved.count)
        let ids = Set(additional.map(\.id))
        let options = saved.filter { !$0.isHome } + trips.filter { ids.contains($0.id) }
        let choices = ReplayTrips(trips: options.sorted(by: ReplayTrip.chronological),
                                  stopovers: stopovers.filter { ids.contains($0.id) },
                                  home: saved.first(where: \.isHome) ?? home.flatMap { ids.contains($0.id) ? $0 : nil })
        return (choices, saved)
    }

    /// Large libraries take a moment. Never on the main thread.
    @concurrent
    static func search(_ report: PhotoCountryReport, keeping saved: [ReplayTrip]) async -> (choices: ReplayTrips, selected: [ReplayTrip]) {
        find(in: report).replaying(saved)
    }

    static func find(in report: PhotoCountryReport, now: Date = .now,
                     region: String? = Locale.current.region?.identifier) -> ReplayTrips {
        let stays = report.hints.map { hint in
            report.stays[hint.id] ?? PhotoVisitWindow(observations: hint.dates).map {
                PhotoStay(days: hint.dates.count, first: $0.first, last: $0.last)
            }
        }
        let home = homeCountry(zip(report.hints, stays).map { ($0.country, $1) }, region: region)
        var trips = [ReplayTrip](), stopovers = [ReplayTrip]()
        for (hint, stay) in zip(report.hints, stays) where hint.country != home {
            let date = hint.suggestedDate
            let trip = ReplayTrip(country: hint.country, year: date?.year, month: date?.month, day: date?.day,
                                  firstDay: stay?.first, lastDay: stay?.last)
            guard trip.visit.isValid(asOf: now) else { continue }
            if report.located >= 500, hint.count <= 2, (stay?.days ?? 0) <= 1, hint.dates.count == 1 {
                stopovers.append(trip)
            } else {
                trips.append(trip)
            }
        }
        var result = ReplayTrips()
        result.trips = settled(trips).sorted(by: ReplayTrip.chronological)
        // A stopover never competes with a real stay, and everything offered
        // here can be saved together.
        let real = Set(result.trips.map(\.id))
        result.stopovers = settled(result.trips + stopovers.sorted(by: ReplayTrip.chronological)).filter { !real.contains($0.id) }
        result.home = home.map { ReplayTrip(country: $0, isHome: true) }
        return result
    }

    /// The Journal turns down a whole list if two entries might be the same
    /// trip. Keep the first of any such pair.
    static func settled(_ trips: [ReplayTrip]) -> [ReplayTrip] {
        var stays = [String: [PhotoVisitWindow?]]()
        return trips.filter { trip in
            let window = trip.visit.photoWindow
            guard !stays[trip.country, default: []].contains(where: { PhotoVisitWindow.mayOverlap($0, window) }) else { return false }
            stays[trip.country, default: []].append(window)
            return true
        }
    }

    /// Most of the days, over at least half a year. A traveler without a base
    /// has no home country, and a single long trip is never mistaken for one.
    /// On a newer phone, the region it is set to settles it sooner.
    private static func homeCountry(_ stays: [(country: String, stay: PhotoStay?)], region: String?) -> String? {
        let days = Dictionary(grouping: stays, by: \.country).mapValues { $0.reduce(0) { $0 + ($1.stay?.days ?? 0) } }
        if let region, let count = days[region], !days.contains(where: { $0.key != region && $0.value >= count }) { return region }
        let total = days.values.reduce(0, +)
        guard let (country, count) = days.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }), count >= 45, count * 2 > total else { return nil }
        let own = stays.filter { $0.country == country }.compactMap(\.stay)
        guard let first = own.map(\.first).min(), let last = own.map(\.last).max(), last - first >= 180 else { return nil }
        return country
    }
}

extension ReplayTrip {
    nonisolated init(_ visit: TravelVisit) {
        self.init(id: visit.id, country: visit.countryId, year: visit.year, month: visit.month, day: visit.day, city: visit.city)
    }

    /// The Journal entry this trip becomes. Only a country and a date are ever saved.
    nonisolated var visit: TravelVisit {
        TravelVisit(id: id, countryId: country, year: year, month: month, day: day)
    }

    /// Whether a saved visit could be this same stay.
    nonisolated func mayBe(_ saved: PhotoVisitWindow?) -> Bool {
        guard let window = saved else { return true }
        if PhotoVisitWindow.mayOverlap(visit.photoWindow, window) { return true }
        guard let firstDay, let lastDay else { return false }
        return window.first <= lastDay + 3 && firstDay <= window.last + 3
    }

    nonisolated var dateLabel: String {
        if isHome { return "Home" }
        guard let year else { return "Sometime" }
        guard let month, (1...12).contains(month) else { return String(year) }
        return "\(TravelVisit.tripCalendar.monthSymbols[month - 1]) \(String(year))"
    }
}
