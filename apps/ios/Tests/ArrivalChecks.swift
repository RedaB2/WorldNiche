import Foundation

@main struct ArrivalChecks {
    typealias Point = (Double, Double)
    static func main() throws {
        let url = Bundle.main.url(forResource: "GlobeCountries", withExtension: "geojson")!
        let map = try PhotoCountryIndex(data: Data(contentsOf: url))
        let epoch = Date(timeIntervalSince1970: 1_770_000_000)
        let dwell = ArrivalDetector.dwell
        let day = 86_400.0
        let houston = (29.76, -95.37), boston = (42.36, -71.06)
        let paris = (48.8566, 2.3522), berlin = (52.52, 13.405)
        var checks = 0
        func check(_ condition: Bool, _ message: String) {
            precondition(condition, message)
            checks += 1
        }
        func input(_ point: Point, _ seconds: Double, accuracy: Double = 25,
                   speed: Double = -1, reduced: Bool = false) -> ArrivalSample {
            ArrivalSample(latitude: point.0, longitude: point.1, horizontalAccuracy: accuracy,
                          timestamp: epoch.addingTimeInterval(seconds), speed: speed, reducedAccuracy: reduced)
        }
        func read(_ detector: inout ArrivalDetector, _ sample: ArrivalSample, age: Double = 0,
                  visited: Set<String> = [], suppressed: Set<String> = []) -> String? {
            detector.observe(sample, index: map, now: sample.timestamp.addingTimeInterval(age),
                             visited: visited, suppressed: suppressed)
        }
        func restored(_ value: ArrivalDetector) throws -> ArrivalDetector {
            try JSONDecoder().decode(ArrivalDetector.self, from: JSONEncoder().encode(value))
        }
        check(dwell == 1_200, "Production delay is twenty minutes")
        var initial = ArrivalDetector()
        check(read(&initial, input(paris, -5, speed: 35)) == nil && initial.currentCountryID == nil, "No transit baseline")
        check(read(&initial, input(houston, 0)) == nil && initial.currentCountryID == "US", "Silent baseline")
        check(read(&initial, input(boston, 600)) == nil && initial.confirmationDue == nil, "Domestic move")
        var detector = initial
        check(read(&detector, input(paris, 3_600), age: 300) == "FR" && detector.candidateCountryID == "FR",
              "First reliable arrival schedules a reminder even if the callback arrived late")
        let due = epoch.addingTimeInterval(3_600 + dwell)
        check(detector.confirmationDue == due && detector.currentCountryID == "US", "Deadline starts at the sample")
        let first = detector
        check(first.matchesReminder(country: "FR", due: due, now: due.addingTimeInterval(-900)),
              "Preserve the pending request during grace")
        check(!first.matchesReminder(country: "FR", due: due.addingTimeInterval(-1), now: due),
              "Do not accept an earlier request for this same country")
        for (stamp, age) in [(3_600.0, 0.0), (3_599, 10), (4_800, 301), (4_800, -1)] {
            check(read(&detector, input(berlin, stamp), age: age) == nil && detector == first,
                  "Duplicate, out-of-order, stale and future callbacks are ignored")
        }
        for stamp in [3_601.0, 3_900, 4_799.9] {
            check(read(&detector, input(paris, stamp)) == nil && detector.confirmationDue == due,
                  "The same country never re-arms or postpones the timer")
        }
        let encoded = try JSONEncoder().encode(detector)
        let snapshot = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        check(Set(snapshot.keys) == ["currentCountryID", "candidate", "lastSampleAt"], "No raw fix in saved detector")
        var candidate = snapshot["candidate"] as! [String: Any]
        check(Set(candidate.keys) == ["countryID", "due", "planned"], "Only country, deadline and delivery intent")
        detector = try restored(detector)
        detector.advance(to: due.addingTimeInterval(-0.01))
        check(detector.candidateCountryID == "FR" && detector.confirmationDue == due, "No early promotion")
        detector.advance(to: due)
        check(detector.currentCountryID == "FR" && detector.candidateCountryID == nil && detector.confirmationDue == nil,
              "A scheduled arrival matures across relaunch with no second fix")
        let promoted = detector
        check(promoted.matchesReminder(country: "FR", due: due, now: due.addingTimeInterval(30)),
              "Delivered notification opens its country after the deadline")
        check(!promoted.matchesReminder(country: "FR", due: due, now: due.addingTimeInterval(day + 1)),
              "An old delivered notification can no longer open a visit")
        detector.advance(to: due.addingTimeInterval(2_000))
        detector.cancelCandidate()
        check(detector == promoted, "Repeated advancement or cancellation cannot move the cooldown")
        check(read(&detector, input(paris, 7_000)) == nil, "No repeat after delivery")

        // A suspended app may not run again until well after delivery.
        detector = try restored(first)
        detector.advance(to: due.addingTimeInterval(day))
        check(read(&detector, input(berlin, 4_800 + day)) == "DE", "Cooldown starts at the due date, even on late launch")
        detector = try restored(promoted)
        check(read(&detector, input(berlin, 4_800 + day - 1)) == nil && detector.confirmationDue == nil,
              "Arrival one second before cooldown expiry remains silent")
        check(read(&detector, input(berlin, 4_800 + day)) == nil, "Cooldown expiry cannot re-arm the same country")
        detector.advance(to: due.addingTimeInterval(day + dwell))
        check(detector.currentCountryID == "DE" && read(&detector, input(berlin, 6_100 + day)) == nil,
              "Quiet transitions still become the current country")
        check(read(&detector, input(paris, 6_200 + day)) == "FR", "Quiet arrivals never consume another day")
        detector = first
        check(read(&detector, input(berlin, 5_000)) == nil && detector.currentCountryID == "FR",
              "An observation can advance the deadline before processing the next country")
        check(!detector.matchesReminder(country: "FR", due: due, now: epoch.addingTimeInterval(5_000)),
              "Moving on during cooldown invalidates the delivered notification")
        detector = first
        check(read(&detector, input(paris, 2 * day)) == nil && detector.currentCountryID == "FR",
              "A long gap does not turn the old destination into another prompt")

        // Cold launches do not inherit the simulator's shortened delay.
        for delay in [5.0, 7.0, 15.0] {
            let deadline = epoch.addingTimeInterval(3_600 + delay)
            var cold = snapshot
            var accelerated = candidate
            accelerated["due"] = deadline.timeIntervalSinceReferenceDate
            cold["candidate"] = accelerated
            cold["lastSampleAt"] = epoch.addingTimeInterval(3_600).timeIntervalSinceReferenceDate
            detector = try JSONDecoder().decode(ArrivalDetector.self, from: JSONSerialization.data(withJSONObject: cold))
            detector = try restored(detector)
            check(detector.confirmationDue == deadline, "Restore the absolute deadline independently of launch arguments")
            detector.advance(to: deadline)
            check(detector.currentCountryID == "FR" && detector.confirmationDue == nil,
                  "A shortened deadline can mature on an ordinary launch")
            check(read(&detector, input(berlin, 3_600 + delay + day)) == "DE",
                  "Relaunch never moves the stored start of the cooldown")
        }

        // The old format never planned a timer. Upgrading must neither post
        // that old suggestion nor impose a cooldown for an unsent notification.
        var legacy = snapshot
        candidate.removeValue(forKey: "planned")
        candidate.removeValue(forKey: "due")
        candidate["since"] = epoch.addingTimeInterval(3_600).timeIntervalSinceReferenceDate
        legacy["candidate"] = candidate
        detector = try JSONDecoder().decode(ArrivalDetector.self, from: JSONSerialization.data(withJSONObject: legacy))
        check(detector.candidateCountryID == nil && detector.confirmationDue == nil, "Unscheduled legacy transition")
        detector.advance(to: due)
        check(detector.currentCountryID == "FR" && read(&detector, input(berlin, 5_000)) == "DE",
              "A legacy transition creates no cooldown")

        for isVisit in [false, true] {
            let visited: Set<String> = isVisit ? ["FR"] : []
            let suppressed: Set<String> = isVisit ? [] : ["FR"]
            for startingState in [initial, first] {
                detector = startingState
                check(read(&detector, input(paris, 4_000), visited: visited, suppressed: suppressed) == nil
                      && detector.confirmationDue == nil && detector.candidateCountryID == nil,
                      "A visited or suppressed country cannot start or keep a timer")
                detector = try restored(detector)
                check(read(&detector, input(paris, 4_100)) == nil, "Removing a visit or suppression never replays it")
                detector.advance(to: epoch.addingTimeInterval(5_200))
                check(detector.currentCountryID == "FR" && read(&detector, input(paris, 5_300)) == nil,
                      "A silent arrival remains silent after its deadline")
                check(read(&detector, input(berlin, 5_400)) == "DE", "Another country remains eligible")
            }
        }

        detector = first
        detector.cancelCandidate()
        detector.cancelCandidate()
        check(detector.confirmationDue == nil && detector.candidateCountryID == nil, "Explicit cancellation is idempotent")
        detector = try restored(detector)
        check(read(&detector, input(paris, 4_000, speed: 90)) == nil
              && read(&detector, input(paris, 4_200)) == nil, "Noise cannot lift explicit cancellation")
        detector.advance(to: due)
        check(detector.currentCountryID == "FR" && read(&detector, input(berlin, 5_000)) == "DE",
              "Manual logging cancels the timer without a cooldown")

        // Every fresh but unreliable sample interrupts an armed timer.
        let rejects = [
            input((.nan, 0), 4_200), input((0, .infinity), 4_200), input((91, 0), 4_200),
            input((0, 0), 4_200), input((0, -160), 4_200), input((41.90, 12.43), 4_200),
            input(paris, 4_200, accuracy: -1), input(paris, 4_200, accuracy: 0),
            input(paris, 4_200, accuracy: .infinity), input(paris, 4_200, accuracy: .nan),
            input(paris, 4_200, accuracy: 3_001), input(paris, 4_200, accuracy: 10_001, reduced: true),
            input(paris, 4_200, speed: .nan), input(paris, 4_200, speed: -2), input(paris, 4_200, speed: 12),
            input(paris, 4_200, speed: 34), input(paris, 4_200, speed: 250), input(boston, 4_200)
        ]
        for sample in rejects {
            detector = first
            check(read(&detector, sample) == nil && detector.currentCountryID == "US" && detector.confirmationDue == nil,
                  "Ambiguity, transit or a return before delivery cancels the reminder")
            detector.advance(to: due)
            check(read(&detector, input(paris, 5_000)) == "FR"
                  && detector.confirmationDue == epoch.addingTimeInterval(5_000 + dwell),
                  "A fresh reliable arrival gets a new deadline without a cooldown")
        }
        detector = first
        check(read(&detector, input(berlin, 4_200)) == "DE" && detector.candidateCountryID == "DE",
              "A different country replaces an armed timer immediately")
        detector.advance(to: due)
        check(detector.currentCountryID == "US" && detector.confirmationDue == epoch.addingTimeInterval(4_200 + dwell),
              "The replaced deadline has no effect")
        detector.advance(to: epoch.addingTimeInterval(4_200 + dwell))
        check(detector.currentCountryID == "DE", "Only the replacement matures")
        detector = initial
        check(read(&detector, input(paris, 3_600, accuracy: 6_000, reduced: true)) == "FR",
              "Approximate locations work well inland")

        let border = try PhotoCountryIndex(data: Data("""
        {"type":"FeatureCollection","features":[
          {"properties":{"iso":"US"},"geometry":{"type":"Polygon","coordinates":[[[-1,-1],[0,-1],[0,1],[-1,1],[-1,-1]]]}},
          {"properties":{"iso":"FR"},"geometry":{"type":"Polygon","coordinates":[[[0,-1],[1,-1],[1,1],[0,1],[0,-1]]]}},
          {"properties":{"iso":"DE"},"geometry":{"type":"Polygon","coordinates":[[[0.6,0],[0.8,0],[0.8,0.2],[0.6,0.2],[0.6,0]]]}}
        ]}
        """.utf8))
        for sample in [input((0, 0), 0), input((0, 0.005), 0), input((0, 0.03), 0, accuracy: 2_000),
                       input((0, 0.03), 0, accuracy: 100, reduced: true), input((0.1, 0.7), 0)] {
            detector = ArrivalDetector()
            check(detector.observe(sample, index: border, now: epoch, visited: []) == nil && detector.currentCountryID == nil,
                  "Require agreement across center and uncertainty rings")
        }

        // Repeated synthetic routes cover all continents, enclaves, islands and a date-line crossing.
        let route: [(String, Point)] = [
            ("FR", paris), ("GB", (51.50, -0.12)), ("DE", berlin), ("CZ", (50.1, 14.4)),
            ("MA", (31.63, -7.99)), ("NG", (6.52, 3.38)), ("KE", (-1.28, 36.82)),
            ("ZA", (-26.2, 28.04)), ("LS", (-29.56, 28.18)), ("IN", (28.61, 77.21)),
            ("TH", (13.75, 100.5)), ("SG", (1.35, 103.82)), ("CN", (39.9, 116.4)),
            ("KR", (37.57, 126.98)), ("JP", (35.68, 139.69)), ("RU", (66, 179.999)),
            ("AU", (-33.87, 151.21)), ("NZ", (-41.29, 174.78)), ("FJ", (-17.8, 178.1)),
            ("CL", (-33.45, -70.66)), ("AR", (-34.6, -58.38)), ("BR", (-23.55, -46.63)),
            ("MX", (19.43, -99.13)), ("CA", (43.65, -79.38)), ("US", houston)
        ]
        detector = initial
        var elapsed = day
        for _ in 0..<8 {
            for (id, point) in route {
                check(read(&detector, input(point, elapsed)) == id, "Schedule a synthetic arrival in \(id)")
                check(read(&detector, input(point, elapsed + 60, speed: 1.2)) == nil
                      && detector.confirmationDue == epoch.addingTimeInterval(elapsed + dwell), "One deadline per country")
                detector.advance(to: epoch.addingTimeInterval(elapsed + dwell))
                check(detector.currentCountryID == id && detector.confirmationDue == nil, "Promote without another fix")
                elapsed += day * 2
            }
        }
        let state = try JSONSerialization.jsonObject(with: JSONEncoder().encode(detector)) as! [String: Any]
        check(Set(state.keys) == ["currentCountryID", "lastSampleAt", "quietUntil"] && state["currentCountryID"] as? String == "US",
              "No history accumulates after 200 arrivals")
        print("Passed \(checks) offline arrival checks across \(route.count) countries.")
    }
}
