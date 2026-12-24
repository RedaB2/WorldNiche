import Foundation

/// A visit remembers one day. These libraries check that its photos cover the
/// whole trip and nothing else, starting from what an import really saves.
@main
struct TripPhotoChecks {
    typealias Photo = TripPhotoSearch.Photo
    typealias Place = TripPhotoSearch.Place

    private static func at(_ text: String) -> Date { try! Date(text.count == 10 ? text + "T10:00:00Z" : text, strategy: .iso8601) }

    private static func stay(_ country: String?, _ from: String, _ days: Int, _ each: Int) -> [Photo] {
        (0..<days * each).map { index in
            Photo(date: at(from).addingTimeInterval(Double(index / each * 86400 + index % each * 600)),
                  place: country.map { .country($0) } ?? .none)
        }
    }

    private static func library(_ parts: [Photo]...) -> [Photo] { parts.flatMap { $0 }.sorted { $0.date < $1.date } }

    private static func visit(_ country: String, _ date: String = "", days: Int? = nil) -> TravelVisit {
        let parts = date.split(separator: "-").map { Int($0)! }
        return TravelVisit(countryId: country, year: parts.first, month: parts.count > 1 ? parts[1] : nil,
                           day: parts.count > 2 ? parts[2] : nil, durationDays: days, createdAt: at("2026-12-20").timeIntervalSince1970)
    }

    private static func find(_ visit: TravelVisit, _ photos: [Photo], among others: [TravelVisit] = []) -> [Photo] {
        TripPhotoSearch(visit, among: others + [visit]).find(in: photos).map { photos[$0] }
    }

    /// How many were found, on which first and last day, all of them in the right place.
    private static func expect(_ found: [Photo], _ count: Int, _ first: String = "", _ last: String = "",
                               only places: [Place]? = nil, line: UInt = #line) {
        let day = Date.ISO8601FormatStyle().year().month().day()
        precondition(found.count == count, "Found \(found.count), not \(count)", line: line)
        guard count > 0 else { return }
        precondition(first.isEmpty || found[0].date.formatted(day) == first, "Starts \(found[0].date)", line: line)
        precondition(last.isEmpty || found[found.count - 1].date.formatted(day) == last, "Ends \(found[found.count - 1].date)", line: line)
        precondition(zip(found, found.dropFirst()).allSatisfy { $0.date <= $1.date }, "Out of order", line: line)
        if let places { precondition(found.allSatisfy { places.contains($0.place) }, "Wrong place", line: line) }
    }

    /// Dates the two importers save for a country, newest first.
    private static func imported(_ country: String, from photos: [Photo]) throws -> (review: [TravelVisit], replay: [TravelVisit]) {
        func scan(_ gap: Int) throws -> PhotoCountryReport {
            try PhotoCountryScan.collect(total: photos.count, excluding: [], permission: .full, now: at("2026-12-20"), gap: gap,
                                         access: { .full }, progress: { _, _ in }) { index in
                switch photos[index].place {
                case .none: nil
                case .uncertain: .init(country: nil, creationDate: photos[index].date)
                case .country(let country): .init(country: country, creationDate: photos[index].date)
                }
            }
        }
        let review = try scan(30).hints.filter { $0.country == country }.map { hint in
            let date = hint.suggestedDate
            return TravelVisit(countryId: country, year: date?.year, month: date?.month, day: date?.day)
        }
        let replay = ReplayTrips.find(in: try scan(90), now: at("2026-12-20"), region: "US").trips.filter { $0.country == country }.map(\.visit)
        return (review, replay)
    }

    // A photo a day at home around every trip.
    private static let home = stay("US", "2024-01-01", 152, 1) + stay("US", "2024-06-12", 414, 1)
        + stay("US", "2025-08-16", 260, 1) + stay("US", "2026-05-20", 200, 1)
    private static let france = stay("FR", "2026-05-05", 13, 20) + stay("FR", "2026-05-18", 1, 2)
    private static let kingdom = stay("GB", "2025-08-01", 14, 30)
    private static let world = library(home, france, kingdom, stay("FR", "2024-06-01", 10, 15))

