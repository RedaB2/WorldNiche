import Foundation
import Observation

struct VisitChange: Codable, Sendable, Equatable {
    let id: UUID
    var revision: Int64
    let operation: UUID
    let deleted: Bool
    let payload: TravelVisit?

    var validContents: Bool {
        if let payload { return !deleted && payload.id == id && payload.isValid(asOf: .distantFuture) }
        return deleted
    }
}

struct CountryRanking: Codable, Sendable, Equatable {
    var revision: Int64
    let operation: UUID
    let ids: [String]

    var validOrder: Bool {
        Self.valid(ids)
    }

    static func valid(_ ids: [String]) -> Bool {
        Set(ids).count == ids.count && ids.allSatisfy { CountryRepository.country(id: $0)?.id == $0 }
    }
}

struct VisitPage: Codable, Sendable {
    let owner: UUID
    let rows: [VisitChange]
    let receipts: [VisitChange]
    let more: Bool
    var ranking: CountryRanking?
}

protocol TravelSyncing: Sendable {
    func syncVisits(owner: UUID, since: Int64, changes: [VisitChange], ranking: CountryRanking?) async throws -> VisitPage
}

/// Local only. A missing consent version means withdrawal is awaiting acknowledgement.
/// Keep the cache in the same protected, per-account file as the preferences.
struct WhereNextAccount: Codable, Sendable {
    struct Cache: Codable, Sendable {
        let digest: Data
        let countries: [String]
        let expiresAt: Int
    }

    let version: UUID?
    var cache: Cache?
}

/// The visible log, pending changes, conflicts and pull cursor commit together.
/// A tombstone has no itinerary or memory. Exploration and bookmarks never enter this file.
private struct TravelLog: Codable {
    let owner: UUID?
    var records: [UUID: VisitChange] = [:]
    var pending: [UUID: Set<UUID>] = [:]
    var drafts: [UUID: TravelVisit] = [:]
    var cursor: Int64 = 0
    var moreToPull: Bool?
    var lastSyncedAt: Date?
    var suggestionSettings: Data?
    var whereNextAccount: WhereNextAccount?
    // Local to this account. A dismissed offer never creates a server grant.
    var skipsWhereNextPrompt: Bool?
    var ranking: CountryRanking?
    var pendingRanking: Set<UUID> = []
    var rankingDraft: [String]?
    var importedGuestVisits: Bool?
    // Optional like every later addition, so an older file still opens.
    var unsentStars: [String: UnsentStars]?
    var hasSharedStars: Bool?

    // An unreadable file must never be mistaken for an empty log or a
    // partially lost queue. Validate before presenting or writing over it.
    var isConsistent: Bool {
        guard cursor >= 0, owner != nil || (pending.isEmpty && pendingRanking.isEmpty),
              ranking?.validOrder != false, (ranking?.revision ?? 0) >= 0,
              rankingDraft.map(CountryRanking.valid) != false,
              unsentStars?.values.allSatisfy({ (1...5).contains($0.stars ?? 1) }) != false,
              pendingRanking.isEmpty || ranking.map({ pendingRanking.contains($0.operation) }) == true,
              records.allSatisfy({ $0.key == $0.value.id && $0.value.revision >= 0 && $0.value.validContents }),
              drafts.allSatisfy({ $0.key == $0.value.id && records[$0.key] != nil && $0.value.isValid(asOf: .distantFuture) })
        else { return false }
        for (id, operations) in pending {
            guard let row = records[id], operations.contains(row.operation) else { return false }
        }
        return true
    }

    mutating func rank(_ ids: [String]) {
        let op = UUID()
        ranking = CountryRanking(revision: ranking?.revision ?? 0, operation: op, ids: ids)
        if owner != nil { pendingRanking.insert(op) }
    }

    mutating func reconcileRanking(_ remote: CountryRanking) throws {
        guard remote.revision > 0, remote.validOrder, remote.revision >= (ranking?.revision ?? 0) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        if let local = ranking, remote.revision == local.revision {
            guard !pendingRanking.isEmpty || local == remote else { throw CocoaError(.fileReadCorruptFile) }
            return
        }
        if !pendingRanking.isEmpty, let local = ranking {
            if local.operation != remote.operation, pendingRanking.contains(remote.operation) {
                // An earlier edit from this device landed while the user kept
                // ranking. Advance its base and send the latest order next.
                ranking?.revision = remote.revision
                return
            }
            if local.operation == remote.operation {
                // The server can remove deleted countries, never reorder an
                // acknowledged operation or add an unrequested country.
                let kept = Set(remote.ids)
                guard local.ids.filter(kept.contains) == remote.ids else { throw CocoaError(.fileReadCorruptFile) }
            }
            if local.ids != remote.ids { rankingDraft = local.ids }
        }
        ranking = remote
        pendingRanking = []
    }

