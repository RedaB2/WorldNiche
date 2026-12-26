import Foundation

nonisolated(unsafe) private var checks = 0
private func check(_ condition: @autoclosure () -> Bool, _ message: String, line: Int = #line) {
    checks += 1
    if !condition() { fatalError("\(message) (line \(line))") }
}

private func day(_ value: String) -> Date { try! Date(value + "T12:00:00Z", strategy: .iso8601) }

@main struct ReplayChecks {
    static let world: ReplayWorld = {
        let url = Bundle.main.url(forResource: "GlobeCountries", withExtension: "geojson")!
        let centers = Dictionary(uniqueKeysWithValues: CountryRepository.countries.map { ($0.id, (latitude: $0.latitude, longitude: $0.longitude)) })
        return try! ReplayWorld(geography: Data(contentsOf: url), centers: centers)
    }()

    static func trips(_ count: Int, countries: Int = 195, seed: Int = 37) -> [ReplayTrip] {
        (0..<count).map { index in
            ReplayTrip(country: CountryRepository.countries[(index * seed) % countries].id,
                       year: index % 11 == 5 ? nil : 1960 + index * 66 / max(count, 1), month: 1 + index % 12, day: 1 + index % 28)
        }
    }

    @MainActor static func main() async {
        geography()
        lengths()
        motion()
        extremeHistories()
        largeLibraries()
        featured()
        finding()
        await journal()
        await recovery()
        print("Replay checks passed (\(checks))")
    }

