import SwiftUI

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

/// Whether the picker is open, and what is chosen in it.
struct PhotoChoice {
    var isOpen = false
    var chosen: [String] = []
}

/// Opens the photo picker for one visit.
struct AddPhotosButton: View {
    @Environment(SocialStore.self) private var social
    let visit: TravelVisit
    let limit: Int
    var title: LocalizedStringKey = "Add photos"
    var identifier = "addVisitPhotos"
    @Binding var choice: PhotoChoice
    let accept: (Data) -> Bool

    var body: some View {
        if limit > 0 {
            Button.haptic(title, systemImage: "photo.badge.plus") { choice = PhotoChoice(isOpen: true) }
                .accessibilityIdentifier(identifier)
                .sheet(isPresented: $choice.isOpen) {
                    LibraryPhotoPicker(trip: TripPhotoSearch(visit, among: social.travel.visits), limit: limit,
                                       chosen: $choice.chosen, accept: accept)
                }
        }
    }
}

/// A full photo, decoded away from the main thread.
struct VisitPhotoImage: View {
    @Environment(SocialStore.self) private var social
    let id: UUID
    var fills = true
    @State private var image: UIImage?
    @State private var missing = false

    var body: some View {
        ZStack {
            Rectangle().fill(Palette.line)
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: fills ? .fill : .fit)
            } else if missing {
                Image(systemName: "photo").font(.title).foregroundStyle(Palette.muted)
            }
        }
        .task(id: id) {
            image = nil
            missing = false
            guard let data = social.travel.photos.data(for: id) else { missing = true; return }
            let decoded = await UIImage(data: data)?.byPreparingForDisplay()
            guard !Task.isCancelled else { return }
            image = decoded
            missing = decoded == nil
        }
    }
}

struct VisitAlbum: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    let visit: TravelVisit
    @Binding var choice: PhotoChoice
    @State private var replacement = PhotoChoice()
    @State private var selection: UUID?
    @State private var loading = false
    @State private var removing: UUID?
    @State private var failed = false

    init(visit: TravelVisit, opening photo: UUID? = nil, choice: Binding<PhotoChoice>) {
        self.visit = visit
        _choice = choice
        _selection = State(initialValue: photo)
    }

    private var store: TravelPhotoStore { social.travel.photos }
    private var photos: [TravelPhoto] { store.items(for: visit.id) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let id = selection ?? photos.first?.id {
                        TabView(selection: Binding(get: { id }, set: { selection = $0 })) {
                            ForEach(photos) { item in
                                VisitPhotoImage(id: item.id, fills: false)
                                    .tag(item.id).accessibilityElement().accessibilityLabel("Visit photo")
                                    .accessibilityAddTraits(.isImage)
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
                            AddPhotosButton(visit: visit, limit: 1, title: "Replace", identifier: "replaceVisitPhoto",
                                            choice: $replacement) { data in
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
                    AddPhotosButton(visit: visit, limit: TravelPhotoStore.limit - photos.count, choice: $choice) { data in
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
