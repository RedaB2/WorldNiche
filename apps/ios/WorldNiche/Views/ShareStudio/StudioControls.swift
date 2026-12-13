import SwiftUI
import Photos
import MessageUI
import LinkPresentation
import UniformTypeIdentifiers

extension StudioPalette {
    private var colors: [Int] {
        switch self {
        case .pine:  [0x103E36, 0xFFF2D9, 0xF3BF69, 0x70A791]
        case .paper: [0xFBF1D9, 0x153F37, 0xA34028, 0x89AA92]
        case .clay:  [0x913F2D, 0xFFF1D5, 0xFFD482, 0xDB8765]
        case .dusk:  [0x222F4E, 0xFFF1D5, 0xF4AE94, 0x7794B3]
        }
    }

    var ground: Color { Color(UIColor(studio: colors[0])) }
    var ink: Color { Color(UIColor(studio: colors[1])) }
    var accent: Color { Color(UIColor(studio: colors[2])) }
    var muted: Color { Color(UIColor(studio: colors[3])) }
}

extension UIColor {
    convenience init(studio hex: Int) {
        self.init(red: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                  blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

struct StudioStyleControls: View {
    @Binding var palette: StudioPalette
    @Binding var format: StudioFormat

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                sizes
                Rectangle().fill(.primary.opacity(0.2)).frame(width: 1, height: 26)
                swatches
            }.fixedSize()
            VStack(spacing: 4) { sizes; swatches }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: palette)
        .sensoryFeedback(.selection, trigger: format)
    }

    private var sizes: some View {
        HStack(spacing: 0) {
            ForEach(StudioFormat.allCases, id: \.self) { item in
                Button { format = item } label: {
                    RoundedRectangle(cornerRadius: 3)
                        .stroke(lineWidth: format == item ? 2.3 : 1.5)
                        .frame(width: 21 * item.ratio, height: 21)
                        .frame(width: 44, height: 44)
                        .background(.primary.opacity(item == format ? 0.12 : 0), in: Circle())
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(item.label)
                .accessibilityIdentifier("format_\(item.rawValue)")
                .accessibilityAddTraits(format == item ? .isSelected : [])
            }
        }
    }

    private var swatches: some View {
        HStack(spacing: 0) {
            ForEach(StudioPalette.allCases, id: \.self) { item in
                Button { palette = item } label: {
                    Circle().fill(item.ground)
                        .overlay(Circle().strokeBorder(.primary.opacity(0.23)))
                        .frame(width: 30, height: 30)
                        .overlay {
                            if palette == item {
                                Circle().stroke(lineWidth: 2).frame(width: 37, height: 37)
                                Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(item.ink)
                            }
                        }
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel(item.label)
                    .accessibilityIdentifier("palette_\(item.rawValue)")
                    .accessibilityAddTraits(palette == item ? .isSelected : [])
            }
        }
    }
}

/// The URL and image paths are mutually exclusive. Giving Messages both can suppress the unfurl.
struct ShareImageActions: View {
    let title: String
    let image: UIImage?
    let identifier: String
    var url: URL? = nil
    @Environment(\.dynamicTypeSize) private var type
    @State private var activity = false
    @State private var composer: MFMessageComposeViewController?
    @State private var saving = false
    @State private var notice: String?
    @State private var failure: String?

    var body: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            action("Message", "message", "messageCard", perform: message)
            action("Copy", "doc.on.doc", "copyCard") {
                if let url { UIPasteboard.general.url = url }
                else if let image { UIPasteboard.general.image = image }
                notice = url == nil ? "Image copied" : "Link copied"
            }
            if url == nil {
                action(saving ? "Saving…" : "Save", "arrow.down.to.line", "saveCard") {
                    guard let image, !saving else { return }
                    saving = true
                    Task { await save(image) }
                }.disabled(saving)
            }
            action("Share", "square.and.arrow.up", identifier, primary: true) { activity = true }
        }
        .padding(.horizontal, 12).padding(.vertical, 4)
        .disabled(image == nil)
        .overlay(alignment: .top) {
            if let notice {
                Text(notice).font(.callout.weight(.medium)).padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule()).offset(y: -46).allowsHitTesting(false)
                    .task(id: notice) {
                        UIAccessibility.post(notification: .announcement, argument: notice)
                        do { try await Task.sleep(for: .seconds(2)) } catch { return }
                        self.notice = nil
                    }
            }
        }
        .sensoryFeedback(.success, trigger: notice) { _, after in after != nil }
        .alert(failure ?? "", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .sheet(isPresented: $activity) {
            if let image { CardActivitySheet(title: title, image: image, url: url) }
        }
        .sheet(isPresented: Binding(get: { composer != nil }, set: { if !$0 { composer = nil } })) {
            if let composer {
                MessageSheet(controller: composer) { result in
                    self.composer = nil
                    if result == .failed { failure = "Messages couldn’t send this. Try Share or Copy." }
                }
            }
        }
    }

