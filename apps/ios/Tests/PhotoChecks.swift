import Foundation
import ImageIO
import UniformTypeIdentifiers

private actor PhotoMock: TravelPhotoSyncing {
    private var rows: [UUID: PhotoRecord] = [:]
    private var bytes: [UUID: Data] = [:]
    private var version: Int64 = 0
    private var dropReply = true
    private var offline = false

    func setOffline(_ state: Bool) { offline = state }

    func sendPhoto(_ request: PhotoRequest, owner: UUID) async throws -> PhotoResponse {
        if offline { throw URLError(.notConnectedToInternet) }
        switch request {
        case .list(let cursor):
            return PhotoResponse(owner: owner, records: rows.values.filter { $0.revision > cursor }.sorted { $0.revision < $1.revision })
        case .fetch(let id):
            return PhotoResponse(owner: owner, records: [rows[id]!], content: bytes[id])
        case let .upload(photo, content):
            if rows[photo.id] == nil {
                version += 1
                rows[photo.id] = PhotoRecord(id: photo.id, visitId: photo.visitID, revision: version, createdAt: photo.createdAt, deleted: false)
                bytes[photo.id] = content
            }
            if dropReply { dropReply = false; throw URLError(.timedOut) }
            return PhotoResponse(owner: owner, records: [rows[photo.id]!])
        case let .remove(id, visit):
            version += 1
            rows[id] = PhotoRecord(id: id, visitId: visit, revision: version, createdAt: 0, deleted: true)
            bytes[id] = nil
            return PhotoResponse(owner: owner, records: [rows[id]!])
        }
    }
}

@main struct PhotoChecks {
    private static func sample() -> Data {
        let context = CGContext(data: nil, width: 2000, height: 1000, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: 0.2, green: 0.5, blue: 0.5, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 2000, height: 1000))
        let bytes = NSMutableData()
        let dest = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, context.makeImage()!, [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 0.01, kCGImagePropertyGPSLatitudeRef: "N"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "Private camera note"]
        ] as CFDictionary)
        precondition(CGImageDestinationFinalize(dest))
        return bytes as Data
    }

    @MainActor static func main() async throws {
        var count = 0
        func check(_ test: Bool, _ detail: String) {
            precondition(test, detail)
            count += 1
        }
        func props(_ bytes: Data) -> [CFString: Any] {
            CGImageSourceCopyPropertiesAtIndex(CGImageSourceCreateWithData(bytes as CFData, nil)!, 0, nil) as! [CFString: Any]
        }
        let original = sample()
        check(props(original)[kCGImagePropertyGPSDictionary] != nil, "Synthetic fixture has GPS")
        let data = try await TravelPhotoStore.sanitized(original)
        check(props(data)[kCGImagePropertyGPSDictionary] == nil && props(data)[kCGImagePropertyExifDictionary] == nil, "Camera details stripped")
        check(data.range(of: Data([0xff, 0xe1])) == nil && data.range(of: Data([0xff, 0xed])) == nil, "No APP1 or APP13 segments")
        check(props(data)[kCGImagePropertyPixelHeight] as? Int == 1600, "Downsampled and oriented")
        do {
            _ = try await TravelPhotoStore.sanitized(Data())
            preconditionFailure("Invalid bytes accepted")
        } catch { count += 1 }

        let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "first", directoryHint: .isDirectory)
        let owner = UUID()
        let trip = TravelVisit(countryId: "FR")
        let id = trip.id
        let server = PhotoMock()
        let store = TravelPhotoStore(directory: file)
        func activate(_ target: TravelPhotoStore, owner: UUID?) {
            target.activate(owner: owner, transport: server)
            target.update(visits: [trip], syncedIDs: [id], deletedIDs: [])
        }
        activate(store, owner: owner)
        check(!store.add(original, to: id), "Raw metadata-bearing image rejected")
        check(!store.add(data, to: UUID()), "Unknown visit rejected")
        check(store.add(data, to: id), "Stored before transport")
        let photo = store.items(for: id)[0]
        check(store.data(for: photo.id) == data, "Local read")
        await store.sync()
        check(store.status != nil, "Lost response leaves retry visible")
        store.suspend()
        activate(store, owner: UUID())
        check(store.items(for: id).isEmpty && store.data(for: photo.id) == nil, "Account switch hides images")
        activate(store, owner: nil)
        check(store.items(for: id).isEmpty, "Guests cannot read prior account")
        activate(store, owner: owner)
        check(store.items(for: id) == [photo], "Reopen preserves attachment")
        await store.sync()
        check(store.status == nil && store.items(for: id) == [photo], "Replay remains one image")
        let reinstall = TravelPhotoStore(directory: root.appending(path: "second"))
        activate(reinstall, owner: owner)
        await reinstall.sync()
        check(reinstall.data(for: photo.id) == data, "Fresh installation restores bytes")
        let thumbnail = await reinstall.thumbnail(for: photo.id)
        check(thumbnail != nil && props(thumbnail!)[kCGImagePropertyPixelHeight] as? Int == 480, "Optimized thumbnail")
        await server.setOffline(true)
        check(store.add(data, to: id, replacing: photo.id), "Replace while offline")
        await store.sync()
        check(store.data(for: photo.id) == nil && store.items(for: id).count == 1, "Replacement is immediately visible")
        await server.setOffline(false)
        await store.sync()
        await reinstall.sync()
        check(reinstall.items(for: id) == store.items(for: id) && reinstall.data(for: photo.id) == nil, "Old bytes removed on other devices")
        let replacement = store.items(for: id)[0]
        check(store.remove(replacement.id), "Remove")
        await store.sync()
        await reinstall.sync()
        check(reinstall.items(for: id).isEmpty, "Deletion propagates")
        // Two independent devices can each honor the cap while offline.
        await server.setOffline(true)
        for _ in 0..<5 {
            check(store.add(data, to: id) && reinstall.add(data, to: id), "Independent offline additions")
        }
        await store.sync()
        await reinstall.sync()
        await server.setOffline(false)
        await store.sync()
        await reinstall.sync()
        check(reinstall.items(for: id).count == 10 && reinstall.status?.contains("eight") == true,
              "A full album still restores remote edits and keeps unsent photos")
        for excess in reinstall.items(for: id).prefix(2) { check(reinstall.remove(excess.id), "Resolve over-cap album") }
        await reinstall.sync()
        await store.sync()
        check(store.items(for: id).count == 8 && store.items(for: id) == reinstall.items(for: id),
              "All devices converge after removing extras")
        activate(store, owner: nil)
        for _ in 0..<TravelPhotoStore.limit { check(store.add(data, to: id), "Guest offline import") }
        check(!store.add(data, to: id), "Photo cap")
        let before = store.items(for: id)[0]
        let after = await store.rotate(before.id)
        check(after != nil && store.items(for: id)[0].id == after && store.items(for: id).count == TravelPhotoStore.limit,
              "Rotation retains the photo position and works in a full album")
        let rotated = store.data(for: after!)!
        check(props(rotated)[kCGImagePropertyPixelWidth] as? Int == 1600 &&
              props(rotated)[kCGImagePropertyPixelHeight] as? Int == 800, "Quarter turn swaps pixel dimensions")
        check(props(rotated)[kCGImagePropertyGPSDictionary] == nil && store.data(for: before.id) == nil,
              "Rotated replacement strips metadata and removes the old file")
        store.update(visits: [], syncedIDs: [], deletedIDs: [id])
        activate(store, owner: nil)
        check(store.items(for: id).isEmpty, "Visit deletion erases local files and records")
        print("Passed \(count) photo checks")
    }
}
