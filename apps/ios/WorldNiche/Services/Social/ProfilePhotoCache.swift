import Foundation

/// Disposable JPEGs, separate from the guest's original photo and excluded from backups.
/// All disk operations share an ordered queue so an earlier save cannot undo a removal.
struct ProfilePhotoCache: Sendable {
    private static let io = DispatchQueue(label: "io.worldniche.profile-photos", qos: .userInitiated)
    private let root: URL

    init(directory: URL?) {
        root = (directory ?? .cachesDirectory).appending(path: "WorldNiche-Avatars", directoryHint: .isDirectory)
    }

    private func folder(_ viewer: UUID) -> URL {
        root.appending(path: viewer.uuidString, directoryHint: .isDirectory)
    }

    private func filename(_ path: String) -> String? {
        guard AvatarPhotoReference.isValidPath(path) else { return nil }
        return path.replacingOccurrences(of: "/", with: "_")
    }

    func load(_ paths: [String], for viewer: UUID) async -> [String: Data] {
        guard !paths.isEmpty else { return [:] }
        return await withCheckedContinuation { continuation in
            Self.io.async {
                var photos: [String: Data] = [:]
                for path in paths {
                    guard let name = filename(path) else { continue }
                    let file = folder(viewer).appending(path: name)
                    guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { continue }
                    if AvatarPhotoReference.isValidJPEG(data) {
                        photos[path] = data
                    } else {
                        try? FileManager.default.removeItem(at: file)
                    }
                }
                continuation.resume(returning: photos)
            }
        }
    }

    func save(_ data: Data, path: String, for viewer: UUID) {
        Self.io.async {
            guard let name = filename(path), AvatarPhotoReference.isValidJPEG(data) else { return }
            let directory = folder(viewer)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: directory.appending(path: name), options: [.atomic, .completeFileProtection])
        }
    }

    func remove(_ path: String, for viewer: UUID) {
        Self.io.async {
            guard let name = filename(path) else { return }
            try? FileManager.default.removeItem(at: folder(viewer).appending(path: name))
        }
    }

    /// A successful list can revoke access to photos that were never opened in this process.
    func retain(_ paths: Set<String>, for viewer: UUID) {
        Self.io.async {
            let directory = folder(viewer)
            guard let files = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
            let keep = Set(paths.compactMap(filename))
            for file in files where !keep.contains(file) {
                try? FileManager.default.removeItem(at: directory.appending(path: file))
            }
        }
    }

    func erase(for viewer: UUID) throws {
        try Self.io.sync {
            do { try FileManager.default.removeItem(at: folder(viewer)) }
            catch CocoaError.fileNoSuchFile { }
        }
    }
}
