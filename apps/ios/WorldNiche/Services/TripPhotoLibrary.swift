import CoreLocation
import Foundation
import Photos

/// Reads when and where nearby photos were taken to find the ones from a visit.
/// Everything stays in memory on this device, and no picture is opened.
nonisolated enum TripPhotoLibrary {
    struct Match: Sendable {
        let assets: PHFetchResult<PHAsset>
        /// Which of the assets belong to the trip, oldest first.
        let positions: [Int]
    }

    /// Shared by every search. A cancelled search must not leave it unfinished.
    private static let map = Task.detached {
        guard let url = Bundle.main.url(forResource: "GlobeCountries", withExtension: "geojson") else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        return try PhotoCountryIndex(data: Data(contentsOf: url, options: .mappedIfSafe))
    }

    /// Large libraries take a moment. Never on the main thread.
    @concurrent
    static func find(_ search: TripPhotoSearch) async throws -> Match {
        let map = try await map.value
        try Task.checkCancellation()
        let permission = PhotoCountryLibrary.access
        try permission.requireReadable()
        let options = PHFetchOptions()
        options.includeAssetSourceTypes = .typeUserLibrary
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let screenshot = PHAssetMediaSubtype.photoScreenshot.rawValue
        options.predicate = if let range = search.range {
            NSPredicate(format: "creationDate >= %@ AND creationDate < %@ AND NOT ((mediaSubtypes & %d) != 0)",
                        range.start as NSDate, range.end as NSDate, screenshot)
        } else {
            NSPredicate(format: "NOT ((mediaSubtypes & %d) != 0)", screenshot)
        }
        let assets = PHAsset.fetchAssets(with: .image, options: options)
        var photos = [TripPhotoSearch.Photo](), positions = [Int]()
        photos.reserveCapacity(assets.count)
        positions.reserveCapacity(assets.count)
        for start in stride(from: 0, to: assets.count, by: 128) {
            try Task.checkCancellation()
            autoreleasepool {
                for position in start..<min(start + 128, assets.count) {
                    let asset = assets.object(at: position)
                    guard let date = asset.creationDate else { continue }
                    photos.append(.init(date: date, place: place(asset.location?.coordinate, map)))
                    positions.append(position)
                }
            }
        }
        let found = search.find(in: photos).map { positions[$0] }
        try Task.checkCancellation()
        guard PhotoCountryLibrary.access == permission else { throw CocoaError(.fileReadNoPermission) }
        return Match(assets: assets, positions: found)
    }

    private static func place(_ point: CLLocationCoordinate2D?, _ map: PhotoCountryIndex) -> TripPhotoSearch.Place {
        guard let point, CLLocationCoordinate2DIsValid(point) else { return .none }
        return map.countryID(latitude: point.latitude, longitude: point.longitude).map { .country($0) } ?? .uncertain
    }
}
