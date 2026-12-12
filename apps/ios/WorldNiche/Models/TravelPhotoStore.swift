import Foundation
import ImageIO
import Observation
import UniformTypeIdentifiers

struct TravelPhoto: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let visitID: UUID
    let createdAt: TimeInterval
}

struct PhotoRecord: Decodable, Sendable {
    let id: UUID
    let visitId: UUID
    let revision: Int64
    let createdAt: TimeInterval
    let deleted: Bool
}

struct PhotoResponse: Decodable, Sendable {
    let owner: UUID
    let records: [PhotoRecord]
    var content: Data?
    var more = false
}

enum PhotoRequest: Sendable {
    case list(Int64)
    case fetch(UUID)
    case upload(TravelPhoto, Data)
    case remove(UUID, visit: UUID)
}

protocol TravelPhotoSyncing: Sendable {
    func sendPhoto(_ request: PhotoRequest, owner: UUID) async throws -> PhotoResponse
}

private struct PhotoLibrary: Codable {
    let owner: UUID?
    var records: [UUID: TravelPhoto] = [:]
    var pending = Set<UUID>()
    var removed: [UUID: UUID] = [:]
    var cursor: Int64 = 0
    // Prepared copies stay distinct from the original conflict until the visit
    // log commits. Reopening either side of that write must be safe.
    var staged: Set<UUID>?

    mutating func forget(_ id: UUID) {
        staged?.remove(id)
        records.removeValue(forKey: id)
        removed.removeValue(forKey: id)
        pending.remove(id)
    }
}

/// Immutable, metadata-free images have separate files so journal sync, sorting and
/// rendering a thumbnail never decode a full album. Only the manifest is rewritten.
@MainActor @Observable
final class TravelPhotoStore {
    nonisolated static let limit = 8
    nonisolated static let byteLimit = 768 * 1024
    private let directory: URL
    private var library = PhotoLibrary(owner: nil)
    private var locked = true
    private var visible = Set<UUID>()
    private var synced = Set<UUID>()
    private var deleted = Set<UUID>()
    private var failure: String?
    private var syncing = false
    @ObservationIgnored private var transport: (any TravelPhotoSyncing)?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var worker: Task<Void, Never>?

    var status: String? {
        if let failure { return failure }
        if syncing { return "Syncing photos…" }
        if library.pending.contains(where: { id in
            library.records[id].map { deleted.contains($0.visitID) } == true
        }) { return "Review unsynced photos" }
        if library.pending.contains(where: { id in
            guard let item = library.records[id] else { return false }
            return items(for: item.visitID).count > Self.limit
        }) {
            return "One visit has more than eight photos across devices. Remove extras to finish syncing."
        }
        if !library.pending.isEmpty || !library.removed.isEmpty { return "Saved here · Photo sync pending" }
        return nil
    }

    init(directory: URL) { self.directory = directory }

    private var folder: URL { directory.appending(path: library.owner?.uuidString ?? "guest", directoryHint: .isDirectory) }
    private var manifest: URL { folder.appending(path: "album.json") }
    private func file(_ id: UUID) -> URL { folder.appending(path: id.uuidString + ".jpg") }

    func suspend() {
        generation = UUID()
        worker?.cancel()
        worker = nil
        syncing = false
        transport = nil
        locked = true
        library = PhotoLibrary(owner: nil)
        visible = []
        synced = []
        deleted = []
        failure = nil
    }

