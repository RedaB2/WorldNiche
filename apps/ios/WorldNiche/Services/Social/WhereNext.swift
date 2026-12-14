import CryptoKit
import Foundation
import Observation

/// An allowlist, never an encoded visit. Stable sorting keeps private edits,
/// dates, source order and session changes out of both the request and its digest.
private struct WhereNextProfile: Encodable {
    struct Summary: Encodable {
        let country: String
        let repeated: Bool
        let rating: Int?
        let styles: [String]
    }

    let answers: [String]?
    let interests: [String]
    let budget: Int?
    let likes: [String]
    let passes: [String]
    let visited: [String]
    let visits: [Summary]
    let ranking: [String]

    private static let catalog = Set(CountryRepository.countries.map(\.id))
    var eligible: Set<String> { Self.catalog.subtracting(visited).subtracting(passes) }

    @MainActor init?(_ travel: TravelStore) {
        guard travel.canAddSelectedCountries,
              let preferences = SuggestionPreferences.read(travel.suggestionSettings) else { return nil }
        answers = preferences.answers?.map(\.rawValue)
        interests = preferences.interests.map(\.rawValue).sorted()
        budget = preferences.budget

        let groups = Dictionary(grouping: travel.visits, by: \.countryId)
        visited = groups.keys.sorted()
        let feedback = preferences.feedback.filter { Self.catalog.contains($0.key) && groups[$0.key] == nil }
        likes = Array(feedback.filter(\.value).keys.sorted().prefix(12))
        passes = feedback.filter { !$0.value }.keys.sorted()
        // Preserve every explicit position, including changes in the middle.
        // Only the more detailed visit summaries are sampled.
        ranking = travel.rankedCountryIDs
        let favorites = Array(ranking.prefix(min(3, (ranking.count + 1) / 2)))
        let bottom = Array(ranking.reversed().prefix(min(3, ranking.count / 2)))
        let remaining = Set(visited).subtracting(favorites).subtracting(bottom)
        let repeats = remaining.filter { (groups[$0]?.count ?? 0) > 1 }
        let priority = favorites + bottom + repeats.sorted() + remaining.subtracting(repeats).sorted()
        visits = priority.prefix(12).map { country in
            let trips = groups[country] ?? []
            let ratings = trips.compactMap(\.rating)
            let mean = ratings.isEmpty ? nil : Int((Double(ratings.reduce(0, +)) / Double(ratings.count)).rounded())
            let styles = trips.flatMap(\.styles).compactMap(TravelStyle.init(rawValue:))
            return Summary(country: country, repeated: trips.count > 1, rating: mean,
                           styles: Set(styles.map(\.rawValue)).sorted())
        }
        guard !eligible.isEmpty, answers != nil || !interests.isEmpty || !likes.isEmpty ||
                !passes.isEmpty || !visits.isEmpty || budget != nil else { return nil }
    }

    var digest: Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)).map { Data(SHA256.hash(data: $0)) }
    }

    func accepts(_ ids: [String], expiresAt: Int) -> Bool {
        let now = Date().timeIntervalSince1970
        return (1...8).contains(ids.count) && Set(ids).count == ids.count &&
            Set(ids).isSubset(of: eligible) && Double(expiresAt) > now &&
            Double(expiresAt) <= now + 7 * 86400 + 300
    }
}

private struct WhereNextRequest: Encodable {
    enum Action: String, Encodable { case status, enable, disable, refresh }
    let owner: UUID
    let action: Action
    var version: UUID?
    var profile: WhereNextProfile?

    struct Result: Decodable {
        let owner: UUID
        let version: UUID
        let enabled: Bool
        let countries: [String]?
        let expiresAt: Int?
    }

    func send(_ api: SocialAPI) async throws -> Result {
        let data = try await api.whereNext(owner: owner, request: JSONEncoder().encode(self))
        try Task.checkCancellation()
        guard data.count <= 1024, let result = try? JSONDecoder().decode(Result.self, from: data),
              result.owner == owner else { throw SocialError.invalidResponse }
        return result
    }
}

enum WhereNextWork: Equatable {
    case enable(UUID)
    case revoke(UUID)
    case check(UUID, version: UUID, digest: Data?)
}

@MainActor @Observable
final class WhereNextSession {
    var debounce: Duration = .seconds(2)
    var running: WhereNextWork?
    var notice: (workspace: UUID, message: String)?
}

extension SocialStore {
    private var whereNextOwner: UUID? {
        guard let activeOwner, activeOwner == travel.owner, travel.isAvailable else { return nil }
        return activeOwner
    }

