import CoreLocation
import Observation
import UIKit
import UserNotifications

enum PostVisitAccess {
    case undecided, whileUsing, always, denied, restricted
    var allowed: Bool { self == .whileUsing || self == .always }
}

/// Local reminders only. Nothing here can log a visit or communicate with an account service.
/// Core Location calls delegates on the run loop where the manager was created (main).
@MainActor @Observable
final class PostVisitReminders: NSObject, @preconcurrency CLLocationManagerDelegate {
    static let shared = PostVisitReminders()

    typealias Stop = PostVisitQueue.Stop
    private struct Preference: Codable {
        enum Background: Codable { case off, requested, granted }
        let owner: UUID?
        var background = Background.off
        var queue: PostVisitQueue
    }

    enum Offer {
        case setup, background

        var policy: ReminderOfferPolicy {
            switch self {
            case .setup: .postVisit()
            case .background: .postVisitBackground()
            }
        }
    }

    private var requestedHome: String?
    var home: String? { ready ? preference?.queue.home : nil }
    var suggestions: [Stop] {
        guard ready, let queue = preference?.queue else { return [] }
        let now = Date.now
        return queue.stops.reversed().filter { queue.ready($0.notificationID, now: now) != nil }
    }

    private enum Prompt { case preflight, location, notification }
    private var prompt: Prompt?
    private var preference: Preference?
    private var workspaceID: UUID?
    private(set) var locationAccess = PostVisitAccess.undecided
    private(set) var reducedAccuracy = false
    private(set) var supportsBackground = false
    private(set) var notificationsDenied = false
    private(set) var errorMessage: String?
    private(set) var route: Stop?
    var busy: Bool { prompt != nil }
    var enabled: Bool { preference != nil }
    var ready: Bool { workspaceID != nil }
    var backgroundRequested: Bool { enabled && preference?.background != .off }
    var backgroundEnabled: Bool {
        backgroundRequested && locationAccess == .always && supportsBackground
    }
    var waitingForAlways: Bool {
        backgroundRequested && locationAccess == .whileUsing && supportsBackground
    }

    private let center = UNUserNotificationCenter.current()
    private var owner: UUID?
    private var logged: [String: Date] = [:]
    private var launched = false
    private var active = false
    private var monitoring = false
    private var requestingFix = false
    private var epoch = UUID()
    private var opening: String?
    @ObservationIgnored private var manager: CLLocationManager?
    @ObservationIgnored private var index: PhotoCountryIndex?
    @ObservationIgnored private var work: Task<Void, Never>?
    // A single callback can contain both a reliable return and a noisy
    // reading. Keep the latest short batch in memory until the map is ready.
    @ObservationIgnored private var readings: [PostVisitSample] = []
    private static let clearingKey = "niche.reminders.clearingPostVisit"

    private override init() { super.init() }

    private var locator: CLLocationManager {
        if let manager { return manager }
        let manager = CLLocationManager()
        self.manager = manager
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        return manager
    }

    private var file: URL {
        URL.applicationSupportDirectory.appending(path: "WorldNiche-Reminders", directoryHint: .isDirectory)
            .appending(path: "PostVisit.json")
    }

    private func removeOrphanedRequests() {
        Task {
            let pending = await center.pendingNotificationRequests().map(\.identifier)
            let delivered = await center.deliveredNotifications().map(\.request.identifier)
            let retained = Set(preference?.queue.stops.map(\.notificationID) ?? [])
            let ids = (pending + delivered).filter {
                $0.hasPrefix("worldniche.arrival.") || (Self.isPostVisit($0) && !retained.contains($0))
            }
            if !ids.isEmpty {
                center.removePendingNotificationRequests(withIdentifiers: ids)
                center.removeDeliveredNotifications(withIdentifiers: ids)
            }
        }
    }

    /// The previous preview used different consent and prompted about the
    /// destination. Never resume it or turn it into post-visit consent.
    private func retireLegacyReminders() throws {
        let legacy = file.deletingLastPathComponent().appending(path: "Arrival.json")
        do {
            let bytes = try Data(contentsOf: legacy)
            struct Legacy: Decodable {
                struct Alert: Decodable { let id: String }
                let alert: Alert?
            }
            if let id = try? JSONDecoder().decode(Legacy.self, from: bytes).alert?.id,
               id.hasPrefix("worldniche.arrival.") {
                center.removePendingNotificationRequests(withIdentifiers: [id])
                center.removeDeliveredNotifications(withIdentifiers: [id])
            }
            removeOrphanedRequests()
            CLLocationManager().stopMonitoringSignificantLocationChanges()
            try FileManager.default.removeItem(at: legacy)
        } catch CocoaError.fileReadNoSuchFile { }
    }

