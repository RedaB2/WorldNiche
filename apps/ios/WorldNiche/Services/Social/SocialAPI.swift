import Foundation
import Security

enum PassportError: Error { case unsupported }

struct SocialSession: Codable, Sendable {
    struct User: Codable, Sendable {
        struct Identity: Codable, Sendable {
            struct Details: Codable, Sendable { let sub: String? }
            let provider: String
            let identityData: Details?
        }
        let id: UUID
        let email: String?
        let identities: [Identity]?
        init(id: UUID, email: String?, identities: [Identity]? = nil) {
            self.id = id; self.email = email; self.identities = identities
        }
        var appleUserID: String? { identities?.first { $0.provider == "apple" }?.identityData?.sub }
        var hasAppleIdentity: Bool { identities?.contains { $0.provider == "apple" } == true }
    }
    let accessToken: String
    let refreshToken: String
    let expiresAt: Double
    let user: User
}

protocol SocialSessionVault: Sendable {
    func load() throws -> Data?
    func save(_ data: Data) throws
    func clear() throws
}

struct KeychainSessionVault: SocialSessionVault {
    private let service = "io.worldniche.app.social"
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: "session"]
    }
    func load() throws -> Data? {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw SocialError.storageFailure }
        return result as? Data
    }
    func save(_ data: Data) throws {
        let updates = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, updates as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw SocialError.storageFailure }
        } else if status != errSecSuccess { throw SocialError.storageFailure }
    }
    func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw SocialError.storageFailure }
    }
}

/// UserDefaults is thread-safe. Only a boolean crosses the boundary between
/// Keychain restoration at startup and session cleanup on the API actor.
private struct SessionClearMarker: @unchecked Sendable {
    private static let key = "niche.social.sessionClearPending"
    let defaults: UserDefaults

    var isPending: Bool { defaults.bool(forKey: Self.key) }

    func clear(_ vault: any SocialSessionVault) throws {
        defaults.set(true, forKey: Self.key)
        try vault.clear()
        defaults.removeObject(forKey: Self.key)
    }
}

