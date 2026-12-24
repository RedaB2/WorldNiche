import Foundation

/// PhotoKit supplies an instant but no capture time zone. Use only the calendar
/// components that agree across the country's time zones at that instant.
nonisolated struct PhotoCalendar {
    private let zones: [String: [TimeZone]]
    private let calendar: Calendar

    init() throws {
        // Public-domain IANA tzdb 2026f zone.tab, grouped by GlobeCountries ISO
        // codes, including overseas polygons mapped to AU, FR, NL, NO and NZ.
        guard let url = Bundle.main.url(forResource: "photo-time-zones", withExtension: "json") else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        let names = try JSONDecoder().decode([String: [String]].self, from: Data(contentsOf: url))
        zones = names.compactMapValues { identifiers in
            let matches = identifiers.compactMap(TimeZone.init(identifier:))
            // A missing zone could change which day is possible.
            return matches.count == identifiers.count ? matches : nil
        }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = .gmt
        calendar = gregorian
    }

    func date(_ instant: Date, in country: String) -> DateComponents? {
        guard let candidates = zones[country], let first = candidates.first else { return nil }
        var earliest = first.secondsFromGMT(for: instant)
        var latest = earliest
        for zone in candidates.dropFirst() {
            let offset = zone.secondsFromGMT(for: instant)
            earliest = min(earliest, offset)
            latest = max(latest, offset)
        }

        // Shift into local wall time before extracting components in UTC. Only
        // the two extremes can matter, even for countries with many zones.
        let start = instant.addingTimeInterval(Double(earliest))
        let end = instant.addingTimeInterval(Double(latest))
        let parts = calendar.dateComponents([.era, .year, .month, .day], from: start)
        guard parts.era == 1, let year = parts.year, (1...9999).contains(year) else { return nil }
        if earliest != latest && floor(start.timeIntervalSince1970 / 86400) != floor(end.timeIntervalSince1970 / 86400) {
            let other = calendar.dateComponents([.year, .month], from: end)
            guard other.year == year else { return nil }
            return DateComponents(year: year, month: parts.month == other.month ? parts.month : nil)
        }
        return DateComponents(year: year, month: parts.month, day: parts.day)
    }
}
