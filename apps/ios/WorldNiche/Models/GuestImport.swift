import Foundation
import Observation

/// The old on-device workspace never belonged to an Apple identity. Only an
/// explicit claim can bind it to one account. No guest profile or quiz score
/// enters the account sync queues.
@MainActor @Observable
final class GuestImport {
    struct Backup: Codable {
        let owner: UUID
        let journal: JournalSnapshot
        let profile: ExplorerProfile?
        let quiz: [String: QuizAttempt]
        let visits: [TravelVisit]
        let ranking: [String]
        let photos: [TravelPhoto]
    }

    private struct LegacyWorkspace: Decodable {
        let profile: ExplorerProfile?
        let explored: [String]
        let saved: [String]
        var journalSnapshot: JournalSnapshot?
    }

    private let defaults: UserDefaults
    private let directory: URL
    private var archive: URL { directory.appending(path: "guest-import.json") }
    private var albums: URL { directory.appending(path: "photos") }
    private var claimedBy: UUID?
    private var complete = false
    private var deferred = Set<UUID>()
    private var blocked = true
    @ObservationIgnored private var needsRetry = true
    private(set) var isImporting = false
    @ObservationIgnored private lazy var hasOriginal = detectOriginal()

    init(defaults: UserDefaults) {
        self.defaults = defaults
        directory = TravelStore.directory(for: defaults)
        deferred = Set((defaults.stringArray(forKey: "niche.importLater") ?? []).compactMap(UUID.init(uuidString:)))
        retryIfLocked()
    }

    // A background launch may precede the first unlock. A missing file is
    // unclaimed, an empty header is retired, and a read failure stays locked.
    private struct Header: Decodable { let owner: UUID? }

    private func readHeader() throws -> Header? {
        do {
            return try JSONDecoder().decode(Header.self, from: Data(contentsOf: archive))
        } catch CocoaError.fileReadNoSuchFile where claimedBy == nil {
            return nil
        }
    }

    private func refreshClaim() throws {
        do {
            let header = try readHeader()
            if let owner = header?.owner, let bytes = defaults.data(forKey: DiscoveryJournal.key(for: owner)) {
                complete = try JSONDecoder().decode(JournalSnapshot.self, from: bytes).localImport != nil
            } else { complete = false }
            claimedBy = header?.owner
            blocked = header != nil && claimedBy == nil
            needsRetry = false
        } catch {
            blocked = true
            needsRetry = true
            throw error
        }
    }

    func retryIfLocked() {
        if needsRetry { try? refreshClaim() }
    }

    func shouldOffer(to owner: UUID?) -> Bool {
        guard let owner, !deferred.contains(owner) else { return false }
        return canImport(for: owner)
    }

    func canImport(for owner: UUID) -> Bool {
        guard !blocked, !complete else { return false }
        if let claimedBy { return claimedBy == owner }
        return hasOriginal
    }

    /// This device was used before accounts were required, or can't be read yet.
    var hasLegacyData: Bool { blocked || claimedBy != nil || hasOriginal }

    func hasBackup(for owner: UUID) -> Bool { !blocked && claimedBy == owner }

    func later(for owner: UUID) {
        guard !isImporting, canImport(for: owner) else { return }
        deferred.insert(owner)
        defaults.set(deferred.map(\.uuidString), forKey: "niche.importLater")
    }

    private func detectOriginal() -> Bool {
        do {
            let history = try TravelStore.guestHistory(in: directory)
            if !history.visits.isEmpty || !history.ranking.isEmpty { return true }
            let legacy = try workspace()
            let source = try guestJournal(legacy)
            return legacy?.profile != nil || defaults.data(forKey: "niche.quiz.guest") != nil ||
                !source.entries.isEmpty || source.readingProgress?.isEmpty == false || source.factRotations?.isEmpty == false
        } catch {
            // Offer retry without revealing any contents or replacing a damaged file.
            return true
        }
    }

    private func workspace() throws -> LegacyWorkspace? {
        guard let bytes = defaults.data(forKey: "niche.workspace.guest") else { return nil }
        let legacy = try JSONDecoder().decode(LegacyWorkspace.self, from: bytes)
        guard legacy.profile?.id == nil else { throw CocoaError(.fileReadCorruptFile) }
        return legacy
    }