    /// May 18 is all the import saves, and that day has two photos.
    private static func checkFrance() throws {
        let saved = try imported("FR", from: world)
        precondition(saved.review.count == 2 && saved.replay.count == 2)
        for visits in [saved.review, saved.replay] {
            let recent = visits.first { $0.year == 2026 }!, earlier = visits.first { $0.year == 2024 }!
            precondition(recent.month == 5 && recent.day == 18 && recent.durationDays == nil)
            expect(find(recent, world, among: visits), 262, "2026-05-05", "2026-05-18", only: [.country("FR")])
            expect(find(earlier, world, among: visits), 150, "2024-06-01", "2024-06-10", only: [.country("FR")])
        }
        // A trip that was never logged stays out too.
        expect(find(visit("FR", "2026-05-18"), world), 262, "2026-05-05", "2026-05-18")
    }

    /// Two weeks in the United Kingdom, however the visit was dated.
    private static func checkKingdom() throws {
        let saved = try imported("GB", from: world)
        for visit in saved.review + saved.replay { expect(find(visit, world), 420, "2025-08-01", "2025-08-14") }
        // Undated, two days early, nine days late, and with its length known from either end.
        for (date, days) in [("", nil), ("2025-07-30", nil), ("2025-08-23", nil), ("2025-08-07", nil), ("2025", nil), ("2025-08", nil),
                             ("2025-08-14", 14), ("2025-08-01", 14)] as [(String, Int?)] {
            expect(find(visit("GB", date, days: days), world), 420, "2025-08-01", "2025-08-14", only: [.country("GB")])
        }
        // A month away is another trip.
        expect(find(visit("GB", "2025-10-01"), world), 0)
        expect(find(visit("GB", "2024"), world), 0)
        precondition(TripPhotoSearch(visit("GB", "2025-08-14"), among: []).isCertain)
        precondition(!TripPhotoSearch(visit("GB", "2025-08"), among: []).isCertain)
    }

    private static func checkSeveralVisits() {
        // Britain in between separates two French trips a week apart.
        let twice = library(stay("FR", "2026-05-01", 4, 10), stay("GB", "2026-05-05", 5, 10), stay("FR", "2026-05-10", 9, 10))
        let early = visit("FR", "2026-05-04"), late = visit("FR", "2026-05-18")
        expect(find(early, twice, among: [late]), 40, "2026-05-01", "2026-05-04")
        expect(find(late, twice, among: [early]), 90, "2026-05-10", "2026-05-18")
        expect(find(late, twice), 90)
        // Without anything in between, two logged visits part at the pause, and one gets it all.
        let quiet = library(stay("FR", "2026-05-01", 4, 10), stay("FR", "2026-05-10", 9, 10))
        expect(find(early, quiet, among: [late]), 40, "2026-05-01", "2026-05-04")
        expect(find(late, quiet, among: [early]), 90, "2026-05-10", "2026-05-18")
        expect(find(late, quiet), 130)
        // No pause at all. Imports save last days, so part after the earlier one.
        let steady = library(stay("FR", "2026-05-01", 18, 10))
        expect(find(early, steady, among: [late]), 40, "2026-05-01", "2026-05-04")
        expect(find(late, steady, among: [early]), 140, "2026-05-05", "2026-05-18")
        // Undated and partial visits leave the dated trip to its own visit.
        expect(find(visit("FR"), world, among: [visit("FR", "2026-05-18")]), 150, "2024-06-01")
        expect(find(visit("FR", "2026-05"), twice, among: [late]), 40)
        expect(find(visit("FR"), world), 262)
        // An undated visit was over before it was logged, and is more than a stop at an airport.
        var logged = visit("FR")
        logged.createdAt = at("2025-01-01").timeIntervalSince1970
        expect(find(logged, world), 150)
        expect(find(visit("GB"), library(world, stay("GB", "2026-07-01", 1, 2))), 420)
        // The replay joins stays up to 90 days apart. One late photo keeps the trip together.
        let late90 = library(stay("GB", "2025-08-01", 14, 30), stay("GB", "2025-10-20", 1, 1))
        expect(find(visit("GB", "2025-10-20"), late90), 421)
        // Editing a visit never competes with its saved self.
        let saved = visit("FR", "2026-05-18")
        var draft = saved
        draft.day = 6
        expect(find(draft, world, among: [saved]), 262)
    }