    /// Called from didFinishLaunching, including a relaunch with no active scene.
    /// Resume significant changes early. Never interpret readings or taps until configure.
    func launch() {
        guard !launched else { return }
        launched = true
        do {
            try retireLegacyReminders()
            if UserDefaults.standard.bool(forKey: Self.clearingKey) {
                disable()
                removeOrphanedRequests()
                return
            }
            let saved = try JSONDecoder().decode(Preference.self, from: Data(contentsOf: file))
            preference = saved
            guard CountryRepository.country(id: saved.queue.home) != nil else { disable(); return }
            refresh()
        } catch CocoaError.fileReadNoSuchFile {
            // No local opt-in. Don't create a location manager.
        } catch CocoaError.fileReadNoPermission {
            // A launch before first unlock cannot establish consent. Retry when
            // the journal becomes available, without changing saved preferences.
            launched = false
        } catch {
            disable()
            removeOrphanedRequests()
            errorMessage = "Couldn’t open reminder settings on this device."
        }
    }

    func configure(owner: UUID?, workspaceID: UUID, logged: [String: Date]) {
        launch()
        if (ready && self.owner != owner) || (enabled && preference?.owner != owner) { reset() }
        let first = !ready
        self.owner = owner
        self.workspaceID = workspaceID
        self.logged = logged
        guard enabled else { return }
        reconcile()
        processLatest()
        if opening != nil { validateTap() }
        if first && active { refresh() }
    }

    /// Explicit sign-out, owner replacement, account removal or unavailable workspace.
    func reset() {
        disable()
        workspaceID = nil
        owner = nil
        logged = [:]
    }

    func setActive(_ value: Bool) {
        guard active != value else { return }
        active = value
        if value {
            refresh()
        } else {
            manager?.stopUpdatingLocation()
            requestingFix = false
            if !backgroundEnabled { readings.removeAll() }
        }
    }

    // MARK: Explicit permission actions

    var eligibleOffer: Offer? {
        guard ready, !busy, !notificationsDenied,
              locationAccess != .denied, locationAccess != .restricted else { return nil }
        if !enabled { return .setup }
        guard locationAccess == .whileUsing, supportsBackground,
              !backgroundRequested, suggestions.isEmpty else { return nil }
        return .background
    }

    func canOffer(_ offer: Offer) async -> Bool {
        guard eligibleOffer == offer, offer.policy.canOffer() else { return false }
        let run = epoch
        let settings = await center.notificationSettings()
        guard run == epoch, !Task.isCancelled, eligibleOffer == offer, offer.policy.canOffer() else { return false }
        notificationsDenied = settings.authorizationStatus == .denied
        if offer == .background {
            return [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus)
        }
        return !notificationsDenied
    }

    func setHome(_ country: String) {
        guard ready, active, !busy, CountryRepository.country(id: country) != nil else { return }
        if enabled {
            guard country != home else { return }
            epoch = UUID()
            work?.cancel()
            work = nil
            readings.removeAll()
            route = nil
            clearSuggestions()
            preference?.queue = PostVisitQueue(home: country)
            if save() { refresh() }
            return
        }
        Offer.setup.policy.decline()
        requestedHome = country
        epoch = UUID()
        errorMessage = nil
        prompt = .preflight
        let run = epoch
        Task {
            let settings = await center.notificationSettings()
            guard epoch == run, prompt == .preflight else { return }
            notificationsDenied = settings.authorizationStatus == .denied
            guard active, !notificationsDenied else {
                requestedHome = nil
                prompt = nil
                return
            }
            requestLocationAccess()
        }
    }

    private func requestLocationAccess() {
        readAccess()
        prompt = .location
        if locationAccess == .undecided {
            locator.requestWhenInUseAuthorization()
            let run = epoch
            Task {
                try? await Task.sleep(for: .seconds(8))
                if run == epoch && active && prompt == .location { refresh() }
            }
        } else {
            continueEnable()
        }
    }

    private func continueEnable() {
        guard active, prompt == .location else { return }
        guard locationAccess.allowed else { requestedHome = nil; prompt = nil; return }
        prompt = .notification
        let run = epoch
        Task {
            do {
                let allowed = try await center.requestAuthorization(options: [.alert, .sound])
                guard run == epoch else { return }
                prompt = nil
                readAccess()
                notificationsDenied = !allowed
                defer { requestedHome = nil }
                guard allowed, ready, locationAccess.allowed, let requestedHome else { return }
                preference = Preference(owner: owner, queue: PostVisitQueue(home: requestedHome))
                if save() { refresh() }
            } catch {
                guard run == epoch else { return }
                prompt = nil
                errorMessage = "Couldn’t ask for notifications. Please try again."
            }
        }
    }

