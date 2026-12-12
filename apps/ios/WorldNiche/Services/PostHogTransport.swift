import Foundation
import PostHog
import Synchronization

/// PostHog 4.5.5 requests remote config even with flag loading off. Intercept
/// everything except the selected capture endpoint in this SDK session only.
/// Revoking this grant also blocks the SDK's implicit flush during close().
private final class AnalyticsRequestBlocker: URLProtocol {
    static let endpoint = Mutex<String?>(nil)

    override class func canInit(with request: URLRequest) -> Bool {
        guard request.httpMethod == "POST", let url = request.url else { return true }
        return endpoint.withLock { allowed in
            guard let allowed else { return true }
            return url.absoluteString != allowed && url.absoluteString != allowed + "?"
        }
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.cancelled)) }
    override func stopLoading() {}
}

@MainActor
final class PostHogTransport: AnalyticsTransport {
    private let worker = Worker()
    private let queue = DispatchQueue(label: "io.worldniche.analytics", qos: .utility)
    private var project: String?
    private var currentActor: String?
    private var sequence = 0
    private nonisolated static let purgeKey = "worldniche.analytics.purgePending"

    func start(projectToken: String, host: String, context: [String: String]) {
        guard project == nil, Self.validDestination(projectToken, host),
              let properties = AnalyticsEnvelope.context(context) else { return }
        project = projectToken
        currentActor = properties["wn_actor"]
        let purge = UserDefaults.standard.bool(forKey: Self.purgeKey)
        let activation = UUID()
        worker.activation.withLock { $0 = activation }
        queue.async { [worker] in
            if purge && !worker.purge(projectToken) { return }
            let ready = worker.activation.withLock { current in
                guard activation == current else { return false }
                UserDefaults.standard.removeObject(forKey: Self.purgeKey)
                AnalyticsRequestBlocker.endpoint.withLock { $0 = host + "/i/v1/analytics/events" }
                return true
            }
            guard ready else { return }
            let config = PostHogConfig(projectToken: projectToken, host: host)
            config.captureApplicationLifecycleEvents = false
            config.captureScreenViews = false
            config.capturePushNotificationOpened = false
            config.capturePushNotificationSubscriptions = false
            config.enableSwizzling = false
            #if os(iOS)
            config.rageClickConfig.enabled = false
            config.captureElementInteractions = false
            config.captureSwiftUIElementInteractions = false
            config.captureAutocaptureElementText = false
            config.surveys = false
            config.sessionReplay = false
            #endif
            config.sendFeatureFlagEvent = false
            config.preloadFeatureFlags = false
            config.setDefaultPersonProperties = false
            config.personProfiles = .never
            config.disableGeoIp = true
            config.errorTrackingConfig.autoCapture = true
            config.errorTrackingConfig.exceptionSteps.enabled = false
            config.maxQueueSize = 500
            let session = URLSessionConfiguration.ephemeral
            session.httpCookieStorage = nil
            session.urlCredentialStorage = nil
            session.httpAdditionalHeaders = ["Accept-Language": "en"]
            session.protocolClasses = [AnalyticsRequestBlocker.self]
            config.urlSessionConfiguration = session
            config.setBeforeSend(AnalyticsEnvelope.sanitize)
            let sdk = PostHogSDK.with(config)
            sdk.register(properties)
            worker.sdk = sdk
        }
    }

    private static func validDestination(_ token: String, _ host: String) -> Bool {
        #if targetEnvironment(simulator) && TRANSPORT_SMOKE
        return Bundle.main.bundleIdentifier == "test.worldniche.analyticsfixture"
            && token == "worldnicheSynthetic" && host.wholeMatch(of: /http:\/\/127\.0\.0\.1:[0-9]{1,5}/) != nil
        #elseif DEBUG || targetEnvironment(simulator) || !os(iOS)
        return false
        #else
        return ["https://us.i.posthog.com", "https://eu.i.posthog.com"].contains(host)
            && token.wholeMatch(of: /phc_[A-Za-z0-9_-]{20,128}/) != nil
        #endif
    }

    func update(context: [String: String]) {
        guard let properties = AnalyticsEnvelope.context(context) else { stop(); return }
        if properties["wn_actor"] != currentActor {
            currentActor = properties["wn_actor"]
            sequence = 0
        }
        queue.async { [worker] in worker.sdk?.register(properties) }
    }

