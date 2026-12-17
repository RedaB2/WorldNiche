import Foundation
import ImageIO
import UniformTypeIdentifiers

/// No URLSession or network. Models the RPC's revision and tombstone rules
/// with tiny pages so even a short journal exercises restore pagination.
private actor SyntheticTravelServer: TravelSyncing {
    enum Behavior {
        case normal, offline, loseReceipt, wrongOwner, missingReceipt, corruptReceipt, pause, stopAfterPage
        case missingRanking, reorderedReceipt, staleRanking
    }
    private var behavior = Behavior.normal
    private var rows: [UUID: VisitChange] = [:]
    private var order: CountryRanking?
    private var revision: Int64 = 0
    private var continuation: CheckedContinuation<Void, Never>?
    private let owner: UUID
    func waitUntilPaused() async {
        for _ in 0..<500 {
            if continuation != nil { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
        preconditionFailure("Expected a pending request")
    }

    init(_ owner: UUID) { self.owner = owner }
    func set(_ next: Behavior) { behavior = next }
    func resume() {
        behavior = .normal
        continuation?.resume()
        continuation = nil
    }

    func syncVisits(owner: UUID, since: Int64, changes: [VisitChange], ranking: CountryRanking?) async throws -> VisitPage {
        precondition(owner == self.owner && changes.count <= 20)
        if behavior == .offline || (behavior == .stopAfterPage && since > 0) {
            throw URLError(.notConnectedToInternet)
        }
        if behavior == .pause { await withCheckedContinuation { continuation = $0 } }
        var receipts: [VisitChange] = []
        for var change in changes {
            let old = rows[change.id]
            if old?.deleted != true && old?.operation != change.operation &&
                (change.deleted || change.revision == (old?.revision ?? 0)) {
                revision += 1
                change.revision = revision
                rows[change.id] = change
            }
            receipts.append(rows[change.id]!)
        }
        let accepted = ranking.flatMap { request in
            request.revision == (order?.revision ?? 0) && request.operation != order?.operation ? request : nil
        }
        let live = Set(rows.values.compactMap { $0.payload?.countryId })
        let ids = (accepted?.ids ?? order?.ids ?? []).filter(live.contains)
        if accepted != nil || ids != (order?.ids ?? []) {
            order = CountryRanking(revision: (order?.revision ?? 0) + 1,
                                   operation: accepted?.operation ?? UUID(), ids: ids)
        }
        if behavior == .loseReceipt { throw URLError(.networkConnectionLost) }
        if behavior == .corruptReceipt, let first = receipts.first, var value = first.payload {
            value.memory = "Bad response"
            receipts[0] = VisitChange(id: first.id, revision: first.revision, operation: first.operation,
                                      deleted: false, payload: value)
        }
        let page = rows.values.filter { $0.revision > since }.sorted { $0.revision < $1.revision }
        var result = order
        if behavior == .missingRanking { result = nil }
        if behavior == .staleRanking { result?.revision -= 1 }
        if behavior == .reorderedReceipt, let order {
            result = CountryRanking(revision: order.revision, operation: order.operation, ids: order.ids.reversed())
        }
        return VisitPage(owner: behavior == .wrongOwner ? UUID() : owner,
                         rows: Array(page.prefix(2)), receipts: behavior == .missingReceipt ? [] : receipts,
                         more: page.count > 2, ranking: result)
    }
}

@main @MainActor
struct TravelChecks {
    private static func checkStampRemoval(in root: URL) async {
        let owner = UUID(), server = SyntheticTravelServer(owner)
        let cache = root.appending(path: "remove-stamp")
        let phone = TravelStore(directory: cache, retryDelays: [])
        let duo = TravelStore(directory: root.appending(path: "remove-duo"), retryDelays: [])
        let lyon = TravelVisit(countryId: "FR", year: 2025, city: "Lyon")
        let paris = TravelVisit(countryId: "FR", year: 2025, city: "Paris")
        let nice = TravelVisit(countryId: "FR", year: 2024, city: "Nice")
        let kyoto = TravelVisit(countryId: "JP", year: 2023, city: "Kyoto")

        phone.activate(owner, transport: server)
        await phone.synchronize()
        precondition(phone.save(lyon))
        let first = phone.beginRankingInvitation(for: ["FR"])!
        precondition(first.proposed == ["FR"] && phone.rankedCountryIDs.isEmpty && phone.isChoosingRanking)
        precondition(phone.rankCountries(first.proposed, replacing: first.snapshot))
        phone.finishRankingInvitation(first)
        precondition(!phone.isChoosingRanking)
        precondition(phone.save(paris) && phone.beginRankingInvitation(for: ["FR"]) == nil)
        let stale = phone.removal(ofCountry: "FR")
        precondition(phone.save(nice) && phone.save(kyoto))
        precondition(!phone.delete(stale) && phone.visits.count == 4)
        let second = phone.beginRankingInvitation(for: ["JP", "JP", "FR", "IT"])!
        phone.finishRankingInvitation(first)
        precondition(phone.isChoosingRanking && second.proposed == ["FR", "JP"] && phone.rankedCountryIDs == ["FR"])
        precondition(phone.rankCountries(second.proposed, replacing: second.snapshot))
        phone.finishRankingInvitation(second)
        precondition(!phone.isChoosingRanking)
        phone.updatePublicStars(for: "FR", visit: lyon.id, stars: 4, workspace: phone.workspaceID)
        precondition(phone.publicStars(for: lyon) == 4 && phone.publicStars(for: paris) == nil)
        precondition(phone.visits.first(where: { $0.id == lyon.id })?.rating == nil)
        phone.updatePublicStars(for: "FR", visit: paris.id, stars: 2, workspace: UUID())
        precondition(phone.publicStars(for: lyon) == 4)
        phone.updatePublicStars(for: "FR", visit: nil, stars: nil, workspace: phone.workspaceID)
        precondition(phone.publicStars(for: lyon) == nil)
        let changed = phone.removal(ofCountry: "FR", year: 2025)
        var edited = paris
        edited.memory = "New details"
        precondition(phone.save(edited, replacing: paris))
        precondition(!phone.delete(changed) && phone.visits.contains(lyon) && phone.visits.contains(edited))
        await phone.synchronize()
        duo.activate(owner, transport: server)
        await duo.synchronize()
        precondition(duo.visits.count == 4)

        // A filtered stamp only deletes the confirmed year. Persist the whole
        // selection offline, then replay it through the usual sync queue.
        let selected = phone.removal(ofCountry: "FR", year: 2025)
        precondition(Set(selected.visits) == [lyon, edited])
        await server.set(.offline)
        precondition(phone.delete(selected))
        await phone.synchronize()
        precondition(phone.hasPendingChanges && phone.visits == [nice, kyoto])
        precondition(phone.rankedCountryIDs == ["FR", "JP"])
        phone.suspend()
        await server.set(.normal)
        phone.activate(owner, transport: server)
        await phone.synchronize()
        await duo.synchronize()
        precondition(!phone.hasPendingChanges && duo.visits == [nice, kyoto] && duo.rankedCountryIDs == ["FR", "JP"])

        let lifetime = phone.removal(ofCountry: "FR")
        phone.suspend()
        phone.activate(owner, transport: server)
        precondition(!phone.delete(lifetime) && phone.visits == [nice, kyoto])
        precondition(phone.delete(phone.removal(ofCountry: "FR")))
        await phone.synchronize()
        await duo.synchronize()
        precondition(duo.visits == [kyoto] && duo.rankedCountryIDs == ["JP"])
        precondition(!phone.delete(phone.removal(ofCountry: "FR")))
        precondition(!phone.hasPendingChanges && !duo.hasConflicts)
        precondition(phone.save(TravelVisit(countryId: "IT")))
        let old = phone.beginRankingInvitation(for: ["IT"])!
        phone.suspend()
        precondition(!phone.isChoosingRanking)
        phone.activate(UUID())
        precondition(phone.save(TravelVisit(countryId: "IT")))
        let current = phone.beginRankingInvitation(for: ["IT"])!
        phone.finishRankingInvitation(old)
        precondition(phone.isChoosingRanking)
        phone.finishRankingInvitation(current)
        precondition(!phone.isChoosingRanking && phone.rankedCountryIDs.isEmpty)
    }

    private static func checkRankingConflictWithPendingDeletes(in root: URL) async {
        let owner = UUID(), server = SyntheticTravelServer(owner)
        let phone = TravelStore(directory: root.appending(path: "conflict-phone"))
        let duo = TravelStore(directory: root.appending(path: "conflict-duo"))
        let france = TravelVisit(countryId: "FR"), morocco = TravelVisit(countryId: "MA")
        phone.activate(owner)
        for visit in [france, morocco, TravelVisit(countryId: "IT"), TravelVisit(countryId: "JP")] {
            precondition(phone.save(visit))
        }
        phone.activate(owner, transport: server)
        await phone.synchronize()
        duo.activate(owner, transport: server)
        await duo.synchronize()
        precondition(duo.rankCountries(["FR", "MA", "IT", "JP"]))
        await duo.synchronize()
        let draft = ["JP", "FR", "MA", "IT"]
        precondition(phone.rankCountries(draft))
        await phone.synchronize()
        precondition(phone.rankingConflict == draft)

        // Offline, both countries disappear from the displayed orders. Only
        // France still has a visit on the other device when the edits land.
        phone.activate(owner)
        precondition(phone.delete(france) && phone.delete(morocco))
        let repeatTrip = TravelVisit(countryId: "FR")
        precondition(duo.save(repeatTrip))
        await duo.synchronize()
        precondition(phone.resolveRanking(["JP", "IT"], keepLocal: true, replacing: ["IT", "JP"]))
        precondition(phone.rankedCountryIDs == ["JP", "IT"])
        phone.activate(owner, transport: server)
        await phone.synchronize()
        await duo.synchronize()
        let expected = ["JP", "FR", "IT"]
        precondition(phone.visits.contains(repeatTrip) && !phone.hasPendingChanges && !phone.hasConflicts)
        precondition(phone.rankedCountryIDs == expected && duo.rankedCountryIDs == expected)
        precondition(duo.save(TravelVisit(countryId: "MA")))
        await duo.synchronize()
        await phone.synchronize()
        precondition(phone.rankedCountryIDs == expected && duo.rankedCountryIDs == expected)
    }

    private static func checkRankings(in root: URL) async {
        let owner = UUID(), server = SyntheticTravelServer(owner)
        let cache = root.appending(path: "rankings")
        var phone = TravelStore(directory: cache, retryDelays: [])
        let duo = TravelStore(directory: root.appending(path: "rankings-duo"), retryDelays: [])
        let france = TravelVisit(countryId: "FR")
        let original = ["FR", "JP", "IT"]
        phone.activate(owner)
        precondition(phone.save(france) && phone.save(TravelVisit(countryId: "IT")) && phone.save(TravelVisit(countryId: "JP")))
        precondition(phone.rankCountries(original, replacing: phone.rankingSnapshot))
        precondition(phone.hasPendingRanking && phone.lastSyncedAt == nil)
        phone.activate(owner, transport: server)
        await phone.synchronize()
        precondition(phone.lastSyncedAt != nil && !phone.hasPendingRanking)
        let stale = phone.rankingSnapshot
        duo.activate(owner, transport: server)
        await duo.synchronize()
        precondition(duo.rankedCountryIDs == original)

        // A second reorder while the first acknowledgement is in flight wins.
        let updated = ["IT", "JP", "FR"]
        await server.set(.pause)
        precondition(duo.rankCountries(["JP", "FR", "IT"]))
        await server.waitUntilPaused()
        precondition(duo.rankCountries(updated) && duo.hasPendingRanking)
        await server.resume()
        await duo.synchronize()
        await phone.synchronize()
        precondition(duo.rankedCountryIDs == updated && !duo.hasConflicts && !duo.hasPendingChanges)
        precondition(phone.rankedCountryIDs == updated && !phone.rankCountries(["IT"], replacing: stale))

        // A lost response followed by another offline edit survives relaunch
        // and retries the newer order without a spurious conflict.
        let previousSync = phone.lastSyncedAt
        await server.set(.loseReceipt)
        precondition(phone.rankCountries(["JP", "IT", "FR"]))
        await phone.synchronize()
        await server.set(.offline)
        precondition(phone.rankCountries(original))
        await phone.synchronize()
        let oldWorkspace = phone.rankingSnapshot
        phone.suspend()
        phone = TravelStore(directory: cache, retryDelays: [.milliseconds(30)])
        phone.activate(owner, transport: server)
        precondition(phone.rankedCountryIDs == original && phone.hasPendingRanking && phone.lastSyncedAt == previousSync)
        precondition(!phone.rankCountries(["FR"], replacing: oldWorkspace))
        await phone.synchronize()
        precondition(phone.hasPendingRanking && phone.errorMessage != nil)
        await server.set(.normal)
        for _ in 0..<300 where phone.hasPendingRanking { try? await Task.sleep(for: .milliseconds(5)) }
        precondition(!phone.hasPendingChanges && !phone.hasConflicts && phone.errorMessage == nil)
        await duo.synchronize()
        precondition(duo.rankedCountryIDs == original)

        // An invalid response cannot silently acknowledge or reorder a write.
        await server.set(.reorderedReceipt)
        let saved = ["FR", "IT", "JP"]
        precondition(duo.rankCountries(saved))
        await duo.synchronize()
        precondition(duo.rankedCountryIDs == saved && duo.hasPendingRanking && duo.errorMessage != nil)
        await server.set(.normal)
        await duo.synchronize()
        await phone.synchronize()
        let confirmed = phone.lastSyncedAt
        for fault in [SyntheticTravelServer.Behavior.missingRanking, .staleRanking] {
            await server.set(fault)
            await phone.synchronize()
            precondition(phone.rankedCountryIDs == saved && phone.errorMessage != nil && phone.lastSyncedAt == confirmed)
        }

        // The other device logged a return trip. Deleting the last visit this
        // phone knows about must not send an explicit unrank for the country.
        await server.set(.normal)
        let second = TravelVisit(countryId: "FR")
        precondition(duo.save(second))
        await duo.synchronize()
        phone.activate(owner)
        precondition(phone.delete(france) && phone.rankedCountryIDs == ["IT", "JP"])
        precondition(phone.rankCountries(["JP", "IT"]))
        phone.activate(owner, transport: server)
        await phone.synchronize()
        precondition(phone.rankedCountryIDs == ["FR", "JP", "IT"] && phone.visits.contains(second))
        precondition(phone.rankCountries(saved))
        await phone.synchronize()
        await duo.synchronize()
        precondition(duo.delete(second))
        await duo.synchronize()
        precondition(duo.rankedCountryIDs == ["IT", "JP"])

        // A remote final deletion prunes both competing orders. Re-adding
        // that country later cannot bring back its old rank or draft.
        precondition(phone.rankCountries(["JP", "FR", "IT"]))
        await phone.synchronize()
        precondition(phone.rankingConflict == ["JP", "IT"] && !phone.canRankCountries)
        precondition(phone.save(TravelVisit(countryId: "FR")))
        await phone.synchronize()
        precondition(phone.rankingConflict == ["JP", "IT"] && phone.rankedCountryIDs == ["IT", "JP"])
        precondition(phone.resolveRanking(["JP", "IT"], keepLocal: true, replacing: ["IT", "JP"]))
        await phone.synchronize()
        await duo.synchronize()
        precondition(duo.rankedCountryIDs == ["JP", "IT"] && phone.canRankCountries)
        phone.activate(nil)
        precondition(phone.rankedCountryIDs.isEmpty && phone.lastSyncedAt == nil)
    }

    private static func checkSelectedCountries(in root: URL) async throws {
        let directory = root.appending(path: "selections")
        let owner = UUID(), server = SyntheticTravelServer(owner)
        let existing = TravelVisit(countryId: "FR", year: 2022, rating: 5, memory: "Keep this")
        let japan = TravelVisit(countryId: "JP", createdAt: 42)
        let france = TravelVisit(countryId: "FR", year: 2020)
        let italy = TravelVisit(countryId: "IT", year: 2023, month: 6, day: 17, createdAt: 42)
        let selected = [japan, italy, france]
        var phone = TravelStore(directory: directory)
        let guestWorkspace = phone.workspaceID
        precondition(phone.canAddSelectedCountries && phone.addSelectedCountries([], for: nil) == 0)
        precondition(phone.save(existing) && phone.rankCountries(["FR"]))
        precondition(phone.setSuggestionSettings(Data([4])))
        // A bad selection rejects the whole batch, including valid rows before it.
        for invalid in [TravelVisit(countryId: "XX"), TravelVisit(countryId: "IT", year: 9999),
                        TravelVisit(countryId: "IT", year: 2022, month: 2, day: 29), existing,
                        TravelVisit(countryId: "MA", city: "Private")] {
            precondition(phone.addSelectedCountries([japan, invalid], for: nil) == nil)
            precondition(phone.errorMessage != nil && phone.visits == [existing])
        }
        precondition(phone.addSelectedCountries(selected, for: nil) == nil && phone.visits == [existing])
        precondition(phone.addSelectedCountries([japan, italy, TravelVisit(countryId: "JP", year: 2021)], for: nil) == nil)
        precondition(phone.addSelectedCountries([japan, italy], for: nil) == 2)
        let guestLog = phone.visits
        precondition(guestLog.count == 3 && guestLog.contains(existing) && phone.rankedCountryIDs == ["FR"])
        precondition(phone.suggestionSettings == Data([4]) && !phone.hasPendingChanges && phone.errorMessage == nil)
        let unknown = guestLog.first { $0.countryId == "JP" }!
        precondition(unknown.year == nil && unknown.id != japan.id && unknown.createdAt != japan.createdAt)
        precondition(unknown.travelDate == "Date unknown")
        precondition(phone.photos.items(for: unknown.id).isEmpty)
        precondition(phone.addSelectedCountries(selected, for: nil) == nil && phone.visits == guestLog)
        phone.suspend()
        precondition(!phone.canAddSelectedCountries && phone.addSelectedCountries(selected, for: nil) == nil)
        phone.activate(nil)
        precondition(phone.workspaceID != guestWorkspace && phone.visits == guestLog)
        precondition(phone.addSelectedCountries([TravelVisit(countryId: "JP")], for: nil) == nil)

        // A failed initial pull cannot prove an empty journal. A successful
        // empty response does, including across a relaunch without connectivity.
        phone.activate(owner, transport: server)
        await server.set(.offline)
        await phone.synchronize()
        precondition(!phone.canAddSelectedCountries && phone.addSelectedCountries(selected, for: owner) == nil)
        await server.set(.normal)
        await phone.synchronize()
        precondition(phone.canAddSelectedCountries && phone.visits.isEmpty)
        precondition(phone.addSelectedCountries(selected, for: nil) == nil)
        precondition(phone.addSelectedCountries(selected, for: UUID()) == nil && phone.visits.isEmpty)
        let initialWorkspace = phone.workspaceID
        phone.activate(nil)
        precondition(phone.addSelectedCountries([TravelVisit(countryId: "KR")], for: owner) == nil)
        precondition(phone.visits == guestLog)
        phone.activate(owner)
        precondition(phone.workspaceID != initialWorkspace && phone.canAddSelectedCountries)
        phone = TravelStore(directory: directory)
        phone.activate(owner, transport: server)
        await server.set(.offline)
        await phone.synchronize()
        precondition(phone.canAddSelectedCountries && phone.addSelectedCountries(selected, for: owner) == 3)
        await phone.synchronize()
        let signedLog = phone.visits
        precondition(phone.hasPendingChanges && signedLog.count == 3 && !signedLog.contains(existing))
        let dated = signedLog.first { $0.countryId == "IT" }!
        precondition(dated.id != italy.id && dated.createdAt != italy.createdAt && dated.durationDays == nil)
        precondition(dated.travelDate == "17 \(TravelVisit.tripCalendar.shortMonthSymbols[5]) 2023")
        await server.set(.loseReceipt)
        await phone.synchronize()
        phone = TravelStore(directory: directory)
        phone.activate(owner, transport: server)
        precondition(phone.addSelectedCountries(selected, for: owner) == nil && phone.hasPendingChanges)
        await server.set(.normal)
        await phone.synchronize()
        precondition(!phone.hasPendingChanges && phone.visits == signedLog)

        // No duplicate imports during a partial restore, including after restart.
        let restore = root.appending(path: "partial-selections")
        var duo = TravelStore(directory: restore)
        duo.activate(owner, transport: server)
        await server.set(.stopAfterPage)
        await duo.synchronize()
        let expanded = selected + [TravelVisit(countryId: "MA")]
        precondition(duo.visits.count == 2 && !duo.canAddSelectedCountries)
        precondition(duo.addSelectedCountries(expanded, for: owner) == nil && !duo.hasPendingChanges)
        duo = TravelStore(directory: restore)
        duo.activate(owner, transport: server)
        precondition(duo.addSelectedCountries(expanded, for: owner) == nil && duo.errorMessage != nil)
        await server.set(.normal)
        await duo.synchronize()
        precondition(duo.visits == signedLog && duo.addSelectedCountries(expanded, for: owner) == nil)
        precondition(duo.addSelectedCountries([TravelVisit(countryId: "MA")], for: owner) == 1)
        await duo.synchronize()
        await phone.synchronize()
        precondition(duo.visits.count == 4 && duo.visits == phone.visits && !duo.hasPendingChanges)
        let restored = PassportSummary(duo.visits, year: 2023)
        precondition(restored.stamps.count == 1 && restored.stamps.first?.visits == [dated] && restored.days == 0)

        // Force the atomic file replacement to fail without touching real device files.
        let blocked = root.appending(path: "blocked-selections")
        let unavailable = TravelStore(directory: blocked)
        try FileManager.default.createDirectory(at: blocked.appending(path: "guest.json"), withIntermediateDirectories: true)
        precondition(unavailable.addSelectedCountries(selected, for: nil) == nil)
        precondition(unavailable.visits.isEmpty && unavailable.errorMessage != nil)
    }

    private static func checkPhotoDateRecovery(in root: URL) async {
        let owner = UUID(), server = SyntheticTravelServer(owner)
        let cache = root.appending(path: "date-recovery")
        var phone = TravelStore(directory: cache, retryDelays: [])
        phone.activate(owner, transport: server)
        await phone.synchronize()
        let original = TravelVisit(countryId: "FR", durationDays: 5, rating: 4, budget: 2,
                                   styles: ["Art"], memory: "Keep this", city: "Lyon")
        precondition(phone.save(original) && phone.rankCountries(["FR"]))
        await phone.synchronize()
        let snapshot = Dictionary(grouping: phone.visits, by: \.countryId)
        precondition(snapshot == ["FR": [original]])
        let clue = TravelVisit(id: original.id, countryId: "FR", year: 2024, month: 2, day: 29)
        let other = TravelVisit(countryId: "JP", year: 2023, month: 5)
        precondition(phone.addSelectedCountries([clue], for: owner) == nil)
        precondition(phone.addSelectedCountries([clue], for: UUID(), reviewed: snapshot) == nil)
        precondition(phone.addSelectedCountries([clue, clue], for: owner, reviewed: snapshot) == nil)
        precondition(phone.addSelectedCountries([TravelVisit(countryId: "FR")], for: owner, reviewed: snapshot) == nil)
        precondition(phone.visits == [original] && !phone.hasPendingChanges)

        // Repair and add offline. Even a lost reply must preserve the original ID and details.
        await server.set(.loseReceipt)
        precondition(phone.addSelectedCountries([other, clue], for: owner, reviewed: snapshot) == 2)
        await phone.synchronize()
        var repaired = original
        repaired.year = 2024
        repaired.month = 2
        repaired.day = 29
        precondition(phone.hasPendingChanges && phone.visits.first == repaired)
        phone.suspend()
        phone = TravelStore(directory: cache, retryDelays: [])
        phone.activate(owner, transport: server)
        precondition(phone.visits.first == repaired)
        await server.set(.normal)
        await phone.synchronize()
        let duo = TravelStore(directory: root.appending(path: "date-recovery-duo"))
        duo.activate(owner, transport: server)
        await duo.synchronize()
        precondition(duo.visits == phone.visits && duo.visits.count == 2 && duo.rankedCountryIDs == ["FR"])
        precondition(duo.visits.last?.month == 5 && duo.visits.last?.day == nil)
        precondition(duo.addSelectedCountries([clue], for: owner, reviewed: snapshot) == nil)
        precondition(duo.addSelectedCountries([clue], for: owner, reviewed: ["FR": [repaired]]) == nil)
        precondition(duo.visits.first == repaired && !duo.hasPendingChanges)

        // A return trip retains its own date, but both visits share one lifetime stamp.
        let later = TravelVisit(countryId: "FR", year: 2025, month: 7, day: 9)
        precondition(duo.save(later))
        await duo.synchronize()
        await phone.synchronize()
        let summary = PassportSummary(phone.visits)
        precondition(summary.visits.count == 3 && summary.stamps.count == 2 && summary.days == 5)
        precondition(summary.stamps.first?.visits == [later, repaired])
        precondition(PassportSummary(phone.visits, year: 2024).stamps.first?.visits == [repaired])

        // Never retarget a stale selection after an edit, second visit or deletion.
        phone.activate(nil)
        precondition(phone.save(original))
        var edited = original
        edited.memory = "Changed during review"
        precondition(phone.save(edited, replacing: original))
        precondition(phone.addSelectedCountries([other, clue], for: nil, reviewed: snapshot) == nil)
        let latest = Dictionary(grouping: phone.visits, by: \.countryId)
        precondition(phone.visits == [edited] && latest == ["FR": [edited]])
        precondition(phone.save(later))
        precondition(phone.addSelectedCountries([other, clue], for: nil, reviewed: latest) == nil)
        precondition(phone.delete(later) && phone.delete(edited))
        precondition(phone.addSelectedCountries([other, clue], for: nil, reviewed: latest) == nil)
        precondition(phone.visits.isEmpty)
    }

    private static func checkPhotoReturns(in root: URL) async throws {
        typealias Sample = PhotoCountryScan.Sample
        func scan(_ photos: [(String, String)]) throws -> [PhotoCountryHint] {
            let samples = try photos.map { code, time in
                Sample(country: code, creationDate: try Date(time, strategy: .iso8601))
            }
            return try PhotoCountryScan.collect(total: samples.count, excluding: [], permission: .limited,
                access: { .limited }, progress: { _, _ in }, sample: { samples[$0] }).hints
        }
        let hints = try scan([
            ("LB", "2024-01-02T12:00:00Z"), ("LB", "2024-03-29T12:00:00Z"),
            ("US", "2024-02-08T14:00:00Z"), ("US", "2024-02-26T14:00:00Z"),
            ("LB", "2024-01-12T12:00:00Z"), ("LB", "2024-03-20T12:00:00Z")
        ])
        let january = hints.first { $0.suggestedDate?.month == 1 }!
        let march = hints.first { $0.suggestedDate?.month == 3 }!
        let home = TravelVisit(countryId: "US", year: 2024, month: 2, day: 1, durationDays: 29)
        let owner = UUID(), server = SyntheticTravelServer(owner)
        let phone = TravelStore(directory: root.appending(path: "photo-returns"), retryDelays: [])
        phone.activate(owner, transport: server)
        await phone.synchronize()
        precondition(phone.save(home))
        await phone.synchronize()
        func review() -> PhotoVisitReview {
            PhotoVisitReview(hints: hints, visits: phone.visits, conflicts: phone.conflicts)
        }
        var choices = review()
        precondition(choices.hints == [march, january] && choices.chosen.isEmpty && !choices.save(to: phone, owner: owner))
        choices.toggle(january)
        choices.chooseDate(january.dates.last, for: january.id)
        choices.toggle(march)
        // Both trips need enough information to distinguish them.
        choices.chooseDate(DateComponents(year: 2024), for: march.id)
        precondition(!choices.save(to: phone, owner: owner) && phone.visits == [home])
        choices.chooseDate(march.suggestedDate, for: march.id)
        precondition(!choices.save(to: phone, owner: UUID()))
        await server.set(.loseReceipt)
        precondition(choices.save(to: phone, owner: owner))
        precondition(phone.visits.count == 3 && phone.hasPendingChanges)
        precondition(!choices.save(to: phone, owner: owner) && review().hints.isEmpty)
        let ranking = phone.beginRankingInvitation(for: choices.newCountries)!
        precondition(ranking.added == ["LB"])
        phone.finishRankingInvitation(ranking)
        await phone.synchronize()
        await server.set(.normal)
        await phone.synchronize()
        let other = TravelStore(directory: root.appending(path: "photo-returns-duo"), retryDelays: [])
        other.activate(owner, transport: server)
        await other.synchronize()
        let summary = PassportSummary(other.visits, year: 2024)
        let trips = summary.stamps.first { $0.id == "LB" }!.visits
        precondition(summary.stamps.count == 2 && summary.visits.count == 3)
        precondition(trips.map(\.day) == [29, 2] && trips[0].id != trips[1].id)
        precondition(trips.allSatisfy { $0.durationDays == nil && other.photos.items(for: $0.id).isEmpty })
        precondition(other.visits == phone.visits && !phone.hasPendingChanges)
        precondition(PhotoVisitReview(hints: hints, visits: [home, trips[0]], conflicts: []).hints == [january])
        precondition(PhotoVisitReview(hints: hints, visits: [home], conflicts: [trips[0]]).hints.isEmpty)
        let inBetween = TravelVisit(countryId: "LB", year: 2024, month: 1, day: 7)
        let nearby = TravelVisit(countryId: "LB", year: 2023, month: 12, day: 31)
        for prior in [inBetween, nearby] {
            precondition(PhotoVisitReview(hints: hints, visits: [prior, home], conflicts: []).hints == [march])
        }

        // Repair the chosen older record (including older year-only imports)
        // and add the return, regardless of the order the hints appear in.
        for year: Int? in [nil, 2024] {
            let local = TravelStore(directory: root.appending(path: "repair-\(year ?? 0)"))
            let old = TravelVisit(countryId: "LB", year: year, durationDays: 3, rating: 5, memory: "Keep me")
            precondition(local.save(old) && local.save(home))
            var repair = PhotoVisitReview(hints: hints, visits: local.visits, conflicts: [])
            precondition(repair.original(for: january) == old && repair.original(for: march) == old)
            repair.toggle(january)
            precondition(repair.original(for: march) == nil && repair.original(for: january) == old)
            repair.toggle(march)
            repair.toggle(january)
            precondition(repair.chosen.isEmpty && repair.updates.isEmpty)
            repair.toggle(january)
            repair.toggle(march)
            precondition(repair.newCountries.isEmpty && repair.save(to: local, owner: nil))
            var expected = old
            expected.year = 2024
            expected.month = 1
            expected.day = 12
            precondition(local.visits.contains(expected) && local.visits.count == 3)
            precondition(PhotoVisitReview(hints: hints, visits: local.visits, conflicts: []).hints.isEmpty)
        }

        // Four UTC day boundaries are just three dates apart in Lebanon.
        // A year-only entry does not swallow January of the next year.
        let boundary = try scan([
            ("LB", "2024-01-01T23:00:00Z"), ("US", "2024-01-02T13:00:00Z"),
            ("US", "2024-01-04T13:00:00Z"), ("LB", "2024-01-05T02:00:00Z"),
            ("LB", "2025-01-01T12:00:00Z")
        ])
        let past = TravelStore(directory: root.appending(path: "calendar-boundaries"))
        let partial = TravelVisit(countryId: "LB", year: 2024)
        precondition(past.save(partial))
        var adjust = PhotoVisitReview(hints: boundary, visits: past.visits, conflicts: [])
        let lebanon = adjust.hints.filter { $0.country == "LB" }
        precondition(lebanon.count == 3)
        for hint in lebanon.reversed() { adjust.toggle(hint) }
        precondition(adjust.save(to: past, owner: nil) && past.visits.map(\.day) == [1, 5, 2])
        precondition(past.visits.last?.id == partial.id)

        // Two US dates can both be known only to the same month. Manual
        // days disambiguate them without asserting a capture time zone.
        let ambiguous = try scan([
            ("US", "2024-05-02T06:30:00Z"), ("US", "2024-05-25T06:30:00Z"),
            ("LB", "2024-05-13T11:00:00Z")
        ])
        let local = TravelStore(directory: root.appending(path: "ambiguous-returns"))
        var refine = PhotoVisitReview(hints: ambiguous, visits: [], conflicts: [])
        let us = refine.hints.filter { $0.country == "US" }
        precondition(us.count == 2 && us.allSatisfy { $0.suggestedDate == DateComponents(year: 2024, month: 5) })
        for hint in us { refine.toggle(hint) }
        precondition(!refine.save(to: local, owner: nil) && local.visits.isEmpty)
        refine.chooseDate(DateComponents(year: 2024, month: 5, day: 25), for: us[0].id)
        refine.chooseDate(DateComponents(year: 2024, month: 5, day: 2), for: us[1].id)
        precondition(refine.save(to: local, owner: nil) && local.visits.count == 2)
    }

    private static func checkPhotoConflicts(in root: URL) async throws {
        let owner = UUID(), server = SyntheticTravelServer(owner)
        let trip = TravelVisit(countryId: "FR", year: 2025)
        let directory = root.appending(path: "photo-conflicts")
        var phone = TravelStore(directory: directory)
        let duo = TravelStore(directory: root.appending(path: "remote-delete"))
        phone.activate(owner, transport: server)
        duo.activate(owner, transport: server)
        precondition(phone.save(trip))
        await phone.synchronize()
        await duo.synchronize()

        // Only the text log has a transport. This image has never left this phone.
        let context = CGContext(data: nil, width: 24, height: 24, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let bytes = NSMutableData()
        let target = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(target, context.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(target))
        let image = try await TravelPhotoStore.sanitized(bytes as Data)
        precondition(phone.photos.add(image, to: trip.id))
        let original = phone.photos.items(for: trip.id)[0]
        precondition(!phone.hasPendingChanges && duo.delete(trip))
        await duo.synchronize()
        await phone.synchronize()
        precondition(phone.visits.isEmpty && phone.conflicts == [trip] && phone.photos.pendingCount(for: trip.id) == 1)
        precondition(phone.photos.data(for: original.id) == nil && !phone.hasPendingChanges)
        precondition(phone.addSelectedCountries([TravelVisit(countryId: "FR", year: 2023)], for: owner) == nil)
        precondition(phone.visits.isEmpty && !phone.hasPendingChanges)

        // Simulate termination between staging a copy and committing the new visit.
        let interrupted = UUID()
        precondition(phone.photos.prepareRecovery(from: trip.id, to: interrupted))
        phone.suspend()
        phone = TravelStore(directory: directory)
        phone.activate(UUID())
        precondition(phone.conflicts.isEmpty && phone.photos.pendingCount(for: trip.id) == 0)
        phone.activate(owner, transport: server)
        precondition(phone.conflicts == [trip] && phone.photos.pendingCount(for: interrupted) == 0)
        precondition(phone.resolve(trip, keepLocal: true, replacing: nil))
        await phone.synchronize()
        let restored = phone.visits[0]
        let copied = phone.photos.items(for: restored.id)[0]
        precondition(restored.id != trip.id && copied.id != original.id && phone.photos.data(for: copied.id) == image)
        precondition(!phone.hasConflicts && phone.photos.pendingCount(for: trip.id) == 0)
        await duo.synchronize()
        precondition(duo.visits == [restored])

        // A later explicit discard removes the pending files and leaves the tombstone.
        precondition(duo.delete(restored))
        await duo.synchronize()
        await phone.synchronize()
        precondition(phone.resolve(restored, keepLocal: false, replacing: nil))
        precondition(phone.visits.isEmpty && !phone.hasConflicts && phone.photos.status == nil)
        let album = directory.appending(path: "photos").appending(path: owner.uuidString)
        let files = try FileManager.default.contentsOfDirectory(at: album, includingPropertiesForKeys: nil)
        precondition(!files.contains(where: { $0.pathExtension == "jpg" }))
    }

    static func main() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        await checkRankings(in: root)
        await checkStampRemoval(in: root)
        await checkRankingConflictWithPendingDeletes(in: root)
        try await checkSelectedCountries(in: root)
        await checkPhotoDateRecovery(in: root)
        try await checkPhotoReturns(in: root)
        try await checkPhotoConflicts(in: root)
        let first = root.appending(path: "device1")
        let second = root.appending(path: "device2")
        let a = UUID(), b = UUID()
        let server = SyntheticTravelServer(a)
        let guest = TravelVisit(countryId: "MA", memory: "Guest only")
        let visit = TravelVisit(countryId: "FR", year: 2024, month: 2, day: 29, durationDays: 4,
                                rating: 5, budget: 2, styles: ["Art"], memory: "Private reference", city: "Lyon")
        let repeatTrip = TravelVisit(countryId: "FR", year: 2025)
        let partial = TravelVisit(countryId: "IT", year: 2025, month: 1)
        let unknown = TravelVisit(countryId: "JP")
        precondition(!TravelVisit(countryId: "XX").isValid())
        precondition(!TravelVisit(countryId: "fr").isValid())
        precondition(!TravelVisit(countryId: "FR", month: 2).isValid())
        precondition(!TravelVisit(countryId: "FR", year: 2024, day: 4).isValid())
        precondition(!TravelVisit(countryId: "FR", year: 2025, month: 2, day: 29).isValid())
        precondition(!TravelVisit(countryId: "FR", year: 9999).isValid())
        // At 10:00 UTC the following day has begun in UTC+14.
        let boundary = try Date("2024-12-31T10:00:00Z", strategy: .iso8601)
        let newYear = TravelVisit(countryId: "KI", year: 2025, month: 1, day: 1)
        precondition(!newYear.isValid(asOf: boundary.addingTimeInterval(-1)))
        precondition(newYear.isValid(asOf: boundary))
        precondition(!TravelVisit(countryId: "FR", durationDays: -1).isValid())
        precondition(!TravelVisit(countryId: "FR", rating: 0).isValid())
        precondition(!TravelVisit(countryId: "FR", budget: 4).isValid())
        precondition(!TravelVisit(countryId: "FR", styles: ["Art", "Art"]).isValid())
        precondition(!TravelVisit(countryId: "FR", memory: String(repeating: "a", count: 4001)).isValid())

        var phone = TravelStore(directory: first)
        precondition(phone.save(guest))
        precondition(phone.setSuggestionSettings(Data([4])))
        phone.activate(a)
        precondition(phone.visits.isEmpty && phone.suggestionSettings == nil)
        precondition(phone.save(visit) && phone.save(repeatTrip) && phone.save(partial) && phone.save(unknown))
        precondition(phone.visits == [partial, repeatTrip, visit, unknown])
        precondition(phone.hasPendingChanges && !phone.isSynced(visit))
        precondition(!phone.rankCountries(["IT","IT"]) && !phone.rankCountries(["MA"]))
        precondition(phone.rankCountries(["IT","FR"]))
        phone.activate(nil)
        precondition(phone.visits == [guest] && phone.suggestionSettings == Data([4]) && phone.rankedCountryIDs.isEmpty)
        phone.activate(b)
        precondition(phone.visits.isEmpty && phone.rankedCountryIDs.isEmpty)
        precondition(!phone.save(visit, replacing: visit) && !phone.delete(visit))
        phone.activate(a, transport: server)
        await server.set(.offline)
        await phone.synchronize()
        precondition(phone.errorMessage != nil && phone.hasPendingChanges && phone.visits.count == 4)

        // A response can vanish after commit. Relaunch, edit again, then retry.
        await server.set(.loseReceipt)
        await phone.synchronize()
        phone = TravelStore(directory: first)
        phone.activate(a)
        var edited = visit
        edited.memory = "Second draft"
        precondition(phone.save(edited, replacing: visit) && !phone.save(visit, replacing: visit))
        precondition(phone.rankCountries(["FR","IT"]))
        phone.activate(a, transport: server)
        await server.set(.normal)
        await phone.synchronize()
        precondition(phone.isSynced(edited) && phone.errorMessage == nil && !phone.hasConflicts && !phone.hasPendingChanges)
        let duo = TravelStore(directory: second)
        duo.activate(a, transport: server)
        await server.set(.stopAfterPage)
        await duo.synchronize()
        precondition(duo.visits.count == 2 && !duo.rankCountries([]) && duo.errorMessage != nil)
        await server.set(.normal)
        await duo.synchronize()
        precondition(duo.visits == phone.visits && duo.visits.count == 4 && duo.rankedCountryIDs == ["FR","IT"])
        let lifetime = PassportSummary(duo.visits)
        precondition(lifetime.stamps.count == 3 && lifetime.visits.count == 4 && lifetime.days == 4)
        precondition(lifetime.years == [2025,2024])
        precondition(PassportSummary(duo.visits, year: 2025).visits == [partial, repeatTrip])
        precondition(!lifetime.shareText.contains("Second draft") && !lifetime.shareText.contains("Lyon"))

        // Two devices edit the same trip and ranking. The stale version remains
        // a separate, explicitly recoverable draft, never another stamp.
        var remote = edited
        remote.memory = "Other device"
        precondition(duo.save(remote, replacing: edited) && duo.rankCountries(["IT","FR"]))
        await duo.synchronize()
        var mine = edited
        mine.memory = "Edited offline"
        precondition(phone.save(mine, replacing: edited) && phone.rankCountries(["FR"]))
        await phone.synchronize()
        precondition(phone.conflicts == [mine] && phone.visits.contains(remote) && phone.visits.count == 4)
        precondition(phone.rankingConflict == ["FR"] && phone.rankedCountryIDs == ["IT","FR"])
        phone = TravelStore(directory: first)
        phone.activate(a, transport: server)
        precondition(phone.resolve(mine, keepLocal: true, replacing: remote))
        precondition(phone.resolveRanking(["FR"], keepLocal: true, replacing: ["IT","FR"]))
        await phone.synchronize()
        await duo.synchronize()
        precondition(!phone.hasConflicts && duo.visits.contains(mine) && duo.rankedCountryIDs == ["FR"])

        // A delayed response for a write cannot acknowledge a newer local edit.
        await server.set(.pause)
        var pending = mine
        pending.memory = "First of two"
        precondition(phone.save(pending, replacing: mine))
        await server.waitUntilPaused()
        var latest = pending
        latest.memory = "Keep this latest edit"
        precondition(phone.save(latest, replacing: pending))
        await server.resume()
        await phone.synchronize()
        precondition(phone.isSynced(latest) && !phone.hasConflicts)
        await duo.synchronize()
        precondition(duo.visits.contains(latest))
        precondition(duo.delete(latest))
        await duo.synchronize()
        precondition(phone.save(mine, replacing: latest))
        await phone.synchronize()
        precondition(phone.visits.count == 3 && phone.conflicts == [mine] && !phone.save(latest))
        precondition(phone.resolve(mine, keepLocal: false, replacing: nil))
        precondition(phone.rankedCountryIDs == ["FR"])
        precondition(phone.delete(repeatTrip) && phone.rankedCountryIDs.isEmpty)
        await phone.synchronize()
        await duo.synchronize()
        precondition(duo.visits == [partial, unknown] && duo.rankedCountryIDs.isEmpty)

        // Malformed or wrong-owner responses cannot drop a pending operation.
        for fault in [SyntheticTravelServer.Behavior.wrongOwner, .missingReceipt, .corruptReceipt] {
            await server.set(fault)
            precondition(phone.save(TravelVisit(countryId: "ES")))
            await phone.synchronize()
            precondition(phone.hasPendingChanges && phone.errorMessage != nil)
            await server.set(.normal)
            await phone.synchronize()
            precondition(!phone.hasPendingChanges && !phone.hasConflicts && phone.errorMessage == nil)
        }
        await server.set(.pause)
        precondition(phone.save(TravelVisit(countryId: "KR")))
        await server.waitUntilPaused()
        phone.activate(b)
        await server.resume()
        await Task.yield()
        precondition(phone.visits.isEmpty && phone.owner == b && !phone.isSyncing)
        phone.activate(a, transport: server)
        await phone.synchronize()
        precondition(phone.visits.count == 6 && !phone.hasPendingChanges)
        phone.suspend()
        precondition(!phone.save(guest) && phone.visits.isEmpty)
        try phone.clearLocalData()
        precondition(phone.visits.isEmpty && phone.suggestionSettings == nil)
        phone.activate(a)
        precondition(phone.visits.isEmpty)
        for _ in 1...45 { precondition(phone.save(TravelVisit(countryId: "PT"))) }
        phone.activate(a, transport: server)
        await phone.synchronize()
        precondition(phone.visits.count == 51 && !phone.hasPendingChanges)
        await duo.synchronize()
        precondition(duo.visits == phone.visits)
        // Corrupt or locked files fail closed. Never replace an unreadable log.
        let corrupt = root.appending(path: "damaged")
        try FileManager.default.createDirectory(at: corrupt, withIntermediateDirectories: true)
        let damaged = corrupt.appending(path: "guest.json")
        try Data([1,2,3]).write(to: damaged)
        let blocked = TravelStore(directory: corrupt)
        precondition(!blocked.save(visit) && blocked.errorMessage != nil)
        let after = try Data(contentsOf: damaged)
        precondition(after == Data([1,2,3]))
        print("PASS: private visits, selected countries, photo return trips, partial dates, device isolation, offline edits, replay, conflicts, rankings, paging, restore, erasure and Passport.")
    }
}
