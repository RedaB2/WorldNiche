import Photos
import UIKit

/// The photos someone can choose from. Dates and places are read on the device
/// to find a trip, and only the photos they add are opened in full.
@MainActor
protocol PhotoLibrarySource: AnyObject {
    var access: PhotoCountryAccess { get }
    func requestAccess() async -> PhotoCountryAccess
    /// The whole library, newest first.
    func load() -> PhotoShelf
    /// The photos of one trip, oldest first.
    func photos(for trip: TripPhotoSearch) async -> PhotoShelf
    /// May call back twice, first with a quick preview.
    func thumbnail(_ id: String, side: CGFloat, show: @escaping @MainActor (UIImage) -> Void) -> PhotoRequestToken?
    func prepare(_ ids: [String], side: CGFloat)
    /// Which of these are still there and allowed.
    func available(_ ids: [String]) -> Set<String>
    func original(_ id: String, progress: @escaping @MainActor (Double) -> Void) async throws -> Data
    func chooseMore(from presenter: UIViewController) async
    /// Called when the library or the allowed selection changes.
    var changed: (() -> Void)? { get set }
}

/// A list that finds each photo only when it is needed, however large the library.
@MainActor
struct PhotoShelf {
    var count = 0
    var id: (Int) -> String = { _ in "" }
    var date: (Int) -> Date? = { _ in nil }
    static let empty = PhotoShelf()
}

@MainActor
struct PhotoRequestToken {
    let cancel: () -> Void
}

@MainActor
final class SystemPhotoLibrary: NSObject, PhotoLibrarySource {
    var changed: (() -> Void)?
    private let manager = PHCachingImageManager()
    /// Only the photos scrolled past lately. Any other is looked up again.
    private let assets: NSCache<NSString, PHAsset> = {
        let cache = NSCache<NSString, PHAsset>()
        cache.countLimit = 600
        return cache
    }()
    private var prepared: [PHAsset] = []
    private var watcher: Watcher?

    /// PhotoKit reports changes on its own queue.
    private final class Watcher: NSObject, PHPhotoLibraryChangeObserver, Sendable {
        let notify: @Sendable () -> Void
        init(_ notify: @escaping @Sendable () -> Void) { self.notify = notify }
        func photoLibraryDidChange(_ change: PHChange) { notify() }
    }

    var access: PhotoCountryAccess { PhotoCountryLibrary.access }
    func requestAccess() async -> PhotoCountryAccess { await PhotoCountryLibrary.requestAccess() }

    func load() -> PhotoShelf {
        guard access == .full || access == .limited else { return .empty }
        if watcher == nil {
            let watcher = Watcher { [weak self] in Task { @MainActor in self?.changed?() } }
            PHPhotoLibrary.shared().register(watcher)
            self.watcher = watcher
        }
        assets.removeAllObjects()
        let all = PHFetchOptions()
        all.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let library = PHAsset.fetchAssets(with: .image, options: all)
        return shelf(library, count: library.count) { $0 }
    }

    func photos(for trip: TripPhotoSearch) async -> PhotoShelf {
        guard let match = try? await TripPhotoLibrary.find(trip) else { return .empty }
        return shelf(match.assets, count: match.positions.count) { match.positions[$0] }
    }

    private func shelf(_ result: PHFetchResult<PHAsset>, count: Int, position: @escaping (Int) -> Int) -> PhotoShelf {
        PhotoShelf(count: count, id: { [weak self] index in
            guard index < count else { return "" }
            let asset = result.object(at: position(index))
            self?.assets.setObject(asset, forKey: asset.localIdentifier as NSString)
            return asset.localIdentifier
        }, date: { index in index < count ? result.object(at: position(index)).creationDate : nil })
    }

    private func asset(_ id: String) -> PHAsset? {
        assets.object(forKey: id as NSString) ?? PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
    }

    func available(_ ids: [String]) -> Set<String> {
        var found = Set<String>()
        PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { asset, _, _ in found.insert(asset.localIdentifier) }
        return found
    }

    private func pixels(_ side: CGFloat) -> CGSize {
        let size = side * UITraitCollection.current.displayScale
        return CGSize(width: size, height: size)
    }

    private var thumbnails: PHImageRequestOptions {
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        return options
    }

