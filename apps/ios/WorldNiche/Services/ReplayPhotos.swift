import CoreLocation
import Foundation
import Photos
import UIKit

/// Small copies of photos already on this device, for a replay on this device.
/// Nothing is downloaded from iCloud, saved or uploaded.
nonisolated enum ReplayPhotos {
    /// One picture per trip, chosen from the days around it.
    @concurrent
    static func pictures(for trips: [ReplayTrip]) async -> [UUID: CGImage] {
        guard isReadable, let url = Bundle.main.url(forResource: "GlobeCountries", withExtension: "geojson"),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe), let index = try? PhotoCountryIndex(data: data) else { return [:] }
        var result = [UUID: CGImage]()
        for trip in trips where trip.year != nil && !trip.isHome {
            if Task.isCancelled || !isReadable { return [:] }
            autoreleasepool {
                if let asset = best(for: trip, index), let image = image(asset, CGSize(width: 640, height: 500)) { result[trip.id] = image }
            }
        }
        return result
    }

    /// A handful of recent pictures for the opening. Only ones taken somewhere,
    /// so receipts, saved images and other clutter never float past.
    @concurrent
    static func recent(_ count: Int = 12) async -> [CGImage] {
        guard isReadable else { return [] }
        let options = PHFetchOptions()
        options.fetchLimit = 400
        options.includeAssetSourceTypes = .typeUserLibrary
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        var result = [CGImage]()
        PHAsset.fetchAssets(with: .image, options: options).enumerateObjects { asset, _, stop in
            if Task.isCancelled || result.count == count { stop.pointee = true; return }
            guard asset.location != nil, !asset.mediaSubtypes.contains(.photoScreenshot) else { return }
            autoreleasepool { if let image = image(asset, CGSize(width: 160, height: 160)) { result.append(image) } }
        }
        return result
    }

    private static var isReadable: Bool { [.full, .limited].contains(PhotoCountryLibrary.access) }

    private static func best(for trip: ReplayTrip, _ index: PhotoCountryIndex) -> PHAsset? {
        guard let window = trip.visit.photoWindow else { return nil }
        // Dates carry no time zone, and a trip may last longer than the day it was found on.
        let margin = trip.day == nil ? 1 : 4
        let start = Date(timeIntervalSince1970: Double(window.first - margin) * 86400)
        let end = Date(timeIntervalSince1970: Double(window.last + margin + 1) * 86400)
        let options = PHFetchOptions()
        options.includeAssetSourceTypes = .typeUserLibrary
        options.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate < %@", start as NSDate, end as NSDate)
        options.fetchLimit = 600
        let assets = PHAsset.fetchAssets(with: .image, options: options)
        var best: PHAsset?, score = -1
        assets.enumerateObjects { asset, _, stop in
            if Task.isCancelled { stop.pointee = true; return }
            guard !asset.mediaSubtypes.contains(.photoScreenshot), let place = asset.location?.coordinate,
                  CLLocationCoordinate2DIsValid(place) else { return }
            let value = (asset.isFavorite ? 4 : 0) + (asset.pixelWidth > asset.pixelHeight ? 2 : 0)
                + (min(asset.pixelWidth, asset.pixelHeight) > 1000 ? 1 : 0)
            guard value > score, index.countryID(latitude: place.latitude, longitude: place.longitude) == trip.country else { return }
            best = asset
            score = value
            if value == 7 { stop.pointee = true }
        }
        return best
    }

    private static func image(_ asset: PHAsset, _ size: CGSize) -> CGImage? {
        func request(_ mode: PHImageRequestOptionsDeliveryMode) -> CGImage? {
            let options = PHImageRequestOptions()
            options.isSynchronous = true
            options.isNetworkAccessAllowed = false
            options.deliveryMode = mode
            options.resizeMode = .fast
            var result: CGImage?
            PHImageManager.default().requestImage(for: asset, targetSize: size, contentMode: .aspectFill, options: options) { image, _ in
                result = image.flatMap(upright)
            }
            return result
        }
        if let image = request(.highQualityFormat) { return image }
        // The original may only be in iCloud. The library's own preview will do.
        return request(.fastFormat)
    }

    /// Redraw once, so orientation is applied and nothing is decoded mid-replay.
    static func upright(_ image: UIImage) -> CGImage? {
        guard image.size.width > 0, image.size.height > 0 else { return nil }
        let limit = min(1, 640 / max(image.size.width * image.scale, image.size.height * image.scale))
        let size = CGSize(width: max(1, (image.size.width * image.scale * limit).rounded()), height: max(1, (image.size.height * image.scale * limit).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }.cgImage
    }
}