/// Authentication and transport stay separate from the UI. Tokens only live in Keychain.
actor SocialAPI {
    private let configuration: SocialConfiguration
    private let transport: URLSession
    private let vault: any SocialSessionVault
    private let clearMarker: SessionClearMarker
    private var session: SocialSession?
    private var refreshTask: Task<SocialSession, Error>?
    private var refreshTaskID: UUID?
    private var generation = UUID()
    private var storageFailed = false
    // A background upload can be the first call to learn a session has ended.
    @MainActor var onSessionExpiry: (@MainActor @Sendable (UUID) -> Void)?

    @MainActor init(configuration: SocialConfiguration, transport: URLSession = SocialAPI.makePrivateTransport(),
         vault: any SocialSessionVault = KeychainSessionVault(), defaults: UserDefaults = .standard) {
        self.configuration = configuration
        self.transport = transport
        self.vault = vault
        let marker = SessionClearMarker(defaults: defaults)
        self.clearMarker = marker
        do {
            // A failed or interrupted erase always wins over an old credential.
            // Even after a successful retry, stay signed out until a fresh login.
            if marker.isPending { try marker.clear(vault) }
            else if let data = try vault.load() { session = try JSONDecoder().decode(SocialSession.self, from: data) }
        } catch { storageFailed = true }
    }

    private static func makePrivateTransport() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }

    var storageUnavailable: Bool { storageFailed }

    // A refresh rejection must close the gate before the first private frame.
    // Temporary transport failures leave the Keychain owner available offline.
    func validateRestoredSession(owner: UUID) async throws {
        guard let session, session.user.id == owner, !session.refreshToken.isEmpty,
              !session.accessToken.isEmpty else { throw SocialError.signInRequired }
        if session.expiresAt <= Date().timeIntervalSince1970 {
            do { _ = try await validToken() }
            catch let error as HTTPFailure where error.status == 429 || error.status >= 500 {
                throw SocialError.unavailable
            }
        }
        guard self.session?.user.id == owner else { throw CancellationError() }
    }

    func ensurePrivateAccount(owner: UUID) async throws {
        guard session?.user.id == owner else { throw CancellationError() }
        let created: UUID = try await rpc("ensure_private_account", body: [:])
        guard created == owner else { throw SocialError.invalidResponse }
    }

    func currentUserID() -> UUID? { session?.user.id }
    func currentAppleUserID() -> String? { session?.user.appleUserID }
    func hasAppleIdentity() -> Bool { session?.user.hasAppleIdentity == true }

    func signInWithApple(identityToken: String, nonce: String) async throws -> UUID {
        guard !identityToken.isEmpty, !nonce.isEmpty else { throw SocialError.appleSignInFailed }
        return try await signIn(path: "auth/v1/token", query: "grant_type=id_token",
                                body: ["provider": "apple", "id_token": identityToken, "nonce": nonce], invalidCredential: .appleSignInFailed)
    }

    func linkAppleIdentity(identityToken: String, nonce: String) async throws {
        guard !identityToken.isEmpty, !nonce.isEmpty else { throw SocialError.appleSignInFailed }
        guard let owner = session?.user.id else { throw SocialError.signInRequired }
        let current = generation
        let data = try await authenticated(path: "auth/v1/token", query: "grant_type=id_token",
                                           body: ["provider": "apple", "id_token": identityToken,
                                                  "nonce": nonce, "link_identity": true])
        let linked = try Self.decodeSession(data)
        guard generation == current, session?.user.id == owner else { throw CancellationError() }
        guard linked.user.id == owner, linked.user.hasAppleIdentity else { throw SocialError.invalidResponse }
        try persist(linked)
    }

    private func signIn(path: String, query: String? = nil, body: [String: Any], invalidCredential: SocialError) async throws -> UUID {
        if clearMarker.isPending { try clearSession() }
        guard !storageFailed else { throw SocialError.storageFailure }
        generation = UUID()
        refreshTask?.cancel()
        refreshTask = nil
        refreshTaskID = nil
        let currentGeneration = generation
        let data: Data
        do { data = try await request(path: path, query: query, body: body, token: nil) }
        catch let error as HTTPFailure {
            guard currentGeneration == generation else { throw CancellationError() }
            throw Self.authenticationError(error, invalidCredential: invalidCredential)
        }
        let result = try Self.decodeSession(data)
        guard currentGeneration == generation else { throw CancellationError() }
        try persist(result)
        return result.user.id
    }

    func profile() async throws -> ExplorerProfile? {
        try await rpc("get_my_profile", body: [:])
    }

    func supportsPrivateReading() async throws -> Bool {
        try await rpc("supports_private_reading", body: [:])
    }

    func updateProfile(name: String, avatar: String, sharing: Bool?) async throws -> ExplorerProfile {
        try await rpc("update_my_profile", body: ["p_display_name": name, "p_avatar": avatar, "p_share_exploration": (sharing as Any?) ?? NSNull()])
    }

    func checkProfileContent() async throws -> ExplorerProfile {
        let data = try await authenticated(path: "functions/v1/moderate-profile", body: [:])
        return try Self.decoder().decode(ExplorerProfile.self, from: data)
    }

    func whereNext(owner: UUID, request: Data) async throws -> Data {
        guard session?.user.id == owner, !Task.isCancelled,
              let body = try JSONSerialization.jsonObject(with: request) as? [String: Any],
              body["owner"] as? String == owner.uuidString else { throw CancellationError() }
        return try await authenticated(path: "functions/v1/where-next", body: body)
    }

    func setProfileCheckConsent(enabled: Bool) async throws -> ExplorerProfile {
        try await rpc("set_profile_check_consent", body: ["p_enabled": enabled])
    }

    /// Uploads a new immutable object, then submits it for profile review.
    /// A lost commit response is reconciled before deleting any uploaded object.
    func updateProfilePhoto(_ data: Data?) async throws -> ExplorerProfile {
        guard let userID = session?.user.id else { throw SocialError.signInRequired }
        let requestGeneration = generation
        let previous = try await profile()
        guard generation == requestGeneration, session?.user.id == userID else { throw CancellationError() }
        let path: String?
        if let data {
            guard AvatarPhotoReference.isValidJPEG(data) else { throw SocialError.invalidPhoto }
            let newPath = "\(userID.uuidString.lowercased())/\(UUID().uuidString.lowercased()).jpg"
            _ = try await authenticated(path: "storage/v1/object/\(AvatarPhotoReference.bucket)/\(newPath)", body: [:], rawData: data, contentType: "image/jpeg")
            path = newPath
        } else { path = nil }
        guard generation == requestGeneration, session?.user.id == userID else { throw CancellationError() }
        let updated: ExplorerProfile
        do {
            updated = try await rpc("set_profile_avatar", body: ["p_path": path as Any? ?? NSNull()])
        } catch {
            guard generation == requestGeneration, session?.user.id == userID else { throw CancellationError() }
            if let verified = try? await profile() {
                guard generation == requestGeneration, session?.user.id == userID else { throw CancellationError() }
                if photoSubmissionMatches(verified, path: path) {
                    await removeUnreferencedPhotos(from: previous, after: verified)
                    return verified
                }
                if let path, !verified.referencesPhoto(path) { try? await removePhotoObject(path) }
            }
            throw error
        }
        guard generation == requestGeneration, session?.user.id == userID else { throw CancellationError() }
        guard updated.id == userID, photoSubmissionMatches(updated, path: path) else { throw SocialError.invalidResponse }
        await removeUnreferencedPhotos(from: previous, after: updated)
        return updated
    }

    private func photoSubmissionMatches(_ profile: ExplorerProfile, path: String?) -> Bool {
        if let path { return profile.referencesPhoto(path) }
        return profile.avatarPath == nil && profile.pendingAvatarPath == nil
    }

    private func removeUnreferencedPhotos(from previous: ExplorerProfile?, after updated: ExplorerProfile) async {
        let paths = Set([previous?.avatarPath, previous?.pendingAvatarPath].compactMap { $0 })
        for path in paths where !updated.referencesPhoto(path) { try? await removePhotoObject(path) }
    }

    func avatarData(path: String) async throws -> Data {
        guard AvatarPhotoReference.isValidPath(path) else { throw SocialError.invalidPhoto }
        // A fresh URL also bypasses legacy CDN entries made before cache control was corrected.
        let data = try await authenticated(path: "storage/v1/object/authenticated/\(AvatarPhotoReference.bucket)/\(path)", query: "cacheNonce=\(UUID().uuidString)", body: [:], method: "GET")
        guard AvatarPhotoReference.isValidJPEG(data) else { throw SocialError.invalidPhoto }
        return data
    }

    private func removePhotoObject(_ path: String) async throws {
        guard AvatarPhotoReference.isValidPath(path) else { throw SocialError.invalidPhoto }
        _ = try await authenticated(path: "storage/v1/object/\(AvatarPhotoReference.bucket)", body: ["prefixes": [path]], method: "DELETE")
    }

    func syncJournal(owner: UUID, device: UUID, changes: [JournalChange]) async throws
        -> (entries: [JournalEntry], sent: [JournalChange]) {
        guard session?.user.id == owner, !Task.isCancelled else { throw CancellationError() }
        var sent = changes
        if changes.contains(where: { $0.field == "explored" }) {
            // A cached opt-out cannot guarantee that another device hasn't
            // enabled the legacy projection. Confirm privacy on each upload.
            let current = generation
            let privateReading = (try? await supportsPrivateReading()) == true
            guard current == generation, session?.user.id == owner, !Task.isCancelled else { throw CancellationError() }
            if !privateReading { sent.removeAll { $0.field == "explored" } }
        }
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let payload = try JSONSerialization.jsonObject(with: encoder.encode(sent))
        let result: JournalSyncResult = try await rpc("sync_journal", body: ["p_owner": owner.uuidString, "p_device": device.uuidString, "p_changes": payload])
        return (result.entries, sent)
    }

    func friends() async throws -> [ExplorerFriend] { try await rpc("list_friends", body: [:]) }

    func quizStandings(owner: UUID) async throws -> QuizStandings {
        guard session?.user.id == owner else { throw SocialError.signInRequired }
        return try await rpc("quiz_standings", body: [:])
    }

    func submitQuiz(owner: UUID, day: String, choice: String) async throws -> QuizAttempt {
        try await rpc("submit_quiz", body: ["p_owner": owner.uuidString, "p_day": day, "p_choice": choice])
    }

    func publishedQuiz() async throws -> QuizQuestion? {
        let data = try await request(path: "rest/v1/rpc/today_quiz", body: [:], token: nil)
        return try Self.decoder().decode(QuizQuestion?.self, from: data)
    }

    func setQuizReminder(installation: UUID, token: String?, sandbox: Bool, zone: String,
                         enabled: Bool, completed: String?, owner: UUID?) async throws {
        let body: [String: Any] = ["p_installation": installation.uuidString, "p_token": token as Any? ?? NSNull(),
            "p_sandbox": sandbox, "p_zone": zone, "p_enabled": enabled,
            "p_completed": completed as Any? ?? NSNull(), "p_owner": owner?.uuidString as Any? ?? NSNull()]
        let path = "rest/v1/rpc/set_quiz_reminder"
        if let owner {
            guard session?.user.id == owner else { throw SocialError.signInRequired }
            _ = try await authenticated(path: path, body: body)
        } else {
            _ = try await request(path: path, body: body, token: nil)
        }
    }

    struct CreatedInvite: Decodable, Sendable { let token: String; let expiresAt: String }
    func createInvite(owner: UUID) async throws -> CreatedInvite {
        guard currentUserID() == owner else { throw SocialError.signInRequired }
        return try await rpc("create_passport_invite", body: ["p_owner": owner.uuidString])
    }

    struct InvitePreview: Decodable, Sendable {
        let status: String
        let displayName: String?
        let avatar: String?
        let expiresAt: String?
        let alreadyFriends: Bool?
        let sharesPassport: Bool?
    }
    func previewInvite(_ token: String) async throws -> InvitePreview {
        try await rpc("preview_invite", body: ["p_token": token])
    }
    struct AcceptResult: Decodable, Sendable { let status: String; let friendId: UUID? }
    func acceptInvite(_ token: String, owner: UUID) async throws -> AcceptResult {
        guard currentUserID() == owner else { throw SocialError.signInRequired }
        return try await rpc("accept_invite", body: ["p_token": token])
    }
    func connectFriend(_ token: String, owner: UUID) async throws -> AcceptResult {
        guard currentUserID() == owner else { throw SocialError.signInRequired }
        return try await rpc("connect_friend", body: ["p_token": token, "p_owner": owner.uuidString])
    }

    private struct Acknowledgement: Decodable, Sendable { let ok: Bool }
    func revokeInvites() async throws {
        let result: Acknowledgement = try await rpc("revoke_invites", body: [:])
        guard result.ok else { throw SocialError.rejected }
    }
    func removeFriend(_ id: UUID, block: Bool = false) async throws {
        let result: Acknowledgement = try await rpc(block ? "block_user" : "remove_friend", body: ["p_user_id": id.uuidString])
        guard result.ok else { throw SocialError.rejected }
    }
    func report(_ id: UUID, reason: String, details: String = "") async throws {
        let details = details.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ProfileReportReason(rawValue: reason) != nil, details.count <= ProfileReportReason.detailsLimit else { throw SocialError.rejected }
        let result: Acknowledgement = try await rpc("report_user", body: ["p_user_id": id.uuidString, "p_reason": reason, "p_details": details])
        guard result.ok else { throw SocialError.rejected }
    }

    func exportData() async throws -> Data { try await authenticated(path: "rest/v1/rpc/export_my_data", body: [:]) }

    struct DeletionResult: Decodable, Sendable {
        let deleted: Bool
        let appleRevocation: String?
        var credentialCleanupPending = false

        private enum CodingKeys: String, CodingKey { case deleted, appleRevocation }
    }
    @discardableResult
    func deleteAccount(appleAuthorizationCode: String? = nil, appleNonce: String? = nil, appleManualRevocation: Bool = false) async throws -> DeletionResult {
        guard let session else { throw SocialError.signInRequired }
        let requestGeneration = generation
        // A still-valid JWT can confirm an already-completed deletion after a
        // lost response. Refreshing it first would fail for the removed account.
        let token = session.expiresAt > Date().timeIntervalSince1970
            ? session.accessToken : try await validToken()
        guard generation == requestGeneration, self.session?.user.id == session.user.id else { throw CancellationError() }
        let data: Data
        var body: [String: Any] = [:]
        if let appleAuthorizationCode { body["apple_authorization_code"] = appleAuthorizationCode }
        if let appleNonce { body["apple_nonce"] = appleNonce }
        if appleManualRevocation { body["apple_manual_revocation"] = true }
        do { data = try await request(path: "functions/v1/delete-account", body: body, token: token) }
        catch let error as HTTPFailure {
            guard generation == requestGeneration, self.session?.user.id == session.user.id else { throw CancellationError() }
            switch error.status {
            case 409 where error.code == "apple_reauthentication_required": throw SocialError.appleReauthenticationRequired
            case 401, 403: throw SocialError.signInRequired
            case 429: throw SocialError.rateLimited
            case 500...599: throw SocialError.unavailable
            default: throw SocialError.rejected
            }
        }
        guard generation == requestGeneration, self.session?.user.id == session.user.id else { throw CancellationError() }
        var result = try Self.decoder().decode(DeletionResult.self, from: data)
        guard result.deleted else { throw SocialError.rejected }
        // The server confirmed deletion. A locked Keychain leaves the clear
        // marker in place, so retry only device cleanup on the next launch.
        do { try clearSession() }
        catch { result.credentialCleanupPending = true }
        return result
    }

    func signOut() async throws {
        // Clear local authority first, including when the service is offline.
        let token = session?.accessToken
        try clearSession()
        if let token {
            _ = try? await request(path: "auth/v1/logout", query: "scope=local", body: [:], token: token)
        }
    }

    func forgetSession() throws { try clearSession() }

    /// Apple has definitively revoked this identity. Attempt to end the hosted
    /// session, but remove local access even when the network is unavailable.
    @discardableResult
    func revokeAppleSession(userID: String) async throws -> Bool {
        guard let session, session.user.appleUserID == userID else { return false }
        var storageError: (any Error)?
        do { try clearSession() }
        catch { storageError = error }
        let requestGeneration = generation
        _ = try? await request(path: "auth/v1/logout", query: "scope=local", body: [:], token: session.accessToken)
        guard generation == requestGeneration else { return false }
        if let storageError { throw storageError }
        return true
    }

    private func clearSession() throws {
        generation = UUID()
        refreshTask?.cancel()
        refreshTask = nil
        refreshTaskID = nil
        session = nil
        do {
            try clearMarker.clear(vault)
            storageFailed = false
        } catch {
            storageFailed = true
            throw error
        }
    }

    private func expireSession() async throws -> Never {
        guard let owner = session?.user.id else { throw SocialError.signInRequired }
        do { try clearSession() }
        catch {
            await onSessionExpiry?(owner)
            throw error
        }
        await onSessionExpiry?(owner)
        throw SocialError.signInRequired
    }

    private func persist(_ value: SocialSession) throws {
        try vault.save(JSONEncoder().encode(value))
        session = value
    }

    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    private static func decodeSession(_ data: Data) throws -> SocialSession {
        struct Response: Decodable {
            let accessToken: String
            let refreshToken: String
            let expiresAt: Double?
            let expiresIn: Double?
            let user: SocialSession.User
        }
        let response = try decoder().decode(Response.self, from: data)
        guard !response.accessToken.isEmpty, !response.refreshToken.isEmpty else { throw SocialError.invalidResponse }
        return SocialSession(accessToken: response.accessToken, refreshToken: response.refreshToken,
                             expiresAt: response.expiresAt ?? Date().timeIntervalSince1970 + (response.expiresIn ?? 3600), user: response.user)
    }

    private func validToken(forceRefresh: Bool = false) async throws -> String {
        guard let session else { throw SocialError.signInRequired }
        let currentGeneration = generation
        if !forceRefresh, session.expiresAt > Date().timeIntervalSince1970 + 60 { return session.accessToken }
        if let refreshTask {
            let updated = try await refreshTask.value
            guard currentGeneration == generation, updated.user.id == session.user.id else { throw CancellationError() }
            return updated.accessToken
        }
        let taskID = UUID()
        let task = Task<SocialSession, Error> {
            let data = try await self.request(path: "auth/v1/token", query: "grant_type=refresh_token",
                                              body: ["refresh_token": session.refreshToken], token: nil)
            return try Self.decodeSession(data)
        }
        refreshTask = task
        refreshTaskID = taskID
        defer {
            if refreshTaskID == taskID { refreshTask = nil; refreshTaskID = nil }
        }
        do {
            let updated = try await task.value
            guard currentGeneration == generation, updated.user.id == session.user.id else { throw CancellationError() }
            try persist(updated)
            return updated.accessToken
        } catch let error as HTTPFailure where error.status == 400 || error.status == 401 || error.status == 403 {
            guard currentGeneration == generation else { throw CancellationError() }
            try await expireSession()
        }
    }

    func rpc<Response: Decodable & Sendable>(_ name: String, body: [String: Any]) async throws -> Response {
        let data = try await authenticated(path: "rest/v1/rpc/\(name)", body: body)
        do { return try Self.decoder().decode(Response.self, from: data) }
        catch { throw SocialError.invalidResponse }
    }

    private func authenticated(path: String, query: String? = nil, body: [String: Any], method: String = "POST", rawData: Data? = nil, contentType: String = "application/json") async throws -> Data {
        guard let userID = session?.user.id else { throw SocialError.signInRequired }
        let requestGeneration = generation
        func checkIdentity() throws {
            guard generation == requestGeneration, session?.user.id == userID else { throw CancellationError() }
        }
        do {
            let token = try await validToken()
            try checkIdentity()
            let data: Data
            do { data = try await request(path: path, query: query, body: body, token: token, method: method, rawData: rawData, contentType: contentType) }
            catch let error as HTTPFailure where error.status == 401 {
                try checkIdentity()
                let refreshed = try await validToken(forceRefresh: true)
                try checkIdentity()
                data = try await request(path: path, query: query, body: body, token: refreshed, method: method, rawData: rawData, contentType: contentType)
            }
            try checkIdentity()
            return data
        } catch let error as HTTPFailure {
            try checkIdentity()
            if error.isQuotaFailure(path: path, method: method) { throw SocialError.rateLimited }
            // The first 401 already retried with a fresh token. SQLSTATE 28000
            // means the server rejected this session independently of JWT age.
            if error.status == 401 || error.code == "28000" { try await expireSession() }
            if path == "rest/v1/rpc/rate_country", ["42501", "22023"].contains(error.code) { throw CountryStarsRefused() }
            switch error.status {
            case 404 where ["friend_passports", "supports_private_reading", "profile_stamps", "set_profile_stamps"]
                .contains(where: { path == "rest/v1/rpc/\($0)" }):
                throw PassportError.unsupported
            case 429: throw SocialError.rateLimited
            case 500...599: throw SocialError.unavailable
            default: throw SocialError.rejected
            }
        }
    }

    private struct HTTPFailure: Error {
        let status: Int
        let code: String?
        let message: String?

        func isQuotaFailure(path: String, method: String) -> Bool {
            if code == "PT429" { return true }
            // Storage wraps custom SQLSTATEs. Match our dedicated quota code,
            // since a generic P0001 can also mean an unrelated database error.
            return method == "POST" && path.hasPrefix("storage/v1/object/profile-photos/") &&
                code == "DatabaseError" && message == "database error, code: PT429"
        }
    }

    private static func authenticationError(_ error: HTTPFailure, invalidCredential: SocialError = .rejected) -> SocialError {
        switch error.status {
        case 429: .rateLimited
        case 400, 401, 403, 422: invalidCredential
        case 500...599: .unavailable
        default: .rejected
        }
    }

    private func request(path: String, query: String? = nil, body: [String: Any], token: String?, method: String = "POST", rawData: Data? = nil, contentType: String = "application/json") async throws -> Data {
        var components = URLComponents(url: configuration.serviceURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        components.query = query
        guard let url = components.url else { throw SocialError.invalidResponse }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = method
        request.setValue(configuration.publicAPIKey, forHTTPHeaderField: "apikey")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        if rawData != nil {
            request.setValue("false", forHTTPHeaderField: "x-upsert")
            request.setValue("max-age=0, no-store", forHTTPHeaderField: "cache-control")
        }
        if method != "GET" { request.httpBody = try rawData ?? JSONSerialization.data(withJSONObject: body) }
        try Task.checkCancellation()
        do {
            let (data, response) = try await transport.data(for: request)
            try Task.checkCancellation()
            guard let response = response as? HTTPURLResponse else { throw SocialError.invalidResponse }
            guard data.count <= 2_000_000 else { throw SocialError.invalidResponse }
            guard (200..<300).contains(response.statusCode) else {
                let error = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                throw HTTPFailure(status: response.statusCode,
                                  code: error?["error_code"] as? String ?? error?["code"] as? String ?? error?["error"] as? String,
                                  message: error?["message"] as? String)
            }
            return data
        } catch let error as URLError where error.code != .cancelled { throw SocialError.unavailable }
    }
}