    func capture(_ name: String, active: Bool, operation: String = "", kind: String = "") {
        guard project != nil else { return }
        sequence += 1
        let timestamp = Date()
        queue.async { [worker, sequence] in
            worker.sdk?.capture(name, properties: [
                "wn_order": sequence, "wn_active": active, "wn_operation": operation, "wn_kind": kind
            ], timestamp: timestamp)
        }
    }

    func flush() {
        queue.async { [worker] in worker.sdk?.flush() }
    }

    func stop() {
        worker.activation.withLock { $0 = nil }
        AnalyticsRequestBlocker.endpoint.withLock { $0 = nil }
        // If suspended during cleanup, purge before admitting any later SDK setup.
        UserDefaults.standard.set(true, forKey: Self.purgeKey)
        queue.async { [worker, project] in
            worker.sdk?.optOut()
            // close() tries one final upload. Remove its input before that
            // flush, then sweep any storage recreated while shutting down.
            if let project { _ = worker.purge(project) }
            worker.sdk?.close()
            worker.sdk = nil
            if let project { _ = worker.purge(project) }
        }
        project = nil
        currentActor = nil
        sequence = 0
    }

    /// The SDK instance only crosses closures on the serial queue. Activation
    /// can be revoked synchronously even when setup is waiting on disk I/O.
    private final class Worker: @unchecked Sendable {
        let activation = Mutex<UUID?>(nil)
        var sdk: PostHogSDK?

        // optOut does not erase queued batches. Paths are pinned to 4.5.5's
        // PostHogStorage.getAppFolderUrl and vendored PLCrashReporter.
        func purge(_ token: String) -> Bool {
            guard let bundle = Bundle.main.bundleIdentifier else { return false }
            let sdkDirectory = URL.applicationSupportDirectory.appending(path: bundle).appending(path: token)
            let report = URL.cachesDirectory.appending(path: "com.plausiblelabs.crashreporter.data")
                .appending(path: bundle).appending(path: "live_report.plcrash")
            for url in [sdkDirectory, report] {
                do { try FileManager.default.removeItem(at: url) }
                catch CocoaError.fileNoSuchFile { continue }
                catch { return false }
            }
            return true
        }
    }
}

/// Rebuild, never redact in place. Registered properties are saved by the
/// SDK at crash time. Drop contextless reports instead of filling them with
/// the next launch's account, build or session.
private enum AnalyticsEnvelope {
    static func context(_ input: [String: Any]) -> [String: String]? {
        guard let actor = input["wn_actor"] as? String, UUID(uuidString: actor) != nil,
              let session = input["wn_session"] as? String, UUID(uuidString: session) != nil,
              let audience = input["wn_audience"] as? String, ["guest", "account"].contains(audience),
              let device = input["wn_device"] as? String, ["phone", "tablet", "duo"].contains(device),
              input["wn_schema"] as? String == "1", input["wn_environment"] as? String == "production"
        else { return nil }
        var result = ["wn_actor": actor, "wn_session": session, "wn_audience": audience,
                      "wn_device": device, "wn_schema": "1", "wn_environment": "production"]
        for key in ["wn_version", "wn_build", "wn_os"] {
            guard let number = input[key] as? String,
                  number.wholeMatch(of: /[0-9]{1,10}(\.[0-9]{1,5}){0,3}/) != nil else { return nil }
            result[key] = number
        }
        return result
    }

    static func sanitize(_ event: PostHogEvent) -> PostHogEvent? {
        let original = event.properties
        guard let context = context(original), let actor = context["wn_actor"] else { return nil }
        var clean: [String: Any] = context
        clean["$geoip_disable"] = true
        clean["$session_id"] = context["wn_session"]
        clean["$app_namespace"] = "io.worldniche.app"
        clean["$app_version"] = context["wn_version"]
        clean["$app_build"] = context["wn_build"]
        clean["wn_active"] = false
        if event.event != "$exception" {
            guard let order = original["wn_order"] as? Int, order > 0 else { return nil }
            clean["wn_order"] = order
        }
        switch event.event {
        case "wn_session_started":
            break
        case "wn_failure":
            guard let operation = original["wn_operation"] as? String, AnalyticsOperation(rawValue: operation) != nil,
                  let kind = original["wn_kind"] as? String, AnalyticsFailure(rawValue: kind) != nil else { return nil }
            clean["wn_operation"] = operation
            clean["wn_kind"] = kind
        case "$exception":
            guard let crash = fatalProperties(original) else { return nil }
            clean.merge(crash) { _, new in new }
        default:
            guard event.event.hasPrefix("wn_"),
                  let action = AnalyticsEvent(rawValue: String(event.event.dropFirst(3))) else { return nil }
            clean["wn_active"] = action.isActive
        }
        event.distinctId = actor
        event.options = ["process_person_profile": false]
        event.properties = clean
        return event
    }

