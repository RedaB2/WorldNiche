import PhotosUI
import SwiftUI

struct VisitPhotoStrip: View {
    @Environment(SocialStore.self) private var social
    let visit: TravelVisit
    let open: () -> Void

    var body: some View {
        let photos = social.travel.photos.items(for: visit.id)
        if let cover = photos.first {
            Button(action: open) {
                GeometryReader { proxy in
                    let side = photos.count == 1 ? CGFloat(0) : proxy.size.width * 0.32
                    HStack(spacing: 3) {
                        VisitThumbnail(id: cover.id)
                            .frame(width: proxy.size.width - (side > 0 ? side + 3 : 0), height: proxy.size.height)
                        if side > 0 {
                            VStack(spacing: 3) {
                                ForEach(photos.dropFirst().prefix(2)) { photo in
                                    VisitThumbnail(id: photo.id)
                                        .frame(width: side, height: photos.count > 2 ? (proxy.size.height - 3) / 2 : proxy.size.height)
                                        .overlay {
                                            if photos.count > 3 && photo.id == photos[2].id {
                                                Text("+\(photos.count - 3)").font(.headline).foregroundStyle(.white)
                                                    .padding(8).background(.black.opacity(0.5), in: Capsule())
                                            }
                                        }
                                }
                            }
                        }
                    }
                }.frame(height: 184).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel("View \(photos.count) photos")
                .accessibilityIdentifier("albumCover_\(visit.countryId)")
        }
    }
}

struct VisitThumbnail: View {
    @Environment(SocialStore.self) private var social
    let id: UUID
    @State private var thumbnail: UIImage?

    var body: some View {
        Rectangle().fill(Palette.line)
            .overlay {
                if let thumbnail { Image(uiImage: thumbnail).resizable().scaledToFill() }
                else { Image(systemName: "photo").foregroundStyle(Palette.muted) }
            }
            .clipped()
            .task(id: id) {
                thumbnail = nil
                if let data = await social.travel.photos.thumbnail(for: id), !Task.isCancelled {
                    thumbnail = UIImage(data: data)
                }
            }
    }
}

struct VisitPhotoPicker: View {
    @Environment(SocialStore.self) private var social
    @State private var items: [PhotosPickerItem] = []
    @State private var failure = false
    @Binding var loading: Bool
    let count: Int
    var title = "Add photos"
    let accept: (Data) -> Bool

    var body: some View {
        if count > 0 {
            let busy = loading
            PhotosPicker(selection: $items, maxSelectionCount: count, selectionBehavior: .ordered,
                         matching: .images, preferredItemEncoding: .current) {
                if busy { ProgressView("Preparing photos") }
                else { Label(title, systemImage: "photo.badge.plus") }
            }
            .accessibilityIdentifier(title == "Add photos" ? "addVisitPhotos" : "replaceVisitPhoto")
            .disabled(loading)
            .onChange(of: items) { _, selection in
                guard !selection.isEmpty, !loading else { return }
                let workspaceID = social.travel.workspaceID
                loading = true
                Task {
                    defer { loading = false; items = [] }
                    for item in selection {
                        do {
                            guard let original = try await item.loadTransferable(type: Data.self) else {
                                throw CocoaError(.fileReadCorruptFile)
                            }
                            let photo = try await TravelPhotoStore.sanitized(original)
                            guard workspaceID == social.travel.workspaceID,
                                  let owner = social.activeOwner, owner == social.travel.owner else { return }
                            if !accept(photo) { failure = true }
                        } catch { failure = true }
                    }
                }
            }
            .alert("Some photos couldn’t be added", isPresented: $failure) {
                Button("OK", role: .cancel) {}
            } message: { Text("Check the originals and available storage, then try again.") }
        }
    }
}

struct VisitAlbum: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    let visit: TravelVisit
    @State private var selection: UUID?
    @State private var loading = false
    @State private var removing: UUID?
    @State private var failed = false
    private var store: TravelPhotoStore { social.travel.photos }
    private var photos: [TravelPhoto] { store.items(for: visit.id) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let id = selection ?? photos.first?.id {
                        TabView(selection: Binding(get: { id }, set: { selection = $0 })) {
                            ForEach(photos) { item in
                                Group {
                                    if let data = store.data(for: item.id), let image = UIImage(data: data) {
                                        Image(uiImage: image).resizable().scaledToFit()
                                    } else { ContentUnavailableView("Photo unavailable", systemImage: "photo") }
                                }.tag(item.id).accessibilityLabel("Visit photo")
                            }
                        }.tabViewStyle(.page(indexDisplayMode: .never))
                            .frame(height: 300).background(Palette.forest, in: RoundedRectangle(cornerRadius: 18))
                            .clipShape(RoundedRectangle(cornerRadius: 18))
                        ScrollView(.horizontal) {
                            HStack {
                                ForEach(Array(photos.enumerated()), id: \.element.id) { index, photo in
                                    Button { selection = photo.id } label: {
                                        VisitThumbnail(id: photo.id).frame(width: 66, height: 66)
                                            .clipShape(RoundedRectangle(cornerRadius: 10))
                                            .padding(3)
                                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(photo.id == id ? Palette.clay : .clear, lineWidth: 2))
                                    }.accessibilityLabel("Photo \(index + 1) of \(photos.count)")
                                }
                            }
                        }
                        HStack {
                            VisitPhotoPicker(loading: $loading, count: 1, title: "Replace") { data in
                                let accepted = store.add(data, to: visit.id, replacing: id)
                                if accepted { selection = photos.last?.id }
                                return accepted
                            }.id(id)
                            Spacer()
                            Button("Rotate", systemImage: "rotate.right") {
                                loading = true
                                Task {
                                    defer { loading = false }
                                    if let result = await store.rotate(id) { selection = result }
                                    else { failed = true }
                                }
                            }.labelStyle(.iconOnly).accessibilityIdentifier("rotateVisitPhoto")
                            Button("Remove", systemImage: "trash", role: .destructive) { removing = id }
                                .accessibilityIdentifier("removeVisitPhoto")
                        }.buttonStyle(.bordered).disabled(loading)
                    } else {
                        ContentUnavailableView("Add visit photos", systemImage: "photo.on.rectangle.angled",
                            description: Text("Selected photos sync privately with this visit."))
                    }
                    VisitPhotoPicker(loading: $loading, count: TravelPhotoStore.limit - photos.count) { data in
                        let accepted = store.add(data, to: visit.id)
                        if accepted { selection = photos.last?.id }
                        return accepted
                    }.buttonStyle(.borderedProminent).tint(Palette.forest).foregroundStyle(.white).controlSize(.large)
                    Text(store.status ?? "\(photos.count) of \(TravelPhotoStore.limit) photos")
                        .font(.footnote).foregroundStyle(Palette.muted)
                }.padding(20)
            }
            .refreshable { await store.sync() }
            .background(Palette.paper).scrollDisabled(loading)
            .navigationTitle(CountryRepository.country(id: visit.countryId)?.name ?? "Photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() }.disabled(loading).accessibilityIdentifier("closeAlbum") }
            .interactiveDismissDisabled(loading)
            .onChange(of: photos) {
                if !photos.contains(where: { $0.id == selection }) { selection = photos.first?.id }
            }
            .alert("Remove this photo?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { id in
                Button("Remove photo", role: .destructive) { failed = !store.remove(id) }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Couldn’t update photo", isPresented: $failed) { Button("OK") {} }
        }
    }
}