    private static func checkPlaces() {
        // A day in Brussels, with unlocated photos there and in Paris.
        let minute = 60.0
        func unlocated(_ day: String, _ count: Int, place: Place = .none) -> [Photo] {
            stay("FR", day, 1, count).map { Photo(date: $0.date.addingTimeInterval(minute), place: place) }
        }
        let trip = library(home, stay("FR", "2026-05-05", 6, 10), stay("BE", "2026-05-11", 1, 10), unlocated("2026-05-11", 3),
                           stay("FR", "2026-05-12", 6, 10), unlocated("2026-05-07", 4), unlocated("2026-05-08", 2, place: .uncertain))
        let found = find(visit("FR", "2026-05-17"), trip)
        expect(found, 126, "2026-05-05", "2026-05-17", only: [.country("FR"), .none, .uncertain])
        precondition(found.count { $0.place == .none } == 4 && found.count { $0.place == .uncertain } == 2)
        // Unlocated photos long before and after the trip don't stretch it.
        let blurry = library(stay(nil, "2026-04-20", 45, 1), france)
        expect(find(visit("FR", "2026-05-18"), blurry), 262 + 14, "2026-05-05", "2026-05-18")
        // No places at all: a few days around the date, or the days that were entered.
        let bare = library(stay("US", "2026-05-01", 4, 1), stay(nil, "2026-05-05", 14, 5))
        expect(find(visit("FR", "2026-05-18"), bare), 20, "2026-05-15", "2026-05-18")
        expect(find(visit("FR", "2026-05-05", days: 14), bare), 70)
        expect(find(visit("FR", "2026-05"), bare), 70, only: [.none])
        for date in ["", "2026", "2026-05-18"] { expect(find(visit("FR", date), stay("US", "2026-05-01", 30, 1)), 0) }
        expect(find(visit("FR", "2026-05-18"), []), 0)
        // An evening in Paris can already be the next day in UTC.
        let evening = library(france, [Photo(date: at("2026-05-19T22:30:00Z"), place: .country("FR"))])
        expect(find(visit("FR", "2026-05-18"), evening), 263)
    }

    private static func checkLongStays() {
        let months = library(stay("US", "2025-01-01", 151, 1), stay("JP", "2025-06-01", 100, 3), stay("US", "2025-09-12", 200, 1))
        expect(find(visit("JP", "2025-09-08"), months), 300, "2025-06-01", "2025-09-08")
        // Living somewhere has no first or last day. Stay near the date, the month or the entered days.
        expect(find(visit("US", "2026-08-01"), world), 29, "2026-07-18", "2026-08-15")
        expect(find(visit("US", "2026-08"), world), 31, "2026-08-01", "2026-08-31")
        expect(find(visit("US", "2026-08-01", days: 40), world), 44, "2026-07-30", "2026-09-11")
        expect(find(visit("US"), world), 0)
        // Entered days win over a longer stay, apart from a day or two of doubt.
        expect(find(visit("GB", "2025-08-05", days: 3), world), 210, "2025-08-03", "2025-08-09")
        // The part of the library that is read covers all of it.
        let range = TripPhotoSearch(visit("JP", "2025-09-08"), among: []).range!
        precondition(range.start < at("2025-06-01") && range.end > at("2025-12-01"))
        precondition(TripPhotoSearch(visit("JP"), among: []).range == nil)
        for days in [0, -4, 36501] { expect(find(visit("GB", "2025-08-14", days: days), world), 420) }
        _ = TripPhotoSearch(visit("JP", "0001-01-01", days: 36500), among: []).range
    }

    /// The phone's own time zone changes nothing.
    private static func checkTimeZones() throws {
        let own = NSTimeZone.default
        defer { NSTimeZone.default = own }
        for zone in ["UTC", "Pacific/Pago_Pago", "Pacific/Kiritimati"] {
            NSTimeZone.default = TimeZone(identifier: zone)!
            try checkFrance()
            try checkKingdom()
        }
    }

    private static func checkSpeed() {
        let busy = library(stay("US", "2020-01-01", 2000, 30), stay("GB", "2025-08-01", 14, 30))
        let start = ContinuousClock.now
        expect(find(visit("GB"), busy), 420)
        expect(find(visit("GB", "2025-08-14"), busy), 420)
        print("Searched \(busy.count) photos twice in \(ContinuousClock.now - start)")
    }

    static func main() throws {
        try checkFrance()
        try checkKingdom()
        checkSeveralVisits()
        checkPlaces()
        checkLongStays()
        try checkTimeZones()
        checkSpeed()
        print("Trip photo checks passed")
    }
}
