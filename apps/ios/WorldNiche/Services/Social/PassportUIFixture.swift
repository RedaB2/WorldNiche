#if DEBUG && targetEnvironment(simulator)
import Foundation

/// Synthetic pairs live only in the intercepted simulator transport, under
/// SocialUIResponses' lock. All grant IDs remain stable across refreshes.
struct PassportUIFixture {
    private static let jun = "33333333-3333-4333-8333-333333333333"
    private static let lina = "44444444-4444-4444-8444-444444444444"
    private static let sam = "55555555-5555-4555-8555-555555555555"

    static func visits(for mode: String) -> [String]? {
        switch mode {
        case "passports-empty": []
        case "passports-single": ["JP"]
        case "passports-shelf": ["JP", "MA", "FR", "IT", "BR"]
        case "passports-many": ["JP", "MA", "FR", "IT", "BR", "KR", "US", "GR", "PT", "NZ", "LB", "CA"]
        default: nil
        }
    }

    static let linaPhoto = "\(lina)/44444444-4444-4444-8444-444444444444.jpg"
    static let samPhoto = "\(sam)/55555555-5555-4555-8555-555555555555.jpg"

    static func profiles(photo: String, portraits: Bool) -> [[String: Any]] {
        var friends: [[String: Any]] = [
            ["id": jun, "display_name": "Jun", "avatar": "wave", "avatar_path": photo],
            ["id": lina, "display_name": "Lina", "avatar": "sun"],
            // A legacy exploration opt-in with no travel grants.
            ["id": sam, "display_name": "Sam", "avatar": "leaf",
             "share_exploration": true, "country_ids": ["JP", "MA"], "explored_count": 2]
        ]
        if portraits {
            friends[1]["avatar_path"] = linaPhoto
            friends[2]["avatar_path"] = samPhoto
        }
        return friends
    }

    private struct Pair {
        var version = UUID().uuidString
        var received = [[String: Any]]()
        var sent = [[String: Any]]()
        var countries: [String]?
        var explored = 0
    }

    private var pairs = [String: Pair]()
    var ownCountries = ["GR", "JP", "MA"]
    var featured = [String]()

    init(demo: Bool = false, manual: Bool = false) {
        pairs[Self.jun] = Pair()
        guard demo else { return }
        pairs[Self.sam] = Pair()
        if !manual {
            pairs[Self.jun] = Pair(countries: ["IS", "KR", "MA", "MX", "NZ", "PE", "PT"], explored: 24)
            pairs[Self.lina] = Pair(countries: ["CA", "FR", "IT"], explored: 16)
            return
        }

        func stamp(_ country: String, _ year: Int?, _ month: Int?, _ styles: [String]) -> [String: Any] {
            var value: [String: Any] = ["id": UUID().uuidString, "country_id": country, "styles": styles]
            value["year"] = year
            value["month"] = month
            return value
        }
        pairs[Self.jun] = Pair(received: [
            stamp("MA", 2026, 11, ["Music"]),
            stamp("PT", 2026, 9, ["Food", "Beach"]),
            stamp("MX", 2026, 4, ["Art"]),
            stamp("MA", 2025, 10, ["History"]),
            stamp("IS", 2025, 3, ["Nature"]),
            stamp("KR", 2024, 8, ["Cities"]),
            stamp("PE", 2023, nil, ["Adventure"]),
            stamp("NZ", nil, nil, [])
        ])
        pairs[Self.lina] = Pair(received: [
            stamp("IT", 2026, 6, ["Food"]),
            stamp("FR", 2024, nil, ["Art"]),
            stamp("CA", nil, nil, [])
        ])
    }

    mutating func respond(to path: String, body: [String: Any]) -> [String: Any] {
        switch path {
        case "friend_passports":
            let rows = pairs.keys.sorted().map { friend -> [String: Any] in
                let pair = pairs[friend]!
                var row: [String: Any] = ["friend_id": friend, "version": pair.version, "received": pair.received, "sent": pair.sent]
                if let countries = pair.countries {
                    row["theirs"] = ["countries": countries, "explored_count": pair.explored,
                                     "featured": friend == Self.jun ? ["PT", "MA"] : []] as [String: Any]
                    row["mine"] = ["countries": ownCountries, "explored_count": 12, "featured": featured] as [String: Any]
                }
                return row
            }
            return ["passports": rows, "more": false]
        case "share_passport_visit":
            guard let friend = body["p_friend"] as? String, var pair = pairs[friend],
                  body["p_version"] as? String == pair.version else { return ["ok": false] }
            var stamp: [String: Any] = ["id": UUID().uuidString]
            stamp["visit_id"] = body["p_visit"]
            stamp["country_id"] = body["p_country"]
            for key in ["year", "month", "styles"] { stamp[key] = body["p_\(key)"] }
            pair.sent.append(stamp)
            pair.version = UUID().uuidString
            pairs[friend] = pair
            return ["ok": true]
        case "revoke_passport_visit":
            guard let id = body["p_stamp"] as? String else { return ["ok": false] }
            for (friend, pair) in pairs where pair.sent.contains(where: { $0["id"] as? String == id }) {
                pairs[friend]?.sent.removeAll { $0["id"] as? String == id }
                pairs[friend]?.version = UUID().uuidString
                return ["ok": true]
            }
            return ["ok": false]
        default: return [:]
        }
    }
}
#endif
