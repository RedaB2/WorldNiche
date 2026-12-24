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

    static func find(in report: PhotoCountryReport, now: Date = .now,
                     region: String? = Locale.current.region?.identifier) -> ReplayTrips {
        let home = homeCountry(report.hints, region: region)
        var result = ReplayTrips(), stays = [String: [PhotoVisitWindow?]]()
        for hint in report.hints where hint.country != home {
            let date = hint.suggestedDate
            let stay = PhotoVisitWindow(observations: hint.dates)
            let trip = ReplayTrip(country: hint.country, year: date?.year, month: date?.month, day: date?.day,
                                  firstDay: stay?.first, lastDay: stay?.last)
            guard trip.visit.isValid(asOf: now) else { continue }
            // Saving rejects a whole batch if two stays might be the same one.
            let window = trip.visit.photoWindow
            guard !stays[hint.country, default: []].contains(where: { PhotoVisitWindow.mayOverlap($0, window) }) else { continue }
            if report.located >= 500, hint.count <= 2, hint.dates.count == 1 {
                result.stopovers.append(trip)
            } else {
                stays[hint.country, default: []].append(window)
                result.trips.append(trip)
            }
        }
        result.trips.sort(by: ReplayTrip.chronological)
        // A stopover never competes with a real stay in the same country.
        // Everything offered here can be saved together.
        result.stopovers = settled(result.trips + result.stopovers.sorted(by: ReplayTrip.chronological))
            .filter { stop in result.stopovers.contains { $0.id == stop.id } }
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
    private static func homeCountry(_ hints: [PhotoCountryHint], region: String?) -> String? {
        let days = Dictionary(grouping: hints, by: \.country).mapValues { $0.reduce(0) { $0 + $1.dates.count } }
        if let region, let count = days[region], !days.contains(where: { $0.key != region && $0.value >= count }) { return region }
        let total = days.values.reduce(0, +)
        guard let (country, count) = days.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }),
              count >= 45, count * 2 > total,
              let span = PhotoVisitWindow(observations: hints.filter { $0.country == country }.flatMap(\.dates)),
              span.last - span.first >= 180 else { return nil }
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
    nonisolated func mayBe(_ saved: TravelVisit) -> Bool {
        guard let window = saved.photoWindow else { return true }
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
