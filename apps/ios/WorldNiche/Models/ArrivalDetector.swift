import Foundation

/// Ephemeral input only. No coordinate, accuracy or speed is part of detector state.
nonisolated struct ArrivalSample: Sendable {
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

/// Keep one detector per enabled account. It can suggest an arrival, never a visit.
nonisolated struct ArrivalDetector: Codable, Equatable, Sendable {
    static let dwell: TimeInterval = {
        #if DEBUG && targetEnvironment(simulator)
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-worldniche-arrivals"), args.indices.contains(i + 1), args[i + 1] == "live" {
            return 5
        }
        #endif
        return 20 * 60
    }()
    private static let day: TimeInterval = 24 * 60 * 60

    private struct Candidate: Codable, Equatable {
        let countryID: String
        let since: Date
    }

    private(set) var currentCountryID: String?
    private var candidate: Candidate?
    private var lastSampleAt: Date?
    private var quietUntil: Date?

    init() {}

    var candidateCountryID: String? { candidate?.countryID }
    var confirmationDue: Date? { candidate?.since.addingTimeInterval(Self.dwell) }

    /// The deadline is a hint to request a fresh fix when active. A timer alone
    /// cannot confirm an arrival. Passive updates may arrive hours apart.
    mutating func observe(_ sample: ArrivalSample, index: PhotoCountryIndex, now: Date = .now,
                          visited: Set<String>, suppressed: Set<String> = []) -> String? {
        let time = sample.timestamp
        guard (0...300).contains(now.timeIntervalSince(time)),
              lastSampleAt.map({ time > $0 }) ?? true else { return nil }
        lastSampleAt = time
        guard let country = index.arrivalCountry(for: sample) else {
            candidate = nil
            return nil
        }
        guard let currentCountryID else {
            self.currentCountryID = country
            return nil
        }
        guard country != currentCountryID else {
            candidate = nil
            return nil
        }
        guard let candidate, candidate.countryID == country,
              time.timeIntervalSince(candidate.since) <= Self.day else {
            self.candidate = Candidate(countryID: country, since: time)
            return nil
        }
        guard time.timeIntervalSince(candidate.since) >= Self.dwell else { return nil }

        // Confirm the transition even when quiet. Removing a visit or changing
        // preferences while still there must not replay an old arrival.
        self.currentCountryID = country
        self.candidate = nil
        guard !visited.contains(country), !suppressed.contains(country),
              quietUntil.map({ time >= $0 }) ?? true else { return nil }
        // One global cooldown keeps no list of countries or previous alerts.
        quietUntil = now.addingTimeInterval(Self.day)
        return country
    }
}

private extension PhotoCountryIndex {
    /// Screen the center and two uncertainty rings against the same offline
    /// boundaries. This is conservative sampling, not proof of a border crossing.
    func arrivalCountry(for sample: ArrivalSample) -> String? {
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
