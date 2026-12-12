import Foundation

/// Bounded, local suggestions. A reminder refers to a stop by random ID,
/// never to a country supplied by a notification or deep link.
nonisolated struct PostVisitQueue: Codable, Equatable, Sendable {
    typealias Stop = PostVisitDetector.Departure
    static let limit = 6
    static let lifetime: TimeInterval = 7 * 86_400
    static let prefix = "worldniche.postvisit."

    let home: String
    private(set) var stops: [Stop] = []
    private var detector = PostVisitDetector()
    // Only an exact save from a previous reminder can be mistaken for a
    // manual entry on a return trip. Keep it with that stay or pending stop.
    private var earlierEntries: [String: Date]?

    init(home: String) { self.home = home }

    func ready(_ identifier: String, now: Date) -> Stop? {
        stops.first {
            $0.notificationID == identifier && $0.countryID != home &&
            $0.due <= now && $0.due.addingTimeInterval(Self.lifetime) > now
        }
    }

    mutating func discard(_ id: UUID) {
        detector.suppress(id)
        stops.removeAll { $0.id == id }
        pruneEarlierEntries()
    }

    mutating func clear() {
        self = Self(home: home)
    }

    func earlierReminderEntry(countryID: String) -> Date? { earlierEntries?[countryID] }

    mutating func recordedReminder(countryID: String, since: Date, createdAt: Date) {
        guard countryID != home, createdAt >= since else { return }
        if let stop = stops.first(where: { $0.countryID == countryID && $0.since == since }) {
            discard(stop.id)
        }
        guard hasStay(in: countryID, after: since, by: createdAt) else { return }
        if earlierEntries == nil { earlierEntries = [:] }
        earlierEntries?[countryID] = createdAt
    }

    private func hasStay(in country: String, after previous: Date, by date: Date) -> Bool {
        if detector.currentCountryID == country, let since = detector.currentSince,
           previous < since, since <= date { return true }
        return stops.contains { $0.countryID == country && previous < $0.since && $0.since <= date }
    }

    private mutating func pruneEarlierEntries() {
        guard let earlierEntries else { return }
        let retained = earlierEntries.filter { hasStay(in: $0.key, after: .distantPast, by: $0.value) }
        self.earlierEntries = retained.isEmpty ? nil : retained
    }

    /// Creation times are used only to suppress redundant suggestions. They
    /// never set travel dates or change the records in the journal.
    mutating func reconcile(logged: [String: Date], now: Date) {
        detector.advance(to: now)
        pruneEarlierEntries()
        if let id = detector.currentCountryID, let since = detector.currentSince,
           let added = logged[id], added >= since, added != earlierEntries?[id] {
            detector.markCurrentLogged()
        }
        for stop in stops {
            let expired = now.timeIntervalSince(stop.due) >= Self.lifetime
            let cancelled = now < stop.due && !detector.isPending(stop.id)
            let added = logged[stop.countryID]
            let manual = added != earlierEntries?[stop.countryID] && (added ?? .distantPast) >= stop.since
            if stop.countryID == home || expired || cancelled || manual {
                discard(stop.id)
            }
        }
    }

    mutating func observe(_ sample: PostVisitSample, index: PhotoCountryIndex, now: Date,
                          logged: [String: Date]) -> Stop? {
        reconcile(logged: logged, now: now)
        let departure = detector.observe(sample, index: index, now: now, home: home)
        if let departure {
            // A later departure supersedes an unanswered reminder for the
            // same country. Other countries keep their own deadlines.
            stops.removeAll { $0.countryID == departure.countryID }
            stops.append(departure)
            if stops.count > Self.limit { stops.removeFirst() }
        }
        reconcile(logged: logged, now: now)
        return departure.flatMap { stop in stops.contains(stop) ? stop : nil }
    }
}

extension PostVisitDetector.Departure {
    nonisolated var notificationID: String { PostVisitQueue.prefix + id.uuidString }
}
