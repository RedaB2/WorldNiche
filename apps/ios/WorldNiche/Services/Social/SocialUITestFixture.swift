#if DEBUG && targetEnvironment(simulator)
import Foundation
import UIKit

/// Simulator UI tests exercise the real store and views with isolated transport.
/// This file is excluded from device and release builds.
@MainActor
enum SocialUITestFixture {
    static var reminderDefaults: UserDefaults? {
        let arguments = ProcessInfo.processInfo.arguments
        let flag = "-worldniche-reminder-fixture"
        if let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) {
            let suite = "io.worldniche.app.reminder-ui-fixture"
            guard let defaults = UserDefaults(suiteName: suite) else { return nil }
            switch arguments[index + 1] {
            case "fresh": defaults.removePersistentDomain(forName: suite)
            case "off":
                defaults.removePersistentDomain(forName: suite)
                defaults.set(false, forKey: "niche.reminder.enabled")
            case "resume": break
            default: preconditionFailure("Unknown reminder fixture")
            }
            return defaults
        }
        guard arguments.contains("-worldniche-skip-intro") || arguments.contains("-worldniche-intro-fixture")
                || arguments.contains("-worldniche-social-fixture") || arguments.contains("-worldniche-journal-fixture"),
              let defaults = UserDefaults(suiteName: "io.worldniche.app.other-ui-fixtures.reminders") else { return nil }
        defaults.set(false, forKey: "niche.reminder.enabled")
        return defaults
    }

    private static func argument(_ flag: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: flag), args.indices.contains(index + 1) else { return nil }
        return args[index + 1]
    }

    static private(set) var isActive = false
    static private(set) var gateMode: String?

    static func deliverLaunchActions(to social: SocialStore) async {
        guard isActive else { return }
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-worldniche-test-notification") { QuizNotifications.shared.openQuiz = UUID() }
        if args.contains("-worldniche-test-invite") {
            await social.openInvitation(URL(string: "worldniche://invite/" + String(repeating: "a", count: 64))!)
        }
    }

    static func make() -> (journal: DiscoveryJournal, social: SocialStore)? {
        // A notification tap after the cold-launch test doesn't carry arguments.
        // Limit the one-shot handoff to this simulator's synthetic workspace.
        let coldKey = "io.worldniche.ui.postVisitResume"
        let cold = (UserDefaults.standard.object(forKey: coldKey) as? Date).map { $0 > Date() } == true
        UserDefaults.standard.removeObject(forKey: coldKey)
        let journalMode = argument("-worldniche-journal-fixture") ?? (cold ? "resume" : nil)
        let mode: String
        let suite: String
        if let requested = argument("-worldniche-social-fixture") {
            mode = requested
            if mode.hasPrefix("gate") {
                gateMode = mode
                suite = "io.worldniche.app.account-gate-fixture"
            } else {
                suite = mode.hasPrefix("ranking") ? "io.worldniche.app.ranking-ui-fixture" : "io.worldniche.app.simulator-ui-fixture"
            }
        } else if let journalMode {
            suite = "io.worldniche.app.journal-ui-fixture"
            mode = journalMode
        } else { return nil }
        guard let defaults = UserDefaults(suiteName: suite) else { return nil }
        let photoDirectory = URL.temporaryDirectory.appending(path: "\(suite).profile-photos", directoryHint: .isDirectory)
        if !["resume", "ranking-cache", "gate-resume", "gate-other", "gate-again", "photo-cache-resume"].contains(mode) {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: photoDirectory)
        }
        // Every other suite starts past the replay, where it always has.
        if argument("-worldniche-replay-fixture") != "first" { defaults.set(true, forKey: "niche.replay.welcome.v1") }
        if argument("-worldniche-post-visits") == "simulated-cold" {
            UserDefaults.standard.set(Date().addingTimeInterval(120), forKey: coldKey)
        }
        isActive = true
        let owner = mode == "gate-other" ? SocialUIResponses.other : SocialUIResponses.owner
        let signedOut = ["gate", "gate-new", "gate-again", "gate-history", "gate-guest", "gate-unconfigured", "gate-failure", "gate-cancel"].contains(mode)
        if !signedOut && !["gate-other", "gate-resume"].contains(mode) {
            defaults.set(owner.uuidString, forKey: "niche.localOwnerID")
        }
        let journal = DiscoveryJournal(defaults: defaults)
        if ["reset", "gate-guest", "gate-offline", "gate-revoked", "gate-expired"].contains(mode),
           let country = CountryRepository.country(id: "MA") {
            journal.visit(country)
            journal.toggleSaved(country)
        }
        if mode == "marketing" { seedMarketingJournal(journal) }
        if let visits = PassportUIFixture.visits(for: mode) {
            let featured = PassportUIFixture.featured(for: mode)
            if !featured.isEmpty {
                defaults.set(featured, forKey: "niche.profileStamps.\(owner.uuidString)")
            }
            let seed = TravelStore(defaults: defaults)
            seed.activate(owner)
            for (index, id) in visits.enumerated() {
                _ = seed.save(TravelVisit(countryId: id, year: 2026 - index))
            }
        } else if mode.hasPrefix("passports") {
            let seed = TravelStore(defaults: defaults)
            seed.activate(owner)
            _ = seed.save(TravelVisit(countryId: "JP", year: 2026, month: 5, day: 8, styles: ["Food", "Art"],
                memory: "We took the first train to Kyoto. The baker drew a map to her favorite garden on our paper bag. I kept it.",
                city: "Kyoto"))
            _ = seed.save(TravelVisit(countryId: "MA", year: 2025, month: 2, styles: ["Music"],
                                      memory: "An evening of Gnawa by the harbor.", city: "Essaouira"))
            _ = seed.save(TravelVisit(countryId: "JP", year: 2024, styles: ["Cities"], city: "Osaka"))
            _ = seed.save(TravelVisit(countryId: "GR"))
        }
        if mode == "where-next-visits" {
            let seed = TravelStore(defaults: defaults)
            seed.activate(owner)
            _ = seed.save(TravelVisit(countryId: "JP"))
        }
        if ["travel", "where-next-ranked", "gate-guest", "gate-offline", "gate-expired", "gate-revoked"].contains(mode) {
            let seed = TravelStore(defaults: defaults)
            seed.activate(signedOut ? nil : owner)
            seedTravel(seed)
            if mode == "where-next-ranked" {
                let style = SuggestionPreferences(interests: [.food, .history], budget: 2,
                                                  answers: [.linger, .wander, .quiet, .streets])
                seed.setSuggestionSettings(try? JSONEncoder().encode(style))
            }
        }
        if mode == "travel-conflict" {
            let seed = TravelStore(defaults: defaults)
            seed.activate(owner)
            seed.save(TravelVisit(countryId: "JP", year: 2026, month: 5, day: 8,
                                  styles: ["Art"], memory: "A morning at the pottery studio.", city: "Kyoto"))
        }
        if mode == "travel-repeat" {
            let seed = TravelStore(defaults: defaults)
            seed.activate(owner)
            seed.save(TravelVisit(countryId: "FR", year: 2025, month: 11, city: "Lyon"))
            seed.save(TravelVisit(countryId: "FR", year: 2025, month: 3, city: "Paris"))
            seed.save(TravelVisit(countryId: "FR", year: 2024, city: "Nice"))
            seed.save(TravelVisit(countryId: "JP", year: 2023, city: "Kyoto"))
            seed.rankCountries(["FR", "JP"])
        }
        if mode == "gate-unconfigured" {
            return (journal, SocialStore(journal: journal, defaults: defaults, photoDirectory: photoDirectory, configuration: nil))
        }
        let configuration = SocialConfiguration(serviceURL: URL(string: "https://social-ui.example.test")!,
                                                publicAPIKey: "ui-fixture-public-key", invitationHost: "invite.example.test",
                                                privacyPolicyURL: nil, supportURL: nil, appleSignInEnabled: true)
        let transport = URLSessionConfiguration.ephemeral
        transport.protocolClasses = [SocialUIProtocol.self]
        transport.urlCache = nil
        SocialUIResponses.shared.reset(mode: mode)
        let vault = SocialUIVault(owner: signedOut ? nil : owner, mode: mode)
        let api = SocialAPI(configuration: configuration, transport: URLSession(configuration: transport), vault: vault, defaults: defaults)
        let social = SocialStore(journal: journal, defaults: defaults, photoDirectory: photoDirectory,
                                 configuration: configuration, api: api,
                                 quizClock: { mode == "quiz" ? Date(timeIntervalSince1970: 1795608000) : Date() },
                                 appleCredentialIsAuthorized: { _ in mode != "gate-revoked" })
        return (journal, social)
    }

    private static func seedTravel(_ travel: TravelStore) {
        let visits = [
            TravelVisit(countryId: "JP", year: 2026, month: 5, day: 8, durationDays: 6, rating: 5, budget: 2,
                        styles: ["Food", "Art"], memory: "Kyoto at sunrise, then breakfast at the market.", city: "Kyoto"),
            TravelVisit(countryId: "MA", year: 2026, month: 2, durationDays: 4, rating: 5, budget: 1,
                        styles: ["Music"], memory: "An evening of Gnawa by the harbor.", city: "Essaouira"),
            TravelVisit(countryId: "FR", year: 2025, month: 11, day: 13, durationDays: 3, styles: ["Food"], city: "Lyon"),
            TravelVisit(countryId: "BR", year: 2025, month: 7, durationDays: 8, rating: 4, styles: ["Music"]),
            TravelVisit(countryId: "FR", year: 2025, month: 3, durationDays: 7, city: "Paris"),
            TravelVisit(countryId: "US", year: 2023, durationDays: 9, styles: ["Cities"], city: "Boston"),
            TravelVisit(countryId: "NZ")
        ]
        for visit in visits { _ = travel.save(visit) }
        travel.rankCountries(["JP", "FR"])
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        for (index, visit) in visits.prefix(2).enumerated() {
            let image = UIGraphicsImageRenderer(size: CGSize(width: 900, height: 560), format: format).image { context in
                let sky = index == 0 ? UIColor.systemTeal : UIColor.systemOrange
                sky.withAlphaComponent(0.6).setFill()
                context.fill(CGRect(x: 0, y: 0, width: 900, height: 560))
                UIColor.systemYellow.setFill()
                context.cgContext.fillEllipse(in: CGRect(x: 510, y: 62, width: 180, height: 180))
                for i in 0...3 {
                    UIColor(hue: 0.44 + CGFloat(index) * 0.12, saturation: 0.5, brightness: 0.68 - CGFloat(i) * 0.12, alpha: 1).setFill()
                    let base = CGFloat(100 + i * 110)
                    context.cgContext.fillEllipse(in: CGRect(x: i.isMultiple(of: 2) ? -500 : 10, y: base, width: 1300, height: 950))
                }
            }
            if let bytes = image.jpegData(compressionQuality: 0.85) {
                Task {
                    if let photo = try? await TravelPhotoStore.sanitized(bytes) {
                        _ = travel.photos.add(photo, to: visit.id)
                    }
                }
            }
        }
    }

    private static func seedMarketingJournal(_ journal: DiscoveryJournal) {
        let saved = [
            ("BR", "Build a playlist of the songs I discover."),
            ("FR", "Ask a friend about their favorite local tradition."),
            ("IN", "Find a festival I have never heard of."),
            ("IT", "Learn the story behind a neighborhood ritual."),
            ("JP", "Look for the small details in everyday life."),
            ("MX", "Keep a few new artists on repeat."),
            ("MA", "Listen to Gnawa. Learn the stories behind the music."),
            ("PT", "Find a local story to bring to dinner."),
            ("SN", "Explore the music beyond the charts."),
            ("KR", "Save a new point of view for later.")
        ]
        for (id, note) in saved {
            guard let country = CountryRepository.country(id: id) else { continue }
            journal.visit(country)
            journal.toggleSaved(country)
            journal.saveNote(note, for: country)
        }
        for id in ["AR", "AU", "CA", "EG", "GE", "GR", "ID", "KE", "NZ", "TR"] {
            if let country = CountryRepository.country(id: id) { journal.visit(country) }
        }
    }
}

