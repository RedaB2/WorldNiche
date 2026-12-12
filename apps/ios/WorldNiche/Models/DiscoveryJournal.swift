import Foundation
import Observation

struct JournalEntry: Codable, Identifiable, Equatable, Sendable {
    var countryId: String
    var saved = false
    var note = ""
    var firstExploredAt: TimeInterval?
    var lastExploredAt: TimeInterval?
    var savedUpdatedAt: TimeInterval?
    var noteUpdatedAt: TimeInterval?
    var updatedAt: TimeInterval?
    var id: String { countryId }
}

struct JournalChange: Codable, Equatable, Sendable {
    let countryId: String
    let field: String
    let sequence: Int64
    var saved: Bool?
    var note: String?
    var firstExploredAt: TimeInterval?
    var lastExploredAt: TimeInterval?
    var key: String { "\(countryId).\(field)" }
}

struct FactRotation: Codable, Equatable, Sendable {
    private(set) var seenIDs: [String] = []
    private(set) var selectedDay: DateComponents?

    mutating func select(from ids: [String], advance: Bool, now: Date, calendar: Calendar) {
        let previous = seenIDs.last
        seenIDs.removeAll { !ids.contains($0) }
        guard !ids.isEmpty else { selectedDay = nil; return }
        let today = calendar.dateComponents([.era, .year, .month, .day], from: now)
        if !advance, let previous, ids.contains(previous),
           selectedDay == today { return }
        if let unseen = ids.first(where: { !seenIDs.contains($0) }) {
            seenIDs.append(unseen)
        } else {
            seenIDs = [ids.first(where: { $0 != previous }) ?? ids[0]]
        }
        selectedDay = today
    }
}

struct JournalSnapshot: Codable, Sendable {
    var deviceId = UUID()
    var sequence: Int64 = 0
    var entries: [String: JournalEntry] = [:]
    var pending: [String: JournalChange] = [:]
    // Optional so journals from before reading progress still decode without a migration.
    var readingProgress: [String: CountryReadingProgress]?
    var factRotations: [String: FactRotation]?
    // Presence is also the import receipt. These fields have no server clock.
    var localImport: Set<String>?
}

struct JournalSyncResult: Decodable, Sendable { let entries: [JournalEntry] }

@MainActor @Observable
final class DiscoveryJournal {
    static let noteLimit = 4000
    private(set) var snapshot: JournalSnapshot
    private(set) var revision = UUID()
    private let defaults: UserDefaults
    private(set) var owner: UUID?
    private var suspended = false
    private static let prefix = "niche.journal.v3."
    static func key(for owner: UUID?) -> String { prefix + (owner?.uuidString ?? "guest") }
    var hasLocalImport: Bool { snapshot.localImport?.isEmpty == false }