    private func guestJournal(_ legacy: LegacyWorkspace?) throws -> JournalSnapshot {
        if let data = defaults.data(forKey: DiscoveryJournal.key(for: nil)) {
            return try JSONDecoder().decode(JournalSnapshot.self, from: data)
        }
        if let snapshot = legacy?.journalSnapshot { return snapshot }
        var snapshot = JournalSnapshot()
        for id in legacy?.saved ?? [] { snapshot.entries[id] = JournalEntry(countryId: id, saved: true) }
        for (index, id) in (legacy?.explored ?? []).enumerated() {
            var entry = snapshot.entries[id] ?? JournalEntry(countryId: id)
            entry.firstExploredAt = Date().timeIntervalSince1970 - Double(index)
            entry.lastExploredAt = entry.firstExploredAt
            snapshot.entries[id] = entry
        }
        return snapshot
    }

    func backup(for owner: UUID) throws -> Backup {
        guard hasBackup(for: owner) else { throw CancellationError() }
        return try verifiedBackup(for: owner)
    }

    private func verifiedBackup(for owner: UUID) throws -> Backup {
        let backup = try JSONDecoder().decode(Backup.self, from: Data(contentsOf: archive))
        guard backup.owner == owner else { throw CancellationError() }
        return backup
    }

    func photoURL(_ id: UUID, for owner: UUID) -> URL? {
        guard hasBackup(for: owner) else { return nil }
        return TravelPhotoStore.guestFile(id, in: albums)
    }

    private func claim(_ owner: UUID) throws -> Backup {
        // Recheck on disk immediately before the synchronous main-actor write.
        // A stale screen or a second scene cannot replace an existing claim.
        try refreshClaim()
        guard canImport(for: owner) else { throw CancellationError() }
        if claimedBy != nil { return try backup(for: owner) }
        let legacy = try workspace()
        let history = try TravelStore.guestHistory(in: directory)
        let quiz = try defaults.data(forKey: "niche.quiz.guest").map {
            try JSONDecoder().decode([String: QuizAttempt].self, from: $0)
        }
        let backup = Backup(owner: owner, journal: try guestJournal(legacy), profile: legacy?.profile,
                            quiz: quiz ?? [:], visits: history.visits, ranking: history.ranking,
                            photos: try TravelPhotoStore.guestAlbum(in: albums))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(backup).write(to: archive, options: [.atomic, .completeFileProtection])
        claimedBy = owner
        return backup
    }

    func confirm(for owner: UUID, journal: DiscoveryJournal, travel: TravelStore) async throws {
        let workspace = travel.workspaceID
        func checkOwner() throws {
            guard !Task.isCancelled, canImport(for: owner), journal.owner == owner,
                  travel.owner == owner, travel.workspaceID == workspace, travel.canAddSelectedCountries
            else { throw CancellationError() }
        }
        guard !isImporting else { throw CancellationError() }
        try checkOwner()
        isImporting = true
        defer { isImporting = false }
        let source = try claim(owner)
        // Check image integrity off the main actor. Bind the commit to this
        // exact sign-in even if the same Apple account signs back in.
        if !source.photos.isEmpty {
            let albums = albums
            try await Task.detached(priority: .userInitiated) {
                try TravelPhotoStore.validateGuestPhotos(source.photos, in: albums)
            }.value
            try checkOwner()
        }
        try travel.importGuestVisits(source.visits, ranking: source.ranking, album: source.photos, for: owner)
        try journal.importPrivateHistory(source.journal, for: owner)
        complete = true
    }

    @discardableResult
    func eraseIfClaimed(by owner: UUID) throws -> String? {
        deferred.remove(owner)
        defaults.set(deferred.map(\.uuidString), forKey: "niche.importLater")
        // A locked launch must not cause a later deletion to miss the archive.
        guard try readHeader()?.owner == owner else { return nil }
        let avatar = try verifiedBackup(for: owner).profile?.localAvatarID
        try TravelStore.removeFiles(in: directory, for: nil)
        // A tombstone prevents a stale preferences write from re-offering
        // private history to someone else after account deletion.
        try Data("{}".utf8).write(to: archive, options: [.atomic, .completeFileProtection])
        blocked = true
        needsRetry = false
        claimedBy = nil
        for key in ["niche.workspace.guest", DiscoveryJournal.key(for: nil), "niche.quiz.guest"] {
            defaults.removeObject(forKey: key)
        }
        return avatar
    }
}