    mutating func write(_ id: UUID, value: TravelVisit?) {
        let op = UUID()
        records[id] = VisitChange(id: id, revision: records[id]?.revision ?? 0,
                                  operation: op, deleted: value == nil, payload: value)
        // Retain earlier operation IDs until acknowledged. If a response is lost
        // and the same phone edits again, its earlier write is not a conflict.
        if owner != nil { pending[id, default: []].insert(op) }
    }

    func visits(to country: String) -> [TravelVisit] {
        records.values.compactMap(\.payload).filter { $0.countryId == country }
    }

    mutating func writeStars(_ stars: Int?, to country: String) {
        for var visit in visits(to: country) where visit.rating != stars {
            visit.rating = stars
            write(visit.id, value: visit)
        }
    }

    /// Stars never outlive the last visit, on this device or in the average.
    mutating func discardStarsWithoutVisits() {
        guard unsentStars != nil else { return }
        let live = Set(records.values.compactMap { $0.payload?.countryId })
        let kept = unsentStars?.filter { live.contains($0.key) }
        unsentStars = kept?.isEmpty == true ? nil : kept
    }

    mutating func reconcile(_ row: VisitChange) throws {
        guard row.revision > 0, row.validContents else { throw CocoaError(.fileReadCorruptFile) }
        if var local = records[row.id] {
            guard local.revision < row.revision else { return }
            if let operations = pending[row.id] {
                if !row.deleted && (local.deleted || (operations.contains(row.operation) && local.operation != row.operation)) {
                    local.revision = row.revision
                    records[row.id] = local
                    return
                }
                if let value = local.payload, value != row.payload, local.operation != row.operation {
                    drafts[row.id] = value
                }
                pending.removeValue(forKey: row.id)
            } else if local.deleted && !row.deleted {
                // A previously acknowledged tombstone is final.
                throw CocoaError(.fileReadCorruptFile)
            }
        }
        records[row.id] = row
    }

    mutating func apply(_ page: VisitPage, sent: [VisitChange], rank: CountryRanking?) throws {
        guard page.owner == owner, !page.rows.isEmpty || !page.more,
              Set(page.rows.map(\.id)).count == page.rows.count,
              page.receipts.count == sent.count, Set(page.receipts.map(\.id)) == Set(sent.map(\.id))
        else { throw CocoaError(.fileReadCorruptFile) }
        moreToPull = page.more
        if let rank, (page.ranking?.revision ?? 0) <= rank.revision { throw CocoaError(.fileReadCorruptFile) }
        if let remote = page.ranking { try reconcileRanking(remote) }
        else if (ranking?.revision ?? 0) > 0 { throw CocoaError(.fileReadCorruptFile) }
        for row in page.rows {
            guard row.revision > cursor else { throw CocoaError(.fileReadCorruptFile) }
            try reconcile(row)
            cursor = row.revision
        }
        // Receipts may be newer than the current page. Never move the pull
        // cursor past visits on intervening pages.
        for row in page.receipts {
            guard let request = sent.first(where: { $0.id == row.id }),
                  row.revision > request.revision, !request.deleted || row.deleted,
                  row.operation != request.operation || row.payload == request.payload,
                  !page.rows.contains(where: { $0.id == row.id && $0 != row })
            else { throw CocoaError(.fileReadCorruptFile) }
            try reconcile(row)
        }
        // A partial page may not contain every repeat visit. Prune a conflict
        // only when all visits are known, so a later visit cannot revive a
        // deleted country from a hidden draft.
        if !page.more && pending.isEmpty {
            let live = Set(records.values.compactMap { $0.payload?.countryId })
            if pendingRanking.isEmpty, let ranking, !Set(ranking.ids).isSubset(of: live) {
                throw CocoaError(.fileReadCorruptFile)
            }
            if let draft = rankingDraft {
                let retained = draft.filter(live.contains)
                rankingDraft = retained == ranking?.ids ? nil : retained
            }
        }
    }
}

@MainActor @Observable
final class TravelStore {
    let photos: TravelPhotoStore
    private let directory: URL
    private var log = TravelLog(owner: nil)
    private(set) var visits: [TravelVisit] = []
    /// Every visited country, in the order the Journal shows it.
    private(set) var countries: [JournalCountry] = []
    private(set) var errorMessage: String?
    private(set) var isSyncing = false
    private var checked = false
    private var locked = true
    @ObservationIgnored private var transport: (any TravelSyncing)?
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var retryIndex = 0
    private let retryDelays: [Duration]
    /// Whether this account has rated a country since stars began to count toward the average.
    var hasSharedStars: Bool { log.hasSharedStars == true }
    @ObservationIgnored private var starsTask: Task<Void, Never>?
    /// Every change starts the wait again, so only the last choice is sent.
    @ObservationIgnored private var starsReady = ContinuousClock.now
    private let starsDelay: Duration
    /// Changes when the average may include something new from this account.
    private(set) var starsSent = 0
    /// True until the person has left their stars alone for a moment.
    private(set) var isChangingStars = false
    @ObservationIgnored private var settleTask: Task<Void, Never>?
    private let settleDelay: Duration
    /// Scope asynchronous selections even across a sign-out followed by the same login.
    private(set) var workspaceID = UUID()

