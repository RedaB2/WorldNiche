import SwiftUI

struct PostcardComposer: View {
    struct Draft {
        var selection: [(id: UUID, image: UIImage)] = []
        var greeting = ""
        var excerpt = ""
        var includeDate = false
    }

    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    let visit: TravelVisit
    let country: Country
    /// Kept by the country page, because unfolding the phone replaces this screen.
    @Binding var draft: Draft
    @State private var choosingExcerpt = false
    @State private var photoFailed = false

    private var photos: TravelPhotoStore { social.travel.photos }
    private var caption: String { [draft.greeting, draft.excerpt].filter { !$0.isEmpty }.joined(separator: "\n") }
    private var excerptLimit: Int { max(0, 160 - draft.greeting.count - (draft.greeting.isEmpty ? 0 : 1)) }

    var body: some View {
        let available = photos.items(for: visit.id)
        let current = social.travel.visits.first { $0.id == visit.id }
        LocalShareStudio(card: .postcard(country, draft.selection.map(\.image), draft.includeDate ? visit.travelDate : nil, caption)) {
            if !available.isEmpty { photoPicker(available) }
            VStack(alignment: .leading, spacing: 8) {
                TextField(type.isAccessibilitySize ? "Greeting" : "Write a greeting (optional)", text: $draft.greeting, axis: .vertical)
                    .lineLimit(1...4).padding(14).background(Palette.card, in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityLabel("Greeting, optional")
                    .accessibilityIdentifier("postcardGreeting")
                if !visit.memory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if !draft.excerpt.isEmpty {
                        Text(verbatim: draft.excerpt).font(.body.italic()).fixedSize(horizontal: false, vertical: true)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack { excerptButtons }.fixedSize(horizontal: true, vertical: false)
                        VStack(alignment: .leading) { excerptButtons }
                    }
                }
                if !caption.isEmpty {
                    Text("\(caption.count) of 160 characters")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(caption.count > 160 ? Palette.clay : Palette.muted)
                }
            }
            if visit.year != nil {
                Toggle("Include \(visit.travelDate)", isOn: $draft.includeDate)
                    .accessibilityIdentifier("postcardDate")
            }
            Text("Only this image leaves WorldNiche. You can’t revoke copies once shared.")
                .font(.footnote).foregroundStyle(Palette.muted)
        }
        // A sheet over the full-screen studio dismisses itself on iOS 27.2.
        .fullScreenCover(isPresented: $choosingExcerpt) {
            JournalExcerptPicker(memory: visit.memory, limit: excerptLimit) { draft.excerpt = $0 }
        }
        .onChange(of: social.travel.workspaceID) { dismiss() }
        .onChange(of: current) { dismiss() }
        .onChange(of: available) {
            draft.selection.removeAll { item in !available.contains { $0.id == item.id } }
        }
        .alert("Couldn’t load this photo", isPresented: $photoFailed) {
            Button("OK", role: .cancel) {}
        } message: { Text("Check the visit album or try another photo.") }
    }

    @ViewBuilder private var excerptButtons: some View {
        Button.haptic(draft.excerpt.isEmpty ? "Choose a journal excerpt" : "Change excerpt", systemImage: "text.quote") {
            choosingExcerpt = true
        }.disabled(excerptLimit == 0).frame(minHeight: 44).accessibilityIdentifier("chooseExcerpt")
        if !draft.excerpt.isEmpty {
            Button.haptic("Remove", systemImage: "xmark.circle") { draft.excerpt = "" }
                .frame(minHeight: 44).accessibilityLabel("Remove excerpt").accessibilityIdentifier("removeExcerpt")
        }
    }

    private func photoPicker(_ available: [TravelPhoto]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Choose up to 3 photos").font(.headline)
            ScrollView(.horizontal) {
                HStack {
                    ForEach(Array(available.enumerated()), id: \.element.id) { index, photo in
                        let number = draft.selection.firstIndex { $0.id == photo.id }
                        Button.haptic {
                            if let number { draft.selection.remove(at: number) }
                            else if draft.selection.count < 3 {
                                guard let data = photos.data(for: photo.id), let image = UIImage(data: data) else {
                                    photoFailed = true
                                    return
                                }
                                draft.selection.append((photo.id, image))
                            }
                        } label: {
                            VisitThumbnail(id: photo.id).frame(width: 74, height: 74)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay(alignment: .topTrailing) {
                                    if let number {
                                        Text("\(number + 1)").font(.footnote.bold()).foregroundStyle(.white)
                                            .frame(minWidth: 26, minHeight: 26).background(Palette.forest, in: Circle()).padding(4)
                                    }
                                }
                        }
                        .disabled(number == nil && draft.selection.count == 3)
                        .accessibilityLabel("Photo \(index + 1)")
                        .accessibilityIdentifier("postcardPhoto\(index)")
                        .accessibilityAddTraits(number == nil ? [] : .isSelected)
                    }
                }
            }
        }
    }
}
