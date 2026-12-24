import Foundation

private let owner = UUID()
private let revision = UUID()
private let visit = UUID()
private let friend = UUID()

private struct TestVault: SocialSessionVault {
    func load() throws -> Data? {
        try JSONEncoder().encode(SocialSession(accessToken: "fixture", refreshToken: "fixture",
            expiresAt: Date().timeIntervalSince1970 + 3600, user: .init(id: owner, email: nil)))
    }
    func save(_ data: Data) throws {}
    func clear() throws {}
}

private final class RatingTransport: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, url.host == "ratings.example.invalid",
              request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture" else {
            fatalError("Only local synthetic fixtures allowed")
        }
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream, data.isEmpty {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 2048)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
        }
        let body = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        precondition(body["p_owner"] as? String == owner.uuidString)
        let result: Any
        var status = 200
        switch url.lastPathComponent {
        case "review_signals":
            result = ["MA": ["count": 3, "rating": 4.5, "affordable": 1, "moderate": 2, "pricey": 0]]
        case "country_ratings":
            precondition(Set(body.keys) == ["p_owner"])
            result = ["JP": ["rating": 4.8, "count": 312], "FR": ["rating": 5, "count": 2], "MA": ["rating": 9, "count": 40]]
        case "rate_country":
            precondition(Set(body.keys) == ["p_owner","p_country","p_rating"], "Nothing but the stars leaves the journal")
            let country = body["p_country"] as! String
            if let code = ["BR": "42501", "XX": "22023", "IT": "PGRST202", "ES": "PT429"][country] {
                status = ["42501": 403, "22023": 400, "PGRST202": 404, "PT429": 429][code]!
                result = ["code": code]
            } else {
                precondition(country == "JP" ? body["p_rating"] as? Int == 4 : body["p_rating"] is NSNull)
                result = ["ok": true]
            }
        case "send_postcard":
            precondition(Set(body.keys) == ["p_owner","p_friend","p_visit","p_country","p_year","p_styles"])
            precondition(body["p_friend"] as? String == friend.uuidString && body["p_visit"] as? String == visit.uuidString)
            precondition(body["p_year"] is NSNull && body["p_styles"] as? [String] == [])
            result = ["ok": true]
        case "friend_postcards":
            result = [["id": revision.uuidString, "name": "A friend", "country_id": "MA", "styles": ["Art"],
                       "sent": true, "shared_at": 1234] as [String: Any]]
        case "revoke_postcard":
            precondition(body["p_card"] as? String == revision.uuidString)
            result = ["ok": true]
        default: fatalError("Unexpected RPC")
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: result))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@main struct RatingChecks {
    @MainActor static func main() async throws {
        let configuration = SocialConfiguration(serviceURL: URL(string: "https://ratings.example.invalid")!,
            publicAPIKey: "fixture", invitationHost: "example.invalid", privacyPolicyURL: nil, supportURL: nil)
        let session = URLSessionConfiguration.ephemeral
        session.protocolClasses = [RatingTransport.self]
        let api = SocialAPI(configuration: configuration, transport: URLSession(configuration: session), vault: TestVault())
        let ratings = try await api.countryRatings(owner: owner)
        precondition(ratings == ["JP": CountryRating(rating: 4.8, count: 312)], "Small groups and bad values are left out")
        try await api.rateCountry(owner: owner, country: "JP", stars: 4)
        try await api.rateCountry(owner: owner, country: "FR", stars: nil)
        for country in ["BR", "XX"] {
            do {
                try await api.rateCountry(owner: owner, country: country, stars: 3)
                fatalError("A refusal looked like success")
            } catch is CountryStarsRefused {}
        }
        // An older service or a rate limit is worth another try later.
        for (country, expected) in [("IT", SocialError.rejected), ("ES", .rateLimited)] {
            do {
                try await api.rateCountry(owner: owner, country: country, stars: 3)
                fatalError("A failure looked like success")
            } catch let error as SocialError { precondition(error == expected) }
        }
        do {
            try await api.rateCountry(owner: UUID(), country: "JP", stars: 4)
            fatalError("Cross-account rating allowed")
        } catch SocialError.signInRequired {}
        let signals = try await api.reviewSignals(owner: owner)
        precondition(signals["MA"] == ReviewSignal(count: 3, rating: 4.5, affordable: 1, moderate: 2, pricey: 0))
        try await api.sendPostcard(owner: owner, recipient: friend, visit: visit, country: "MA", year: nil, styles: [])
        let cards = try await api.friendPostcards(owner: owner)
        precondition(cards.count == 1 && cards[0].sent && cards[0].styles == ["Art"] && cards[0].year == nil)
        try await api.revokePostcard(owner: owner, id: cards[0].id)
        do {
            try await api.sendPostcard(owner: UUID(), recipient: friend, visit: visit, country: "MA", year: nil, styles: [])
            fatalError("Wrong sender accepted")
        } catch SocialError.signInRequired {}
        try await api.forgetSession()
        do {
            _ = try await api.countryRatings(owner: owner)
            fatalError("Signed-out read allowed")
        } catch SocialError.signInRequired {}
        print("PASS: country ratings, refusals, authenticated requests, explicit fields, signals, postcards and account isolation.")
    }
}