    func thumbnail(_ id: String, side: CGFloat, show: @escaping @MainActor (UIImage) -> Void) -> PhotoRequestToken? {
        guard let asset = asset(id) else { return nil }
        let request = manager.requestImage(for: asset, targetSize: pixels(side), contentMode: .aspectFill, options: thumbnails) { @Sendable image, _ in
            guard let image else { return }
            if Thread.isMainThread { MainActor.assumeIsolated { show(image) } }
            else { Task { @MainActor in show(image) } }
        }
        return PhotoRequestToken { [manager] in manager.cancelImageRequest(request) }
    }

    func prepare(_ ids: [String], side: CGFloat) {
        let next = ids.compactMap(asset)
        guard next != prepared else { return }
        manager.stopCachingImages(for: prepared.filter { !next.contains($0) }, targetSize: pixels(side), contentMode: .aspectFill, options: thumbnails)
        manager.startCachingImages(for: next, targetSize: pixels(side), contentMode: .aspectFill, options: thumbnails)
        prepared = next
    }

    func original(_ id: String, progress: @escaping @MainActor (Double) -> Void) async throws -> Data {
        guard let asset = asset(id) else { throw CocoaError(.fileNoSuchFile) }
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.version = .current
        options.deliveryMode = .highQualityFormat
        options.progressHandler = { @Sendable value, _, _, _ in Task { @MainActor in progress(value) } }
        let request = OriginalRequest()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                request.start(continuation) { finish in
                    PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { @Sendable data, _, _, info in
                        if let data { finish(.success(data)) }
                        else { finish(.failure(info?[PHImageErrorKey] as? any Error ?? CocoaError(.fileReadUnknown))) }
                    }
                }
            }
        } onCancel: { request.cancel() }
    }

    /// Resumes once, whether the photo arrives, fails or is no longer wanted.
    private final class OriginalRequest: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Data, any Error>?
        private var id: PHImageRequestID?
        private var isCancelled = false

        func start(_ next: CheckedContinuation<Data, any Error>,
                   _ request: (@escaping @Sendable (Result<Data, any Error>) -> Void) -> PHImageRequestID) {
            lock.lock()
            let stop = isCancelled
            if !stop { continuation = next }
            lock.unlock()
            if stop { next.resume(throwing: CancellationError()); return }
            let started = request { [weak self] in self?.finish($0) }
            lock.lock()
            id = started
            let late = isCancelled
            lock.unlock()
            if late { PHImageManager.default().cancelImageRequest(started) }
        }

        private func finish(_ result: Result<Data, any Error>) {
            lock.lock()
            let waiting = continuation
            continuation = nil
            lock.unlock()
            waiting?.resume(with: result)
        }

        func cancel() {
            lock.lock()
            isCancelled = true
            let request = id
            lock.unlock()
            if let request { PHImageManager.default().cancelImageRequest(request) }
            finish(.failure(CancellationError()))
        }
    }

    func chooseMore(from presenter: UIViewController) async {
        await withCheckedContinuation { continuation in
            PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: presenter) { _ in continuation.resume() }
        }
    }

    isolated deinit {
        if let watcher { PHPhotoLibrary.shared().unregisterChangeObserver(watcher) }
        manager.stopCachingImagesForAllAssets()
    }
}

@MainActor
enum PhotoLibraries {
    static func make() -> any PhotoLibrarySource {
        #if DEBUG && targetEnvironment(simulator)
        if let fixture = PhotoLibraryFixture.make() { return fixture }
        #endif
        return SystemPhotoLibrary()
    }
}

#if DEBUG && targetEnvironment(simulator)
/// Drawn photos for `-worldniche-photo-library full|limited|denied|cloud|empty|removed|trips`.
@MainActor
final class PhotoLibraryFixture: PhotoLibrarySource {
    var changed: (() -> Void)?
    private let mode: String
    private var total: Int
    /// Oldest first. Only `trips` has photos with dates and places of their own.
    private let taken: [TripPhotoSearch.Photo]
    private var answered = false
    private var attempts: [String: Int] = [:]

