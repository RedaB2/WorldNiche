import Foundation

struct FriendPostcard: Decodable, Identifiable, Sendable {
    let id: UUID
    let sent: Bool
    let name: String
    let countryId: String
    let year: Int?
    let styles: [String]
    let sharedAt: TimeInterval
}

/// Only the explicitly previewed fields are accepted here. Photos and memories
/// never enter the in-app postcard transport.
extension SocialAPI {
    private struct PostcardReceipt: Decodable, Sendable { let ok: Bool }

    func sendPostcard(owner: UUID, recipient: UUID, visit: UUID, country: String, year: Int?, styles: [String]) async throws {
        guard currentUserID() == owner else { throw SocialError.signInRequired }
        let result: PostcardReceipt = try await rpc("send_postcard", body: [
            "p_owner": owner.uuidString, "p_friend": recipient.uuidString, "p_visit": visit.uuidString,
            "p_country": country, "p_year": year as Any? ?? NSNull(), "p_styles": styles
        ])
        guard result.ok else { throw SocialError.rejected }
    }

    func friendPostcards(owner: UUID) async throws -> [FriendPostcard] {
        guard currentUserID() == owner else { throw SocialError.signInRequired }
        return try await rpc("friend_postcards", body: ["p_owner": owner.uuidString])
    }

    func revokePostcard(owner: UUID, id: UUID) async throws {
        guard currentUserID() == owner else { throw SocialError.signInRequired }
        let result: PostcardReceipt = try await rpc("revoke_postcard", body: [
            "p_owner": owner.uuidString, "p_card": id.uuidString
        ])
        guard result.ok else { throw SocialError.rejected }
    }
}
