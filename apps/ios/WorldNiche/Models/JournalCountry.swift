import Foundation

/// One country in the Journal. The stars belong to the country, although they
/// are stored on its private visits so older versions can still read them.
struct JournalCountry: Identifiable, Equatable, Sendable {
    let id: String
    let stars: Int?
    /// Position among rated countries only.
    let rank: Int?
    /// Newest first.
    let visits: [TravelVisit]

    static func stars(for visits: [TravelVisit]) -> Int? {
        visits.filter { $0.rating != nil }.min(by: TravelVisit.newestFirst)?.rating
    }

    /// Stars first, then the order made by hand, then the most recent visit.
    static func inOrder(_ visits: [TravelVisit], ranking: [String]) -> [Self] {
        let saved = Dictionary(uniqueKeysWithValues: ranking.enumerated().map { ($1, $0) })
        let countries = Dictionary(grouping: visits, by: \.countryId).map { id, visits in
            let visits = visits.sorted(by: TravelVisit.newestFirst)
            return (id: id, stars: stars(for: visits), saved: saved[id] ?? .max, visits: visits)
        }
        .sorted { left, right in
            if left.stars != right.stars { return (left.stars ?? 0) > (right.stars ?? 0) }
            if left.saved != right.saved { return left.saved < right.saved }
            return TravelVisit.newestFirst(left.visits[0], right.visits[0])
        }
        return countries.enumerated().map { index, country in
            Self(id: country.id, stars: country.stars, rank: country.stars == nil ? nil : index + 1, visits: country.visits)
        }
    }

    /// Rated countries as shown, then any others the person ranked before.
    /// Only the country they just moved off the strings leaves the order.
    static func savedOrder(rated: [String], ranking: [String], unrated: String?) -> [String] {
        let shown = Set(rated)
        return rated + ranking.filter { !shown.contains($0) && $0 != unrated }
    }
}
