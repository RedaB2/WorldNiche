import CoreLocation
import Observation
import UIKit
import UserNotifications

enum ArrivalAccess {
    case undecided, whileUsing, always, denied, restricted
    var allowed: Bool { self == .whileUsing || self == .always }
}

/// Local reminders only. Nothing here can log a visit or communicate with an account service.
/// Core Location calls delegates on the run loop where the manager was created (main).
@MainActor @Observable
final class ArrivalReminders: NSObject, @preconcurrency CLLocationManagerDelegate {
    static let shared = ArrivalReminders()

    private struct Alert: Codable {
        let id: String
        let country: String
        // Scheduled delivery time. The original deadline survives suspension.
        let date: Date
    }

    private struct Preference: Codable {
        enum Background: Codable { case off, requested, granted }
        let owner: UUID?
        var background = Background.off
        var detector = ArrivalDetector()
        var alert: Alert?
    }

    private enum Prompt { case location, notification }
    private var prompt: Prompt?
    private var preference: Preference?
    private var workspaceID: UUID?
    private(set) var locationAccess = ArrivalAccess.undecided
    private(set) var reducedAccuracy = false
    private(set) var supportsBackground = false
    private(set) var notificationsDenied = false
    private(set) var errorMessage: String?
    private(set) var route: String?
    var busy: Bool { prompt != nil }
    var enabled: Bool { preference != nil }
    var ready: Bool { workspaceID != nil }
    var backgroundRequested: Bool { enabled && preference?.background != .off }
    var backgroundEnabled: Bool {
        backgroundRequested && locationAccess == .always && supportsBackground
    }

