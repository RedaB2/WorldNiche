import Foundation

/// What travelers in earlier versions said a country costs. Where next uses it.
struct ReviewSignal: Codable, Equatable, Sendable {
    let count: Int
    let rating: Double
    let affordable: Int
    let moderate: Int
    let pricey: Int
}

/// The average of travelers' stars. The service leaves out small groups.
struct CountryRating: Codable, Equatable, Sendable {
    let rating: Double
    let count: Int

    var isValid: Bool { count >= 3 && (1...5).contains(rating) }
}

/// Stars waiting to count toward the average. Each new choice has its own
/// operation, so a late reply can never clear a newer one.
struct UnsentStars: Codable, Equatable, Sendable {
    var operation = UUID()
    let stars: Int?
}

/// Sends one country's stars for the average. No visit details are included.
protocol CountryStarsSending: Sendable {
    func rateCountry(owner: UUID, country: String, stars: Int?) async throws
}

/// The service will never accept these stars, for example from an account that
/// can't share. Anything else is worth another try later.
struct CountryStarsRefused: Error {}
