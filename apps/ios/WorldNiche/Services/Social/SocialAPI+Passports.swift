import Foundation

/// A single deliberate grant, independent of exploration, profile preferences
/// and postcards. Recipients never get private visit IDs, notes or photos.
struct PassportStamp: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    let visitId: UUID?
    let countryId: String
    let year: Int?
    let month: Int?
    let styles: [String]

    fileprivate static func validFields(country: String, year: Int?, month: Int?, styles: [String]) -> Bool {
        CountryRepository.country(id: country)?.id == country &&
        (1...9999).contains(year ?? 1) && (1...12).contains(month ?? 1) && (month == nil || year != nil) &&
        Set(styles).count == styles.count && styles.allSatisfy { TravelStyle(rawValue: $0) != nil }
    }

    fileprivate static func sorted(_ stamps: [Self], sent: Bool) throws -> [Self] {
        guard Set(stamps.map(\.id)).count == stamps.count, stamps.allSatisfy({ stamp in
            (stamp.visitId != nil) == sent &&
            validFields(country: stamp.countryId, year: stamp.year, month: stamp.month, styles: stamp.styles)
        }) else { throw SocialError.invalidResponse }
        // No share or creation time can turn an undated trip into a recent one.
        return stamps.sorted {
            ($0.year ?? 0, $0.month ?? 0, $0.id.uuidString) > ($1.year ?? 0, $1.month ?? 0, $1.id.uuidString)
        }
    }
}

/// One entry per synced country and a number for reading progress. Neither
/// visit details nor the list of countries read belongs in this response.
struct ConnectedPassport: Decodable, Hashable, Sendable {
    let countries: [String]
    let exploredCount: Int
    let featured: [String]?

    fileprivate var valid: Bool {
        (0...CountryRepository.countries.count).contains(exploredCount)
            && Set(countries).count == countries.count
            && countries.allSatisfy { CountryRepository.country(id: $0)?.id == $0 }
    }
}

struct FriendPassport: Identifiable, Hashable, Sendable {
    fileprivate let owner: UUID
    let friendId: UUID
    let version: UUID
    let received: [PassportStamp]
    let sent: [PassportStamp]
    let mine: ConnectedPassport?
    let theirs: ConnectedPassport?

    var id: UUID { friendId }

    var featuredStamps: [Country] {
        guard let theirs, let ids = theirs.featured, ids.count <= 2,
              Set(ids).count == ids.count, Set(ids).isSubset(of: theirs.countries) else { return [] }
        return ids.compactMap { CountryRepository.country(id: $0) }
    }
}

extension SocialAPI {
    private struct Shelf: Decodable, Sendable { let featured: [String] }

    func profileStamps(owner: UUID, saving ids: [String]? = nil) async throws -> [String] {
        guard currentUserID() == owner else { throw SocialError.signInRequired }
        var body: [String: Any] = ["p_owner": owner.uuidString]
        if let ids { body["p_countries"] = ids }
        let result: Shelf = try await rpc(ids == nil ? "profile_stamps" : "set_profile_stamps", body: body)
        let codes = result.featured
        guard codes.count <= 2, Set(codes).count == codes.count, ids == nil || ids == codes,
              codes.allSatisfy({ CountryRepository.country(id: $0)?.id == $0 }) else {
            throw SocialError.invalidResponse
        }
        return codes
    }

    private struct PassportPage: Decodable, Sendable {
        struct Pair: Decodable, Sendable {
            let friendId: UUID
            let version: UUID
            let received: [PassportStamp]
            let sent: [PassportStamp]
            let mine: ConnectedPassport?
            let theirs: ConnectedPassport?
        }
        let passports: [Pair]
        let more: Bool
    }

    private struct PassportReceipt: Decodable, Sendable { let ok: Bool }

    func friendPassports(owner: UUID) async throws -> [FriendPassport] {
        var result = [FriendPassport]()
        while true {
            guard currentUserID() == owner else { throw SocialError.signInRequired }
            var body = ["p_owner": owner.uuidString]
            if let last = result.last { body["p_after"] = last.friendId.uuidString }
            let page: PassportPage = try await rpc("friend_passports", body: body)
            for pair in page.passports {
                guard pair.friendId != owner, pair.friendId.uuidString > (result.last?.friendId.uuidString ?? ""),
                      (pair.mine == nil && pair.theirs == nil)
                        || (pair.mine?.valid == true && pair.theirs?.valid == true
                            && pair.received.isEmpty && pair.sent.isEmpty) else {
                    throw SocialError.invalidResponse
                }
                result.append(FriendPassport(owner: owner, friendId: pair.friendId, version: pair.version,
                                             received: try PassportStamp.sorted(pair.received, sent: false),
                                             sent: try PassportStamp.sorted(pair.sent, sent: true),
                                             mine: pair.mine, theirs: pair.theirs))
            }
            if !page.more { return result }
            guard !page.passports.isEmpty else { throw SocialError.invalidResponse }
        }
    }

    func shareStamp(owner: UUID, passport: FriendPassport, visit: TravelVisit, year: Int?, month: Int?,
                    styles: [String]) async throws {
        guard currentUserID() == owner, passport.owner == owner else { throw SocialError.signInRequired }
        guard passport.mine == nil, PassportStamp.validFields(country: visit.countryId, year: year, month: month, styles: styles),
              year == nil || year == visit.year, month == nil || month == visit.month,
              Set(styles).isSubset(of: visit.styles),
              !passport.sent.contains(where: { $0.visitId == visit.id }) else { throw SocialError.rejected }
        // The version belongs to the previewed friendship. Never retry a stale grant with a fresh version.
        let result: PassportReceipt = try await rpc("share_passport_visit", body: [
            "p_owner": owner.uuidString, "p_friend": passport.friendId.uuidString, "p_version": passport.version.uuidString,
            "p_visit": visit.id.uuidString, "p_country": visit.countryId, "p_year": year as Any? ?? NSNull(),
            "p_month": month as Any? ?? NSNull(), "p_styles": styles
        ])
        guard result.ok else { throw SocialError.rejected }
    }

    func revokeStamp(owner: UUID, id: UUID) async throws {
        guard currentUserID() == owner else { throw SocialError.signInRequired }
        let result: PassportReceipt = try await rpc("revoke_passport_visit", body: [
            "p_owner": owner.uuidString, "p_stamp": id.uuidString
        ])
        guard result.ok else { throw SocialError.rejected }
    }
}
