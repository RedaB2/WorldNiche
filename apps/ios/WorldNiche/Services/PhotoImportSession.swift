import Photos
import SwiftUI
import Synchronization

/// Each review owns its own authorization window. A limited selection can
/// shrink without the authorization status changing. Invalidate even if a
/// library callback is still waiting to be delivered to the main actor.
private final class PhotoAccessWatch: NSObject, PHPhotoLibraryChangeObserver, Sendable {
    private let changed = Mutex(false)
    private let invalidate: @MainActor @Sendable () -> Void
    var isStale: Bool { changed.withLock { $0 } }

    init(invalidate: @escaping @MainActor @Sendable () -> Void) {
        self.invalidate = invalidate
    }

    func photoLibraryDidChange(_ changeInstance: PHChange) {
        changed.withLock { $0 = true }
        Task { @MainActor in invalidate() }
    }
}

@MainActor @Observable
final class PhotoImportSession {
    enum Stage: Equatable {
        case welcome, authorizing, managing, scanning, review, interrupted, unavailable
    }

    private(set) var stage = Stage.welcome
    private(set) var access = PhotoCountryAccess.undecided
    private(set) var hints = [PhotoCountryHint]()
    private(set) var located = 0
    private(set) var checked = 0
    private(set) var total = 0
    private(set) var chosen: Set<String> = []
    private(set) var dates: [String: DateComponents] = [:]
    private(set) var originals: [String: TravelVisit] = [:]
    private(set) var errorMessage: String?
    @ObservationIgnored private var watcher: PhotoAccessWatch?
    @ObservationIgnored private var operation: Task<Void, Never>?
    @ObservationIgnored private var token = UUID()
    @ObservationIgnored private var workspace: UUID?
    @ObservationIgnored private var owner: UUID?
    @ObservationIgnored private var active = false

    #if DEBUG && targetEnvironment(simulator)
    private let fixture = PhotoImportFixture.make()
    #endif

    private var currentAccess: PhotoCountryAccess {
        #if DEBUG && targetEnvironment(simulator)
        if let fixture { return fixture.access }
        #endif
        return PhotoCountryLibrary.access
    }

    func open(_ travel: TravelStore, active: Bool) {
        guard workspace == nil else { return }
        workspace = travel.workspaceID
        owner = travel.owner
        self.active = active
        access = currentAccess
    }

    func close() {
        clear()
        workspace = nil
        active = false
    }

    private func clear() {
        token = UUID()
        operation?.cancel()
        operation = nil
        if let watcher { PHPhotoLibrary.shared().unregisterChangeObserver(watcher) }
        watcher = nil
        hints = []
        chosen = []
        dates = [:]
        originals = [:]
        errorMessage = nil
        located = 0
        checked = 0
        total = 0
    }

