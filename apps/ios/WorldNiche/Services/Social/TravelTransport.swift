import Foundation

extension SocialAPI: TravelSyncing {
    func syncVisits(owner: UUID, since: Int64, changes: [VisitChange], ranking: CountryRanking?) async throws -> VisitPage {
        guard currentUserID() == owner else { throw SocialError.signInRequired }
        // Visit payload keys use the same spelling locally, in transit and at rest.
        let body = try JSONSerialization.jsonObject(with: JSONEncoder().encode(changes))
        var parameters: [String: Any] = ["p_owner": owner.uuidString, "p_since": since, "p_changes": body]
        if let ranking { parameters["p_ranking"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ranking)) }
        return try await rpc("sync_travel_visits", body: parameters)
    }
}