    func requestBackground() {
        readAccess()
        guard enabled, ready, active, !busy, !notificationsDenied, supportsBackground,
              locationAccess.allowed, !backgroundRequested else { return }
        preference?.background = locationAccess == .always ? .granted : .requested
        guard save() else { return }
        Offer.background.policy.decline()
        if locationAccess == .whileUsing {
            // An upgrade may be deferred or ignored by iOS. Never wait for a callback.
            locator.requestAlwaysAuthorization()
        }
        updateMonitoring()
    }

    func disableBackground() {
        guard enabled else { return }
        Offer.background.policy.decline()
        preference?.background = .off
        clearSuggestions()
        updateMonitoring()
        save()
    }

    func turnOff() {
        Offer.setup.policy.decline()
        Offer.background.policy.decline()
        disable()
    }

    private func disable() {
        launched = true
        epoch = UUID()
        prompt = nil
        work?.cancel()
        work = nil
        readings.removeAll()
        index = nil
        opening = nil
        route = nil
        requestedHome = nil
        clearSuggestions()
        preference = nil
        manager?.stopUpdatingLocation()
        manager?.stopMonitoringSignificantLocationChanges()
        manager?.delegate = nil
        manager = nil
        monitoring = false
        requestingFix = false
        errorMessage = nil
        // A protected or temporarily inaccessible file must never reactivate
        // an old opt-in on a later launch. Retry the deletion before any restore.
        UserDefaults.standard.set(true, forKey: Self.clearingKey)
        do {
            try FileManager.default.removeItem(at: file)
        } catch CocoaError.fileNoSuchFile {
        } catch {
            errorMessage = "Couldn’t clear reminder settings. Please try again."
            return
        }
        UserDefaults.standard.removeObject(forKey: Self.clearingKey)
    }

    // Opening Profile or Settings must never initialize Core Location. Only
    // restore opt-ins, finish an explicit request or recheck a known denial.
    private func refresh() {
        guard prompt != .preflight else { return }
        guard enabled || busy || locationAccess == .denied || locationAccess == .restricted else {
            if notificationsDenied {
                let run = epoch
                Task {
                    let settings = await center.notificationSettings()
                    if run == epoch { notificationsDenied = settings.authorizationStatus == .denied }
                }
            }
            return
        }
        readAccess()
        if prompt == .location {
            // Authorization changes and the new active scene can arrive in
            // either order. Give the delegate time to respond before retrying.
            if locationAccess != .undecided {
                continueEnable()
            } else if active {
                let run = epoch
                Task {
                    try? await Task.sleep(for: .seconds(1))
                    guard run == epoch, prompt == .location else { return }
                    readAccess()
                    continueEnable()
                }
            }
            return
        }
        guard !busy else { return }
        updateMonitoring()
        let run = epoch
        Task {
            guard await deliveryAllowed(run), enabled else { return }
            reconcile()
            processLatest()
            validateTap()
            if active { requestFix() }
        }
    }

    private func readAccess() {
        let manager = locator
        switch manager.authorizationStatus {
        case .authorizedAlways: locationAccess = .always
        case .authorizedWhenInUse: locationAccess = .whileUsing
        case .notDetermined: locationAccess = .undecided
        case .restricted: locationAccess = .restricted
        case .denied: locationAccess = .denied
        @unknown default: locationAccess = .restricted
        }
        reducedAccuracy = locationAccess.allowed && manager.accuracyAuthorization == .reducedAccuracy
        supportsBackground = locationAccess.allowed && CLLocationManager.significantLocationChangeMonitoringAvailable()
            && UIApplication.shared.backgroundRefreshStatus == .available
        #if DEBUG && targetEnvironment(simulator)
        if Self.fixture == "denied" { locationAccess = .denied }
        if Self.fixture == "unsupported" { supportsBackground = false }
        if canSimulate { supportsBackground = true }
        #endif
        if enabled && !locationAccess.allowed { disable(); return }
        if preference?.background == .requested && locationAccess == .always {
            preference?.background = .granted
            save()
        } else if preference?.background == .granted && locationAccess != .always {
            Offer.background.policy.decline()
            preference?.background = .off
            clearSuggestions()
            save()
        }
    }

