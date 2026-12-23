import SwiftUI

/// Remote photos are held only by the visible view and discarded as soon as access changes.
struct ProfilePhotoAvatar: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.scenePhase) private var scenePhase
    let symbol: String
    var displayName: String = ""
    var path: String? = nil
    var localID: String? = nil
    var previewData: Data? = nil
    var size: CGFloat = 44
    /// Fill whatever frame and shape the caller animates, without decoding the photo again.
    var fills = false
    @State private var remoteData: Data?
    @State private var photoLoadID: UUID?
    @State private var retryGeneration = 0
    @State private var decoded = DecodedPhoto()

    private var canReadRemote: Bool {
        guard social.isSignedIn, !social.deletionPending, let path else { return false }
        return social.profile?.referencesPhoto(path) == true || social.friends.contains { $0.avatarPath == path }
    }
    private var accessID: String {
        "\(social.profile?.id?.uuidString ?? "pending")|\(canReadRemote)|\(path ?? "")|\(retryGeneration)"
    }
    private var imageData: Data? {
        if let previewData { return previewData }
        if let localID { return AvatarPhotoFiles.load(localID) }
        return canReadRemote ? remoteData : nil
    }

    var body: some View {
        Group {
            if let imageData, let image = decoded.image(from: imageData) {
                if fills {
                    GeometryReader { bounds in
                        let scale = max(bounds.size.width / image.size.width, bounds.size.height / image.size.height)
                        // Faces sit above the middle, so a wide frame gives up less of the top.
                        Image(uiImage: image).resizable()
                            .frame(width: image.size.width * scale, height: image.size.height * scale)
                            .offset(x: (bounds.size.width - image.size.width * scale) / 2,
                                    y: (bounds.size.height - image.size.height * scale) * 0.25)
                    }
                    .transaction { $0.animation = nil }
                } else {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: size, height: size).clipShape(Circle())
                }
            } else if fills {
                Palette.pine.opacity(0.08).overlay {
                    GeometryReader { bounds in
                        Text(ProfileIdentity.initials(for: displayName))
                            .font(.system(size: min(bounds.size.width, bounds.size.height) * 0.34, weight: .medium, design: .rounded))
                            .foregroundStyle(Palette.pine)
                            .frame(width: bounds.size.width, height: bounds.size.height)
                    }
                }
            } else {
                Text(ProfileIdentity.initials(for: displayName))
                    .font(.system(size: size * 0.34, weight: .medium, design: .rounded))
                    .foregroundStyle(Palette.pine)
                    .frame(width: size, height: size)
                    .background(Palette.pine.opacity(0.08), in: Circle())
            }
        }
        .accessibilityHidden(true)
        .onChange(of: social.profilePhotoRefreshID) { _, _ in retryFailedPhoto() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { retryFailedPhoto() }
        }
        .task(id: accessID) {
            let loadID = UUID()
            photoLoadID = loadID
            defer { if photoLoadID == loadID { photoLoadID = nil } }
            remoteData = nil
            guard canReadRemote, let path else { return }
            let data = await social.avatarData(path: path)
            guard !Task.isCancelled, canReadRemote else { return }
            remoteData = data
        }
    }

    private func retryFailedPhoto() {
        guard scenePhase == .active, canReadRemote, remoteData == nil,
              previewData == nil, localID == nil, photoLoadID == nil else { return }
        retryGeneration += 1
    }
}

/// Returns the same image for the same data. A new instance would decode again and
/// cross-fade with itself when a refresh lands during an animation.
@MainActor private final class DecodedPhoto {
    private var data: Data?
    private var image: UIImage?

    func image(from data: Data) -> UIImage? {
        if data != self.data {
            self.data = data
            image = UIImage(data: data)
        }
        return image
    }
}
