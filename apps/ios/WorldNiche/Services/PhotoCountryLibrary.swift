import Foundation
import Photos
import CoreLocation

nonisolated enum PhotoCountryLibrary {
    static var access: PhotoCountryAccess {
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .notDetermined: .undecided
        case .authorized: .full
        case .limited: .limited
        case .denied: .denied
        case .restricted: .restricted
        @unknown default: .restricted
        }
    }

    // Only the explicit user action may prompt. Scanning never requests access.
    static func requestAccess() async -> PhotoCountryAccess {
        if access == .undecided && !Task.isCancelled {
            _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        return access
    }

    /// Run on the concurrent executor and inherit cancellation from the screen.
    /// Fetch only PhotoKit's visible image records. Never request pixel data.
    @concurrent
    static func scan(
        excluding: Set<String>, gap: Int = 30, progress: @escaping @Sendable (Int, Int) -> Void
    ) async throws -> PhotoCountryReport {
        try Task.checkCancellation()
        let permission = access
        try permission.requireReadable()
        guard let url = Bundle.main.url(forResource: "GlobeCountries", withExtension: "geojson") else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        let index = try PhotoCountryIndex(data: Data(contentsOf: url, options: .mappedIfSafe))
        try Task.checkCancellation()
        guard permission == access else { throw CocoaError(.fileReadNoPermission) }
        let options = PHFetchOptions()
        options.includeAssetSourceTypes = .typeUserLibrary
        options.includeHiddenAssets = false
        options.wantsIncrementalChangeDetails = false
        let assets = PHAsset.fetchAssets(with: .image, options: options)
        return try PhotoCountryScan.collect(
            total: assets.count, excluding: excluding, permission: permission, gap: gap,
            access: { access }, progress: progress
        ) { position in
            let asset = assets.object(at: position)
            // A saved map or message is no sign of being there.
            guard !asset.mediaSubtypes.contains(.photoScreenshot) else { return nil }
            guard let point = asset.location?.coordinate, CLLocationCoordinate2DIsValid(point) else { return nil }
            // Coordinates stay inside this one iteration. Only a country code
            // and an optional creation date are used in the local tally.
            let country = index.countryID(latitude: point.latitude, longitude: point.longitude)
            return PhotoCountryScan.Sample(country: country, creationDate: asset.creationDate)
        }
    }
}
