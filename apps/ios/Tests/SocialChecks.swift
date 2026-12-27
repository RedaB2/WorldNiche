import Foundation

private let userA = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
private let userB = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
private let friendA = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!
private let friendB = UUID(uuidString: "44444444-4444-4444-8444-444444444444")!
private let accessSecret = "test-only-access-token-never-real"
private let refreshSecret = "test-only-refresh-token-never-real"
private let appleIdentityToken = "fixture.apple.identity-token-never-real"
private let appleNonce = "fixture-unhashed-apple-nonce-32-characters"
private let inviteToken = String(repeating: "abcdef0123456789", count: 4)
private let configuration = SocialConfiguration(
    serviceURL: URL(string: "https://social.example.test")!, publicAPIKey: "test-public-key",
    invitationHost: "friends.example.test", privacyPolicyURL: nil, supportURL: nil
)

/// An injectable vault ensures this suite never touches the user's real Keychain.
private final class MemoryVault: SocialSessionVault, @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?
    private(set) var loads = 0
    private(set) var clears = 0
    @MainActor var markerDefaults: UserDefaults?
    var failLoad = false
    var failSave = false
    var failClear = false
    init(_ session: SocialSession? = nil) { data = session.flatMap { try? JSONEncoder().encode($0) } }
    init(data: Data) { self.data = data }
    func load() throws -> Data? {
        lock.lock(); defer { lock.unlock() }
        loads += 1
        if failLoad { throw SocialError.storageFailure }
        return data
    }
    func save(_ value: Data) throws {
        lock.lock(); defer { lock.unlock() }
        if failSave { throw SocialError.storageFailure }
        data = value
    }
    func clear() throws {
        lock.lock(); defer { lock.unlock() }
        clears += 1
        if failClear { throw SocialError.storageFailure }
        data = nil
    }
}

private func savedSession(user: UUID = userA, expiresIn: TimeInterval = 3600) -> SocialSession {
    SocialSession(accessToken: accessSecret, refreshToken: refreshSecret,
                  expiresAt: Date().timeIntervalSince1970 + expiresIn,
                  user: .init(id: user, email: "test@example.test"))
}

private struct ObservedRequest: Sendable {
    let path: String
    let query: String?
    let method: String?
    let authorization: String?
    let apiKey: String?
    let cacheControl: String?
    let body: Data
    func json() -> [String: Any] { (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:] }
}