    var owner: UUID? { log.owner }
    var isAvailable: Bool { !locked }
    // nil means the account has never completed a pull. Once complete, the
    // last full local history remains usable offline until a partial restore.
    var canAddSelectedCountries: Bool { isAvailable && (owner == nil || log.moreToPull == false) }
    /// Everything on the server at the last request of this session is here.
    var isUpToDate: Bool { checked && canAddSelectedCountries }
    /// True once this workspace has held anything, including visits since deleted.
    var hasHistory: Bool { !log.records.isEmpty || !log.drafts.isEmpty || log.importedGuestVisits == true }
    var conflicts: [TravelVisit] { log.drafts.values.sorted(by: TravelVisit.newestFirst) }
    var suggestionSettings: Data? { log.suggestionSettings }
    var whereNextAccount: WhereNextAccount? { log.whereNextAccount }
    var skipsWhereNextPrompt: Bool { log.skipsWhereNextPrompt == true }
    @ObservationIgnored var whereNextTask: Task<Void, Never>?
    var hasPendingChanges: Bool { !log.pending.isEmpty || !log.pendingRanking.isEmpty }
    var hasPendingRanking: Bool { !log.pendingRanking.isEmpty }
    var lastSyncedAt: Date? { log.lastSyncedAt }
    var hasConflicts: Bool { !log.drafts.isEmpty || log.rankingDraft != nil }
    var rankedCountryIDs: [String] { visitedOnly(log.ranking?.ids ?? []) }
    var rankingConflict: [String]? { log.rankingDraft.map(visitedOnly) }
    var canRankCountries: Bool { isAvailable && log.moreToPull != true && log.rankingDraft == nil }

    struct RankingSnapshot: Equatable {
        let ids: [String]
        fileprivate let workspace: UUID
        fileprivate let operation: UUID?
        fileprivate let countries: Set<String>
    }

    var rankingSnapshot: RankingSnapshot {
        RankingSnapshot(ids: rankedCountryIDs, workspace: workspaceID, operation: log.ranking?.operation,
                        countries: Set(visits.map(\.countryId)))
    }

    private func visitedOnly(_ ids: [String]) -> [String] {
        let visited = Set(visits.map(\.countryId))
        return ids.filter(visited.contains)
    }

    @discardableResult
    func rankCountries(_ ids: [String], replacing previous: RankingSnapshot? = nil) -> Bool {
        guard log.moreToPull != true else {
            errorMessage = "Finish syncing visits before ranking countries."
            return false
        }
        guard canRankCountries, previous == nil || previous == rankingSnapshot,
              Set(ids).count == ids.count, visitedOnly(ids) == ids else {
            errorMessage = "Review your latest visits before ranking countries."
            return false
        }
        if ids == rankedCountryIDs { return true }
        var next = log
        next.rank(keepingHiddenSlots(in: ids))
        return commit(next)
    }

    /// If a local deletion is still pending, only visible countries can move.
    /// Keep the hidden slots until the server checks for visits added on a
    /// different device.
    private func keepingHiddenSlots(in ids: [String]) -> [String] {
        guard owner != nil, let previous = log.ranking else { return ids }
        var order = ids
        let visible = Set(visits.map(\.countryId))
        for (index, id) in previous.ids.enumerated() where !visible.contains(id) {
            order.insert(id, at: min(index, order.count))
        }
        return order
    }

    @discardableResult
    func resolveRanking(_ draft: [String], keepLocal: Bool, replacing remote: [String]) -> Bool {
        guard log.moreToPull != true, let fullDraft = log.rankingDraft,
              draft == visitedOnly(fullDraft), remote == rankedCountryIDs else {
            errorMessage = "Your rankings changed. Review the latest version."
            return false
        }
        var next = log
        // A pending deletion hides a country locally. Let the server check
        // for repeat visits on other devices before pruning its rank.
        if keepLocal { next.rank(fullDraft) }
        next.rankingDraft = nil
        return commit(next)
    }

    /// What the person saw when they picked a stamp up. A sync that changes
    /// the strings under their finger must not decide where the stamp lands.
    struct StarsSnapshot: Equatable {
        fileprivate let workspace: UUID
        fileprivate let order: [String]
        fileprivate let stars: [Int?]
    }

    var starsSnapshot: StarsSnapshot {
        StarsSnapshot(workspace: workspaceID, order: countries.map(\.id), stars: countries.map(\.stars))
    }

    enum StarsResult: Equatable {
        case saved, unchanged, blocked(String)
    }

    /// Why this country can't be rated right now, in words for the person.
    func starsBlocked(for country: String) -> String? {
        if locked { return "Your Journal isn’t open yet. Try again in a moment." }
        if log.moreToPull == true { return "Your visits are still syncing. Try again in a moment." }
        if log.rankingDraft != nil || log.drafts.values.contains(where: { $0.countryId == country }) {
            return "Compare your edits first, then change the stars."
        }
        return nil
    }