private final class SocialUIVault: SocialSessionVault, @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?
    init(owner: UUID?, mode: String) {
        guard let owner else { return }
        let identities: [SocialSession.User.Identity]? = mode == "gate-revoked"
            ? [.init(provider: "apple", identityData: .init(sub: "simulated-revocation"))] : nil
        let duration: TimeInterval = ["gate-expired", "gate-offline"].contains(mode) ? -30 : 3600
        data = try? JSONEncoder().encode(SocialSession(accessToken: "ui-test-token-never-real", refreshToken: "ui-test-refresh-never-real",
                                                     expiresAt: Date().addingTimeInterval(duration).timeIntervalSince1970,
                                                     user: .init(id: owner, email: "ui@example.test", identities: identities)))
    }
    func load() throws -> Data? { lock.lock(); defer { lock.unlock() }; return data }
    func save(_ data: Data) throws { lock.lock(); defer { lock.unlock() }; self.data = data }
    func clear() throws { lock.lock(); defer { lock.unlock() }; data = nil }
}

private final class SocialUIResponses: @unchecked Sendable {
    static let shared = SocialUIResponses()
    static let owner = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private let lock = NSLock()
    static let other = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
    private var currentOwner: UUID { mode == "gate-other" ? Self.other : Self.owner }
    private var mode = "approval"
    private var name = "Mira"
    private var pendingName: String?
    private var hasProfile = true
    private var failNextProfileLoad = false
    private var sharing = false
    private var ownerPhotoPath: String?
    private var pendingOwnerPhotoPath: String?
    private var rejectedPhoto = false
    private var automaticApprovalAt = Date.distantFuture
    private var consent: Bool?
    private var whereNextVersion = UUID()
    private var whereNextEnabled = false
    private var passports = PassportUIFixture()
    private var friendPhoto = Data()
    private var postcards = [[String: Any]]()
    private var travelRows = [String: [String: Any]]()
    private var travelPhotos = [String: [String: Any]]()
    private var travelContent = [String: String]()
    private var ranking: [String: Any]?
    private var firstRankingPull = true
    private var revision = 0
    private var quizGuess: String?
    private var checkCount = 0
    private var friendUpdateAt = Date.distantFuture
    private var retrying = false
    private var photoReadCount = 0
    private let singleOwnerPhoto = ProcessInfo.processInfo.arguments.contains("-worldniche-owner-photo-once")
    private var photo = Data()
    private let photoPath = "33333333-3333-4333-8333-333333333333/77777777-7777-4777-8777-777777777777.jpg"