    static func make() -> PhotoLibraryFixture? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-worldniche-photo-library"),
              arguments.indices.contains(index + 1) else { return nil }
        return PhotoLibraryFixture(arguments[index + 1])
    }

    private init(_ mode: String) {
        self.mode = mode
        taken = mode == "trips" ? Self.travels : []
        total = mode == "limited" ? 7 : mode == "empty" ? 0 : mode == "trips" ? taken.count : 2400
    }

    /// Two trips to France, two weeks in the United Kingdom and a photo most
    /// days at home. The last day in France has only two photos.
    private static let travels: [TripPhotoSearch.Photo] = {
        func stay(_ place: TripPhotoSearch.Place, _ from: String, days: Int, photos: Int) -> [TripPhotoSearch.Photo] {
            let start = try! Date(from + "T10:00:00Z", strategy: .iso8601)
            return (0..<days * photos).map { index in
                .init(date: start.addingTimeInterval(Double(index / photos * 86400 + index % photos * 1200)), place: place)
            }
        }
        let trips = stay(.country("FR"), "2024-06-01", days: 10, photos: 8)
            + stay(.country("GB"), "2025-08-01", days: 14, photos: 12) + stay(.none, "2025-08-03", days: 1, photos: 5)
            + stay(.country("FR"), "2026-05-05", days: 13, photos: 9) + stay(.country("FR"), "2026-05-18", days: 1, photos: 2)
        let away = Set(trips.map(\.day))
        let home = stay(.country("US"), "2024-01-01", days: 1000, photos: 1).filter { !away.contains($0.day) }
        return (trips + home).sorted { $0.date < $1.date }
    }()

    var access: PhotoCountryAccess {
        switch mode {
        case "denied": .denied
        case "limited": .limited
        default: answered ? .full : .undecided
        }
    }

    func requestAccess() async -> PhotoCountryAccess { answered = true; return access }

    func load() -> PhotoShelf {
        guard access == .full || access == .limited else { return .empty }
        guard taken.isEmpty else {
            return PhotoShelf(count: total, id: { [total] in "photo-\(total - 1 - $0)" }, date: { [taken] in taken[taken.count - 1 - $0].date })
        }
        return PhotoShelf(count: total, id: { "photo-\($0)" }, date: { Date(timeIntervalSince1970: 1_780_000_000 - Double($0) * 86400) })
    }

    func photos(for trip: TripPhotoSearch) async -> PhotoShelf {
        guard taken.isEmpty else {
            let found = trip.find(in: taken)
            return PhotoShelf(count: found.count, id: { "photo-\(found[$0])" }, date: { [taken] in taken[found[$0]].date })
        }
        // Nine photos belong to any dated trip.
        guard let range = trip.range else { return .empty }
        return PhotoShelf(count: min(9, total), id: { "photo-\($0)" }, date: { range.start.addingTimeInterval(Double($0) * 3600) })
    }

    private static let drawn = NSCache<NSNumber, UIImage>()

    func thumbnail(_ id: String, side: CGFloat, show: @escaping @MainActor (UIImage) -> Void) -> PhotoRequestToken? {
        guard let index = Int(id.dropFirst(6)) else { return nil }
        // A few drawings stand in for a large library.
        let key = NSNumber(value: index % 60)
        if let image = Self.drawn.object(forKey: key) { show(image); return nil }
        guard let image = UIImage(data: JournalUIFixture.picture(index % 60, size: CGSize(width: 360, height: 360))) else { return nil }
        Self.drawn.setObject(image, forKey: key)
        show(image)
        return nil
    }

    func prepare(_ ids: [String], side: CGFloat) {}

    /// In `removed`, the second photo is deleted after it was chosen.
    func available(_ ids: [String]) -> Set<String> { Set(ids.filter { mode != "removed" || $0 != "photo-1" }) }

    func original(_ id: String, progress: @escaping @MainActor (Double) -> Void) async throws -> Data {
        let index = Int(id.dropFirst(6)) ?? 0
        if mode == "cloud" {
            for step in 1...4 {
                try await Task.sleep(for: .milliseconds(250))
                progress(Double(step) / 4)
            }
            // The second photo fails once, as it would without a connection.
            attempts[id, default: 0] += 1
            if index == 1, attempts[id] == 1 { throw URLError(.notConnectedToInternet) }
        }
        return JournalUIFixture.picture(index % 60)
    }

    func chooseMore(from presenter: UIViewController) async {
        total = 14
        changed?()
    }
}
#endif