    /// Set, change or clear a country's stars and place it within its level.
    /// Without a position, a changed country goes first in its new level.
    @discardableResult
    func rate(_ country: String, stars: Int?, at position: Int? = nil,
              replacing snapshot: StarsSnapshot? = nil) -> StarsResult {
        if let reason = starsBlocked(for: country) { return .blocked(reason) }
        guard snapshot == nil || snapshot == starsSnapshot,
              let current = countries.first(where: { $0.id == country }), (1...5).contains(stars ?? 1) else {
            return .blocked("Your Journal just changed. Try again.")
        }
        var next = log
        guard applyStars(stars, to: current, at: position, in: &next) else { return .unchanged }
        guard commit(next) else { return .blocked(errorMessage ?? "Couldn’t save your stars. Try again.") }
        settle()
        return .saved
    }

    private func settle() {
        settleTask?.cancel()
        isChangingStars = true
        settleTask = Task { [weak self, settleDelay] in
            do { try await Task.sleep(for: settleDelay) } catch { return }
            self?.isChangingStars = false
        }
    }

    /// The person moved on, so nothing needs to wait for another star.
    func finishChangingStars() {
        settleTask?.cancel()
        isChangingStars = false
    }

    /// Visits, order and the unsent average change together or not at all.
    private func applyStars(_ stars: Int?, to country: JournalCountry, at position: Int?, in next: inout TravelLog) -> Bool {
        let id = country.id
        let changed = country.stars != stars
        guard changed || (stars != nil && position != nil) else { return false }
        if changed {
            next.writeStars(stars, to: id)
            if owner != nil {
                next.unsentStars = (next.unsentStars ?? [:]).merging([id: UnsentStars(stars: stars)]) { $1 }
                if stars != nil { next.hasSharedStars = true }
                starsReady = .now + starsDelay
            }
        }
        var rated = countries.filter { $0.stars != nil && $0.id != id }
        if let stars {
            let first = rated.firstIndex { $0.stars! <= stars } ?? rated.count
            let count = rated.count { $0.stars == stars }
            rated.insert(country, at: first + min(max(position ?? 0, 0), count))
        }
        let order = JournalCountry.savedOrder(rated: rated.map(\.id), ranking: rankedCountryIDs,
                                              unrated: stars == nil ? id : nil)
        if order != rankedCountryIDs { next.rank(keepingHiddenSlots(in: order)) }
        else if !changed { return false }
        return true
    }

    var status: String? {
        if locked { return "Journal unavailable" }
        if owner == nil { return nil }
        if hasConflicts { return "Review changes" }
        if isSyncing { return hasPendingChanges ? "Saving changes…" : "Checking for updates…" }
        if hasPendingChanges { return "Saved here · Waiting to sync" }
        if !checked { return "Waiting for updates" }
        return nil
    }

    func isSynced(_ visit: TravelVisit) -> Bool {
        !locked && owner != nil && log.records[visit.id]?.payload == visit && log.pending[visit.id] == nil
    }

    init(directory: URL, retryDelays: [Duration] = [.seconds(3), .seconds(15), .seconds(60)],
         starsDelay: Duration = .seconds(2), settleDelay: Duration = .seconds(8), startSuspended: Bool = false) {
        self.directory = directory
        self.starsDelay = starsDelay
        self.settleDelay = settleDelay
        self.retryDelays = retryDelays
        self.photos = TravelPhotoStore(directory: directory.appending(path: "photos", directoryHint: .isDirectory))
        if !startSuspended { activate(nil) }
    }

    convenience init(defaults: UserDefaults, startSuspended: Bool = false) {
        self.init(directory: Self.directory(for: defaults), startSuspended: startSuspended)
    }

    static func directory(for defaults: UserDefaults) -> URL {
        let root = URL.applicationSupportDirectory.appending(path: "WorldNiche-Travel", directoryHint: .isDirectory)
        if defaults === UserDefaults.standard {
            return root
        } else {
            // Simulator and logic suites must never see a real device workspace.
            let key = "niche.travel.fixtureDirectory"
            let id = defaults.string(forKey: key).flatMap(UUID.init(uuidString:)) ?? UUID()
            defaults.set(id.uuidString, forKey: key)
            return URL.temporaryDirectory.appending(path: "Travel-\(id)", directoryHint: .isDirectory)
        }
    }

    private var file: URL { directory.appending(path: "\(owner?.uuidString ?? "guest").json") }

