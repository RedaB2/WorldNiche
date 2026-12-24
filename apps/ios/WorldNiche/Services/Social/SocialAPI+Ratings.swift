import Foundation

extension SocialAPI: CountryStarsSending {
    private struct RatingReceipt: Decodable, Sendable { let ok: Bool }

    func reviewSignals(owner: UUID) async throws -> [String: ReviewSignal] {
        guard currentUserID() == owner else { throw SocialError.signInRequired }
        return try await rpc("review_signals", body: ["p_owner": owner.uuidString])
    }

    func countryRatings(owner: UUID) async throws -> [String: CountryRating] {
        guard currentUserID() == owner else { throw SocialError.signInRequired }
        let ratings: [String: CountryRating] = try await rpc("country_ratings", body: ["p_owner": owner.uuidString])
        return ratings.filter(\.value.isValid)
    }

    func rateCountry(owner: UUID, country: String, stars: Int?) async throws {
        guard currentUserID() == owner else { throw SocialError.signInRequired }
        let receipt: RatingReceipt = try await rpc("rate_country", body: [
            "p_owner": owner.uuidString, "p_country": country, "p_rating": stars as Any? ?? NSNull()
        ])
        guard receipt.ok else { throw SocialError.invalidResponse }
    }
}
