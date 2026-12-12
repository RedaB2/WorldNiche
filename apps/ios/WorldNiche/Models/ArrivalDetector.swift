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
    private static let normalDwell: TimeInterval = 20 * 60
    static let dwell: TimeInterval = {
        #if DEBUG && targetEnvironment(simulator)
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-worldniche-arrivals"), args.indices.contains(i + 1) {
            switch args[i + 1] {
            case "live": return 5
            case "simulated": return 7
            case "simulated-cold": return 15
            default: break
            }
        }
        #endif
        return normalDwell
    }()
    private static let day: TimeInterval = 24 * 60 * 60

    private struct Candidate: Codable, Equatable {
        let countryID: String
        let due: Date
        // Older candidates waited for another fix and had no scheduled alert.
        // Missing means silent, as does a canceled or ineligible transition.
        var planned: Bool?

        init(countryID: String, since: Date, eligible: Bool) {
            self.countryID = countryID
            // System relaunches may omit the original simulator arguments.
            due = since.addingTimeInterval(ArrivalDetector.dwell)
            planned = eligible ? true : nil
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            countryID = try values.decode(String.self, forKey: .countryID)
            if let deadline = try values.decodeIfPresent(Date.self, forKey: .due) {
                due = deadline
                planned = try values.decodeIfPresent(Bool.self, forKey: .planned)
            } else {
                struct Legacy: Decodable { let since: Date }
                due = try Legacy(from: decoder).since.addingTimeInterval(ArrivalDetector.normalDwell)
                planned = nil
            }
        }
    }

    private(set) var currentCountryID: String?
    private var candidate: Candidate?
    private var lastSampleAt: Date?
    private var quietUntil: Date?

    init() {}

    var candidateCountryID: String? { candidate?.planned == true ? candidate?.countryID : nil }
    var confirmationDue: Date? { candidate?.planned == true ? candidate?.due : nil }

    /// Retain only the current request. Even a silent onward journey during
    /// the cooldown makes a delivered reminder for the previous stop stale.
    func matchesReminder(country: String, due: Date, now: Date) -> Bool {
        let age = now.timeIntervalSince(due)
        guard age >= -Self.normalDwell, age <= Self.day else { return false }
        if let candidate {
            return candidate.planned == true && candidate.countryID == country && candidate.due == due
        }
        return age >= 0 && currentCountryID == country
    }

    /// A local notification can fire while the app is suspended. Reconcile
    /// against its original deadline, including after a cold launch.
    mutating func advance(to now: Date) {
        guard let candidate, now >= candidate.due else { return }
        currentCountryID = candidate.countryID
        if candidate.planned == true { quietUntil = candidate.due.addingTimeInterval(Self.day) }
        self.candidate = nil
    }

    /// Stop the prompt but remember the transition. Removing a visit or
    /// changing a preference in the same country must not restart the alert.
    mutating func cancelCandidate() {
        candidate?.planned = nil
    }

    /// Return a country once, when its delayed local reminder should be armed.
    /// A later fix can invalidate the suggestion before the deadline.
    mutating func observe(_ sample: ArrivalSample, index: PhotoCountryIndex, now: Date = .now,
                          visited: Set<String>, suppressed: Set<String> = []) -> String? {
        let time = sample.timestamp
        guard (0...300).contains(now.timeIntervalSince(time)),
              lastSampleAt.map({ time > $0 }) ?? true else { return nil }
        advance(to: now)
        lastSampleAt = time
        guard let country = index.arrivalCountry(for: sample) else {
            // An uncertain reading cancels a timer but cannot lift suppression.
            if candidate?.planned == true { candidate = nil }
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
        let eligible = !visited.contains(country) && !suppressed.contains(country)
            && (quietUntil.map { time >= $0 } ?? true)
        if candidate?.countryID == country {
            if !eligible { cancelCandidate() }
            return nil
        }
        candidate = Candidate(countryID: country, since: time, eligible: eligible)
        return eligible ? country : nil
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
