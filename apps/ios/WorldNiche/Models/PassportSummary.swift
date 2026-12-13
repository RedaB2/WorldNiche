import Foundation

extension TravelVisit {
    static var tripCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .autoupdatingCurrent
        return calendar
    }

    var travelDate: String { Self.dateLabel(year: year, month: month, day: day) }

    static func dateLabel(year: Int?, month: Int?, day: Int?) -> String {
        guard let year else { return "Date unknown" }
        guard let month else { return String(year) }
        let name = Self.tripCalendar.shortMonthSymbols[month - 1]
        if let day { return "\(day) \(name) \(year)" }
        return "\(name) \(year)"
    }
}

/// One stamp per country, including all returns. Missing dates only appear in Lifetime.
struct PassportSummary {
    struct Stamp: Identifiable {
        let country: Country
        let visits: [TravelVisit]
        var id: String { country.id }
    }
    let years: [Int]
    let year: Int?
    let visits: [TravelVisit]
    let stamps: [Stamp]
    let regions: [String]
    let days: Int
    let timedVisits: Int

    init(_ history: [TravelVisit], year selection: Int? = nil) {
        let dates = Set(history.compactMap(\.year))
        years = dates.sorted(by: >)
        let filter = selection.flatMap { dates.contains($0) ? $0 : nil }
        year = filter
        let sorted = history.filter { filter == nil || $0.year == filter }.sorted(by: TravelVisit.newestFirst)
        visits = sorted
        let groups = Dictionary(grouping: sorted, by: \.countryId)
        var seen = Set<String>()
        let items = sorted.compactMap { visit -> Stamp? in
            guard seen.insert(visit.countryId).inserted, let country = CountryRepository.country(id: visit.countryId) else { return nil }
            return Stamp(country: country, visits: groups[country.id] ?? [])
        }
        stamps = items
        let visited = Set(items.map { $0.country.travelRegion })
        regions = Country.travelRegions.filter { visited.contains($0) }
        let durations = sorted.compactMap(\.durationDays)
        days = durations.reduce(0, +)
        timedVisits = durations.count
    }

    var period: String { year.map(String.init) ?? "Lifetime" }

    // A deliberately narrow allowlist. No identity, countries, dates, taste or journal text.
    var shareText: String {
        let countries = stamps.count == 1 ? "1 country" : "\(stamps.count) countries"
        let count = visits.count == 1 ? "1 visit" : "\(visits.count) visits"
        let areas = regions.count == 1 ? "1 region" : "\(regions.count) regions"
        return "WorldNiche · \(period)\n\(countries) · \(count) · \(areas)"
    }
}
