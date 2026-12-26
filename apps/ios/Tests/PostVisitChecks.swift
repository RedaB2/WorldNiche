import Foundation

@main struct PostVisitChecks {
    typealias Point = (Double, Double)
    static func main() throws {
        let url = Bundle.main.url(forResource: "GlobeCountries", withExtension: "geojson")!
        let map = try PhotoCountryIndex(data: Data(contentsOf: url))
        let epoch = Date(timeIntervalSince1970: 1_770_000_000)
        let stay = PostVisitDetector.minimumStay, delay = PostVisitDetector.delay, day = 86_400.0
        let houston = (29.76, -95.37), boston = (42.36, -71.06)
        let paris = (48.8566, 2.3522), berlin = (52.52, 13.405), london = (51.50, -0.12)
        var checks = 0
        func check(_ condition: Bool, _ message: String) {
            precondition(condition, message)
            checks += 1
        }
        func date(_ seconds: Double) -> Date { epoch.addingTimeInterval(seconds) }
        func input(_ point: Point, _ seconds: Double, accuracy: Double = 25,
                   speed: Double = -1, reduced: Bool = false) -> PostVisitSample {
            PostVisitSample(latitude: point.0, longitude: point.1, horizontalAccuracy: accuracy,
                          timestamp: date(seconds), speed: speed, reducedAccuracy: reduced)
        }
        func read(_ detector: inout PostVisitDetector, _ sample: PostVisitSample, age: Double = 0,
                  home: String? = "US", logged: Set<String> = []) -> PostVisitDetector.Departure? {
            detector.observe(sample, index: map, now: sample.timestamp.addingTimeInterval(age),
                             home: home, logged: logged)
        }
        func restored<T: Codable>(_ value: T) throws -> T {
            try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
        }
        #if DEBUG && POST_VISIT_CHECKS
        let mode = CommandLine.arguments.last!
        if mode == "other" {
            check(stay == 10_800 && delay == 1_200, "An unknown flag keeps production timing")
        } else {
            check(stay == 5 && delay == (mode == "simulated-cold" ? 15 : 7), "Short simulator timing")
        }
        // Live and simulated share one schedule. Exercise each distinct shortened schedule once.
        if mode == "simulated" || mode == "simulated-cold" {
            var detector = PostVisitDetector()
            check(read(&detector, input(paris, 0)) == nil, "First fix abroad")
            let first = read(&detector, input(berlin, stay))!
            let second = read(&detector, input(london, 2 * stay))!
            check(first.due == date(stay + delay) && second.due == date(2 * stay + delay), "Independent deadlines")
            detector = try restored(detector)
            check(detector.isPending(first.id) && detector.isPending(second.id), "Overlapping stops survive relaunch")
            check(read(&detector, input(paris, 2 * stay + 1)) == nil, "Quick return before the first deadline")
            check(!detector.isPending(first.id) && detector.isPending(second.id), "Only the returned stop is canceled")
            check(detector.currentSince == epoch, "The original stay resumes")
            detector.advance(to: second.due)
            check(!detector.isPending(second.id), "The other stop reaches its original deadline")
        }
        print("Passed \(checks) timing checks for \(mode).")
        #else
        check(stay == 10_800 && delay == 1_200, "Three hours abroad, then twenty minutes after departure")
        check(PostVisitDetector.maximumGap == 30 * day, "Stale baselines expire")
        var detector = PostVisitDetector()
        for missing in [nil, "", "XX", "Unknown"] as [String?] {
            check(read(&detector, input(paris, 0), home: missing) == nil, "A known home is required")
            check(read(&detector, input(berlin, day), home: missing) == nil && detector.currentCountryID == nil,
                  "Never infer home or a visit")
        }
        check(read(&detector, input(houston, 0)) == nil && detector.currentCountryID == "US", "Home baseline")
        check(read(&detector, input(boston, stay)) == nil && detector.currentSince == epoch, "Domestic travel")
        check(read(&detector, input(london, day)) == nil && detector.currentCountryID == "GB", "Never suggest home")
        let uk = read(&detector, input(paris, day + stay))!
        check(uk.countryID == "GB" && uk.since == date(day) && uk.departedAt == date(day + stay),
              "One reliable British fix is sufficient when leaving after three hours")
        check(uk.due == date(day + stay + delay) && detector.currentCountryID == "FR", "Suggest the country just left")
        let france = read(&detector, input(houston, day + 2 * stay))!
        check(france.id != uk.id && france.countryID == "FR" && detector.currentCountryID == "US",
              "The final foreign country qualifies on return home, even on the same day")
        check(read(&detector, input(london, day + 3 * stay), home: "us") == nil, "Home stays excluded")

        // A first fix abroad starts a stay without inventing an arrival date.
        var abroad = PostVisitDetector()
        check(read(&abroad, input(paris, 0)) == nil && abroad.currentSince == epoch, "Start abroad without a prompt")
        detector = abroad
        check(read(&detector, input(berlin, stay - 0.01)) == nil && detector.currentCountryID == "DE",
              "A short stop cannot qualify or prevent a new baseline")
        check(read(&detector, input(london, 2 * stay))?.countryID == "DE", "Only the long stay qualifies")
        detector = abroad
        check(read(&detector, input(paris, 1_200)) == nil && detector.currentSince == epoch, "Preserve the first fix")
        let event = read(&detector, input(berlin, stay), age: 300)!
        check(event.countryID == "FR" && event.due == date(stay + delay), "Freshness boundary uses the crossing time")
        let persisted = try restored(event)
        check(persisted == event, "The event UUID and absolute deadline survive relaunch")
        let pending = try restored(detector)
        check(pending == detector && pending.isPending(event.id), "A pending departure survives relaunch")
        check(read(&detector, input(berlin, stay + 340)) == nil && detector.currentSince == date(stay),
              "Duplicate country fixes cannot postpone or repeat the prompt")
        check(read(&detector, input(london, stay + 360)) == nil && detector.isPending(event.id),
              "Onward transit keeps the original departure")
        check(read(&detector, input(houston, stay + 600)) == nil && detector.isPending(event.id),
              "Multiple short connections preserve the original stop")
        detector.advance(to: event.due.addingTimeInterval(-0.01))
        check(detector.isPending(event.id), "Open cancellation window")
        detector.advance(to: event.due)
        check(!detector.isPending(event.id) && detector.currentCountryID == "US", "Expiry without another sample")
        check(read(&detector, input(paris, stay + delay + 1)) == nil && detector.currentSince == date(stay + delay + 1),
              "A later trip begins independently")
        let repeatTrip = read(&detector, input(houston, 2 * stay + delay + 1))!
        check(repeatTrip.countryID == "FR" && repeatTrip.id != event.id, "A return trip receives its own prompt")

        detector = pending
        check(read(&detector, input(london, stay + 200)) == nil, "Short onward stay")
        check(read(&detector, input(paris, stay + delay - 1)) == nil && !detector.isPending(event.id),
              "A quick return cancels only the departed country")
        check(detector.currentSince == epoch && detector.currentCountryID == "FR", "Quick return resumes earlier dwell")
        let later = read(&detector, input(berlin, stay + delay))!
        check(later.countryID == "FR" && later.since == epoch && later.id != event.id && later.due > event.due,
              "A later crossing has a fresh grace period")
        detector = pending
        check(read(&detector, input(paris, stay + delay)) == nil && detector.currentSince == event.due,
              "A return exactly at the deadline begins a new stay")
        check(read(&detector, input(houston, stay + delay + 1)) == nil, "A new short stay cannot replay an old one")

        // Logging in a previous stay never suppresses future trips. Logging
        // during this stay sticks through a deletion, restart and border flicker.
        for mode in ["mark", "during", "crossing", "grace"] {
            detector = abroad
            if mode == "mark" { detector.markCurrentLogged() }
            if mode == "during" { _ = read(&detector, input(paris, 60), logged: ["FR"]) }
            let stop = read(&detector, input(houston, stay), logged: mode == "crossing" ? ["FR"] : [])
            if mode == "grace" {
                let id = stop!.id
                detector.suppress(UUID())
                check(detector.isPending(id), "An unrelated action cannot cancel another reminder")
                detector.suppress(id)
                detector.suppress(id)
                check(!detector.isPending(id), "Logging during grace cancels the request idempotently")
            } else {
                check(stop == nil, "A logged stay never arms a departure prompt")
            }
            detector = try restored(detector)
            check(read(&detector, input(paris, stay + 60)) == nil && detector.currentSince == epoch,
                  "Resume a logged stay on quick return")
            check(read(&detector, input(houston, stay + 120)) == nil, "A quick re-crossing cannot replay a logged stay")
            check(read(&detector, input(paris, 2 * stay), logged: ["FR"]) == nil, "Old visits belong to the earlier stay")
            check(read(&detector, input(houston, 3 * stay))?.countryID == "FR", "New trip after a logged visit")
        }
        detector = abroad
        detector.markCurrentLogged()
        check(read(&detector, input(london, 60)) == nil && read(&detector, input(paris, 120)) == nil,
              "Logging before three hours also survives border flicker")
        check(read(&detector, input(houston, stay)) == nil, "Early logging stays suppressed")
        detector = pending
        check(read(&detector, input(berlin, stay + 1), home: nil) == nil && detector == PostVisitDetector(),
              "Removing home invalidates all old state")
        detector = pending
        check(read(&detector, input(houston, day), home: "DE") == nil && detector.currentSince == date(day),
              "Changing home starts from a fresh baseline")
        check(!detector.isPending(event.id), "No old-home grace windows")

        let gap = PostVisitDetector.maximumGap
        detector = abroad
        check(read(&detector, input(london, gap)) == nil && detector.currentSince == date(gap),
              "A month without reliable fixes starts over")
        detector = abroad
        check(read(&detector, input(paris, 20 * day)) == nil && detector.currentSince == epoch, "Refresh a long stay")
        check(read(&detector, input(london, 35 * day))?.countryID == "FR", "Recent evidence keeps a long stay eligible")
        detector = abroad
        check(read(&detector, input(paris, 20 * day, speed: 250)) == nil, "Transit cannot extend a baseline")
        detector.advance(to: date(gap))
        check(detector == PostVisitDetector(), "Expiry discards the baseline even without a new fix")
        let legacy = Data(#"{"currentCountryID":"FR","lastSampleAt":23,"candidate":{"countryID":"GB","due":100,"planned":true}}"#.utf8)
        detector = try JSONDecoder().decode(PostVisitDetector.self, from: legacy)
        check(detector == PostVisitDetector(), "Legacy arrival state cannot become a post-visit reminder")

        // Ignore unreliable readings both when deciding a crossing and while
        // waiting for a scheduled reminder. A poor fix never cancels a good one.
        let stamp = stay + 400
        let rejects = [
            input((.nan, 0), stamp), input((0, .infinity), stamp), input((91, 0), stamp),
            input((0, 0), stamp), input((0, -160), stamp), input((41.90, 12.43), stamp),
            input(paris, stamp, accuracy: -1), input(paris, stamp, accuracy: 0),
            input(paris, stamp, accuracy: .infinity), input(paris, stamp, accuracy: .nan),
            input(paris, stamp, accuracy: 3_001), input(paris, stamp, accuracy: 10_001, reduced: true),
            input(paris, stamp, speed: .nan), input(paris, stamp, speed: -2), input(paris, stamp, speed: 12),
            input(paris, stamp, speed: 34), input(paris, stamp, speed: 250)
        ]
        for sample in rejects {
            detector = pending
            check(read(&detector, sample) == nil && detector == pending, "Unreliable reading cannot cancel a departure")
            detector = PostVisitDetector()
            check(read(&detector, sample) == nil && detector.currentCountryID == nil, "Unreliable baseline rejected")
        }
        for (seconds, age) in [(stay, 0.0), (stay - 1, 10), (stamp, 301), (stamp, -1)] {
            detector = pending
            check(read(&detector, input(paris, seconds), age: age) == nil && detector == pending,
                  "Duplicate, out-of-order, stale or future callbacks cannot cancel a valid reminder")
        }
        detector = abroad
        check(read(&detector, input(berlin, stay, accuracy: 6_000, reduced: true))?.countryID == "FR",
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
            detector = PostVisitDetector()
            check(detector.observe(sample, index: border, now: epoch, home: "US") == nil && detector.currentCountryID == nil,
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
        detector = PostVisitDetector()
        _ = detector.observe(input((0, 0.4), 0), index: border, now: epoch, home: "US")
        for i in 1...12 {
            let sample = input((0, i.isMultiple(of: 2) ? 0.005 : -0.005), stay + Double(i))
            check(detector.observe(sample, index: border, now: sample.timestamp, home: "US") == nil
                  && detector.currentSince == epoch, "Flicker within the border margin cannot change the stay")
        }
        let crossing = input((0, -0.4), stay + 20)
        check(detector.observe(crossing, index: border, now: crossing.timestamp, home: "US")?.countryID == "FR",
              "A clear crossing beyond the border margin qualifies")

        detector = PostVisitDetector()
        var elapsed = day
        var prior: String?
        var ids = Set<UUID>()
        for _ in 0..<8 {
            for (country, point) in route {
                let stop = read(&detector, input(point, elapsed))
                let expected = prior == "US" ? nil : prior
                check(stop?.countryID == expected && detector.currentCountryID == country, "Suggest only the prior country")
                if let stop {
                    check(stop.due == date(elapsed + delay) && ids.insert(stop.id).inserted, "Unique deadline and ID")
                    check(detector.isPending(stop.id), "A new suggestion is cancelable")
                }
                detector.advance(to: date(elapsed + delay))
                check(read(&detector, input(point, elapsed + delay + 1)) == nil, "No same-country replay")
                prior = country
                elapsed += day
            }
        }
        let saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(detector)) as! [String: Any]
        let active = saved["state"] as! [String: Any]
        let current = active["current"] as! [String: Any]
        check(Set(active.keys) == ["home", "current", "lastReliable", "windows"]
              && Set(current.keys) == ["countryID", "since", "logged"], "No stored raw locations or travel history")
        check((active["windows"] as! [Any]).isEmpty && ids.count == 192, "No history accumulates after 200 stops")
        print("Passed \(checks) offline post-visit checks across \(route.count) countries.")
        #endif
    }
}
