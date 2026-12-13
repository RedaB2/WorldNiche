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

private final class ReviewTransport: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, url.host == "review.example.invalid",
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
        switch url.lastPathComponent {
        case "country_reviews":
            let review: [String: Any] = [
                "id": revision.uuidString, "country_id": "MA", "rating": 5, "published_at": 1234,
                "trip": "friends", "highlight": "music", "visit_id": visit.uuidString,
                "tip_status": "pending", "tip": "Listen to live music."
            ]
            result = ["count": 1, "rating": 5.0, "mine": review, "reviews": [] as [String]]
        case "review_signals":
            result = ["MA": ["count": 3, "rating": 4.5, "affordable": 1, "moderate": 2, "pricey": 0]]
        case "publish_country_review":
            precondition(Set(body.keys) == ["p_owner","p_country","p_visit","p_previous","p_rating","p_trip",
                "p_highlight","p_budget","p_year","p_tip"])
            precondition(body["p_previous"] as? String == revision.uuidString)
            precondition(body["p_rating"] as? Int == 3)
            precondition(body["p_visit"] as? String == visit.uuidString)
            precondition(body["p_year"] is NSNull && body["p_budget"] is NSNull)
            precondition(body["p_tip"] as? String == "Two lines\nwith a tip.")
            result = ["ok": true]
        case "review_action":
            precondition(body["p_revision"] as? String == revision.uuidString)
            precondition(body["p_action"] as? String == "report_block" && body["p_reason"] as? String == "abuse")
            result = ["ok": true]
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
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: result))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@main struct ReviewChecks {
    @MainActor static func main() async throws {
        let configuration = SocialConfiguration(serviceURL: URL(string: "https://review.example.invalid")!,
            publicAPIKey: "fixture", invitationHost: "example.invalid", privacyPolicyURL: nil, supportURL: nil)
        let session = URLSessionConfiguration.ephemeral
        session.protocolClasses = [ReviewTransport.self]
        let api = SocialAPI(configuration: configuration, transport: URLSession(configuration: session), vault: TestVault())
        let fresh = ReviewDraft(visit: visit)
        precondition(fresh.tip.isEmpty && !fresh.ready && fresh.budget == nil && fresh.year == nil && fresh.rating == 0)
        let feed = try await api.reviews(owner: owner, country: "MA")
        precondition(feed.mine?.tipStatus == "pending" && feed.rating == 5.0 && feed.count == 1)
        let newDraft = ReviewDraft(visit: visit, selectedRating: 4)
        precondition(newDraft.rating == 4 && !newDraft.ready && newDraft.previous == nil && newDraft.tip.isEmpty)
        let invalid = ReviewDraft(visit: visit, selectedRating: 6)
        precondition(invalid.rating == 0 && !invalid.ready)
        var draft = ReviewDraft(visit: visit, editing: feed.mine, selectedRating: 2)
        precondition(draft.rating == 2 && draft.tip == "Listen to live music.")
        draft.rating = 3
        precondition(draft.ready && draft.highlight == .music && draft.trip == .friends && draft.previous == revision)
        for invalid in ["www.example.invalid", "Hi\u{202e}!", String(repeating: "a", count: 501)] {
            draft.tip = invalid
            precondition(!draft.ready)
        }
        draft.tip = "  Two lines\nwith a tip.  "
        do {
            try await api.publishReview(owner: UUID(), country: "MA", draft: draft)
            fatalError("Cross-account post allowed")
        } catch SocialError.signInRequired {}
        try await api.publishReview(owner: owner, country: "MA", draft: draft)
        let signals = try await api.reviewSignals(owner: owner)
        precondition(signals["MA"] == ReviewSignal(count: 3, rating: 4.5, affordable: 1, moderate: 2, pricey: 0))
        try await api.reviewAction(.report(.abuse, block: true), owner: owner, revision: revision)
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
            _ = try await api.reviews(owner: owner, country: "MA")
            fatalError("Signed-out read allowed")
        } catch SocialError.signInRequired {}
        print("PASS: private review drafts, authenticated requests, explicit fields, signals, moderation, postcards and account isolation.")
    }
}
