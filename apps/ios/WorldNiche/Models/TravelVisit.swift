import Foundation

/// A deliberate visit. Calendar components describe the trip as remembered,
/// independent of time zone. createdAt is for stable ordering, never a travel date.
struct TravelVisit: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var countryId: String
    var year: Int?
    var month: Int?
    var day: Int?
    var durationDays: Int?
    var rating: Int?
    var budget: Int?
    var styles: [String] = []
    var memory = ""
    var city = ""
    // Millisecond precision survives JSON number conversions on the wire.
    var createdAt = (Date().timeIntervalSince1970 * 1000).rounded() / 1000

    private static let countries = Set(CountryRepository.countries.map(\.id))

    func isValid(asOf now: Date = .now) -> Bool {
        guard Self.countries.contains(countryId),
              createdAt.isFinite, (0...253402300799).contains(createdAt),
              (1...36500).contains(durationDays ?? 1), (1...5).contains(rating ?? 1),
              (1...3).contains(budget ?? 1), memory.unicodeScalars.count <= 4000,
              city.unicodeScalars.count <= 120, !memory.unicodeScalars.contains("\0"), !city.unicodeScalars.contains("\0"),
              styles.count <= 20, styles.allSatisfy({ (1...50).contains($0.unicodeScalars.count) && !$0.unicodeScalars.contains("\0") }),
              Set(styles).count == styles.count else { return false }
        guard let year else { return month == nil && day == nil }
        guard (1...9999).contains(year), day == nil || month != nil else { return false }
        var calendar = Calendar(identifier: .gregorian)
        // Like sync_travel_visits, accept a day that has already begun anywhere.
        // A traveler’s calendar day may be ahead of the device reviewing it.
        calendar.timeZone = TimeZone(secondsFromGMT: 14 * 3600)!
        let first = DateComponents(year: year, month: month ?? 1, day: day ?? 1)
        guard first.isValidDate(in: calendar), let date = calendar.date(from: first) else { return false }
        return calendar.compare(date, to: now, toGranularity: .day) != .orderedDescending
    }

    static func latestEntryTimes(_ visits: [Self]) -> [String: Date] {
        Dictionary(visits.map { ($0.countryId, Date(timeIntervalSince1970: $0.createdAt)) },
                   uniquingKeysWith: max)
    }

    static func newestFirst(_ lhs: Self, _ rhs: Self) -> Bool {
        let left = (lhs.year ?? 0, lhs.month ?? 0, lhs.day ?? 0, lhs.createdAt)
        let right = (rhs.year ?? 0, rhs.month ?? 0, rhs.day ?? 0, rhs.createdAt)
        return left == right ? lhs.id.uuidString > rhs.id.uuidString : left > right
    }
}

/// Inclusive calendar days for duplicate checks only. A partial date could
/// start anywhere in its month or year. Never infer a saved duration.
struct PhotoVisitWindow {
    let first: Int
    let last: Int
    let precise: Bool

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    init?(_ date: DateComponents, duration: Int = 1) {
        guard let year = date.year,
              let start = Self.calendar.date(from: DateComponents(year: year, month: date.month ?? 1, day: date.day ?? 1)),
              let period = Self.calendar.dateInterval(of: date.month == nil ? .year : date.day == nil ? .month : .day,
                                                      for: start) else { return nil }
        precise = date.day != nil
        first = Int(period.start.timeIntervalSince1970 / 86400)
        last = Int(period.end.timeIntervalSince1970 / 86400) - 1 + duration - 1
    }

    init?(observations: [DateComponents]) {
        // A time-zone ambiguity shouldn't expand an otherwise known day to
        // an entire month. Fall back to partial dates only if necessary.
        let precise = observations.filter { $0.day != nil }
        let windows = (precise.isEmpty ? observations : precise).compactMap { Self($0) }
        guard let start = windows.map(\.first).min(), let end = windows.map(\.last).max() else { return nil }
        self.precise = !precise.isEmpty
        first = start
        last = end
    }

    // The first photo might follow arrival by a day or two. Four UTC
    // day boundaries between stays can mean only three local calendar days.
    // Partial dates already cover an entire month or year.
    static func mayOverlap(_ lhs: Self?, _ rhs: Self?) -> Bool {
        guard let lhs, let rhs else { return true }
        let margin = lhs.precise && rhs.precise ? 2 : 0
        return lhs.first <= rhs.last + margin && rhs.first <= lhs.last + margin
    }
}

extension TravelVisit {
    var photoWindow: PhotoVisitWindow? {
        PhotoVisitWindow(DateComponents(year: year, month: month, day: day), duration: durationDays ?? 1)
    }

    func canRefineDate(with date: DateComponents) -> Bool {
        guard day == nil, date.year != nil else { return false }
        guard let year else { return true }
        guard date.year == year, date.month != nil else { return false }
        return month == nil || (date.month == month && date.day != nil)
    }
}
