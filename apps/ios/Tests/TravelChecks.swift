import Foundation
import ImageIO
import UniformTypeIdentifiers

/// No URLSession or network. Models the RPC's revision and tombstone rules
/// with tiny pages so even a short journal exercises restore pagination.
private actor SyntheticTravelServer: TravelSyncing {
    enum Behavior { case normal, offline, loseReceipt, wrongOwner, missingReceipt, corruptReceipt, pause, stopAfterPage }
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
        if var next = ranking, (order?.revision ?? 0) == next.revision {
            next.revision += 1
            order = next
        }
        if behavior == .loseReceipt { throw URLError(.networkConnectionLost) }
        if behavior == .corruptReceipt, let first = receipts.first, var value = first.payload {
            value.memory = "Bad response"
            receipts[0] = VisitChange(id: first.id, revision: first.revision, operation: first.operation,
                                      deleted: false, payload: value)
        }
        let page = rows.values.filter { $0.revision > since }.sorted { $0.revision < $1.revision }
        return VisitPage(owner: behavior == .wrongOwner ? UUID() : owner,
                         rows: Array(page.prefix(2)), receipts: behavior == .missingReceipt ? [] : receipts,
                         more: page.count > 2, ranking: order)
    }
}

@main @MainActor
struct TravelChecks {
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
        print("PASS: private visits, partial dates, device isolation, offline edits, replay, conflicts, rankings, paging, restore, erasure and Passport.")
    }
}
