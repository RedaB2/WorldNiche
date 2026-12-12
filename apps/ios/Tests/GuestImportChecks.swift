import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Allow the first pull. No import may upload anything during these checks.
private struct EmptyAccount: TravelSyncing {
    func syncVisits(owner: UUID, since: Int64, changes: [VisitChange], ranking: CountryRanking?) async throws -> VisitPage {
        precondition(changes.isEmpty && ranking == nil)
        return VisitPage(owner: owner, rows: [], receipts: [], more: false)
    }
}

@main @MainActor
struct GuestImportChecks {
    private static func image() async throws -> Data {
        let context = CGContext(data: nil, width: 10, height: 10, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let output = NSMutableData()
        let target = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(target, context.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(target))
        return try await TravelPhotoStore.sanitized(output as Data)
    }

    static func main() async throws {
        let suite = "worldniche-import-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let root = TravelStore.directory(for: defaults)
        let files = FileManager.default
        defer {
            try? files.removeItem(at: root)
            defaults.removePersistentDomain(forName: suite)
        }
        let a = UUID(), b = UUID()
        let morocco = CountryRepository.country(id: "MA")!
        let france = CountryRepository.country(id: "FR")!
        var count = 0
        func check(_ ok: Bool, _ message: String) { precondition(ok, message); count += 1 }
        let original = DiscoveryJournal(defaults: defaults)
        check(!GuestImport(defaults: defaults).shouldOffer(to: a), "A fresh install has nothing to import")
        original.saveNote("Earlier note", for: morocco)
        original.saveNote("Guest conflict", for: france)
        original.toggleSaved(morocco)
        original.visit(morocco)
        var progress = CountryReadingProgress()
        progress.record(0.7)
        original.saveReadingProgress(progress, for: france)
        let history = try JSONEncoder().encode(original.snapshot)
        defaults.removeObject(forKey: DiscoveryJournal.key(for: nil))
        defaults.set(history, forKey: "niche.journal.v2")
        let answer = QuizAttempt(day: "2026-11-25", choice: "CA", correct: true)
        defaults.set(try JSONEncoder().encode([answer.day: answer]), forKey: "niche.quiz.guest")
        let journal = DiscoveryJournal(defaults: defaults)
        check(journal.snapshot.entries == original.snapshot.entries, "V2 guest notes and history survive upgrade")
        let travel = TravelStore(defaults: defaults)
        let trip = TravelVisit(countryId: "MA", year: 2020, memory: "Guest trip")
        let another = TravelVisit(countryId: "JP")
        let bytes = try await image()
        check(travel.save(trip) && travel.save(another) && travel.rankCountries(["JP", "MA"]), "Seed guest ranking")
        check(travel.photos.add(bytes, to: trip.id), "Seed private JPEG")
        let photo = travel.photos.items(for: trip.id)[0]
        let migration = GuestImport(defaults: defaults)
        check(!migration.shouldOffer(to: nil) && migration.shouldOffer(to: a), "A signed-out person sees no offer")
        migration.later(for: a)
        let deferred = GuestImport(defaults: defaults)
        check(!deferred.shouldOffer(to: a) && deferred.canImport(for: a), "Deferral survives relaunch")
        check(!deferred.hasBackup(for: a), "Deferring cannot claim contents")
        defaults.set(a.uuidString, forKey: "niche.localOwnerID")
        journal.activate(a)
        travel.activate(a, transport: EmptyAccount())
        check(journal.snapshot.entries.isEmpty && travel.visits.isEmpty && !travel.hasPendingChanges,
              "Signing in does not populate or queue the guest log")
        do {
            try await deferred.confirm(for: a, journal: journal, travel: travel)
            preconditionFailure("Imported before first complete pull")
        } catch { check(!deferred.hasBackup(for: a), "No claim before safe import") }
        await travel.synchronize()
        travel.activate(a)
        journal.saveNote("Pending account note", for: france)
        let pending = journal.pendingChanges
        let current = TravelVisit(countryId: "ES", memory: "Existing account")
        check(travel.save(current) && travel.rankCountries(["ES"]), "Account has a pending trip and ranking")
        // Block the travel log write after staging an image.
        let file = root.appending(path: "\(a.uuidString).json")
        let originalFile = root.appending(path: "held.json")
        try files.moveItem(at: file, to: originalFile)
        try files.createDirectory(at: file, withIntermediateDirectories: false)
        do {
            try await deferred.confirm(for: a, journal: journal, travel: travel)
            preconditionFailure("Import into a blocked log should fail")
        } catch {
            check(deferred.hasBackup(for: a) && travel.visits == [current], "Interrupted claim preserves both originals")
            check(travel.photos.pendingCount(for: trip.id) == 0, "Staging rollback discards only uncommitted copies")
        }
        try files.removeItem(at: file)
        try files.moveItem(at: originalFile, to: file)
        travel.suspend()
        journal.activate(b)
        travel.activate(b, transport: EmptyAccount())
        await travel.synchronize()
        travel.activate(b)
        // A scene created while the guest log was unclaimed must recheck the
        // owner before accepting a later confirmation for a different account.
        do {
            try await migration.confirm(for: b, journal: journal, travel: travel)
            preconditionFailure("A stale scene replaced the claim")
        } catch { check(travel.visits.isEmpty && !journal.hasPendingChanges, "Stale claim cannot queue private data") }
        let restarted = GuestImport(defaults: defaults)
        check(!restarted.canImport(for: b) && !restarted.hasBackup(for: b) && restarted.photoURL(photo.id, for: b) == nil,
              "An interrupted claim blocks every other account")
        do {
            _ = try restarted.backup(for: b)
            preconditionFailure("Wrong owner read the backup")
        } catch { count += 1 }
        try restarted.eraseIfClaimed(by: b)
        check(restarted.hasBackup(for: a), "Deleting another account cannot erase the claim")
        journal.activate(a)
        travel.activate(a)
        let backup = try restarted.backup(for: a)
        check(backup.journal.entries["FR"]?.note == "Guest conflict" && backup.quiz[answer.day]?.correct == true,
              "The original and quiz history remain readable in the backup")
        // Simulate a crash after the travel receipt but before the journal save.
        try travel.importGuestVisits(backup.visits, ranking: backup.ranking, album: backup.photos, for: a)
        check(travel.photos.pendingCount(for: trip.id) == 1 && travel.photos.items(for: trip.id) == [photo],
              "Photos are attached to the original stable visit ID")
        check(travel.rankedCountryIDs == ["ES"] && backup.ranking == ["JP", "MA"], "Account ranking wins without losing the original")
        check(travel.delete(another), "A newer deletion must be respected by retry")
        travel.suspend()
        let retry = GuestImport(defaults: defaults)
        travel.activate(a)
        let resumedJournal = DiscoveryJournal(defaults: defaults)
        try await retry.confirm(for: a, journal: resumedJournal, travel: travel)
        check(Set(travel.visits) == [trip, current] && travel.hasPendingChanges, "Safe retry preserves account visits and tombstones")
        check(travel.photos.data(for: photo.id) == bytes && travel.photos.items(for: trip.id).count == 1, "Exactly one pending photo")
        check(resumedJournal.note(for: "FR") == "Pending account note" && resumedJournal.note(for: "MA") == "Earlier note",
              "Pending notes win and missing notes import")
        check(resumedJournal.pendingChanges == pending && resumedJournal.snapshot.deviceId != original.snapshot.deviceId,
              "Guest operations and device clocks never enter sync")
        check(resumedJournal.readingProgress(for: "FR") == progress && resumedJournal.savedIDs == ["MA"] &&
              resumedJournal.visitedIDs == ["MA"], "Saved countries and reading progress remain accessible")
        resumedJournal.apply([JournalEntry(countryId: "MA")], acknowledging: [])
        check(resumedJournal.note(for: "MA") == "Earlier note" && resumedJournal.savedIDs == ["MA"] &&
              resumedJournal.visitedIDs == ["MA"], "An empty remote row cannot discard imported fields")
        resumedJournal.apply([JournalEntry(countryId: "MA", note: "Remote account note")], acknowledging: [])
        check(resumedJournal.note(for: "MA") == "Remote account note" && resumedJournal.pendingChanges == pending &&
              resumedJournal.visitedIDs == ["MA"], "Remote notes supersede only the local field without publishing history")
        let restored = GuestImport(defaults: defaults)
        check(!restored.canImport(for: a) && restored.hasBackup(for: a), "Durable import receipt leaves the backup available")
        // Simulate a temporarily unreadable archive without relying on file
        // permissions, which may have different semantics on CI runners.
        let archive = root.appending(path: "guest-import.json")
        let contents = try Data(contentsOf: archive)
        try Data("{".utf8).write(to: archive, options: .atomic)
        let locked = GuestImport(defaults: defaults)
        let lockedDeletion = GuestImport(defaults: defaults)
        check(!locked.hasBackup(for: a) && !locked.canImport(for: b), "A locked launch fails closed")
        do {
            try lockedDeletion.eraseIfClaimed(by: a)
            preconditionFailure("Unreadable claim incorrectly reported as erased")
        } catch { count += 1 }
        try contents.write(to: archive, options: .atomic)
        locked.retryIfLocked()
        check(locked.hasBackup(for: a) && !locked.canImport(for: b) && !locked.canImport(for: a),
              "Unlock restores ownership and completion without a second import")
        resumedJournal.activate(b)
        travel.activate(b)
        check(resumedJournal.snapshot.entries.isEmpty && travel.visits.isEmpty && travel.photos.data(for: photo.id) == nil,
              "Switching accounts hides the imported workspace")
        resumedJournal.saveNote("B", for: morocco)
        check(travel.save(another), "A separate pending visit belongs to B")
        try travel.clearLocalData(for: a)
        try lockedDeletion.eraseIfClaimed(by: a)
        resumedJournal.erase(a)
        check(travel.visits == [another] && resumedJournal.note(for: "MA") == "B", "Erasure preserves B's private edits")
        check(!GuestImport(defaults: defaults).canImport(for: b) && !files.fileExists(atPath: root.appending(path: "guest.json").path),
              "Deleted archives cannot reappear for a different owner")

        // An old authenticated journal must go directly to its previous account.
        defaults.removePersistentDomain(forName: suite)
        defaults.set(a.uuidString, forKey: "niche.localOwnerID")
        defaults.set(history, forKey: "niche.journal.v2")
        let oldAccount = DiscoveryJournal(defaults: defaults)
        check(oldAccount.owner == a && oldAccount.pendingChanges == original.pendingChanges,
              "Existing account retains its unsent edits")
        defaults.set(b.uuidString, forKey: "niche.localOwnerID")
        check(DiscoveryJournal(defaults: defaults).snapshot.entries.isEmpty && !GuestImport(defaults: defaults).canImport(for: b),
              "A cold switch cannot treat another account as a guest")
        oldAccount.activate(a)
        check(oldAccount.snapshot.entries == original.snapshot.entries, "First account can resume offline")

        // The previous app could terminate after writing the new owner key
        // but before swapping the old guest snapshot out of the global slot.
        struct LegacyWorkspace: Encodable {
            let journalSnapshot: JournalSnapshot
            let profile: ExplorerProfile
            var saved: [String] = []
            var explored: [String] = []
        }
        let avatar = UUID().uuidString.lowercased()
        let guestProfile = ExplorerProfile(id: nil, displayName: "Earlier name", avatar: "leaf",
                                           shareExploration: false, localAvatarID: avatar)
        let legacy = LegacyWorkspace(journalSnapshot: original.snapshot, profile: guestProfile)
        defaults.removePersistentDomain(forName: suite)
        defaults.set(a.uuidString, forKey: "niche.localOwnerID")
        defaults.set(try JSONEncoder().encode(legacy), forKey: "niche.workspace.guest")
        defaults.set(history, forKey: "niche.journal.v2")
        let cold = DiscoveryJournal(defaults: defaults)
        check(cold.owner == a && cold.snapshot.entries.isEmpty && cold.pendingChanges.isEmpty,
              "An interrupted legacy switch cannot upload the previous guest snapshot as A")
        let earlierTrips = TravelStore(defaults: defaults)
        check(earlierTrips.save(trip) && earlierTrips.rankCountries(["MA"]), "Archived guest has rankings")
        let archived = GuestImport(defaults: defaults)
        check(archived.shouldOffer(to: a) && !archived.hasBackup(for: a), "Archived workspace requires confirmation")
        let active = TravelStore(defaults: defaults, startSuspended: true)
        check(!active.isAvailable && active.visits.isEmpty, "No guest cache is activated during restoration")
        active.activate(a, transport: EmptyAccount())
        await active.synchronize()
        active.activate(a)
        try await archived.confirm(for: a, journal: cold, travel: active)
        let backupProfile = try archived.backup(for: a).profile
        check(backupProfile?.localAvatarID == avatar && defaults.data(forKey: "niche.profile") == nil,
              "Profile and avatar stay in the original backup")
        check(active.rankedCountryIDs == ["MA"] && active.hasPendingRanking, "An empty account receives the private ranking")
        check(cold.note(for: "MA") == "Earlier note" && cold.pendingChanges.isEmpty,
              "Archived notes import without publishing guest operations")
        cold.apply([JournalEntry(countryId: "MA", savedUpdatedAt: 100)], acknowledging: [])
        check(!cold.savedIDs.contains("MA") && cold.note(for: "MA") == "Earlier note",
              "Explicit remote removal supersedes only the imported bookmark")
        cold.saveNote("An account edit", for: morocco)
        check(cold.pendingChanges.count == 1 && cold.pendingChanges.first?.note == "An account edit",
              "Only the user's explicit edit enters the account queue")
        let removedAvatar = try archived.eraseIfClaimed(by: a)
        check(removedAvatar == avatar && defaults.data(forKey: "niche.workspace.guest") == nil,
              "Confirmed account erasure also removes the bound legacy workspace")
        print("Passed \(count) private guest import checks")
    }
}