    private static func fatalProperties(_ input: [String: Any]) -> [String: Any]? {
        guard input["$exception_level"] as? String == "fatal",
              let source = input["$exception_source"] as? String,
              ["ios.crash_reporter", "ios.metrickit_memory_exception"].contains(source),
              let exception = (input["$exception_list"] as? [[String: Any]])?.first,
              let type = (exception["mechanism"] as? [String: Any])?["type"] as? String,
              ["signal", "nsexception", "mach_exception", "memory_exception"].contains(type)
        else { return nil }

        let kind: String
        switch type {
        case "nsexception": kind = "NSException"
        case "mach_exception": kind = "MachException"
        case "memory_exception": kind = "OutOfMemory"
        default:
            let name = exception["type"] as? String ?? ""
            switch name {
            case "SIGABRT", "SIGILL", "SIGTRAP", "SIGSEGV", "SIGBUS", "SIGFPE", "SIGSYS", "SIGQUIT": kind = name
            case "Assertion failed", "Fatal error", "Precondition failed": kind = "SwiftTrap"
            default: kind = "Fatal"
            }
        }
        let trace = exception["stacktrace"] as? [String: Any]
        let frames = (trace?["frames"] as? [[String: Any]] ?? []).compactMap(frame)
        let images = (input["$debug_images"] as? [[String: Any]] ?? []).compactMap(image)
        let mechanism: [String: Any] = ["type": type, "handled": false, "synthetic": false, "exception_id": 0]
        let item: [String: Any] = [
            "type": kind, "value": kind, "mechanism": mechanism,
            "stacktrace": ["type": "raw", "frames": frames] as [String: Any]
        ]
        var result: [String: Any] = [
            "$exception_level": "fatal", "$exception_source": source,
            "$exception_list": [item], "$debug_images": images,
            "wn_operation": "runtime", "wn_kind": kind
        ]
        if let top = frames.last(where: { $0["in_app"] as? Bool == true }),
           let ip = address(top["instruction_addr"]), let base = address(top["image_addr"]), ip >= base {
            result["wn_group"] = "0x" + String(ip - base, radix: 16)
        }
        return result
    }

    private static func address(_ value: Any?) -> UInt64? {
        guard let text = value as? String, text.hasPrefix("0x"), text.count == 18 else { return nil }
        return UInt64(text.dropFirst(2), radix: 16)
    }

    private static func frame(_ input: [String: Any]) -> [String: Any]? {
        guard let ip = address(input["instruction_addr"]), let base = address(input["image_addr"]) else { return nil }
        let inApp = input["in_app"] as? Bool == true
        let module = inApp ? "WorldNiche" : "System"
        return [
            "platform": "apple", "in_app": inApp, "module": module, "package": module,
            "instruction_addr": String(format: "0x%016llx", ip), "image_addr": String(format: "0x%016llx", base)
        ]
    }

    private static func image(_ input: [String: Any]) -> [String: Any]? {
        guard let base = address(input["image_addr"]), let id = input["debug_id"] as? String,
              let uuid = UUID(uuidString: id), let size = input["image_size"] as? UInt64 else { return nil }
        let app = (input["code_file"] as? String)?.hasSuffix("/WorldNiche") == true || input["code_file"] as? String == "WorldNiche"
        var image: [String: Any] = [
            "type": "macho", "code_file": app ? "WorldNiche" : "System", "debug_id": uuid.uuidString,
            "image_addr": String(format: "0x%016llx", base), "image_size": size
        ]
        if let arch = input["arch"] as? String, ["arm64", "arm64e", "x86_64"].contains(arch) {
            image["arch"] = arch
        }
        return image
    }
}
