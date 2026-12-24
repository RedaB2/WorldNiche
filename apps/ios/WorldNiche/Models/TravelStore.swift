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

    // An unreadable file must never be mistaken for an empty log or a
    // partially lost queue. Validate before presenting or writing over it.
    var isConsistent: Bool {
        guard cursor >= 0, owner != nil || (pending.isEmpty && pendingRanking.isEmpty),
              ranking?.validOrder != false, (ranking?.revision ?? 0) >= 0,
              rankingDraft.map(CountryRanking.valid) != false,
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
    private(set) var errorMessage: String?
    private(set) var isSyncing = false
    private var checked = false
    private var locked = true
    @ObservationIgnored private var transport: (any TravelSyncing)?
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var retryIndex = 0
    private let retryDelays: [Duration]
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
        var order = ids
        if owner != nil, let previous = log.ranking {
            // If a local deletion is still pending, the user can only reorder
            // visible countries. Keep any hidden slots until the server checks
            // for visits added on a different device.
            let visible = Set(visits.map(\.countryId))
            for (index, id) in previous.ids.enumerated() where !visible.contains(id) {
                order.insert(id, at: min(index, order.count))
            }
        }
        next.rank(order)
        return commit(next)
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

    // Public stars are learned only when the owner opens a review. They never
    // change private visit ratings, sync with the journal or feed suggestions.
    private var reviewStars = [String: (visit: UUID, stars: Int)]()

    func publicStars(for visit: TravelVisit) -> Int? {
        guard let review = reviewStars[visit.countryId], review.visit == visit.id else { return nil }
        return review.stars
    }

    func updatePublicStars(for country: String, visit: UUID?, stars: Int?, workspace: UUID) {
        guard workspace == workspaceID, isAvailable, owner != nil else { return }
        guard let visit, let stars, (1...5).contains(stars), log.records[visit]?.payload?.countryId == country else {
            reviewStars[country] = nil
            return
        }
        reviewStars[country] = (visit, stars)
    }

    // Keep this in memory only. Each sheet can release just its own invitation.
    private var activeRankingInvitations = Set<UUID>()
    var isChoosingRanking: Bool { !activeRankingInvitations.isEmpty }

    struct RankingInvitation {
        fileprivate let id = UUID()
        let snapshot: RankingSnapshot
        let added: [String]
        var proposed: [String] { snapshot.ids + added }
    }

    /// Only a successful local addition can present this invitation. Restores,
    /// edits and already ranked return trips never interrupt the person.
    func beginRankingInvitation(for countries: [String]) -> RankingInvitation? {
        guard canRankCountries else { return nil }
        let snapshot = rankingSnapshot
        var seen = Set(snapshot.ids)
        let added = countries.filter { snapshot.countries.contains($0) && seen.insert($0).inserted }
        guard !added.isEmpty else { return nil }
        let invitation = RankingInvitation(snapshot: snapshot, added: added)
        activeRankingInvitations.insert(invitation.id)
        return invitation
    }

    func finishRankingInvitation(_ invitation: RankingInvitation) {
        guard invitation.snapshot.workspace == workspaceID else { return }
        activeRankingInvitations.remove(invitation.id)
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
         startSuspended: Bool = false) {
        self.directory = directory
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
        activeRankingInvitations.removeAll()
        reviewStars.removeAll()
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
        visits = value.records.values.compactMap(\.payload).sorted(by: TravelVisit.newestFirst)
    }

    private func persist(_ value: TravelLog) -> Bool {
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

    @discardableResult
    func save(_ visit: TravelVisit, replacing previous: TravelVisit? = nil) -> Bool {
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
        var next = log
        next.write(visit.id, value: visit)
        return commit(next)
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
