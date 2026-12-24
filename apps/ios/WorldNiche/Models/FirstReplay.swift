import Foundation
import Observation

/// The replay someone can watch before they have an account, and the trips it
/// found. Only countries and dates are kept, on this device, until sign-in puts
/// them in the Journal. They are never uploaded before that.
@MainActor @Observable
final class FirstReplay {
    private struct Draft: Codable {
        let id: UUID
        let savedAt: Date
        var trips: [ReplayTrip]
        var keeps = true
        /// The first account to sign in afterward. Nobody else ever gets the list.
        var owner: UUID?

        func isCurrent(_ now: Date) -> Bool { (0..<FirstReplay.lifetime).contains(now.timeIntervalSince(savedAt)) }
    }

    private static let welcomeKey = "niche.replay.welcome.v1"
    /// Names the one file that counts. Removing the name is enough to forget the
    /// list, even if the file itself can't be deleted yet.
    private static let draftKey = "niche.replay.draft.v1"
    nonisolated private static let lifetime: TimeInterval = 7 * 24 * 60 * 60
    private let defaults: UserDefaults
    private let file: URL
    /// The replay is on screen in place of the account gate.
    private(set) var isOpen = false
    private var draft: Draft?
    /// Trips that reached a new Journal in this session, and whose it is.
    private var saved: (owner: UUID, count: Int)?
    /// Trips an existing Journal doesn't have. They wait for a decision.
    private var offered: (owner: UUID, trips: [ReplayTrip])?

    init(defaults: UserDefaults, now: Date = .now) {
        self.defaults = defaults
        file = TravelStore.directory(for: defaults).appending(path: "first-replay.json")
        guard let data = try? Data(contentsOf: file) else { return }
        // A copy that can't be read is worth less than a fresh search.
        guard var read = try? JSONDecoder().decode(Draft.self, from: data),
              read.id.uuidString == defaults.string(forKey: Self.draftKey), read.isCurrent(now) else { discard(); return }
        read.trips.removeAll { !$0.visit.isValid(asOf: now) }
        draft = read.trips.isEmpty ? nil : read
    }

    // MARK: The welcome

    var wasWelcomed: Bool { defaults.bool(forKey: Self.welcomeKey) }

    func open() { isOpen = true }

    /// Leaving once is enough. The gate keeps a way back.
    func close() {
        isOpen = false
        defaults.set(true, forKey: Self.welcomeKey)
    }

    // MARK: Before an account

    /// Trips nobody has signed in with yet.
    var trips: [ReplayTrip] { draft?.owner == nil ? draft?.trips ?? [] : [] }

    /// A choice at the gate. Declining never deletes anything already saved.
    var keepsTrips: Bool {
        get { draft?.keeps ?? true }
        set {
            guard draft != nil, draft?.owner == nil else { return }
            draft?.keeps = newValue
            store()
        }
    }

    /// Keep what the person is looking at. The last list replaces the one before.
    func keep(_ list: [ReplayTrip], now: Date = .now) {
        let list = ReplayTrips.settled(list)
        guard !list.isEmpty else { discard(); return }
        // Editing or watching again must not turn a declined import back on.
        offered = nil
        draft = Draft(id: UUID(), savedAt: now, trips: list, keeps: keepsTrips)
        store()
    }

    private func store() {
        guard let draft else { return }
        do {
            var folder = file.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try JSONEncoder().encode(draft).write(to: file, options: [.atomic, .completeFileProtection])
            defaults.set(draft.id.uuidString, forKey: Self.draftKey)
            folder = file
            try? folder.setResourceValues(values)
        } catch {
            // The list still works until the app closes. An older copy must not
            // come back with choices that have changed since.
            defaults.removeObject(forKey: Self.draftKey)
        }
    }

    func discard() {
        draft = nil
        offered = nil
        defaults.removeObject(forKey: Self.draftKey)
        try? FileManager.default.removeItem(at: file)
    }

    /// An open app outlives the week too.
    func expire(now: Date = .now) {
        if let draft, !draft.isCurrent(now) { discard() }
    }

    // MARK: With an account

    /// Call as soon as Apple confirms who signed in, before any other request.
    /// From here on the list belongs to that account, or to nobody.
    func bind(to owner: UUID, now: Date = .now) {
        expire(now: now)
        guard let draft else { return }
        guard draft.keeps, draft.owner == nil || draft.owner == owner else { discard(); return }
        self.draft?.owner = owner
        store()
    }

    /// Trips on their way into this account's Journal.
    func isWaiting(for owner: UUID) -> Bool { draft?.owner == owner }

    /// Call after a sync has completed in this session, when it is known what
    /// the account holds. A new Journal receives every trip at once. An existing
    /// one, or one that connected friends can see, only gets an offer.
    func claim(for owner: UUID, in travel: TravelStore, asking: Bool = false, now: Date = .now) {
        expire(now: now)
        guard let draft, draft.owner == owner, travel.owner == owner, travel.isUpToDate else { return }
        if !asking, !travel.hasHistory {
            guard let count = travel.addSelectedCountries(draft.trips.map(\.visit), for: owner) else { return }
            saved = (owner, count)
            discard()
            return
        }
        // The list stays on the device until someone decides, so closing the
        // app is not an answer.
        let missing = Self.missing(from: travel, draft.trips)
        if missing.isEmpty { discard() } else { offered = (owner, missing) }
    }

    static func missing(from travel: TravelStore, _ trips: [ReplayTrip]) -> [ReplayTrip] {
        let unsettled = Set(travel.conflicts.map(\.countryId))
        let saved = Dictionary(grouping: travel.visits, by: \.countryId).mapValues { $0.map(\.photoWindow) }
        return trips.filter { trip in
            guard !trip.isHome, !unsettled.contains(trip.country) else { return false }
            return !saved[trip.country, default: []].contains { trip.mayBe($0) }
        }
    }

    /// Check again at the moment of saving. The Journal may have synced since.
    func accept(_ list: [ReplayTrip], in travel: TravelStore) -> Bool {
        expire()
        guard let offered, draft?.owner == offered.owner, travel.owner == offered.owner else { return false }
        // A sheet from an earlier replay can finish dismissing after an account switch.
        let ids = Set(list.map(\.id))
        let selected = offered.trips.filter { ids.contains($0.id) }
        guard !selected.isEmpty, selected.count == ids.count else { return false }
        let fresh = Self.missing(from: travel, selected), countries = Set(fresh.map(\.country))
        let reviewed = Dictionary(grouping: travel.visits.filter { countries.contains($0.countryId) }, by: \.countryId)
        guard travel.addSelectedCountries(fresh.map(\.visit), for: offered.owner, reviewed: reviewed) != nil else { return false }
        decline()
        return true
    }

    func decline() {
        guard offered != nil else { return }
        discard()
    }

    func offer(for owner: UUID) -> [ReplayTrip] { offered?.owner == owner ? offered?.trips ?? [] : [] }
    func packed(for owner: UUID) -> Int? { saved?.owner == owner ? saved?.count : nil }

    /// Everything from this device's search goes when an account or its local
    /// data is erased. The welcome itself does not come back.
    func erase() {
        discard()
        saved = nil
        isOpen = false
    }
}
