#if DEBUG && targetEnvironment(simulator)
import Foundation

/// The simulator's SocialUIResponses lock serializes access to these records.
struct ReviewUIFixture {
    private var own: [String: [String: Any]] = [:]
    private var hidden = false
    private let peer = UUID().uuidString

    mutating func respond(to path: String, body: [String: Any]) -> [String: Any] {
        let country = body["p_country"] as? String ?? ""
        switch path {
        case "country_reviews":
            let example: [String: Any] = [
                "id": peer, "country_id": country, "rating": 4, "trip": "friends", "highlight": "music",
                "budget": 2, "travel_year": 2025, "published_at": Date.now.addingTimeInterval(-86400 * 14).timeIntervalSince1970,
                "tip": "Ask the musicians where they like to hear live music on a weeknight."
            ]
            let count = (hidden ? 0 : 1) + (own[country] == nil ? 0 : 1)
            let stars = (hidden ? 0 : 4) + (own[country]?["rating"] as? Int ?? 0)
            var feed: [String: Any] = ["count": count, "reviews": hidden ? [] : [example]]
            if count > 0 { feed["rating"] = Double(stars) / Double(count) }
            feed["mine"] = own[country]
            return feed
        case "publish_country_review":
            var record: [String: Any] = [
                "id": UUID().uuidString, "country_id": country, "published_at": Date.now.timeIntervalSince1970
            ]
            for key in ["rating", "trip", "highlight", "budget"] { record[key] = body["p_\(key)"] }
            record["travel_year"] = body["p_year"]
            record["visit_id"] = body["p_visit"]
            if let tip = body["p_tip"] as? String, !tip.isEmpty {
                record["tip"] = tip
                record["tip_status"] = "pending"
            }
            own[country] = record
            return ["ok": true]
        case "review_action":
            if body["p_action"] as? String == "delete" {
                own = own.filter { $0.value["id"] as? String != body["p_revision"] as? String }
            } else { hidden = true }
            return ["ok": true]
        default: return [:]
        }
    }
}
#endif