    private func deliveryAllowed(_ run: UUID) async -> Bool {
        let settings = await center.notificationSettings()
        guard run == epoch, !busy else { return false }
        readAccess()
        let status = settings.authorizationStatus
        notificationsDenied = status == .denied
        guard [.authorized, .provisional, .ephemeral].contains(status) else {
            if enabled { disable() }
            return false
        }
        return enabled && run == epoch && locationAccess.allowed
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard manager === self.manager else { return }
        readAccess()
        if prompt == .location && locationAccess != .undecided { continueEnable() }
        updateMonitoring()
    }

    // MARK: Significant changes and one-shot checks

    private func updateMonitoring() {
        guard monitoring != backgroundEnabled else { return }
        monitoring = backgroundEnabled
        #if DEBUG && targetEnvironment(simulator)
        if canSimulate { return }
        #endif
        if monitoring { locator.startMonitoringSignificantLocationChanges() }
        else { manager?.stopMonitoringSignificantLocationChanges() }
    }

    private func requestFix() {
        guard active, ready, enabled, locationAccess.allowed, !requestingFix else { return }
        #if DEBUG && targetEnvironment(simulator)
        if canSimulate { return }
        #endif
        requestingFix = true
        locator.requestLocation()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard manager === self.manager else { return }
        requestingFix = false
        guard enabled, active || backgroundEnabled, !locations.isEmpty else { return }
        let reduced = manager.accuracyAuthorization == .reducedAccuracy
        readings.append(contentsOf: locations.suffix(12).map { fix in
            PostVisitSample(latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude,
                            horizontalAccuracy: fix.horizontalAccuracy, timestamp: fix.timestamp,
                            speed: fix.speed, reducedAccuracy: reduced)
        })
        readings.sort { $0.timestamp < $1.timestamp }
        if readings.count > 12 { readings.removeFirst(readings.count - 12) }
        if !ready, let timestamp = readings.last?.timestamp {
            // A locked workspace can remain unavailable throughout this wake.
            let run = epoch
            Task {
                try? await Task.sleep(for: .seconds(15))
                if run == epoch && !ready { readings.removeAll { $0.timestamp <= timestamp } }
            }
        }
        processLatest()
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard manager === self.manager, enabled else { return }
        requestingFix = false
        if (error as? CLError)?.code == .denied { refresh() }
        else { errorMessage = "Couldn’t check your location. We’ll try again when you open the app." }
    }

    @concurrent private static func loadIndex() async throws -> PhotoCountryIndex {
        guard let url = Bundle.main.url(forResource: "GlobeCountries", withExtension: "geojson") else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        return try PhotoCountryIndex(data: Data(contentsOf: url, options: .mappedIfSafe))
    }

    private func processLatest() {
        guard ready, enabled, work == nil, !readings.isEmpty else { return }
        let run = epoch
        work = Task {
            defer { if run == epoch { work = nil } }
            do {
                if index == nil {
                    let map = try await Self.loadIndex()
                    guard run == epoch else { return }
                    index = map
                }
                while !readings.isEmpty, await deliveryAllowed(run), let index, !readings.isEmpty {
                    let sample = readings.removeFirst()
                    guard active || backgroundEnabled else { return }
                    errorMessage = nil
                    var now = Date.now
                    #if DEBUG && targetEnvironment(simulator)
                    if canSimulate {
                        now = sample.timestamp
                        seedSimulation(now: now, index: index)
                    }
                    #endif
                    guard var queue = preference?.queue else { return }
                    let stop = queue.observe(sample, index: index, now: now, logged: logged)
                    guard apply(queue) else { return }
                    // One reliable transition gives iOS its own timer. An
                    // onward trip doesn't cancel the preceding country's alert.
                    if let stop { await schedule(stop, run: run) }
                }
            } catch {
                guard run == epoch else { return }
                readings.removeAll()
                errorMessage = "Couldn’t open the offline country map."
            }
        }
    }

    // MARK: Owner-bound local notifications

    nonisolated static func isPostVisit(_ identifier: String) -> Bool {
        identifier.hasPrefix(PostVisitQueue.prefix)
    }

    @discardableResult private func apply(_ queue: PostVisitQueue) -> Bool {
        guard let old = preference?.queue else { return false }
        guard old != queue else { return true }
        let retained = Set(queue.stops.map(\.id))
        for stop in old.stops where !retained.contains(stop.id) {
            remove(stop.notificationID)
            if opening == stop.notificationID { opening = nil }
        }
        preference?.queue = queue
        return save()
    }

