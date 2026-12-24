import Foundation
import Observation

/// The replay someone can watch before they have an account, and the trips it
/// found. Only countries and dates are kept, on this device, until sign-in puts
/// them in the Journal. They are never uploaded before that.
@MainActor @Observable
final class FirstReplay {
    private struct Draft: Codable {
        let savedAt: Date
        let trips: [ReplayTrip]
    }

    private static let welcomeKey = "niche.replay.welcome.v1"
    private static let lifetime: TimeInterval = 7 * 24 * 60 * 60
    private let defaults: UserDefaults
    private let file: URL
    /// The replay is on screen in place of the account gate.
    private(set) var isOpen = false
    private(set) var trips: [ReplayTrip] = []
    /// A choice at the gate. Declining never deletes anything already saved.
    var keepsTrips = true
    /// Trips that reached a new Journal in this session.
    private(set) var packed: Int?
    /// Trips an existing Journal doesn't have. They wait for a decision.
    private(set) var offered: [ReplayTrip] = []
    @ObservationIgnored private var offeredTo: UUID?

    init(defaults: UserDefaults, now: Date = .now) {
        self.defaults = defaults
        file = TravelStore.directory(for: defaults).appending(path: "first-replay.json")
        guard let data = try? Data(contentsOf: file) else { return }
        // A copy that can't be read is worth less than a fresh search.
        guard let draft = try? JSONDecoder().decode(Draft.self, from: data),
              (0..<Self.lifetime).contains(now.timeIntervalSince(draft.savedAt)) else { discard(); return }
        trips = draft.trips.filter { $0.visit.isValid(asOf: now) }
    }

    var wasWelcomed: Bool { defaults.bool(forKey: Self.welcomeKey) }

    func open() { isOpen = true }

    /// Leaving once is enough. The gate keeps a way back.
    func close() {
        isOpen = false
        defaults.set(true, forKey: Self.welcomeKey)
    }

    /// Keep what the person is looking at. The last list replaces the one before.
    func keep(_ list: [ReplayTrip], now: Date = .now) {
        trips = list
        keepsTrips = true
        guard !list.isEmpty else { discard(); return }
        do {
            var folder = file.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try JSONEncoder().encode(Draft(savedAt: now, trips: list))
                .write(to: file, options: [.atomic, .completeFileProtection])
            folder = file
            try? folder.setResourceValues(values)
        } catch {
            // The list still works until the app closes.
        }
    }

    func discard() {
        trips = []
        try? FileManager.default.removeItem(at: file)
    }

    /// Call after a completed sync, when it is known what the account holds.
    /// A new Journal receives every trip at once. An existing one only gets an
    /// offer, and never for a trip that may already be there.
    func claim(for owner: UUID, in travel: TravelStore) {
        if offeredTo != owner { offered = []; offeredTo = nil; packed = nil }
        guard !trips.isEmpty, travel.owner == owner, travel.canAddSelectedCountries else { return }
        guard keepsTrips else { discard(); return }
        if !travel.hasHistory {
            guard let count = travel.addSelectedCountries(trips.map(\.visit), for: owner) else { return }
            offeredTo = owner
            packed = count
            discard()
            return
        }
        let missing = Self.missing(from: travel, trips)
        offeredTo = owner
        offered = missing
        discard()
    }

    static func missing(from travel: TravelStore, _ trips: [ReplayTrip]) -> [ReplayTrip] {
        let unsettled = Set(travel.conflicts.map(\.countryId))
        let saved = Dictionary(grouping: travel.visits, by: \.countryId)
        return trips.filter { trip in
            guard !trip.isHome, !unsettled.contains(trip.country) else { return false }
            let window = trip.visit.photoWindow
            return !saved[trip.country, default: []].contains { PhotoVisitWindow.mayOverlap($0.photoWindow, window) }
        }
    }

    /// Check again at the moment of saving. The Journal may have synced since.
    func accept(_ list: [ReplayTrip], in travel: TravelStore) -> Bool {
        guard let owner = offeredTo, travel.owner == owner else { return false }
        let fresh = Self.missing(from: travel, list), countries = Set(fresh.map(\.country))
        let reviewed = Dictionary(grouping: travel.visits.filter { countries.contains($0.countryId) }, by: \.countryId)
        guard travel.addSelectedCountries(fresh.map(\.visit), for: owner, reviewed: reviewed) != nil else { return false }
        offered = []
        return true
    }

    func decline() { offered = [] }

    func offer(for owner: UUID) -> [ReplayTrip] { offeredTo == owner ? offered : [] }
    func packed(for owner: UUID) -> Int? { offeredTo == owner ? packed : nil }

    /// Everything from this device's search goes when an account or its local
    /// data is erased. The welcome itself does not come back.
    func erase() {
        discard()
        offered = []
        offeredTo = nil
        packed = nil
        isOpen = false
    }
}