    // PhotoKit may publish the selection change just after the picker returns.
    // Drop stale choices synchronously. Coalesce updates and limit retries if
    // the library keeps changing while this screen is visible.
    private func libraryChanged(_ travel: TravelStore, retries: Int) {
        guard ready(travel), access == currentAccess, retries > 0 else { interrupt(); return }
        clear()
        stage = .scanning
        let run = token
        operation = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard let self, token == run else { return }
            guard ready(travel), access == currentAccess else { interrupt(); return }
            scan(travel, retries: retries - 1)
        }
    }

    func interrupt() {
        clear()
        access = currentAccess
        stage = .interrupted
    }

    func phaseChanged(_ phase: ScenePhase, travel: TravelStore) {
        active = phase == .active
        guard workspace != nil else { return }
        if phase == .background || (!active && stage == .scanning) {
            interrupt()
        } else if active {
            if stage == .authorizing && operation == nil {
                begin(travel)
            } else if stage != .authorizing && stage != .managing && access != currentAccess {
                interrupt()
            }
        }
    }

    private func ready(_ travel: TravelStore) -> Bool {
        active && workspace == travel.workspaceID && owner == travel.owner && travel.canAddSelectedCountries
    }

    func begin(_ travel: TravelStore) {
        clear()
        guard ready(travel) else { stage = .unavailable; return }
        access = currentAccess
        switch access {
        case .denied, .restricted:
            stage = .welcome
        case .undecided:
            stage = .authorizing
            let run = token
            operation = Task { [weak self] in
                let permission = await PhotoCountryLibrary.requestAccess()
                guard let self, run == token, !Task.isCancelled else { return }
                operation = nil
                access = permission
                if permission == .undecided { stage = .interrupted }
                else if active { begin(travel) }
            }
        case .full, .limited:
            scan(travel)
        }
    }

    /// The callback contains additions only. Never use it as a list of assets
    /// to scan. Remove all old hints first, then ask PhotoKit for a fresh fetch.
    func manage(_ present: (@escaping @MainActor @Sendable () -> Void) -> Void, travel: TravelStore) {
        guard ready(travel), currentAccess == .limited else { interrupt(); return }
        let refresh = stage == .review
        clear()
        stage = .managing
        let run = token
        let finished: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self, token == run else { return }
            // Managing permissions on the welcome screen is not a scan request.
            guard refresh, currentAccess == .limited else {
                access = currentAccess
                stage = .welcome
                return
            }
            if active { begin(travel) } else { stage = .authorizing }
        }
        #if DEBUG && targetEnvironment(simulator)
        if let fixture { fixture.removeFirstCountry(); finished(); return }
        #endif
        present(finished)
    }

    private func scan(_ travel: TravelStore, retries: Int = 2) {
        let run = token
        let undated = travel.undatedPhotoCandidates
        let excluded = Set(travel.visits.map(\.countryId)).subtracting(undated.keys)
            .union(travel.conflicts.map(\.countryId))
        stage = .scanning
        #if DEBUG && targetEnvironment(simulator)
        let synthetic = fixture != nil
        #else
        let synthetic = false
        #endif
        if !synthetic {
            let monitor = PhotoAccessWatch { [weak self] in
                guard let self, token == run else { return }
                libraryChanged(travel, retries: retries)
            }
            watcher = monitor
            PHPhotoLibrary.shared().register(monitor)
        }
        let progress: @Sendable (Int, Int) -> Void = { [weak self] count, total in
            Task { @MainActor in
                guard let self, run == self.token, self.stage == .scanning else { return }
                self.checked = max(self.checked, count)
                self.total = total
            }
        }
        operation = Task { [weak self] in
            guard let self else { return }
            do {
                let result: PhotoCountryReport
                #if DEBUG && targetEnvironment(simulator)
                if let fixture { result = try await fixture.scan(excluding: excluded, progress: progress) }
                else { result = try await PhotoCountryLibrary.scan(excluding: excluded, progress: progress) }
                #else
                result = try await PhotoCountryLibrary.scan(excluding: excluded, progress: progress)
                #endif
                guard run == token, !Task.isCancelled else { return }
                guard ready(travel), access == currentAccess, watcher?.isStale != true else {
                    libraryChanged(travel, retries: retries)
                    return
                }
                let existing = Set(travel.visits.map(\.countryId) + travel.conflicts.map(\.countryId))
                let current = travel.undatedPhotoCandidates
                hints = result.hints.filter { hint in
                    if let previous = undated[hint.id] {
                        return current[hint.id] == previous && hint.suggestedDate != nil
                    }
                    return !existing.contains(hint.id)
                }
                let visible = Set(hints.map(\.id))
                originals = undated.filter { visible.contains($0.key) }
                located = result.located
                total = result.total
                operation = nil
                stage = .review
            } catch {
                guard run == token else { return }
                interrupt()
            }
        }
    }

    func toggle(_ hint: PhotoCountryHint) {
        if chosen.insert(hint.id).inserted {
            dates[hint.id] = hint.suggestedDate
        } else {
            chosen.remove(hint.id)
            dates[hint.id] = nil
        }
    }

    func chooseDate(_ date: DateComponents?, for id: String) {
        guard chosen.contains(id), date != nil || originals[id] == nil else { return }
        dates[id] = date
    }

    func confirm(_ travel: TravelStore) -> Bool {
        guard stage == .review, ready(travel), access == currentAccess,
              watcher?.isStale != true else { interrupt(); return false }
        let visits = hints.filter { chosen.contains($0.id) }.map { hint in
            let date = dates[hint.id]
            return TravelVisit(countryId: hint.id, year: date?.year, month: date?.month, day: date?.day)
        }
        guard !visits.isEmpty else { return false }
        let updates = originals.filter { chosen.contains($0.key) }
        let newCountries = chosen.subtracting(updates.keys)
        guard !travel.visits.contains(where: { newCountries.contains($0.countryId) }) else {
            errorMessage = "A visit was added during review. Cancel and check Photos again."
            return false
        }
        guard travel.addSelectedCountries(visits, for: owner, updating: updates) == visits.count else {
            errorMessage = travel.errorMessage ?? "Couldn’t save. Try again."
            return false
        }
        // Prevent another submission during dismissal. The view clears its
        // in-memory choices on disappearance, after the transition finishes.
        workspace = nil
        return true
    }
}
