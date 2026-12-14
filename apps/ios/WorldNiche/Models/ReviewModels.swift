import Foundation

struct ReviewSignal: Codable, Equatable, Sendable {
    let count: Int
    let rating: Double
    let affordable: Int
    let moderate: Int
    let pricey: Int
}

enum ReviewTrip: String, Codable, CaseIterable, Sendable {
    case solo, couple, friends, family, work, other
}

enum ReviewHighlight: String, Codable, CaseIterable, Sendable {
    case food, art, music, nature, history, people, beaches, cities
}

enum ReviewReport: String, CaseIterable, Sendable {
    case spam, abuse, misleading, other
}

struct CountryReview: Decodable, Identifiable, Sendable {
    let id: UUID
    let countryId: String
    let rating: Int
    let trip: ReviewTrip
    let highlight: ReviewHighlight
    let budget: Int?
    let travelYear: Int?
    let tip: String?
    let publishedAt: TimeInterval

    // These keys are only included on the signed-in author's own record.
    let visitId: UUID?
    let tipStatus: String?
    let hidden: Bool?
}

struct ReviewFeed: Decodable, Sendable {
    let count: Int
    let rating: Double?
    let mine: CountryReview?
    let reviews: [CountryReview]
}

/// No dependency on journal fields, exploration status or private visit text.
/// Edits start from the published review or its own pending submission.
struct ReviewDraft: Identifiable, Sendable {
    let id = UUID()
    let previous: UUID?
    var visit: UUID
    var rating: Int
    var trip: ReviewTrip?
    var highlight: ReviewHighlight?
    var budget: Int?
    var year: Int?
    var tip: String

    init(visit: UUID, editing review: CountryReview? = nil, selectedRating: Int? = nil) {
        self.visit = visit
        previous = review?.id
        rating = selectedRating.flatMap { (1...5).contains($0) ? $0 : nil } ?? review?.rating ?? 0
        trip = review?.trip
        highlight = review?.highlight
        budget = review?.budget
        year = review?.visitId == visit ? review?.travelYear : nil
        tip = review?.tip ?? ""
    }

    var cleanTip: String { tip.trimmingCharacters(in: .whitespacesAndNewlines) }
    var validTip: Bool {
        cleanTip.unicodeScalars.count <= 500 && cleanTip.range(
            of: #"(?i)https?://|www\.|[\x00-\x09\x0B-\x1F\x7F\u200B-\u200F\u202A-\u202E\u2060-\u206F]"#,
            options: .regularExpression
        ) == nil
    }
    var ready: Bool {
        (1...5).contains(rating) && trip != nil && highlight != nil && (1...3).contains(budget ?? 1) && validTip
    }
}

enum ReviewAction: Sendable {
    case delete, block, report(ReviewReport, block: Bool)

    var blocksTraveler: Bool {
        switch self {
        case .block, .report(_, true): true
        default: false
        }
    }

    var name: String {
        switch self {
        case .delete: "delete"
        case .block: "block"
        case .report(_, let block): block ? "report_block" : "report"
        }
    }
}
