import Foundation

extension SocialAPI {
    private struct ReviewReceipt: Decodable, Sendable { let ok: Bool }

    func reviewSignals(owner: UUID) async throws -> [String: ReviewSignal] {
        guard currentUserID() == owner else { throw SocialError.signInRequired }
        return try await rpc("review_signals", body: ["p_owner": owner.uuidString])
    }

    func reviews(owner: UUID, country: String) async throws -> ReviewFeed {
        guard currentUserID() == owner else { throw SocialError.signInRequired }
        let feed: ReviewFeed = try await rpc("country_reviews", body: [
            "p_owner": owner.uuidString, "p_country": country
        ])
        guard feed.reviews.allSatisfy({ $0.countryId == country && $0.visitId == nil && $0.tipStatus == nil }),
              feed.mine.map({ $0.countryId == country && $0.visitId != nil }) ?? true
        else { throw SocialError.invalidResponse }
        return feed
    }

    func publishReview(owner: UUID, country: String, draft: ReviewDraft) async throws {
        guard currentUserID() == owner else { throw SocialError.signInRequired }
        guard draft.ready, let trip = draft.trip, let highlight = draft.highlight else { throw SocialError.rejected }
        let response: ReviewReceipt = try await rpc("publish_country_review", body: [
            "p_owner": owner.uuidString, "p_country": country, "p_visit": draft.visit.uuidString,
            "p_previous": draft.previous?.uuidString as Any? ?? NSNull(),
            "p_rating": draft.rating, "p_trip": trip.rawValue, "p_highlight": highlight.rawValue,
            "p_budget": draft.budget as Any? ?? NSNull(), "p_year": draft.year as Any? ?? NSNull(),
            "p_tip": draft.cleanTip
        ])
        guard response.ok else { throw SocialError.rejected }
    }

    func reviewAction(_ action: ReviewAction, owner: UUID, revision: UUID) async throws {
        guard currentUserID() == owner else { throw SocialError.signInRequired }
        var reason: String?
        if case let .report(report, _) = action { reason = report.rawValue }
        let response: ReviewReceipt = try await rpc("review_action", body: [
            "p_owner": owner.uuidString, "p_revision": revision.uuidString,
            "p_action": action.name, "p_reason": reason as Any? ?? NSNull()
        ])
        guard response.ok else { throw SocialError.rejected }
    }
}
