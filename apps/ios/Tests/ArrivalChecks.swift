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
        check(dwell == 1_200, "Production confirmation requires twenty minutes")
        var initial = ArrivalDetector()
        check(read(&initial, input(houston, 0)) == nil && initial.currentCountryID == "US", "Silent baseline")
        check(read(&initial, input(boston, 600)) == nil && initial.confirmationDue == nil, "Domestic move")
        var detector = initial
        check(read(&detector, input(paris, 3_600)) == nil && detector.candidateCountryID == "FR", "First sighting")
        let due = epoch.addingTimeInterval(3_600 + dwell)
        check(detector.confirmationDue == due, "A confirmation deadline is not an alert")
        let first = detector
        for (stamp, age) in [(3_600.0, 0.0), (3_599, 10), (4_800, 301), (4_800, -1)] {
            check(read(&detector, input(berlin, stamp), age: age) == nil && detector == first,
                  "Duplicate, out-of-order, stale and future callbacks are ignored")
        }
        check(read(&detector, input(paris, 4_799)) == nil && detector.confirmationDue == due, "No early confirmation")
        let encoded = try JSONEncoder().encode(detector)
        let snapshot = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        check(Set(snapshot.keys) == ["currentCountryID", "candidate", "lastSampleAt"], "No raw fix in saved detector")
        check(Set((snapshot["candidate"] as! [String: Any]).keys) == ["countryID", "since"], "Only a country and dwell start")
        detector = try JSONDecoder().decode(ArrivalDetector.self, from: encoded)
        check(read(&detector, input(paris, 4_800)) == "FR" && detector.currentCountryID == "FR", "Confirm across relaunch")
        check(read(&detector, input(paris, 5_000)) == nil && detector.confirmationDue == nil, "No repeated alert")
        check(read(&detector, input(berlin, 6_000)) == nil && read(&detector, input(berlin, 7_200)) == nil
              && detector.currentCountryID == "DE", "A second arrival inside cooldown stays quiet")
        check(read(&detector, input(berlin, day + 7_201)) == nil, "Cooldown expiry never replays a prompt")
        check(read(&detector, input(paris, day + 9_000)) == nil && read(&detector, input(paris, day + 10_200)) == "FR",
              "New country change after cooldown")
        for isVisit in [false, true] {
            detector = first
            check(read(&detector, input(paris, 5_000), visited: isVisit ? ["FR"] : [],
                       suppressed: isVisit ? [] : ["FR"]) == nil && detector.currentCountryID == "FR",
                  "Check latest visit and suppression state on confirmation")
            check(read(&detector, input(paris, 6_600)) == nil, "No replay on removing a visit or suppression")
        }

        // Every fresh but unreliable sample interrupts an unconfirmed arrival.
        let rejects = [
            input((.nan, 0), 4_900), input((0, .infinity), 4_900), input((91, 0), 4_900),
            input((0, 0), 4_900), input((0, -160), 4_900), input((41.90, 12.43), 4_900),
            input(paris, 4_900, accuracy: -1), input(paris, 4_900, accuracy: 0),
            input(paris, 4_900, accuracy: .infinity), input(paris, 4_900, accuracy: 3_001),
            input(paris, 4_900, accuracy: 10_001, reduced: true),
            input(paris, 4_900, speed: .nan), input(paris, 4_900, speed: 12),
            input(paris, 4_900, speed: 34), input(paris, 4_900, speed: 250), input(boston, 4_900)
        ]
        for sample in rejects {
            detector = first
            check(read(&detector, sample) == nil && detector.currentCountryID == "US" && detector.confirmationDue == nil,
                  "Ambiguity, transit or return resets dwell")
            check(read(&detector, input(paris, 5_000)) == nil, "Must wait again after uncertainty")
        }
        detector = first
        check(read(&detector, input(berlin, 5_000)) == nil && detector.candidateCountryID == "DE", "Different country restarts dwell")
        check(read(&detector, input(berlin, 5_000 + dwell)) == "DE", "Only consecutive sightings qualify")
        detector = first
        check(read(&detector, input(paris, day + 3_601)) == nil && detector.confirmationDue != due, "Expire old candidate")
        detector = first
        check(read(&detector, input(paris, 16 * 3_600, accuracy: 6_000, reduced: true)) == "FR",
              "Widely spaced passive updates can confirm well inland")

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
                check(read(&detector, input(point, elapsed)) == nil, "No first-sample prompt")
                check(read(&detector, input(point, elapsed + dwell, speed: 1.2)) == id, "Synthetic arrival in \(id)")
                elapsed += day * 2
            }
        }
        let state = try JSONSerialization.jsonObject(with: JSONEncoder().encode(detector)) as! [String: Any]
        check(Set(state.keys) == ["currentCountryID", "lastSampleAt", "quietUntil"] && state["currentCountryID"] as? String == "US",
              "No history accumulates after 200 arrivals")
        print("Passed \(checks) offline arrival checks across \(route.count) countries.")
    }
}