    private func action(_ name: String, _ symbol: String, _ id: String,
                        primary: Bool = false, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            let layout = type.isAccessibilitySize ? AnyLayout(HStackLayout(spacing: 14)) : AnyLayout(VStackLayout(spacing: 5))
            layout {
                Image(systemName: symbol).font(.title3.weight(.medium))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .frame(width: 44, height: 44)
                    .foregroundStyle(primary ? Color(uiColor: .systemBackground) : Color.primary)
                    .background(.primary.opacity(primary ? 1 : 0.09), in: Circle())
                Text(name).font(.caption.weight(.medium)).multilineTextAlignment(.center)
            }.frame(maxWidth: .infinity).contentShape(Rectangle())
        }.accessibilityIdentifier(id).buttonStyle(.plain)
    }

    private func save(_ image: UIImage) async {
        defer { saving = false }
        let access = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard access == .authorized || access == .limited else {
            failure = "Allow WorldNiche to add photos in Settings, or use Share to save a file."
            return
        }
        do {
            guard let bytes = image.pngData() else { throw CocoaError(.fileWriteUnknown) }
            // PhotoKit runs this block on its own queue. Pass it only the finished print.
            try await PHPhotoLibrary.shared().performChanges { @Sendable in
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: bytes, options: nil)
            }
            notice = "Saved to Photos"
        } catch { failure = "Couldn’t save to Photos. Try Share to save a file." }
    }

    private func message() {
        guard MFMessageComposeViewController.canSendText() else {
            failure = "Messages isn’t available on this device. Try Share or Copy."
            return
        }
        let controller = MFMessageComposeViewController()
        if let url { controller.body = url.absoluteString }
        else {
            guard MFMessageComposeViewController.canSendAttachments(),
                  MFMessageComposeViewController.isSupportedAttachmentUTI(UTType.png.identifier),
                  let data = image?.pngData(),
                  controller.addAttachmentData(data, typeIdentifier: UTType.png.identifier, filename: "WorldNiche.png") else {
                failure = "Messages can’t attach this image. Try Share or Copy."
                return
            }
        }
        composer = controller
    }
}

private struct MessageSheet: UIViewControllerRepresentable {
    let controller: MFMessageComposeViewController
    let finish: (MessageComposeResult) -> Void
    func makeCoordinator() -> Delegate { Delegate(finish: finish) }
    func makeUIViewController(context: Context) -> MFMessageComposeViewController {
        controller.messageComposeDelegate = context.coordinator
        return controller
    }
    func updateUIViewController(_ controller: MFMessageComposeViewController, context: Context) {}
    final class Delegate: NSObject, MFMessageComposeViewControllerDelegate {
        let finish: (MessageComposeResult) -> Void
        init(finish: @escaping (MessageComposeResult) -> Void) { self.finish = finish }
        func messageComposeViewController(_ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) {
            finish(result)
        }
    }
}

private struct CardActivitySheet: UIViewControllerRepresentable {
    let title: String
    let image: UIImage
    let url: URL?
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let item = StudioActivityItem(url: url, title: title, image: image)
        return UIActivityViewController(activityItems: [item], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private final class StudioActivityItem: NSObject, UIActivityItemSource {
    let payload: Any
    let metadata = LPLinkMetadata()
    init(url: URL?, title: String, image: UIImage) {
        if let url { payload = url } else { payload = image }
        super.init()
        metadata.originalURL = url
        metadata.url = url
        metadata.title = title
        metadata.imageProvider = NSItemProvider(object: image)
        metadata.iconProvider = NSItemProvider(object: image.preparingThumbnail(of: CGSize(width: 256, height: 256)) ?? image)
    }
    func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any { payload }
    func activityViewController(_ activityViewController: UIActivityViewController,
                                itemForActivityType activityType: UIActivity.ActivityType?) -> Any? { payload }
    func activityViewControllerLinkMetadata(_ activityViewController: UIActivityViewController) -> LPLinkMetadata? { metadata }
}
