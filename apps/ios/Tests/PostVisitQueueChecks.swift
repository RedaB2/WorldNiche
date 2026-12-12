import Foundation

/// Exercise the persisted queue with a synthetic clock, without Core Location or notifications.
@main struct PostVisitQueueChecks {
    typealias Queue = PostVisitQueue
    let index: PhotoCountryIndex
    let stay = PostVisitDetector.minimumStay
    let delay = PostVisitDetector.delay
    let week: TimeInterval = 7 * 86_400
    let points = ["US": (29.76, -95.37), "GB": (51.50, -0.12), "FR": (48.8566, 2.3522),
                  "DE": (52.52, 13.405), "CZ": (50.1, 14.4), "MA": (31.63, -7.99),
                  "JP": (35.68, 139.69), "CA": (43.65, -79.38)]

    func date(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: 1_770_000_000 + seconds) }

    func read(_ queue: inout Queue, _ country: String, _ seconds: TimeInterval,
              logged: [String: Date] = [:]) -> Queue.Stop? {
        let point = points[country]!
        let sample = PostVisitSample(latitude: point.0, longitude: point.1, horizontalAccuracy: 47.25,
                                     timestamp: date(seconds), speed: 2.75, reducedAccuracy: true)
        return queue.observe(sample, index: index, now: sample.timestamp, logged: logged)
    }

    func restored(_ queue: Queue) throws -> Queue {
        let data = try JSONEncoder().encode(queue)
        let json = String(decoding: data, as: UTF8.self).lowercased()
        for raw in ["latitude", "longitude", "accuracy", "speed", "coordinate", "47.25", "2.75", "48.8566", "-95.37"] {
            precondition(!json.contains(raw), "Raw location information entered the saved queue")
        }
        let copy = try JSONDecoder().decode(Queue.self, from: data)
        precondition(copy == queue)
        return copy
    }

    func itinerary() throws {
        for home in ["", "XX"] {
            var inactive = Queue(home: home)
            precondition(read(&inactive, "GB", 0) == nil && read(&inactive, "FR", stay) == nil)
            inactive = try restored(inactive)
            precondition(inactive == Queue(home: home), "No baseline or stops without a valid home")
        }
        var queue = Queue(home: "US")
        precondition(read(&queue, "US", 0) == nil && read(&queue, "GB", stay) == nil)
        let london = read(&queue, "FR", 2 * stay)!
        precondition(london.countryID == "GB" && london.due == date(2 * stay + delay))
        queue = try restored(queue)
        var returning = queue
        let paris = read(&queue, "US", 3 * stay)!
        precondition(paris.countryID == "FR" && paris.due == date(3 * stay + delay))
        queue = try restored(queue)
        precondition(queue.stops == [london, paris])
        precondition(queue.ready(paris.notificationID, now: paris.due.addingTimeInterval(-1)) == nil)
        if delay > stay {
            precondition(queue.ready(london.notificationID, now: paris.departedAt) == nil)
            var overlapping = queue
            precondition(read(&overlapping, "GB", 3 * stay + 1) == nil)
            precondition(overlapping.stops == [paris], "A return cancels only its own reminder")
        }
        let now = paris.due
        queue.reconcile(logged: [:], now: now)
        for stop in [london, paris] {
            precondition(queue.ready(stop.notificationID, now: now) == stop)
            precondition(stop.notificationID == Queue.prefix + stop.id.uuidString)
        }
        for invalid in ["", london.id.uuidString, "worldniche.arrival." + london.id.uuidString,
                        Queue.prefix + "GB", Queue.prefix + UUID().uuidString, paris.notificationID + "/FR"] {
            precondition(queue.ready(invalid, now: now) == nil)
        }
        let expiry = london.due.addingTimeInterval(week)
        precondition(queue.ready(london.notificationID, now: expiry.addingTimeInterval(-1)) == london)
        precondition(queue.ready(london.notificationID, now: expiry) == nil, "Reject expiry even before cleanup")
        var expiring = try restored(queue)
        expiring.reconcile(logged: [:], now: expiry)
        precondition(expiring.stops == [paris])
        expiring.reconcile(logged: [:], now: paris.due.addingTimeInterval(week))
        precondition(expiring.stops.isEmpty)

        precondition(read(&returning, "GB", 2 * stay + 1) == nil)
        precondition(returning.stops.isEmpty && returning.ready(london.notificationID, now: now) == nil)
        let later = read(&returning, "US", 2 * stay + 2)!
        precondition(later.since == london.since && later.id != london.id)
        returning.discard(later.id)
        returning = try restored(returning)
        precondition(returning.ready(later.notificationID, now: later.due) == nil)

        // The service clears stops when disabling background checks. A new
        // home always starts with a fresh queue and no old notification route.
        queue.clear()
        queue = try restored(queue)
        precondition(queue == Queue(home: "US") && queue.ready(paris.notificationID, now: now) == nil)
        queue = Queue(home: "FR")
        precondition(read(&queue, "FR", 0) == nil && read(&queue, "US", stay) == nil)
        precondition(read(&queue, "FR", 2 * stay)?.countryID == "US")
        precondition(queue.ready(london.notificationID, now: now) == nil)
    }

    func manualLogs() throws {
        var start = Queue(home: "US")
        precondition(read(&start, "GB", 0) == nil)
        var crossing = start
        precondition(read(&crossing, "US", stay, logged: ["GB": date(stay)]) == nil)
        precondition(crossing.stops.isEmpty)
        for when in [0, stay / 2, stay] {
            var logged = start
            logged.reconcile(logged: ["GB": date(when)], now: date(when))
            logged = try restored(logged)
            precondition(read(&logged, "US", stay) == nil && logged.stops.isEmpty)
        }
        let old = ["GB": date(-1)]
        let first = read(&start, "US", stay, logged: old)!
        for when in [stay, stay + 1, stay + delay] {
            var confirmed = start
            confirmed.reconcile(logged: ["GB": date(when)], now: date(when))
            confirmed = try restored(confirmed)
            precondition(confirmed.stops.isEmpty && confirmed.ready(first.notificationID, now: first.due) == nil)
        }
        let next = stay + delay + 1
        for entries in [old, ["GB": first.departedAt]] {
            var repeatTrip = start
            precondition(read(&repeatTrip, "GB", next, logged: entries) == nil)
            let second = read(&repeatTrip, "US", next + stay, logged: entries)!
            precondition(second.countryID == "GB" && second.since == date(next))
            precondition(repeatTrip.stops == [second] && second.id != first.id)
            precondition(repeatTrip.ready(first.notificationID, now: second.due) == nil)
        }
    }

    func answerEarlierReminderOnReturn() throws {
        var queue = Queue(home: "US")
        precondition(read(&queue, "GB", 0) == nil)
        let first = read(&queue, "US", stay)!
        let secondStart = stay + delay + 1
        precondition(read(&queue, "GB", secondStart) == nil)
        precondition(queue.ready(first.notificationID, now: date(secondStart)) == first)
        queue.discard(first.id) // The editor opens for the first trip.
        var delayedSave = queue
        let saved = date(secondStart + 0.125)
        let logged = ["GB": saved]
        queue.recordedReminder(countryID: "GB", since: first.since, createdAt: saved)
        queue = try restored(queue)
        queue.reconcile(logged: logged, now: saved)
        precondition(queue.earlierReminderEntry(countryID: "GB") == saved)
        precondition(queue.earlierReminderEntry(countryID: "FR") == nil)
        let leaving = secondStart + stay
        var manual = queue
        precondition(read(&manual, "US", leaving, logged: ["GB": saved.addingTimeInterval(0.001)]) == nil,
                     "An independent manual entry during this stay still suppresses the reminder")
        precondition(manual.earlierReminderEntry(countryID: "GB") == nil)
        let second = read(&queue, "US", leaving, logged: logged)!
        precondition(second.since == date(secondStart) && second.id != first.id)
        queue = try restored(queue)
        var returning = queue
        precondition(read(&returning, "GB", leaving + 1, logged: logged) == nil && returning.stops.isEmpty)
        precondition(read(&returning, "US", leaving + 2, logged: logged)?.since == second.since,
                     "A quick return preserves the exception for this same stay")
        var duringGrace = queue
        duringGrace.reconcile(logged: ["GB": date(leaving + 1)], now: date(leaving + 1))
        precondition(duringGrace.stops.isEmpty && duringGrace.earlierReminderEntry(countryID: "GB") == nil,
                     "A different manual save during grace cancels the second visit")
        queue.reconcile(logged: logged, now: second.due)
        precondition(queue.ready(second.notificationID, now: second.due) == second)
        precondition(queue.earlierReminderEntry(countryID: "GB") == saved, "Keep the exception until editor handoff")
        var expired = queue
        expired.reconcile(logged: logged, now: second.due.addingTimeInterval(week))
        precondition(expired.stops.isEmpty && expired.earlierReminderEntry(countryID: "GB") == nil)
        queue.discard(second.id)
        precondition(queue.earlierReminderEntry(countryID: "GB") == nil, "Retire the timestamp with the stop")

        // An editor opened before departure can also finish after the next
        // reminder was armed. Its save must not remove the later stop.
        let pending = read(&delayedSave, "US", leaving)!
        let late = date(leaving + 1)
        delayedSave.recordedReminder(countryID: "GB", since: first.since, createdAt: late)
        delayedSave.reconcile(logged: ["GB": late], now: late)
        precondition(delayedSave.stops == [pending] && delayedSave.earlierReminderEntry(countryID: "GB") == late)
        delayedSave.clear()
        precondition(delayedSave == Queue(home: "US"))
    }

    func capacity() throws {
        let route = ["GB", "FR", "DE", "CZ", "MA", "JP", "CA", "US"]
        var queue = Queue(home: "US")
        var all: [Queue.Stop] = []
        for (i, country) in route.enumerated() {
            if let stop = read(&queue, country, Double(i) * stay) { all.append(stop) }
            precondition(queue.stops.count <= 6)
        }
        queue = try restored(queue)
        precondition(all.map(\.countryID) == Array(route.dropLast()))
        precondition(queue.stops == Array(all.suffix(6)))
        let now = all.last!.due
        precondition(queue.ready(all[0].notificationID, now: now) == nil)
        for stop in queue.stops { precondition(queue.ready(stop.notificationID, now: now) == stop) }
    }

    static func main() throws {
        let url = Bundle.main.url(forResource: "GlobeCountries", withExtension: "geojson")!
        let checks = try Self(index: PhotoCountryIndex(data: Data(contentsOf: url)))
        try checks.itinerary()
        try checks.manualLogs()
        try checks.answerEarlierReminderOnReturn()
        try checks.capacity()
        print("PASS: post-visit queue restore, expiry, cancellation, repeated visits, manual logs, privacy and bounds (delay \(checks.delay)s).")
    }
}