    func reset(mode: String) {
        lock.lock(); defer { lock.unlock() }
        self.mode = mode
        failNextProfileLoad = ProcessInfo.processInfo.arguments.contains("-worldniche-fail-first-profile")
        whereNextVersion = UUID()
        whereNextEnabled = false
        passports = PassportUIFixture(mode: mode)
        if let visits = PassportUIFixture.visits(for: mode) { passports.ownCountries = visits.sorted() }
        passports.featured = PassportUIFixture.featured(for: mode)
        postcards = []
        travelRows = [:]
        travelPhotos = [:]
        travelContent = [:]
        ranking = nil
        firstRankingPull = true
        revision = 0
        if let seed = JournalUIFixture.seed(for: mode, startingAt: &revision) {
            for change in seed.visits { travelRows[change.id.uuidString] = Self.object(change) }
            for photo in seed.photos { travelPhotos[photo["id"] as? String ?? ""] = photo }
            travelContent = seed.content
            ranking = seed.ranking.map(Self.object)
        }
        quizGuess = mode == "quiz" && ProcessInfo.processInfo.arguments.contains("-worldniche-completed-quiz") ? "AT" : nil
        hasProfile = !mode.hasPrefix("signup") && !["gate-new", "gate-again"].contains(mode)
        if mode == "gate-history" {
            // An account that already keeps two of the trips a replay finds.
            for (country, year, month) in [("JP", 2026, 5), ("FR", 2023, 4), ("KE", 2019, 8)] {
                let id = UUID()
                revision += 1
                let visit = TravelVisit(id: id, countryId: country, year: year, month: month)
                let payload = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(visit))) ?? [:]
                travelRows[id.uuidString] = ["id": id.uuidString, "revision": revision, "operation": UUID().uuidString,
                                             "deleted": false, "payload": payload]
            }
        }
        name = hasProfile ? "Mira" : "Explorer"
        pendingName = nil; consent = hasProfile ? (mode != "manual" && mode != "existing-private") : nil
        sharing = mode == "quiz"; ownerPhotoPath = nil; pendingOwnerPhotoPath = nil; rejectedPhoto = false; automaticApprovalAt = .distantFuture
        checkCount = 0; friendUpdateAt = Date().addingTimeInterval(15); retrying = false
        photoReadCount = 0
        photo = Self.solidPhoto(.red)
        if mode == "marketing" || mode.hasPrefix("passports") || mode.hasPrefix("photo-cache") {
            ownerPhotoPath = "\(currentOwner.uuidString.lowercased())/88888888-8888-4888-8888-888888888888.jpg"
            sharing = mode == "marketing"
            if mode.hasPrefix("photo-cache") { friendPhoto = Self.solidPhoto(.blue) }
            else if !singleOwnerPhoto { photo = Self.portrait("IntroAvatarB") }
            if mode.hasPrefix("passports") { friendPhoto = Self.portrait("IntroAvatarA") }
        }
    }

    private static func object(_ value: some Encodable) -> [String: Any] {
        ((try? JSONSerialization.jsonObject(with: JSONEncoder().encode(value))) as? [String: Any]) ?? [:]
    }

    private static func solidPhoto(_ color: UIColor) -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 44, height: 44)).image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 44, height: 44))
        }.jpegData(compressionQuality: 0.9) ?? Data()
    }

    private static func portrait(_ name: String) -> Data {
        let avatar = UIImage(named: name)!
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 512, height: 512), format: format).image { context in
            UIColor(red: 0.86, green: 0.90, blue: 0.82, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 512, height: 512))
            avatar.draw(in: CGRect(x: 0, y: 0, width: 512, height: 512))
        }.jpegData(compressionQuality: 0.9)!
        precondition(AvatarPhotoReference.isValidJPEG(photo))
        return photo
    }

    func response(_ request: URLRequest) -> (Int, Data, TimeInterval) {
        lock.lock(); defer { lock.unlock() }
        guard request.url?.host == "social-ui.example.test" else { return (404, Data(), 0) }
        if request.url?.path == "/rest/v1/rpc/set_quiz_reminder" { return (200, Data("null".utf8), 0) }
        if mode == "gate-offline" { return (503, Data(), 0) }
        if request.url?.path == "/auth/v1/token" {
            if mode == "gate-failure" || mode == "gate-expired" { return (401, Data(), 0) }
            let response: [String: Any] = ["access_token": "ui-test-token-never-real", "refresh_token": "ui-test-refresh-never-real",
                                           "expires_in": 3600, "user": ["id": currentOwner.uuidString]]
            return (200, try! JSONSerialization.data(withJSONObject: response), 0)
        }
        guard request.value(forHTTPHeaderField: "Authorization") == "Bearer ui-test-token-never-real" else {
            return (401, Data("{}".utf8), 0)
        }
        let data = Self.payload(request)
        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let value: Any
        var delay: TimeInterval = 0
        switch request.url?.path {
        case "/functions/v1/where-next" where ["where-next", "where-next-visits", "where-next-ranked"].contains(mode):
            guard body["owner"] as? String == currentOwner.uuidString else { return (403, Data(), 0) }
            let action = body["action"] as? String
            switch action {
            case "enable", "refresh":
                guard body["version"] as? String == whereNextVersion.uuidString else { return (409, Data(), 0) }
                if action == "enable" {
                    whereNextVersion = UUID()
                    whereNextEnabled = true
                }
            case "disable":
                whereNextVersion = UUID()
                whereNextEnabled = false
            case "status": break
            default: return (400, Data(), 0)
            }
            var reply: [String: Any] = ["owner": currentOwner.uuidString, "version": whereNextVersion.uuidString,
                                        "enabled": whereNextEnabled]
            if action == "refresh" {
                guard whereNextEnabled, let profile = body["profile"] as? [String: Any] else { return (409, Data(), 0) }
                let excluded = Set(profile["visited"] as? [String] ?? []).union(profile["passes"] as? [String] ?? [])
                guard let ranking = profile["ranking"] as? [String] else { return (400, Data(), 0) }
                if mode == "where-next-ranked" {
                    guard profile["answers"] as? [String] == ["linger", "wander", "quiet", "streets"],
                          profile["interests"] as? [String] == ["Food", "History"],
                          profile["budget"] as? Int == 2,
                          profile["visited"] as? [String] == ["BR", "FR", "JP", "MA", "NZ", "US"],
                          Set(ranking).isSuperset(of: ["JP", "FR"]) else { return (400, Data(), 0) }
                }
                let picks = ranking.first == "JP"
                    ? ["KR", "PT", "GE", "VN", "CO", "AT", "SI", "CR"]
                    : ["SI", "PT", "GE", "VN", "CO", "AT", "KR", "CR"]
                reply["countries"] = picks.filter { !excluded.contains($0) }
                reply["expiresAt"] = Int(Date().timeIntervalSince1970) + 3600
            }
            value = reply
        case "/auth/v1/logout": value = [:] as [String: String]
        case "/functions/v1/delete-account": value = ["deleted": true]
        case "/rest/v1/rpc/review_signals": value = [:] as [String: String]
        case "/rest/v1/rpc/country_ratings", "/rest/v1/rpc/rate_country":
            // An earlier service has neither function.
            if mode == "ratings-missing" { return (404, Data(#"{"code":"PGRST202"}"#.utf8), 0) }
            guard body["p_owner"] as? String == currentOwner.uuidString else { return (403, Data(), 0) }
            value = body["p_country"] is String ? ["ok": true] : JournalUIFixture.averages
        case "/rest/v1/rpc/profile_stamps", "/rest/v1/rpc/set_profile_stamps":
            if mode == "passports-old" { return (404, Data(), 0) }
            if mode == "passports-offline" { return (503, Data(), 0) }
            guard body["p_owner"] as? String == currentOwner.uuidString else { return (403, Data(), 0) }
            if let ids = body["p_countries"] as? [String] {
                guard ids.count <= 2, Set(ids).count == ids.count,
                      Set(ids).isSubset(of: Set(passports.ownCountries).union(travelRows.values.compactMap {
                          ($0["payload"] as? [String: Any])?["countryId"] as? String
                      })) else { return (400, Data(), 0) }
                passports.featured = ids
            }
            value = ["featured": passports.featured]
        case "/rest/v1/rpc/friend_passports", "/rest/v1/rpc/share_passport_visit",
             "/rest/v1/rpc/revoke_passport_visit", "/rest/v1/rpc/supports_private_reading":
            if mode == "passports-old" { return (404, Data(), 0) }
            if mode == "passports-offline" { return (503, Data(), 0) }
            if request.url?.lastPathComponent == "supports_private_reading" { value = true }
            else { value = passports.respond(to: request.url?.lastPathComponent ?? "", body: body) }
        case "/rest/v1/rpc/send_postcard":
            var card: [String: Any] = ["id": UUID().uuidString, "name": "Jun", "sent": true,
                                       "shared_at": Date().timeIntervalSince1970]
            card["country_id"] = body["p_country"]
            card["styles"] = body["p_styles"]
            card["year"] = body["p_year"]
            postcards.append(card)
            value = ["ok": true]
        case "/rest/v1/rpc/friend_postcards":
            value = postcards
        case "/rest/v1/rpc/revoke_postcard":
            postcards.removeAll { $0["id"] as? String == body["p_card"] as? String }
            value = ["ok": true]
        case "/rest/v1/rpc/preview_invite" where mode == "passports":
            value = ["status": "available", "display_name": "Jun", "avatar": "wave", "shares_passport": true] as [String: Any]
        case "/rest/v1/rpc/connect_friend" where mode == "passports":
            guard body["p_owner"] as? String == currentOwner.uuidString else { return (403, Data(), 0) }
            value = ["status": "accepted", "friend_id": "33333333-3333-4333-8333-333333333333"]
        case "/rest/v1/rpc/create_passport_invite":
            value = ["token": String(repeating: "a", count: 64), "expires_at": "2030-01-01T00:00:00Z"]
        case "/rest/v1/rpc/ensure_private_account": value = currentOwner.uuidString
        case "/rest/v1/rpc/get_my_profile":
            if failNextProfileLoad {
                failNextProfileLoad = false
                return (503, Data(), 0)
            }
            if mode == "ranking-cache" { delay = 8 }
            if consent == true, Date() >= automaticApprovalAt {
                if let pendingName { name = pendingName }
                pendingName = nil; ownerPhotoPath = pendingOwnerPhotoPath ?? ownerPhotoPath
                pendingOwnerPhotoPath = nil; retrying = false; automaticApprovalAt = .distantFuture
            }
            value = hasProfile ? profile() : NSNull()
        case "/rest/v1/rpc/submit_quiz":
            quizGuess = quizGuess ?? body["p_choice"] as? String
            value = ["day": "2026-11-25", "choice": quizGuess ?? "", "correct": quizGuess == "AT"] as [String: Any]
        case "/rest/v1/rpc/quiz_standings":
            var attempts: [[String: Any]] = [
                ["day": "2026-11-24", "choice": "TO", "correct": true]]
            if let quizGuess { attempts.append(["day": "2026-11-25", "choice": quizGuess, "correct": quizGuess == "AT"]) }
            let board: [[String: Any]] = [
                ["id": currentOwner.uuidString, "name": "You", "score": quizGuess == "AT" ? 2 : 1],
                ["id": "33333333-3333-3333-3333-333333333333", "name": "Jun", "score": 1]]
            value = ["attempts": mode == "quiz" ? attempts : [], "board": mode == "quiz" ? board : []]
        case "/rest/v1/rpc/list_friends":
            if mode.hasPrefix("passports") {
                value = PassportUIFixture.profiles(photo: photoPath, mode: mode)
                break
            }
            let updated = mode == "friend" && Date() >= friendUpdateAt
            var friend: [String: Any] = ["id": "33333333-3333-4333-8333-333333333333", "display_name": updated ? "Jun Updated" : "Jun",
                                         "avatar": updated ? "leaf" : "wave", "share_exploration": mode == "quiz", "country_ids": [], "explored_count": 0]
            if mode == "photo" || mode.hasPrefix("photo-cache") { friend["avatar_path"] = photoPath }
            if mode == "marketing" {
                friend["share_exploration"] = true
                friend["country_ids"] = ["MA"]
                friend["explored_count"] = 1
            }
            value = mode.hasPrefix("signup") || ["gate-new", "gate-again"].contains(mode) ? [] : [friend]
        case let path? where mode == "photo-cache-resume" && path.hasPrefix("/storage/v1/object/authenticated/profile-photos/"):
            // Profile and friendship metadata still load, but neither image can be downloaded.
            return (503, Data("{}".utf8), 0)
        case "/storage/v1/object/authenticated/profile-photos/\(PassportUIFixture.linaPhoto)":
            return (200, Self.portrait("ProfilePenguin"), 0)
        case "/storage/v1/object/authenticated/profile-photos/\(PassportUIFixture.samPhoto)":
            return (200, Self.portrait("ProfileBear"), 0)
        case "/storage/v1/object/authenticated/profile-photos/\(PassportUIFixture.noorPhoto)":
            return (200, Self.portrait("ProfileFox"), 0)
        case "/storage/v1/object/authenticated/profile-photos/\(photoPath)":
            if mode.hasPrefix("passports") || mode == "photo-cache" { return (200, friendPhoto, 0) }
            photoReadCount += 1
            return photoReadCount <= 2 ? (503, Data("{}".utf8), 0) : (200, photo, 0)
        case "/rest/v1/rpc/update_my_profile":
            hasProfile = true
            sharing = body["p_share_exploration"] as? Bool ?? sharing
            if let submitted = body["p_display_name"] as? String, submitted != name { pendingName = submitted }
            value = profile()
        case "/rest/v1/rpc/set_profile_avatar":
            pendingOwnerPhotoPath = body["p_path"] as? String
            if pendingOwnerPhotoPath == nil { ownerPhotoPath = nil }
            value = profile()
        case let path? where path.hasPrefix("/storage/v1/object/profile-photos"):
            if mode == "passports-shelf", request.httpMethod == "POST", AvatarPhotoReference.isValidJPEG(data) {
                photo = data
            }
            if mode == "signup-photo-failure", request.httpMethod == "POST", !rejectedPhoto {
                rejectedPhoto = true
                return (429, Data(#"{"code":"PT429"}"#.utf8), 0)
            }
            value = ["ok": true]
        case let path? where path.hasPrefix("/storage/v1/object/authenticated/profile-photos/"):
            // Serve the red JPEG once. On tab returns only the retained photo can be visible.
            if singleOwnerPhoto, let ownerPhotoPath, path == "/storage/v1/object/authenticated/profile-photos/\(ownerPhotoPath)" {
                photoReadCount += 1
                if photoReadCount > 1 { return (503, Data("{}".utf8), 0) }
            }
            return (200, photo, 0)
        case "/rest/v1/rpc/set_profile_check_consent":
            consent = body["p_enabled"] as? Bool
            value = profile()
        case "/functions/v1/moderate-profile":
            guard consent == true else { return (403, Data("{}".utf8), 0) }
            checkCount += 1
            if mode == "retry", checkCount == 1 {
                retrying = true
                automaticApprovalAt = Date().addingTimeInterval(8)
                return (503, Data("{}".utf8), 1)
            }
            if let pendingName { name = pendingName }
            pendingName = nil; ownerPhotoPath = pendingOwnerPhotoPath ?? ownerPhotoPath
            pendingOwnerPhotoPath = nil; retrying = false
            value = profile()
            delay = 5
        case "/rest/v1/rpc/travel_photos":
            let action = body["p_action"] as? String
            let id = body["p_id"] as? String ?? ""
            if action == "upload" || action == "remove" {
                revision += 1
                let row: [String: Any] = [
                    "id": id, "visit_id": body["p_visit"] as? String ?? "",
                    "deleted": action == "remove", "revision": revision,
                    "created_at": body["p_created"] as? Double ?? 0
                ]
                travelPhotos[id] = row
                travelContent[id] = body["p_content"] as? String
            }
            let since = body["p_since"] as? Int ?? 0
            let rows = travelPhotos.values.filter { ($0["revision"] as? Int ?? 0) > since }
                .sorted { ($0["revision"] as? Int ?? 0) < ($1["revision"] as? Int ?? 0) }
            let matching = travelPhotos[id].map { [$0] } ?? []
            var page: [String: Any] = ["owner": currentOwner.uuidString, "records": action == "list" ? rows : matching, "more": false]
            if action == "fetch" { page["content"] = travelContent[id] }
            value = page
        case "/rest/v1/rpc/sync_travel_visits":
            if mode == "legacy-travel" { return (404, Data(#"{"code":"PGRST202"}"#.utf8), 0.5) }
            if mode.hasPrefix("ranking") { return rankingPage(body) }
            var receipts = [[String: Any]]()
            for var row in body["p_changes"] as? [[String: Any]] ?? [] {
                guard let key = row["id"] as? String else { continue }
                revision += 1
                row["revision"] = revision
                // Another device saved first. Accept the user's next write after review.
                if mode == "travel-conflict", travelRows[key] == nil, var visit = row["payload"] as? [String: Any] {
                    visit["city"] = "Osaka"
                    visit["memory"] = "We met the artist by the river."
                    row["payload"] = visit
                    row["operation"] = UUID().uuidString
                }
                travelRows[key] = row
                receipts.append(row)
            }
            if var order = body["p_ranking"] as? [String: Any] {
                order["revision"] = ((order["revision"] as? Int) ?? 0) + 1
                ranking = order
            }
            let since = body["p_since"] as? Int ?? 0
            if var order = ranking, let ids = order["ids"] as? [String],
               receipts.contains(where: { $0["deleted"] as? Bool == true }) {
                let live = Set(travelRows.values.compactMap { ($0["payload"] as? [String: Any])?["countryId"] as? String })
                let retained = ids.filter(live.contains)
                if retained != ids {
                    order["ids"] = retained
                    if body["p_ranking"] == nil {
                        order["revision"] = ((order["revision"] as? Int) ?? 0) + 1
                        order["operation"] = UUID().uuidString
                    }
                    ranking = order
                }
            }
            let rows = travelRows.values.filter { ($0["revision"] as? Int ?? 0) > since }
                .sorted { ($0["revision"] as? Int ?? 0) < ($1["revision"] as? Int ?? 0) }
            var page: [String: Any] = ["owner": currentOwner.uuidString, "receipts": receipts, "rows": rows, "more": false]
            page["ranking"] = ranking
            value = page
        case "/rest/v1/rpc/sync_journal": value = ["entries": []] as [String: Any]
        case "/rest/v1/rpc/sync_explorations": value = ["country_ids": [], "count": 0] as [String: Any]
        default: return (404, Data("{}".utf8), 0)
        }
        return (200, (try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])) ?? Data("{}".utf8), delay)
    }

    // A synthetic server independent of the device's UserDefaults and travel
    // directory. Only the first launch seeds it. A clean workspace must pull
    // the actual acknowledged edits, including operation and revision.
    private func rankingPage(_ body: [String: Any]) -> (Int, Data, TimeInterval) {
        guard body["p_owner"] as? String == currentOwner.uuidString,
              let since = body["p_since"] as? Int64,
              let changes = body["p_changes"] as? [[String: Any]] else { return (403, Data(), 0) }
        let server = URL.temporaryDirectory.appending(path: "WorldNiche-Ranking-Server.json")
        let first = firstRankingPull
        firstRankingPull = false
        do {
            var page: VisitPage
            if first && mode == "ranking" {
                let visits = [
                    TravelVisit(countryId: "JP", year: 2025, month: 5, rating: 5, styles: ["Food"], city: "Kyoto"),
                    TravelVisit(countryId: "FR", year: 2024, month: 9, rating: 5, styles: ["Art"], city: "Lyon"),
                    TravelVisit(countryId: "MA", year: 2023, month: 3, rating: 4, styles: ["Music"], city: "Essaouira")
                ]
                let rows = visits.enumerated().map { index, visit in
                    VisitChange(id: visit.id, revision: Int64(index + 1), operation: UUID(), deleted: false, payload: visit)
                }
                page = VisitPage(owner: Self.owner, rows: rows, receipts: [], more: false,
                                 ranking: CountryRanking(revision: 1, operation: UUID(), ids: ["JP", "FR"]))
                try JSONEncoder().encode(page).write(to: server, options: .atomic)
            } else {
                page = try JSONDecoder().decode(VisitPage.self, from: Data(contentsOf: server))
            }
            // Stars live on visits, so a new order arrives with changed visits.
            var receipts = [VisitChange](), rows = page.rows
            for var edit in try JSONDecoder().decode([VisitChange].self, from: JSONSerialization.data(withJSONObject: changes)) {
                guard let index = rows.firstIndex(where: { $0.id == edit.id }),
                      rows[index].revision == edit.revision else { return (400, Data(), 0) }
                edit.revision = (rows.map(\.revision).max() ?? 0) + 1
                rows[index] = edit
                receipts.append(edit)
            }
            if !receipts.isEmpty {
                page = VisitPage(owner: page.owner, rows: rows, receipts: [], more: false, ranking: page.ranking)
                try JSONEncoder().encode(page).write(to: server, options: .atomic)
            }
            if let order = body["p_ranking"] as? [String: Any] {
                var edit = try JSONDecoder().decode(CountryRanking.self, from: JSONSerialization.data(withJSONObject: order))
                guard edit.validOrder, Set(edit.ids).isSubset(of: page.rows.compactMap { $0.payload?.countryId })
                else { return (400, Data(), 0) }
                if edit.revision == page.ranking?.revision {
                    edit.revision += 1
                    page.ranking = edit
                    try JSONEncoder().encode(page).write(to: server, options: .atomic)
                }
            }
            let response = VisitPage(owner: page.owner, rows: page.rows.filter { $0.revision > since }.sorted { $0.revision < $1.revision },
                                     receipts: receipts, more: false, ranking: page.ranking)
            return (200, try JSONEncoder().encode(response), first && mode == "ranking-cache" ? 12 : 0)
        } catch { return (500, Data(), 0) }
    }

    private func profile() -> [String: Any] {
        var value: [String: Any] = ["id": currentOwner.uuidString, "display_name": name, "avatar": "globe",
                                    "share_exploration": sharing, "profile_check_consent_recorded": consent != nil,
                                    "automatic_profile_checks_enabled": consent == true]
        if let ownerPhotoPath {
            value["avatar_path"] = ownerPhotoPath
        }
        if let pendingOwnerPhotoPath {
            value["pending_avatar_path"] = pendingOwnerPhotoPath
            value["photo_moderation_status"] = "pending"
            value["photo_check_state"] = consent == true ? "queued" : "review"
        }
        if let pendingName {
            value["pending_display_name"] = pendingName
            value["name_moderation_status"] = "pending"
            value["name_check_state"] = consent != true ? "review" : retrying ? "retry" : "queued"
        }
        return value
    }

    private static func payload(_ request: URLRequest) -> Data {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var bytes = [UInt8](repeating: 0, count: 2048)
            while stream.hasBytesAvailable {
                let read = stream.read(&bytes, maxLength: bytes.count)
                guard read > 0 else { break }
                data.append(bytes, count: read)
            }
        }
        return data
    }
}

private final class SocialUIProtocol: URLProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let (status, data, delay) = SocialUIResponses.shared.response(request)
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [self] in
            lock.lock(); let cancelled = stopped; lock.unlock()
            guard !cancelled, let url = request.url,
                  let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                                 headerFields: ["Content-Type": "application/json"]) else { return }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading() { lock.lock(); defer { lock.unlock() }; stopped = true }
}
#endif
