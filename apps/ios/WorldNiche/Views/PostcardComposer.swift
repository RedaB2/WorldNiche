import SwiftUI

/// The share target receives a single newly rendered card. It has no reference to
/// a visit, any original asset, a friend's identity, or the private journal.
private struct PostcardArtwork: View {
    let country: Country
    let photos: [UIImage]
    let greeting: String
    let date: String?
    private let ink = Palette.forest
    private let paper = Color(red: 1, green: 0.977, blue: 0.91)

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image("AppLogo").renderingMode(.template).resizable().scaledToFit().frame(width: 38, height: 38)
                Text("WorldNiche").font(.system(size: 21, design: .serif))
                Spacer()
                Text(date ?? "POSTCARD").font(.system(size: 13, weight: .medium, design: .monospaced)).tracking(1)
            }.foregroundStyle(ink)
            Group {
                if photos.isEmpty {
                    PassportMap(countries: [country]).padding(12).frame(height: 210).background(ink)
                } else {
                    HStack(spacing: 5) {
                        picture(photos[0], width: photos.count == 1 ? 364 : 229, height: 246)
                        if photos.count > 1 {
                            VStack(spacing: 6) {
                                ForEach(1..<photos.count, id: \.self) { i in
                                    picture(photos[i], width: 130, height: photos.count == 2 ? 246 : 120)
                                }
                            }
                        }
                    }
                }
            }.clipShape(RoundedRectangle(cornerRadius: 5))
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("A LITTLE OF").font(.system(size: 11, weight: .semibold, design: .monospaced)).tracking(2)
                        .foregroundStyle(Color(red: 0.655, green: 0.30, blue: 0.175))
                    Text(country.name).font(.system(size: 36, design: .serif)).tracking(-1)
                }
                Spacer()
                VStack(spacing: 2) {
                    Text(country.flag).font(.system(size: 28))
                    Text(country.id).font(.system(size: 12, design: .monospaced)).tracking(2)
                }.frame(width: 65, height: 65)
                    .overlay(Circle().stroke(Color(red: 0.655, green: 0.30, blue: 0.175), style: StrokeStyle(lineWidth: 1.5, dash: [3, 2])))
                    .rotationEffect(.degrees(12))
            }
            if !greeting.isEmpty {
                Text(verbatim: greeting).font(.system(size: 20, design: .serif)).italic()
                    .fixedSize(horizontal: false, vertical: true).lineSpacing(3)
            }
        }.foregroundStyle(ink).padding(18).frame(width: 400).background(paper)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color(red: 0.655, green: 0.30, blue: 0.175)).frame(height: 5)
            }
            .environment(\.colorScheme, .light)
    }

    private func picture(_ image: UIImage, width: CGFloat, height: CGFloat) -> some View {
        Image(uiImage: image).resizable().scaledToFill().frame(width: width, height: height).clipped()
    }
}

struct PostcardComposer: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    let visit: TravelVisit
    let country: Country
    @State private var selected: [UUID] = []
    @State private var message = ""
    @State private var includeDate = false
    @State private var card: UIImage?
    @State private var presenting = false
    @State private var renderFailed = false
    @State private var needsUpdate = false
    private var photos: TravelPhotoStore { social.travel.photos }

    var body: some View {
        let available = photos.items(for: visit.id)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let card {
                        Image(uiImage: card).resizable().scaledToFit()
                            .accessibilityLabel("Postcard from \(country.name), \(selected.count) \(selected.count == 1 ? "photo" : "photos"). \(message)")
                            .accessibilityIdentifier("postcardPreview")
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
                        Text("Only this image is shared. You can’t revoke copies sent outside WorldNiche.").font(.footnote).foregroundStyle(Palette.muted)
                    } else if renderFailed {
                        Text("Couldn’t prepare the postcard. Check the selected photos.").foregroundStyle(Palette.clay)
                    } else { ProgressView() }
                    if !available.isEmpty {
                        Text("Choose up to 3 photos").font(.headline)
                        ScrollView(.horizontal) {
                            HStack {
                                ForEach(Array(available.enumerated()), id: \.element.id) { index, photo in
                                    let number = selected.firstIndex(of: photo.id)
                                    Button {
                                        if let number { selected.remove(at: number) }
                                        else if selected.count < 3 { selected.append(photo.id) }
                                        render()
                                    } label: {
                                        VisitThumbnail(id: photo.id).frame(width: 80, height: 80)
                                            .clipShape(RoundedRectangle(cornerRadius: 12))
                                            .overlay(alignment: .topTrailing) {
                                                if let number {
                                                    Text("\(number + 1)").font(.footnote.bold()).foregroundStyle(.white)
                                                        .frame(width: 26, height: 26).background(Palette.forest, in: Circle()).padding(4)
                                                }
                                            }
                                    }
                                    .disabled(number == nil && selected.count == 3)
                                    .accessibilityLabel("Photo \(index + 1)")
                                    .accessibilityIdentifier("postcardPhoto\(index)")
                                    .accessibilityAddTraits(number == nil ? [] : .isSelected)
                                }
                            }
                        }
                    }
                    TextField("Write a greeting (optional)", text: $message, axis: .vertical)
                        .lineLimit(1...4).padding(14).background(Palette.card, in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityIdentifier("postcardGreeting")
                        .onChange(of: message) {
                            if message.count > 160 { message = String(message.prefix(160)) }
                            needsUpdate = true
                        }
                        .task(id: message) {
                            guard needsUpdate else { return }
                            do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
                            render()
                        }
                    if visit.year != nil {
                        Toggle("Include \(visit.travelDate)", isOn: $includeDate).onChange(of: includeDate) { render() }
                    }
                }.frame(maxWidth: 420).padding(20).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively).background(Palette.paper)
            .navigationTitle("Make a postcard").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }.accessibilityIdentifier("closePostcard")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Share", systemImage: "square.and.arrow.up") { presenting = true }
                        .disabled(card == nil || needsUpdate).accessibilityIdentifier("sharePostcardImage")
                }
            }
            .onAppear { render() }
            .onChange(of: social.travel.owner) { card = nil; dismiss() }
            .onChange(of: available) {
                selected = selected.filter { id in available.contains(where: { $0.id == id }) }
                render()
            }
            .sheet(isPresented: $presenting) {
                if let card { PostcardShareSheet(card: card) }
            }
        }
    }

    private func render() {
        needsUpdate = false
        let images = selected.compactMap { photos.data(for: $0).flatMap { UIImage(data: $0) } }
        guard images.count == selected.count else { renderFailed = true; card = nil; return }
        let renderer = ImageRenderer(content: PostcardArtwork(country: country, photos: images,
            greeting: message, date: includeDate ? visit.travelDate : nil))
        renderer.scale = 3
        card = renderer.uiImage
        renderFailed = card == nil
    }
}

private struct PostcardShareSheet: UIViewControllerRepresentable {
    let card: UIImage
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [card], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