    /// Read the last complete journal for a background wake without activating
    /// a workspace or weakening protection on the journal while locked.
    func reminderEntries(owner: UUID?) -> [String: Date]? {
        if isAvailable, self.owner == owner, canAddSelectedCountries { return TravelVisit.latestEntryTimes(visits) }
        let url = directory.appending(path: "\(owner?.uuidString ?? "guest").json")
        do {
            let saved = try JSONDecoder().decode(TravelLog.self, from: Data(contentsOf: url))
            guard saved.owner == owner, saved.isConsistent, owner == nil || saved.moreToPull == false else { return nil }
            return TravelVisit.latestEntryTimes(saved.records.values.compactMap(\.payload))
        } catch CocoaError.fileReadNoSuchFile where owner == nil {
            return [:]
        } catch { return nil }
    }

    func suspend() {
        whereNextTask?.cancel()
        whereNextTask = nil
        starsTask?.cancel()
        starsTask = nil
        settleTask?.cancel()
        isChangingStars = false
        photos.suspend()
        worker?.cancel()
        worker = nil
        retryTask?.cancel()
        retryTask = nil
        retryIndex = 0
        workspaceID = UUID()
        transport = nil
        isSyncing = false
        checked = false
        locked = true
        log = TravelLog(owner: nil)
        visits = []
        countries = []
        errorMessage = nil
    }

    func activate(_ owner: UUID?, transport: (any TravelSyncing)? = nil) {
        if locked || self.owner != owner {
            suspend()
            log = TravelLog(owner: owner)
            do {
                let data = try Data(contentsOf: file)
                let value = try JSONDecoder().decode(TravelLog.self, from: data)
                guard value.owner == owner, value.isConsistent else { throw CocoaError(.fileReadCorruptFile) }
                publish(value)
            } catch CocoaError.fileReadNoSuchFile {
                // First use of this workspace.
            } catch {
                errorMessage = "Couldn’t open your travel log. Reopen the app before making changes."
                return
            }
            locked = false
        }
        self.transport = owner == nil ? nil : transport
        photos.activate(owner: owner, transport: transport as? any TravelPhotoSyncing)
        updatePhotos()
    }

    private func updatePhotos() {
        let deleted = Set(log.records.values.lazy.filter(\.deleted).map(\.id))
        let synced = owner == nil ? [] : Set(visits.map(\.id)).subtracting(log.pending.keys)
        photos.update(visits: visits, syncedIDs: synced, deletedIDs: deleted, retaining: Set(log.drafts.keys))
    }

    /// Called only for explicit local erasure or confirmed account deletion.
    func clearLocalData() throws {
        suspend()
        do { try FileManager.default.removeItem(at: directory) }
        catch CocoaError.fileNoSuchFile { }
        activate(nil)
    }

    func clearLocalData(for owner: UUID) throws {
        if self.owner == owner { suspend() }
        try Self.removeFiles(in: directory, for: owner)
    }

    static func removeFiles(in directory: URL, for owner: UUID?) throws {
        let name = owner?.uuidString ?? "guest"
        for url in [directory.appending(path: "\(name).json"), directory.appending(path: "photos/\(name)")] {
            do { try FileManager.default.removeItem(at: url) }
            catch CocoaError.fileNoSuchFile { }
        }
    }

    static func guestHistory(in directory: URL) throws -> (visits: [TravelVisit], ranking: [String]) {
        do {
            let bytes = try Data(contentsOf: directory.appending(path: "guest.json"))
            let guest = try JSONDecoder().decode(TravelLog.self, from: bytes)
            guard guest.owner == nil, guest.isConsistent else { throw CocoaError(.fileReadCorruptFile) }
            return (guest.records.values.compactMap(\.payload).sorted(by: TravelVisit.newestFirst), guest.ranking?.ids ?? [])
        } catch CocoaError.fileReadNoSuchFile { return ([], []) }
    }

    // Keep IDs stable across retries. The receipt commits beside the queue so
    // a crash before the journal import cannot recreate edited or deleted trips.
    func importGuestVisits(_ visits: [TravelVisit], ranking: [String], album: [TravelPhoto], for target: UUID) throws {
        guard owner == target, canAddSelectedCountries else { throw CancellationError() }
        guard log.importedGuestVisits != true else { return }
        var next = log
        var added = Set<UUID>()
        for visit in visits where next.records[visit.id] == nil {
            guard visit.isValid() else { throw CocoaError(.fileReadCorruptFile) }
            next.write(visit.id, value: visit)
            added.insert(visit.id)
        }
        let countries = Set(next.records.values.compactMap { $0.payload?.countryId })
        let order = ranking.filter(countries.contains)
        if next.ranking == nil, next.rankingDraft == nil, !order.isEmpty { next.rank(order) }
        try photos.stageGuestPhotos(album, for: added, owner: target)
        next.importedGuestVisits = true
        guard commit(next) else {
            // Discard only staged images whose visits never committed.
            updatePhotos()
            throw CocoaError(.fileWriteUnknown)
        }
    }