    var savedIDs: Set<String> { Set(snapshot.entries.values.filter(\.saved).map(\.countryId)) }
    var visitedIDs: [String] {
        snapshot.entries.values.filter { $0.lastExploredAt != nil }
            .sorted { ($0.lastExploredAt ?? 0) == ($1.lastExploredAt ?? 0) ? $0.countryId < $1.countryId : ($0.lastExploredAt ?? 0) > ($1.lastExploredAt ?? 0) }
            .map(\.countryId)
    }
    var pendingChanges: [JournalChange] { snapshot.pending.values.sorted { $0.sequence < $1.sequence } }
    var hasPendingChanges: Bool { !snapshot.pending.isEmpty }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        snapshot = JournalSnapshot()
        // Read the previous app's active identity before a Keychain result can
        // change it. Never reassign a global snapshot on a later account switch.
        struct Identity: Decodable { let id: UUID? }
        let profile = defaults.data(forKey: "niche.profile").flatMap { try? JSONDecoder().decode(Identity.self, from: $0) }
        let previous = defaults.string(forKey: "niche.localOwnerID").flatMap(UUID.init(uuidString:)) ?? profile?.id
        let legacy = "niche.journal.v2"
        if let data = defaults.data(forKey: legacy) {
            let key = Self.key(for: previous)
            // The old switch saved the previous workspace before it changed
            // the owner key. A crash in between can leave that journal active.
            struct LegacyOwner: Decodable { let journalSnapshot: JournalSnapshot? }
            let prefix = "niche.workspace."
            let expected = prefix + (previous?.uuidString ?? "guest")
            let old = try? JSONDecoder().decode(JournalSnapshot.self, from: data)
            let belongsElsewhere = defaults.dictionaryRepresentation().keys.contains { name in
                guard name.hasPrefix(prefix), name != expected, let bytes = defaults.data(forKey: name),
                      let other = try? JSONDecoder().decode(LegacyOwner.self, from: bytes) else { return false }
                return other.journalSnapshot?.deviceId == old?.deviceId
            }
            if defaults.data(forKey: key) == nil,
               (profile?.id == nil || profile?.id == previous),
               old != nil, !belongsElsewhere {
                defaults.set(data, forKey: key)
            } else if defaults.data(forKey: key) != data {
                // An unreadable or ambiguous old snapshot stays quarantined.
                defaults.set(data, forKey: "niche.journal.recovery." + (previous?.uuidString ?? "guest"))
            }
            defaults.removeObject(forKey: legacy)
        } else if defaults.data(forKey: Self.key(for: nil)) == nil {
            restoreLegacy(saved: defaults.stringArray(forKey: "niche.saved") ?? [],
                          explored: defaults.stringArray(forKey: "niche.visited") ?? [])
        }
        defaults.removeObject(forKey: "niche.saved")
        defaults.removeObject(forKey: "niche.visited")
        activate(previous)
    }

    func activate(_ owner: UUID?, fallback: JournalSnapshot? = nil, saved: [String] = [], explored: [String] = []) {
        suspended = false
        self.owner = owner
        revision = UUID()
        if let data = defaults.data(forKey: Self.key(for: owner)),
           let stored = try? JSONDecoder().decode(JournalSnapshot.self, from: data) {
            snapshot = stored
        } else if let fallback {
            restore(fallback)
        } else {
            snapshot = JournalSnapshot()
            restoreLegacy(saved: saved, explored: explored)
        }
    }

    func suspend() {
        suspended = true
        owner = nil
        snapshot = JournalSnapshot()
        revision = UUID()
    }

    func erase(_ target: UUID?) {
        defaults.removeObject(forKey: Self.key(for: target))
        defaults.removeObject(forKey: "niche.journal.recovery." + (target?.uuidString ?? "guest"))
        if owner == target { suspend() }
    }

    func entry(for id: String) -> JournalEntry? { snapshot.entries[id] }
    func note(for id: String) -> String { snapshot.entries[id]?.note ?? "" }

    func readingProgress(for id: String) -> CountryReadingProgress {
        snapshot.readingProgress?[id] ?? CountryReadingProgress()
    }

    func displayedFact(for country: Country, from facts: [HistoricalFact]) -> HistoricalFact? {
        let selectedID = snapshot.factRotations?[country.id]?.seenIDs.last
        return facts.first { $0.id == selectedID } ?? facts.first
    }

    func selectFact(for country: Country, from facts: [HistoricalFact], advance: Bool = false, now: Date = Date(), calendar: Calendar = .current) {
        guard !suspended else { return }
        var history = snapshot.factRotations?[country.id] ?? FactRotation()
        history.select(from: facts.map(\.id), advance: advance, now: now, calendar: calendar)
        guard history != snapshot.factRotations?[country.id] else { return }
        if snapshot.factRotations == nil { snapshot.factRotations = [:] }
        snapshot.factRotations?[country.id] = history
        persist()
    }

    func saveReadingProgress(_ progress: CountryReadingProgress, for country: Country) {
        guard !suspended else { return }
        guard !visitedIDs.contains(country.id), progress.fraction > readingProgress(for: country.id).fraction else { return }
        if snapshot.readingProgress == nil { snapshot.readingProgress = [:] }
        snapshot.readingProgress?[country.id] = progress
        // Partial reading stays in this account's local workspace, outside the social sync queue.
        persist()
    }

    @discardableResult
    func completeExploration(_ country: Country) -> Bool {
        guard !suspended else { return false }
        guard !visitedIDs.contains(country.id), readingProgress(for: country.id).isReady else { return false }
        visit(country)
        return true
    }

    func toggleSaved(_ country: Country) {
        guard !suspended else { return }
        var entry = snapshot.entries[country.id] ?? JournalEntry(countryId: country.id)
        entry.saved.toggle()
        entry.savedUpdatedAt = Date().timeIntervalSince1970
        snapshot.entries[country.id] = entry
        queue(JournalChange(countryId: country.id, field: "saved", sequence: nextSequence(), saved: entry.saved))
    }

    func saveNote(_ text: String, for country: Country) {
        guard !suspended else { return }
        let text = String(String.UnicodeScalarView(text.unicodeScalars.prefix(Self.noteLimit)))
        guard note(for: country.id) != text else { return }
        var entry = snapshot.entries[country.id] ?? JournalEntry(countryId: country.id)
        entry.note = text
        entry.noteUpdatedAt = Date().timeIntervalSince1970
        snapshot.entries[country.id] = entry
        queue(JournalChange(countryId: country.id, field: "note", sequence: nextSequence(), note: text))
    }

    func visit(_ country: Country, now: Date = Date()) {
        guard !suspended else { return }
        var entry = snapshot.entries[country.id] ?? JournalEntry(countryId: country.id)
        // Reopening a sheet or refreshing feeds is not another exploration.
        if let last = entry.lastExploredAt, now.timeIntervalSince1970 - last < 60 { return }
        if snapshot.localImport?.contains("\(country.id).explored") == true { entry.firstExploredAt = nil }
        entry.firstExploredAt = entry.firstExploredAt ?? now.timeIntervalSince1970
        entry.lastExploredAt = now.timeIntervalSince1970
        snapshot.entries[country.id] = entry
        queue(JournalChange(countryId: country.id, field: "explored", sequence: nextSequence(),
                            firstExploredAt: entry.firstExploredAt, lastExploredAt: entry.lastExploredAt))
    }

    func mergeExplored(_ ids: [String]) {
        guard !suspended else { return }
        for id in ids where snapshot.entries[id]?.lastExploredAt == nil {
            if let country = CountryRepository.country(id: id) { visit(country) }
        }
    }

    func apply(_ remote: [JournalEntry], acknowledging sent: [JournalChange]) {
        guard !suspended else { return }
        for change in sent where snapshot.pending[change.key]?.sequence == change.sequence {
            snapshot.pending.removeValue(forKey: change.key)
        }
        for var entry in remote where CountryRepository.country(id: entry.countryId) != nil {
            if let local = snapshot.entries[entry.countryId] {
                if hasLocalImport { fillMissingFields(in: &entry, from: local, importing: false) }
                if snapshot.pending["\(entry.countryId).saved"] != nil { entry.saved = local.saved; entry.savedUpdatedAt = local.savedUpdatedAt }
                if snapshot.pending["\(entry.countryId).note"] != nil { entry.note = local.note; entry.noteUpdatedAt = local.noteUpdatedAt }
                if snapshot.pending["\(entry.countryId).explored"] != nil {
                    entry.firstExploredAt = [entry.firstExploredAt, local.firstExploredAt].compactMap { $0 }.min()
                    entry.lastExploredAt = [entry.lastExploredAt, local.lastExploredAt].compactMap { $0 }.max()
                }
            }
            snapshot.entries[entry.countryId] = entry
        }
        persist()
    }

    // The journal RPC can replace an account note and project explorations to
    // friends. Keep guest fields local until a deliberate new edit. Populated
    // account fields (including explicit removals) always take precedence.
    private func fillMissingFields(in entry: inout JournalEntry, from source: JournalEntry, importing: Bool) {
        let id = entry.countryId
        func keep(_ field: String, if available: Bool) -> Bool {
            let key = "\(id).\(field)"
            guard available, snapshot.pending[key] == nil else {
                snapshot.localImport?.remove(key)
                return false
            }
            if importing { snapshot.localImport?.insert(key) }
            return snapshot.localImport?.contains(key) == true
        }
        if keep("saved", if: !entry.saved && entry.savedUpdatedAt == nil && source.saved) {
            entry.saved = true
            entry.savedUpdatedAt = source.savedUpdatedAt
        }
        if keep("note", if: entry.note.isEmpty && entry.noteUpdatedAt == nil && !source.note.isEmpty) {
            entry.note = source.note
            entry.noteUpdatedAt = source.noteUpdatedAt
        }
        if keep("explored", if: entry.lastExploredAt == nil && source.lastExploredAt != nil) {
            entry.firstExploredAt = source.firstExploredAt
            entry.lastExploredAt = source.lastExploredAt
        }
    }

    func importPrivateHistory(_ guest: JournalSnapshot, for target: UUID) throws {
        guard target == owner else { throw CancellationError() }
        guard snapshot.localImport == nil else { return }
        snapshot.localImport = []
        for (id, source) in guest.entries where source.countryId == id && CountryRepository.country(id: id) != nil {
            var entry = snapshot.entries[id] ?? JournalEntry(countryId: id)
            fillMissingFields(in: &entry, from: source, importing: true)
            snapshot.entries[id] = entry
        }
        if let progress = guest.readingProgress {
            snapshot.readingProgress = (snapshot.readingProgress ?? [:]).merging(progress) { local, guest in
                local.fraction >= guest.fraction ? local : guest
            }
        }
        if let rotations = guest.factRotations {
            snapshot.factRotations = (snapshot.factRotations ?? [:]).merging(rotations) { local, _ in local }
        }
        revision = UUID()
        persist()
    }

    func restore(_ value: JournalSnapshot) {
        guard !suspended else { return }
        snapshot = value
        revision = UUID()
        persist()
    }

    func restoreLegacy(saved: [String], explored: [String]) {
        guard !suspended else { return }
        for id in saved where !savedIDs.contains(id) {
            if let country = CountryRepository.country(id: id) { toggleSaved(country) }
        }
        for (offset, id) in explored.enumerated() {
            if let country = CountryRepository.country(id: id) { visit(country, now: Date().addingTimeInterval(-Double(offset))) }
        }
    }

    func clear() {
        guard !suspended else { return }
        snapshot = JournalSnapshot()
        revision = UUID()
        defaults.removeObject(forKey: "niche.saved")
        defaults.removeObject(forKey: "niche.visited")
        persist()
    }

    private func nextSequence() -> Int64 { snapshot.sequence += 1; return snapshot.sequence }
    private func queue(_ change: JournalChange) {
        snapshot.localImport?.remove(change.key)
        snapshot.pending[change.key] = change
        revision = UUID()
        persist()
    }
    private func persist() {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults.set(data, forKey: Self.key(for: owner))
    }
}