    func activate(owner: UUID?, transport: (any TravelPhotoSyncing)?) {
        if locked || library.owner != owner {
            suspend()
            library = PhotoLibrary(owner: owner)
            do {
                let saved = try JSONDecoder().decode(PhotoLibrary.self, from: Data(contentsOf: manifest))
                guard saved.owner == owner else { throw CocoaError(.fileReadCorruptFile) }
                library = saved
            } catch CocoaError.fileReadNoSuchFile {
                // First use of this workspace.
            } catch {
                failure = "Couldn’t open your photos. Reopen WorldNiche to retry."
                return
            }
            locked = false
            // A crash between file and manifest commits can leave unreferenced JPEGs.
            for url in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
                if url.pathExtension == "jpg", let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                   library.records[id] == nil { try? FileManager.default.removeItem(at: url) }
            }
        }
        self.transport = owner == nil ? nil : transport
    }

    var isAvailable: Bool { !locked }

    func pendingCount(for visitID: UUID) -> Int {
        library.pending.filter { library.records[$0]?.visitID == visitID }.count
    }

    nonisolated static func guestFile(_ id: UUID, in directory: URL) -> URL {
        directory.appending(path: "guest/\(id.uuidString).jpg")
    }

    nonisolated static func guestAlbum(in directory: URL) throws -> [TravelPhoto] {
        do {
            let data = try Data(contentsOf: directory.appending(path: "guest/album.json"))
            let album = try JSONDecoder().decode(PhotoLibrary.self, from: data)
            guard album.owner == nil, album.records.allSatisfy({ $0.key == $0.value.id }),
                  Dictionary(grouping: album.records.values, by: \.visitID).values.allSatisfy({ $0.count <= limit })
            else { throw CocoaError(.fileReadCorruptFile) }
            return album.records.values.sorted { $0.createdAt < $1.createdAt }
        } catch CocoaError.fileReadNoSuchFile { return [] }
    }

    nonisolated static func validateGuestPhotos(_ photos: [TravelPhoto], in directory: URL) throws {
        for photo in photos {
            try Task.checkCancellation()
            let bytes = try Data(contentsOf: guestFile(photo.id, in: directory))
            guard safeJPEG(bytes) else { throw CocoaError(.fileReadCorruptFile) }
        }
    }

    // Reuse the conflict recovery protocol. A launch between manifest and
    // visit commits rolls back these copies, leaving the originals untouched.
    func stageGuestPhotos(_ source: [TravelPhoto], for visits: Set<UUID>, owner: UUID) throws {
        guard library.owner == owner, !locked else { throw CancellationError() }
        let photos = source.filter { visits.contains($0.visitID) }
        guard !photos.isEmpty else { return }
        var next = library
        var copied = Set<UUID>()
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for photo in photos {
                guard next.records[photo.id] == nil, next.removed[photo.id] == nil else {
                    throw CocoaError(.fileWriteFileExists)
                }
                try FileManager.default.copyItem(at: Self.guestFile(photo.id, in: directory), to: file(photo.id))
                copied.insert(photo.id)
                next.records[photo.id] = photo
                next.pending.insert(photo.id)
            }
            next.staged = (next.staged ?? []).union(copied)
            guard commit(next) else { throw CocoaError(.fileWriteUnknown) }
        } catch {
            for id in copied { try? FileManager.default.removeItem(at: file(id)) }
            throw error
        }
    }

    /// Only called after the owner chooses to save a deleted visit as a new one.
    /// Fresh photo IDs protect against a lost upload response on the old trip.
    func prepareRecovery(from source: UUID, to destination: UUID) -> Bool {
        guard !locked, deleted.contains(source), !visible.contains(destination) else { return false }
        var next = library
        var copies = Set<UUID>()
        for id in library.pending {
            guard let old = library.records[id], old.visitID == source else { continue }
            let copy = TravelPhoto(id: UUID(), visitID: destination, createdAt: old.createdAt)
            copies.insert(copy.id)
            do {
                try FileManager.default.copyItem(at: file(id), to: file(copy.id))
            } catch {
                for copyID in copies { try? FileManager.default.removeItem(at: file(copyID)) }
                failure = "Couldn’t copy your photos. Check available storage and retry."
                return false
            }
            next.records[copy.id] = copy
            next.pending.insert(copy.id)
        }
        guard !copies.isEmpty else { return true }
        next.staged = (next.staged ?? []).union(copies)
        if commit(next) { return true }
        for copyID in copies { try? FileManager.default.removeItem(at: file(copyID)) }
        return false
    }

    func update(visits: [TravelVisit], syncedIDs: Set<UUID>, deletedIDs: Set<UUID>, retaining drafts: Set<UUID> = []) {
        visible = Set(visits.map(\.id))
        synced = syncedIDs
        deleted = deletedIDs
        guard !locked, !deleted.isEmpty || library.staged != nil else { return }
        var next = library
        for id in library.staged ?? [] {
            if let record = library.records[id], !visible.contains(record.visitID) { next.forget(id) }
        }
        next.staged = nil
        for record in library.records.values where deleted.contains(record.visitID) {
            if drafts.contains(record.visitID), library.pending.contains(record.id) { continue }
            next.forget(record.id)
        }
        for (id, visit) in library.removed where deleted.contains(visit) { next.forget(id) }
        if library.staged != nil || next.records.count != library.records.count || next.removed.count != library.removed.count {
            _ = commit(next)
        }
    }

    func items(for visitID: UUID) -> [TravelPhoto] {
        guard !locked, visible.contains(visitID) else { return [] }
        return library.records.values.filter { $0.visitID == visitID }.sorted { $0.createdAt < $1.createdAt }
    }

    func data(for id: UUID) -> Data? {
        guard !locked, let record = library.records[id], visible.contains(record.visitID) else { return nil }
        return try? Data(contentsOf: file(id))
    }

    func thumbnail(for id: UUID) async -> Data? {
        guard !locked, let record = library.records[id], visible.contains(record.visitID) else { return nil }
        let token = generation
        let url = file(id)
        let image = await Task.detached(priority: .userInitiated) {
            try? Self.jpeg(Data(contentsOf: url), size: 480)
        }.value
        guard token == generation, library.records[id] != nil, visible.contains(record.visitID) else { return nil }
        return image
    }

    @discardableResult
    func add(_ data: Data, to visitID: UUID, replacing previous: UUID? = nil) -> Bool {
        insert(data, to: visitID, replacing: previous, createdAt: Date.now.timeIntervalSince1970) != nil
    }

    /// Rotate pixels clockwise. The old file remains intact until the new image
    /// and manifest commit. A simultaneous removal or account switch cancels the edit.
    func rotate(_ id: UUID) async -> UUID? {
        guard !locked, let photo = library.records[id], visible.contains(photo.visitID) else { return nil }
        let token = generation
        let url = file(id)
        let edited = await Task.detached(priority: .userInitiated) {
            try? Self.jpeg(Data(contentsOf: url), size: 1600, rotate: true)
        }.value
        guard let edited, !Task.isCancelled, generation == token, library.records[id] == photo else { return nil }
        return insert(edited, to: photo.visitID, replacing: id, createdAt: photo.createdAt)
    }

    private func insert(_ data: Data, to visitID: UUID, replacing previous: UUID?, createdAt: TimeInterval) -> UUID? {
        guard visible.contains(visitID), !locked, Self.safeJPEG(data) else { return nil }
        if let previous {
            guard library.records[previous]?.visitID == visitID else { return nil }
        } else if items(for: visitID).count >= Self.limit { return nil }
        let id = UUID()
        let photo = TravelPhoto(id: id, visitID: visitID, createdAt: createdAt)
        var next = library
        if let previous {
            next.forget(previous)
            if next.owner != nil { next.removed[previous] = visitID }
        }
        next.records[id] = photo
        if next.owner != nil { next.pending.insert(id) }
        guard commit(next, adding: (id, data)) else { return nil }
        startSync()
        return id
    }

    @discardableResult
    func remove(_ id: UUID) -> Bool {
        guard let record = library.records[id], visible.contains(record.visitID) else { return false }
        var next = library
        next.forget(id)
        if next.owner != nil { next.removed[id] = record.visitID }
        guard commit(next) else { return false }
        startSync()
        return true
    }

    private func commit(_ next: PhotoLibrary, adding: (UUID, Data)? = nil) -> Bool {
        guard !locked, next.owner == library.owner else { return false }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let protection: Data.WritingOptions = [.atomic, .completeFileProtection]
            if let (id, content) = adding { try content.write(to: file(id), options: protection) }
            try JSONEncoder().encode(next).write(to: manifest, options: protection)
            for id in library.records.keys where next.records[id] == nil {
                try? FileManager.default.removeItem(at: file(id))
            }
            library = next
            failure = nil
            return true
        } catch {
            if let (id, _) = adding { try? FileManager.default.removeItem(at: file(id)) }
            failure = "Couldn’t save photos. Check device storage and try again."
            return false
        }
    }

    func sync() async {
        startSync()
        await worker?.value
    }

    private func startSync() {
        guard worker == nil, !locked, let owner = library.owner, let transport else { return }
        let token = generation
        syncing = true
        worker = Task { [weak self] in
            guard let self, self.generation == token else { return }
            defer {
                if self.generation == token { self.worker = nil; self.syncing = false }
            }
            do {
                try await self.reconcile(token: token, owner: owner, transport: transport)
                if self.generation == token { self.failure = nil }
            } catch {
                guard self.generation == token else { return }
                self.failure = "Photo sync paused. Your local changes are saved. Retry when connected."
            }
        }
    }

    private func reconcile(token: UUID, owner: UUID, transport: any TravelPhotoSyncing) async throws {
        func send(_ request: PhotoRequest) async throws -> PhotoResponse {
            guard generation == token, !Task.isCancelled else { throw CancellationError() }
            let reply = try await transport.sendPhoto(request, owner: owner)
            guard generation == token, !Task.isCancelled, reply.owner == owner else { throw CancellationError() }
            return reply
        }
        // Pull before uploading so edits on another phone can fill the album
        // without hiding remote images or blocking changes to other visits.
        var pull = true
        while true {
            if let (id, visit) = library.removed.first(where: { synced.contains($0.value) }) {
                let response = try await send(.remove(id, visit: visit))
                guard let row = response.records.first, row.deleted, row.id == id, row.visitId == visit
                else { throw CocoaError(.fileReadCorruptFile) }
                var next = library
                next.forget(id)
                guard commit(next) else { throw CocoaError(.fileWriteUnknown) }
                continue
            }
            if !pull {
                let eligible = library.pending.compactMap { library.records[$0] }.first { item in
                    synced.contains(item.visitID) && items(for: item.visitID).count <= Self.limit
                }
                guard let item = eligible else { return }
                guard let content = data(for: item.id) else { throw CocoaError(.fileReadUnknown) }
                let response = try await send(.upload(item, content))
                guard let row = response.records.first, row.id == item.id, row.visitId == item.visitID
                else { throw CocoaError(.fileReadCorruptFile) }
                if deleted.contains(item.visitID) { continue }
                var next = library
                next.pending.remove(item.id)
                if row.deleted { next.forget(item.id) }
                guard commit(next) else { throw CocoaError(.fileWriteUnknown) }
                continue
            }
            let page = try await send(.list(library.cursor))
            if page.records.isEmpty && page.more { throw CocoaError(.fileReadCorruptFile) }
            for row in page.records {
                guard row.revision > library.cursor else { throw CocoaError(.fileReadCorruptFile) }
                var adding: (UUID, Data)?
                if !row.deleted, !deleted.contains(row.visitId), library.removed[row.id] == nil,
                   library.records[row.id] == nil || !FileManager.default.fileExists(atPath: file(row.id).path) {
                    // A visit created on another device during this pull may not have arrived yet.
                    guard visible.contains(row.visitId) else { throw CocoaError(.fileReadUnknown) }
                    let response = try await send(.fetch(row.id))
                    guard let fetched = response.records.first, fetched.id == row.id, fetched.visitId == row.visitId
                    else { throw CocoaError(.fileReadCorruptFile) }
                    if !fetched.deleted, visible.contains(row.visitId), library.removed[row.id] == nil {
                        guard let bytes = response.content, Self.safeJPEG(bytes) else { throw CocoaError(.fileReadCorruptFile) }
                        adding = (row.id, bytes)
                    }
                }
                var next = library
                // A late reply about an old ID cannot consume a private draft.
                if deleted.contains(row.visitId) {
                    if !next.pending.contains(row.id) { next.forget(row.id) }
                } else if row.deleted { next.forget(row.id) }
                else if next.records[row.id]?.visitID == row.visitId { next.pending.remove(row.id) }
                if adding != nil {
                    next.records[row.id] = TravelPhoto(id: row.id, visitID: row.visitId, createdAt: row.createdAt)
                }
                next.cursor = row.revision
                guard commit(next, adding: adding) else { throw CocoaError(.fileWriteUnknown) }
            }
            pull = page.more
        }
    }

    nonisolated static func sanitized(_ original: Data) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            guard original.count <= 80 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
            return try jpeg(original, size: 1600)
        }.value
    }

    // Decode only the requested size, bake orientation into pixels and flatten through
    // an sRGB bitmap. The encoder has no access to the source EXIF, GPS or XMP fields.
    nonisolated private static func jpeg(_ data: Data, size: Int, rotate: Bool = false) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: size,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: rotate ? image.height : image.width,
                                      height: rotate ? image.width : image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw CocoaError(.fileReadCorruptFile) }
        if rotate {
            context.translateBy(x: 0, y: CGFloat(image.width))
            context.rotate(by: -.pi / 2)
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let bitmap = context.makeImage() else { throw CocoaError(.fileReadCorruptFile) }
        for quality in [0.84, 0.68, 0.48, 0.32] {
            let bytes = NSMutableData()
            guard let output = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil)
            else { throw CocoaError(.fileWriteUnknown) }
            CGImageDestinationAddImage(output, bitmap, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            if CGImageDestinationFinalize(output), bytes.length <= byteLimit { return try stripped(bytes as Data) }
        }
        throw CocoaError(.fileWriteOutOfSpace)
    }

    // ImageIO can synthesize a fresh EXIF color-space block even on a bare bitmap.
    // Walk marker lengths up to the scan, dropping metadata and comments without
    // searching compressed scan data for coincidental byte sequences.
    nonisolated private static func stripped(_ input: Data) throws -> Data {
        var output = Data(input.prefix(2))
        var cursor = 2
        while cursor + 4 <= input.count, input[cursor] == 0xff {
            let marker = input[cursor + 1]
            if marker == 0xda {
                output.append(input[cursor...])
                return output
            }
            let length = (Int(input[cursor + 2]) << 8) | Int(input[cursor + 3])
            let end = cursor + 2 + length
            guard length >= 2, end <= input.count else { break }
            if ![0xe1, 0xed, 0xfe].contains(marker) { output.append(input[cursor..<end]) }
            cursor = end
        }
        throw CocoaError(.fileReadCorruptFile)
    }

    nonisolated private static func safeJPEG(_ bytes: Data) -> Bool {
        guard bytes.count <= byteLimit, bytes.starts(with: [0xff, 0xd8, 0xff]),
              let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int,
              (1...1600).contains(width), (1...1600).contains(height),
              info[kCGImagePropertyGPSDictionary] == nil, info[kCGImagePropertyExifDictionary] == nil,
              info[kCGImagePropertyIPTCDictionary] == nil else { return false }
        return true
    }
}