    private func publish(_ value: TravelLog) {
        log = value
        // Leave the strings alone when a sync only confirms what they show.
        let visits = value.records.values.compactMap(\.payload).sorted(by: TravelVisit.newestFirst)
        if visits != self.visits { self.visits = visits }
        let countries = JournalCountry.inOrder(visits, ranking: value.ranking?.ids ?? [])
        if countries != self.countries { self.countries = countries }
    }

    private func persist(_ proposed: TravelLog) -> Bool {
        var value = proposed
        value.discardStarsWithoutVisits()
        guard !locked, value.owner == owner else {
            errorMessage = "Your travel log is unavailable. Please try again."
            return false
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(value).write(to: file, options: [.atomic, .completeFileProtection])
            publish(value)
            updatePhotos()
            errorMessage = nil
            return true
        } catch {
            errorMessage = "Couldn’t save to this device. Check available storage and try again."
            return false
        }
    }

    @discardableResult
    func setSuggestionSettings(_ value: Data?, account: WhereNextAccount? = nil, skipPrompt: Bool? = nil) -> Bool {
        guard (value?.count ?? 0) <= 32768, account == nil || owner != nil else { return false }
        var next = log
        next.suggestionSettings = value
        next.whereNextAccount = account
        // Include withdrawals on this or another device, even for older logs.
        if account != nil || log.whereNextAccount != nil { next.skipsWhereNextPrompt = true }
        else if let skipPrompt { next.skipsWhereNextPrompt = skipPrompt }
        return persist(next)
    }

    private func canWrite(_ visit: TravelVisit, replacing previous: TravelVisit?) -> Bool {
        guard visit.isValid() else {
            errorMessage = "Check your date, trip details and note length."
            return false
        }
        let record = log.records[visit.id]
        guard record?.deleted != true, record == nil || record?.payload?.countryId == visit.countryId,
              previous == nil || record?.payload == previous, log.drafts[visit.id] == nil else {
            errorMessage = "This visit changed. Reopen it before editing."
            return false
        }
        return true
    }

    @discardableResult
    func save(_ visit: TravelVisit, replacing previous: TravelVisit? = nil) -> Bool {
        guard canWrite(visit, replacing: previous) else { return false }
        var next = log
        next.write(visit.id, value: visit)
        return commit(next)
    }

    enum StarsEdit: Equatable { case keep, set(Int?) }

    /// Save from the editor, where the stars belong to the country. The visit
    /// carries them too, so they survive removing or redating another visit.
    func save(_ visit: TravelVisit, replacing previous: TravelVisit?, stars: StarsEdit) -> Bool {
        let country = countries.first { $0.id == visit.countryId }
            ?? JournalCountry(id: visit.countryId, stars: nil, rank: nil, visits: [])
        var chosen = country.stars
        if case .set(let value) = stars { chosen = value }
        var visit = visit
        visit.rating = chosen
        guard canWrite(visit, replacing: previous) else { return false }
        if chosen != country.stars, let reason = starsBlocked(for: country.id) {
            errorMessage = reason
            return false
        }
        var next = log
        next.write(visit.id, value: visit)
        if chosen != country.stars { _ = applyStars(chosen, to: country, at: nil, in: &next) }
        else { keepStars(of: country, in: &next) }
        guard commit(next) else { return false }
        if chosen != country.stars { settle() }
        return true
    }

    /// Older versions could rate each visit. Removing or redating one of them
    /// must not quietly change the country's stars.
    private func keepStars(of country: JournalCountry, in next: inout TravelLog) {
        let visits = next.visits(to: country.id)
        guard !visits.isEmpty, JournalCountry.stars(for: visits) != country.stars,
              starsBlocked(for: country.id) == nil else { return }
        next.writeStars(country.stars, to: country.id)
    }