/// State changes are explicit and URLProtocol intercepts every URL, including accidental hosts.
private final class SocialFixture: @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [ObservedRequest] = []
    private var failures: [String: [Int]] = [:]
    private var failureCodes: [String: String] = [:]
    private var account = userA
    private var hasProfile = true
    private var sharing = false
    private var name = "Mira"
    private var profileAvatar = "globe"
    private var journalEntries: [String: [String: Any]] = [:]
    private var travelRows = [UUID: [String: [String: Any]]]()
    private var travelRankings = [UUID: [String: Any]]()
    private var travelRevision = 0
    private var syncedIDs: [String] = ["JP"]
    private var deletionAcknowledged = true
    private var overrides: [String: Data] = [:]
    private var appleAccount = false
    private var moderatingPhotos = false
    private var approvedPhoto: String?
    private var pendingPhoto: String?
    private var losePhotoCommitResponse = false
    private var profileCheckConsent: Bool?
    private var whereNextVersion = UUID()
    private var whereNextEnabled = false
    private var whereNextCountries = ["SI", "PT", "GE", "VN", "CO", "AT", "KR", "CR"]
    private var nextPhotoUploadFailure: (Int, Data)?

    func reset(user: UUID = userA, profile: Bool = true, sharing: Bool = false) {
        lock.lock(); defer { lock.unlock() }
        requests = []; failures = [:]; failureCodes = [:]; account = user; hasProfile = profile
        self.sharing = sharing; name = user == userA ? "Mira" : "Noah"; profileAvatar = "globe"
        journalEntries = [:]
        travelRows = [:]; travelRankings = [:]; travelRevision = 0
        syncedIDs = ["JP"]; deletionAcknowledged = true; overrides = [:]; appleAccount = false
        moderatingPhotos = false; approvedPhoto = nil; pendingPhoto = nil; losePhotoCommitResponse = false
        profileCheckConsent = profile ? false : nil; nextPhotoUploadFailure = nil
        whereNextVersion = UUID()
        whereNextEnabled = false
    }
    func reviewPhotos(approved: String?, pending: String? = nil, loseCommitResponse: Bool = false) {
        lock.lock(); defer { lock.unlock() }
        moderatingPhotos = true; approvedPhoto = approved; pendingPhoto = pending
        losePhotoCommitResponse = loseCommitResponse
    }
    func rejectNextPhotoUpload(status: Int, json: String) {
        lock.lock(); defer { lock.unlock() }
        nextPhotoUploadFailure = (status, Data(json.utf8))
    }
    func fail(_ path: String, statuses: [Int], code: String? = nil) {
        lock.lock(); defer { lock.unlock() }
        failures[path] = statuses; failureCodes[path] = code
    }
    func acknowledgeDeletion(_ value: Bool) { lock.lock(); defer { lock.unlock() }; deletionAcknowledged = value }
    func respond(_ path: String, json: String) {
        lock.lock(); defer { lock.unlock() }
        overrides[path] = Data(json.utf8)
    }
    func respond(_ path: String, data: Data) {
        lock.lock(); defer { lock.unlock() }
        overrides[path] = data
    }
    func switchAccount(to user: UUID) {
        lock.lock(); defer { lock.unlock() }
        account = user; name = user == userA ? "Mira" : "Noah"; appleAccount = false
    }
    func observed(_ path: String? = nil) -> [ObservedRequest] {
        lock.lock(); defer { lock.unlock() }
        return requests.filter { path == nil || $0.path == path }
    }
    func clearRequests() { lock.lock(); defer { lock.unlock() }; requests = [] }
    func picks(_ ids: [String]) { lock.lock(); defer { lock.unlock() }; whereNextCountries = ids }

    func response(to request: URLRequest) -> (Int, Data) {
        let observed = ObservedRequest(path: request.url!.path, query: request.url!.query,
                                       method: request.httpMethod,
                                       authorization: request.value(forHTTPHeaderField: "Authorization"),
                                       apiKey: request.value(forHTTPHeaderField: "apikey"), cacheControl: request.value(forHTTPHeaderField: "Cache-Control"), body: Self.body(request))
        lock.lock(); defer { lock.unlock() }
        requests.append(observed)
        guard request.url!.host == "social.example.test" else {
            return (599, Data("unexpected host".utf8))
        }
        if observed.method == "POST", observed.path.hasPrefix("/storage/v1/object/profile-photos/"),
           let failure = nextPhotoUploadFailure {
            nextPhotoUploadFailure = nil
            return failure
        }
        if var queue = failures[observed.path], !queue.isEmpty {
            let status = queue.removeFirst()
            failures[observed.path] = queue
            return (status, try! JSONSerialization.data(withJSONObject: ["error": failureCodes[observed.path] ?? "fixture failure"]))
        }
        if let data = overrides[observed.path] { return (200, data) }
        let body = observed.json()
        let value: Any
        switch observed.path {
        case "/functions/v1/where-next":
            guard body["owner"] as? String == account.uuidString else { return (403, Data()) }
            let action = body["action"] as? String
            if action == "enable" || action == "refresh" {
                guard body["version"] as? String == whereNextVersion.uuidString else { return (409, Data()) }
            }
            if action == "enable" || action == "disable" {
                whereNextEnabled = action == "enable"
                whereNextVersion = UUID()
            }
            var result: [String: Any] = ["owner": account.uuidString, "enabled": whereNextEnabled,
                                         "version": whereNextVersion.uuidString]
            if action == "refresh" {
                guard whereNextEnabled else { return (409, Data()) }
                result["countries"] = whereNextCountries
                result["expiresAt"] = Int(Date().timeIntervalSince1970) + 3600
            }
            value = result
        case "/auth/v1/logout": value = [:] as [String: String]
        case "/auth/v1/token":
            if observed.query == "grant_type=id_token" { appleAccount = true }
            let access = account == userA ? "refreshed-test-access" : "refreshed-account-B"
            var authUser: [String: Any] = ["id": account.uuidString, "email": "test@example.test"]
            if appleAccount {
                authUser["identities"] = [["provider": "apple", "identity_data": ["sub": "apple-fixture-user-\(account.uuidString)"]]]
            }
            value = ["access_token": access,
                     "refresh_token": refreshSecret, "expires_in": 3600,
                     "user": authUser]
        case "/rest/v1/rpc/ensure_private_account": value = account.uuidString
        case "/rest/v1/rpc/supports_private_reading": value = true
        case "/rest/v1/rpc/get_my_profile": value = hasProfile ? profileJSON() : NSNull()
        case "/rest/v1/rpc/update_my_profile":
            name = body["p_display_name"] as? String ?? "Missing name"
            sharing = body["p_share_exploration"] as? Bool ?? sharing
            hasProfile = true
            profileAvatar = body["p_avatar"] as? String ?? "globe"
            value = profileJSON()
        case "/rest/v1/rpc/set_profile_check_consent":
            guard hasProfile else { return (400, Data(#"{"error":"profile required"}"#.utf8)) }
            profileCheckConsent = body["p_enabled"] as? Bool
            value = profileJSON()
        case "/rest/v1/rpc/set_profile_avatar" where moderatingPhotos:
            pendingPhoto = body["p_path"] as? String
            if pendingPhoto == nil { approvedPhoto = nil }
            if losePhotoCommitResponse {
                losePhotoCommitResponse = false
                return (503, Data(#"{"error":"lost response after commit"}"#.utf8))
            }
            value = profileJSON()
        case "/rest/v1/rpc/list_friends":
            value = [["id": friendA.uuidString, "display_name": "Jun", "avatar": "wave",
                      "share_exploration": true, "country_ids": ["FR"], "explored_count": 1],
                     ["id": friendB.uuidString, "display_name": "Sam", "avatar": "sun",
                      "share_exploration": false, "country_ids": ["FR"], "explored_count": 1]]
        case "/rest/v1/rpc/travel_photos":
            value = ["owner": account.uuidString, "records": [], "more": false] as [String: Any]
        case "/rest/v1/rpc/sync_travel_visits":
            guard body["p_owner"] as? String == account.uuidString else { return (403, Data()) }
            var receipts = [[String: Any]]()
            for var row in body["p_changes"] as? [[String: Any]] ?? [] {
                guard let id = row["id"] as? String else { return (400, Data()) }
                travelRevision += 1
                row["revision"] = travelRevision
                travelRows[account, default: [:]][id] = row
                receipts.append(row)
            }
            let since = body["p_since"] as? Int ?? 0
            let rows = travelRows[account, default: [:]].values.filter { ($0["revision"] as? Int ?? 0) > since }
                .sorted { ($0["revision"] as? Int ?? 0) < ($1["revision"] as? Int ?? 0) }
            let revision = travelRankings[account]?["revision"] as? Int ?? 0
            if var ranking = body["p_ranking"] as? [String: Any], ranking["revision"] as? Int == revision {
                ranking["revision"] = revision + 1
                travelRankings[account] = ranking
            }
            var result: [String: Any] = ["owner": account.uuidString, "rows": rows, "receipts": receipts, "more": false]
            result["ranking"] = travelRankings[account]
            value = result
        case "/rest/v1/rpc/sync_journal":
            let time = Date().timeIntervalSince1970
            if journalEntries["JP"] == nil { journalEntries["JP"] = ["country_id": "JP", "saved": false, "note": "", "first_explored_at": time - 200, "last_explored_at": time - 200] }
            for change in body["p_changes"] as? [[String: Any]] ?? [] {
                guard let id = change["country_id"] as? String else { continue }
                var entry = journalEntries[id] ?? ["country_id": id, "saved": false, "note": ""]
                for key in ["saved", "note", "first_explored_at", "last_explored_at"] { if let value = change[key] { entry[key] = value } }
                journalEntries[id] = entry
            }
            value = ["entries": Array(journalEntries.values) + [["country_id": "INVALID", "saved": false, "note": ""]]]
        case "/rest/v1/rpc/sync_explorations":
            let submitted = body["p_country_ids"] as? [String] ?? []
            value = ["country_ids": Array(Set(submitted + syncedIDs + ["INVALID"])).sorted(), "count": 2]
        case "/rest/v1/rpc/create_passport_invite": value = ["token": inviteToken, "expires_at": "2026-10-25T12:00:00Z"]
        case "/rest/v1/rpc/preview_invite":
            value = ["status": "available", "display_name": "Jun", "avatar": "wave",
                     "expires_at": "2026-10-25T12:00:00Z", "already_friends": false]
        case "/rest/v1/rpc/accept_invite", "/rest/v1/rpc/connect_friend":
            value = ["status": "accepted", "friend_id": friendA.uuidString]
        case "/rest/v1/rpc/export_my_data": value = ["user_id": account.uuidString, "profile": profileJSON()]
        case "/functions/v1/delete-account": value = ["deleted": deletionAcknowledged]
        case "/rest/v1/rpc/revoke_invites", "/rest/v1/rpc/remove_friend", "/rest/v1/rpc/block_user", "/rest/v1/rpc/report_user":
            value = ["ok": true]
        case let path where moderatingPhotos && path.hasPrefix("/storage/v1/object/profile-photos"):
            value = ["ok": true]
        default: return (404, Data(#"{"error":"unhandled fixture route"}"#.utf8))
        }
        return (200, try! JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]))
    }

    private func profileJSON() -> [String: Any] {
        var value: [String: Any] = ["id": account.uuidString, "display_name": name, "avatar": profileAvatar, "share_exploration": sharing]
        if let profileCheckConsent {
            value["automatic_profile_checks_enabled"] = profileCheckConsent
            value["profile_check_consent_recorded"] = true
        }
        if moderatingPhotos {
            value["avatar_path"] = approvedPhoto as Any? ?? NSNull()
            value["pending_avatar_path"] = pendingPhoto as Any? ?? NSNull()
            value["photo_moderation_status"] = pendingPhoto == nil ? "approved" : "pending"
        }
        return value
    }
    private static func body(_ request: URLRequest) -> Data {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open(); defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}
private let fixture = SocialFixture()
/// Captures one actual URLProtocol response, releasing it only after a competing
/// identity transition. This makes auth races deterministic rather than timing guesses.
private final class ResponseGate: @unchecked Sendable {
    private let lock = NSLock()
    private var path: String?
    private var requiredField: String?
    private var held: (SocialProtocol, Int, Data)?
    func arm(_ path: String, requiring field: String? = nil) {
        lock.lock(); defer { lock.unlock() }
        self.path = path; requiredField = field; held = nil
    }
    func capture(_ request: SocialProtocol, status: Int, data: Data) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard request.request.url?.path == path, held == nil else { return false }
        if let requiredField, !String(decoding: data, as: UTF8.self).contains(requiredField) { return false }
        path = nil
        held = (request, status, data)
        return true
    }
    func isHolding() -> Bool { lock.lock(); defer { lock.unlock() }; return held != nil }
    func release() {
        lock.lock(); let value = held; held = nil; path = nil; lock.unlock()
        if let (request, status, data) = value { request.deliver(status: status, data: data) }
    }
}
private let responseGate = ResponseGate()
private final class SocialProtocol: URLProtocol, @unchecked Sendable {
    private let stopLock = NSLock()
    private var stopped = false
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let (status, data) = fixture.response(to: request)
        if status < 0 {
            client?.urlProtocol(self, didFailWithError: URLError(URLError.Code(rawValue: status)))
            return
        }
        if responseGate.capture(self, status: status, data: data) { return }
        deliver(status: status, data: data)
    }
    func deliver(status: Int, data: Data) {
        stopLock.lock(); let cancelled = stopped; stopLock.unlock()
        guard !cancelled else { return }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() { stopLock.lock(); stopped = true; stopLock.unlock() }
}

@MainActor
private final class CheckSuite {
    var failures: [String] = []
    var assertions = 0
    var domains: [String] = []
    let photoDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("social-photos-\(UUID().uuidString)", isDirectory: true)
    let transport: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SocialProtocol.self]
        return URLSession(configuration: configuration)
    }()

    func check(_ condition: Bool, _ message: String) {
        assertions += 1
        if !condition { failures.append(message); print("FAIL: \(message)") }
    }
    func isolatedDefaults() -> UserDefaults {
        let name = "io.worldniche.tests.social.\(UUID().uuidString)"
        domains.append(name)
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }
    func api(vault: MemoryVault) -> SocialAPI {
        let defaults = vault.markerDefaults ?? isolatedDefaults()
        vault.markerDefaults = defaults
        return SocialAPI(configuration: configuration, transport: transport, vault: vault, defaults: defaults)
    }
    func cleanup() { for name in domains { UserDefaults.standard.removePersistentDomain(forName: name) }; try? FileManager.default.removeItem(at: photoDirectory) }

    func links() {
        var profile = ExplorerProfile(displayName: "Mira", avatar: "globe", shareExploration: false)
        check(profile.invitationTitle == "Connect Passports with Mira", "Invitation preview names the friend")
        profile.pendingDisplayName = "Unreviewed name"
        profile.nameModerationStatus = .pending
        check(profile.invitationTitle == "Connect Passports with Mira", "Invitation never shares a pending name")
        profile.displayName = "Explorer"
        check(profile.invitationTitle == "Connect Passports with me", "Unapproved first name uses a friend-specific fallback")
        check(InvitationLink.token(from: URL(string: "https://friends.example.test/invite/\(inviteToken)")!, allowedHost: configuration.invitationHost) == inviteToken, "Canonical HTTPS invitation must parse")
        check(InvitationLink.token(from: URL(string: "worldniche://invite/\(inviteToken)")!, allowedHost: nil) == inviteToken, "Canonical app invitation must parse")
        let invalid = [
            "http://friends.example.test/invite/\(inviteToken)",
            "https://evil.test/invite/\(inviteToken)",
            "https://friends.example.test.evil.test/invite/\(inviteToken)",
            "https://user@friends.example.test/invite/\(inviteToken)",
            "https://user:pass@friends.example.test/invite/\(inviteToken)",
            "https://friends.example.test:443/invite/\(inviteToken)",
            "https://friends.example.test/invite/\(inviteToken)?source=test",
            "https://friends.example.test/invite/\(inviteToken)?",
            "https://friends.example.test/invite/\(inviteToken)#fragment",
            "https://friends.example.test/invite/\(inviteToken)#",
            "https://friends.example.test/wrong/\(inviteToken)",
            "https://friends.example.test/invite/\(inviteToken)/extra",
            "https://friends.example.test/invite//\(inviteToken)",
            "https://friends.example.test//invite/\(inviteToken)",
            "https://friends.example.test/invite/\(inviteToken)/",
            "https://friends.example.test/invite/\(inviteToken.uppercased())",
            "https://friends.example.test/invite/\(inviteToken.dropLast())",
            "https://friends.example.test/invite/\(inviteToken)0",
            "https://friends.example.test/invite/%61\(inviteToken.dropFirst())",
            "https://friends.example.test/invite/%2e%2e/\(inviteToken)",
            "worldniche://other/\(inviteToken)",
            "worldniche://invite//\(inviteToken)",
            "worldniche://invite/\(inviteToken)/",
            "worldniche://invite/\(inviteToken)?token=other"
        ]
        for raw in invalid {
            guard let url = URL(string: raw) else { check(false, "Malformed test URL fixture"); continue }
            check(InvitationLink.token(from: url, allowedHost: configuration.invitationHost) == nil,
                  "Invitation parser must reject noncanonical URL: \(raw)")
        }
        check(InvitationLink.token(from: URL(string: "https://friends.example.test/invite/\(inviteToken)")!, allowedHost: nil) == nil, "Unconfigured HTTPS host must not be trusted")
        check(configuration.invitationURL(token: inviteToken)?.absoluteString == "https://friends.example.test/invite/\(inviteToken)", "Generated invitation must use configured HTTPS host")
        check(configuration.invitationURL(token: "bad") == nil, "Cannot generate invitation from malformed token")
    }

    // Write the old app's active journal directly, before session recovery.
    // Pending entries catch an accidental upload even when sharing is disabled.
    @discardableResult
    private func seedLegacyJournal(_ defaults: UserDefaults, explored: String = "FR", saved: String? = nil,
                                  note: String = "", reading: [String: CountryReadingProgress]? = nil) -> Data {
        let time = 1_795_608_000.0
        var snapshot = JournalSnapshot()
        snapshot.entries[explored] = JournalEntry(countryId: explored, note: note, firstExploredAt: time, lastExploredAt: time)
        var changes = [JournalChange(countryId: explored, field: "explored", sequence: 1,
                                     firstExploredAt: time, lastExploredAt: time)]
        if let saved {
            var entry = snapshot.entries[saved] ?? JournalEntry(countryId: saved)
            entry.saved = true
            snapshot.entries[saved] = entry
            changes.append(JournalChange(countryId: saved, field: "saved", sequence: 2, saved: true))
        }
        if !note.isEmpty { changes.append(JournalChange(countryId: explored, field: "note", sequence: 3, note: note)) }
        snapshot.sequence = changes.last!.sequence
        for change in changes { snapshot.pending[change.key] = change }
        snapshot.readingProgress = reading
        let bytes = try! JSONEncoder().encode(snapshot)
        defaults.set(bytes, forKey: "niche.journal.v2")
        return bytes
    }

    private func submittedJournalIDs() -> Set<String> {
        let changes = fixture.observed("/rest/v1/rpc/sync_journal").flatMap {
            $0.json()["p_changes"] as? [[String: Any]] ?? []
        }
        return Set(changes.compactMap { $0["country_id"] as? String })
    }

    func quizHistory() async {
        fixture.reset()
        let defaults = isolatedDefaults()
        defaults.set(userA.uuidString, forKey: "niche.localOwnerID")
        let day = Date(timeIntervalSince1970: 1795608000)
        var now = day
        let quiz = DailyQuizStore(defaults: defaults, clock: { now })
        guard let q = quiz.question else { check(false, "Bundled quiz missing"); return }
        check(Set(q.options).count == 4 && q.valid, "A daily quiz offers four distinct destinations")
        let service = api(vault: MemoryVault(savedSession()))
        let choice = q.options.first { $0 != q.answer }!
        let guest = try! JSONEncoder().encode([q.day: QuizAttempt(day: q.day, choice: q.answer, correct: true)])
        defaults.set(guest, forKey: "niche.quiz.guest")
        let endpoint = "/rest/v1/rpc/submit_quiz"
        fixture.respond(endpoint, data: try! JSONEncoder().encode(QuizAttempt(day: q.day, choice: choice, correct: false)))
        let attempt = await quiz.answer(choice, question: q, api: service)
        check(attempt?.correct == false && quiz.streak == 1, "A wrong answer still counts as participation")
        let retry = await quiz.answer(q.answer, question: q, api: service)
        let submissions = fixture.observed(endpoint)
        check(retry == nil && submissions.count == 1 && submissions.first?.json()["p_owner"] as? String == userA.uuidString,
              "A completed quiz can be submitted only once for the authenticated account")
        check(DailyQuizStore(defaults: defaults, clock: { day }).today?.choice == choice, "Completion survives relaunch")
        quiz.activate(userB)
        check(quiz.attempts.isEmpty, "Account leaderboard never imports another account or guest attempts")
        quiz.suspend()
        let lateAnswer = await quiz.answer(choice, question: q, api: nil)
        check(lateAnswer == nil && quiz.attempts.isEmpty && defaults.data(forKey: "niche.quiz.guest") == guest,
              "A stale quiz action after logout cannot reveal or overwrite guest history")
        quiz.activate(userA)
        check(quiz.today?.choice == choice && quiz.streak == 1, "Returning to the original account restores its own attempt")
        let result = quiz.result
        now = QuizClock.calendar.startOfDay(for: day).addingTimeInterval(86400)
        quiz.tick()
        check(quiz.today == nil && quiz.question?.day == "2026-11-26" && quiz.question?.id != q.id,
              "The next quiz becomes playable at midnight UTC")
        check(quiz.result == nil && result?.question.day == q.day && result?.attempt.choice == choice && result?.streak == 1,
              "An open result retains its question, guess and streak while the next ticket becomes playable")
        check(quiz.attempts[q.day]?.choice == attempt?.choice && quiz.streak == 1, "Rollover keeps yesterday’s attempt")
        let days: Set<String> = ["2026-11-24", "2026-11-25"]
        check(QuizClock.streak(days: days, on: day.addingTimeInterval(86400)) == 2, "Streak remains active while today's quiz is open")
        check(QuizClock.streak(days: days, on: day.addingTimeInterval(172800)) == 0, "Missing a full day breaks the streak")
        check(QuizClock.key(QuizClock.week(day)[0]) == "2026-11-23", "Leaderboard week begins on Monday UTC")
        let midnight = QuizClock.calendar.startOfDay(for: day)
        check(QuizClock.key(midnight.addingTimeInterval(-1)) == "2026-11-24" && QuizClock.key(midnight) == q.day,
              "Everyone changes to the next question at midnight UTC")
    }

    func localData() async {
        fixture.reset()
        let lockedDefaults = isolatedDefaults()
        let locked = SocialStore(journal: DiscoveryJournal(defaults: lockedDefaults), defaults: lockedDefaults,
                                 photoDirectory: photoDirectory, configuration: nil)
        await locked.refresh()
        await locked.saveProfile(name: "Unavailable", avatar: "leaf", sharing: false)
        let blockedExport = await locked.exportData()
        check(!locked.isConfigured && !locked.isSignedIn && locked.profile == nil && blockedExport == nil,
              "Missing configuration cannot create a local profile or permit an export")

        let defaults = isolatedDefaults()
        defaults.set(["Azonto"], forKey: "worldniche.culture.history.GH")
        defaults.set(Data("cached article".utf8), forKey: "worldniche.culture.reading.GH")
        defaults.set("unrelated sentinel", forKey: "unrelated.preference")
        fixture.respond("/rest/v1/rpc/sync_journal", json: #"{"entries":[]}"#)
        let journal = DiscoveryJournal(defaults: defaults)
        let vault = MemoryVault(savedSession())
        let store = SocialStore(journal: journal, defaults: defaults, photoDirectory: photoDirectory,
                                configuration: configuration, api: api(vault: vault))
        await store.refresh()
        await store.saveProfile(name: "  Mira  ", avatar: "leaf", sharing: false)
        check(store.profile?.displayName == "Mira" && store.profile?.avatar == "leaf", "Profile trims name and retains chosen avatar")
        check(store.profile?.shareExploration == false && store.profile?.id == userA, "Private profile belongs to the signed-in account")
        await store.saveProfile(name: String(repeating: "x", count: 33), avatar: "leaf", sharing: false)
        check(store.errorMessage != nil && store.profile?.displayName == "Mira", "Too-long name must not overwrite valid profile")
        for name in ["", "  ", " eXplorer ", "bad\nname", "https://spam.example"] {
            await store.saveProfile(name: name, avatar: "leaf", sharing: false)
            check(store.errorMessage != nil && store.profile?.displayName == "Mira", "Invalid profile name must preserve prior profile")
        }
        await store.saveProfile(name: "Mira", avatar: "not-a-symbol", sharing: false)
        check(store.errorMessage != nil && store.profile?.avatar == "leaf", "Unknown avatar must be rejected")
        let cached = defaults.data(forKey: "niche.profile").flatMap { try? JSONDecoder().decode(ExplorerProfile.self, from: $0) }
        check(cached?.id == userA && cached?.displayName == "Mira" && cached?.avatar == "leaf",
              "The account cache retains the chosen profile across invalid edits")
        check(fixture.observed("/rest/v1/rpc/update_my_profile").count == 1,
              "Invalid fields never reach the profile service")
        journal.visit(CountryRepository.country(id: "FR")!)
        journal.toggleSaved(CountryRepository.country(id: "JP")!)
        var partialReading = CountryReadingProgress()
        partialReading.record(0.25)
        journal.saveReadingProgress(partialReading, for: CountryRepository.country(id: "MA")!)
        fixture.respond("/rest/v1/rpc/export_my_data", json: """
        {"user_id":"\(userA)","profile":{"share_exploration":false},"explorations":[{"country_id":"FR"}],
         "friends":[{"id":"\(friendA)","display_name":"Jun","connected_at":1,
                     "share_exploration":true,"country_ids":["MA"],"explored_count":1}]}
        """)
        guard let exported = await store.exportData(), let data = try? Data(contentsOf: exported),
              let document = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let local = document["local"] as? [String: Any] else {
            check(false, "Local data export must produce readable JSON"); return
        }
        let account = document["account"] as? [String: Any]
        check(account?["user_id"] as? String == userA.uuidString && local["exploredCountryIDs"] as? [String] == ["FR"],
              "Export includes only the current account and its local journal")
        let friend = (account?["friends"] as? [[String: Any]])?.first
        check(Set(friend?.keys.map { $0 } ?? []) == ["id", "display_name", "connected_at"] &&
              (account?["profile"] as? [String: Bool])?["share_exploration"] == false &&
              (account?["explorations"] as? [[String: String]])?.first?["country_id"] == "FR",
              "Strip legacy friend activity from exports while retaining the owner's profile and journal")
        check((local["savedCountryIDs"] as? [String]) == ["JP"], "Local export must contain private saved countries")
        check((local["readingProgress"] as? [String: Any])?["MA"] != nil, "Local export includes private partial reading")
        await store.clearLocalData()
        check(defaults.object(forKey: "worldniche.culture.history.GH") == nil, "Local wipe must erase persisted cultural reading history")
        check(defaults.object(forKey: "worldniche.culture.reading.GH") == nil, "Local wipe must erase the previous version's cached reading")
        check(store.profile == nil && journal.visitedIDs.isEmpty && journal.savedIDs.isEmpty, "Local wipe must clear profile, journal and saved countries")
        check(defaults.string(forKey: "unrelated.preference") == "unrelated sentinel", "Local wipe must preserve unrelated preferences")
        check(!FileManager.default.fileExists(atPath: exported.path), "Local wipe must erase exported private data")

        // An export must not survive a relaunch followed by data erasure.
        await store.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: nil)
        if let previousExport = await store.exportData() {
            let relaunched = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                                         photoDirectory: photoDirectory, configuration: configuration, api: api(vault: vault))
            await relaunched.refresh()
            check(relaunched.isSignedIn && relaunched.profile?.id == userA && relaunched.profile?.avatar == "leaf",
                  "Relaunch restores the account and its chosen profile")
            await relaunched.clearLocalData()
            check(!FileManager.default.fileExists(atPath: previousExport.path), "Data erasure after relaunch must remove exports from the earlier session")
        } else { check(false, "Second local export fixture must be created") }
    }

    func authentication() async {
        fixture.reset()
        let defaults = isolatedDefaults()
        let journal = DiscoveryJournal(defaults: defaults)
        let vault = MemoryVault()
        let service = api(vault: vault)
        let store = SocialStore(journal: journal, defaults: defaults, photoDirectory: photoDirectory, configuration: configuration, api: service)
        for (token, nonce) in [("", appleNonce), (appleIdentityToken, "")] {
            await store.signInWithApple(identityToken: token, nonce: nonce, name: nil)
            check(fixture.observed().isEmpty && !store.isSignedIn && store.errorMessage != nil,
                  "Incomplete Apple authorization must fail before any network request")
        }
        await store.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: "Mira")
        check(fixture.observed("/auth/v1/token").count == 1, "One exchange per sign-in")
        check(store.isSignedIn && store.profile?.id == userA, "Successful Apple authorization restores the authenticated account profile")
        check(!store.isBusy && store.errorMessage == nil, "Successful sign-in clears errors and busy state")
        let vaultText = (try? vault.load()).flatMap { $0 }.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        check(vaultText.contains("refreshed-test-access") && vaultText.contains(refreshSecret), "Successful authentication persists tokens in the injected secure vault")
        let preferenceText = defaults.dictionaryRepresentation().values.map { value -> String in
            if let data = value as? Data { return String(data: data, encoding: .utf8) ?? "" }
            return String(describing: value)
        }.joined()
        check(!preferenceText.contains("refreshed-test-access") && !preferenceText.contains(refreshSecret), "Session tokens must never enter UserDefaults")
        check(fixture.observed("/rest/v1/rpc/sync_explorations").isEmpty, "Sign-in with sharing off must not upload local journal")
        await store.clearLocalData()
        let clearedIdentity = await service.currentUserID()
        check((try? vault.load()) == nil && clearedIdentity == nil, "Local wipe must clear both secure vault and actor authentication")
        check(fixture.observed("/functions/v1/delete-account").isEmpty, "Local wipe must not claim or perform online account deletion")

        fixture.reset()
        let failingVault = MemoryVault()
        failingVault.failSave = true
        let failedService = api(vault: failingVault)
        do {
            _ = try await failedService.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce)
            check(false, "Vault save failure must reject authentication")
        } catch { check(await failedService.currentUserID() == nil, "Vault save failure must not leave an unpersisted signed-in session") }
    }

    func tokenRefresh() async {
        fixture.reset()
        let vault = MemoryVault(savedSession(expiresIn: -1))
        let service = api(vault: vault)
        do {
            async let profile = service.profile()
            async let friends = service.friends()
            _ = try await (profile, friends)
            check(fixture.observed("/auth/v1/token").count == 1, "Concurrent expired-session calls must share one token refresh")
            let refresh = fixture.observed("/auth/v1/token").first
            check(refresh?.query == "grant_type=refresh_token" && refresh?.json()["refresh_token"] as? String == refreshSecret, "Refresh must use exact auth grant and stored refresh token")
            check(fixture.observed("/rest/v1/rpc/get_my_profile").allSatisfy { $0.authorization == "Bearer refreshed-test-access" }, "RPC after expiry must use new access token")
        } catch { check(false, "Expired session should recover: \(error)") }

        fixture.reset()
        fixture.fail("/rest/v1/rpc/get_my_profile", statuses: [401])
        let rejectedAccess = api(vault: MemoryVault(savedSession()))
        do {
            _ = try await rejectedAccess.profile()
            let calls = fixture.observed("/rest/v1/rpc/get_my_profile")
            check(calls.count == 2 && calls.last?.authorization == "Bearer refreshed-test-access", "One rejected access token must refresh then retry RPC once")
            check(fixture.observed("/auth/v1/token").count == 1, "401 recovery must perform one refresh")
        } catch { check(false, "401 access recovery should succeed: \(error)") }

        fixture.reset()
        fixture.fail("/auth/v1/token", statuses: [401])
        let rejectedVault = MemoryVault(savedSession(expiresIn: -1))
        let rejectedRefresh = api(vault: rejectedVault)
        do { _ = try await rejectedRefresh.profile(); check(false, "Rejected refresh token must not yield a profile") }
        catch {
            check((error as? SocialError)?.localizedDescription == SocialError.signInRequired.localizedDescription, "Invalid refresh token must require sign-in")
            check(await rejectedRefresh.currentUserID() == nil && (try? rejectedVault.load()) == nil, "Invalid refresh must clear secure and in-memory auth")
        }

        fixture.reset()
        fixture.fail("/auth/v1/token", statuses: [URLError.notConnectedToInternet.rawValue])
        let offlineVault = MemoryVault(savedSession(expiresIn: -1))
        let offline = api(vault: offlineVault)
        do { _ = try await offline.profile(); check(false, "Offline expired session must not fabricate a profile") }
        catch {
            check(await offline.currentUserID() == userA && (try? offlineVault.load()) != nil,
                  "Temporary offline refresh must preserve the session for seamless reconnect")
        }
        do {
            _ = try await offline.profile()
            check(await offline.currentUserID() == userA, "Reconnect must recover without another sign-in code")
        } catch { check(false, "Offline session should recover after connectivity returns: \(error)") }
    }

    func appleAuthentication() async {
        fixture.reset()
        let vault = MemoryVault()
        let service = api(vault: vault)
        do {
            let identity = try await service.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce)
            let currentIdentity = await service.currentUserID()
            check(identity == userA && currentIdentity == userA,
                  "Apple identity exchange must establish the authenticated Supabase user")
            let request = fixture.observed("/auth/v1/token").first
            check(request?.method == "POST" && request?.query == "grant_type=id_token",
                  "Native Apple sign-in must use Supabase's id_token grant")
            check(request?.json()["provider"] as? String == "apple"
                  && request?.json()["id_token"] as? String == appleIdentityToken
                  && request?.json()["nonce"] as? String == appleNonce,
                  "Apple exchange must send the identity token and original unhashed nonce")
            check(request?.authorization == nil && request?.apiKey == "test-public-key",
                  "Apple identity exchange must not attach a prior account's bearer token")
            let persisted = (try? vault.load()).flatMap { $0 }.flatMap { try? JSONDecoder().decode(SocialSession.self, from: $0) }
            check(persisted?.user.id == userA && persisted?.refreshToken == refreshSecret,
                  "Apple sign-in must securely persist a refreshable Supabase session")
            check(await service.currentAppleUserID() == "apple-fixture-user-\(userA.uuidString)",
                  "Apple credential-state identity must come from the authenticated server identity")
            check(!String(data: (try? vault.load()) ?? Data(), encoding: .utf8)!.contains(appleIdentityToken),
                  "Apple's short-lived identity token must not be stored as the long-lived session")
        } catch { check(false, "Valid Apple token fixture must sign in: \(error)") }

        fixture.reset()
        let failedVault = MemoryVault()
        failedVault.failSave = true
        let failed = api(vault: failedVault)
        do {
            _ = try await failed.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce)
            check(false, "Apple authentication must fail if secure persistence fails")
        } catch { check(await failed.currentUserID() == nil, "Failed Apple secure save must not create an in-memory-only login") }

        fixture.reset()
        fixture.fail("/auth/v1/token", statuses: [400])
        let rejected = api(vault: MemoryVault())
        do {
            _ = try await rejected.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce)
            check(false, "Rejected Apple identity must not report authentication success")
        } catch { check(await rejected.currentUserID() == nil, "Rejected Apple token must not leave a session") }

        fixture.reset()
        fixture.respond("/auth/v1/token", json: #"{"access_token":"","refresh_token":"","expires_in":3600,"user":{"id":"11111111-1111-4111-8111-111111111111"}}"#)
        let malformed = api(vault: MemoryVault())
        do {
            _ = try await malformed.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce)
            check(false, "Malformed Apple auth session must never be accepted")
        } catch { check(await malformed.currentUserID() == nil, "Malformed Apple response must leave account signed out") }
    }

    func appleAuthenticationRaces() async {
        fixture.reset()
        let vault = MemoryVault()
        let service = api(vault: vault)
        responseGate.arm("/auth/v1/token")
        let olderApple = Task {
            do { _ = try await service.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce); return true }
            catch { return false }
        }
        guard await waitForHeldResponse() else {
            check(false, "Apple race fixture must intercept its response")
            responseGate.release(); olderApple.cancel(); return
        }
        fixture.switchAccount(to: userB)
        do { _ = try await service.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce) }
        catch { check(false, "Newer Apple sign-in must succeed during pending Apple exchange: \(error)") }
        responseGate.release()
        check(!(await olderApple.value), "Older Apple exchange must be cancelled after newer Apple sign-in")
        check(await service.currentUserID() == userB,
              "Late Apple token must not overwrite the newer Apple account")
        let persisted = (try? vault.load()).flatMap { $0 }.flatMap { try? JSONDecoder().decode(SocialSession.self, from: $0) }
        check(persisted?.user.id == userB, "Late Apple response must not replace newer persisted credentials")

        fixture.reset()
        let clearedVault = MemoryVault()
        let clearedService = api(vault: clearedVault)
        responseGate.arm("/auth/v1/token")
        let pendingApple = Task {
            do { _ = try await clearedService.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce); return true }
            catch { return false }
        }
        guard await waitForHeldResponse() else {
            check(false, "Clear-during-Apple fixture must intercept its response")
            responseGate.release(); pendingApple.cancel(); return
        }
        try? await clearedService.forgetSession()
        responseGate.release()
        check(!(await pendingApple.value), "Local sign-out must invalidate any pending Apple exchange")
        check(await clearedService.currentUserID() == nil && (try? clearedVault.load()) == nil,
              "Late Apple authentication must never resurrect cleared credentials")
    }

    func persistentRestoration() async {
        fixture.reset()
        let defaults = isolatedDefaults()
        let vault = MemoryVault(savedSession())
        let restored = api(vault: vault)
        check(await restored.currentUserID() == userA && (try? vault.load()) != nil,
              "Existing secure credentials must restore without any app-container installation marker")
        let relaunched = api(vault: vault)
        check(await relaunched.currentUserID() == userA && (try? vault.load()) != nil,
              "Successive API instances must retain and restore the secure session")
        check(fixture.observed().isEmpty, "Restoring a still-valid local session must not request another authorization")
        let journal = DiscoveryJournal(defaults: defaults)
        let store = SocialStore(journal: journal, defaults: defaults, photoDirectory: photoDirectory, configuration: configuration, api: relaunched)
        await store.refresh()
        check(store.isSignedIn && store.profile?.id == userA,
              "An empty preferences container must still restore a valid Keychain-backed account")
        check(fixture.observed("/auth/v1/token").isEmpty,
              "Restoring account data must not require another authorization")
        await store.signOut()
        let signedOut = api(vault: vault)
        check(await signedOut.currentUserID() == nil && (try? vault.load()) == nil,
              "Explicit sign-out must clear credentials so a later launch stays signed out")

        let lockedVault = MemoryVault(savedSession())
        lockedVault.failLoad = true
        let blocked = api(vault: lockedVault)
        check(await blocked.currentUserID() == nil, "Unavailable secure storage must never fabricate an authenticated account")
        fixture.clearRequests()
        do {
            _ = try await blocked.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce)
            check(false, "Secure-storage read failure must block authentication until storage becomes available")
        } catch {
            check((error as? SocialError)?.localizedDescription == SocialError.storageFailure.localizedDescription,
                  "Failed initialization must explain secure storage failure")
        }
        check(fixture.observed().isEmpty, "Failed secure initialization must not issue auth network requests")
        lockedVault.failLoad = false
        let recovered = api(vault: lockedVault)
        check(await recovered.currentUserID() == userA && (try? lockedVault.load()) != nil,
              "A temporary secure-storage failure must preserve credentials for restoration on a later launch")
    }

    func secureStorageRecovery() async {
        fixture.reset()
        let corruptVault = MemoryVault(data: Data("unreadable session record".utf8))
        let corrupt = api(vault: corruptVault)
        check(await corrupt.currentUserID() == nil, "Corrupted persisted session must not produce an authenticated identity")
        do {
            _ = try await corrupt.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce)
            check(false, "Corrupted secure session must initially block authentication")
        } catch {
            check((error as? SocialError)?.localizedDescription == SocialError.storageFailure.localizedDescription,
                  "Corrupt session must expose a recoverable secure-storage error")
        }
        check(fixture.observed().isEmpty, "Corrupt secure storage must be resolved before Apple authorization")
        do {
            try await corrupt.forgetSession()
            _ = try await corrupt.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce)
            check(await corrupt.currentUserID() == userA,
                  "Successful local cleanup must allow Apple authentication without recreating the API actor")
        } catch { check(false, "Cleaning a corrupted vault must restore authentication immediately: \(error)") }

        fixture.reset()
        let unavailableVault = MemoryVault(savedSession())
        unavailableVault.failLoad = true
        let unavailable = api(vault: unavailableVault)
        unavailableVault.failLoad = false
        unavailableVault.failClear = true
        do {
            try await unavailable.forgetSession()
            check(false, "Failed secure clear must not be reported as successful cleanup")
        } catch {
            check(await unavailable.currentUserID() == nil && (try? unavailableVault.load()) != nil,
                  "Failed cleanup must not adopt the unresolved stored account")
        }
        do {
            _ = try await unavailable.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce)
            check(false, "Failed cleanup must leave authentication blocked")
        } catch {
            check((error as? SocialError)?.localizedDescription == SocialError.storageFailure.localizedDescription,
                  "Failed cleanup must retain the secure-storage error")
        }
        check(fixture.observed().isEmpty, "Failed clear must not allow auth requests to escape")
        unavailableVault.failClear = false
        do {
            try await unavailable.forgetSession()
            _ = try await unavailable.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce)
            check(await unavailable.currentUserID() == userA,
                  "Successful retry after a load/clear failure must allow Apple authentication in the same actor")
        } catch { check(false, "Recovered secure storage must allow immediate Apple sign-in: \(error)") }

        fixture.reset()
        let validVault = MemoryVault(savedSession())
        let valid = api(vault: validVault)
        validVault.failClear = true
        do { try await valid.forgetSession(); check(false, "A healthy session's failed clear must report failure") }
        catch { check(await valid.currentUserID() == nil, "Failed explicit cleanup must still stop using in-memory credentials") }
        do {
            _ = try await valid.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce)
            check(false, "Failed clear from a healthy actor must block new authentication until resolved")
        } catch {
            check((error as? SocialError)?.localizedDescription == SocialError.storageFailure.localizedDescription,
                  "A later clear failure must mark previously healthy storage as unresolved")
        }
        check(fixture.observed().isEmpty, "Previously healthy storage must also fail closed after cleanup fails")
    }

    func failedEraseAcrossLaunches() async {
        fixture.reset()
        let domain = "io.worldniche.tests.erase.\(UUID().uuidString)"
        domains.append(domain)
        let vault = MemoryVault(savedSession())
        func launch() -> SocialStore {
            let defaults = UserDefaults(suiteName: domain)!
            vault.markerDefaults = defaults
            return SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                               configuration: configuration, api: api(vault: vault))
        }

        let first = launch()
        await first.refresh()
        check(first.isSignedIn && first.travel.owner == userA, "The erase fixture begins in the original account")
        vault.failClear = true
        fixture.clearRequests()
        await first.clearLocalData()
        check(!first.isSignedIn && first.errorMessage != nil && first.travel.owner == nil,
              "A failed Keychain erase hides the signed-in workspace and reports incomplete cleanup")
        let loads = vault.loads
        let blocked = launch()
        await blocked.refresh()
        check(!blocked.isSignedIn && blocked.profile == nil && blocked.travel.owner == nil,
              "A relaunch cannot restore a credential pending erasure")
        check(vault.loads == loads && vault.clears == 2 && fixture.observed().isEmpty,
              "Relaunch retries removal before any vault read or network request")

        vault.failClear = false
        let recovered = launch()
        await recovered.refresh()
        check(!recovered.isSignedIn && vault.loads == loads && vault.clears == 3 && fixture.observed().isEmpty,
              "Successful retry finishes erasure without restoring the account")
        check((try? vault.load()) == nil, "The old credential is gone")
        fixture.switchAccount(to: userB)
        await recovered.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: nil)
        let next = launch()
        await next.refresh()
        check(next.isSignedIn && next.travel.owner == userB && vault.clears == 3,
              "Only a new authorization restores access after the marker clears")
        await next.clearLocalData()
    }

    func pendingDeletionPreservesAppleProof() async {
        fixture.reset()
        let defaults = isolatedDefaults()
        let journal = DiscoveryJournal(defaults: defaults)
        let vault = MemoryVault()
        let service = api(vault: vault)
        let store = SocialStore(journal: journal, defaults: defaults, photoDirectory: photoDirectory, configuration: configuration, api: service,
                                appleCredentialIsAuthorized: { _ in false })
        await store.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: nil)
        guard let appleID = store.appleUserID else { check(false, "Apple deletion fixture must have a server-backed Apple identity"); return }
        let proof = try? vault.load()
        fixture.clearRequests()
        fixture.fail("/functions/v1/delete-account", statuses: [URLError.networkConnectionLost.rawValue])
        let interrupted = await store.deleteAccountAndData(appleAuthorizationCode: "fixture-apple-delete-code", appleNonce: appleNonce)
        check(interrupted == .incomplete, "Lost Apple deletion response must not ask for another authorization automatically")
        check(store.deletionPending && store.isSignedIn,
              "Lost Apple deletion response must retain pending state and authentication")
        await store.refresh()
        await store.invalidateAppleSession(userID: appleID)
        check(store.deletionPending && store.isSignedIn && store.appleUserID == appleID,
              "Apple credential revocation while deletion is pending must not invalidate retained confirmation state")
        check(await service.currentUserID() == userA && (try? vault.load()) == proof,
              "Pending deletion must preserve the exact session proof despite an Apple revocation callback")
        let confirmed = await store.deleteAccountAndData()
        check(confirmed == .complete, "Retained proof must report completed deletion when the server confirms absence")
        check(!store.deletionPending && !store.isSignedIn && (try? vault.load()) == nil,
              "Retained Apple deletion proof must permit confirmation retry and then be erased")
        check(fixture.observed("/functions/v1/delete-account").count == 2
              && fixture.observed("/auth/v1/token").isEmpty && fixture.observed("/auth/v1/logout").isEmpty,
              "Apple deletion confirmation must retry the deletion endpoint without replacing its retained proof")
    }

    func appleCredentialRevocation() async {
        for networkAvailable in [true, false] {
            fixture.reset(sharing: true)
            let vault = MemoryVault()
            let service = api(vault: vault)
            do { _ = try await service.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce) }
            catch { check(false, "Revocation fixture must first authenticate: \(error)"); continue }
            fixture.clearRequests()
            if !networkAvailable { fixture.fail("/auth/v1/logout", statuses: [URLError.notConnectedToInternet.rawValue]) }
            let defaults = isolatedDefaults()
            let journal = DiscoveryJournal(defaults: defaults)
            let store = SocialStore(journal: journal, defaults: defaults, photoDirectory: photoDirectory, configuration: configuration, api: service,
                                    appleCredentialIsAuthorized: { _ in false })
            await store.refresh()
            check(!store.isSignedIn && store.appleUserID == nil && (try? vault.load()) == nil,
                  "Definitive Apple revocation must remove local access even when hosted logout is offline")
            let logout = fixture.observed("/auth/v1/logout")
            check(logout.count == 1 && logout.first?.query == "scope=local",
                  "Definitive Apple revocation must attempt to end this hosted session")
            check(fixture.observed("/rest/v1/rpc/get_my_profile").isEmpty
                  && fixture.observed("/rest/v1/rpc/sync_explorations").isEmpty,
                  "A revoked Apple identity must be checked before fetching profile or uploading exploration")
        }

        fixture.reset(sharing: true)
        let vault = MemoryVault()
        let service = api(vault: vault)
        do { _ = try await service.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce) }
        catch { check(false, "Unavailable-state fixture must authenticate: \(error)"); return }
        fixture.clearRequests()
        let defaults = isolatedDefaults()
        let store = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults, photoDirectory: photoDirectory, configuration: configuration, api: service, appleCredentialIsAuthorized: { _ in nil })
        await store.refresh()
        let restoredID = await service.currentUserID()
        check(store.isSignedIn && restoredID == userA,
              "An unavailable Apple credential-state check must preserve a valid persisted account")
        check(fixture.observed("/auth/v1/logout").isEmpty && (try? vault.load()) != nil,
              "A network error checking Apple state must not revoke or erase the session")
        check(fixture.observed("/rest/v1/rpc/get_my_profile").count == 1,
              "A temporary Apple status failure must allow the independently valid hosted session to load")

        fixture.reset()
        let raceVault = MemoryVault()
        let raceService = api(vault: raceVault)
        do { _ = try await raceService.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce) }
        catch { check(false, "Revocation race fixture must authenticate: \(error)"); return }
        let appleID = await raceService.currentAppleUserID()!
        responseGate.arm("/auth/v1/logout")
        let olderRevocation = Task { try? await raceService.revokeAppleSession(userID: appleID) }
        guard await waitForHeldResponse() else {
            check(false, "Revocation race must hold its hosted logout response")
            responseGate.release(); olderRevocation.cancel(); return
        }
        check(await raceService.currentUserID() == nil && (try? raceVault.load()) == nil,
              "Definitive revocation must stop local authenticated requests while hosted logout is still pending")
        fixture.switchAccount(to: userB)
        do { _ = try await raceService.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce) }
        catch { check(false, "New account must sign in while older logout is pending: \(error)") }
        responseGate.release()
        check(await olderRevocation.value == false, "Late Apple revocation must not clear a newer account's session")
        check(await raceService.currentUserID() == userB,
              "A hosted logout response for A must preserve B's newer local identity")
        let persisted = (try? raceVault.load()).flatMap { $0 }.flatMap { try? JSONDecoder().decode(SocialSession.self, from: $0) }
        check(persisted?.user.id == userB, "Late Apple revocation must preserve the newer account's secure credentials")
    }

    func appleProfilePrivacy() async {
        fixture.reset(profile: false)
        let defaults = isolatedDefaults()
        var guestReading = CountryReadingProgress()
        guestReading.record(0.4)
        let guest = seedLegacyJournal(defaults, reading: ["MA": guestReading])
        let journal = DiscoveryJournal(defaults: defaults)
        let store = SocialStore(journal: journal, defaults: defaults, photoDirectory: photoDirectory, configuration: configuration,
                                api: api(vault: MemoryVault()))
        await store.refresh()
        check(!store.isSignedIn && store.profile == nil && journal.snapshot.entries.isEmpty && !store.travel.isAvailable,
              "An upgrade without credentials hides the guest workspace")
        await store.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: "Mira Apple")
        check(store.isSignedIn && store.profile == nil && store.needsProfileSetup && store.suggestedProfileName == "Mira Apple",
              "Apple's name prefills setup without publishing an unchosen profile")
        check(fixture.observed("/rest/v1/rpc/update_my_profile").isEmpty,
              "Authentication never submits a placeholder or Apple name without the profile choice")
        await store.completeProfileSetup(name: "Mira Apple", sharing: store.suggestedProfileSharing, automaticChecks: false)
        check(store.profile?.shareExploration == false && !fixture.observed("/rest/v1/rpc/sync_journal").isEmpty,
              "New Apple accounts sync privately until they opt in to sharing")
        check(!journal.visitedIDs.contains("FR"), "Apple sign-in must not merge a guest journal into the online account")
        check(journal.readingProgress(for: "MA").fraction == 0, "Signing in does not import guest reading progress")
        check(!submittedJournalIDs().contains("FR") && store.guestImport.shouldOffer(to: userA),
              "A guest journal stays available for deliberate import without sending its pending entries")
        await store.signOut()
        check(!store.isSignedIn && store.profile == nil && journal.snapshot.entries.isEmpty &&
              journal.readingProgress(for: "MA").fraction == 0, "Signing out hides both guest and account reading")
        journal.saveNote("Stale edit", for: CountryRepository.country(id: "FR")!)
        check(journal.snapshot.entries.isEmpty && defaults.data(forKey: DiscoveryJournal.key(for: nil)) == guest,
              "A delayed editor cannot modify or reveal the original guest journal after sign-out")

        fixture.reset(profile: true, sharing: true)
        let existingDefaults = isolatedDefaults()
        seedLegacyJournal(existingDefaults)
        let existingJournal = DiscoveryJournal(defaults: existingDefaults)
        let existing = SocialStore(journal: existingJournal, defaults: existingDefaults, photoDirectory: photoDirectory, configuration: configuration,
                                   api: api(vault: MemoryVault()))
        await existing.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: "Unwanted replacement")
        check(existing.isSignedIn && existing.profile?.displayName == "Mira",
              "Later Apple sign-in must preserve the existing chosen profile name")
        check(fixture.observed("/rest/v1/rpc/update_my_profile").isEmpty,
              "Apple full name must not overwrite an existing profile")
        check(!submittedJournalIDs().contains("FR") && fixture.observed("/rest/v1/rpc/sync_explorations").allSatisfy {
            !($0.json()["p_country_ids"] as? [String] ?? []).contains("FR")
        }, "Apple sign-in into a sharing account must not silently publish guest activity")

        fixture.reset()
        let deletionDefaults = isolatedDefaults()
        let deletionJournal = DiscoveryJournal(defaults: deletionDefaults)
        let deleting = SocialStore(journal: deletionJournal, defaults: deletionDefaults, photoDirectory: photoDirectory, configuration: configuration,
                                   api: api(vault: MemoryVault(savedSession())))
        await deleting.refresh()
        fixture.fail("/functions/v1/delete-account", statuses: [502])
        await deleting.deleteAccountAndData()
        fixture.clearRequests()
        fixture.switchAccount(to: userB)
        await deleting.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: "Other account")
        check(deleting.deletionPending && deleting.profile?.id == userA,
              "Blocked Apple recovery must preserve the original pending deletion identity")
        check(fixture.observed("/auth/v1/token").isEmpty && deleting.errorMessage != nil,
              "Pending deletion must block Apple token exchange because it could recreate an already-deleted account")
        check(fixture.observed("/functions/v1/delete-account").isEmpty,
              "Apple recovery must never delete a different user's account")
    }

    func appleDeletionContract() async {
        fixture.reset()
        let vault = MemoryVault(savedSession())
        let service = api(vault: vault)
        fixture.fail("/functions/v1/delete-account", statuses: [409], code: "apple_reauthentication_required")
        do {
            try await service.deleteAccount()
            check(false, "Apple deletion challenge must not be treated as completed deletion")
        } catch {
            check((error as? SocialError)?.localizedDescription == SocialError.appleReauthenticationRequired.localizedDescription,
                  "Apple deletion challenge must request fresh native Apple authorization")
            check(await service.currentUserID() == userA && (try? vault.load()) != nil,
                  "Apple reauthentication requirement must preserve the session for deletion retry")
        }
        fixture.clearRequests()
        fixture.respond("/functions/v1/delete-account", json: #"{"deleted":true,"apple_revocation":"revoked"}"#)
        do {
            let result = try await service.deleteAccount(appleAuthorizationCode: "fixture-apple-one-time-code", appleNonce: appleNonce)
            check(result.deleted && result.appleRevocation == "revoked", "Confirmed deletion should preserve the server's Apple revocation result")
            let request = fixture.observed("/functions/v1/delete-account").first
            check(request?.json()["apple_authorization_code"] as? String == "fixture-apple-one-time-code"
                  && request?.json()["apple_nonce"] as? String == appleNonce,
                  "Deletion must send the fresh one-time authorization code and its raw nonce to the backend")
            check(request?.json()["apple_manual_revocation"] == nil,
                  "Native revocation path must not silently opt into manual revocation")
            check(await service.currentUserID() == nil && (try? vault.load()) == nil,
                  "Confirmed Apple deletion must remove all stored session credentials")
        } catch { check(false, "Fresh Apple authorization deletion fixture should succeed: \(error)") }

        fixture.reset()
        let defaults = isolatedDefaults()
        let journal = DiscoveryJournal(defaults: defaults)
        let store = SocialStore(journal: journal, defaults: defaults, photoDirectory: photoDirectory, configuration: configuration,
                                api: api(vault: MemoryVault(savedSession())))
        await store.refresh()
        fixture.respond("/functions/v1/delete-account", json: #"{"deleted":true,"apple_revocation":"manual_required"}"#)
        await store.deleteAccountAndData(appleManualRevocation: true)
        check(!store.isSignedIn && store.profile == nil && !store.deletionPending,
              "Confirmed manual-revocation deletion must still erase the app account and local data")
        check(store.appleRevocationNeedsManualAction, "Manual revocation requirement must remain visible after deletion")
        check(fixture.observed("/functions/v1/delete-account").last?.json()["apple_manual_revocation"] as? Bool == true,
              "Manual revocation fallback must be an explicit deletion request flag")
        let relaunched = SocialStore(journal: journal, defaults: defaults, photoDirectory: photoDirectory, configuration: nil)
        check(relaunched.appleRevocationNeedsManualAction, "Manual Apple revoke instructions must survive a relaunch")
        relaunched.dismissAppleRevocationNotice()
        check(!relaunched.appleRevocationNeedsManualAction && !defaults.bool(forKey: "niche.appleRevocationNeedsManualAction"),
              "Explicitly dismissing manual Apple instructions must clear their persisted notice")

        fixture.reset()
        let retryDefaults = isolatedDefaults()
        let retryJournal = DiscoveryJournal(defaults: retryDefaults)
        let retryStore = SocialStore(journal: retryJournal, defaults: retryDefaults, photoDirectory: photoDirectory, configuration: configuration,
                                     api: api(vault: MemoryVault(savedSession())))
        await retryStore.refresh()
        fixture.fail("/functions/v1/delete-account", statuses: [409], code: "apple_reauthentication_required")
        let challenge = await retryStore.deleteAccountAndData()
        check(challenge == .appleAuthorizationRequired && retryStore.deletionPending,
              "An explicit backend Apple challenge must distinguish authorization from an incomplete deletion")
        fixture.fail("/functions/v1/delete-account", statuses: [503])
        let unavailable = await retryStore.deleteAccountAndData()
        check(unavailable == .incomplete && retryStore.requiresAppleAuthorizationForDeletion,
              "A transient retry failure must not re-open Apple authorization merely because the account uses Apple")
        let completed = await retryStore.deleteAccountAndData(appleAuthorizationCode: "fixture-new-code", appleNonce: appleNonce)
        check(completed == .complete && !retryStore.deletionPending,
              "Confirmed retry with fresh Apple authorization must report completion")
    }

    func reportContract() async {
        fixture.reset()
        let service = api(vault: MemoryVault(savedSession()))
        let acceptedReasons: Set<String> = ["inappropriate_name", "inappropriate_photo", "harassment", "spam", "other"]
        check(Set(ProfileReportReason.allCases.map(\.rawValue)) == acceptedReasons,
              "Report choices must exactly cover the server's constrained reason codes")
        for reason in ProfileReportReason.allCases {
            do { try await service.report(friendA, reason: reason.rawValue) }
            catch { check(false, "Valid report reason must reach the service: \(reason.rawValue)") }
        }
        let reports = fixture.observed("/rest/v1/rpc/report_user")
        check(reports.count == acceptedReasons.count, "Each report choice must produce one report RPC")
        check(Set(reports.compactMap { $0.json()["p_reason"] as? String }) == acceptedReasons,
              "Report payloads must contain server reason codes, never display labels")
        check(reports.allSatisfy { UUID(uuidString: $0.json()["p_user_id"] as? String ?? "") == friendA },
              "Report payloads must identify the selected profile")
        let full = String(repeating: "x", count: 500)
        do { try await service.report(friendA, reason: "other", details: full) }
        catch { check(false, "A report can use its full 500-character allowance") }
        do {
            try await service.report(friendA, reason: "other", details: full + "x")
            check(false, "An oversized report must never be sent or silently shortened")
        } catch SocialError.rejected {}
        catch { check(false, "An oversized report should be rejected before sending") }
        let submitted = fixture.observed("/rest/v1/rpc/report_user")
        check(submitted.count == reports.count + 1 && submitted.last?.json()["p_details"] as? String == full,
              "The service receives only the complete in-limit report")
    }

    func privateJournalRecovery() async {
        fixture.reset(sharing: false)
        let defaults = isolatedDefaults()
        defaults.set(userA.uuidString, forKey: "niche.localOwnerID")
        let journal = DiscoveryJournal(defaults: defaults)
        let service = api(vault: MemoryVault(savedSession()))
        let store = SocialStore(journal: journal, defaults: defaults, configuration: configuration, api: service)
        await store.refresh()
        let country = CountryRepository.country(id: "MA")!
        journal.toggleSaved(country)
        journal.saveNote("A private memory", for: country)
        fixture.fail("/rest/v1/rpc/sync_journal", statuses: [503])
        await store.synchronizeExploration()
        check(store.journalSyncFailed && journal.hasPendingChanges, "Failed journal upload keeps durable pending changes")
        check(DiscoveryJournal(defaults: defaults).note(for: "MA") == "A private memory", "Offline note survives a restart")
        await store.synchronizeExploration()
        check(!store.journalSyncFailed && !journal.hasPendingChanges, "A successful retry clears pending changes")
        check(store.profile?.shareExploration == false, "Private sync does not enable friend sharing")
        journal.saveNote("First revision", for: country)
        responseGate.arm("/rest/v1/rpc/sync_journal")
        let syncing = Task { await store.synchronizeExploration() }
        guard await waitForHeldResponse() else { check(false, "Journal race must hold response"); responseGate.release(); syncing.cancel(); return }
        journal.saveNote("Most recent revision", for: country)
        responseGate.release()
        await syncing.value
        check(journal.note(for: "MA") == "Most recent revision" && !journal.hasPendingChanges,
              "An edit during upload is sent next and never replaced by the earlier response")
        let export = await store.exportData()
        let document = export.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        let local = document?["local"] as? [String: Any]
        check((local?["journalEntries"] as? [[String: Any]] ?? []).contains { $0["note"] as? String == "Most recent revision" }, "Local export contains private notes")
        responseGate.arm("/rest/v1/rpc/sync_journal")
        journal.saveNote("Before signing out", for: country)
        let leaving = Task { await store.synchronizeExploration() }
        guard await waitForHeldResponse() else { check(false, "Account switch race must hold journal response"); responseGate.release(); leaving.cancel(); return }
        await store.signOut()
        responseGate.release()
        await leaving.value
        check(journal.note(for: "MA").isEmpty && !store.isSignedIn, "Late account sync cannot expose a note after sign-out")
        await store.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: nil)
        check(journal.note(for: "MA") == "Before signing out", "Returning to the account restores its own private note")
    }

    func whereNextDiscovery() async {
        fixture.reset()
        let endpoint = "/functions/v1/where-next"
        let defaults = isolatedDefaults()
        let service = api(vault: MemoryVault(savedSession()))
        func makeStore(_ defaults: UserDefaults) -> SocialStore {
            let store = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                                    configuration: configuration, api: service)
            store.whereNextSession.debounce = .milliseconds(30)
            return store
        }
        func settle(_ store: SocialStore) async {
            while let task = store.travel.whereNextTask { await task.value }
        }
        func requests(_ action: String) -> [ObservedRequest] {
            fixture.observed(endpoint).filter { $0.json()["action"] as? String == action }
        }
        let store = makeStore(defaults)
        await store.refresh()
        let workspace = store.travel.workspaceID
        check(!store.shouldOfferPersonalPicks, "An empty Passport and style skip the automatic permission step")
        var prefs = SuggestionPreferences(interests: [.history, .food], budget: 2,
                                          answers: [.linger, .plan, .quiet, .streets])
        check(store.travel.setSuggestionSettings(try? JSONEncoder().encode(prefs)),
              "Restore an existing style without a grant")
        check(store.shouldOfferPersonalPicks, "A saved style alone prompts on the next spin")
        store.declinePersonalPicks(workspace: UUID())
        check(store.shouldOfferPersonalPicks, "An obsolete screen cannot answer for a different workspace")
        store.declinePersonalPicks(workspace: workspace)
        let declined = makeStore(defaults)
        await declined.refresh()
        check(!store.shouldOfferPersonalPicks && !declined.shouldOfferPersonalPicks &&
              SuggestionPreferences.read(declined.travel.suggestionSettings) == prefs,
              "Not now survives relaunch and preserves saved style for a later explicit grant")
        store.scheduleWhereNextRefresh()
        check(!store.whereNextAIEnabled && fixture.observed(endpoint).isEmpty,
              "Sign-in and local quiz never grant AI access")
        fixture.fail(endpoint, statuses: [404])
        store.saveWhereNext(prefs, workspace: workspace, grantAI: true)
        check(store.isGeneratingWhereNext && store.whereNextAIStatus == nil,
              "Wait from the initial permission check without a second loading label")
        await settle(store)
        check(!store.isGeneratingWhereNext && !store.whereNextAIEnabled && store.whereNextAIIDs.isEmpty && requests("refresh").isEmpty,
              "Older backends fail closed without uploading a profile")
        check(store.whereNextAIStatus != nil, "Explain an unavailable personal service")
        check(store.shouldOfferPersonalPicks, "A failed grant can be retried explicitly on the next spin")
        check(!store.saveWhereNext(prefs, workspace: workspace), "Personalizing requires permission")
        store.scheduleWhereNextRefresh()
        check(requests("enable").isEmpty, "Saving a stale form cannot enable disclosure")

        fixture.clearRequests()
        store.saveWhereNext(prefs, workspace: workspace, grantAI: true)
        await settle(store)
        check(!store.isGeneratingWhereNext && store.whereNextAIEnabled && !store.shouldOfferPersonalPicks &&
              store.whereNextAIIDs.first == "SI" && requests("refresh").count == 1,
              "One explicit grant gets a quiz-based shortlist with zero visits")
        let first = requests("refresh").first
        let quiz = first?.json()["profile"] as? [String: Any]
        check(first?.authorization == "Bearer " + accessSecret && first?.cacheControl == "no-store" &&
              first?.apiKey == configuration.publicAPIKey && first?.json()["owner"] as? String == userA.uuidString,
              "Private Edge requests are authenticated, scoped and uncached")
        check(quiz?["answers"] as? [String] == ["linger", "plan", "quiet", "streets"] &&
              quiz?["visited"] as? [String] == [] && quiz?["interests"] as? [String] == ["Food", "History"] &&
              requests("status").allSatisfy { $0.json()["profile"] == nil } &&
              requests("enable").allSatisfy { $0.json()["profile"] == nil },
              "Only an authorized refresh carries choices")
        let restored = makeStore(defaults)
        check(restored.whereNextAIIDs.isEmpty, "An unresolved sign-in cannot open a shortlist")
        await restored.refresh()
        fixture.fail(endpoint, statuses: [503])
        restored.scheduleWhereNextRefresh()
        check(!restored.isGeneratingWhereNext, "Consent checks leave valid cached picks immediately available")
        await settle(restored)
        check(restored.whereNextAIIDs == store.whereNextAIIDs && requests("refresh").count == 1,
              "Reopening offline uses the same account’s fresh cache")
        let export = await store.exportData()
        let text = export.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        check(text.contains("suggestionPreferences") && text.contains("whereNextCountries") &&
              text.contains("whereNextAIEnabled"), "Private export includes choices, consent and valid picks")

        var trip = TravelVisit(countryId: "JP", year: 2025, month: 5, day: 8, durationDays: 12, rating: 5,
                               styles: ["Art", "private-freeform"], memory: "private-memory", city: "private-city")
        store.travel.save(trip)
        check(store.travel.rate("JP", stars: 4) == .saved && store.travel.isChangingStars, "Rate the new country")
        let waiting = store.whereNextRefreshID
        let checksBefore = requests("status").count
        store.scheduleWhereNextRefresh()
        await settle(store)
        check(requests("status").count > checksBefore && requests("refresh").count == 1,
              "Changing stars checks consent without generating an interim shortlist")
        store.travel.save(TravelVisit(countryId: "JP", rating: 4, styles: ["Art"]))
        store.travel.save(TravelVisit(countryId: "FR", rating: 2))
        check(store.travel.rate("FR", stars: 3) == .saved && store.travel.rankedCountryIDs == ["JP", "FR"],
              "Another change joins the same interim order")
        store.scheduleWhereNextRefresh()
        await settle(store)
        check(store.whereNextRefreshID == waiting && requests("refresh").count == 1,
              "Every change defers the refresh again")
        // Leaving the editor ends the debounce. The travel suite covers automatic settling.
        store.travel.finishChangingStars()
        check(store.whereNextRefreshID != waiting, "Refresh resumes once the stars settle")
        await store.syncTravel()
        check(store.whereNextAIIDs.isEmpty, "A meaningful trip change invalidates the previous picks immediately")
        for id in ["IT", "MX", "ES"] {
            prefs.feedback[id] = id != "ES"
            prefs.feedback["private-freeform"] = true
            store.saveWhereNext(prefs, workspace: workspace)
            store.scheduleWhereNextRefresh()
        }
        await settle(store)
        let last = requests("refresh").last
        let profile = last?.json()["profile"] as? [String: Any]
        let summaries = profile?["visits"] as? [[String: Any]]
        check(profile?["answers"] as? [String] == ["linger", "plan", "quiet", "streets"] &&
              profile?["visited"] as? [String] == ["FR", "JP"] && profile?["ranking"] as? [String] == ["JP", "FR"],
              "One grant combines existing style with subsequent visits and the full ranking")
        let repeatTrip = summaries?.first { $0["country"] as? String == "JP" }
        check(requests("refresh").count == 2 && profile?["likes"] as? [String] == ["IT", "MX"] &&
              profile?["passes"] as? [String] == ["ES"], "A burst of edits coalesces into one new shortlist")
        check(profile?["ranking"] as? [String] == ["JP", "FR"] && profile?["favorites"] == nil &&
              repeatTrip?["repeated"] as? Bool == true && repeatTrip?["rating"] as? Int == 4 &&
              repeatTrip?["styles"] as? [String] == ["Art"], "Rank contrasts and repeat visits use only closed signals")
        let wire = String(decoding: try! JSONSerialization.data(withJSONObject: profile ?? [:]), as: UTF8.self)
        check(!["private-", "2025", "duration", "city", "memory", trip.id.uuidString].contains(where: wire.contains),
              "No visit UUID, dates, duration, city, journal text or free-form fields in the profile")
        let original = store.whereNextRefreshID
        fixture.picks(["KR", "PT", "GE", "VN", "CO", "AT", "SI", "CR"])
        check(store.travel.rankCountries(["FR", "JP"]), "Reverse the two visited countries")
        check(store.whereNextRefreshID != original && store.whereNextAIIDs.isEmpty,
              "Reordering alone invalidates the old personal shortlist")
        store.scheduleWhereNextRefresh()
        await settle(store)
        let reordered = requests("refresh").last?.json()["profile"] as? [String: Any]
        check(reordered?["ranking"] as? [String] == ["FR", "JP"] && requests("refresh").count == 3,
              "A rank-only change reaches the provider in its new order")
        let updated = TravelSuggestions.picks(preferences: prefs, visits: store.travel.visits,
                                              modelIDs: store.whereNextAIIDs, seed: 4)
        check(updated.first?.id == "KR", "The new provider order leads the next spin")
        check(store.whereNextAIStatus == nil, "Refreshing a ranked shortlist finishes quietly")
        let previous = store.whereNextRefreshID
        trip = store.travel.visits.first { $0.id == trip.id }!
        trip.memory = "different memory"
        store.travel.save(trip)
        await store.syncTravel()
        check(store.whereNextRefreshID == previous && !store.whereNextAIIDs.isEmpty,
              "A note change leaves the cache and refresh identity untouched")
        fixture.picks(["JP", "JP", "ZZ", "ES"])
        prefs.budget = 3
        store.saveWhereNext(prefs, workspace: workspace)
        await settle(store)
        check(store.whereNextAIIDs.isEmpty && store.whereNextAIEnabled, "Bad, duplicate and excluded IDs fail closed")
        check(store.whereNextAIStatus == nil, "Invalid picks fall back without a notice")
        let previousStatusChecks = requests("status").count
        fixture.fail(endpoint, statuses: [429])
        store.scheduleWhereNextRefresh()
        await settle(store)
        check(requests("status").count == previousStatusChecks + 1 && !store.isGeneratingWhereNext &&
              store.whereNextAIEnabled && store.whereNextAIIDs.isEmpty && store.whereNextAIStatus == nil,
              "A rate limit ends the wait quietly without retrying or revoking the grant")
        fixture.picks(["SI", "PT", "GE", "VN", "CO", "AT", "KR", "CR"])
        responseGate.arm(endpoint, requiring: "countries")
        store.scheduleWhereNextRefresh()
        check(await waitForHeldResponse(), "Expected an in-flight shortlist")
        check(store.isGeneratingWhereNext, "A spin can wait for the shortlist after the grant")
        fixture.fail(endpoint, statuses: [503])
        store.saveWhereNext(nil, workspace: workspace)
        check(!store.isGeneratingWhereNext, "Withdrawal immediately ends the wait for a personal result")
        responseGate.release()
        await settle(store)
        check(!store.whereNextAIEnabled && store.travel.suggestionSettings == nil &&
              store.travel.whereNextAccount?.cache == nil && store.whereNextAIIDs.isEmpty,
              "Reset discards pending replies, settings and picks even when the server is offline")
        let resumed = makeStore(defaults)
        await resumed.refresh()
        resumed.scheduleWhereNextRefresh()
        await settle(resumed)
        check(requests("disable").count == 2 && resumed.travel.whereNextAccount == nil,
              "Pending withdrawal survives relaunch and retries without disclosing a profile")
        check(!resumed.shouldOfferPersonalPicks && !resumed.travel.visits.isEmpty,
              "A withdrawal never prompts again just because the Passport still has trips")

        let otherDevice = makeStore(isolatedDefaults())
        await otherDevice.refresh()
        resumed.saveWhereNext(prefs, workspace: resumed.travel.workspaceID, grantAI: true)
        await settle(resumed)
        check(!resumed.whereNextAIIDs.isEmpty && !otherDevice.whereNextAIEnabled,
              "New installations cannot inherit consent to send their own profile")
        let before = requests("refresh").count
        otherDevice.travel.save(TravelVisit(countryId: "NZ"))
        check(otherDevice.travel.rate("NZ", stars: 5) == .saved, "Leave an interim order on the other device")
        otherDevice.revokeWhereNextAI(workspace: otherDevice.travel.workspaceID)
        check(otherDevice.whereNextRefreshID == .revoke(otherDevice.travel.workspaceID),
              "Changing stars cannot postpone revocation")
        await settle(otherDevice)
        resumed.scheduleWhereNextRefresh()
        await settle(resumed)
        check(!resumed.whereNextAIEnabled && !resumed.shouldOfferPersonalPicks &&
              resumed.whereNextAIIDs.isEmpty && requests("refresh").count == before,
              "A fresh device can revoke, the first device checks consent before any new disclosure")

        let old = resumed.travel.workspaceID
        responseGate.arm(endpoint, requiring: #""enabled":true"#)
        resumed.saveWhereNext(prefs, workspace: old, grantAI: true)
        check(await waitForHeldResponse(), "Hold the server grant before the device can commit it")
        resumed.revokeWhereNextAI(workspace: old)
        responseGate.release()
        await settle(resumed)
        check(!resumed.whereNextAIEnabled && resumed.travel.whereNextAccount == nil &&
              requests("refresh").count == before, "A late grant cannot undo withdrawal or disclose a profile")

        responseGate.arm(endpoint, requiring: "countries")
        resumed.saveWhereNext(prefs, workspace: old, grantAI: true)
        check(await waitForHeldResponse(), "Expected a pending shortlist before changing accounts")
        await resumed.signOut()
        fixture.switchAccount(to: userB)
        await resumed.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: nil)
        responseGate.release()
        check(!resumed.isGeneratingWhereNext && !resumed.whereNextAIEnabled && resumed.whereNextAIIDs.isEmpty &&
              !resumed.saveWhereNext(prefs, workspace: old, grantAI: true) &&
              !resumed.revokeWhereNextAI(workspace: old), "No late response, grant or reset crosses accounts")
        await resumed.signOut()
        fixture.switchAccount(to: userA)
        await resumed.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: nil)
        await resumed.deleteAccountAndData()
        let erased = TravelStore(defaults: defaults)
        erased.activate(userA)
        check(erased.whereNextAccount == nil && !erased.skipsWhereNextPrompt && erased.suggestionSettings == nil,
              "Confirmed account deletion removes local consent, cache and choices")
    }

    func replayRecovery() async {
        let path = "/rest/v1/rpc/sync_travel_visits"
        let trip = ReplayTrip(country: "PT", year: 2024, month: 6, day: 4)
        func launch(_ defaults: UserDefaults, _ vault: MemoryVault) -> SocialStore {
            SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                        configuration: configuration, api: api(vault: vault))
        }
        func signIn(_ store: SocialStore) async {
            await store.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: nil)
        }
        func uploaded(to owner: UUID) -> Bool {
            fixture.observed(path).contains {
                $0.json()["p_owner"] as? String == owner.uuidString
                    && ($0.json()["p_changes"] as? [[String: Any]])?.isEmpty == false
            }
        }

        for revoke in [false, true] {
            fixture.reset()
            let defaults = isolatedDefaults(), vault = MemoryVault()
            let store = launch(defaults, vault)
            store.firstReplay.keep([trip])
            fixture.fail(path, statuses: [503])
            await signIn(store)
            check(store.activeOwner == userA && !store.travel.canAddSelectedCountries,
                  "A is signed in but the first pull is offline")
            if revoke {
                guard let appleID = store.appleUserID else { check(false, "Missing synthetic Apple ID"); continue }
                await store.invalidateAppleSession(userID: appleID)
            } else { await store.signOut() }
            check(store.activeOwner == nil, "The first session ended")
            fixture.switchAccount(to: userB)
            await signIn(store)
            await store.syncTravel()
            check(store.activeOwner == userB && store.travel.visits.isEmpty && store.firstReplay.offer(for: userB).isEmpty,
                  "B must never see A's replay after \(revoke ? "revocation" : "sign-out")")
            check(!uploaded(to: userB), "B must never upload A's replay after \(revoke ? "revocation" : "sign-out")")
        }

        for keep in [true, false] {
            fixture.reset()
            fixture.respond("/rest/v1/rpc/list_friends", json: "[]")
            let defaults = isolatedDefaults(), vault = MemoryVault()
            let store = launch(defaults, vault)
            store.firstReplay.keep([trip])
            store.firstReplay.keepsTrips = keep
            fixture.fail(path, statuses: [503])
            await signIn(store)
            check(store.activeOwner == userA && !store.travel.canAddSelectedCountries, "No first pull")
            let resumed = launch(defaults, vault)
            await resumed.refresh()
            await resumed.syncTravel()
            check(uploaded(to: userA) == keep, "Only upload opted-in trips (keep = \(keep))")
            check(resumed.travel.visits.count == (keep ? 1 : 0),
                  "Restoring the session must honor the original keep choice (\(keep))")
        }

        // Connected friends would see these countries, so this account is asked.
        fixture.reset()
        let connected = launch(isolatedDefaults(), MemoryVault())
        connected.firstReplay.keep([trip])
        await signIn(connected)
        await connected.syncTravel()
        check(!connected.friends.isEmpty && connected.travel.visits.isEmpty && !uploaded(to: userA)
              && connected.firstReplay.offer(for: userA).count == 1, "Friends never see a country that was added unasked")

        fixture.reset()
        let defaults = isolatedDefaults(), vault = MemoryVault()
        let guest = TravelStore(defaults: defaults)
        check(guest.save(trip.visit), "There is a guest visit")
        let journal = DiscoveryJournal(defaults: defaults)
        let store = SocialStore(journal: journal, defaults: defaults, configuration: configuration, api: api(vault: vault))
        check(!store.offersFirstReplay, "A guest goes to the gate")
        store.firstReplay.keep([ReplayTrip(country: "PT", year: 2024, month: 6, day: 4)])
        await signIn(store)
        check(store.guestImport.shouldOffer(to: userA), "The guest import decision is pending")
        do { try await store.guestImport.confirm(for: userA, journal: journal, travel: store.travel) }
        catch { check(false, "Guest import should succeed") }
        await store.syncTravel()
        check(store.travel.visits.count == 1, "The same visit from Photos and the guest Journal must only appear once. Got \(store.travel.visits.count)")

        fixture.reset()
        let first = launch(isolatedDefaults(), MemoryVault())
        await signIn(first)
        check(first.travel.canAddSelectedCountries && !first.travel.hasHistory, "Device 1 synced an empty Journal")
        await first.signOut()
        let second = launch(isolatedDefaults(), MemoryVault())
        await signIn(second)
        let remote = trip.visit
        check(second.travel.save(remote), "Device 2 adds the trip")
        await second.syncTravel()
        check(second.travel.isSynced(remote), "The remote Journal now has that trip")
        first.firstReplay.keep([ReplayTrip(country: "PT", year: 2024, month: 6, day: 4)])
        fixture.fail(path, statuses: [503])
        await signIn(first)
        await first.syncTravel()
        check(first.travel.visits.count == 1, "A failed pull must not let an old empty cache duplicate a remote visit. Got \(first.travel.visits.count)")

        fixture.reset()
        let device = isolatedDefaults(), session = MemoryVault()
        let deleting = launch(device, session)
        await deleting.refresh()
        check(deleting.offersFirstReplay && deleting.activeOwner == nil, "Clean install without a session")
        deleting.firstReplay.keep([trip])
        fixture.fail(path, statuses: [503])
        await signIn(deleting)
        check(deleting.firstReplay.isWaiting(for: userA), "The unsynced draft is still present")
        let video = deleting.replayVideoURL
        try! FileManager.default.createDirectory(at: video.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! Data("synthetic".utf8).write(to: video)
        fixture.fail("/functions/v1/delete-account", statuses: [503])
        await deleting.deleteAccountAndData()
        await deleting.syncTravel()
        check(deleting.deletionPending && deleting.activeOwner == nil && !deleting.offersFirstReplay && !uploaded(to: userA),
              "Pending deletion must prevent a replay claim")
        await deleting.deleteAccountAndData()
        check(!deleting.deletionPending && !FileManager.default.fileExists(atPath: video.path),
              "Confirmed deletion removes the video")
        let another = launch(device, session)
        fixture.switchAccount(to: userB)
        await signIn(another)
        await another.syncTravel()
        check(another.activeOwner == userB && another.travel.visits.isEmpty && !uploaded(to: userB),
              "A new account gets no draft from a deleted account")
    }

    func privateTravelRecovery() async {
        fixture.reset(sharing: true)
        let defaults = isolatedDefaults()
        let guestJournal = seedLegacyJournal(defaults, explored: "JP", saved: "JP", note: "Long ago?")
        let guest = TravelVisit(countryId: "JP", memory: "Only in guest")
        let directory = TravelStore.directory(for: defaults)
        let legacy = TravelStore(defaults: defaults)
        check(legacy.visits.isEmpty, "Legacy notes, reading and bookmarks are not trips")
        check(legacy.save(guest), "Seed the old app's private travel log before upgrading")
        let journal = DiscoveryJournal(defaults: defaults)
        let service = api(vault: MemoryVault())
        let store = SocialStore(journal: journal, defaults: defaults, configuration: configuration, api: service)
        await store.refresh()
        check(!store.travel.isAvailable && store.travel.visits.isEmpty && !store.travel.delete(guest),
              "The locked app cannot read or delete a guest trip")
        await store.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: nil)
        check(store.travel.owner == userA && store.travel.visits.isEmpty, "Apple entry selects a fresh travel workspace")
        let visit = TravelVisit(countryId: "FR", year: 2024, styles: ["Art"], memory: "Private visit", city: "Lyon")
        fixture.fail("/rest/v1/rpc/sync_travel_visits", statuses: [503])
        check(store.travel.save(visit), "An offline edit commits before any response")
        await store.syncTravel()
        check(store.travel.hasPendingChanges && store.travel.errorMessage != nil, "Travel failure stays visible")
        let resumed = SocialStore(journal: journal, defaults: defaults, configuration: configuration, api: service)
        check(resumed.travel.visits.isEmpty, "No private trips before session recovery")
        await resumed.refresh()
        check(resumed.travel.isSynced(visit) && resumed.travel.errorMessage == nil, "Foreground recovery retries the durable queue")
        let changes = fixture.observed("/rest/v1/rpc/sync_travel_visits")
        check(changes.allSatisfy { $0.json()["p_owner"] as? String == userA.uuidString && $0.cacheControl == "no-store" },
              "Travel requests identify the owner and disable caching")
        check(!fixture.observed().contains {
            let body = String(decoding: $0.body, as: UTF8.self)
            return body.contains("Only in guest") || body.contains("Long ago?")
        }, "No implicit transfer of guest trips or journal notes")
        check(!fixture.observed().contains { $0.path != "/rest/v1/rpc/sync_travel_visits"
            && String(decoding: $0.body, as: UTF8.self).contains("Private visit") }, "No travel text in social projections")
        let reinstall = isolatedDefaults()
        let fresh = SocialStore(journal: DiscoveryJournal(defaults: reinstall), defaults: reinstall,
                                configuration: configuration, api: service)
        await fresh.refresh()
        check(fresh.travel.visits == [visit], "Empty install restores trips from the authenticated endpoint")
        let dataURL = await fresh.exportData()
        let text = dataURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        check(text.contains("Private visit") && !text.contains("Only in guest"), "Private export contains only this workspace")
        await resumed.signOut()
        check(!resumed.travel.isAvailable && resumed.travel.visits.isEmpty && !resumed.travel.save(visit),
              "Signing out locks both private travel logs")
        check((try? TravelStore.guestHistory(in: directory).visits) == [guest],
              "Sign-out retains the original trip on disk")
        fixture.switchAccount(to: userB)
        await resumed.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: nil)
        check(resumed.travel.visits.isEmpty && !resumed.travel.delete(visit), "Another account cannot read or delete travel")
        await resumed.signOut()
        fixture.switchAccount(to: userA)
        await resumed.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: nil)
        fixture.fail("/functions/v1/delete-account", statuses: [503])
        await resumed.deleteAccountAndData()
        check(resumed.deletionPending && resumed.travel.visits.isEmpty && !resumed.travel.save(visit),
              "Pending deletion quarantines local travel")
        await resumed.deleteAccountAndData()
        let erased = TravelStore(defaults: defaults)
        erased.activate(userA)
        check(erased.visits.isEmpty, "Confirmed account erasure removes travel files")
        check((try? TravelStore.guestHistory(in: directory).visits) == [guest] &&
              defaults.data(forKey: DiscoveryJournal.key(for: nil)) == guestJournal,
              "Deleting an account preserves unclaimed guest travel and journal history")
    }

    func independentRankingRefresh() async {
        fixture.reset()
        let profilePath = "/rest/v1/rpc/get_my_profile"
        let visitsPath = "/rest/v1/rpc/sync_travel_visits"
        let defaults = isolatedDefaults()
        let cache = TravelStore(defaults: defaults)
        cache.activate(userA)
        let ids = ["JP", "FR"]
        check(cache.save(TravelVisit(countryId: "FR")) && cache.save(TravelVisit(countryId: "JP"))
              && cache.rankCountries(ids), "Prepared cached visits and ranking")
        cache.suspend()
        let store = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                                configuration: configuration, api: api(vault: MemoryVault(savedSession())))
        check(!store.travel.isAvailable && store.travel.rankedCountryIDs.isEmpty,
              "A defaults owner alone cannot unlock the cached order")
        fixture.fail(visitsPath, statuses: [503])
        responseGate.arm(profilePath)
        let launching = Task { await store.refresh() }
        guard await waitForHeldResponse() else {
            responseGate.release(); launching.cancel(); check(false, "Expected a stalled launch profile"); return
        }
        check(!store.hasLoadedProfile && store.travel.rankedCountryIDs == ids && store.travel.owner == userA,
              "An authenticated launch opens the matching cache while profile is stalled")
        for _ in 0..<300 where store.travel.errorMessage == nil { try? await Task.sleep(for: .milliseconds(2)) }
        check(fixture.observed(visitsPath).count == 1 && store.travel.hasPendingRanking,
              "Launch sync starts independently of the profile response and keeps failed ranking edits")
        await store.refresh()
        check(fixture.observed(visitsPath).count == 2 && !store.travel.hasPendingChanges
              && !store.hasLoadedProfile && store.travel.lastSyncedAt != nil,
              "Foreground retry completes while the social request is still held")
        responseGate.release()
        await launching.value
        await store.signOut()
        check(store.travel.rankedCountryIDs.isEmpty, "Sign-out hides the saved ranking")

        // A fresh installation has no local owner or saved ranking to rely on.
        let other = isolatedDefaults()
        let fresh = SocialStore(journal: DiscoveryJournal(defaults: other), defaults: other,
                                configuration: configuration, api: api(vault: MemoryVault()))
        responseGate.arm(profilePath)
        let login = Task { await fresh.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: nil) }
        guard await waitForHeldResponse() else {
            responseGate.release(); login.cancel(); check(false, "Expected a stalled sign-in profile"); return
        }
        for _ in 0..<300 where fresh.travel.rankedCountryIDs != ids { try? await Task.sleep(for: .milliseconds(2)) }
        check(fresh.travel.rankedCountryIDs == ids && !fresh.hasLoadedProfile,
              "A fresh sign-in restores the ranking before profile completion")
        responseGate.release()
        await login.value
        responseGate.arm(visitsPath)
        let rankingPull = Task { await fresh.syncTravel() }
        guard await waitForHeldResponse() else {
            responseGate.release(); rankingPull.cancel(); check(false, "Expected a held ranking pull"); return
        }
        await fresh.signOut()
        fixture.switchAccount(to: userB)
        await fresh.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: nil)
        responseGate.release()
        await rankingPull.value
        check(fresh.travel.owner == userB && fresh.travel.rankedCountryIDs.isEmpty && fresh.travel.visits.isEmpty,
              "A late response from another account cannot reopen rankings or visits")
        await fresh.clearLocalData()
        await store.clearLocalData()
    }

    func travelSessionExpiry() async {
        for expiredToken in [true, false] {
            fixture.reset()
            let defaults = isolatedDefaults()
            let journal = DiscoveryJournal(defaults: defaults)
            let vault = MemoryVault(savedSession())
            let service = api(vault: vault)
            let store = SocialStore(journal: journal, defaults: defaults, configuration: configuration, api: service)
            await store.refresh()
            let visit = TravelVisit(countryId: "ES", memory: "Owner draft")
            if expiredToken {
                fixture.fail("/rest/v1/rpc/sync_travel_visits", statuses: [401])
                fixture.fail("/auth/v1/token", statuses: [400])
            } else {
                fixture.fail("/rest/v1/rpc/sync_travel_visits", statuses: [403], code: "28000")
            }
            check(store.travel.save(visit), "A durable visit edit precedes a rejected credential")
            await store.syncTravel()
            check(!store.isSignedIn && store.travel.owner == nil && store.travel.visits.isEmpty,
                  "Expiry during automatic sync immediately hides the previous account")
            check((try? vault.load()) == nil, "A rejected session cannot reopen the account on next launch")
            await store.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: nil)
            check(store.travel.visits == [visit] && store.travel.isSynced(visit),
                  "Reauthorizing the same account retries the previous edit")
            await store.clearLocalData()
        }

        fixture.reset()
        let defaults = isolatedDefaults()
        let offline = TravelStore(defaults: defaults)
        offline.activate(userA)
        let visit = TravelVisit(countryId: "AU")
        check(offline.save(visit), "Prepared offline visit")
        let vault = MemoryVault(savedSession(expiresIn: -1))
        let store = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                                configuration: configuration, api: api(vault: vault))
        fixture.fail("/auth/v1/token", statuses: [URLError.notConnectedToInternet.rawValue])
        await store.refresh()
        check(store.travel.visits == [visit] && store.travel.hasPendingChanges && store.isSignedIn,
              "An offline token refresh keeps the owner's private log usable")
        await store.syncTravel()
        check(store.travel.isSynced(visit), "A later retry refreshes authorization and commits once")
        vault.failClear = true
        await store.signOut()
        check(!store.isSignedIn && store.travel.visits.isEmpty && store.errorMessage != nil,
              "A failed vault clear cannot leave signed-in trips on screen")
        vault.failClear = false
        await store.clearLocalData()
    }

    func profileSharingCompatibility() async {
        let ensure = "/rest/v1/rpc/ensure_private_account"
        let update = "/rest/v1/rpc/update_my_profile"
        fixture.reset(sharing: true)
        let defaults = isolatedDefaults()
        let service = api(vault: MemoryVault(savedSession()))
        let store = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                                configuration: configuration, api: service)
        await store.refresh()
        fixture.clearRequests()
        fixture.fail(ensure, statuses: [404], code: "PGRST202")
        await store.saveProfile(name: "Unsent", avatar: "leaf", sharing: nil, removePhoto: true, automaticChecks: true)
        check(fixture.observed().map(\.path) == [ensure] && store.errorMessage != nil &&
              store.profile?.shareExploration == true && store.profile?.automaticProfileChecksEnabled == false,
              "A legacy service receives no profile, consent or photo edits when sharing was left unchanged")

        fixture.clearRequests()
        await store.saveProfile(name: "Mira", avatar: "globe", sharing: false)
        check(fixture.observed(ensure).isEmpty && fixture.observed(update).first?.json()["p_share_exploration"] as? Bool == false &&
              store.profile?.shareExploration == false, "An explicit opt-out still works on the older service")

        fixture.clearRequests()
        fixture.respond(ensure, data: try! JSONEncoder().encode(userB))
        await store.saveProfile(name: "Unsent", avatar: "leaf", sharing: nil)
        check(fixture.observed().map(\.path) == [ensure] && store.errorMessage != nil,
              "An account response for a different owner cannot authorize a profile edit")

        fixture.reset()
        responseGate.arm(ensure)
        let edit = Task { await store.saveProfile(name: "Unsent", avatar: "leaf", sharing: nil, automaticChecks: true) }
        guard await waitForHeldResponse() else {
            responseGate.release(); edit.cancel(); check(false, "Expected a pending account check"); return
        }
        fixture.switchAccount(to: userB)
        _ = try? await service.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce)
        responseGate.release()
        await edit.value
        check(await service.currentUserID() == userB && fixture.observed(update).isEmpty &&
              fixture.observed("/rest/v1/rpc/set_profile_check_consent").isEmpty,
              "An account change during verification cancels the entire edit")
    }

    func sharingAndDeletion() async {
        fixture.reset()
        let defaults = isolatedDefaults()
        defaults.set(["Azonto"], forKey: "worldniche.culture.history.GH")
        defaults.set(userA.uuidString, forKey: "niche.localOwnerID")
        defaults.set(true, forKey: "niche.introCompleted.v1")
        seedLegacyJournal(defaults, saved: "CA", note: "Remember the market")
        let journal = DiscoveryJournal(defaults: defaults)
        let vault = MemoryVault(savedSession())
        let service = api(vault: vault)
        let store = SocialStore(journal: journal, defaults: defaults, photoDirectory: photoDirectory, configuration: configuration, api: service)
        await store.refresh()
        let welcome = store.introProgress.begin(for: userA, restoredSession: !store.startedWithApple,
                                                hasProfile: store.profile != nil, hasJournal: !journal.savedIDs.isEmpty,
                                                interrupted: false)
        check(store.activeOwner == userA && welcome == .upgrade, "The restored 1.x owner gets the 2.0 welcome")
        store.introProgress.complete(for: userA)
        check(journal.savedIDs.contains("CA") && journal.note(for: "FR") == "Remember the market" && store.travel.visits.isEmpty,
              "The welcome preserves the earlier library without fabricating visits")
        await store.synchronizeExploration()
        check(fixture.observed("/rest/v1/rpc/sync_explorations").isEmpty, "Private journal sync must not call the legacy sharing endpoint")
        let friends = try! JSONEncoder().encode(store.friends)
        let profiles = try! JSONSerialization.jsonObject(with: friends) as! [[String: Any]]
        check(profiles.count == 2 && profiles.allSatisfy { Set($0.keys) == ["id", "displayName", "avatar"] },
              "Both private and sharing legacy friends decode without reading activity")
        await store.saveProfile(name: "Mira", avatar: "leaf", sharing: true)
        await store.saveProfile(name: "Mira", avatar: "globe", sharing: nil)
        check(fixture.observed("/rest/v1/rpc/update_my_profile").last?.json()["p_share_exploration"] is NSNull &&
              store.profile?.shareExploration == true, "A cosmetic edit leaves the current sharing choice to the server")
        let uploads = fixture.observed("/rest/v1/rpc/sync_journal")
        check(!uploads.isEmpty && uploads.allSatisfy { $0.json()["p_owner"] as? String == userA.uuidString }, "Journal sync is bound to the signed-in owner")
        check(Set(journal.visitedIDs) == ["FR", "JP"], "Sync must merge valid remote countries and reject unknown IDs")
        check(uploads.contains { ($0.json()["p_changes"] as? [[String: Any]] ?? []).contains { $0["country_id"] as? String == "CA" && $0["saved"] as? Bool == true } }, "Saved countries sync privately even when friend sharing is off")
        fixture.clearRequests()
        fixture.fail("/functions/v1/delete-account", statuses: [502])
        await store.deleteAccountAndData()
        check(store.deletionPending && defaults.bool(forKey: "niche.deletionPending"), "Failed deletion must persist pending state")
        check(store.profile != nil && !journal.visitedIDs.isEmpty && journal.savedIDs.contains("CA"), "Failed deletion must keep local data for honest retry")
        check(defaults.stringArray(forKey: "worldniche.culture.history.GH") == ["Azonto"], "Unconfirmed deletion must preserve cultural history for retry")
        check((try? vault.load()) != nil && store.errorMessage != nil, "Failed deletion retains session and reports failure")
        fixture.clearRequests()
        await store.synchronizeExploration()
        await store.saveProfile(name: "Blocked change", avatar: "sun", sharing: true)
        _ = await store.createInvitation()
        await store.refresh()
        check(fixture.observed().isEmpty && store.profile?.displayName == "Mira", "Pending deletion pauses uploads, edits, invitations and ordinary refresh")
        let blockedExport = await store.exportData()
        check(blockedExport == nil && fixture.observed().isEmpty,
              "Pending deletion must block export without using or refreshing its preserved session")
        check(store.deletionPending && store.profile != nil && !journal.visitedIDs.isEmpty,
              "Blocked export must preserve pending deletion and local data")
        let relaunched = SocialStore(journal: journal, defaults: defaults, photoDirectory: photoDirectory, configuration: configuration, api: service)
        await relaunched.refresh()
        check(relaunched.deletionPending && fixture.observed().isEmpty, "Deletion safety state must survive store reconstruction without resync")
        await relaunched.deleteAccountAndData()
        check(!defaults.dictionaryRepresentation().keys.contains { $0.hasPrefix("niche.intro.v2.") },
              "Confirmed deletion removes the welcome receipt")
        check(!relaunched.deletionPending && !relaunched.isSignedIn && relaunched.profile == nil, "Confirmed remote deletion clears local account and pending state")
        check(journal.visitedIDs.isEmpty && journal.savedIDs.isEmpty && (try? vault.load()) == nil, "Confirmed deletion clears journal, saved countries and secure session")
        check(defaults.object(forKey: "worldniche.culture.history.GH") == nil, "Confirmed account deletion must erase local cultural reading history")
        check(fixture.observed("/functions/v1/delete-account").count == 1, "Deletion retry must actually contact delete endpoint")

        fixture.reset()
        let noAckDefaults = isolatedDefaults()
        let noAckJournal = DiscoveryJournal(defaults: noAckDefaults)
        let noAckStore = SocialStore(journal: noAckJournal, defaults: noAckDefaults, photoDirectory: photoDirectory, configuration: configuration, api: api(vault: MemoryVault(savedSession())))
        await noAckStore.refresh()
        fixture.acknowledgeDeletion(false)
        await noAckStore.deleteAccountAndData()
        check(noAckStore.deletionPending && noAckStore.profile != nil, "HTTP success without deletion acknowledgement must not erase local account")
    }

    func deletionAuthExpiry() async {
        fixture.reset()
        let defaults = isolatedDefaults()
        defaults.set(userA.uuidString, forKey: "niche.localOwnerID")
        let journal = DiscoveryJournal(defaults: defaults)
        journal.visit(CountryRepository.country(id: "FR")!)
        let store = SocialStore(journal: journal, defaults: defaults, photoDirectory: photoDirectory, configuration: configuration, api: api(vault: MemoryVault(savedSession())))
        await store.refresh()
        fixture.fail("/functions/v1/delete-account", statuses: [401])
        fixture.fail("/auth/v1/token", statuses: [401])
        await store.deleteAccountAndData()
        check(store.deletionPending && !store.isSignedIn, "Expired authorization during deletion must retain pending state and require reauthentication")
        await store.deleteAccountAndData()
        check(store.deletionPending && store.profile != nil && !journal.visitedIDs.isEmpty,
              "Retry without authentication must not silently turn cloud deletion into local erase")
    }

    func deletionConfirmationRetry() async {
        fixture.reset()
        // The first delete may have reached the server even though its response
        // was lost. A just-deleted account's refresh token no longer works, while
        // its still-valid JWT can prove identity to the idempotent delete endpoint.
        fixture.fail("/functions/v1/delete-account", statuses: [URLError.networkConnectionLost.rawValue])
        fixture.fail("/auth/v1/token", statuses: [401, 401])
        let vault = MemoryVault(savedSession(expiresIn: 30))
        let service = api(vault: vault)
        do {
            try await service.deleteAccount()
            check(false, "Lost deletion response must not be reported as confirmed success")
        } catch {
            check(await service.currentUserID() == userA && (try? vault.load()) != nil,
                  "Lost deletion response must retain the existing identity proof for confirmation retry")
        }
        check(fixture.observed("/auth/v1/token").isEmpty,
              "Deletion must not proactively refresh a still-valid token within the normal 60-second refresh window")
        check(fixture.observed("/functions/v1/delete-account").first?.authorization == "Bearer \(accessSecret)",
              "Deletion must use the exact preserved access token")
        do {
            try await service.deleteAccount()
            check(await service.currentUserID() == nil && (try? vault.load()) == nil,
                  "Confirmed deletion retry must finally clear secure and in-memory session")
        } catch { check(false, "Deletion confirmation retry must succeed using preserved JWT: \(error)") }
        let attempts = fixture.observed("/functions/v1/delete-account")
        check(attempts.count == 2 && attempts.allSatisfy { $0.authorization == "Bearer \(accessSecret)" },
              "Lost-response retry must reuse identity proof for the same account on both delete requests")
        check(fixture.observed("/auth/v1/token").isEmpty,
              "Deletion confirmation retry must never invalidate its proof by attempting token refresh")
    }

    func confirmedDeletionWithLockedVault() async {
        fixture.reset()
        let defaults = isolatedDefaults()
        let vault = MemoryVault(savedSession())
        vault.markerDefaults = defaults
        func launch() -> SocialStore {
            SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                        configuration: configuration, api: api(vault: vault))
        }
        let store = launch()
        await store.refresh()
        fixture.respond("/functions/v1/delete-account", json: #"{"deleted":true,"apple_revocation":"manual_required"}"#)
        vault.failClear = true
        let loads = vault.loads
        let result = await store.deleteAccountAndData(appleManualRevocation: true)
        check(result == .complete && !store.deletionPending && !store.isSignedIn && store.profile == nil,
              "A failed local credential erase cannot undo acknowledged account deletion")
        check(defaults.data(forKey: DiscoveryJournal.key(for: userA)) == nil && store.travel.owner == nil,
              "Confirmed deletion still erases the account workspace")
        check(store.errorMessage?.contains("saved sign-in") == true && store.appleRevocationNeedsManualAction,
              "The gate distinguishes device cleanup and manual Apple removal from an unconfirmed deletion")
        check(fixture.observed("/functions/v1/delete-account").count == 1, "Exactly one deletion was requested")
        fixture.clearRequests()
        let locked = launch()
        await locked.refresh()
        check(!locked.isSignedIn && !locked.deletionPending && vault.loads == loads && vault.clears == 2,
              "A locked relaunch retries credential cleanup without restoring the deleted identity")
        vault.failClear = false
        let unlocked = launch()
        await unlocked.refresh()
        check(!unlocked.isSignedIn && !unlocked.deletionPending && vault.loads == loads && vault.clears == 3 &&
              (try? vault.load()) == nil && fixture.observed().isEmpty,
              "Unlock completes cleanup without requesting another server deletion or creating an account")
    }

    func confirmedDeletionRetriesLocalFiles() async {
        fixture.reset()
        let defaults = isolatedDefaults()
        let directory = TravelStore.directory(for: defaults)
        defer { try? FileManager.default.removeItem(at: directory) }
        seedLegacyJournal(defaults, explored: "MA", note: "Private guest note")
        let other = TravelStore(defaults: defaults)
        other.activate(userB)
        let trip = TravelVisit(countryId: "JP")
        check(other.save(trip), "Seed an offline visit belonging to another account")
        other.suspend()
        let vault = MemoryVault(savedSession())
        vault.markerDefaults = defaults
        let journal = DiscoveryJournal(defaults: defaults)
        let store = SocialStore(journal: journal, defaults: defaults, configuration: configuration, api: api(vault: vault))
        await store.refresh()
        do {
            try await store.guestImport.confirm(for: userA, journal: journal, travel: store.travel)
            let archive = directory.appending(path: "guest-import.json")
            let original = try Data(contentsOf: archive)
            // Simulate a temporarily unreadable protected file across launches.
            try Data("{".utf8).write(to: archive, options: .atomic)
            let result = await store.deleteAccountAndData()
            check(result == .complete && !store.isSignedIn && !store.deletionPending &&
                  store.errorMessage?.contains("local data") == true,
                  "A blocked backup erase keeps the acknowledged account deleted and reports local cleanup")
            check(fixture.observed("/functions/v1/delete-account").count == 1, "Exactly one deletion was requested")
            fixture.clearRequests()
            let relaunched = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                                         configuration: configuration, api: api(vault: vault))
            await relaunched.refresh()
            check(relaunched.errorMessage?.contains("local data") == true &&
                  defaults.data(forKey: DiscoveryJournal.key(for: nil)) != nil,
                  "A locked relaunch keeps the cleanup request until ownership can be verified")
            try original.write(to: archive, options: .atomic)
            await relaunched.refresh()
            let restored = GuestImport(defaults: defaults)
            check(relaunched.errorMessage == nil && defaults.data(forKey: DiscoveryJournal.key(for: nil)) == nil &&
                  !restored.hasBackup(for: userA) && !restored.shouldOffer(to: userB),
                  "Unlock retires only the confirmed owner's backup and clears the recovery notice")
            other.activate(userB)
            check(other.visits == [trip] && other.hasPendingChanges && fixture.observed().isEmpty,
                  "Local cleanup preserves another account's pending edits and makes no service calls")
        } catch { check(false, "Could not exercise local file cleanup after deletion: \(error)") }
    }

    func deletionIdentity() async {
        fixture.reset()
        let defaults = isolatedDefaults()
        let journal = DiscoveryJournal(defaults: defaults)
        let vault = MemoryVault(savedSession())
        let service = api(vault: vault)
        let store = SocialStore(journal: journal, defaults: defaults, photoDirectory: photoDirectory, configuration: configuration, api: service)
        await store.refresh()
        journal.visit(CountryRepository.country(id: "FR")!)
        fixture.fail("/functions/v1/delete-account", statuses: [502])
        await store.deleteAccountAndData()
        check(store.deletionPending, "Wrong-account deletion fixture must first establish failed deletion")
        fixture.clearRequests()
        fixture.switchAccount(to: userB)
        await store.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: nil)
        check(fixture.observed().isEmpty && store.errorMessage?.contains("Contact support") == true,
              "Pending deletion blocks Apple sign-in so it cannot recreate the deleted account")
        do { _ = try await service.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce) }
        catch { check(false, "Different restored identity fixture must authenticate: \(error)") }
        await store.refresh()
        check(store.deletionPending && store.profile?.id == userA && journal.visitedIDs.contains("FR"),
              "Signing into a different account must not replace pending deletion's account or data")
        check(store.errorMessage != nil, "Wrong-account deletion recovery must explain the identity mismatch")
        await store.deleteAccountAndData()
        check(fixture.observed("/functions/v1/delete-account").isEmpty,
              "Deletion started for account A must never issue a delete request for account B")
        check(store.deletionPending, "Wrong-account recovery must retain the original deletion request")
    }

    func invitationLifecycle() async {
        fixture.reset()
        let defaults = isolatedDefaults()
        let store = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults, photoDirectory: photoDirectory, configuration: configuration,
                                api: api(vault: MemoryVault(savedSession())))
        let valid = configuration.invitationURL(token: inviteToken)!
        await store.openInvitation(valid)
        check(store.presentsInvitation && store.connectedFriend == nil && fixture.observed().isEmpty,
              "Cold-launch link waits for authenticated restoration before reading or redeeming invitation")
        await store.refresh()
        check(store.invitationConnected && store.connectedFriend?.displayName == "Jun", "Cold-launch invitation connects automatically after restoring account")
        check(fixture.observed("/rest/v1/rpc/accept_invite").count == 1, "Link tap automatically redeems one mutual friendship")
        let request = fixture.observed("/rest/v1/rpc/accept_invite").first
        check(request?.method == "POST" && request?.json()["p_token"] as? String == inviteToken && request?.authorization != nil,
              "Redemption requires authenticated POST with the validated invitation token")
        check(defaults.data(forKey: "niche.pendingInvitation.v1") == nil, "Confirmed friendship clears durable pending link")
        await store.openInvitation(valid)
        check(fixture.observed("/rest/v1/rpc/accept_invite").count == 1, "Duplicate delivery of completed link does not redeem twice")
        await store.openInvitation(URL(string: "https://evil.test/invite/\(inviteToken)")!)
        check(store.connectedFriend == nil && !store.hasPendingInvitation && store.invitationMessage != nil,
              "Invalid new link clears old invitation state and shows an actionable message")
        await store.acceptInvitation()
        check(fixture.observed("/rest/v1/rpc/accept_invite").count == 1, "Invalid link cannot leave a previous token available for retry")

        store.dismissInvitation()
        check(await store.createInvitation() == valid, "Create a new Passport invitation")
        check(fixture.observed("/rest/v1/rpc/create_passport_invite").first?.json()["p_owner"] as? String == userA.uuidString,
              "Issuing a new invitation is bound to the signed-in owner")
        fixture.respond("/rest/v1/rpc/preview_invite", json: """
        {"status":"available","display_name":"Jun","avatar":"wave","shares_passport":true}
        """)
        let connect = "/rest/v1/rpc/connect_friend"
        await store.openInvitation(valid)
        await store.openInvitation(valid)
        check(store.invitationConnected && store.connectedFriend?.displayName == "Jun" &&
              fixture.observed(connect).count == 1 &&
              fixture.observed(connect).first?.json() as? [String: String] == ["p_owner": userA.uuidString, "p_token": inviteToken],
              "One deliberate link open connects only this account and invitation, even with duplicate delivery")
        check(store.profile?.shareExploration == false, "Connecting Passports keeps the existing quiz and postcard choice")
        store.dismissInvitation()
        fixture.clearRequests()
        fixture.respond("/rest/v1/rpc/preview_invite", json: """
        {"status":"available","display_name":"Jun","already_friends":true,"shares_passport":true}
        """)
        await store.openInvitation(valid)
        check(fixture.observed(connect).isEmpty && fixture.observed("/rest/v1/rpc/accept_invite").count == 1,
              "An existing friendship keeps its individual grants")
    }

    func invitationForegroundOnly() async {
        fixture.reset()
        let defaults = isolatedDefaults()
        let service = api(vault: MemoryVault(savedSession()))
        let store = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                                configuration: configuration, api: service)
        let valid = configuration.invitationURL(token: inviteToken)!
        let preview = "/rest/v1/rpc/preview_invite"
        let connect = "/rest/v1/rpc/connect_friend"
        fixture.respond(preview, json: """
        {"status":"available","display_name":"Jun","shares_passport":true}
        """)
        await store.refresh()
        store.updateInvitationScene(.background)
        await store.openInvitation(valid)
        store.updateInvitationScene(.active)
        await store.refresh()
        check(fixture.observed(preview).isEmpty && fixture.observed(connect).isEmpty && !store.presentsInvitation,
              "A background delivery is never redeemed on foreground refresh")

        responseGate.arm(preview)
        let opening = Task { await store.openInvitation(valid) }
        guard await waitForHeldResponse() else {
            check(false, "Background race must hold preview"); responseGate.release(); opening.cancel(); return
        }
        store.updateInvitationScene(.background)
        store.updateInvitationScene(.active)
        responseGate.release()
        await opening.value
        await store.refresh()
        check(fixture.observed(connect).isEmpty && fixture.observed("/rest/v1/rpc/accept_invite").isEmpty,
              "Foreground return cannot accept a preview interrupted by backgrounding")

        fixture.clearRequests()
        struct Saved: Encodable { let url: URL; let owner: UUID; let receivedAt: Date }
        defaults.set(try! JSONEncoder().encode(Saved(url: valid, owner: userA, receivedAt: Date())),
                     forKey: "niche.pendingInvitation.v1")
        let restored = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                                   configuration: configuration, api: service)
        await restored.refresh()
        check(fixture.observed(preview).isEmpty && fixture.observed(connect).isEmpty && !restored.hasPendingInvitation,
              "A persisted URL from an earlier session cannot enroll even its original owner")

        restored.updateInvitationScene(.inactive)
        await restored.openInvitation(valid)
        check(fixture.observed(preview).isEmpty, "An explicit open waits for an active scene")
        restored.updateInvitationScene(.active)
        await restored.resumeInvitation()
        check(restored.invitationConnected && fixture.observed(connect).count == 1,
              "The active scene handles a fresh open exactly once")
        restored.dismissInvitation()

        fixture.clearRequests()
        responseGate.arm(preview)
        let older = Task { await restored.openInvitation(valid) }
        guard await waitForHeldResponse() else {
            check(false, "Replacement race must hold preview"); responseGate.release(); older.cancel(); return
        }
        let replacement = String(repeating: "2", count: 64)
        await restored.openInvitation(configuration.invitationURL(token: replacement)!)
        responseGate.release()
        await older.value
        check(fixture.observed(connect).map { $0.json()["p_token"] as? String } == [replacement],
              "Only the most recent foreground Passport link can connect after a delayed preview")
    }

    func invitationAuthenticationPersistence() async {
        let valid = configuration.invitationURL(token: inviteToken)!
        for scenario in ["dismiss", "restore", "replace", "private", "accept"] {
            fixture.reset(sharing: true)
            let defaults = isolatedDefaults()
            let store = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                                    configuration: configuration, api: api(vault: MemoryVault()))
            await store.refresh()
            await store.openInvitation(valid)
            check(!store.acceptsInvitationOnSignIn && fixture.observed().isEmpty,
                  "A signed-out link never preselects a friendship or fetches a profile")
            if scenario != "private" { store.acceptsInvitationOnSignIn = true }
            switch scenario {
            case "dismiss":
                store.dismissInvitation()
                check(!store.acceptsInvitationOnSignIn && defaults.data(forKey: "niche.pendingInvitation.v1") == nil,
                      "Dismissing an invitation removes the pending choice and token")
            case "replace":
                await store.openInvitation(configuration.invitationURL(token: String(repeating: "9", count: 64))!)
                check(!store.acceptsInvitationOnSignIn, "Approval cannot transfer to a replacement link")
            case "restore":
                let restored = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                                           configuration: configuration, api: api(vault: MemoryVault(savedSession(user: userB))))
                fixture.reset(user: userB, sharing: true)
                await restored.refresh()
                check(restored.activeOwner == userB && !restored.hasPendingInvitation &&
                      fixture.observed("/rest/v1/rpc/preview_invite").isEmpty && fixture.observed("/rest/v1/rpc/accept_invite").isEmpty,
                      "A previously unbound link cannot connect an account restored without the gate")
                continue
            default: break
            }
            await store.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: nil)
            let accepted = scenario == "accept"
            check(store.activeOwner == userA && !store.hasPendingInvitation && store.invitationConnected == accepted &&
                  fixture.observed("/rest/v1/rpc/preview_invite").count == (accepted ? 1 : 0) &&
                  fixture.observed("/rest/v1/rpc/accept_invite").count == (accepted ? 1 : 0),
                  "Only the invitation explicitly selected at sign-in can create a friendship (\(scenario))")
        }

        for optedIn in [false, true] {
            fixture.reset()
            fixture.respond("/rest/v1/rpc/preview_invite", json: """
            {"status":"available","display_name":"Jun","shares_passport":true}
            """)
            let defaults = isolatedDefaults()
            let store = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                                    configuration: configuration, api: api(vault: MemoryVault()))
            await store.refresh()
            await store.openInvitation(valid)
            store.acceptsInvitationOnSignIn = optedIn
            await store.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: nil)
            check(store.invitationConnected == optedIn && fixture.observed("/rest/v1/rpc/connect_friend").count == (optedIn ? 1 : 0),
                  "A signed-out Passport invitation requires the current gate choice")
        }

        for firstAttemptFails in [false, true] {
            fixture.reset(profile: false)
            let defaults = isolatedDefaults()
            let vault = MemoryVault()
            let service = api(vault: vault)
            let beforeRestart = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults, photoDirectory: photoDirectory, configuration: configuration, api: service)
            await beforeRestart.openInvitation(configuration.invitationURL(token: inviteToken)!)
            check(defaults.data(forKey: "niche.pendingInvitation.v1") != nil && fixture.observed().isEmpty,
                  "Signed-out invitation persists without exposing a profile or redeeming anonymously")
            let restored = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults, photoDirectory: photoDirectory, configuration: configuration, api: service)
            check(restored.hasPendingInvitation && restored.presentsInvitation, "Pending invitation survives process restart before sign-in")
            check(!restored.acceptsInvitationOnSignIn, "A restored invitation requires a fresh choice")
            restored.acceptsInvitationOnSignIn = true
            if firstAttemptFails {
                fixture.fail("/auth/v1/token", statuses: [401])
                await restored.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: "Apple Explorer",
                                               shareExplorationForNewAccount: false)
                check(restored.hasPendingInvitation && !restored.acceptsInvitationOnSignIn &&
                      fixture.observed("/rest/v1/rpc/accept_invite").isEmpty,
                      "Rejected Apple authorization keeps the invitation and resets the choice")
                restored.acceptsInvitationOnSignIn = true
            }
            await restored.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: "Apple Explorer",
                                           shareExplorationForNewAccount: false)
            check(restored.needsProfileSetup && restored.hasPendingInvitation && fixture.observed("/rest/v1/rpc/accept_invite").isEmpty,
                  "Apple signup preserves its invitation until a real profile is chosen")
            await restored.completeProfileSetup(name: "Chosen Friend Name", sharing: restored.suggestedProfileSharing, automaticChecks: false)
            check(restored.invitationConnected && fixture.observed("/rest/v1/rpc/accept_invite").count == 1,
                  "Completing Apple signup automatically resumes the invitation once")
            let paths = fixture.observed().map(\.path)
            check((paths.firstIndex(of: "/rest/v1/rpc/update_my_profile") ?? 999) < (paths.firstIndex(of: "/rest/v1/rpc/accept_invite") ?? 0),
                  "New account profile exists before redeeming the friend link")
            check(restored.profile?.shareExploration == false, "Connecting a friend preserves the explicitly off signup choice")
            let afterSuccess = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults, photoDirectory: photoDirectory, configuration: configuration, api: service)
            await afterSuccess.refresh()
            check(!afterSuccess.hasPendingInvitation && fixture.observed("/rest/v1/rpc/accept_invite").count == 1,
                  "Cold restart after confirmation cannot replay a completed invitation")
        }
    }

    func invitationFailuresAndReplay() async {
        fixture.reset()
        let defaults = isolatedDefaults()
        let store = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults, photoDirectory: photoDirectory, configuration: configuration,
                                api: api(vault: MemoryVault(savedSession())))
        await store.refresh()
        fixture.fail("/rest/v1/rpc/accept_invite", statuses: [URLError.networkConnectionLost.rawValue])
        await store.openInvitation(configuration.invitationURL(token: inviteToken)!)
        check(store.hasPendingInvitation && !store.invitationConnected && store.canRetryInvitation,
              "Lost redemption response retains durable retry instead of claiming success")
        await store.resumeInvitation()
        check(fixture.observed("/rest/v1/rpc/accept_invite").count == 1, "Transient failures do not cause an automatic request loop")
        fixture.respond("/rest/v1/rpc/accept_invite", json: "{\"status\":\"already_friends\",\"friend_id\":\"\(friendA.uuidString)\"}")
        fixture.fail("/rest/v1/rpc/list_friends", statuses: [URLError.notConnectedToInternet.rawValue])
        await store.acceptInvitation()
        check(store.invitationConnected && !store.hasPendingInvitation && store.invitationMessage == "You’re already friends.",
              "Idempotent replay confirms a lost success even if subsequent friend-list refresh fails")
        check(defaults.data(forKey: "niche.pendingInvitation.v1") == nil, "Friend-list failure must not retain a confirmed token")
        for status in ["self", "unavailable"] {
            store.dismissInvitation()
            fixture.clearRequests()
            fixture.respond("/rest/v1/rpc/preview_invite", json: "{\"status\":\"\(status)\"}")
            await store.openInvitation(configuration.invitationURL(token: inviteToken)!)
            check(!store.hasPendingInvitation && store.invitationMessage != nil && fixture.observed("/rest/v1/rpc/accept_invite").isEmpty,
                  "\(status) invitation ends gracefully without redemption or leaking block details")
        }
    }

    func invitationRecoveryAndExpiry() async {
        fixture.reset(profile: false)
        let defaults = isolatedDefaults()
        let service = api(vault: MemoryVault(savedSession()))
        let store = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults, photoDirectory: photoDirectory,
                                configuration: configuration, api: service)
        await store.openInvitation(configuration.invitationURL(token: inviteToken)!)
        fixture.fail("/rest/v1/rpc/update_my_profile", statuses: [URLError.notConnectedToInternet.rawValue])
        await store.refresh()
        await store.completeProfileSetup(name: "Chosen Friend", sharing: true, automaticChecks: false)
        check(store.hasPendingInvitation && store.invitationMessage != nil && store.profile == nil && store.needsProfileSetup,
              "Offline chosen-profile setup preserves the invitation and unfinished state")
        await store.acceptInvitation()
        check(fixture.observed("/rest/v1/rpc/accept_invite").isEmpty, "An invitation retry never invents a profile")
        await store.completeProfileSetup(name: "Chosen Friend", sharing: true, automaticChecks: false)
        check(store.invitationConnected && fixture.observed("/rest/v1/rpc/accept_invite").count == 1,
              "Retrying chosen-profile setup automatically connects once it succeeds")
        struct SavedLink: Encodable { let url: URL; let receivedAt: Date }
        for saved in [SavedLink(url: configuration.invitationURL(token: inviteToken)!, receivedAt: Date().addingTimeInterval(-8 * 86400)),
                      SavedLink(url: URL(string: "https://evil.test/invite/\(inviteToken)")!, receivedAt: Date())] {
            let otherDefaults = isolatedDefaults()
            otherDefaults.set(try! JSONEncoder().encode(saved), forKey: "niche.pendingInvitation.v1")
            let restored = SocialStore(journal: DiscoveryJournal(defaults: otherDefaults), defaults: otherDefaults, photoDirectory: photoDirectory, configuration: configuration, api: service)
            check(!restored.hasPendingInvitation && otherDefaults.data(forKey: "niche.pendingInvitation.v1") == nil,
                  "Restoration discards expired or untrusted persisted invitation URLs")
        }
    }

    func profileUploadCooldown() async {
        let approved = "\(userA.uuidString.lowercased())/aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa.jpg"
        let jpeg = Data([0xff, 0xd8, 0x10, 0x20, 0xff, 0xd9])
        let failures: [(Int, String, SocialError)] = [
            (429, #"{"error":"too_many_requests"}"#, .rateLimited),
            (500, #"{"code":"DatabaseError","message":"database error, code: PT429"}"#, .rateLimited),
            (500, #"{"code":"DatabaseError","message":"database error, code: P0001"}"#, .unavailable)
        ]
        for (index, failure) in failures.enumerated() {
            fixture.reset()
            fixture.reviewPhotos(approved: approved)
            let defaults = isolatedDefaults()
            let service = api(vault: MemoryVault(savedSession()))
            let store = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                                    photoDirectory: photoDirectory, configuration: configuration, api: service)
            await store.refresh()
            await store.saveProfile(name: "Saved name", avatar: "globe", sharing: false)
            check(store.profileSaveMessage != nil, "Upload failure \(index) starts after an earlier successful save")
            fixture.clearRequests()
            fixture.rejectNextPhotoUpload(status: failure.0, json: failure.1)
            await store.saveProfile(name: "Saved name", avatar: "globe", sharing: false, photoData: jpeg)
            check(store.errorMessage == failure.2.localizedDescription && store.profileSaveMessage == nil && !store.isBusy,
                  "Upload failure \(index) clears stale success and leaves the editor open with a retryable error")
            check(store.profile?.avatarPath == approved && store.profile?.pendingAvatarPath == nil,
                  "Upload failure \(index) never displays the rejected image as saved or pending")
            check(fixture.observed("/rest/v1/rpc/set_profile_avatar").isEmpty &&
                  fixture.observed("/functions/v1/moderate-profile").isEmpty,
                  "Upload failure \(index) never submits rejected content for moderation")
            await store.saveProfile(name: "Saved name", avatar: "globe", sharing: false, photoData: jpeg)
            check(store.errorMessage == nil && store.profileSaveMessage != nil && store.profile?.pendingAvatarPath != nil &&
                  store.profile?.avatarPath == approved,
                  "Upload failure \(index) saves a later explicit retry while retaining the approved friend photo")
        }
    }

    func profileModeration() async {
        let approved = "\(userA.uuidString.lowercased())/aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa.jpg"
        let oldPending = "\(userA.uuidString.lowercased())/bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb.jpg"
        let jpeg = Data([0xff, 0xd8, 0x10, 0x20, 0xff, 0xd9])
        for lostResponse in [false, true] {
            fixture.reset()
            fixture.reviewPhotos(approved: approved, pending: oldPending, loseCommitResponse: lostResponse)
            let service = api(vault: MemoryVault(savedSession()))
            do {
                let updated = try await service.updateProfilePhoto(jpeg)
                check(updated.avatarPath == approved && updated.pendingAvatarPath != nil,
                      "Pending photo retains the prior approved photo, including a lost submission response")
                let uploads = fixture.observed().filter { $0.path.hasSuffix(".jpg") && $0.method == "POST" }
                check(uploads.last?.cacheControl == "max-age=0, no-store", "Uploads use valid HTTP cache directives")
                let deletions = fixture.observed("/storage/v1/object/profile-photos").filter { $0.method == "DELETE" }
                check(deletions.count == 1 && (deletions[0].json()["prefixes"] as? [String]) == [oldPending],
                      "Photo cleanup erases only the superseded pending image")
                check(updated.hasModerationNotice, "Pending content has a visible review notice")
                let cleared = try await service.updateProfilePhoto(nil)
                check(cleared.avatarPath == nil && cleared.pendingAvatarPath == nil,
                      "Choosing a symbol removes both pending and approved photo selections")
            } catch { check(false, "Photo moderation fixture failed: \(error)") }
        }
    }

    func profilePhotosAndPrivacy() async {
        fixture.reset()
        let defaults = isolatedDefaults()
        let jpeg = Data([0xff, 0xd8, 0x10, 0x20, 0xff, 0xd9])
        let localID = UUID().uuidString.lowercased()
        try! FileManager.default.createDirectory(at: photoDirectory, withIntermediateDirectories: true)
        try! jpeg.write(to: photoDirectory.appendingPathComponent("\(localID).jpg"))
        let legacy = ExplorerProfile(displayName: "Guest", avatar: "sun", shareExploration: false, localAvatarID: localID)
        defaults.set(try! JSONEncoder().encode(legacy), forKey: "niche.profile")
        let journal = DiscoveryJournal(defaults: defaults)
        let store = SocialStore(journal: journal, defaults: defaults, photoDirectory: photoDirectory,
                                configuration: configuration, api: api(vault: MemoryVault()))
        await store.refresh()
        check(store.profile == nil && AvatarPhotoFiles.load(localID, directory: photoDirectory) == jpeg,
              "An upgrade locks the old avatar and preserves its original bytes")
        await store.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: "Cloud")
        check(store.profile?.localAvatarID == nil && fixture.observed().allSatisfy { !$0.path.hasPrefix("/storage/") },
              "Signing in never silently uploads a guest photo or attaches it to another account")
        let export = await store.exportData()
        let contents = export.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        check(contents != nil && contents?.contains(localID) == false && contents?.contains("profile_photo_jpeg_base64") == false,
              "A private account export excludes an unclaimed guest photo")
        await store.signOut()
        await store.saveProfile(name: "Stale edit", avatar: "sun", sharing: false, removePhoto: true)
        await store.clearLocalData()
        check(store.profile == nil && AvatarPhotoFiles.load(localID, directory: photoDirectory) == jpeg,
              "Signed-out profile and erase actions cannot destroy the guest avatar")
        await store.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: nil)
        do {
            try await store.guestImport.confirm(for: userA, journal: journal, travel: store.travel)
            let backup = try store.guestImport.backup(for: userA)
            check(backup.profile?.localAvatarID == localID && !store.guestImport.hasBackup(for: userB),
                  "Only the confirmed owner has a backup referencing the original local photo")
            check(store.profile?.displayName == "Mira" && store.profile?.localAvatarID == nil &&
                  fixture.observed().allSatisfy { !$0.path.hasPrefix("/storage/") },
                  "Confirmed import never publishes a guest profile or photo")
        } catch { check(false, "The original avatar must be recoverable by the confirmed owner: \(error)") }
        await store.clearLocalData()
        check(AvatarPhotoFiles.load(localID, directory: photoDirectory) == nil,
              "Clearing the confirmed owner removes its claimed avatar in the isolated directory")

        fixture.reset()
        let signedDefaults = isolatedDefaults()
        let signed = SocialStore(journal: DiscoveryJournal(defaults: signedDefaults), defaults: signedDefaults, photoDirectory: photoDirectory,
                                 configuration: configuration, api: api(vault: MemoryVault(savedSession())))
        let path = "\(friendA.uuidString.lowercased())/aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa.jpg"
        let ownerPath = "\(userA.uuidString.lowercased())/bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb.jpg"
        fixture.reviewPhotos(approved: ownerPath)
        fixture.respond("/storage/v1/object/authenticated/profile-photos/\(ownerPath)", data: jpeg)
        fixture.respond("/rest/v1/rpc/list_friends", json: "[{\"id\":\"\(friendA.uuidString)\",\"display_name\":\"Jun\",\"avatar\":\"wave\",\"avatar_path\":\"\(path)\",\"share_exploration\":false,\"country_ids\":[],\"explored_count\":0}]")
        await signed.refresh()
        await signed.saveProfile(name: "Mira Rose", avatar: "leaf", sharing: false)
        check(signed.profile?.avatarPath == ownerPath, "Editing the account name preserves its approved photo")
        if let url = await signed.exportData(), let data = try? Data(contentsOf: url),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            check(object["profile_photo_jpeg_base64"] as? String == jpeg.base64EncodedString(),
                  "Account export includes the owner's approved photo")
        } else { check(false, "Authenticated photo export must succeed") }
        fixture.clearRequests()
        let stranger = await signed.avatarData(path: "\(friendB.uuidString.lowercased())/aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa.jpg")
        check(stranger == nil && fixture.observed().isEmpty, "Unrelated profile photo paths are denied before any network request")
        let route = "/storage/v1/object/authenticated/profile-photos/\(path)"
        fixture.respond(route, data: jpeg)
        fixture.fail(route, statuses: [503])
        let recovered = await signed.avatarData(path: path)
        check(recovered == jpeg && fixture.observed(route).count == 2,
              "A transient photo download failure retries once so an approved friend photo can appear")
        check(signed.loadedPhoto(path) == jpeg, "A downloaded photo stays available when its screen reopens")
        check(Set(fixture.observed(route).compactMap(\.query)).count == 2,
              "Photo retries must use new URLs to recheck current storage access")
        fixture.clearRequests()
        fixture.fail(route, statuses: [URLError.networkConnectionLost.rawValue])
        let connectionRecovered = await signed.avatarData(path: path)
        check(connectionRecovered == jpeg && fixture.observed(route).count == 2,
              "A lost network connection during photo download follows the same bounded recovery")
        fixture.clearRequests()
        fixture.fail(route, statuses: [503, 503, 503])
        let unavailable = await signed.avatarData(path: path)
        check(unavailable == nil && fixture.observed(route).count == 2,
              "Persistent photo outages have a bounded retry instead of an endless request loop")
        check(signed.loadedPhoto(path) == jpeg, "An outage keeps the photo that already loaded")
        fixture.clearRequests()
        fixture.fail(route, statuses: [403])
        let denied = await signed.avatarData(path: path)
        check(denied == nil && fixture.observed(route).count == 1,
              "A forbidden photo never retries as a transient network failure")
        check(signed.loadedPhoto(path) == nil, "A forbidden photo is discarded even if it loaded earlier")
        _ = await signed.avatarData(path: path)
        _ = await signed.avatarData(path: ownerPath)
        check(signed.loadedPhoto(path) == jpeg && signed.loadedPhoto(ownerPath) == jpeg, "Photos can load again once access returns")
        fixture.clearRequests()
        responseGate.arm(route)
        let photo = Task { await signed.avatarData(path: path) }
        guard await waitForHeldResponse() else { check(false, "Photo privacy race must hold download"); responseGate.release(); photo.cancel(); return }
        await signed.blockFriend(id: friendA)
        responseGate.release()
        let downloaded = await photo.value
        let reads = fixture.observed(route)
        check(reads.last?.query?.hasPrefix("cacheNonce=") == true,
              "Each photo read bypasses earlier CDN authorization results")
        check(downloaded == nil && !signed.friends.contains { $0.id == friendA }, "An in-flight photo is discarded if that friend is blocked before download completes")
        check(signed.loadedPhoto(path) == nil && signed.loadedPhoto(ownerPath) == jpeg, "Blocking a friend discards only their loaded photo")
        await signed.signOut()
        check(signed.loadedPhoto(ownerPath) == nil, "Signing out discards every loaded photo")
        await signed.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: nil)
        check(signed.profile?.avatarPath == ownerPath && signed.loadedPhoto(ownerPath) == nil,
              "Signing back in never restores photos from the earlier session")
    }

    func profilePhotoRelaunch() async {
        fixture.reset()
        let defaults = isolatedDefaults()
        let directory = photoDirectory.appendingPathComponent("relaunch", isDirectory: true)
        let ownerPath = "\(userA.uuidString.lowercased())/aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa.jpg"
        let friendPath = "\(friendA.uuidString.lowercased())/bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb.jpg"
        let ownerPhoto = Data([0xff, 0xd8, 0x01, 0xff, 0xd9])
        let friendPhoto = Data([0xff, 0xd8, 0x02, 0xff, 0xd9])
        let storage = "/storage/v1/object/authenticated/profile-photos/"
        let list = "/rest/v1/rpc/list_friends"
        let friends = """
        [{"id":"\(friendA.uuidString)","display_name":"Jun","avatar":"wave","avatar_path":"\(friendPath)",
          "share_exploration":false,"country_ids":[],"explored_count":0}]
        """
        fixture.reviewPhotos(approved: ownerPath)
        fixture.respond(list, json: friends)
        fixture.respond(storage + ownerPath, data: ownerPhoto)
        fixture.respond(storage + friendPath, data: friendPhoto)

        func launch(as owner: UUID = userA) async -> SocialStore {
            let store = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                                    photoDirectory: directory, configuration: configuration,
                                    api: api(vault: MemoryVault(savedSession(user: owner))))
            check(store.loadedPhoto(ownerPath) == nil && store.loadedPhoto(friendPath) == nil,
                  "Cached photos stay hidden until the saved session is validated")
            await store.refresh()
            return store
        }

        func downloadFriendPhoto(_ store: SocialStore) async {
            let data = await store.avatarData(path: friendPath)
            check(data == friendPhoto, "The current account can download the approved friend photo before access changes")
        }

        var store = await launch()
        responseGate.arm(storage + friendPath)
        store.prefetchProfilePhotos()
        guard await waitForHeldResponse() else {
            responseGate.release()
            check(false, "The first friend photo should start loading before Profile opens")
            return
        }
        Task { responseGate.release() }
        await downloadFriendPhoto(store)
        check(fixture.observed(storage + friendPath).count == 1, "Opening Profile joins an in-flight photo download")
        _ = await store.avatarData(path: ownerPath)
        fixture.clearRequests()
        fixture.fail(list, statuses: [503])
        store = await launch()
        check(store.loadedPhoto(ownerPath) == ownerPhoto && store.friendsLoadFailed && store.loadedPhoto(friendPath) == nil,
              "On relaunch the owner photo is independent of a failed friend list, which grants no photo access")
        store = await launch()
        store.prefetchProfilePhotos()
        check(store.loadedPhoto(ownerPath) == ownerPhoto && store.loadedPhoto(friendPath) == friendPhoto &&
              !fixture.observed().contains { $0.path.hasPrefix(storage) },
              "The first successful profile and friend list restore both photos without waiting for image downloads")

        fixture.fail(storage + friendPath, statuses: [403])
        _ = await store.avatarData(path: friendPath)
        store = await launch()
        check(store.canSeePhoto(friendPath) && store.loadedPhoto(friendPath) == nil && store.loadedPhoto(ownerPath) == ownerPhoto,
              "A storage denial removes the saved copy even when the friend list still names that photo")
        await downloadFriendPhoto(store)
        await store.blockFriend(id: friendA)
        store = await launch()
        check(store.canSeePhoto(friendPath) && store.loadedPhoto(friendPath) == nil && store.loadedPhoto(ownerPath) == ownerPhoto,
              "Blocking discards the friend's saved photo even if the same path returns on a later launch")

        await downloadFriendPhoto(store)
        fixture.respond(list, json: "[]")
        store = await launch()
        check(!store.canSeePhoto(friendPath) && !store.friendsLoadFailed, "A fresh empty friend list revokes photo access")
        fixture.respond(list, json: friends)
        store = await launch()
        check(store.canSeePhoto(friendPath) && store.loadedPhoto(friendPath) == nil && store.loadedPhoto(ownerPath) == ownerPhoto,
              "A friendship removed while the app was closed leaves no saved photo on reconnection")

        fixture.reviewPhotos(approved: nil)
        fixture.fail(list, statuses: [503])
        store = await launch()
        check(!store.canSeePhoto(ownerPath), "A removed portrait cannot be shown during a friend list outage")
        fixture.reviewPhotos(approved: ownerPath)
        store = await launch()
        check(store.loadedPhoto(ownerPath) == nil, "Removing a portrait evicts it independently of the friend list")
        _ = await store.avatarData(path: ownerPath)
        await downloadFriendPhoto(store)
        await store.signOut()
        store = await launch()
        check(store.canSeePhoto(ownerPath) && store.canSeePhoto(friendPath) &&
              store.loadedPhoto(ownerPath) == nil && store.loadedPhoto(friendPath) == nil,
              "Signing out clears both photos for the next session on this device")
        await downloadFriendPhoto(store)
        fixture.switchAccount(to: userB)
        fixture.reviewPhotos(approved: nil)
        store = await launch(as: userB)
        check(store.activeOwner == userB && store.canSeePhoto(friendPath) && store.loadedPhoto(friendPath) == nil,
              "Two accounts with the same friend cannot reuse each other's cached photo")
        await downloadFriendPhoto(store)
        await store.clearLocalData()
        store = await launch(as: userB)
        check(store.loadedPhoto(friendPath) == nil, "Clearing local account data also erases the photo cache")
    }

    func invitationRaces() async {
        fixture.reset()
        let defaults = isolatedDefaults()
        let store = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults, photoDirectory: photoDirectory, configuration: configuration,
                                api: api(vault: MemoryVault(savedSession())))
        await store.refresh()
        let valid = configuration.invitationURL(token: inviteToken)!
        responseGate.arm("/rest/v1/rpc/accept_invite")
        let first = Task { await store.openInvitation(valid) }
        guard await waitForHeldResponse() else { check(false, "Invite race must hold redemption response"); responseGate.release(); first.cancel(); return }
        await store.openInvitation(valid)
        await store.signOut()
        check(store.isSignedIn && fixture.observed("/rest/v1/rpc/accept_invite").count == 1,
              "Duplicate launch does not duplicate in-flight redemption and account cannot switch mid-accept")
        responseGate.release()
        await first.value
        check(store.invitationConnected, "One in-flight duplicate redemption completes normally")
        store.dismissInvitation()
        fixture.clearRequests()
        responseGate.arm("/rest/v1/rpc/preview_invite")
        let older = Task { await store.openInvitation(valid) }
        guard await waitForHeldResponse() else { check(false, "Invite replacement must hold preview"); responseGate.release(); older.cancel(); return }
        let newerToken = String(repeating: "9", count: 64)
        await store.openInvitation(configuration.invitationURL(token: newerToken)!)
        responseGate.release()
        await older.value
        check(fixture.observed("/rest/v1/rpc/accept_invite").map { $0.json()["p_token"] as? String } == [newerToken],
              "A newer link supersedes held preview and only its token is accepted")
        store.dismissInvitation()
        fixture.clearRequests()
        responseGate.arm("/rest/v1/rpc/accept_invite")
        let invalidated = Task { await store.openInvitation(valid) }
        guard await waitForHeldResponse() else { check(false, "Invite invalidation must hold accept"); responseGate.release(); invalidated.cancel(); return }
        await store.openInvitation(URL(string: "https://evil.test/invite/\(inviteToken)")!)
        responseGate.release()
        await invalidated.value
        check(!store.invitationConnected && !store.hasPendingInvitation && store.invitationMessage != nil,
              "Late redemption response cannot resurrect a dismissed or replaced invitation screen")
    }

    private func waitForHeldResponse() async -> Bool {
        for _ in 0..<500 {
            if responseGate.isHolding() { return true }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return false
    }

    func authenticationRaces() async {
        fixture.reset()
        let vault = MemoryVault(savedSession(expiresIn: -1))
        let service = api(vault: vault)
        responseGate.arm("/auth/v1/token")
        let olderMutation = Task {
            do { _ = try await service.updateProfile(name: "Old account mutation", avatar: "leaf", sharing: true); return true }
            catch { return false }
        }
        guard await waitForHeldResponse() else {
            check(false, "Auth race fixture must intercept expired session refresh")
            responseGate.release(); olderMutation.cancel(); return
        }
        fixture.switchAccount(to: userB)
        do { _ = try await service.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce) }
        catch { check(false, "New account verification must succeed in race fixture: \(error)") }
        responseGate.release()
        check(!(await olderMutation.value), "Old account mutation must cancel when newer account signs in")
        check(await service.currentUserID() == userB, "Late refresh response for A must never overwrite newer B session")
        let persisted = (try? vault.load()).flatMap { $0 }.flatMap { try? JSONDecoder().decode(SocialSession.self, from: $0) }
        check(persisted?.user.id == userB, "Late refresh must not overwrite new account's secure vault")
        check(fixture.observed("/rest/v1/rpc/update_my_profile").isEmpty,
              "Old mutation awaiting token refresh must not replay using B's authorization")

        fixture.reset()
        fixture.fail("/rest/v1/rpc/update_my_profile", statuses: [401])
        let retryService = api(vault: MemoryVault(savedSession()))
        responseGate.arm("/rest/v1/rpc/update_my_profile")
        let rejectedOldMutation = Task {
            do { _ = try await retryService.updateProfile(name: "A pending write", avatar: "leaf", sharing: false); return true }
            catch { return false }
        }
        guard await waitForHeldResponse() else {
            check(false, "401 race fixture must intercept old mutation response")
            responseGate.release(); rejectedOldMutation.cancel(); return
        }
        fixture.switchAccount(to: userB)
        do { _ = try await retryService.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce) }
        catch { check(false, "Second new account verification must succeed: \(error)") }
        responseGate.release()
        check(!(await rejectedOldMutation.value), "Old account's late 401 must cancel instead of retrying under new account")
        check(await retryService.currentUserID() == userB, "Late old-account 401 must preserve new account session")
        check(fixture.observed("/rest/v1/rpc/update_my_profile").count == 1
                && fixture.observed("/auth/v1/token").count == 1
                && fixture.observed("/auth/v1/token").first?.query == "grant_type=id_token",
              "Late 401 must neither refresh B nor repeat A's mutation")
    }

    func accountIsolation() async {
        fixture.reset(user: userB, sharing: true)
        let defaults = isolatedDefaults()
        let priorProfile = ExplorerProfile(id: userA, displayName: "Old account", avatar: "leaf", shareExploration: true)
        defaults.set(try! JSONEncoder().encode(priorProfile), forKey: "niche.profile")
        let priorJournal = seedLegacyJournal(defaults, note: "Old account draft")
        let journal = DiscoveryJournal(defaults: defaults)
        let store = SocialStore(journal: journal, defaults: defaults, photoDirectory: photoDirectory, configuration: configuration, api: api(vault: MemoryVault(savedSession(user: userB))))
        await store.refresh()
        let uploads = fixture.observed("/rest/v1/rpc/sync_explorations")
        check(!submittedJournalIDs().contains("FR") && uploads.allSatisfy {
            !($0.json()["p_country_ids"] as? [String] ?? []).contains("FR")
        }, "New account must never receive the prior account's local exploration history")
        check(defaults.data(forKey: DiscoveryJournal.key(for: userA)) == priorJournal && !store.guestImport.canImport(for: userB),
              "The previous account’s journal survives upgrade without becoming a guest import")
        check(store.profile?.id == userB, "Authenticated profile must belong to current account")

        fixture.reset(user: userB, profile: false)
        let emptyRemoteDefaults = isolatedDefaults()
        emptyRemoteDefaults.set(try! JSONEncoder().encode(priorProfile), forKey: "niche.profile")
        let emptyRemoteJournal = DiscoveryJournal(defaults: emptyRemoteDefaults)
        let emptyRemoteStore = SocialStore(journal: emptyRemoteJournal, defaults: emptyRemoteDefaults, photoDirectory: photoDirectory, configuration: configuration, api: api(vault: MemoryVault(savedSession(user: userB))))
        await emptyRemoteStore.refresh()
        check(emptyRemoteStore.profile?.id != userA, "Missing remote profile must not expose previous account's cached profile")

        fixture.reset(user: userB, sharing: true)
        let guestDefaults = isolatedDefaults()
        let original = seedLegacyJournal(guestDefaults, saved: "CA", note: "Private guest draft")
        let guestJournal = DiscoveryJournal(defaults: guestDefaults)
        let guestStore = SocialStore(journal: guestJournal, defaults: guestDefaults, photoDirectory: photoDirectory, configuration: configuration,
                                     api: api(vault: MemoryVault(savedSession(user: userB))))
        await guestStore.refresh()
        check(submittedJournalIDs().isDisjoint(with: ["FR", "CA"]) && fixture.observed("/rest/v1/rpc/sync_explorations").allSatisfy {
            !($0.json()["p_country_ids"] as? [String] ?? []).contains("FR")
        }, "Existing sharing account must not silently import the anonymous journal")
        check(!guestJournal.savedIDs.contains("CA") && guestJournal.note(for: "FR").isEmpty,
              "Guest notes and saved countries stay separate from the signed-in account")
        guestJournal.saveNote("Pending B draft", for: CountryRepository.country(id: "MA")!)
        let accountKey = DiscoveryJournal.key(for: userB)
        let accountBytes = guestDefaults.data(forKey: accountKey)
        await guestStore.signOut()
        fixture.clearRequests()
        await guestStore.refresh()
        check(guestStore.profile == nil && guestJournal.snapshot.entries.isEmpty && !guestStore.travel.isAvailable,
              "Signing out and refreshing must keep inactive workspaces locked")
        await guestStore.saveProfile(name: "Stale edit", avatar: "leaf", sharing: true)
        let blockedExport = await guestStore.exportData()
        await guestStore.clearLocalData()
        check(blockedExport == nil && guestStore.profile == nil && fixture.observed().isEmpty,
              "Signed-out profile, export and erase actions cannot mutate local or remote data")
        check(guestDefaults.data(forKey: DiscoveryJournal.key(for: nil)) == original && accountBytes != nil &&
              guestDefaults.data(forKey: accountKey) == accountBytes,
              "Signed-out clearing cannot erase guest or account archives")
        fixture.reset(user: userA)
        await guestStore.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: nil)
        check(guestJournal.note(for: "MA").isEmpty && !submittedJournalIDs().contains("MA"),
              "Another account cannot see or sync pending edits from a prior session")
        await guestStore.clearLocalData()
        check(guestDefaults.data(forKey: DiscoveryJournal.key(for: nil)) == original &&
              guestDefaults.data(forKey: accountKey) == accountBytes,
              "Authenticated clearing leaves unclaimed guest history and other accounts untouched")
        fixture.reset(user: userB)
        await guestStore.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: nil)
        check(guestJournal.note(for: "MA") == "Pending B draft" && submittedJournalIDs() == ["MA"],
              "Only the returning owner resumes its private pending edit")
    }

    func profilePreviewAndChecks() async {
        let approvedPhoto = "\(userA.uuidString.lowercased())/55555555-5555-4555-8555-555555555555.jpg"
        let pendingPhoto = "\(userA.uuidString.lowercased())/66666666-6666-4666-8666-666666666666.jpg"
        var approved = ExplorerProfile(id: userA, displayName: "Mira", avatar: "globe", shareExploration: false,
                                       avatarPath: approvedPhoto, automaticProfileChecksEnabled: true,
                                       profileCheckConsentRecorded: true)
        var pending = approved
        pending.pendingDisplayName = "Mira Rose"; pending.nameModerationStatus = .pending; pending.nameCheckState = .queued
        pending.pendingAvatarPath = pendingPhoto; pending.photoModerationStatus = .pending; pending.photoCheckState = .queued
        check(pending.ownerDisplayName == "Mira Rose" && pending.ownerAvatarPath == pendingPhoto,
              "Owner immediately previews a saved pending name and photo")
        check(pending.displayName == "Mira" && pending.avatarPath == approvedPhoto,
              "Owner preview must never replace the approved friend-facing fields")
        var rejected = pending
        rejected.nameModerationStatus = .rejected; rejected.photoModerationStatus = .rejected
        check(rejected.ownerDisplayName == "Mira" && rejected.ownerAvatarPath == approvedPhoto,
              "Rejected content falls back to the approved owner profile")
        check(rejected.editableDisplayName == "Mira Rose" && rejected.editableAvatarPath == pendingPhoto,
              "Rejected edits remain available to correct in the editor")
        let encoder = JSONEncoder(); encoder.keyEncodingStrategy = .convertToSnakeCase
        func respond(_ path: String, _ profile: ExplorerProfile) { fixture.respond(path, data: try! encoder.encode(profile)) }

        fixture.reset()
        var manual = pending; manual.automaticProfileChecksEnabled = false
        manual.nameCheckState = .review; manual.photoCheckState = .review
        respond("/rest/v1/rpc/get_my_profile", manual)
        let defaults = isolatedDefaults()
        let service = api(vault: MemoryVault(savedSession()))
        let store = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                                photoDirectory: photoDirectory, configuration: configuration, api: service)
        await store.refresh()
        await store.retryProfileCheck()
        check(fixture.observed("/functions/v1/moderate-profile").isEmpty,
              "Existing pending content without consent must never go to automatic checks")
        check(store.profile?.ownerDisplayName == "Mira Rose", "A manual review still preserves the owner's saved preview")
        respond("/rest/v1/rpc/set_profile_check_consent", pending)
        approved.displayName = "Mira Rose"; approved.avatarPath = pendingPhoto
        respond("/functions/v1/moderate-profile", approved)
        responseGate.arm("/functions/v1/moderate-profile")
        await store.setProfileCheckConsent(enabled: true)
        guard await waitForHeldResponse() else {
            check(false, "Explicit consent must resume the pending profile check")
            responseGate.release(); return
        }
        check(!store.isBusy && store.isCheckingProfile && store.profile?.ownerAvatarPath == pendingPhoto,
              "Automatic checks run separately from save and keep the owner preview visible")
        let request = fixture.observed("/functions/v1/moderate-profile").last
        check(request?.method == "POST" && request?.authorization == "Bearer \(accessSecret)" && request?.json().isEmpty == true,
              "Automatic checks use the authenticated current revision endpoint without resending client content")
        respond("/rest/v1/rpc/set_profile_check_consent", manual)
        await store.setProfileCheckConsent(enabled: false)
        responseGate.release()
        for _ in 0..<10 { await Task.yield() }
        check(store.profile?.automaticProfileChecksEnabled == false && store.profile?.displayName == "Mira",
              "A late check response after consent revocation must not publish or restore the prior consent")
        check(!store.isCheckingProfile && store.profile?.ownerDisplayName == "Mira Rose",
              "Revocation stops the in-flight check without losing the saved owner edit")

        fixture.clearRequests()
        var retry = pending; retry.nameCheckState = .retry; retry.photoCheckState = .retry
        respond("/rest/v1/rpc/set_profile_check_consent", retry)
        await store.setProfileCheckConsent(enabled: true)
        fixture.fail("/functions/v1/moderate-profile", statuses: [503])
        await store.retryProfileCheck()
        check(store.profileCheckFailed && !store.isCheckingProfile && store.profile?.ownerDisplayName == "Mira Rose"
              && store.profile?.displayName == "Mira" && store.profile?.avatarPath == approvedPhoto,
              "A provider outage preserves saved edits and exposes a retry state")
        await store.retryProfileCheck()
        check(!store.profileCheckFailed && store.profile?.displayName == "Mira Rose" && store.profile?.pendingDisplayName == nil
              && store.profile?.avatarPath == pendingPhoto && store.profile?.pendingAvatarPath == nil,
              "A successful retry atomically applies the approved server profile")

        fixture.clearRequests()
        var flagged = pending; flagged.nameCheckState = .review; flagged.photoCheckState = .review
        respond("/rest/v1/rpc/set_profile_check_consent", flagged)
        await store.setProfileCheckConsent(enabled: true)
        await store.retryProfileCheck()
        check(fixture.observed("/functions/v1/moderate-profile").isEmpty,
              "A flagged review cannot be repeatedly submitted as a transient failure retry")
        respond("/rest/v1/rpc/update_my_profile", manual)
        await store.saveProfile(name: "Mira Rose", avatar: "globe", sharing: false)
        check(store.profile?.ownerDisplayName == "Mira Rose" && store.profileSaveMessage == "Profile saved." && !store.isBusy
              && store.profile?.displayName == "Mira" && store.profile?.avatarPath == approvedPhoto,
              "Saving a pending edit confirms it immediately without waiting for manual review")
        check(fixture.observed("/functions/v1/moderate-profile").isEmpty,
              "Saving a profile without automatic-check consent does not contact the provider endpoint")
    }

    func profileSetupConsentRecovery() async {
        for automaticChecks in [false, true] {
            fixture.reset(profile: false)
            let defaults = isolatedDefaults()
            let service = api(vault: MemoryVault())
            let store = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                                    configuration: configuration, api: service)
            await store.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: "Initial Apple Name")
            check(store.isSignedIn && store.profile == nil && store.needsProfileSetup && store.errorMessage == nil,
                  "Authentication leaves an honest signed-in setup state without a fabricated profile")
            fixture.fail("/rest/v1/rpc/update_my_profile", statuses: [503])
            await store.completeProfileSetup(name: "Chosen Retry Name", sharing: false, automaticChecks: automaticChecks)
            check(store.needsProfileSetup && store.errorMessage != nil,
                  "Failed chosen-name save keeps setup unfinished")
            fixture.clearRequests()
            await store.completeProfileSetup(name: "Chosen Retry Name", sharing: false, automaticChecks: automaticChecks)
            let paths = fixture.observed().map(\.path)
            check((paths.firstIndex(of: "/rest/v1/rpc/update_my_profile") ?? 999)
                  < (paths.firstIndex(of: "/rest/v1/rpc/set_profile_check_consent") ?? 0),
                  "First setup creates the real profile before recording its first consent")
            check(store.profile?.displayName == "Chosen Retry Name" && store.profile?.shareExploration == false,
                  "Profile setup preserves chosen name and sharing preference")
            check(store.profile?.automaticProfileChecksEnabled == automaticChecks && store.profile?.profileCheckConsentRecorded == true,
                  "Both consent choices are persisted once during setup")
            check(store.errorMessage == nil && !store.needsProfileSetup && !store.isBusy,
                  "Successful recovery completes setup")
            let relaunched = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                                         configuration: configuration, api: service)
            await relaunched.refresh()
            check(!relaunched.needsProfileSetup && relaunched.profile?.automaticProfileChecksEnabled == automaticChecks,
                  "Recorded signup choice survives session restoration")
            fixture.clearRequests()
            await relaunched.saveProfile(name: "Next Chosen Name", avatar: "globe", sharing: false)
            check(fixture.observed("/rest/v1/rpc/set_profile_check_consent").isEmpty,
                  "Normal edits never request or rewrite the remembered consent")
            check(defaults.dictionaryRepresentation().keys.allSatisfy {
                !$0.hasPrefix("niche.pendingAppleName.") && !$0.hasPrefix("niche.pendingProfileSharing.")
                    && !$0.hasPrefix("niche.profileSetupPending.")
            }, "Completed setup removes its temporary hints and unfinished marker")
        }

        fixture.reset(profile: false)
        let defaults = isolatedDefaults()
        let service = api(vault: MemoryVault())
        let store = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                                configuration: configuration, api: service)
        await store.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: "Initial")
        fixture.fail("/rest/v1/rpc/set_profile_check_consent", statuses: [503])
        await store.completeProfileSetup(name: "Saved Despite Outage", sharing: true, automaticChecks: false)
        check(store.profile?.displayName == "Saved Despite Outage" && store.profile?.shareExploration == true
              && store.errorMessage != nil && !store.isBusy && store.needsProfileSetup,
              "Failed consent retains the chosen data but keeps setup unfinished")
        let restored = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                                   configuration: configuration, api: service)
        await restored.refresh()
        check(restored.needsProfileSetup && restored.suggestedProfileName == "Saved Despite Outage",
              "Relaunch restores incomplete consent without an invented or overwritten name")
        await restored.completeProfileSetup(name: "Saved Despite Outage", sharing: true, automaticChecks: false)
        check(restored.errorMessage == nil && !restored.needsProfileSetup && restored.profile?.profileCheckConsentRecorded == true,
              "Retrying setup completes consent after a transient failure")
        fixture.clearRequests()
        fixture.fail("/rest/v1/rpc/set_profile_check_consent", statuses: [503])
        await restored.saveProfile(name: "Unsent Edit", avatar: "moon", sharing: false, automaticChecks: true)
        check(restored.errorMessage != nil && fixture.observed("/rest/v1/rpc/update_my_profile").isEmpty,
              "An explicit Settings consent failure stops edits from using the wrong choice")
    }

    func profileSetupPhotoRecovery() async {
        let jpeg = Data([0xff, 0xd8, 0x12, 0x34, 0xff, 0xd9])
        fixture.reset(profile: false)
        fixture.reviewPhotos(approved: nil)
        let defaults = isolatedDefaults()
        let service = api(vault: MemoryVault())
        let store = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                                photoDirectory: photoDirectory, configuration: configuration, api: service)
        await store.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: "Photo Prefill")
        fixture.rejectNextPhotoUpload(status: 429, json: #"{"code":"PT429"}"#)
        await store.completeProfileSetup(name: "Chosen Photo Name", sharing: true, photoData: jpeg, automaticChecks: true)
        check(store.needsProfileSetup && store.profile?.displayName == "Chosen Photo Name" && store.errorMessage != nil,
              "A rejected signup photo does not complete setup after the name succeeds")
        check(fixture.observed("/rest/v1/rpc/set_profile_check_consent").isEmpty &&
              fixture.observed("/functions/v1/moderate-profile").isEmpty,
              "Signup records permission only after the chosen photo has been accepted")
        check(fixture.observed("/rest/v1/rpc/sync_explorations").isEmpty,
              "Incomplete signup never starts exploration sharing")
        let restored = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                                   photoDirectory: photoDirectory, configuration: configuration, api: service)
        await restored.refresh()
        check(restored.needsProfileSetup && restored.suggestedProfileName == "Chosen Photo Name",
              "Relaunch keeps the successful chosen name and unfinished photo setup")
        fixture.clearRequests()
        await restored.completeProfileSetup(name: "Chosen Photo Name", sharing: true, automaticChecks: false)
        check(!restored.needsProfileSetup && restored.errorMessage == nil && restored.profile?.avatarPath == nil,
              "Explicitly skipping the failed optional photo completes setup with initials")
        check(!fixture.observed().contains { $0.path.hasPrefix("/storage/v1/object/profile-photos/") },
              "Skipping a failed photo does not retry uploading its bytes")

        fixture.reset(profile: false)
        fixture.reviewPhotos(approved: nil)
        let secondDefaults = isolatedDefaults()
        let secondService = api(vault: MemoryVault())
        let selected = SocialStore(journal: DiscoveryJournal(defaults: secondDefaults), defaults: secondDefaults,
                                  configuration: configuration, api: secondService)
        await selected.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: nil)
        fixture.fail("/rest/v1/rpc/set_profile_check_consent", statuses: [503])
        await selected.completeProfileSetup(name: "Selected Photo", sharing: false, photoData: jpeg, automaticChecks: true)
        let acceptedPath = selected.profile?.pendingAvatarPath
        check(selected.needsProfileSetup && acceptedPath != nil,
              "Accepted photo remains available when the final consent save fails")
        let secondRestored = SocialStore(journal: DiscoveryJournal(defaults: secondDefaults), defaults: secondDefaults,
                                        configuration: configuration, api: secondService)
        await secondRestored.refresh()
        await secondRestored.completeProfileSetup(name: "Selected Photo", sharing: false, removePhoto: true, automaticChecks: false)
        check(!secondRestored.needsProfileSetup && secondRestored.profile?.pendingAvatarPath == nil && secondRestored.profile?.avatarPath == nil,
              "Recovered setup can remove its accepted photo and complete with initials")
        check(fixture.observed("/storage/v1/object/profile-photos").contains { $0.method == "DELETE" &&
            ($0.json()["prefixes"] as? [String]) == [acceptedPath].compactMap { $0 } },
              "Removing the recovered photo removes only its no-longer-referenced object")

        fixture.reset()
        let thirdDefaults = isolatedDefaults()
        let existing = SocialStore(journal: DiscoveryJournal(defaults: thirdDefaults), defaults: thirdDefaults,
                                   configuration: configuration, api: api(vault: MemoryVault(savedSession())))
        await existing.refresh()
        fixture.clearRequests()
        await existing.completeProfileSetup(name: "Existing Choice", sharing: false, automaticChecks: true)
        check(existing.profile?.automaticProfileChecksEnabled == false && !existing.needsProfileSetup
              && fixture.observed("/rest/v1/rpc/set_profile_check_consent").isEmpty,
              "Completing an existing profile never silently replaces a recorded opt-out")
        await existing.completeProfileSetup(name: " Explorer ", sharing: false, automaticChecks: true)
        check(existing.profile?.displayName == "Existing Choice" && existing.errorMessage != nil,
              "The former generic placeholder is rejected rather than trapping setup in a completion loop")
    }

    func profileSetupAccountIsolation() async {
        fixture.reset(profile: false)
        let defaults = isolatedDefaults()
        let service = api(vault: MemoryVault())
        let store = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                                configuration: configuration, api: service)
        await store.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: "Account A Prefill",
                                    shareExplorationForNewAccount: false)
        fixture.fail("/rest/v1/rpc/update_my_profile", statuses: [503])
        await store.completeProfileSetup(name: "Account A Chosen", sharing: false, automaticChecks: true)
        check(store.needsProfileSetup, "Account A's failed setup remains unfinished")
        await store.signOut()
        fixture.reset(user: userB, sharing: false)
        await store.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: "Account B Apple", shareExplorationForNewAccount: true)
        check(!store.needsProfileSetup && store.profile?.displayName == "Noah" && store.suggestedProfileSharing == false,
              "Account A's unfinished setup and sharing choice cannot affect completed account B")
        check(fixture.observed("/rest/v1/rpc/update_my_profile").isEmpty,
              "Switching to an existing account never writes the previous signup's values")
        await store.signOut()
        fixture.reset(profile: false)
        await store.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: nil)
        check(store.needsProfileSetup && store.suggestedProfileName == "Account A Prefill" && store.suggestedProfileSharing == false,
              "Returning to account A resumes its own pending prefill and explicitly off sharing choice")
    }

    func profileSetupUnknownAccount() async {
        fixture.reset(sharing: false)
        let defaults = isolatedDefaults()
        let service = api(vault: MemoryVault())
        let store = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                                configuration: configuration, api: service)
        fixture.fail("/rest/v1/rpc/get_my_profile", statuses: [503])
        await store.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: "New Apple Name")
        check(store.isSignedIn && !store.hasLoadedProfile && !store.needsProfileSetup && store.errorMessage != nil,
              "A failed account read is not mistaken for a new profile requiring signup")
        store.errorMessage = nil
        check(!store.isLoadingProfile && !store.hasLoadedProfile,
              "Clearing a transient error leaves the failed account read retryable")
        fixture.clearRequests()
        await store.completeProfileSetup(name: "Premature Name", sharing: true, automaticChecks: true)
        check(fixture.observed("/rest/v1/rpc/update_my_profile").isEmpty && !store.hasLoadedProfile,
              "Unknown account state cannot overwrite a remote sharing or consent choice")
        await store.refresh()
        check(store.hasLoadedProfile && !store.needsProfileSetup && store.profile?.displayName == "Mira"
              && store.profile?.shareExploration == false && store.profile?.automaticProfileChecksEnabled == false,
              "Retry restores the existing profile and both privacy choices without writes")
        check(fixture.observed("/rest/v1/rpc/update_my_profile").isEmpty
              && fixture.observed("/rest/v1/rpc/set_profile_check_consent").isEmpty,
              "Restoring a known account makes no signup mutation")

        await store.signOut()
        fixture.reset()
        fixture.fail("/rest/v1/rpc/list_friends", statuses: [503])
        await store.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: nil)
        check(store.hasLoadedProfile && store.errorMessage == nil && store.friendsLoadFailed
              && !store.isLoadingFriends && store.friends.isEmpty && store.canRefreshFriends,
              "Friend-list failure after Apple authorization keeps the profile and offers a separate retry")
        await store.refreshVisibleProfiles(force: true)
        check(!store.friendsLoadFailed && !store.isLoadingFriends && store.friends.count == 2,
              "A visible retry restores the friend list independently")
        fixture.respond("/rest/v1/rpc/list_friends", json: "[]")
        await store.refreshVisibleProfiles(force: true)
        check(store.friends.isEmpty && !store.friendsLoadFailed && !store.isLoadingFriends,
              "Only a successful empty result presents the first invitation prompt")
    }

    func completedSetupSecondaryFailures() async {
        fixture.reset(profile: false)
        let defaults = isolatedDefaults()
        let service = api(vault: MemoryVault())
        let store = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                                configuration: configuration, api: service)
        await store.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: nil)
        fixture.fail("/rest/v1/rpc/sync_journal", statuses: [503])
        await store.completeProfileSetup(name: "Finished Profile", sharing: true, automaticChecks: false)
        check(store.hasLoadedProfile && store.isSignedIn && !store.needsProfileSetup
              && store.profile?.displayName == "Finished Profile" && store.journalSyncFailed,
              "A secondary exploration sync failure does not reopen completed profile setup")
        let relaunched = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                                     configuration: configuration, api: service)
        await relaunched.refresh()
        check(!relaunched.needsProfileSetup && relaunched.errorMessage == nil,
              "Normal refresh recovers secondary sharing failure without repeating consent")

        fixture.reset(profile: false)
        let secondDefaults = isolatedDefaults()
        let invited = SocialStore(journal: DiscoveryJournal(defaults: secondDefaults), defaults: secondDefaults,
                                  configuration: configuration, api: api(vault: MemoryVault()))
        await invited.openInvitation(configuration.invitationURL(token: inviteToken)!)
        invited.acceptsInvitationOnSignIn = true
        await invited.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: nil)
        fixture.fail("/rest/v1/rpc/accept_invite", statuses: [503])
        await invited.completeProfileSetup(name: "Finished Invite Profile", sharing: false, automaticChecks: false)
        check(!invited.needsProfileSetup && invited.hasPendingInvitation && invited.canRetryInvitation
              && invited.invitationMessage != nil,
              "A secondary invitation outage leaves completed signup and a separately retryable invite")
        fixture.clearRequests()
        await invited.acceptInvitation()
        check(invited.invitationConnected && !invited.needsProfileSetup
              && fixture.observed("/rest/v1/rpc/set_profile_check_consent").isEmpty,
              "Invitation recovery never repeats completed signup or its privacy choice")
    }

    func rejectedSignupNames() async {
        fixture.reset(profile: false)
        let defaults = isolatedDefaults()
        let service = api(vault: MemoryVault())
        let store = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                                configuration: configuration, api: service)
        await store.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: nil)
        let rejected = ExplorerProfile(id: userA, displayName: "Explorer", avatar: "globe", shareExploration: true,
                                       pendingDisplayName: "Rejected Name", nameModerationStatus: .rejected,
                                       automaticProfileChecksEnabled: false, profileCheckConsentRecorded: false)
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        fixture.respond("/rest/v1/rpc/update_my_profile", data: try! encoder.encode(rejected))
        await store.completeProfileSetup(name: "Rejected Name", sharing: true, automaticChecks: true)
        check(store.needsProfileSetup && store.errorMessage != nil && store.profileSaveMessage == nil,
              "Immediate name rejection cannot finish signup or claim a successful profile")
        check(fixture.observed("/rest/v1/rpc/set_profile_check_consent").isEmpty,
              "Rejected first names remain in setup before optional automatic processing is enabled")
        check(store.profile?.ownerDisplayName == "Rejected Name" && store.profile?.displayName == "Explorer",
              "Owner retains their submitted value privately while the approved friend value is unchanged")

        fixture.reset()
        let secondDefaults = isolatedDefaults()
        var pending = rejected
        pending.nameModerationStatus = .pending
        pending.profileCheckConsentRecorded = true
        fixture.respond("/rest/v1/rpc/get_my_profile", data: try! encoder.encode(pending))
        let reviewed = SocialStore(journal: DiscoveryJournal(defaults: secondDefaults), defaults: secondDefaults,
                                   configuration: configuration, api: api(vault: MemoryVault(savedSession())))
        await reviewed.refresh()
        check(!reviewed.needsProfileSetup && reviewed.profile?.ownerDisplayName == "Rejected Name",
              "A submitted first name can await review after a recorded signup choice")
        pending.nameModerationStatus = .rejected
        fixture.respond("/rest/v1/rpc/get_my_profile", data: try! encoder.encode(pending))
        await reviewed.refresh()
        check(reviewed.needsProfileSetup && reviewed.profile?.ownerDisplayName == "Rejected Name",
              "Later rejection of a first name reopens name setup without showing Explorer to its owner")
        pending.displayName = "Previously Approved"
        fixture.respond("/rest/v1/rpc/get_my_profile", data: try! encoder.encode(pending))
        await reviewed.refresh()
        check(!reviewed.needsProfileSetup && reviewed.profile?.ownerDisplayName == "Previously Approved",
              "A rejected later edit keeps an existing approved profile usable")
        check(ExplorerProfile(id: userA, displayName: "Explorer", avatar: "globe", shareExploration: false).ownerDisplayName == "Your profile",
              "A legacy placeholder never appears as the owner's chosen name")
    }

    func profileInitials() {
        for (name, expected) in [("Mira Rose", "MR"), ("  Mira  ", "M"), ("Jun Wei Chen", "JC"),
                                 ("مريم أحمد", "مأ"), ("森", "森"), ("Élodie Dupont", "ÉD"),
                                 ("e\u{301}lise  dupré", "ÉD"), ("\n \t", "?"), ("Explorer", "?"), ("New friend", "?")] {
            check(ProfileIdentity.initials(for: name).precomposedStringWithCanonicalMapping == expected,
                  "Initials preserve human name graphemes: \(name.debugDescription)")
        }
        check(ProfileIdentity.displayName(for: " Explorer ") == "New friend" && ProfileIdentity.displayName(for: "") == "New friend",
              "Unapproved generic names use a neutral friend label")
        check(ProfileIdentity.displayName(for: "  Mira Rose ") == "Mira Rose", "Chosen friend names stay intact")
    }

    func visibleProfileRefresh() async {
        fixture.reset()
        let defaults = isolatedDefaults()
        let store = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                                photoDirectory: photoDirectory, configuration: configuration,
                                api: api(vault: MemoryVault(savedSession())))
        await store.refresh()
        fixture.clearRequests()
        await store.refreshVisibleProfiles()
        check(fixture.observed().isEmpty, "Visible refresh is throttled after a full foreground refresh")
        let fresh = #"[{"id":"33333333-3333-4333-8333-333333333333","display_name":"Jun Updated","avatar":"leaf","share_exploration":false,"country_ids":[],"explored_count":0,"avatar_path":"33333333-3333-4333-8333-333333333333/77777777-7777-4777-8777-777777777777.jpg"}]"#
        fixture.respond("/rest/v1/rpc/list_friends", json: fresh)
        await store.refreshVisibleProfiles(force: true)
        check(store.friends.first?.displayName == "Jun Updated" && store.friends.first?.avatarPath != nil,
              "Visible friends refresh replaces approved names and immutable photo references")
        check(store.friends.map(\.id) == [friendA], "Refresh removes inaccessible friends")
        check(fixture.observed("/rest/v1/rpc/sync_explorations").isEmpty && fixture.observed("/rest/v1/rpc/get_my_profile").isEmpty,
              "Visible friend refresh avoids journal uploads and unnecessary owner profile calls")
        responseGate.arm("/rest/v1/rpc/list_friends")
        let held = Task { await store.refreshVisibleProfiles(force: true) }
        guard await waitForHeldResponse() else { responseGate.release(); held.cancel(); check(false, "Refresh race fixture must hold response"); return }
        await store.signOut()
        responseGate.release(); await held.value
        check(!store.isSignedIn && store.friends.isEmpty,
              "Late friend refresh must not restore private friends after sign-out")
    }

    func independentProfileRefresh() async {
        fixture.reset()
        let encoder = JSONEncoder(); encoder.keyEncodingStrategy = .convertToSnakeCase
        let pending = ExplorerProfile(id: userA, displayName: "Mira", avatar: "globe", shareExploration: false,
                                      pendingDisplayName: "Mira Rose", nameModerationStatus: .pending,
                                      nameCheckState: .review, automaticProfileChecksEnabled: false)
        let approved = ExplorerProfile(id: userA, displayName: "Mira Rose", avatar: "globe", shareExploration: false)
        fixture.respond("/rest/v1/rpc/get_my_profile", data: try! encoder.encode(pending))
        let defaults = isolatedDefaults()
        let store = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                                configuration: configuration, api: api(vault: MemoryVault(savedSession())))
        await store.refresh()
        fixture.respond("/rest/v1/rpc/get_my_profile", data: try! encoder.encode(approved))
        fixture.fail("/rest/v1/rpc/list_friends", statuses: [503])
        await store.refreshVisibleProfiles(force: true)
        check(store.profile?.displayName == "Mira Rose" && store.profile?.hasPendingContent == false,
              "Friend-list failure must not prevent the owner's approved update from appearing")
        check(store.friends.count == 2 && store.errorMessage == nil && store.friendsLoadFailed,
              "A transient friend-list failure keeps the last visible friends and offers a local retry")

        fixture.respond("/rest/v1/rpc/get_my_profile", data: try! encoder.encode(pending))
        await store.refresh()
        fixture.respond("/rest/v1/rpc/get_my_profile", data: try! encoder.encode(approved))
        responseGate.arm("/rest/v1/rpc/list_friends")
        let held = Task { await store.refreshVisibleProfiles(force: true) }
        guard await waitForHeldResponse() else {
            responseGate.release(); held.cancel(); check(false, "Independent refresh fixture must hold friends"); return
        }
        for _ in 0..<100 where store.profile?.hasPendingContent == true { try? await Task.sleep(for: .milliseconds(2)) }
        check(store.profile?.displayName == "Mira Rose" && store.profile?.hasPendingContent == false,
              "A slow friend response must not delay the owner's completed safety check")
        responseGate.release(); await held.value

        fixture.respond("/rest/v1/rpc/get_my_profile", data: try! encoder.encode(pending))
        await store.refresh()
        let fresh = #"[{"id":"33333333-3333-4333-8333-333333333333","display_name":"Jun Fresh","avatar":"leaf","share_exploration":false,"country_ids":[],"explored_count":0}]"#
        fixture.respond("/rest/v1/rpc/list_friends", json: fresh)
        responseGate.arm("/rest/v1/rpc/get_my_profile")
        let ownerHeld = Task { await store.refreshVisibleProfiles(force: true) }
        guard await waitForHeldResponse() else {
            responseGate.release(); ownerHeld.cancel(); check(false, "Independent refresh fixture must hold owner"); return
        }
        for _ in 0..<100 where store.friends.first?.displayName != "Jun Fresh" { try? await Task.sleep(for: .milliseconds(2)) }
        check(store.friends.first?.displayName == "Jun Fresh",
              "A slow owner response must not delay a friend's newly approved name")
        responseGate.release(); await ownerHeld.value

        fixture.fail("/rest/v1/rpc/get_my_profile", statuses: [503])
        fixture.respond("/rest/v1/rpc/list_friends", json: fresh.replacingOccurrences(of: "Jun Fresh", with: "Jun New"))
        await store.refreshVisibleProfiles(force: true)
        check(store.friends.first?.displayName == "Jun New" && store.profile?.ownerDisplayName == "Mira Rose"
              && store.profile?.hasPendingContent == true && store.errorMessage == nil,
              "Owner-refresh failure preserves its preview while a friend's new profile still appears")

        responseGate.arm("/rest/v1/rpc/get_my_profile")
        let staleOwner = Task { await store.refreshVisibleProfiles(force: true) }
        guard await waitForHeldResponse() else {
            responseGate.release(); staleOwner.cancel(); check(false, "Edit race fixture must hold owner refresh"); return
        }
        await store.saveProfile(name: "A Later Edit", avatar: "leaf", sharing: false)
        responseGate.release(); await staleOwner.value
        check(store.profile?.ownerDisplayName == "A Later Edit" && store.profile?.avatar == "leaf",
              "An old owner refresh cannot overwrite an edit saved while it was in flight")

        fixture.clearRequests()
        await store.refreshVisibleProfiles(now: Date().addingTimeInterval(5))
        check(fixture.observed("/rest/v1/rpc/list_friends").count == 1,
              "A visible social screen can refresh friends again after five seconds")
    }

    func appleNameRecoveryAndLinking() async {
        fixture.reset(profile: false)
        let defaults = isolatedDefaults()
        let placeholder = ExplorerProfile(displayName: "Explorer", avatar: "globe", shareExploration: false)
        defaults.set(try! JSONEncoder().encode(placeholder), forKey: "niche.profile")
        let journal = DiscoveryJournal(defaults: defaults)
        let vault = MemoryVault()
        let service = api(vault: vault)
        let store = SocialStore(journal: journal, defaults: defaults, photoDirectory: photoDirectory,
                                configuration: configuration, api: service)
        fixture.fail("/rest/v1/rpc/update_my_profile", statuses: [503])
        await store.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: "  Apple First Name  ")
        check(store.suggestedProfileName == "Apple First Name" && fixture.observed("/rest/v1/rpc/update_my_profile").isEmpty,
              "Apple's first authorization name is only a prefill, never an automatic profile save")
        await store.completeProfileSetup(name: store.suggestedProfileName, sharing: true, automaticChecks: false)
        let relaunched = SocialStore(journal: journal, defaults: defaults, photoDirectory: photoDirectory,
                                     configuration: configuration, api: service)
        await relaunched.refresh()
        check(relaunched.suggestedProfileName == "Apple First Name" && relaunched.needsProfileSetup,
              "Apple's one-time name survives failed chosen-profile save and relaunch as a prefill")
        await relaunched.completeProfileSetup(name: relaunched.suggestedProfileName, sharing: true, automaticChecks: false)
        check(defaults.dictionaryRepresentation().keys.allSatisfy { !$0.hasPrefix("niche.pendingAppleName.") },
              "Successful server save removes the temporary Apple name copy")

        fixture.reset(profile: false)
        let offlineDefaults = isolatedDefaults()
        let offlineAPI = api(vault: MemoryVault())
        let offlineStore = SocialStore(journal: DiscoveryJournal(defaults: offlineDefaults), defaults: offlineDefaults,
                                       configuration: configuration, api: offlineAPI)
        fixture.fail("/auth/v1/token", statuses: [503])
        await offlineStore.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: "One Time Name",
                                          appleUserID: "apple-fixture-user-\(userA.uuidString)")
        check(!offlineStore.isSignedIn, "Failed initial Apple exchange must not fabricate an account")
        await offlineStore.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: nil,
                                          appleUserID: "apple-fixture-user-\(userA.uuidString)")
        check(offlineStore.suggestedProfileName == "One Time Name" && offlineStore.profile == nil,
              "Verified Apple login recovers first-authorization prefill after a failed exchange without auto-saving")

        fixture.reset()
        await offlineStore.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: "Different Apple Name")
        check(offlineStore.profile?.displayName == "Mira" && fixture.observed("/rest/v1/rpc/update_my_profile").isEmpty,
              "Apple authorization must never overwrite a meaningful existing profile name")

        fixture.reset()
        let linkVault = MemoryVault(savedSession())
        let linkService = api(vault: linkVault)
        do {
            try await linkService.linkAppleIdentity(identityToken: appleIdentityToken, nonce: appleNonce)
            let link = fixture.observed("/auth/v1/token").last
            check(link?.query == "grant_type=id_token" && link?.authorization == "Bearer \(accessSecret)"
                  && link?.json()["link_identity"] as? Bool == true,
                  "Native Apple linking explicitly authenticates the existing account and sets link_identity")
            let linkedApple = await linkService.hasAppleIdentity()
            check(await linkService.currentUserID() == userA && linkedApple,
                  "Linking preserves account identity and securely records Apple authorization")
        } catch { check(false, "Native Apple linking should succeed for current owner: \(error)") }

        fixture.reset(user: userB)
        let mismatchVault = MemoryVault(savedSession())
        let mismatch = api(vault: mismatchVault)
        do { try await mismatch.linkAppleIdentity(identityToken: appleIdentityToken, nonce: appleNonce); check(false, "Linking cannot switch the account") }
        catch { check(await mismatch.currentUserID() == userA, "A mismatched link response leaves the existing account signed in") }
        fixture.reset()
        let failure = api(vault: MemoryVault(savedSession()))
        fixture.fail("/auth/v1/token", statuses: [422], code: "identity_already_exists")
        do { try await failure.linkAppleIdentity(identityToken: appleIdentityToken, nonce: appleNonce); check(false, "Conflicting identity must reject linking") }
        catch { check(await failure.currentUserID() == userA, "An already-linked Apple identity must not merge or sign out the existing account") }

        fixture.reset()
        let racingLink = api(vault: MemoryVault(savedSession()))
        responseGate.arm("/auth/v1/token")
        let linkTask = Task {
            do { try await racingLink.linkAppleIdentity(identityToken: appleIdentityToken, nonce: appleNonce); return true }
            catch { return false }
        }
        guard await waitForHeldResponse() else { responseGate.release(); linkTask.cancel(); check(false, "Link fixture must hold response"); return }
        try? await racingLink.forgetSession()
        responseGate.release()
        check(!(await linkTask.value), "A native link response after sign-out must be cancelled")
        check(await racingLink.currentUserID() == nil, "Late linking must not restore a cleared secure session")
    }

    func newAccountSharingChoices() async {
        for (hasExistingProfile, existingSharing, selectedSharing, expected) in [
            (false, false, true, true), (false, false, false, false),
            (true, false, true, false), (true, true, false, true)
        ] {
            fixture.reset(profile: hasExistingProfile, sharing: existingSharing)
            let defaults = isolatedDefaults()
            seedLegacyJournal(defaults, explored: "MA")
            let journal = DiscoveryJournal(defaults: defaults)
            let store = SocialStore(journal: journal, defaults: defaults, configuration: configuration,
                                    api: api(vault: MemoryVault()))
            await store.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: "New Explorer",
                                        shareExplorationForNewAccount: selectedSharing)
            if !hasExistingProfile {
                check(store.needsProfileSetup && store.suggestedProfileSharing == selectedSharing,
                      "New account visibly starts with the selected sharing default before its first profile save")
                await store.completeProfileSetup(name: "New Chosen Name", sharing: store.suggestedProfileSharing, automaticChecks: false)
            }
            check(store.profile?.shareExploration == expected,
                  "Sharing respects new/explicit/existing choice: existing=\(hasExistingProfile), old=\(existingSharing), selected=\(selectedSharing)")
            let writes = fixture.observed("/rest/v1/rpc/update_my_profile")
            if hasExistingProfile {
                check(writes.isEmpty, "Sign-in never silently rewrites an existing sharing preference")
            } else {
                check(writes.last?.json()["p_share_exploration"] as? Bool == selectedSharing,
                      "New profile creation sends the choice shown before Apple authorization")
            }
            let uploads = fixture.observed("/rest/v1/rpc/sync_explorations")
            check(!submittedJournalIDs().contains("MA") && uploads.allSatisfy { !($0.json()["p_country_ids"] as? [String] ?? []).contains("MA") },
                  "New sharing defaults and later sign-ins must never upload prior guest exploration")
            if !expected { check(uploads.isEmpty, "Sharing off must prevent all exploration uploads") }
        }
        fixture.reset(profile: false)
        let defaults = isolatedDefaults()
        let service = api(vault: MemoryVault())
        let journal = DiscoveryJournal(defaults: defaults)
        let interrupted = SocialStore(journal: journal, defaults: defaults, configuration: configuration, api: service)
        fixture.fail("/rest/v1/rpc/update_my_profile", statuses: [503])
        await interrupted.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: nil,
                                          shareExplorationForNewAccount: false)
        let restored = SocialStore(journal: journal, defaults: defaults, configuration: configuration, api: service)
        await restored.refresh()
        check(restored.needsProfileSetup && restored.suggestedProfileSharing == false && restored.profile == nil
              && fixture.observed("/rest/v1/rpc/sync_explorations").isEmpty,
              "Interrupted signup restores explicitly off sharing without inventing a profile")
    }

    func profileStamps() async {
        fixture.reset()
        let defaults = isolatedDefaults()
        let read = "/rest/v1/rpc/profile_stamps"
        let write = "/rest/v1/rpc/set_profile_stamps"
        let vault = MemoryVault(savedSession())
        let store = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                                configuration: configuration, api: api(vault: vault))
        await store.refresh()
        check(store.profileStamps.isEmpty, "No stamps without visits")
        let visit = TravelVisit(countryId: "MA", year: 2022)
        for row in [visit, TravelVisit(countryId: "IT", year: 2023), TravelVisit(countryId: "JP", year: 2024),
                    TravelVisit(countryId: "JP", year: 2025)] {
            check(store.travel.save(row), "Seed an owner visit")
        }
        await store.syncTravel()
        check(store.profileStamps.map(\.id) == ["IT", "JP"], "Fill unpinned slots without disclosing the order of visits")
        for ids in [["JP", "JP"], ["MA", "LB"], ["JP", "MA", "IT"]] {
            check(await store.saveProfileStamps(ids) == false, "Reject duplicates, unvisited and oversized selections")
        }
        check(fixture.observed(write).isEmpty, "Never publish a suggestion or invalid selection")
        fixture.respond(write, json: #"{"featured":["MA","JP"]}"#)
        check(await store.saveProfileStamps(["MA", "JP"]), "Save both stamps")
        let sent = fixture.observed(write).first?.json() ?? [:]
        check(Set(sent.keys) == ["p_owner", "p_countries"] && sent["p_owner"] as? String == userA.uuidString &&
              sent["p_countries"] as? [String] == ["MA", "JP"], "Only owner and ordered codes go to the service")
        fixture.respond(read, json: #"{"featured":["JP","MA"]}"#)
        await store.refreshProfileStamps()
        check(store.profileStamps.map(\.id) == ["JP", "MA"], "Refresh restores another device's ordering")
        fixture.fail(write, statuses: [503, 404])
        check(await store.saveProfileStamps(["MA", "IT"]) == false, "An outage cannot look like a save")
        check(store.profileStamps.map(\.id) == ["JP", "MA"], "Keep the previous shelf on failure")
        check(await store.saveProfileStamps(["MA", "IT"]), "Allow local customization on an older service")
        let restored = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                                   configuration: configuration, api: api(vault: vault))
        await restored.refresh()
        fixture.respond(read, json: #"{"featured":[]}"#)
        await restored.refreshProfileStamps()
        check(!restored.profileStampsAvailable && restored.profileStamps.map(\.id) == ["MA", "IT"],
              "Preserve device-only choices on relaunch without auto-publishing")
        check(fixture.observed(write).count == 3, "An upgrade alone never sends the local shelf")
        check(restored.travel.delete(visit), "Delete last visit to pinned country")
        check(restored.profileStamps.map(\.id) == ["IT", "JP"], "Removed countries cannot remain on the shelf")
        await restored.syncTravel()
        fixture.respond(read, json: #"{"featured":["JP","IT"]}"#)
        responseGate.arm(read)
        let stale = Task { await restored.refreshProfileStamps() }
        let held = await waitForHeldResponse()
        await restored.clearLocalData()
        responseGate.release()
        await stale.value
        check(held, "Hold the old shelf until local erase completes")
        check(restored.profileStamps.isEmpty && !defaults.dictionaryRepresentation().keys.contains {
            $0.hasPrefix("niche.profileStamps.")
        }, "Local erase clears all owner preferences for stamps")
        fixture.reset(user: userB)
        let other = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                                configuration: configuration, api: api(vault: MemoryVault(savedSession(user: userB))))
        await other.refresh()
        check(other.profileStamps.isEmpty && other.profileStampsAvailable, "A new account inherits no choices or availability")
        check(other.travel.save(TravelVisit(countryId: "JP")), "A different owner visits the same two countries")
        check(other.travel.save(TravelVisit(countryId: "IT")), "The new owner can choose their own shelf")
        await other.syncTravel()
        check(other.profileStamps.map(\.id) == ["IT", "JP"], "A stale refresh cannot pin another account's stamps")
    }

    func friendPassports() async {
        fixture.reset()
        let api = api(vault: MemoryVault(savedSession()))
        let read = "/rest/v1/rpc/friend_passports"
        let write = "/rest/v1/rpc/share_passport_visit"
        let revoke = "/rest/v1/rpc/revoke_passport_visit"
        let version = UUID(), stamp = UUID(), prior = UUID()
        let visit = TravelVisit(countryId: "PT", year: 2025, month: 6, day: 8, rating: 4, budget: 1,
                                styles: ["Food", "Nature"], memory: "Only in the journal.", city: "Porto")
        let first = """
        {"passports":[{"friend_id":"\(friendA)","version":"\(version)",
        "received":[{"id":"\(UUID())","country_id":"JP","styles":[]},
                    {"id":"\(UUID())","country_id":"MA","year":2025,"styles":[]},
                    {"id":"\(UUID())","country_id":"JP","year":2025,"month":4,"styles":["Art"]}],
        "sent":[{"id":"\(stamp)","visit_id":"\(prior)","country_id":"PT","styles":[]}]}],
        "more":true}
        """
        let last = """
        {"passports":[{"friend_id":"\(friendB)","version":"\(UUID())","received":[],"sent":[]}],"more":false}
        """
        fixture.respond(read, json: first)
        responseGate.arm(read)
        let pages = Task { try? await api.friendPassports(owner: userA) }
        guard await waitForHeldResponse() else {
            responseGate.release(); pages.cancel(); check(false, "Hold first passport page"); return
        }
        fixture.respond(read, json: last)
        responseGate.release()
        guard let result = await pages.value, let pair = result.first else {
            check(false, "Load both pages of passports"); return
        }
        let requests = fixture.observed(read)
        check(requests.count == 2 && requests.allSatisfy {
            $0.cacheControl == "no-store" && $0.json()["p_owner"] as? String == userA.uuidString
        } && requests.last?.json()["p_after"] as? String == friendA.uuidString, "Page without caching and scope to the active account")
        check(result.map(\.id) == [friendA, friendB] && result.last?.received.isEmpty == true, "Empty passports stay private")
        check(pair.received.map(\.countryId) == ["JP", "MA", "JP"] && pair.received.map(\.year) == [2025, 2025, nil] &&
              pair.received.map(\.month) == [4, nil, nil], "Keep returns and partial dates without inventing recency")
        check(pair.received.allSatisfy { $0.visitId == nil } && pair.sent.first?.visitId == prior,
              "Only the sender can identify the underlying journal entry")

        fixture.respond(write, json: #"{"ok":true}"#)
        fixture.respond(revoke, json: #"{"ok":true}"#)
        do {
            try await api.shareStamp(owner: userA, passport: pair, visit: visit, year: 2025, month: nil,
                                     styles: ["Nature"])
            try await api.revokeStamp(owner: userA, id: stamp)
        } catch { check(false, "Share and revoke a selected visit") }
        let selection = fixture.observed(write).first?.json() ?? [:]
        check(Set(selection.keys) == ["p_owner", "p_friend", "p_version", "p_visit", "p_country",
                                      "p_month", "p_year", "p_styles"] &&
              selection["p_owner"] as? String == userA.uuidString && selection["p_friend"] as? String == friendA.uuidString &&
              selection["p_visit"] as? String == visit.id.uuidString && selection["p_version"] as? String == version.uuidString &&
              selection["p_year"] as? Int == 2025 && selection["p_month"] is NSNull &&
              selection["p_country"] as? String == "PT" && selection["p_styles"] as? [String] == ["Nature"],
              "Send only the exact approved selection and previewed relationship version")
        check(fixture.observed(revoke).first?.json() as? [String: String] == ["p_owner": userA.uuidString, "p_stamp": stamp.uuidString],
              "Revocation uses only the chosen grant and its owner")
        fixture.clearRequests()
        for (year, month, styles) in [(nil, 6, []), (2025, 5, []), (2024, nil, []),
                                      (nil, nil, ["History"]), (nil, nil, ["Arbitrary text"])] as [(Int?, Int?, [String])] {
            try? await api.shareStamp(owner: userA, passport: pair, visit: visit, year: year, month: month, styles: styles)
        }
        _ = try? await api.friendPassports(owner: userB)
        try? await api.revokeStamp(owner: userB, id: stamp)
        let other = self.api(vault: MemoryVault(savedSession(user: userB)))
        try? await other.shareStamp(owner: userB, passport: pair, visit: visit, year: nil, month: nil, styles: [])
        check(fixture.observed().isEmpty, "Reject mismatched identity, trip fields and arbitrary text before transport")

        fixture.fail(read, statuses: [404, 503])
        do {
            _ = try await api.friendPassports(owner: userA)
            check(false, "No synthetic passport on old service")
        } catch PassportError.unsupported {} catch { check(false, "Distinguish old service") }
        do {
            _ = try await api.friendPassports(owner: userA)
            check(false, "No cached passport on outage")
        } catch SocialError.unavailable {} catch { check(false, "Distinguish network failure") }
        check(fixture.observed().allSatisfy { $0.path == read }, "Never fall back to reading history")
        let onePage = first.replacingOccurrences(of: "\"more\":true", with: "\"more\":false")
        fixture.respond(read, json: onePage.replacingOccurrences(of: "\"month\":4", with: "\"month\":13"))
        check((try? await api.friendPassports(owner: userA)) == nil, "Reject malformed months before formatting")
        fixture.respond(read, json: onePage.replacingOccurrences(of: "\"month\":4", with: "\"month\":4,\"visit_id\":\"\(prior)\""))
        check((try? await api.friendPassports(owner: userA)) == nil, "Reject sender-only fields on a received stamp")
        fixture.respond(read, json: onePage.replacingOccurrences(of: "\"Art\"", with: "\"Arbitrary text\""))
        check((try? await api.friendPassports(owner: userA)) == nil, "Only curated highlights are accepted")
        let automatic = """
        {"passports":[{"friend_id":"\(friendA)","version":"\(version)","sent":[],"received":[],
        "mine":{"countries":["GR","JP"],"explored_count":8},
        "theirs":{"countries":["MA"],"explored_count":24}}],"more":false}
        """
        fixture.respond(read, json: automatic)
        guard let connected = try? await api.friendPassports(owner: userA).first else {
            check(false, "Connected Passport missing"); return
        }
        check(connected.theirs?.countries == ["MA"] && connected.theirs?.exploredCount == 24
              && connected.mine?.countries == ["GR","JP"], "Country stamps and exploration totals stay separate")
        check(connected.featuredStamps.isEmpty && pair.featuredStamps.isEmpty, "Old and manual passports have no shelf")
        for (ids, expected) in [(#"["MA"]"#, ["MA"]), (#"["GR"]"#, []), (#"["MA","MA"]"#, [])] {
            fixture.respond(read, json: automatic.replacingOccurrences(of: #""theirs":{"countries""#,
                with: "\"theirs\":{\"featured\":\(ids),\"countries\""))
            let stamps = try? await api.friendPassports(owner: userA).first?.featuredStamps
            check(stamps?.map(\.id) == expected, "Feature only distinct stamps already visible on their passport")
        }
        fixture.clearRequests()
        try? await api.shareStamp(owner: userA, passport: connected, visit: visit, year: nil, month: nil, styles: [])
        check(fixture.observed(write).isEmpty, "A connected Passport never sends an individual visit")
        for invalid in [automatic.replacingOccurrences(of: "\"MA\"", with: "\"MA\",\"MA\""),
                        automatic.replacingOccurrences(of: "\"MA\"", with: "\"XX\""),
                        automatic.replacingOccurrences(of: ":24", with: ":999"),
                        automatic.replacingOccurrences(of: "\"mine\"", with: "\"missing\"")] {
            fixture.respond(read, json: invalid)
            check((try? await api.friendPassports(owner: userA)) == nil, "Reject partial and malformed summaries")
        }
        fixture.respond(read, json: last)
        responseGate.arm(read)
        let held = Task { try? await api.friendPassports(owner: userA) }
        guard await waitForHeldResponse() else {
            responseGate.release(); held.cancel(); check(false, "Hold passport for sign-out"); return
        }
        try? await api.forgetSession()
        responseGate.release()
        check(await held.value == nil, "Discard a delayed response after sign-out")
    }

    func privateReadingSync() async {
        let capability = "/rest/v1/rpc/supports_private_reading"
        let sync = "/rest/v1/rpc/sync_journal"
        for sharing in [true, false] {
            fixture.reset(sharing: sharing)
            let defaults = isolatedDefaults()
            let journal = DiscoveryJournal(defaults: defaults)
            let store = SocialStore(journal: journal, defaults: defaults, configuration: configuration,
                                    api: api(vault: MemoryVault(savedSession())))
            await store.refresh()
            fixture.clearRequests()
            let country = CountryRepository.country(id: "MA")!
            journal.visit(country)
            journal.toggleSaved(country)
            journal.saveNote("On the train", for: country)
            fixture.fail(capability, statuses: [404, 503])
            responseGate.arm(sync)
            let syncing = Task { await store.synchronizeExploration() }
            guard await waitForHeldResponse() else {
                responseGate.release(); syncing.cancel(); check(false, "Hold the private journal response"); return
            }
            journal.saveNote("On the ferry", for: country)
            responseGate.release()
            await syncing.value
            let uploads = fixture.observed(sync)
            let fields = uploads.flatMap { $0.json()["p_changes"] as? [[String: Any]] ?? [] }
            check(uploads.count == 2 && fields.compactMap { $0["field"] as? String } == ["saved", "note", "note"]
                  && fields.allSatisfy { $0["first_explored_at"] == nil && $0["last_explored_at"] == nil },
                  "Old and unavailable capability checks never send reading dates, regardless of the cached preference")
            check(store.journalSyncFailed && journal.pendingChanges.map(\.key) == ["MA.explored"] &&
                  journal.savedIDs.contains("MA") && journal.note(for: "MA") == "On the ferry" &&
                  DiscoveryJournal(defaults: defaults).pendingChanges == journal.pendingChanges,
                  "Deferred reading persists while bookmarks and delayed private notes finish")
            let trip = TravelVisit(countryId: "JP")
            _ = store.travel.save(trip)
            await store.syncTravel()
            check(store.travel.isSynced(trip), "A deferred reading cannot block visit sync")
            fixture.clearRequests()
            fixture.respond(capability, json: "false")
            await store.synchronizeExploration()
            check(fixture.observed(sync).count == 1 && submittedJournalIDs().isEmpty && journal.hasPendingChanges,
                  "A negative capability keeps a reading-only batch queued without a retry loop")
            fixture.clearRequests()
            fixture.respond(capability, json: "true")
            await store.synchronizeExploration()
            check(!store.journalSyncFailed && !journal.hasPendingChanges && submittedJournalIDs() == ["MA"] &&
                  fixture.observed(capability).count == 1, "A compatible service receives the pending reading privately")
        }
    }

    func privateReadingCapability() async {
        for hasProfile in [true, false] {
            fixture.reset(profile: hasProfile)
            let defaults = isolatedDefaults()
            let store = SocialStore(journal: DiscoveryJournal(defaults: defaults), defaults: defaults,
                                    photoDirectory: photoDirectory, configuration: configuration,
                                    api: api(vault: MemoryVault(savedSession())))
            await store.refresh()
            fixture.clearRequests()
            fixture.fail("/rest/v1/rpc/supports_private_reading", statuses: [404])
            if hasProfile {
                await store.saveProfile(name: "Mira", avatar: "leaf", sharing: true, automaticChecks: true)
            } else {
                await store.completeProfileSetup(name: "Mira", sharing: true, automaticChecks: false)
            }
            check(store.errorMessage != nil && fixture.observed("/rest/v1/rpc/update_my_profile").isEmpty &&
                  fixture.observed("/rest/v1/rpc/set_profile_check_consent").isEmpty,
                  "An older server must not turn quiz and postcard permission into reading disclosure")
            await store.saveProfile(name: "Mira", avatar: "leaf", sharing: false)
            check(store.profile?.shareExploration == false && fixture.observed("/rest/v1/rpc/supports_private_reading").count == 1,
                  "Keep opt-out available without the capability")
        }
    }

    func staleStoreRefresh() async {
        fixture.reset()
        let defaults = isolatedDefaults()
        let journal = DiscoveryJournal(defaults: defaults)
        let store = SocialStore(journal: journal, defaults: defaults, photoDirectory: photoDirectory, configuration: configuration,
                                api: api(vault: MemoryVault(savedSession())))
        await store.refresh()
        journal.visit(CountryRepository.country(id: "FR")!)
        fixture.fail("/rest/v1/rpc/get_my_profile", statuses: [500])
        responseGate.arm("/rest/v1/rpc/get_my_profile")
        let oldRefresh = Task { await store.refresh() }
        guard await waitForHeldResponse() else {
            check(false, "Store race fixture must hold old refresh response")
            responseGate.release(); oldRefresh.cancel(); return
        }
        fixture.switchAccount(to: userB)
        await store.signInWithApple(identityToken: appleIdentityToken, nonce: appleNonce, name: nil)
        check(store.isSignedIn && store.profile?.id == userB, "New account must sign in while older profile refresh is pending")
        responseGate.release()
        await oldRefresh.value
        check(store.profile?.id == userB && !journal.visitedIDs.contains("FR"),
              "Late old-account refresh must not replace new profile or restore old journal")
        check(store.isSignedIn && store.errorMessage == nil, "Late old-account failure must not put new account into error state")
    }
}

@main struct SocialChecks {
    @MainActor static func main() async {
        let suite = CheckSuite()
        await suite.replayRecovery()
        suite.links()
        await suite.quizHistory()
        await suite.localData()
        await suite.authentication()
        await suite.tokenRefresh()
        await suite.appleAuthentication()
        await suite.appleAuthenticationRaces()
        await suite.persistentRestoration()
        await suite.secureStorageRecovery()
        await suite.failedEraseAcrossLaunches()
        await suite.pendingDeletionPreservesAppleProof()
        await suite.appleCredentialRevocation()
        await suite.appleProfilePrivacy()
        await suite.appleDeletionContract()
        await suite.reportContract()
        await suite.privateJournalRecovery()
        await suite.privateTravelRecovery()
        await suite.whereNextDiscovery()
        await suite.independentRankingRefresh()
        await suite.travelSessionExpiry()
        await suite.profileSharingCompatibility()
        await suite.sharingAndDeletion()
        await suite.deletionAuthExpiry()
        await suite.deletionConfirmationRetry()
        await suite.confirmedDeletionWithLockedVault()
        await suite.confirmedDeletionRetriesLocalFiles()
        await suite.deletionIdentity()
        await suite.invitationLifecycle()
        await suite.invitationForegroundOnly()
        await suite.invitationAuthenticationPersistence()
        await suite.invitationFailuresAndReplay()
        await suite.invitationRecoveryAndExpiry()
        await suite.profileUploadCooldown()
        await suite.profileModeration()
        await suite.profilePreviewAndChecks()
        await suite.profileSetupConsentRecovery()
        await suite.profileSetupPhotoRecovery()
        await suite.profileSetupAccountIsolation()
        suite.profileInitials()
        await suite.profileSetupUnknownAccount()
        await suite.completedSetupSecondaryFailures()
        await suite.rejectedSignupNames()
        await suite.independentProfileRefresh()
        await suite.visibleProfileRefresh()
        await suite.appleNameRecoveryAndLinking()
        await suite.newAccountSharingChoices()
        await suite.profilePhotosAndPrivacy()
        await suite.profilePhotoRelaunch()
        await suite.invitationRaces()
        await suite.authenticationRaces()
        await suite.accountIsolation()
        await suite.profileStamps()
        await suite.friendPassports()
        await suite.privateReadingSync()
        await suite.privateReadingCapability()
        await suite.staleStoreRefresh()
        suite.cleanup()
        if suite.failures.isEmpty {
            print("PASS: \(suite.assertions) social assertions; strict invitations, authenticated profile/export/erase, locked guest archives, vault-only sessions, Apple-only authentication and native token exchange, persistent session restoration, refresh recovery, sharing privacy, deletion failures/retry, and account isolation. No live network or Keychain access.")
        } else {
            print("FAIL: \(suite.failures.count) of \(suite.assertions) social assertions failed.")
            exit(1)
        }
    }
}
