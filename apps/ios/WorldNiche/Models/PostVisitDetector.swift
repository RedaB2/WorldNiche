import Foundation

/// Ephemeral input only. No coordinate, accuracy or speed is part of detector state.
nonisolated struct PostVisitSample: Sendable {
    let latitude: Double
    let longitude: Double
    let horizontalAccuracy: Double
    let timestamp: Date
    let speed: Double
    let reducedAccuracy: Bool

    init(latitude: Double, longitude: Double, horizontalAccuracy: Double, timestamp: Date,
         speed: Double = -1, reducedAccuracy: Bool = false) {
        self.latitude = latitude
        self.longitude = longitude
        self.horizontalAccuracy = horizontalAccuracy
        self.timestamp = timestamp
        self.speed = speed
        self.reducedAccuracy = reducedAccuracy
    }
}

/// One active stay and only the short windows in which a quick return
/// could still cancel a departure. The service owns scheduled notifications.
nonisolated struct PostVisitDetector: Codable, Equatable, Sendable {
    private static let timing: (stay: TimeInterval, delay: TimeInterval) = {
        #if DEBUG && (targetEnvironment(simulator) || POST_VISIT_CHECKS)
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-worldniche-post-visits"), args.indices.contains(i + 1) {
            switch args[i + 1] {
            case "live", "simulated": return (5, 7)
            case "simulated-cold": return (5, 15)
            default: break
            }
        }
        #endif
        return (3 * 60 * 60, 20 * 60)
    }()
    static let minimumStay = timing.stay
    static let delay = timing.delay
    static let maximumGap: TimeInterval = 30 * 86_400

    struct Departure: Codable, Equatable, Identifiable, Sendable {
        let id: UUID
        let countryID: String
        let since: Date
        let departedAt: Date
        let due: Date

        init(id: UUID = UUID(), countryID: String, since: Date, departedAt: Date, due: Date) {
            self.id = id
            self.countryID = countryID
            self.since = since
            self.departedAt = departedAt
            self.due = due
        }
    }

    private struct Stay: Codable, Equatable {
        let countryID: String
        let since: Date
        var logged = false
    }

    private struct Window: Codable, Equatable {
        var eventID: UUID?
        let countryID: String
        let since: Date
        let due: Date
    }

    private struct State: Codable, Equatable {
        let home: String
        var current: Stay
        var lastReliable: Date
        var windows: [Window] = []
    }

    // Earlier arrival-only records lack a stay start and explicit home.
    // Decode those records as a fresh baseline without inferring a trip.
    private var state: State?
    init() {}

    var currentCountryID: String? { state?.current.countryID }
    var currentSince: Date? { state?.current.since }

    /// Compare only requests whose deadline is still ahead. Once due, the
    /// notification and any later response belong to the service's queue.
    func isPending(_ id: UUID) -> Bool {
        state?.windows.contains { $0.eventID == id } == true
    }

    mutating func advance(to now: Date) {
        guard let last = state?.lastReliable else { return }
        if now.timeIntervalSince(last) >= Self.maximumGap {
            state = nil
        } else {
            state?.windows.removeAll { now >= $0.due }
        }
    }

    mutating func markCurrentLogged() {
        state?.current.logged = true
    }

    mutating func suppress(_ id: UUID) {
        guard let index = state?.windows.firstIndex(where: { $0.eventID == id }) else { return }
        // Preserve the logged stay if a border crossing is reversed.
        state?.windows[index].eventID = nil
    }

    /// A reliable change of country ends the previous stay. Only log entries
    /// made during that stay belong in logged. A past visit never vetoes a return.
    mutating func observe(_ sample: PostVisitSample, index: PhotoCountryIndex, now: Date = .now,
                          home: String?, logged: Set<String> = []) -> Departure? {
        guard let home, let homeID = CountryRepository.country(id: home)?.id else {
            state = nil
            return nil
        }
        if state?.home != homeID { state = nil }
        let time = sample.timestamp
        guard (0...300).contains(now.timeIntervalSince(time)),
              state.map({ time > $0.lastReliable }) ?? true,
              let country = index.stopCountry(for: sample) else { return nil }

        advance(to: now)
        guard var active = state else {
            state = State(home: homeID, current: Stay(countryID: country, since: time), lastReliable: time)
            return nil
        }
        active.lastReliable = time
        if logged.contains(active.current.countryID) { active.current.logged = true }
        guard active.current.countryID != country else {
            state = active
            return nil
        }

        let previous = active.current
        if let index = active.windows.firstIndex(where: { $0.countryID == country }) {
            let returning = active.windows.remove(at: index)
            active.current = Stay(countryID: country, since: returning.since, logged: returning.eventID == nil)
        } else {
            active.current = Stay(countryID: country, since: time)
        }
        defer { state = active }

        guard previous.countryID != homeID,
              previous.logged || time.timeIntervalSince(previous.since) >= Self.minimumStay else { return nil }
        let due = time.addingTimeInterval(Self.delay)
        let id = previous.logged ? nil : UUID()
        active.windows.append(Window(eventID: id, countryID: previous.countryID, since: previous.since, due: due))
        guard let id else { return nil }
        return Departure(id: id, countryID: previous.countryID, since: previous.since, departedAt: time, due: due)
    }
}

private extension PhotoCountryIndex {
    /// Screen the center and two uncertainty rings against the same offline
    /// boundaries. This is conservative sampling, not proof of a border crossing.
    func stopCountry(for sample: PostVisitSample) -> String? {
        let accuracy = sample.horizontalAccuracy
        guard accuracy > 0, accuracy <= (sample.reducedAccuracy ? 10_000 : 3_000),
              sample.speed == -1 || (0..<12).contains(sample.speed),
              let id = countryID(latitude: sample.latitude, longitude: sample.longitude) else { return nil }

        // Add a margin for simplified map geometry even on a precise fix.
        let radius = max(accuracy * 2, sample.reducedAccuracy ? 5_000 : 1_500)
        let phi = sample.latitude * .pi / 180
        let sinPhi = sin(phi), cosPhi = cos(phi)
        for distance in [radius / 2, radius] {
            let angle = distance / 6_371_000
            let sine = sin(angle), cosine = cos(angle)
            for step in 0..<16 {
                let bearing = Double(step) * .pi / 8
                let sinLat = sinPhi * cosine + cosPhi * sine * cos(bearing)
                let lat = asin(min(1, max(-1, sinLat))) * 180 / .pi
                let offset = atan2(sin(bearing) * sine * cosPhi, cosine - sinPhi * sinLat) * 180 / .pi
                let lon = (sample.longitude + offset + 540).truncatingRemainder(dividingBy: 360) - 180
                guard countryID(latitude: lat, longitude: lon) == id else { return nil }
            }
        }
        return id
    }
}