    private let center = UNUserNotificationCenter.current()
    private var owner: UUID?
    private var visited: Set<String> = []
    private var launched = false
    private var active = false
    private var monitoring = false
    private var requestingFix = false
    private var epoch = UUID()
    private var opening: String?
    @ObservationIgnored private var manager: CLLocationManager?
    @ObservationIgnored private var index: PhotoCountryIndex?
    @ObservationIgnored private var work: Task<Void, Never>?
    // Keep at most one transient reading until the local workspace is resolved.
    @ObservationIgnored private var latest: ArrivalSample?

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
            .appending(path: "Arrival.json")
    }

    /// Called from didFinishLaunching, including a relaunch with no active scene.
    /// Resume significant changes early. Never interpret readings or taps until configure.
    func launch() {
        guard !launched else { return }
        launched = true
        do {
            preference = try JSONDecoder().decode(Preference.self, from: Data(contentsOf: file))
            refresh()
        } catch CocoaError.fileReadNoSuchFile {
            // No local opt-in. Don't create a location manager.
        } catch CocoaError.fileReadNoPermission {
            // A launch before first unlock cannot establish consent. Retry when
            // the journal becomes available, without changing saved preferences.
            launched = false
        } catch {
            errorMessage = "Couldn’t open reminder settings on this device."
        }
    }

    func configure(owner: UUID?, workspaceID: UUID, visited: Set<String>) {
        launch()
        if (ready && self.owner != owner) || (enabled && preference?.owner != owner) { reset() }
        let first = !ready
        self.owner = owner
        self.workspaceID = workspaceID
        self.visited = visited
        guard enabled else { return }
        pruneAlert()
        if let route, visited.contains(route) { consumeRoute() }
        processLatest()
        if opening != nil { validateTap() }
        if first && active { refresh() }
    }

    /// Explicit sign-out, owner replacement, account removal or unavailable workspace.
    func reset() {
        disable()
        workspaceID = nil
        owner = nil
        visited = []
    }

    func setActive(_ value: Bool) {
        guard active != value else { return }
        active = value
        if value {
            refresh()
        } else {
            manager?.stopUpdatingLocation()
            requestingFix = false
            if !backgroundEnabled { latest = nil }
        }
    }

    // MARK: Explicit permission actions

    func enable() {
        guard ready, active, !busy, !enabled else { return }
        epoch = UUID()
        errorMessage = nil
        readAccess()
        guard !notificationsDenied else { return }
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
        guard locationAccess.allowed else { prompt = nil; return }
        prompt = .notification
        let run = epoch
        Task {
            do {
                let allowed = try await center.requestAuthorization(options: [.alert, .sound])
                guard run == epoch else { return }
                prompt = nil
                readAccess()
                notificationsDenied = !allowed
                guard allowed, ready, locationAccess.allowed else { return }
                preference = Preference(owner: owner)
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
        guard enabled, ready, active, supportsBackground, locationAccess.allowed else { return }
        preference?.background = locationAccess == .always ? .granted : .requested
        guard save() else { return }
        if locationAccess == .whileUsing {
            // An upgrade may be deferred or ignored by iOS. Never wait for a callback.
            locator.requestAlwaysAuthorization()
        }
        updateMonitoring()
    }

    func disableBackground() {
        guard enabled else { return }
        preference?.background = .off
        withdrawAlert()
        updateMonitoring()
        save()
    }

    func disable() {
        launched = true
        epoch = UUID()
        prompt = nil
        work?.cancel()
        work = nil
        latest = nil
        index = nil
        opening = nil
        route = nil
        if let id = preference?.alert?.id { remove(id) }
        preference = nil
        manager?.stopUpdatingLocation()
        manager?.stopMonitoringSignificantLocationChanges()
        manager?.delegate = nil
        manager = nil
        monitoring = false
        requestingFix = false
        errorMessage = nil
        if FileManager.default.fileExists(atPath: file.path) {
            do { try FileManager.default.removeItem(at: file) }
            catch { errorMessage = "Couldn’t clear reminder settings. Please try again." }
        }
    }

    // Opening Profile or Settings must never initialize Core Location. Only
    // restore opt-ins, finish an explicit request or recheck a known denial.
    private func refresh() {
        guard enabled || busy || notificationsDenied || locationAccess == .denied || locationAccess == .restricted else { return }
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
            pruneAlert()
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
            preference?.background = .off
            withdrawAlert()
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
        guard enabled, active || backgroundEnabled, let fix = locations.last else { return }
        latest = ArrivalSample(latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude,
                               horizontalAccuracy: fix.horizontalAccuracy, timestamp: fix.timestamp,
                               speed: fix.speed, reducedAccuracy: manager.accuracyAuthorization == .reducedAccuracy)
        if !ready {
            // Protected data may be unavailable throughout this wake. Never
            // hold onto a reading indefinitely waiting for the account.
            let timestamp = fix.timestamp
            Task {
                try? await Task.sleep(for: .seconds(15))
                if !ready, latest?.timestamp == timestamp { latest = nil }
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
        guard ready, enabled, work == nil, latest != nil else { return }
        let run = epoch
        work = Task {
            defer { if run == epoch { work = nil } }
            do {
                if index == nil {
                    let map = try await Self.loadIndex()
                    guard run == epoch else { return }
                    index = map
                }
                while latest != nil, await deliveryAllowed(run), let sample = latest, let index {
                    latest = nil
                    guard active || backgroundEnabled else { return }
                    errorMessage = nil
                    var now = Date.now
                    #if DEBUG && targetEnvironment(simulator)
                    if canSimulate {
                        now = sample.timestamp
                        seedSimulation(now: now, index: index)
                    }
                    #endif
                    let id = preference?.detector.observe(sample, index: index, now: now, visited: visited)
                    // Hand the first reliable change to iOS during this wake.
                    // Later evidence can withdraw or replace the one request.
                    if let id, let due = preference?.detector.confirmationDue {
                        await schedule(id, due: due, run: run)
                    } else {
                        pruneAlert()
                        guard save() else { return }
                    }
                }
            } catch {
                guard run == epoch else { return }
                latest = nil
                errorMessage = "Couldn’t open the offline country map."
            }
        }
    }

    // MARK: Owner-bound local notifications

    nonisolated static func isArrival(_ identifier: String) -> Bool {
        identifier.hasPrefix("worldniche.arrival.")
    }

    private func schedule(_ id: String, due: Date, run: UUID) async {
        guard run == epoch, ready, !visited.contains(id),
              let country = CountryRepository.country(id: id) else { return }
        if let prior = preference?.alert {
            remove(prior.id)
            opening = nil
        }
        let alert = Alert(id: "worldniche.arrival." + UUID().uuidString, country: id, date: due)
        preference?.alert = alert
        guard save() else { return }
        let content = UNMutableNotificationContent()
        let article = ["AE", "BS", "CD", "CF", "CG", "DO", "GB", "GM", "MH", "MV", "NL", "PH", "SB", "US"].contains(id)
        content.title = "In \(article ? "the " : "")\(country.name)?"
        content.body = "Log your visit."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, due.timeIntervalSinceNow), repeats: false)
        do {
            try await center.add(UNNotificationRequest(identifier: alert.id, content: content, trigger: trigger))
            if run != epoch || preference?.alert?.id != alert.id { remove(alert.id) }
        } catch {
            guard run == epoch, preference?.alert?.id == alert.id else { return }
            withdrawAlert()
            save()
            errorMessage = "Couldn’t deliver an arrival reminder."
        }
    }

    func shouldPresent(_ identifier: String) -> Bool {
        pruneAlert()
        guard ready, !notificationsDenied, locationAccess.allowed, let alert = preference?.alert else { return false }
        return identifier == alert.id && alert.date.timeIntervalSinceNow <= 1 && valid(alert)
    }

    func open(_ identifier: String) {
        launch()
        guard identifier == preference?.alert?.id else { return }
        opening = identifier
        validateTap()
    }

    private func validateTap() {
        guard ready, let id = opening else { return }
        let run = epoch
        Task {
            guard await deliveryAllowed(run), opening == id, shouldPresent(id), let alert = preference?.alert else { return }
            opening = nil
            preference?.alert = nil
            remove(id)
            if save() { route = alert.country }
        }
    }

    func consumeRoute() { route = nil }

    private func valid(_ alert: Alert) -> Bool {
        !visited.contains(alert.country) &&
            preference?.detector.matchesReminder(country: alert.country, due: alert.date, now: .now) == true
    }

    private func pruneAlert() {
        let previous = preference?.detector
        preference?.detector.advance(to: .now)
        if let alert = preference?.alert, !valid(alert) {
            withdrawAlert()
            save()
        } else if previous != preference?.detector {
            save()
        }
    }

    private func withdrawAlert() {
        if let alert = preference?.alert { remove(alert.id) }
        preference?.detector.cancelCandidate()
        preference?.alert = nil
        opening = nil
    }

    private func remove(_ id: String) {
        guard Self.isArrival(id) else { return }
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
        guard let i = args.firstIndex(of: "-worldniche-arrivals"), args.indices.contains(i + 1),
              ["simulated", "simulated-cold", "live", "denied", "unsupported"].contains(args[i + 1]) else { return nil }
        return args[i + 1]
    }()
    var canSimulate: Bool { Self.fixture == "simulated" || Self.fixture == "simulated-cold" }

    // The system permission dialogs, offline index, notification scheduling and
    // tap handling remain real. Only sample acquisition and the clock are staged.
    func simulateArrival() {
        guard canSimulate, enabled, ready, active, work == nil else { return }
        latest = ArrivalSample(latitude: 48.8566, longitude: 2.3522, horizontalAccuracy: 100, timestamp: .now)
        processLatest()
    }

    private func seedSimulation(now: Date, index: PhotoCountryIndex) {
        if let id = preference?.alert?.id { remove(id) }
        preference?.alert = nil
        preference?.detector = ArrivalDetector()
        let start = now.addingTimeInterval(-7_200)
        let us = ArrivalSample(latitude: 29.76, longitude: -95.37, horizontalAccuracy: 100, timestamp: start)
        _ = preference?.detector.observe(us, index: index, now: start, visited: visited)
    }
    #endif
}
