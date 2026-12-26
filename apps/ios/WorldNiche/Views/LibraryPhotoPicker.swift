import PhotosUI
import SwiftUI

/// Choose photos for a visit without leaving the app's own look. Photos from
/// the trip come first. The library is read only after the person taps to add.
struct LibraryPhotoPicker: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let trip: TripPhotoSearch
    let limit: Int
    /// Kept by whoever opens the picker, because unfolding the phone replaces it.
    @Binding var chosen: [String]
    /// Receives one prepared photo at a time. False means it could not be kept.
    let accept: (Data) -> Bool

    @State private var library = PhotoLibraries.make()
    @State private var access = PhotoCountryAccess.undecided
    @State private var tripPhotos = PhotoShelf.empty
    @State private var allPhotos = PhotoShelf.empty
    @State private var search: Task<Void, Never>?
    /// The photos being added. They stay marked while each one leaves the selection.
    @State private var batch: [String] = []
    @State private var work: Task<Void, Never>?
    /// Accepted photos stay with the visit across retries in this picker.
    @State private var added = 0
    @State private var total = 0
    @State private var progress = 0.0
    @State private var failed = 0
    @State private var systemItems: [PhotosPickerItem] = []
    @State private var anchor = UIView()
    @State private var isFull = false
    /// Chosen photos that left the library before they were added.
    @State private var gone = 0

    private var isAdding: Bool { work != nil }
    private var marked: [String] { isAdding ? batch : chosen }

    var body: some View {
        NavigationStack {
            Group {
                switch access {
                case .undecided:
                    ScrollView {
                        PaperNotice(symbol: "photo.on.rectangle", title: "Choose photos for this visit",
                                    detail: "Allow access to the photos you want to browse. Only the ones you add become part of the visit.")
                            .editorialCard().padding(20).frame(maxWidth: 490)
                    }
                    .defaultScrollAnchor(.center, for: .alignment)
                case .full, .limited: grid
                case .denied, .restricted: unavailable
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.paper)
            .foregroundStyle(Palette.pine)
            .navigationTitle(limit == 1 ? "Choose a photo" : "Add photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        work?.cancel()
                        dismiss()
                    } label: {
                        if isAdding {
                            Text("Stop").accessibilityLabel("Stop adding photos")
                                .accessibilityHint(retentionMessage)
                        } else if added > 0 {
                            Text("Done")
                        } else {
                            Label("Cancel", systemImage: "xmark")
                        }
                    }
                    .accessibilityIdentifier("closePhotoPicker")
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if isAdding || access == .full || access == .limited {
                    VStack(spacing: 8) {
                        if isAdding { addingStatus } else { confirmation }
                    }
                    .frame(maxWidth: 490).padding(.horizontal, 20).padding(.vertical, 10)
                    .frame(maxWidth: .infinity).background(.regularMaterial)
                }
            }
            .background(PresenterAnchor(view: anchor).frame(width: 1, height: 1).allowsHitTesting(false))
        }
        .interactiveDismissDisabled(isAdding)
        .task {
            // Changes tend to arrive in bursts, such as while iCloud catches up.
            library.changed = { load(after: .milliseconds(350)) }
            access = await library.requestAccess()
            load()
        }
        .onChange(of: phase) {
            // Access may have changed in Settings.
            guard phase == .active, access != .undecided, library.access != access else { return }
            access = library.access
            load()
        }
        .onChange(of: social.travel.workspaceID) { dismiss() }
        .onDisappear {
            work?.cancel()
            search?.cancel()
            library.changed = nil
        }
        .sensoryFeedback(.selection, trigger: marked)
        .privacySensitive()
    }

    private func load(after pause: Duration = .zero) {
        access = library.access
        allPhotos = library.load()
        dropMissing()
        search?.cancel()
        search = Task {
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled else { return }
            let found = await library.photos(for: trip)
            guard !Task.isCancelled else { return }
            tripPhotos = found
            search = nil
        }
    }

    /// A chosen photo can be deleted, or taken away in Settings, while the grid is open.
    private func dropMissing() {
        guard !chosen.isEmpty, !isAdding else { return }
        let available = library.available(chosen)
        let missing = chosen.count { !available.contains($0) }
        guard missing > 0 else { return }
        chosen.removeAll { !available.contains($0) }
        gone = missing
        AccessibilityNotification.Announcement(goneMessage).post()
    }

    private var goneMessage: String {
        gone == 1 ? "One photo is no longer in your library." : "\(gone) photos are no longer in your library."
    }

    // MARK: Grid

    private var grid: some View {
        GeometryReader { bounds in
            let target: CGFloat = type.isAccessibilitySize ? 170 : 126
            let columns = max(type.isAccessibilitySize ? 2 : 3, Int(bounds.size.width / target))
            let side = max(0, bounds.size.width - CGFloat(columns - 1) * 2) / CGFloat(columns)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if access == .limited { limitedNotice }
                    if allPhotos.count == 0 {
                        ContentUnavailableView("No photos here yet", systemImage: "photo",
                                               description: Text(access == .limited ? "Choose which photos to show." : "Photos you take will appear here."))
                            .padding(.top, 60)
                    }
                    if allPhotos.count > 0, tripPhotos.count > 0 || search != nil {
                        heading(trip.isCertain ? "From this trip" : "May be from this trip")
                        if tripPhotos.count > 0 {
                            cells(tripPhotos, columns: columns, side: side, section: "trip")
                        } else {
                            ProgressView().frame(maxWidth: .infinity).frame(height: side)
                                .accessibilityLabel("Finding photos from this trip")
                        }
                        heading("All photos").padding(.top, 14)
                    }
                    cells(allPhotos, columns: columns, side: side, section: "all")
                }
                .padding(.bottom, 12)
            }
            .disabled(isAdding)
        }
        .accessibilityIdentifier("photoGrid")
    }

    private func heading(_ title: String) -> some View {
        Text(title).scaledFont(size: 21, design: .serif)
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 10)
            .accessibilityAddTraits(.isHeader)
    }

    private var limitedNotice: some View {
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Text("Only the photos you allowed are here.").font(.footnote).foregroundStyle(Palette.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Choose more") {
                guard var presenter = anchor.window?.rootViewController else { return }
                while let presented = presenter.presentedViewController { presenter = presented }
                Task {
                    await library.chooseMore(from: presenter)
                    load()
                }
            }
            .font(.footnote.weight(.semibold)).frame(minHeight: 44)
            .accessibilityIdentifier("chooseMorePhotos")
        }
        .padding(.horizontal, 16)
    }

    private func cells(_ shelf: PhotoShelf, columns: Int, side: CGFloat, section: String) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(side), spacing: 2), count: columns), spacing: 2) {
            ForEach(0..<shelf.count, id: \.self) { index in
                let id = shelf.id(index)
                let position = marked.firstIndex(of: id)
                Button {
                    toggle(id)
                } label: {
                    LibraryPhotoCell(id: id, side: side, position: position.map { $0 + 1 }, numbered: limit > 1, library: library)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(shelf.date(index).map { "Photo, \($0.formatted(date: .long, time: .shortened))" } ?? "Photo")
                .accessibilityValue(position.map { limit > 1 ? "Selected, number \($0 + 1)" : "Selected" } ?? "")
                .accessibilityAddTraits(position == nil ? [] : .isSelected)
                .accessibilityIdentifier("photo_\(section)_\(index)")
                .onAppear {
                    // Have the next rows ready before they scroll in.
                    guard index % (columns * 4) == 0 else { return }
                    library.prepare((index..<min(shelf.count, index + columns * 10)).map(shelf.id), side: side)
                }
            }
        }
    }

    private func toggle(_ id: String) {
        failed = 0
        gone = 0
        isFull = false
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
            if let index = chosen.firstIndex(of: id) { chosen.remove(at: index) }
            else if limit == 1 { chosen = [id] }
            else if chosen.count < limit { chosen.append(id) }
            else { isFull = true }
        }
    }

    // MARK: Adding

    private let retentionMessage = "If you stop, photos already added stay with this visit."

    private var addingStatus: some View {
        let processed = added + failed
        return VStack(spacing: 8) {
            Text(total == 1 ? "Adding photo…" : "Adding photo \(min(total, processed + 1)) of \(total)")
                .font(.headline)
            ProgressView(value: min(Double(total), Double(processed) + progress), total: Double(total))
                .tint(Palette.clay).accessibilityHidden(true)
            if total > 1 {
                Text("\(added) added · \(failed) failed").font(.subheadline.weight(.medium))
                Text(retentionMessage).font(.footnote).foregroundStyle(Palette.muted)
            }
        }
        .monospacedDigit()
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private var failureMessage: String {
        "\(added) added to this visit. \(failed) failed. Check your connection and storage, then try again."
    }

    private var failureNotice: some View {
        Text(failureMessage).font(.footnote).foregroundStyle(Palette.clay).multilineTextAlignment(.center)
            .accessibilityIdentifier("photoPickerFailure")
    }

    @ViewBuilder private var confirmation: some View {
        if failed > 0 {
            failureNotice
        } else if gone > 0 {
            Text(goneMessage).font(.footnote).foregroundStyle(Palette.clay).multilineTextAlignment(.center)
                .accessibilityIdentifier("photoPickerGone")
        } else if isFull {
            Text(limit < TravelPhotoStore.limit ? "This visit has room for \(limit) more." : "A visit holds \(TravelPhotoStore.limit) photos.")
                .font(.footnote).foregroundStyle(Palette.muted)
        }
        Button.haptic { add() } label: {
            Text(title).contentTransition(.numericText())
                .font(.headline).foregroundStyle(chosen.isEmpty ? Palette.muted : .white)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(chosen.isEmpty ? Palette.line : Palette.forest, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(chosen.isEmpty)
        .accessibilityIdentifier("confirmPhotos")
    }

    private var title: String {
        if failed > 0, !chosen.isEmpty { return "Try again" }
        if limit == 1 { return "Use this photo" }
        return chosen.isEmpty ? "Choose up to \(limit)" : chosen.count == 1 ? "Add 1 photo" : "Add \(chosen.count) photos"
    }

    private func add() {
        gone = 0
        dropMissing()
        guard gone == 0 else { return }
        batch = chosen
        run(chosen) { id in try await library.original(id) { progress = $0 } }
    }

    /// Each added photo leaves the selection right away, so trying again or unfolding the phone never adds one twice.
    private func run<Item: Hashable>(_ items: [Item], load: @escaping @MainActor (Item) async throws -> Data) {
        guard work == nil, !items.isEmpty else { return }
        let workspace = social.travel.workspaceID
        total = added + items.count
        failed = 0
        progress = 0
        work = Task {
            for item in items {
                guard !Task.isCancelled else { return }
                progress = 0
                do {
                    let photo = try await TravelPhotoStore.sanitized(try await load(item))
                    guard !Task.isCancelled, workspace == social.travel.workspaceID,
                          social.activeOwner == social.travel.owner else { return }
                    guard accept(photo) else { throw CocoaError(.fileWriteUnknown) }
                    added += 1
                    if let id = item as? String { chosen.removeAll { $0 == id } }
                } catch {
                    if Task.isCancelled { return }
                    failed += 1
                }
            }
            // On success the page closes as it stands, still showing what was added.
            if failed == 0 { return dismiss() }
            work = nil
            AccessibilityNotification.Announcement(failureMessage).post()
        }
    }

    // MARK: Without access

    private var unavailable: some View {
        ScrollView {
            VStack(spacing: 14) {
                Text("Photos access is off").scaledFont(size: 28, design: .serif)
                    .accessibilityAddTraits(.isHeader)
                Text(access == .restricted
                     ? "This device doesn’t allow apps to open your library."
                     : "Allow it in Settings to choose from your library here. WorldNiche keeps only the photos you add.")
                    .foregroundStyle(Palette.muted)
                if access == .denied {
                    Button.haptic("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .font(.headline).buttonStyle(.borderedProminent).tint(Palette.forest).foregroundStyle(.white)
                    .controlSize(.large).padding(.top, 6)
                    .accessibilityIdentifier("openPhotoSettings")
                }
                PhotosPicker(selection: $systemItems, maxSelectionCount: limit, selectionBehavior: .ordered,
                             matching: .images, preferredItemEncoding: .current) {
                    Text("Pick without allowing access").underline()
                }
                .font(.subheadline).frame(minHeight: 44)
                .accessibilityIdentifier("systemPhotoPicker")
                if failed > 0, !isAdding { failureNotice }
            }
            .disabled(isAdding)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 380)
            .padding(28)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center)
        .onChange(of: systemItems) { _, items in
            guard !items.isEmpty else { return }
            systemItems = []
            run(items) { item in
                guard let data = try await item.loadTransferable(type: Data.self) else { throw CocoaError(.fileReadCorruptFile) }
                return data
            }
        }
    }
}

private struct LibraryPhotoCell: View {
    let id: String
    let side: CGFloat
    let position: Int?
    let numbered: Bool
    let library: any PhotoLibrarySource
    @State private var image: UIImage?
    @State private var request: PhotoRequestToken?

    var body: some View {
        Rectangle().fill(Palette.line)
            .overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } }
            .frame(width: side, height: side)
            .clipped()
            .overlay { if position != nil { Color.black.opacity(0.22) } }
            .overlay(alignment: .topTrailing) {
                ZStack {
                    Circle().fill(position == nil ? .black.opacity(0.18) : Palette.clayFill)
                    Circle().strokeBorder(.white, lineWidth: 1.5)
                    if let position {
                        if numbered { Text(String(position)).font(.system(size: 14, weight: .bold)).monospacedDigit() }
                        else { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)) }
                    }
                }
                .foregroundStyle(.white)
                .frame(width: 27, height: 27)
                .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                .padding(7)
            }
            .overlay { if position != nil { Rectangle().strokeBorder(Palette.clayFill, lineWidth: 3) } }
            .contentShape(.rect)
            .onAppear {
                guard image == nil else { return }
                request = library.thumbnail(id, side: side) { image = $0 }
            }
            .onDisappear { request?.cancel() }
            .onChange(of: id) { _, next in
                request?.cancel()
                image = nil
                request = library.thumbnail(next, side: side) { image = $0 }
            }
    }
}

private struct PresenterAnchor: UIViewRepresentable {
    let view: UIView
    func makeUIView(context: Context) -> UIView { view }
    func updateUIView(_ view: UIView, context: Context) {}
}