    static func geography() {
        let points = world.lands.flatMap(\.rings).reduce(0) { $0 + $1.points.count }
        check((10_000...30_000).contains(points), "The outlines stay light enough to draw every frame")
        check(world.places.count == 195, "Every country has a place")
        let drawn = Set(world.lands.filter { !$0.rings.isEmpty }.map(\.country))
        for country in CountryRepository.countries {
            check(drawn.contains(country.id), "\(country.id) can light up")
            check(world.places[country.id]!.extent > 0, "\(country.id) has a size")
        }
        for ring in world.lands.flatMap(\.rings) {
            check(ring.points.count == ring.drawn.count && ring.points.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }, "Rings are complete")
        }
    }

    static func lengths() {
        check(ReplayStory([], cut: .full, places: world.places) == nil, "Nothing to replay without trips")
        check(ReplayStory([ReplayTrip(country: "XX")], cut: .share, places: world.places) == nil, "An unknown country is not a story")
        for count in [1, 2, 3, 4, 5, 8, 9, 10, 11, 25, 60, 200, 1000, 3000] {
            for countries in [1, 2, 7, 195] {
                let list = trips(count, countries: countries)
                let full = ReplayStory(list, cut: .full, places: world.places)!, share = ReplayStory(list, cut: .share, places: world.places)!
                check(full.duration <= 31, "\(count) trips fit in the app’s length")
                check(share.duration <= 15.0001, "\(count) trips fit in the video")
                if count >= 4, countries > 7 { check(share.duration > 13, "A longer history still fills the video") }
                for story in [full, share] {
                    check(story.trips.count == count && story.tripsReached(at: story.duration) == count, "No trip is lost")
                    check(story.stops.count == min(count, story.cut.closeUps), "Every close-up is used")
                    check(story.stops.first!.index == 0 && story.stops.last!.index == count - 1, "The first and latest trips have close-ups")
                    check(story.countries == Set(list.map(\.country)).count, "Each country is counted once")
                    check(Set(story.stamps.map(\.country)).count == story.countries, "One stamp per country")
                    check(zip(story.stops, story.stops.dropFirst()).allSatisfy { $0.leaves == $1.departs && $0.index < $1.index }, "Close-ups follow each other")
                    check(story.stops.allSatisfy { $0.arrives - $0.departs > 0.3 && $0.leaves - $0.arrives > 0.75 }, "Nothing flashes past")
                    check((0..<count).allSatisfy { story.reached($0) <= story.finale }, "Everything is reached before the end")
                    check((1...100).contains(story.worldShare), "The share of the world is a percentage")
                }
            }
        }
        let everywhere = CountryRepository.countries.map { ReplayTrip(country: $0.id, year: 2020) }
        check(ReplayStory(everywhere, cut: .share, places: world.places)!.worldShare == 100, "Everywhere is 100 percent")
        check(ReplayStory(everywhere, cut: .share, places: world.places)!.singleYear == 2020, "One year is recognized")
        let undated = ReplayStory([ReplayTrip(country: "FR"), ReplayTrip(country: "JP")], cut: .full, places: world.places)!
        check(undated.years.isEmpty && undated.singleYear == nil && undated.year(at: 5) == nil, "Undated trips never invent a year")
    }

    static func motion() {
        for list in [trips(1), trips(9), trips(400), trips(30, countries: 1), [ReplayTrip(country: "FJ", year: 2020), ReplayTrip(country: "WS", year: 2021), ReplayTrip(country: "NZ", year: 2022)]] {
            for cut in [ReplayStory.Cut.full, .share] {
                let story = ReplayStory(list, cut: cut, places: world.places, startLongitude: -735)!
                var last = story.camera(at: 0), year = 0, reached = 0
                for frame in 1...Int(story.duration * 60) {
                    let time = Double(frame) / 60, camera = story.camera(at: time)
                    check([camera.latitude, camera.longitude, camera.radius].allSatisfy(\.isFinite), "The camera stays on the globe")
                    check((100...460).contains(camera.radius) && (-90...90).contains(camera.latitude), "The globe stays in frame")
                    check(abs(camera.longitude - last.longitude) < 14 && abs(camera.latitude - last.latitude) < 5
                          && abs(log(camera.radius / last.radius)) < 0.12, "The camera never jumps, \(time) of \(story.duration)")
                    let count = story.tripsReached(at: time), now = story.year(at: time) ?? year
                    check(count >= reached && now >= year, "Time only runs forward")
                    last = camera; year = now; reached = count
                }
                // Tapping always gets to the end, and back to the start.
                var time = 0.0, taps = 0
                while time < story.finale { time = story.jump(from: time, forward: true); taps += 1; check(taps < 12, "Skipping ends") }
                while time > story.stops[0].departs { time = story.jump(from: time, forward: false); taps += 1; check(taps < 30, "Going back ends") }
            }
        }
        let pacific = ReplayStory([ReplayTrip(country: "FJ", year: 2020), ReplayTrip(country: "WS", year: 2021)], cut: .full, places: world.places)!
        check(pacific.stops[1].angle < 20, "Flights cross the date line the short way")
    }

    static func extremeHistories() {
        let poles = [
            "N": ReplayPlace(latitude: 90, longitude: 180),
            "S": ReplayPlace(latitude: -90, longitude: 0),
            "E": ReplayPlace(latitude: 0, longitude: 179.999),
            "W": ReplayPlace(latitude: 0, longitude: -179.999),
            "O": ReplayPlace(latitude: 0, longitude: 0.001)
        ]
        let route = ["N", "S", "E", "W", "O", "N", "S", "N", "S"].enumerated().map {
            ReplayTrip(country: $1, year: 2000 + $0)
        }
        let large = trips(100_000)
        for cut in [ReplayStory.Cut.full, .share] {
            let story = ReplayStory(large, cut: cut, places: world.places)!
            check(story.tripCount == large.count && story.countries == 195, "The close-up limit preserves totals")
            check(story.stops.count == cut.closeUps, "A huge history still has a bounded number of stops")
            check(story.duration <= (cut == .share ? 15.0001 : 31), "The maximum duration holds at 100,000 trips")
            check(story.stops.allSatisfy { $0.leaves - $0.arrives >= 1 }, "Every close-up gets at least a second")
            var reached = 0, year = 0
            for frame in 0...Int(story.duration * 30) {
                let time = Double(frame) / 30
                let count = story.tripsReached(at: time), current = story.year(at: time) ?? year
                check(count >= reached && current >= year, "Skipping thousands of trips never reverses time")
                reached = count
                year = current
            }
            check(reached == large.count, "The last frame includes every trip")
            let polar = ReplayStory(route, cut: cut, places: poles, startLongitude: -735)!
            for frame in 0...Int(polar.duration * 60) {
                let camera = polar.camera(at: Double(frame) / 60)
                check(camera.longitude.isFinite && (-90...90).contains(camera.latitude)
                      && (100...460).contains(camera.radius), "Polar and antipodal hops stay finite")
            }
        }
    }

    /// Every five days since 1970, the case that used to be slow.
    static func largeLibraries() {
        let codes = Array(world.places.keys.sorted().prefix(100))
        var hints = [PhotoCountryHint](), stays = [String: PhotoStay]()
        for index in 0... {
            let number = index * 5, country = codes[index % codes.count]
            let date = Date(timeIntervalSince1970: Double(number) * 86400)
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .gmt
            guard date < day("2026-12-01") else { break }
            let hint = PhotoCountryHint(country: country, count: 5, dates: [calendar.dateComponents([.year, .month, .day], from: date)],
                                        index: index / codes.count, evidence: .abroad)
            hints.append(hint)
            stays[hint.id] = PhotoStay(days: 1, first: number, last: number)
        }
        let clock = ContinuousClock(), start = clock.now
        let found = ReplayTrips.find(in: PhotoCountryReport(hints: hints, total: 50_000, located: 50_000, stays: stays), now: day("2026-12-01"), region: nil)
        check(found.trips.count == hints.count, "Every separate stay survives")
        check(clock.now - start < .seconds(5), "A lifetime of trips is sorted out quickly, \(clock.now - start)")

        // Evening photos can lose their local day. They still count as days.
        let evenings = PhotoCountryHint(country: "CA", count: 60, dates: [DateComponents(year: 2026, month: 5)], evidence: .abroad)
        let trip = PhotoCountryHint(country: "PT", count: 9, dates: [DateComponents(year: 2026, month: 8, day: 3), DateComponents(year: 2026, month: 8, day: 4)], evidence: .abroad)
        let report = PhotoCountryReport(hints: [evenings, trip], total: 69, located: 69,
                                        stays: [evenings.id: PhotoStay(days: 30, first: 20_574, last: 20_604), trip.id: PhotoStay(days: 2, first: 20_668, last: 20_669)])
        check(ReplayTrips.find(in: report, now: day("2026-12-01"), region: "CA").home?.country == "CA", "Unknown local days still count toward home")
    }

    static func featured() {
        // A resident of one country with a few places in between.
        var list = (0..<60).map { ReplayTrip(country: "FR", year: 2000 + $0 / 3, month: 1 + $0 % 12) }
        for (index, code) in ["JP", "PE", "KE"].enumerated() { list.append(ReplayTrip(country: code, year: 2004 + index * 5, month: 6, day: 2)) }
        let story = ReplayStory(list, cut: .full, places: world.places)!
        check(Set(["JP", "PE", "KE"]).isSubset(of: story.stops.map(\.trip.country)), "New countries come before repeats")
        check(story.stops.last!.visit > 1, "A return knows its number")
        let home = ReplayStory([ReplayTrip(country: "CA", isHome: true), ReplayTrip(country: "MX", year: 2020)], cut: .full, places: world.places)!
        check(home.tripCount == 1 && home.countries == 2 && home.stops[0].trip.isHome, "Home opens the story without counting as a trip")

        let cities = [ReplayTrip(country: "FR", year: 2020, month: 3, day: 2, city: " Lyon "),
                      ReplayTrip(country: "JP", year: 2021), ReplayTrip(country: "MA", year: 2022),
                      ReplayTrip(country: "PT", year: 2023), ReplayTrip(country: "NZ", year: 2024)]
        let cut = ReplayStory(cities, cut: .share, places: world.places)!
        let contents = ReplayVideoContents(story: cut, names: ["FR": "France"], photos: Set(cities.map(\.id)))
        check(contents.summary.contains("Lyon, France, \(cities[0].dateLabel)") && contents.summary.contains("2020 to 2024"),
              "Video details name both city and country and disclose the displayed dates")
        check(contents.otherCountries.count == 1 && contents.summary.contains(contents.otherCountries[0]),
              "Globe-only countries are disclosed")
        check(contents.photoCount == "4 photos", "Photos outside of the shared cut do not count")
        let hidden = ReplayVideoContents(story: cut, names: [:], photos: [])
        check(hidden.summary.contains("No photos") && !hidden.summary.contains("with a photo"), "Turning photos off updates the disclosure")
    }

    static func report(_ photos: [(String, String)], total: Int? = nil) -> PhotoCountryReport {
        let samples = photos.map { PhotoCountryScan.Sample(country: $0.0, creationDate: day($0.1)) }
        let count = total ?? samples.count
        return try! PhotoCountryScan.collect(total: count, excluding: [], permission: .full, now: day("2026-12-01"), gap: 90, access: { .full }, progress: { _, _ in }) {
            samples.indices.contains($0) ? samples[$0] : PhotoCountryScan.Sample(country: samples[0].country, creationDate: samples[0].creationDate)
        }
    }

    static func finding() {
        let now = day("2026-12-01"), calendar = Calendar(identifier: .gregorian)
        let life = (0..<120).map { index -> (String, String) in
            ("CA", calendar.date(byAdding: .day, value: index * 10, to: day("2023-01-01"))!.formatted(.iso8601.year().month().day()))
        }
        let away = [("JP", "2024-04-05"), ("JP", "2024-04-07"), ("JP", "2024-04-09"), ("PT", "2025-08-03"), ("PT", "2025-08-08")]
        let found = ReplayTrips.find(in: report(life + away), now: now, region: nil)
        check(found.trips.map(\.country) == ["JP", "PT"], "Living somewhere is not a trip")
        check(found.home?.country == "CA" && found.home?.year == nil, "Home is offered without a date")
        check(ReplayTrips.find(in: report(away), now: now, region: nil).home == nil, "A holiday is never home")
        let atHome = report((1...6).map { ("CA", "2026-11-0\($0)") })
        check(ReplayTrips.find(in: atHome, now: now, region: "CA").trips.isEmpty, "A new phone that never left home has no trips")
        check(ReplayTrips.find(in: atHome, now: now, region: "US").trips.count == 1, "The same photos abroad are a trip")
        let abroad = report([("CA", "2026-11-01"), ("PT", "2026-11-08"), ("PT", "2026-11-09")])
        check(ReplayTrips.find(in: abroad, now: now, region: "CA").trips.count == 2, "The region alone never hides a place that is not the main one")
        check(ReplayTrips.find(in: report([]), now: now, region: nil) == ReplayTrips(), "An empty library is empty")
        let layover = ReplayTrips.find(in: report(life + away + [("QA", "2024-04-04")], total: 700), now: now, region: nil)
        check(layover.stopovers.map(\.country) == ["QA"] && !layover.trips.contains { $0.country == "QA" }, "A single airport photo is only suggested")
        let selected = [layover.home!, layover.trips[1], layover.stopovers[0]]
        let fresh = ReplayTrips.find(in: report(life + away + [("QA", "2024-04-04"), ("JP", "2026-03-05")]), now: now, region: nil)
        let replay = fresh.replaying(selected)
        check(replay.selected == selected, "A fresh search keeps the exact selection, including home and stopovers")
        check(replay.choices.home == selected[0] && replay.choices.trips.contains(selected[1]) && replay.choices.trips.contains(selected[2]),
              "Selected trips have the same IDs in Edit trips after a rescan")
        check(replay.choices.trips.count == 4 && replay.choices.trips.count { $0.country == "JP" } == 2,
              "Removed trips and new stays can be checked again, without duplicating the draft")
        check(ReplayTrips().replaying(selected).selected == selected, "A changed library never substitutes for reviewed trips")
        // Whatever is shown must be possible to save in one batch.
        for list in [found, layover] {
            let all = list.trips + list.stopovers + [list.home].compactMap { $0 }
            for (index, trip) in all.enumerated() {
                check(trip.visit.isValid(asOf: now), "Every trip can be saved")
                check(!all[..<index].contains { $0.country == trip.country && PhotoVisitWindow.mayOverlap($0.visit.photoWindow, trip.visit.photoWindow) }, "No trip is a duplicate")
            }
        }
        let undated = PhotoCountryReport(hints: [.init(country: "MA", count: 3, dates: [])], total: 3, located: 3)
        check(ReplayTrips.find(in: undated, now: now, region: nil).trips.first?.dateLabel == "Sometime", "Photos without dates still count once")
    }

    @MainActor static func recovery() async {
        let domain = "replay-recovery-\(UUID())"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let owner = UUID(), start = day("2026-10-01"), week = 7.0 * 86400
        let trip = ReplayTrip(country: "JP", year: 2024, month: 4, day: 8)
        let initial = FirstReplay(defaults: defaults)
        initial.keep([trip], now: start)
        let file = TravelStore.directory(for: defaults).appending(path: "first-replay.json")
        let values = try? file.resourceValues(forKeys: [.isExcludedFromBackupKey])
        check(values?.isExcludedFromBackup == true, "The draft stays out of backups")
        check(FirstReplay(defaults: defaults, now: start + week - 1).trips == [trip], "The last second is usable")
        check(FirstReplay(defaults: defaults, now: start + week).trips.isEmpty, "Expire at exactly seven days")
        check(!FileManager.default.fileExists(atPath: file.path), "Opening an expired draft removes the file")

        var failures = [String]()
        func expect(_ condition: Bool, _ message: String) {
            checks += 1
            if !condition { failures.append(message) }
        }
        // Simulate a file system that temporarily refuses removal. Only the
        // synthetic test directory is changed, never the app's real storage.
        let directory = file.deletingLastPathComponent()
        initial.keep([trip])
        do {
            let manager = FileManager.default
            let mode = try manager.attributesOfItem(atPath: directory.path)[.posixPermissions] as! NSNumber
            try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
            defer { try? manager.setAttributes([.posixPermissions: mode], ofItemAtPath: directory.path) }
            initial.erase()
        } catch { check(false, "The file protection fixture could not be prepared") }
        expect(FirstReplay(defaults: defaults).trips.isEmpty, "A failed removal must not revive an erased draft")
        initial.discard()

        for count in [0, 1, 2, 195] {
            let visits = CountryRepository.countries.prefix(count).map { TravelVisit(countryId: $0.id) }
            let ids = PassportSummary(visits + visits).stamps.map(\.id)
            check(ids.count == count && Set(ids).count == count, "Each visited country is eligible exactly once")
        }

        let partial = TravelStore(defaults: defaults)
        let partialOwner = UUID()
        partial.activate(partialOwner, transport: InterruptedPull())
        await partial.synchronize()
        check(partial.visits.count == 1 && !partial.canAddSelectedCountries, "A partial pull is not a complete history")
        initial.keep([trip])
        initial.bind(to: partialOwner); initial.claim(for: partialOwner, in: partial)
        check(initial.isWaiting(for: partialOwner) && initial.offer(for: partialOwner).isEmpty, "Wait for the missing page")
        partial.activate(partialOwner, transport: Server(owner: partialOwner, rows: []))
        await partial.synchronize()
        initial.bind(to: partialOwner); initial.claim(for: partialOwner, in: partial)
        check(initial.offer(for: partialOwner) == [trip], "Offer missing trips once all pages arrive")
        let store = TravelStore(defaults: defaults)
        store.activate(owner, transport: Server(owner: owner, rows: []))
        await store.synchronize()
        let live = FirstReplay(defaults: defaults)
        live.keep([trip], now: Date.now - week - 1)
        live.bind(to: owner, now: Date.now - week - 1); check(live.isWaiting(for: owner), "It was current at sign-in"); live.claim(for: owner, in: store)
        expect(store.visits.isEmpty, "An open app must not import a draft older than seven days")
        store.suspend()

        let existing = TravelStore(defaults: defaults)
        let returning = UUID()
        let arrival = TravelVisit(countryId: "JP", year: 2024, month: 4, day: 1)
        existing.activate(returning, transport: Server(owner: returning, rows: [arrival]))
        await existing.synchronize()
        let stay = ReplayTrips.find(in: report([("JP", "2024-04-01"), ("JP", "2024-04-08")]), region: nil)
        check(stay.trips.count == 1, "Two photo days belong to a single stay")
        expect(FirstReplay.missing(from: existing, stay.trips).isEmpty,
               "An existing arrival inside the photographed stay must not be offered as a second trip")

        let pending = FirstReplay(defaults: defaults)
        let missing = ReplayTrip(country: "PT", year: 2024)
        pending.keep([missing])
        pending.bind(to: returning); pending.claim(for: returning, in: existing)
        check(pending.offer(for: returning) == [missing], "A missing country needs a decision")
        let reopened = FirstReplay(defaults: defaults)
        reopened.bind(to: returning); reopened.claim(for: returning, in: existing)
        expect(reopened.offer(for: returning) == [missing], "A pending offer must survive a restart for its owner")
        check(reopened.offer(for: owner).isEmpty, "Another account must not see the pending offer")
        reopened.bind(to: owner)
        expect(reopened.offer(for: returning).isEmpty && !reopened.accept([missing], in: existing),
               "Switching accounts must retire the previous offer even if its owner returns")
        reopened.keep([ReplayTrip(country: "FR", year: 2022)])
        reopened.bind(to: returning); reopened.claim(for: returning, in: existing)
        expect(!reopened.accept([missing], in: existing) && reopened.offer(for: returning).map(\.country) == ["FR"],
               "An old selection must not replace trips from a new offer")

        // Two isolated US photos can each have only month precision across time zones.
        let samples = ["2024-05-12T06:30:00Z", "2024-05-21T06:30:00Z"].map {
            PhotoCountryScan.Sample(country: "US", creationDate: try! Date($0, strategy: .iso8601))
        }
        let report = try! PhotoCountryScan.collect(total: 500, excluding: [], permission: .limited, gap: 90,
            access: { .limited }, progress: { _, _ in }) { index in
                index < samples.count ? samples[index] : .init(country: "JP", creationDate: day("2024-05-16"))
            }
        let found = ReplayTrips.find(in: report, region: nil)
        let selected = found.trips + found.stopovers
        let fresh = UUID()
        existing.activate(fresh, transport: Server(owner: fresh, rows: []))
        await existing.synchronize()
        expect(existing.addSelectedCountries(selected.map(\.visit), for: fresh) == selected.count,
               "Selecting every offered stopover must produce a savable batch (\(existing.errorMessage ?? "unknown"))")
        if !failures.isEmpty {
            print(failures.map { "FAIL: " + $0 }.joined(separator: "\n"))
            exit(1)
        }
    }

    /// The moments before and after an account exists.
    @MainActor static func journal() async {
        func device() -> UserDefaults {
            let name = "replay-checks-\(UUID().uuidString)"
            return UserDefaults(suiteName: name)!
        }
        let owner = UUID(), found = [ReplayTrip(country: "JP", year: 2024, month: 4, day: 9), ReplayTrip(country: "PT", year: 2025, month: 8, day: 8),
                                      ReplayTrip(country: "JP", year: 2025, month: 11, day: 2)]
        func synced(_ defaults: UserDefaults, _ owner: UUID, _ rows: [TravelVisit] = []) async -> TravelStore {
            let store = TravelStore(defaults: defaults)
            let transport = Server(owner: owner, rows: rows)
            store.activate(owner, transport: transport)
            await store.synchronize()
            check(store.canAddSelectedCountries, "The first sync finishes")
            return store
        }

        var defaults = device()
        var replay = FirstReplay(defaults: defaults)
        check(!replay.wasWelcomed && replay.trips.isEmpty, "A new device starts fresh")
        replay.open(); replay.keep(found); replay.close()
        check(replay.wasWelcomed && !replay.isOpen, "Leaving is remembered")
        // Close the app before signing in.
        replay = FirstReplay(defaults: defaults)
        check(replay.trips == found && replay.wasWelcomed, "Trips survive a relaunch")
        let waiting = TravelStore(defaults: defaults)
        waiting.activate(owner)
        replay.bind(to: owner); replay.claim(for: owner, in: waiting)
        check(waiting.visits.isEmpty && replay.isWaiting(for: owner), "Nothing is added before the account is checked")
        let fresh = await synced(defaults, owner)
        replay.bind(to: owner); replay.claim(for: owner, in: fresh)
        check(fresh.visits.count == 3 && replay.packed(for: owner) == 3, "A new Journal gets every trip at once")
        check(fresh.visits.allSatisfy { $0.memory.isEmpty && $0.city.isEmpty && $0.rating == nil }, "Only a country and date are saved")
        check(fresh.countries.count == 2 && fresh.countries.allSatisfy { $0.stars == nil && $0.rank == nil },
              "Return visits share a single unrated stamp in the new Journal")
        replay.bind(to: owner); replay.claim(for: owner, in: fresh)
        check(fresh.visits.count == 3 && replay.trips.isEmpty, "Claiming twice adds nothing")
        check(FirstReplay(defaults: defaults).trips.isEmpty, "The device copy is gone")

        // Reinstall, watch again, then sign in to the account that has them.
        defaults = device()
        replay = FirstReplay(defaults: defaults)
        replay.keep(found + [ReplayTrip(country: "PE", year: 2019, month: 7, day: 1)])
        let returning = await synced(defaults, owner, found.map(\.visit))
        replay.bind(to: owner); replay.claim(for: owner, in: returning)
        check(returning.visits.count == 3 && replay.packed(for: owner) == nil, "An existing Journal is left alone")
        check(replay.offer(for: owner).map(\.country) == ["PE"], "Only the missing trip is offered")
        check(replay.offer(for: UUID()).isEmpty, "Another account never sees the offer")
        check(replay.accept(replay.offer(for: owner), in: returning) && returning.visits.count == 4, "Accepting adds it")
        let stranger = await synced(device(), UUID())
        check(!replay.accept(found, in: stranger), "An offer can’t be used by another account")

        // Adding another stay must leave the country's stars in place.
        defaults = device()
        replay = FirstReplay(defaults: defaults)
        var rated = found[0].visit
        rated.rating = 4
        let ranked = await synced(defaults, owner, [rated])
        replay.keep(found)
        replay.bind(to: owner); replay.claim(for: owner, in: ranked)
        check(replay.accept(replay.offer(for: owner), in: ranked), "Accept the missing stays")
        let japan = ranked.countries.first { $0.id == "JP" }
        check(japan?.visits.count == 2 && japan?.stars == 4 && japan?.rank == 1,
              "A replay keeps the original stars and rank when adding a return visit")

        // Someone who deleted all their visits doesn't get them back unasked.
        defaults = device()
        replay = FirstReplay(defaults: defaults)
        replay.keep([found[0]])
        let emptied = await synced(defaults, owner)
        let visit = TravelVisit(countryId: "BR", year: 2020)
        check(emptied.save(visit) && emptied.delete(visit) && emptied.visits.isEmpty && emptied.hasHistory, "A deleted visit is still history")
        replay.bind(to: owner); replay.claim(for: owner, in: emptied)
        check(emptied.visits.isEmpty && replay.offer(for: owner).count == 1, "They are asked first")

        // Decline at the gate, erase, expire, and damaged files.
        defaults = device()
        replay = FirstReplay(defaults: defaults)
        replay.keep(found); replay.keepsTrips = false
        let declined = await synced(defaults, owner)
        replay.bind(to: owner); replay.claim(for: owner, in: declined)
        check(declined.visits.isEmpty && replay.trips.isEmpty && replay.offer(for: owner).isEmpty, "Declining is final")
        replay.keep(found); replay.erase()
        check(FirstReplay(defaults: defaults).trips.isEmpty, "Deleting an account clears the device copy")
        replay.keep(found, now: .now.addingTimeInterval(-8 * 86400))
        check(FirstReplay(defaults: defaults).trips.isEmpty, "A copy lasts a week")
        replay.keep(found, now: .now.addingTimeInterval(86400))
        check(FirstReplay(defaults: defaults).trips.isEmpty, "A copy from the future is not trusted")
        replay.keep(found)
        let file = TravelStore.directory(for: defaults).appending(path: "first-replay.json")
        let text = try! String(contentsOf: file, encoding: .utf8)
        check(!text.contains("latitude") && !text.contains("photo"), "The copy has no coordinates or photos")
        try! Data("broken".utf8).write(to: file)
        check(FirstReplay(defaults: defaults).trips.isEmpty, "A damaged copy is ignored")

        // The list belongs to whoever signs in first, and a choice is remembered.
        defaults = device()
        replay = FirstReplay(defaults: defaults)
        let other = UUID()
        replay.keep(found); replay.bind(to: owner)
        check(replay.trips.isEmpty && FirstReplay(defaults: defaults).isWaiting(for: owner), "Signing in claims the list right away")
        replay = FirstReplay(defaults: defaults)
        replay.bind(to: other)
        check(!replay.isWaiting(for: other) && !FirstReplay(defaults: defaults).isWaiting(for: owner), "A second person deletes it")
        replay.keep(found); replay.keepsTrips = false
        check(!FirstReplay(defaults: defaults).keepsTrips, "Declining survives a relaunch")
        replay.keep([found[0]])
        check(!replay.keepsTrips, "Editing a replay does not opt back into adding trips")
        replay.bind(to: owner)
        check(!FirstReplay(defaults: defaults).isWaiting(for: owner), "A declined list is gone before any sync")
        replay.keep([found[0], ReplayTrip(country: found[0].country, year: found[0].year, month: found[0].month)])
        check(replay.trips.count == 1, "Two entries that may be the same trip never block the rest")
        let watched = await synced(defaults, owner)
        replay.bind(to: owner)
        replay.claim(for: owner, in: watched, asking: true)
        check(watched.visits.isEmpty && replay.offer(for: owner).count == 1, "Nothing is added unasked when friends can see it")
        replay.decline()
        check(!FirstReplay(defaults: defaults).isWaiting(for: owner), "Declining an offer deletes the list")

        // A very large library still saves in one step.
        defaults = device()
        replay = FirstReplay(defaults: defaults)
        let many = (0..<1200).map { ReplayTrip(country: CountryRepository.countries[$0 % 195].id, year: 2000 + $0 / 60, month: 1 + $0 / 5 % 12, day: 10) }
        replay.keep(many)
        let large = await synced(defaults, owner), start = Date.now
        replay.bind(to: owner); replay.claim(for: owner, in: large)
        check(large.visits.count == 1200, "Every trip of a large library is saved")
        check(Date.now.timeIntervalSince(start) < 3, "Saving them doesn’t freeze the app")
    }
}

private actor InterruptedPull: TravelSyncing {
    func syncVisits(owner: UUID, since: Int64, changes: [VisitChange], ranking: CountryRanking?) async throws -> VisitPage {
        guard since == 0 else { throw URLError(.notConnectedToInternet) }
        let visit = TravelVisit(countryId: "PT", year: 2023)
        let row = VisitChange(id: visit.id, revision: 1, operation: UUID(), deleted: false, payload: visit)
        return VisitPage(owner: owner, rows: [row], receipts: [], more: true)
    }
}

private actor Server: TravelSyncing {
    let owner: UUID
    let rows: [TravelVisit]
    init(owner: UUID, rows: [TravelVisit]) { self.owner = owner; self.rows = rows }

    func syncVisits(owner: UUID, since: Int64, changes: [VisitChange], ranking: CountryRanking?) async throws -> VisitPage {
        guard changes.isEmpty else { throw URLError(.notConnectedToInternet) }
        let saved = since > 0 ? [] : rows.enumerated().map { VisitChange(id: $1.id, revision: Int64($0 + 1), operation: UUID(), deleted: false, payload: $1) }
        return VisitPage(owner: owner, rows: saved, receipts: [], more: false)
    }
}