    private func schedule(_ stop: Stop, run: UUID) async {
        guard run == epoch, ready, stop.countryID != home,
              let country = CountryRepository.country(id: stop.countryID) else { return }
        let content = UNMutableNotificationContent()
        let withArticle = ["AE", "BS", "CD", "CF", "CG", "DO", "GB", "GM", "MH", "MV", "NL", "PH", "SB", "US"].contains(country.id)
        content.title = "Did you visit \(withArticle ? "the " : "")\(country.name)?"
        content.body = "Save a memory in your private journal."
        content.sound = .default
        content.threadIdentifier = "worldniche.postvisit"
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, stop.due.timeIntervalSinceNow), repeats: false)
        let id = stop.notificationID
        do {
            try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            if run != epoch || preference?.queue.stops.contains(stop) != true { remove(id) }
        } catch {
            guard run == epoch, preference?.queue.stops.contains(stop) == true else { return }
            // Leave the suggestion available in Passport if iOS rejected delivery.
            errorMessage = "Couldn’t send a reminder. Check Passport for recent stops."
        }
    }

    func shouldPresent(_ identifier: String) -> Bool {
        reconcile()
        return ready && !notificationsDenied && locationAccess.allowed
            && preference?.queue.ready(identifier, now: .now) != nil
    }

    func open(_ identifier: String) {
        launch()
        guard Self.isPostVisit(identifier), preference?.queue.ready(identifier, now: .now) != nil else { return }
        opening = identifier
        validateTap()
    }

    private func validateTap() {
        guard ready, let id = opening else { return }
        let run = epoch
        Task {
            guard await deliveryAllowed(run), opening == id, shouldPresent(id),
                  let stop = preference?.queue.ready(id, now: .now) else { return }
            opening = nil
            route = stop
        }
    }

    func recordedReminder(countryID: String, since: Date, createdAt: Date) {
        guard var queue = preference?.queue else { return }
        queue.recordedReminder(countryID: countryID, since: since, createdAt: createdAt)
        apply(queue)
    }

    func earlierReminderEntry(countryID: String) -> Date? {
        preference?.queue.earlierReminderEntry(countryID: countryID)
    }

    func consumeRoute() {
        if let route { discard(route) }
        route = nil
    }

    func discard(_ stop: Stop) {
        guard var queue = preference?.queue else { return }
        queue.discard(stop.id)
        apply(queue)
        if route == stop { route = nil }
    }

    private func reconcile() {
        guard var queue = preference?.queue else { return }
        queue.reconcile(logged: logged, now: .now)
        apply(queue)
        if let route, queue.ready(route.notificationID, now: .now) == nil { self.route = nil }
    }

    private func clearSuggestions() {
        for stop in preference?.queue.stops ?? [] { remove(stop.notificationID) }
        preference?.queue.clear()
        opening = nil
        route = nil
    }

    private func remove(_ id: String) {
        guard Self.isPostVisit(id) else { return }
        center.removePendingNotificationRequests(withIdentifiers: [id])
        center.removeDeliveredNotifications(withIdentifiers: [id])
    }

    // A small replace-only file outside iCloud backups, accessible on a locked
    // phone after first unlock. Neither the sample nor the visit list is encoded.
    @discardableResult private func save() -> Bool {
        guard let preference else { return false }
        do {
            var directory = file.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            try JSONEncoder().encode(preference).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch {
            disable()
            errorMessage = "Couldn’t save reminder settings on this device."
            return false
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    private static let fixture: String? = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-worldniche-post-visits"), args.indices.contains(i + 1),
              ["simulated", "simulated-cold", "live", "denied", "unsupported"].contains(args[i + 1]) else { return nil }
        return args[i + 1]
    }()
    var canSimulate: Bool { Self.fixture == "simulated" || Self.fixture == "simulated-cold" }

    // The system permission dialogs, offline index, notification scheduling and
    // tap handling remain real. Only sample acquisition and the clock are staged.
    func simulatePostVisit() {
        guard canSimulate, enabled, ready, active, work == nil else { return }
        readings = [PostVisitSample(latitude: 48.8566, longitude: 2.3522, horizontalAccuracy: 100, timestamp: .now)]
        processLatest()
    }

    private func seedSimulation(now: Date, index: PhotoCountryIndex) {
        guard var queue = preference?.queue else { return }
        queue.clear()
        let start = now.addingTimeInterval(-14_400)
        let stop = PostVisitSample(latitude: 51.5074, longitude: -0.1278, horizontalAccuracy: 100, timestamp: start)
        _ = queue.observe(stop, index: index, now: start, logged: logged)
        apply(queue)
    }
    #endif
}