    /// Save the entire reviewed batch or nothing. A matching ID explicitly
    /// requests a date correction. All other rows receive fresh journal IDs.
    func addSelectedCountries(_ selected: [TravelVisit], for expectedOwner: UUID?,
                              reviewed: [String: [TravelVisit]] = [:]) -> Int? {
        guard isAvailable, owner == expectedOwner else {
            errorMessage = "Reopen your journal and review your selection again."
            return nil
        }
        guard canAddSelectedCountries else {
            errorMessage = "Finish syncing your journal before adding visits."
            return nil
        }
        let countries = Set(selected.map(\.countryId))
        let existing = Dictionary(grouping: visits, by: \.countryId)
        guard !log.drafts.values.contains(where: { countries.contains($0.countryId) }),
              countries.allSatisfy({ existing[$0] == reviewed[$0] }) else {
            errorMessage = "Your visits changed. Review your journal and check Photos again."
            return nil
        }
        var next = log
        // Working out the days once keeps a very long history quick to check.
        var history = [String: [PhotoVisitWindow?]]()
        for country in countries { history[country] = existing[country, default: []].map(\.photoWindow) }
        var corrected = Set<UUID>()
        // Apply confirmed corrections first, so a formerly undated record
        // can be distinguished from a separate return in this very batch.
        let updates = selected.filter { log.records[$0.id] != nil }
        let additions = selected.filter { log.records[$0.id] == nil }
        for item in updates + additions {
            let country = item.countryId
            var visit = TravelVisit(countryId: country)
            if let record = log.records[item.id] {
                guard let original = record.payload, original.countryId == country,
                      existing[country]?.count == 1, corrected.insert(item.id).inserted,
                      original.canRefineDate(with: DateComponents(year: item.year, month: item.month, day: item.day)) else {
                    errorMessage = "Choose a more precise date for the existing visit."
                    return nil
                }
                visit = original
                history[country] = []
            }
            visit.year = item.year
            visit.month = item.month
            visit.day = item.day
            guard visit.isValid(), item.durationDays == nil,
                  item.rating == nil, item.budget == nil, item.styles.isEmpty,
                  item.memory.isEmpty, item.city.isEmpty else {
                errorMessage = "Check the country and date for each selected visit."
                return nil
            }
            let window = visit.photoWindow
            guard !history[country, default: []].contains(where: { PhotoVisitWindow.mayOverlap(window, $0) }) else {
                errorMessage = "These visits may overlap. Tap each visit date to choose separate days, or deselect a visit."
                return nil
            }
            history[country, default: []].append(window)
            next.write(visit.id, value: visit)
        }
        guard !selected.isEmpty else { return 0 }
        return commit(next) ? selected.count : nil
    }

    struct Removal {
        let visits: [TravelVisit]
        let year: Int?
        let workspace: UUID
        fileprivate let wholeStamp: Bool
    }

    func removal(of visit: TravelVisit) -> Removal {
        Removal(visits: [visit], year: nil, workspace: workspaceID, wholeStamp: false)
    }

    func removal(ofCountry id: String, year: Int? = nil) -> Removal {
        let selected = visits.filter { $0.countryId == id && (year == nil || $0.year == year) }
        return Removal(visits: selected, year: year, workspace: workspaceID, wholeStamp: true)
    }

    @discardableResult
    func delete(_ visit: TravelVisit) -> Bool {
        delete(removal(of: visit))
    }

    /// Revalidate the exact set the user saw before writing any tombstones.
    /// An edited visit, new return trip or account switch invalidates the alert.
    @discardableResult
    func delete(_ selection: Removal) -> Bool {
        guard isAvailable, workspaceID == selection.workspace,
              let id = selection.visits.first?.countryId,
              selection.visits.allSatisfy({ log.records[$0.id]?.payload == $0 && log.drafts[$0.id] == nil }),
              !selection.wholeStamp || (
                  log.moreToPull != true &&
                  !log.drafts.values.contains(where: { $0.countryId == id }) &&
                  selection.visits == removal(ofCountry: id, year: selection.year).visits
              ) else {
            errorMessage = "Your visits changed or need review. Check Journal before deleting."
            return false
        }
        var next = log
        for visit in selection.visits { next.write(visit.id, value: nil) }
        if let country = countries.first(where: { $0.id == id }) { keepStars(of: country, in: &next) }
        // Signed-in orders are pruned atomically by the server. Another
        // device may have logged a return trip while this one was offline.
        if owner == nil, !next.records.values.contains(where: { $0.payload?.countryId == id }),
           let order = log.ranking?.ids, order.contains(id) {
            next.rank(order.filter { $0 != id })
        }
        return commit(next)
    }

    @discardableResult
    func resolve(_ draft: TravelVisit, keepLocal: Bool, replacing remote: TravelVisit?) -> Bool {
        guard log.drafts[draft.id] == draft, log.records[draft.id]?.payload == remote else {
            errorMessage = "This visit changed. Review the latest version."
            return false
        }
        var next = log
        next.drafts.removeValue(forKey: draft.id)
        if keepLocal {
            var value = draft
            // Only the user's explicit "Save as new visit" can recreate a deleted trip.
            if remote == nil {
                value.id = UUID()
                guard photos.prepareRecovery(from: draft.id, to: value.id) else {
                    errorMessage = photos.status ?? "Reopen your photos and try again."
                    return false
                }
            }
            next.write(value.id, value: value)
        }
        if commit(next) { return true }
        // The new visit did not commit. Discard only the staged copies.
        updatePhotos()
        return false
    }

    private func commit(_ next: TravelLog) -> Bool {
        guard persist(next) else { return false }
        if hasPendingChanges { startSync() }
        return true
    }

    func synchronize() async {
        startSync()
        await worker?.value
    }

