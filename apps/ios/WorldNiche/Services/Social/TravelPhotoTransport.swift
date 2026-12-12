import Foundation

extension SocialAPI: TravelPhotoSyncing {
    func sendPhoto(_ request: PhotoRequest, owner: UUID) async throws -> PhotoResponse {
        guard currentUserID() == owner else { throw SocialError.signInRequired }
        var body: [String: Any] = ["p_owner": owner.uuidString]
        switch request {
        case .list(let cursor):
            body["p_action"] = "list"
            body["p_since"] = cursor
        case .fetch(let id):
            body["p_action"] = "fetch"
            body["p_id"] = id.uuidString
        case .upload(let item, let bytes):
            body["p_action"] = "upload"
            body["p_id"] = item.id.uuidString
            body["p_visit"] = item.visitID.uuidString
            body["p_created"] = item.createdAt
            body["p_content"] = bytes.base64EncodedString()
        case .remove(let id, let visit):
            body["p_action"] = "remove"
            body["p_id"] = id.uuidString
            body["p_visit"] = visit.uuidString
        }
        return try await rpc("travel_photos", body: body)
    }
}
