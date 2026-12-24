import Foundation

/// Stars, order and the average queue. Everything here is synthetic.
extension TravelChecks {
    private static func codes(_ store: TravelStore, stars: Int? = nil) -> [String] {
        store.countries.filter { stars == nil || $0.stars == stars }.map(\.id)
    }
    private static func stars(_ store: TravelStore, _ id: String) -> Int? { store.countries.first { $0.id == id }?.stars }
    private static func rank(_ store: TravelStore, _ id: String) -> Int? { store.countries.first { $0.id == id }?.rank }
    private static func waitForStars(_ server: SyntheticTravelServer, _ count: Int) async {
        for _ in 0..<400 {
            if await server.ratings.count >= count { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        preconditionFailure("Expected \(count) ratings")
    }

    static func checkCountryStars(in root: URL) async throws {
        let store = TravelStore(directory: root.appending(path: "stars"))
        let old = TravelVisit(countryId: "FR", year: 2020, rating: 2, memory: "First time")
        let recent = TravelVisit(countryId: "FR", year: 2024, rating: 4)
        for visit in [old, recent, TravelVisit(countryId: "JP", year: 2023, rating: 5), TravelVisit(countryId: "IT", year: 2022),
                      TravelVisit(countryId: "MA", year: 2021), TravelVisit(countryId: "ES", year: 2019, rating: 4)] {
            precondition(store.save(visit))
        }
        // A return without stars does not hide the newest rating.
        let latest = TravelVisit(countryId: "FR", year: 2025)
        precondition(store.save(latest) && stars(store, "FR") == 4)
        precondition(store.rankCountries(["IT", "ES", "FR", "JP"]))

        // Stars lead. The order made by hand decides within a level, and
        // countries without stars follow it too. Only rated ones have a number.
        precondition(codes(store) == ["JP", "ES", "FR", "IT", "MA"])
        precondition(store.countries.map(\.rank) == [1, 2, 3, nil, nil])
        precondition(store.rankedCountryIDs == ["IT", "ES", "FR", "JP"], "Reading the Journal never rewrites the ranking")

        // A new rating goes first in its level and writes every visit. Italy
        // was ranked before and keeps its place behind the rated countries.
        precondition(store.rate("MA", stars: 4) == .saved)
        precondition(codes(store) == ["JP", "MA", "ES", "FR", "IT"] && store.rankedCountryIDs == ["JP", "MA", "ES", "FR", "IT"])
        precondition(store.rate("FR", stars: 5, at: 1) == .saved)
        precondition(codes(store) == ["JP", "FR", "MA", "ES", "IT"])
        precondition(store.visits.filter { $0.countryId == "FR" }.allSatisfy { $0.rating == 5 })
        precondition(store.visits.first { $0.id == old.id }?.memory == "First time")

        // Exact order within a level, past either end, and nothing to do.
        precondition(store.rate("ES", stars: 4, at: 0) == .saved && codes(store, stars: 4) == ["ES", "MA"])
        precondition(store.rate("ES", stars: 4, at: 99) == .saved && codes(store, stars: 4) == ["MA", "ES"])
        precondition(store.rate("ES", stars: 4, at: 1) == .unchanged && store.rate("ES", stars: 4) == .unchanged)
        precondition(store.rate("IT", stars: nil) == .unchanged && store.rankedCountryIDs.last == "IT")

        // Off the strings means out of the order, without touching anyone else.
        precondition(store.rate("FR", stars: nil) == .saved)
        precondition(stars(store, "FR") == nil && store.visits.allSatisfy { $0.countryId != "FR" || $0.rating == nil })
        precondition(store.rankedCountryIDs == ["JP", "MA", "ES", "IT"] && rank(store, "ES") == 3)
        precondition(store.rate("FR", stars: 1) == .saved && store.rankedCountryIDs == ["JP", "MA", "ES", "FR", "IT"])

        // The hand has to match what is on screen, in this workspace.
        let snapshot = store.starsSnapshot
        precondition(store.save(TravelVisit(countryId: "JP", year: 2018)) && store.starsSnapshot == snapshot)
        precondition(store.rate("ES", stars: 5, replacing: snapshot) == .saved)
        guard case .blocked = store.rate("ES", stars: 3, replacing: snapshot) else { preconditionFailure("Stale strings") }
        guard case .blocked = store.rate("PT", stars: 3), case .blocked = store.rate("ES", stars: 6) else {
            preconditionFailure("Only visited countries and real stars")
        }
        let before = store.starsSnapshot
        store.suspend()
        guard case .blocked = store.rate("ES", stars: 3) else { preconditionFailure("Locked journal") }
        store.activate(nil)
        guard case .blocked = store.rate("ES", stars: 3, replacing: before) else { preconditionFailure("Another workspace") }
        precondition(stars(store, "ES") == 5)
    }

    static func checkStarsInEditor(in root: URL) async throws {
        let store = TravelStore(directory: root.appending(path: "stars-editor"))
        let first = TravelVisit(countryId: "FR", year: 2020)
        precondition(store.save(first, replacing: nil, stars: .set(4)))
        precondition(stars(store, "FR") == 4 && store.rankedCountryIDs == ["FR"])
        // The next visit carries the country's stars, so the first can go.
        var second = TravelVisit(countryId: "FR", year: 2024, rating: 1)
        precondition(store.save(second, replacing: nil, stars: .keep))
        second.rating = 4
        precondition(store.visits.first == second)
        precondition(store.delete(store.visits[1]) && stars(store, "FR") == 4)
        // Notes and stars save as one change, or neither does.
        var edited = second
        edited.memory = "With stars"
        precondition(store.save(edited, replacing: second, stars: .set(2)) && stars(store, "FR") == 2)
        precondition(!store.save(second, replacing: second, stars: .set(5)) && stars(store, "FR") == 2)
        precondition(store.visits.first?.memory == "With stars")

        // Earlier versions rated each visit. Removing or redating the newest
        // one keeps the country's stars.
        let low = TravelVisit(countryId: "JP", year: 2019, rating: 2), high = TravelVisit(countryId: "JP", year: 2023, rating: 5)
        precondition(store.save(low) && store.save(high) && stars(store, "JP") == 5)
        var earlier = high
        earlier.year = 2010
        precondition(store.save(earlier, replacing: high, stars: .keep) && stars(store, "JP") == 5)
        precondition(store.delete(store.visits.first { $0.id == high.id }!) && stars(store, "JP") == 5)
        precondition(store.delete(store.removal(ofCountry: "JP")) && store.countries.map(\.id) == ["FR"])
    }

    /// Stars and order land together, also when the file can't be written.
    static func checkStarsAreAtomic(in root: URL) async throws {
        let directory = root.appending(path: "stars-atomic"), owner = UUID()
        let store = TravelStore(directory: directory)
        store.activate(owner)
        for id in ["FR", "JP"] { precondition(store.save(TravelVisit(countryId: id, year: 2020))) }
        precondition(store.rate("FR", stars: 4) == .saved && store.rate("JP", stars: 5) == .saved)
        let file = directory.appending(path: "\(owner.uuidString).json"), good = try Data(contentsOf: file)
        let visits = store.visits
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file.appending(path: "blocked"), withIntermediateDirectories: true)
        guard case .blocked = store.rate("FR", stars: 5, at: 0) else { preconditionFailure("The disk refused") }
        precondition(store.visits == visits && store.rankedCountryIDs == ["JP", "FR"] && stars(store, "FR") == 4)
        try FileManager.default.removeItem(at: file)
        try good.write(to: file)
        let reopened = TravelStore(directory: directory)
        reopened.activate(owner)
        precondition(reopened.visits == visits && codes(reopened) == ["JP", "FR"])
    }

    static func checkStarsGuards(in root: URL) async throws {
        let owner = UUID(), server = SyntheticTravelServer(owner)
        let phone = TravelStore(directory: root.appending(path: "stars-phone"), retryDelays: [], starsDelay: .milliseconds(1))
        let duo = TravelStore(directory: root.appending(path: "stars-duo"), retryDelays: [], starsDelay: .milliseconds(1))
        phone.activate(owner, transport: server)
        let trips = ["FR", "JP", "IT", "MA"].map { TravelVisit(countryId: $0, year: 2020) }
        for trip in trips { precondition(phone.save(trip)) }
        await phone.synchronize()

        // Half of a journal can't show where a stamp belongs.
        duo.activate(owner, transport: server)
        await server.set(.stopAfterPage)
        await duo.synchronize()
        guard case .blocked = duo.rate(duo.visits[0].countryId, stars: 3) else { preconditionFailure("Partial sync") }
        precondition(!duo.hasPendingChanges)
        await server.set(.normal)
        await duo.synchronize()

        // Two devices rate the same country. The visit conflict is shown, and
        // only that country waits for it.
        precondition(duo.rate("FR", stars: 5) == .saved)
        await duo.synchronize()
        await waitForStars(server, 1)
        precondition(phone.rate("FR", stars: 2) == .saved)
        await phone.synchronize()
        precondition(phone.hasConflicts && phone.conflicts.map(\.countryId) == ["FR"])
        guard case .blocked = phone.rate("FR", stars: 3) else { preconditionFailure("Unresolved visit") }
        try? await Task.sleep(for: .milliseconds(40))
        let held = await server.ratings
        precondition(held.map(\.stars) == [5], "Stars in conflict wait")
        precondition(phone.resolve(phone.conflicts[0], keepLocal: false, replacing: phone.visits.first { $0.countryId == "FR" }))
        if phone.rankingConflict != nil {
            guard case .blocked = phone.rate("JP", stars: 3) else { preconditionFailure("Unresolved order") }
            precondition(phone.resolveRanking(phone.rankingConflict!, keepLocal: false, replacing: phone.rankedCountryIDs))
        }
        await phone.synchronize()
        try? await Task.sleep(for: .milliseconds(40))
        precondition(stars(phone, "FR") == 5)
        let settled = await server.ratings
        precondition(settled.map(\.stars) == [5], "Stars that lost to another device are never sent")

        // A country deleted here may still have a visit elsewhere. Its place stays.
        precondition(phone.rate("JP", stars: 4) == .saved && phone.rate("IT", stars: 3) == .saved)
        await phone.synchronize()
        phone.activate(owner)
        phone.suspend()
        phone.activate(owner)
        precondition(phone.delete(phone.visits.first { $0.countryId == "JP" }!))
        precondition(phone.rate("MA", stars: 1) == .saved && phone.rankedCountryIDs == ["FR", "IT", "MA"])
        await duo.synchronize()
        precondition(duo.save(TravelVisit(countryId: "JP", year: 2025)))
        await duo.synchronize()
        phone.activate(owner, transport: server)
        await phone.synchronize()
        precondition(phone.rankedCountryIDs == ["FR", "JP", "IT", "MA"])
    }

    static func checkStarsQueue(in root: URL) async throws {
        let owner = UUID(), other = UUID(), server = SyntheticTravelServer(owner)
        let directory = root.appending(path: "stars-queue")
        func open() -> TravelStore {
            TravelStore(directory: directory, retryDelays: [], starsDelay: .milliseconds(30))
        }
        var phone = open()
        // Stars from before this version, and stars without an account, are never sent.
        precondition(phone.save(TravelVisit(countryId: "PT", rating: 5)) && phone.rate("PT", stars: 3) == .saved)
        phone.activate(owner, transport: server)
        await phone.synchronize()
        for id in ["FR", "JP", "IT"] { precondition(phone.save(TravelVisit(countryId: id, year: 2020, rating: id == "IT" ? 4 : nil))) }
        await phone.synchronize()
        try? await Task.sleep(for: .milliseconds(60))
        let none = await server.ratings
        precondition(none.isEmpty)

        // Only the last of several quick changes is sent, and moving a stamp
        // within its level sends nothing.
        for value in [1, 2, 3, 4] { precondition(phone.rate("FR", stars: value) == .saved) }
        await phone.synchronize()
        await waitForStars(server, 1)
        precondition(phone.rate("FR", stars: 4, at: 1) == .saved)
        await phone.synchronize()
        try? await Task.sleep(for: .milliseconds(60))
        let one = await server.ratings
        precondition(one.map(\.country) == ["FR"] && one[0].stars == 4 && one[0].visited, "Sent once, after its visit")

        // Offline, stars wait on this device through a relaunch. Clearing them
        // replaces the earlier choice.
        await server.set(.offline)
        precondition(phone.rate("JP", stars: 5) == .saved && phone.rate("IT", stars: 2) == .saved && phone.rate("IT", stars: nil) == .saved)
        await phone.synchronize()
        phone.suspend()
        phone = open()

        // Another account on this device neither sees nor sends them.
        phone.activate(other, transport: SyntheticTravelServer(other))
        await phone.synchronize()
        try? await Task.sleep(for: .milliseconds(60))
        await server.set(.normal)
        await server.refuseStars(SyntheticTravelServer.Unavailable())
        phone.activate(owner, transport: server)
        await phone.synchronize()
        try? await Task.sleep(for: .milliseconds(80))
        precondition(stars(phone, "JP") == 5 && phone.errorMessage == nil && !phone.hasPendingChanges && phone.status == nil,
                     "A missing average is never the person's problem")
        await server.refuseStars(nil)
        phone.suspend()
        phone = open()
        phone.activate(owner, transport: server)
        await phone.synchronize()
        await waitForStars(server, 3)
        let sent = await server.ratings.dropFirst().sorted { $0.country < $1.country }
        precondition(sent.map(\.country) == ["IT", "JP"] && sent.map(\.stars) == [nil, 5])
        precondition(phone.starsSent > 0)

        // A refusal is final. The last visit takes unsent stars with it.
        await server.refuseStars(CountryStarsRefused())
        precondition(phone.rate("JP", stars: 1) == .saved)
        await phone.synchronize()
        try? await Task.sleep(for: .milliseconds(80))
        await server.refuseStars(SyntheticTravelServer.Unavailable())
        precondition(phone.rate("FR", stars: 1) == .saved)
        await phone.synchronize()
        try? await Task.sleep(for: .milliseconds(60))
        precondition(phone.delete(phone.removal(ofCountry: "FR")))
        await phone.synchronize()
        await server.refuseStars(nil)
        await phone.synchronize()
        try? await Task.sleep(for: .milliseconds(80))
        let final = await server.ratings
        precondition(final.count == 3 && stars(phone, "JP") == 1)
    }

    static func checkOldLog(in root: URL, fixture: Data) async throws {
        let owner = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
        let directory = root.appending(path: "old-log")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appending(path: "\(owner.uuidString).json")
        try fixture.write(to: file)
        let store = TravelStore(directory: directory, retryDelays: [])
        store.activate(owner)
        precondition(store.isAvailable && store.errorMessage == nil && store.visits.count == 7 && store.hasPendingChanges)
        precondition(store.rankedCountryIDs == ["IT", "FR", "JP"] && store.suggestionSettings == Data([4]))
        precondition(codes(store) == ["JP", "FR", "ES", "PT", "IT", "MA"])
        let untouched = try Data(contentsOf: file)
        precondition(untouched == fixture, "Opening the Journal writes nothing")
        precondition(store.rate("MA", stars: 4, at: 1) == .saved)
        precondition(store.rankedCountryIDs == ["JP", "FR", "MA", "ES", "PT", "IT"])
        let reopened = TravelStore(directory: directory, retryDelays: [])
        reopened.activate(owner)
        precondition(reopened.countries == store.countries)
    }

    static func checkStrings() {
        let phone = JournalStrings.Space(width: 393, usable: 393)
        let narrow = JournalStrings.Space(width: 320, usable: 320)
        let duo = JournalStrings.Space(width: 476, usable: 376, stamp: 80, hung: 156)
        let tablet = JournalStrings.Space(width: 1024, usable: 1024)
        precondition(phone.perString == 4 && narrow.perString == 3 && duo.perString == 4 && tablet.perString == 8)
        let ids = (0..<20).map { "C\($0)" }
        let levels = [Array(ids[0..<2]), [], [], Array(ids[2..<7]), Array(ids[7..<11]), Array(ids[11..<20])]

        // Hidden when empty, wrapped when full, always in order.
        let rest = JournalStrings(levels: levels, space: phone)
        precondition(rest.rows.map(\.level) == [5, 5, 5, 4, 3, 3, 0] && rest.rows.map(\.line) == [0, 1, 2, 0, 0, 1, 0])
        precondition(rest.slots.count == 20 && rest.height == 7 * 170 + 4 * 8)
        for strings in [rest, JournalStrings(levels: levels, space: narrow), JournalStrings(levels: levels, space: tablet)] {
            for level in levels {
                let places = level.compactMap { strings.slots[$0] }
                precondition(zip(places, places.dropFirst()).allSatisfy { ($0.row, $0.x) < ($1.row, $1.x) })
                precondition(places.allSatisfy { $0.x > 0 && $0.x < strings.space.usable })
            }
        }

        // Lifted, every level shows with room for one more, and rows hold
        // still wherever the stamp goes.
        let id = "C7"
        let lifted = JournalStrings(levels: levels, space: phone, lifted: id)
        precondition(lifted.rows.map(\.level) == [5, 5, 5, 4, 3, 3, 2, 1, 0] && lifted.slots[id] == nil)
        for row in lifted.rows {
            for x in stride(from: CGFloat(-40), through: 433, by: 7) {
                let point = CGPoint(x: x, y: row.y + min(20, row.height - 41))
                let place = lifted.place(at: point)!
                precondition(place.level == row.level && (0...levels[row.level].count).contains(place.index))
                let open = JournalStrings(levels: levels, space: phone, lifted: id, over: place)
                precondition(open.rows == lifted.rows && open.place(at: point) == place, "A gap never moves its own target")
            }
        }
        // Dropping on a neighbor's old spot takes that exact position.
        for (index, other) in levels[3].enumerated() {
            let slot = lifted.slots[other]!
            if index < 4 {
                let open = JournalStrings(levels: levels, space: phone, lifted: id, over: .init(level: 3, index: index))
                precondition(open.place(at: CGPoint(x: slot.x, y: slot.y)) == .init(level: 3, index: index))
            }
        }
        precondition(lifted.place(at: CGPoint(x: 200, y: 99_999))?.level == 0 && lifted.place(at: CGPoint(x: 200, y: -500))?.level == 5)
        let empty = JournalStrings(levels: [[], [], [], [], [], []], space: phone)
        precondition(empty.rows.isEmpty && empty.height == 0 && empty.place(at: .zero) == nil)
        let all = JournalStrings(levels: [(0..<195).map(String.init), [], [], [], [], []], space: phone)
        precondition(all.rows.count == 49 && all.slots.count == 195)
    }

    /// Lifting a stamp without moving it must never point at another level,
    /// also when it hangs alone.
    static func checkStationaryHolds() {
        let arrangements: [[[String]]] = [
            [["A"], ["B"], ["C"], ["D"], ["E"], ["F"]],
            [[], ["A"], [], [], [], []],
            [["A", "B", "C"], [], [], [], ["D"], ["E", "F"]],
            [(0..<9).map { "L\($0)" }, [], ["A"], (0..<5).map { "M\($0)" }, [], ["B"]]
        ]
        for width in [320, 393, 440, 1024] as [CGFloat] {
            let space = JournalStrings.Space(width: width, usable: width)
            for levels in arrangements {
                let rest = JournalStrings(levels: levels, space: space)
                for (level, ids) in levels.enumerated() {
                    for (index, id) in ids.enumerated() {
                        let slot = rest.slots[id]!, from = rest.rows[slot.row]
                        let lifted = JournalStrings(levels: levels, space: space, lifted: id, over: .init(level: level, index: index))
                        let row = lifted.rows.first { $0.id == from.id }!
                        precondition(row.height == from.height, "The level it came from keeps its height")
                        let point = CGPoint(x: slot.x, y: slot.y + row.y - from.y)
                        precondition(lifted.place(at: point) == .init(level: level, index: index))
                    }
                }
            }
        }
    }

    /// The wait starts again with every change, and a late choice can't undo a newer one.
    static func checkStarsTiming(in root: URL) async throws {
        let owner = UUID(), server = SyntheticTravelServer(owner)
        let phone = TravelStore(directory: root.appending(path: "stars-timing"), retryDelays: [], starsDelay: .milliseconds(400))
        phone.activate(owner, transport: server)
        precondition(phone.save(TravelVisit(countryId: "BR", year: 2024)) && !phone.hasSharedStars)
        await phone.synchronize()
        for value in [1, 2, 5] {
            precondition(phone.rate("BR", stars: value) == .saved && phone.hasSharedStars)
            await phone.synchronize()
            try await Task.sleep(for: .milliseconds(260))
        }
        let early = await server.ratings
        precondition(early.isEmpty, "Nothing is sent while someone is still choosing")
        await waitForStars(server, 1)
        let sent = await server.ratings
        precondition(sent.map(\.stars) == [5])

        // Another device clears the stars before this one has sent its own.
        let duo = TravelStore(directory: root.appending(path: "stars-timing-duo"), retryDelays: [], starsDelay: .milliseconds(1))
        duo.activate(owner, transport: server)
        await duo.synchronize()
        precondition(phone.rate("BR", stars: 4) == .saved)
        await phone.synchronize()
        await duo.synchronize()
        precondition(duo.rate("BR", stars: nil) == .saved)
        await duo.synchronize()
        await waitForStars(server, 2)
        try await Task.sleep(for: .milliseconds(600))
        let final = await server.ratings
        precondition(final.map(\.stars) == [5, nil], "Cleared stars stay cleared")

        // The note about the average is shown once per account.
        phone.suspend()
        phone.activate(owner)
        precondition(phone.hasSharedStars)
        phone.activate(nil)
        precondition(!phone.hasSharedStars)
    }

    /// Trip photos follow the country's calendar, whatever the phone's time zone.
    static func checkPhotoDates() {
        let format = ISO8601DateFormatter()
        func contains(_ visit: TravelVisit, _ instants: [String]) -> [Bool] {
            instants.map { visit.photoDates!.contains(format.date(from: $0)!) }
        }
        let own = NSTimeZone.default
        defer { NSTimeZone.default = own }
        for zone in ["UTC", "Pacific/Pago_Pago", "Pacific/Kiritimati"] {
            NSTimeZone.default = TimeZone(identifier: zone)!
            let day = ["2025-07-09T23:59:00", "2025-07-10T00:01:00", "2025-07-10T23:59:00", "2025-07-11T00:01:00"]
            let japan = TravelVisit(countryId: "JP", year: 2025, month: 7, day: 10, durationDays: 1)
            precondition(contains(japan, day.map { $0 + "+09:00" }) == [false, true, true, false])
            let kiribati = TravelVisit(countryId: "KI", year: 2025, month: 7, day: 10, durationDays: 1)
            precondition(contains(kiribati, day.map { $0 + "+14:00" })[1])
            let states = TravelVisit(countryId: "US", year: 2025, month: 7, day: 10, durationDays: 3)
            precondition(contains(states, ["2025-07-10T00:01:00-04:00", "2025-07-12T23:59:00-10:00", "2025-07-13T12:00:00-10:00"]) == [true, true, false])
            let month = TravelVisit(countryId: "JP", year: 2025, month: 2)
            precondition(contains(month, ["2025-02-01T00:01:00+09:00", "2025-02-28T23:59:00+09:00", "2025-03-01T00:01:00+09:00"]) == [true, true, false])
        }
        precondition(TravelVisit(countryId: "JP").photoDates == nil)
    }
}