    var whereNextAIEnabled: Bool {
        whereNextOwner != nil && (travel.whereNextAccount?.version != nil ||
            whereNextSession.running == .enable(travel.workspaceID))
    }

    /// Offer the one-time permission on a normal spin as soon as there's
    /// something to personalize. A ranking is always a subset of visits.
    var shouldOfferPersonalPicks: Bool {
        guard whereNextOwner != nil, travel.canAddSelectedCountries, !whereNextAIEnabled,
              travel.whereNextAccount == nil, !travel.skipsWhereNextPrompt else { return false }
        if !travel.visits.isEmpty { return true }
        guard let style = SuggestionPreferences.read(travel.suggestionSettings) else { return false }
        return style.answers != nil || !style.interests.isEmpty || style.budget != nil || !style.feedback.isEmpty
    }

    func declinePersonalPicks(workspace: UUID) {
        guard whereNextOwner != nil, workspace == travel.workspaceID, !whereNextAIEnabled,
              travel.whereNextAccount == nil, !travel.skipsWhereNextPrompt else { return }
        travel.setSuggestionSettings(travel.suggestionSettings, skipPrompt: true)
    }

    var whereNextAIIDs: [String] {
        guard whereNextOwner != nil, let account = travel.whereNextAccount, account.version != nil,
              let cache = account.cache, let profile = WhereNextProfile(travel),
              cache.digest == profile.digest, profile.accepts(cache.countries, expiresAt: cache.expiresAt)
        else { return [] }
        return cache.countries
    }

    // A consent check with a valid cache and a withdrawal never block a spin.
    var isGeneratingWhereNext: Bool {
        guard whereNextOwner != nil else { return false }
        switch whereNextSession.running {
        case .enable(let workspace):
            return workspace == travel.workspaceID
        case .check(let workspace, let version, .some):
            return workspace == travel.workspaceID && version == travel.whereNextAccount?.version && whereNextAIIDs.isEmpty
        default:
            return false
        }
    }

    var whereNextAIStatus: String? {
        guard whereNextOwner != nil, !isGeneratingWhereNext else { return nil }
        if let account = travel.whereNextAccount, account.version == nil {
            return "Personal picks will turn off across devices when you reconnect."
        }
        if !whereNextAIIDs.isEmpty { return "Your picks are ready" }
        if let notice = whereNextSession.notice, notice.workspace == travel.workspaceID { return notice.message }
        return nil
    }

    // Compare only the disclosed fields. A spin, a private note or a new photo
    // must not invalidate a shortlist or trigger a request.
    var whereNextRefreshID: WhereNextWork? {
        guard whereNextOwner != nil, let account = travel.whereNextAccount else { return nil }
        guard let version = account.version else { return .revoke(travel.workspaceID) }
        // Keep checking consent while ranking, but avoid spending a refresh on
        // an interim order. Closing the prompt changes the observed task ID.
        let digest = travel.isChoosingRanking ? nil : WhereNextProfile(travel)?.digest
        return .check(travel.workspaceID, version: version, digest: digest)
    }

    @discardableResult
    func saveWhereNext(_ preferences: SuggestionPreferences?, workspace: UUID,
                       grantAI: Bool = false) -> Bool {
        guard whereNextOwner != nil, workspace == travel.workspaceID else { return false }
        let data = preferences.flatMap { try? JSONEncoder().encode($0) }
        guard preferences == nil || SuggestionPreferences.read(data) != nil else { return false }
        if preferences == nil && whereNextAIEnabled { return queueWhereNextRevocation(settings: nil) }
        guard preferences == nil || grantAI || whereNextAIEnabled else { return false }
        let previous = whereNextRefreshID
        // A failed initial grant must be retryable on a later explicit spin.
        // The server receipt or an actual decline suppresses future prompts.
        guard travel.setSuggestionSettings(data, account: travel.whereNextAccount,
                                          skipPrompt: grantAI ? false : nil) else { return false }
        if preferences == nil { whereNextSession.notice = nil }
        if grantAI && preferences != nil && !whereNextAIEnabled {
            startWhereNext(.enable(workspace))
        } else if previous != whereNextRefreshID {
            scheduleWhereNextRefresh()
        }
        return true
    }

    /// Also available on devices that never granted consent or lost local data.
    @discardableResult
    func revokeWhereNextAI(workspace: UUID) -> Bool {
        guard whereNextOwner != nil, workspace == travel.workspaceID else { return false }
        return queueWhereNextRevocation(settings: travel.suggestionSettings)
    }