    // The journal owns the task. A disappearing screen or a failed profile
    // fetch cannot cancel a save. A fresh action supersedes a scheduled retry.
    private func startSync(retrying: Bool = false) {
        guard worker == nil, !locked, let owner, let transport else { return }
        if !retrying {
            retryTask?.cancel()
            retryIndex = 0
        }
        retryTask = nil
        let run = workspaceID
        isSyncing = true
        worker = Task { [weak self] in
            guard let self, self.workspaceID == run else { return }
            defer {
                if self.workspaceID == run {
                    self.isSyncing = false
                    self.worker = nil
                }
            }
            do {
                while !Task.isCancelled {
                    let sent = self.log.pending.keys.prefix(20).compactMap { self.log.records[$0] }
                    // Send the ranking once visits that back its countries are in this batch or already synced.
                    let rank = self.log.pendingRanking.isEmpty || self.log.pending.count > sent.count ? nil : self.log.ranking
                    let page = try await transport.syncVisits(owner: owner, since: self.log.cursor, changes: sent, ranking: rank)
                    guard self.workspaceID == run, !Task.isCancelled else { return }
                    var next = self.log
                    try next.apply(page, sent: sent, rank: rank)
                    // Photo edits have their own queue. Even without a pending
                    // text edit, preserve unsent additions on a remote deletion.
                    for row in page.rows + page.receipts where row.deleted && next.drafts[row.id] == nil {
                        guard let previous = self.log.records[row.id]?.payload else { continue }
                        guard self.photos.isAvailable else { throw CocoaError(.fileReadUnknown) }
                        if self.photos.pendingCount(for: row.id) > 0 { next.drafts[row.id] = previous }
                    }
                    let complete = next.pending.isEmpty && next.pendingRanking.isEmpty && !page.more
                    if complete { next.lastSyncedAt = Date() }
                    // Persist the acknowledgement, ordering and cursor together,
                    // even when there are no new visits on this page.
                    guard self.persist(next) else {
                        self.checked = false
                        return
                    }
                    if complete {
                        // Image transfer has its own queue. A large album must
                        // never delay another edit or keep the log busy.
                        if !self.visits.isEmpty || self.photos.status != nil {
                            Task { [weak self] in
                                guard let self, self.workspaceID == run else { return }
                                await self.photos.sync()
                            }
                        }
                        self.checked = true
                        self.errorMessage = nil
                        self.sendStars()
                        return
                    }
                }
            } catch {
                guard self.workspaceID == run, !Task.isCancelled else { return }
                self.checked = false
                self.errorMessage = self.hasPendingChanges
                    ? "Your changes are saved on this device. Try syncing again when connected."
                    : "Couldn’t check for updates. Try again when connected."
                if !(error is CocoaError) && !(error is CancellationError) {
                    self.scheduleRetry(in: run)
                }
            }
        }
    }

    // The average can wait. It has its own quiet queue behind the visits it
    // depends on, and a failure never reaches the person or delays the journal.
    private func sendStars() {
        guard starsTask == nil, log.unsentStars != nil, !locked, let owner,
              let service = transport as? any CountryStarsSending else { return }
        let run = workspaceID
        starsTask = Task { [weak self, starsDelay, retryDelays] in
            defer { if let self, self.workspaceID == run { self.starsTask = nil } }
            // Someone trying out a rating sends only the one they settle on.
            for delay in [starsDelay] + retryDelays {
                do { try await Task.sleep(for: delay) } catch { return }
                do {
                    while true {
                        while let ready = self?.starsReady, ready > .now { try await Task.sleep(until: ready) }
                        guard let (country, unsent) = self?.nextUnsentStars(in: run) else { return }
                        do { try await service.rateCountry(owner: owner, country: country, stars: unsent.stars) }
                        catch is CountryStarsRefused { }
                        guard let self, self.workspaceID == run, !Task.isCancelled else { return }
                        guard self.finishStars(country, unsent.operation) else { return }
                        self.starsSent += 1
                    }
                } catch {
                    if Task.isCancelled { return }
                }
            }
        }
    }

    private func nextUnsentStars(in run: UUID) -> (String, UnsentStars)? {
        guard workspaceID == run, !hasPendingChanges else { return nil }
        let blocked = Set(log.drafts.values.map(\.countryId))
        for (country, unsent) in (log.unsentStars ?? [:]).sorted(by: { $0.key < $1.key }) where !blocked.contains(country) {
            // Newer stars from another device replaced these, and that device sends its own.
            if countries.first(where: { $0.id == country })?.stars == unsent.stars { return (country, unsent) }
            guard finishStars(country, unsent.operation) else { return nil }
        }
        return nil
    }

    private func finishStars(_ country: String, _ operation: UUID) -> Bool {
        guard log.unsentStars?[country]?.operation == operation else { return true }
        var next = log
        next.unsentStars?[country] = nil
        if next.unsentStars?.isEmpty == true { next.unsentStars = nil }
        return persist(next)
    }

    private func scheduleRetry(in workspace: UUID) {
        guard hasPendingChanges, retryDelays.indices.contains(retryIndex) else { return }
        let delay = retryDelays[retryIndex]
        retryIndex += 1
        retryTask = Task { [weak self] in
            do { try await Task.sleep(for: delay) }
            catch { return }
            guard let self, self.workspaceID == workspace, self.hasPendingChanges else { return }
            self.startSync(retrying: true)
        }
    }
}
