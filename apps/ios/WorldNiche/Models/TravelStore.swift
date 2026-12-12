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

/// The visible log, pending changes, conflicts and pull cursor commit together.
/// A tombstone has no itinerary or memory. Exploration and bookmarks never enter this file.
private struct TravelLog: Codable {
    let owner: UUID?
    var records: [UUID: VisitChange] = [:]
    var pending: [UUID: Set<UUID>] = [:]
    var drafts: [UUID: TravelVisit] = [:]
    var cursor: Int64 = 0
    var moreToPull: Bool?
    var suggestionSettings: Data?
    var ranking: CountryRanking?
    var pendingRanking: Set<UUID> = []
    var rankingDraft: [String]?

    // An unreadable file must never be mistaken for an empty log or a
    // partially lost queue. Validate before presenting or writing over it.
    var isConsistent: Bool {
        guard cursor >= 0, owner != nil || (pending.isEmpty && pendingRanking.isEmpty),
              ranking?.validOrder != false,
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
        guard remote.revision > 0, remote.validOrder else { throw CocoaError(.fileReadCorruptFile) }
        guard remote.revision > (ranking?.revision ?? 0) else { return }
        if !pendingRanking.isEmpty, let local = ranking, local.operation != remote.operation {
            if pendingRanking.contains(remote.operation) {
                ranking?.revision = remote.revision
                return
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
    /// Scope asynchronous selections even across a sign-out followed by the same login.
    private(set) var workspaceID = UUID()

    var owner: UUID? { log.owner }
    var isAvailable: Bool { !locked }
    // nil means the account has never completed a pull. Once complete, the
    // last full local history remains usable offline until a partial restore.
    var canAddSelectedCountries: Bool { isAvailable && (owner == nil || log.moreToPull == false) }
    var conflicts: [TravelVisit] { log.drafts.values.sorted(by: TravelVisit.newestFirst) }
    var suggestionSettings: Data? { log.suggestionSettings }
    var hasPendingChanges: Bool { !log.pending.isEmpty || !log.pendingRanking.isEmpty }
    var hasConflicts: Bool { !log.drafts.isEmpty || log.rankingDraft != nil }
    var rankedCountryIDs: [String] { visitedOnly(log.ranking?.ids ?? []) }
    var rankingConflict: [String]? { log.rankingDraft.map(visitedOnly) }

    private func visitedOnly(_ ids: [String]) -> [String] {
        let visited = Set(visits.map(\.countryId))
        return ids.filter(visited.contains)
    }

    @discardableResult
    func rankCountries(_ ids: [String]) -> Bool {
        guard log.moreToPull != true else {
            errorMessage = "Finish syncing visits before ranking countries."
            return false
        }
        guard Set(ids).count == ids.count, visitedOnly(ids) == ids, log.rankingDraft == nil else {
            errorMessage = "Review your latest visits before ranking countries."
            return false
        }
        var next = log
        next.rank(ids)
        return commit(next)
    }

    @discardableResult
    func resolveRanking(_ draft: [String], keepLocal: Bool, replacing remote: [String]) -> Bool {
        guard log.moreToPull != true, draft == rankingConflict, remote == rankedCountryIDs else {
            errorMessage = "Your rankings changed. Review the latest version."
            return false
        }
        var next = log
        if keepLocal { next.rank(draft) }
        next.rankingDraft = nil
        return commit(next)
    }

    var status: String {
        if locked { return "Journal unavailable" }
        if owner == nil { return "On this device" }
        if isSyncing { return "Syncing visits…" }
        if hasConflicts { return "Review changes" }
        if hasPendingChanges { return "Saved here · Sync pending" }
        if !checked { return "On this device · Sync pending" }
        return "Visits synced"
    }

    func isSynced(_ visit: TravelVisit) -> Bool {
        !locked && owner != nil && log.records[visit.id]?.payload == visit && log.pending[visit.id] == nil
    }

    init(directory: URL) {
        self.directory = directory
        self.photos = TravelPhotoStore(directory: directory.appending(path: "photos", directoryHint: .isDirectory))
        activate(nil)
    }

    convenience init(defaults: UserDefaults) {
        let root = URL.applicationSupportDirectory.appending(path: "WorldNiche-Travel", directoryHint: .isDirectory)
        if defaults === UserDefaults.standard {
            self.init(directory: root)
        } else {
            // Simulator and logic suites must never see a real device workspace.
            let key = "niche.travel.fixtureDirectory"
            let id = defaults.string(forKey: key).flatMap(UUID.init(uuidString:)) ?? UUID()
            defaults.set(id.uuidString, forKey: key)
            self.init(directory: URL.temporaryDirectory.appending(path: "Travel-\(id)", directoryHint: .isDirectory))
        }
    }

    private var file: URL { directory.appending(path: "\(owner?.uuidString ?? "guest").json") }

    /// Read the last complete journal for a background wake without activating
    /// a workspace or weakening protection on the journal while locked.
    func arrivalCountries(owner: UUID?) -> Set<String>? {
        if isAvailable, self.owner == owner, canAddSelectedCountries { return Set(visits.map(\.countryId)) }
        let url = directory.appending(path: "\(owner?.uuidString ?? "guest").json")
        do {
            let saved = try JSONDecoder().decode(TravelLog.self, from: Data(contentsOf: url))
            guard saved.owner == owner, saved.isConsistent, owner == nil || saved.moreToPull == false else { return nil }
            return Set(saved.records.values.compactMap { $0.payload?.countryId })
        } catch CocoaError.fileReadNoSuchFile where owner == nil {
            return []
        } catch { return nil }
    }

    func suspend() {
        photos.suspend()
        worker?.cancel()
        worker = nil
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
    func setSuggestionSettings(_ value: Data?) -> Bool {
        guard (value?.count ?? 0) <= 32768 else { return false }
        var next = log
        next.suggestionSettings = value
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

    /// Confirm one visit per selected, unlogged country in a single local write.
    /// Rebuild each visit so no source identifier or capture time reaches the journal.
    func addSelectedCountries(_ selected: [TravelVisit], for expectedOwner: UUID?) -> Int? {
        guard isAvailable, owner == expectedOwner else {
            errorMessage = "Reopen your journal and review your selection again."
            return nil
        }
        guard canAddSelectedCountries else {
            errorMessage = "Finish syncing your journal before adding countries."
            return nil
        }
        var next = log
        var countries = Set(visits.map(\.countryId))
        var added = 0
        for item in selected {
            let visit = TravelVisit(countryId: item.countryId, year: item.year)
            guard visit.isValid(), item.month == nil, item.day == nil, item.durationDays == nil,
                  item.rating == nil, item.budget == nil, item.styles.isEmpty,
                  item.memory.isEmpty, item.city.isEmpty else {
                errorMessage = "Choose a country and an optional past or current year for each visit."
                return nil
            }
            guard countries.insert(visit.countryId).inserted else { continue }
            next.write(visit.id, value: visit)
            added += 1
        }
        guard added > 0 else { return 0 }
        return commit(next) ? added : nil
    }

    @discardableResult
    func delete(_ visit: TravelVisit) -> Bool {
        guard log.records[visit.id]?.payload == visit, log.drafts[visit.id] == nil else {
            errorMessage = "This visit changed. Reopen it before deleting."
            return false
        }
        var next = log
        next.write(visit.id, value: nil)
        if log.moreToPull != true, !visits.contains(where: { $0.id != visit.id && $0.countryId == visit.countryId }),
           let order = log.ranking?.ids, order.contains(visit.countryId) {
            next.rank(order.filter { $0 != visit.countryId })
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

    private func startSync() {
        guard worker == nil, !locked, let owner, let transport else { return }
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
                    // Persist confirmation even when the first pull returns an empty journal.
                    if !page.rows.isEmpty || !sent.isEmpty || next.ranking != self.log.ranking
                        || self.log.moreToPull != next.moreToPull {
                        guard self.persist(next) else { return }
                    }
                    if !self.hasPendingChanges && !page.more {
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
                self.errorMessage = "Visits couldn’t sync. Your local log is safe. Try again when connected."
            }
        }
    }
}
