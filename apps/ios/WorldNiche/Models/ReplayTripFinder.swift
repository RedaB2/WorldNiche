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

    static func find(in report: PhotoCountryReport, now: Date = .now) -> ReplayTrips {
        let home = homeCountry(report.hints)
        var result = ReplayTrips(), stays = [String: [PhotoVisitWindow?]]()
        for hint in report.hints where hint.country != home {
            let date = hint.suggestedDate
            let trip = ReplayTrip(country: hint.country, year: date?.year, month: date?.month, day: date?.day)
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
        result.stopovers = result.stopovers.filter { stop in
            !stays[stop.country, default: []].contains { PhotoVisitWindow.mayOverlap($0, stop.visit.photoWindow) }
        }.sorted(by: ReplayTrip.chronological)
        result.home = home.map { ReplayTrip(country: $0, isHome: true) }
        return result
    }

    /// Most of the days, over at least half a year. A traveler without a base
    /// has no home country, and a single long trip is never mistaken for one.
    private static func homeCountry(_ hints: [PhotoCountryHint]) -> String? {
        let days = Dictionary(grouping: hints, by: \.country).mapValues { $0.reduce(0) { $0 + $1.dates.count } }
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

    nonisolated var dateLabel: String {
        if isHome { return "Home" }
        guard let year else { return "Sometime" }
        guard let month, (1...12).contains(month) else { return String(year) }
        return "\(TravelVisit.tripCalendar.monthSymbols[month - 1]) \(String(year))"
    }
}
