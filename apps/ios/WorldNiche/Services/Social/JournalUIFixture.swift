#if DEBUG && targetEnvironment(simulator)
import UIKit

/// A synthetic service with a long travel history. The app restores it through
/// the usual sync, so a busy Journal takes the same path as a real one.
enum JournalUIFixture {
    static let averages: [String: [String: Double]] = [
        "JP": ["rating": 4.8, "count": 312], "MA": ["rating": 4.7, "count": 198], "FR": ["rating": 4.4, "count": 540],
        "BR": ["rating": 4.6, "count": 120], "US": ["rating": 4.1, "count": 87], "CD": ["rating": 4.2, "count": 3]
    ]

    struct Seed {
        var visits: [VisitChange] = []
        var photos: [[String: Any]] = []
        var content: [String: String] = [:]
        var ranking: CountryRanking?
    }

    /// `journal-60`, `journal-195` and `trips`, or nil for every other mode.
    static func seed(for mode: String, startingAt revision: inout Int) -> Seed? {
        if mode == "trips" {
            // As saved by an import: the last day with photos, or no date at all.
            var seed = Seed()
            for visit in [TravelVisit(countryId: "FR", year: 2024, month: 6, day: 10), TravelVisit(countryId: "FR", year: 2026, month: 5, day: 18),
                          TravelVisit(countryId: "GB")] {
                revision += 1
                seed.visits.append(VisitChange(id: visit.id, revision: Int64(revision), operation: UUID(), deleted: false, payload: visit))
            }
            return seed
        }
        guard mode.hasPrefix("journal-"), let count = Int(mode.dropFirst(8)) else { return nil }
        // Keep the longest names in every size of journal.
        let all = CountryRepository.countries.sorted { $0.id < $1.id }
        let long = all.sorted { ($0.name.count, $0.id) > ($1.name.count, $1.id) }.prefix(6)
        let rest = all.filter { country in !long.contains { $0.id == country.id } }
        let step = max(1, rest.count / max(1, count - long.count))
        let chosen = (Array(long) + stride(from: 0, to: rest.count, by: step).map { rest[$0] }).prefix(count)
        let cities = ["Old Town", "The harbor", "Kyoto", "A village with a very long name near the northern border", "", "Lyon"]
        let memories = ["", "Breakfast at the market, then the slow train along the coast.", "We came back for the music.", ""]
        var seed = Seed()
        var random = 7
        func next(_ limit: Int) -> Int {
            random = (random &* 1103515245 &+ 12345) & 0x7fffffff
            return (random >> 8) % limit
        }
        for (index, country) in chosen.enumerated() {
            // Two long histories, three full albums and some countries without stars.
            let trips = index < 2 ? 14 : 1 + (next(4) == 0 ? 1 + next(4) : 0)
            let stars: Int? = [5, 5, 4, 4, 4, 3, 3, 2, 1, nil][next(10)]
            for trip in 0..<trips {
                revision += 1
                let year = next(9) == 0 ? nil : 2026 - trip - next(6)
                let month = year == nil || next(5) == 0 ? nil : 1 + next(11)
                let visit = TravelVisit(countryId: country.id, year: year, month: month,
                                        day: month == nil || next(3) == 0 ? nil : 1 + next(27), durationDays: 1 + next(20),
                                        rating: stars, memory: memories[next(4)], city: cities[next(6)],
                                        createdAt: Double(1_700_000_000 + index * 100 + trip))
                seed.visits.append(VisitChange(id: visit.id, revision: Int64(revision), operation: UUID(),
                                               deleted: false, payload: visit))
                guard index < 3, trip == 0 else { continue }
                for photo in 0..<TravelPhotoStore.limit {
                    revision += 1
                    let id = UUID().uuidString
                    seed.photos.append(["id": id, "visit_id": visit.id.uuidString, "deleted": false,
                                        "revision": revision, "created_at": Double(1_700_000_000 + photo)])
                    seed.content[id] = (try? TravelPhotoStore.stripped(picture(index * 8 + photo)))?.base64EncodedString()
                }
            }
        }
        seed.ranking = CountryRanking(revision: 1, operation: UUID(), ids: chosen.enumerated().filter { $0.offset % 3 != 0 }.map(\.element.id))
        return seed
    }

    /// Drawn landscapes, never anyone's real photos.
    static func picture(_ index: Int, size: CGSize = CGSize(width: 1200, height: 900)) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let hue = CGFloat(index * 37 % 100) / 100
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(hue: hue, saturation: 0.28, brightness: 0.94, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(hue: 0.11, saturation: 0.45, brightness: 0.98, alpha: 1).setFill()
            let sun = size.height * 0.2
            context.cgContext.fillEllipse(in: CGRect(x: size.width * (0.15 + CGFloat(index % 5) * 0.14), y: size.height * 0.16, width: sun, height: sun))
            for ridge in 0..<4 {
                UIColor(hue: (hue + 0.42).truncatingRemainder(dividingBy: 1), saturation: 0.4,
                        brightness: 0.74 - CGFloat(ridge) * 0.14, alpha: 1).setFill()
                let top = size.height * (0.42 + CGFloat(ridge) * 0.13)
                let shift = CGFloat((index * 53 + ridge * 211) % 400) - 200
                context.cgContext.fillEllipse(in: CGRect(x: -size.width * 0.4 + shift, y: top, width: size.width * 1.8, height: size.height))
            }
        }.jpegData(compressionQuality: 0.7) ?? Data()
    }
}
#endif