    private func queueWhereNextRevocation(settings: Data?) -> Bool {
        guard travel.setSuggestionSettings(settings, account: WhereNextAccount(version: nil)) else { return false }
        scheduleWhereNextRefresh()
        return true
    }

    func scheduleWhereNextRefresh() {
        guard let work = whereNextRefreshID else { return }
        startWhereNext(work)
    }

    private func startWhereNext(_ work: WhereNextWork) {
        guard let owner = whereNextOwner, let api, work != whereNextSession.running else { return }
        travel.whereNextTask?.cancel()
        whereNextSession.running = work
        whereNextSession.notice = nil
        let workspace = travel.workspaceID
        travel.whereNextTask = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            defer {
                if !Task.isCancelled, travel.workspaceID == workspace {
                    whereNextSession.running = nil
                    travel.whereNextTask = nil
                }
            }
            do {
                switch work {
                case .revoke:
                    let receipt = try await WhereNextRequest(owner: owner, action: .disable).send(api)
                    guard !Task.isCancelled, whereNextSession.running == work,
                          !receipt.enabled, whereNextRefreshID == work else { throw SocialError.invalidResponse }
                    travel.setSuggestionSettings(travel.suggestionSettings)
                case .enable:
                    // Never queue a grant for later. Only a fresh user gesture
                    // can ask to enable against the current server version.
                    let status = try await WhereNextRequest(owner: owner, action: .status).send(api)
                    guard !Task.isCancelled, whereNextSession.running == work,
                          whereNextOwner == owner, workspace == travel.workspaceID else { return }
                    let receipt = try await WhereNextRequest(owner: owner, action: .enable, version: status.version).send(api)
                    guard !Task.isCancelled, whereNextSession.running == work,
                          receipt.enabled, receipt.version != status.version, whereNextOwner == owner,
                          workspace == travel.workspaceID else { throw SocialError.invalidResponse }
                    guard travel.setSuggestionSettings(travel.suggestionSettings,
                                                       account: WhereNextAccount(version: receipt.version)) else {
                        throw SocialError.unavailable
                    }
                    scheduleWhereNextRefresh()
                case let .check(_, version, digest):
                    try await checkWhereNext(work, api: api, owner: owner, version: version, digest: digest)
                }
            } catch {
                guard !Task.isCancelled, workspace == travel.workspaceID, whereNextOwner == owner else { return }
                let message = work == .enable(workspace)
                    ? "Connect to turn on personal picks."
                    : "Showing the shared collection for now."
                whereNextSession.notice = (workspace, message)
            }
        }
    }

    private func checkWhereNext(_ work: WhereNextWork, api: SocialAPI, owner: UUID,
                                version: UUID, digest: Data?) async throws {
        guard !Task.isCancelled, whereNextSession.running == work, whereNextRefreshID == work else { return }
        if whereNextAIIDs.isEmpty {
            // Expired, malformed and superseded caches are unusable immediately.
            // Drop the bytes on the next active check, even without connectivity.
            if travel.whereNextAccount?.cache != nil {
                travel.setSuggestionSettings(travel.suggestionSettings, account: WhereNextAccount(version: version))
            }
            try await Task.sleep(for: whereNextSession.debounce)
        }
        guard !Task.isCancelled, whereNextSession.running == work, whereNextRefreshID == work else { return }
        let status = try await WhereNextRequest(owner: owner, action: .status).send(api)
        guard !Task.isCancelled, whereNextSession.running == work, whereNextRefreshID == work else { return }
        guard status.enabled, status.version == version else {
            travel.setSuggestionSettings(travel.suggestionSettings)
            return
        }
        guard whereNextAIIDs.isEmpty, let digest, let profile = WhereNextProfile(travel),
              profile.digest == digest else { return }
        let response = try await WhereNextRequest(owner: owner, action: .refresh, version: version, profile: profile).send(api)
        guard !Task.isCancelled, whereNextSession.running == work, whereNextRefreshID == work else { return }
        guard response.enabled, response.version == version, let ids = response.countries,
              let expiry = response.expiresAt, profile.accepts(ids, expiresAt: expiry) else {
            throw SocialError.invalidResponse
        }
        let cache = WhereNextAccount.Cache(digest: digest, countries: ids, expiresAt: expiry)
        travel.setSuggestionSettings(travel.suggestionSettings, account: WhereNextAccount(version: version, cache: cache))
    }
}
