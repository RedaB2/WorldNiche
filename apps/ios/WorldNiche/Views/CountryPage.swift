import SwiftUI

/// Everything about one country the person has been to. Journal shows it below
/// or beside the strings, Passport as a sheet. Stars and rank always cover
/// every visit, whatever year Passport is showing.
struct CountryPage: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let country: Country
    /// The year Passport is filtered to. It only adds a way to delete that year.
    var year: Int?
    /// Beside the strings instead of over them.
    var isPane = false
    var rated: (String) -> Void = { _ in }
    @Bindable var work: Work
    let close: () -> Void

    /// What is open over the page. Whoever shows the page keeps it, because folding
    /// or unfolding the phone replaces every sheet and the page inside it.
    @MainActor @Observable final class Work {
        fileprivate var sheet: Sheet?
        fileprivate var postcard: TravelVisit?
        fileprivate var card = PostcardComposer.Draft()
        fileprivate var chosen: [String] = []
        fileprivate var albumChoice = PhotoChoice()
        var isOpen: Bool { sheet != nil || postcard != nil }
        func clear() {
            sheet = nil
            postcard = nil
        }
        fileprivate func addPhotos(to visit: TravelVisit) {
            chosen = []
            sheet = .photos(visit)
        }
        fileprivate func openAlbum(of visit: TravelVisit, at photo: UUID) {
            albumChoice = PhotoChoice()
            sheet = .album(visit, photo)
        }
        fileprivate func makePostcard(of visit: TravelVisit) {
            card = PostcardComposer.Draft()
            postcard = visit
        }
    }

    fileprivate enum Sheet: Identifiable {
        case edit(TravelVisit), log, album(TravelVisit, UUID?), photos(TravelVisit), friend(TravelVisit)
        var id: String {
            switch self {
            case .edit(let visit): "edit-\(visit.id)"
            case .log: "log"
            case .album(let visit, _): "album-\(visit.id)"
            case .photos(let visit): "photos-\(visit.id)"
            case .friend(let visit): "friend-\(visit.id)"
            }
        }
    }
    @State private var removal: TravelStore.Removal?
    @State private var problem: String?
    /// Shown until the first stars, and then until this page closes.
    @State private var showsNote = false
    @State private var cover: UUID?
    /// Added while the picker covered the page. They land once it is gone.
    @State private var arriving: Set<UUID> = []
    @State private var arrivals = 0

    private var travel: TravelStore { social.travel }
    private var place: JournalCountry? { travel.countries.first { $0.id == country.id } }

    var body: some View {
        // Read the margins from outside the page. Reading them inside, where the page changes them, never settles.
        GeometryReader { bounds in page(bounds.safeAreaInsets) }
    }

    private func page(_ insets: EdgeInsets) -> some View {
        let visits = place?.visits ?? []
        let photos = visits.flatMap { visit in travel.photos.items(for: visit.id) }
        return ScrollView {
            VStack(spacing: 0) {
                cover(photos, visits: visits, top: insets.top)
                VStack(spacing: 0) {
                    Text(country.name)
                        .scaledFont(size: 34, design: .serif).tracking(-0.8)
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("countryPageName")
                    rating
                    LazyVStack(spacing: 0) {
                        ForEach(visits) { visit in
                            row(visit, alone: visits.count == 1)
                        }
                    }
                    .padding(.top, 14)
                    Button.haptic("Log another visit", systemImage: "plus") { work.sheet = .log }
                        .font(.subheadline.weight(.semibold)).buttonStyle(.bordered).buttonBorderShape(.capsule)
                        .controlSize(.large).padding(.top, 22)
                        .accessibilityIdentifier("logAnotherVisit")
                }
                .padding(.horizontal, isPane ? 32 : 24).padding(.top, 16).padding(.bottom, 36)
                .frame(maxWidth: 620)
                .padding(.horizontal, isPane ? 0 : max(insets.leading, insets.trailing))
            }
            .frame(maxWidth: .infinity)
        }
        .ignoresSafeArea(edges: isPane ? .top : [.top, .horizontal])
        // On a closed Duo the photos still reach both edges of the sheet. Held upright, ignoring the margin alone stops 8 points short.
        .padding(.leading, isPane ? 0 : -insets.leading).padding(.trailing, isPane ? 0 : -insets.trailing)
        .scrollIndicators(.hidden)
        .background(Palette.paper)
        .foregroundStyle(Palette.pine)
        .overlay(alignment: .top) { controls(visits, insets) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("countryPage")
        .accessibilityAction(.escape, close)
        .confirmVisitRemoval($removal)
        .onAppear { if !travel.hasSharedStars { showsNote = true } }
        .sheet(item: $work.sheet, onDismiss: land) { sheet in
            switch sheet {
            case .edit(let visit): VisitEditor(editing: visit)
            case .log: VisitEditor(country: country)
            case .album(let visit, let photo): VisitAlbum(visit: visit, opening: photo, choice: $work.albumChoice)
            case .friend(let visit): ShareWithFriendsView(visit: visit)
            case .photos(let visit):
                LibraryPhotoPicker(trip: visit.photoDates, tripTitle: "From this trip",
                                   limit: TravelPhotoStore.limit - travel.photos.items(for: visit.id).count, chosen: $work.chosen) { data in
                    let before = Set(travel.photos.items(for: visit.id).map(\.id))
                    guard travel.photos.add(data, to: visit.id) else { return false }
                    arriving.formUnion(travel.photos.items(for: visit.id).map(\.id).filter { !before.contains($0) })
                    return true
                }
            }
        }
        .fullScreenCover(item: $work.postcard) { PostcardComposer(visit: $0, country: country, draft: $work.card) }
        .sensoryFeedback(.impact(weight: .light), trigger: arrivals)
        .task(id: travel.starsSent) { await social.refreshCountryRatings() }
        .onChange(of: country.id) {
            problem = nil
            cover = nil
            arriving = []
        }
        .onChange(of: visits.isEmpty) { if visits.isEmpty { close() } }
    }

    // MARK: Top

    @ViewBuilder private func cover(_ photos: [TravelPhoto], visits: [TravelVisit], top: CGFloat) -> some View {
        // On iPad the tab bar floats over the photos. Leave the frames clear of it.
        let height: CGFloat = isPane ? 318 + max(0, top - 50) : 236
        ZStack {
            if photos.isEmpty {
                if let visit = visits.first {
                    Button.haptic { work.addPhotos(to: visit) } label: {
                        EmptyAlbum(title: visits.count > 1 ? "Add photos to \(visit.city.isEmpty ? visit.travelDate : visit.city)" : "Add photos",
                                   top: isPane && top > 50 ? top + 74 : 0)
                    }
                        .buttonStyle(.plain)
                        .accessibilityLabel(visits.count > 1 ? "Add photos to your latest visit, \(visit.city.isEmpty ? visit.travelDate : visit.city)" : "Add photos")
                        .accessibilityIdentifier("addCountryPhotos")
                }
            } else {
                TabView(selection: Binding(get: { cover ?? photos.first?.id }, set: { cover = $0 })) {
                    ForEach(photos) { photo in
                        Button {
                            if let visit = visits.first(where: { $0.id == photo.visitID }) { work.openAlbum(of: visit, at: photo.id) }
                        } label: {
                            VisitPhotoImage(id: photo.id).frame(height: height).frame(maxWidth: .infinity).clipped()
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .tag(Optional(photo.id))
                        .accessibilityLabel("Photo of \(country.name)")
                        .accessibilityHint("Opens the album")
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: photos.count > 1 ? .automatic : .never))
                .accessibilityIdentifier("countryPhotos")
                .transition(reduceMotion ? .opacity : .scale(scale: 1.12).combined(with: .opacity))
            }
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .clipped()
    }

    private func controls(_ visits: [TravelVisit], _ insets: EdgeInsets) -> some View {
        // A closed Duo on its side keeps room at one edge only. Match it at the other so the page stays centered.
        let extra = isPane ? 0 : insets.trailing - insets.leading
        return HStack {
            if !isPane {
                Button(action: close) { Label("Close", systemImage: "xmark").labelStyle(.iconOnly).frame(width: 20, height: 20) }
                    .accessibilityIdentifier("closeCountryPage")
            }
            Spacer()
            Menu {
                if let year {
                    let dated = visits.filter { $0.year == year }.count
                    if dated > 0, dated < visits.count {
                        Button("Delete \(String(year)) \(dated == 1 ? "visit" : "visits")", systemImage: "trash", role: .destructive) {
                            removal = travel.removal(ofCountry: country.id, year: year)
                        }.accessibilityIdentifier("deleteYear")
                    }
                }
                Button(visits.count == 1 ? "Delete visit" : "Delete all \(visits.count) visits", systemImage: "trash", role: .destructive) {
                    removal = travel.removal(ofCountry: country.id)
                }.accessibilityIdentifier("deleteCountry")
            } label: {
                Label("More", systemImage: "ellipsis").labelStyle(.iconOnly).frame(width: 20, height: 20)
            }
            .menuIndicator(.hidden)
            .accessibilityIdentifier("countryMenu")
        }
        .font(.system(size: 15, weight: .semibold))
        .buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large)
        .padding(.horizontal, 14).padding(.top, 14)
        .padding(.leading, max(0, extra)).padding(.trailing, max(0, -extra))
    }

    @ViewBuilder private var rating: some View {
        CountryStars(stars: place?.stars) { value in
            switch travel.rate(country.id, stars: value) {
            case .saved:
                problem = nil
                rated(country.id)
            case .unchanged: problem = nil
            case .blocked(let reason):
                problem = reason
                AccessibilityNotification.Announcement(reason).post()
            }
        }
        .padding(.top, 6)
        if let problem {
            Text(problem).font(.footnote).foregroundStyle(Palette.clay).multilineTextAlignment(.center)
                .accessibilityIdentifier("starsProblem")
        }
        VStack(spacing: 3) {
            if let rank = place?.rank {
                Text("Your no. \(rank)").fontWeight(.semibold).foregroundStyle(Palette.pine)
                    .contentTransition(.numericText())
                    .accessibilityIdentifier("countryRank")
            }
            if let average = social.countryRatings[country.id] { CountryAverage(rating: average) }
            if social.sharesStars, showsNote {
                Text(CountryStars.note).font(.caption).padding(.top, 3)
                    .accessibilityIdentifier("starsNote")
            }
        }
        .font(.subheadline).foregroundStyle(Palette.muted).multilineTextAlignment(.center)
        .padding(.top, 2)
        .animation(reduceMotion ? nil : .snappy, value: place?.rank)
    }

    // MARK: Visits

    private func row(_ visit: TravelVisit, alone: Bool) -> some View {
        let photos = travel.photos.items(for: visit.id)
        let days = visit.durationDays.map { $0 == 1 ? "1 day" : "\($0) days" }
        let title = !visit.memory.isEmpty ? visit.memory : !visit.city.isEmpty ? visit.city : visit.travelDate
        let details = [visit.memory.isEmpty ? "" : visit.city, title == visit.travelDate ? "" : visit.travelDate, days ?? ""]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Button { work.sheet = .edit(visit) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).scaledFont(size: 17, design: .serif).lineLimit(6)
                        if !details.isEmpty { Text(details).scaledFont(size: 13).foregroundStyle(Palette.muted) }
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Edits this visit")
                .accessibilityAction(named: "Delete visit") { removal = travel.removal(of: visit) }
                .accessibilityIdentifier("editVisit_\(visit.countryId)")
                Menu {
                    Button("Make a postcard", systemImage: "photo.on.rectangle") { work.makePostcard(of: visit) }
                        .accessibilityIdentifier("makePostcard")
                    Button("Send to a friend", systemImage: "person.2") { work.sheet = .friend(visit) }
                        .accessibilityIdentifier("sendPostcard")
                } label: {
                    Label("Share this visit", systemImage: "square.and.arrow.up").labelStyle(.iconOnly)
                        .font(.system(size: 17)).foregroundStyle(Palette.muted)
                        .frame(width: 44, height: 44).contentShape(.rect)
                }
                .menuIndicator(.hidden)
                .accessibilityIdentifier("visitShare_\(visit.countryId)")
            }
            // One visit without photos already has the whole top of the page to add them.
            if !alone || !photos.isEmpty { strip(photos, of: visit) }
        }
        .padding(.top, 12).padding(.bottom, 14)
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
        .contextMenu {
            Button("Edit visit", systemImage: "pencil") { work.sheet = .edit(visit) }
            Button("Delete visit", systemImage: "trash", role: .destructive) { removal = travel.removal(of: visit) }
                .accessibilityIdentifier("deleteOne_\(visit.countryId)")
        }
    }

    private func strip(_ photos: [TravelPhoto], of visit: TravelVisit) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 62, maximum: 82), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(Array(photos.enumerated()), id: \.element.id) { index, photo in
                let waiting = arriving.contains(photo.id) && !reduceMotion
                Button { work.openAlbum(of: visit, at: photo.id) } label: {
                    Color.clear.aspectRatio(1, contentMode: .fit)
                        .overlay { VisitThumbnail(id: photo.id) }
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .scaleEffect(waiting ? 0.3 : 1)
                .rotationEffect(.degrees(waiting ? -16 : 0))
                .opacity(waiting ? 0 : 1)
                .accessibilityLabel("Photo \(index + 1) of \(photos.count)")
                .accessibilityIdentifier("visitPhoto_\(index)")
            }
            if photos.count < TravelPhotoStore.limit {
                Button.haptic { work.addPhotos(to: visit) } label: {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(Palette.muted.opacity(0.55), style: StrokeStyle(lineWidth: 1.2, dash: [4, 4]))
                        .aspectRatio(1, contentMode: .fit)
                        .overlay { Image(systemName: "plus").font(.system(size: 18, weight: .medium)).foregroundStyle(Palette.muted) }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add photos to this visit")
                .accessibilityIdentifier("addVisitPhotos")
            }
        }
    }

    /// Photos settle onto the page one after another when the picker closes.
    private func land() {
        guard !arriving.isEmpty else { return }
        let all = (place?.visits ?? []).flatMap { travel.photos.items(for: $0.id) }.map(\.id).filter(arriving.contains)
        if let first = all.first { withAnimation(reduceMotion ? nil : .smooth) { cover = first } }
        guard !reduceMotion else { arriving = []; return }
        for (index, id) in all.enumerated() {
            withAnimation(.spring(duration: 0.5, bounce: 0.42).delay(0.12 + Double(index) * 0.08)) { _ = arriving.remove(id) }
        }
        arriving.formIntersection(all)
        arrivals += 1
    }
}

/// Room for photos, waiting on a string. Never a made-up picture.
private struct EmptyAlbum: View {
    let title: String
    /// Lowest point the string may start from.
    let top: CGFloat
    var body: some View {
        GeometryReader { bounds in
            let width = bounds.size.width, y = max(top, bounds.size.height * 0.3)
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [Palette.pine.opacity(0.10), Palette.pine.opacity(0.04)], startPoint: .top, endPoint: .bottom)
                Path { path in
                    path.move(to: CGPoint(x: -8, y: y - 10))
                    path.addQuadCurve(to: CGPoint(x: width + 8, y: y - 16), control: CGPoint(x: width / 2, y: y + 26))
                }
                .stroke(Twine.onPaper, lineWidth: 2)
                ForEach(0..<3) { index in
                    let offset = CGFloat(index - 1)
                    let hung = y + (index == 1 ? 5 : 1)
                    ZStack(alignment: .top) {
                        RoundedRectangle(cornerRadius: 5)
                            .fill(Palette.card)
                            .overlay(RoundedRectangle(cornerRadius: 3)
                                .strokeBorder(Palette.muted.opacity(0.45), style: StrokeStyle(lineWidth: 1.2, dash: [5, 5])).padding(7))
                            .overlay {
                                if index == 1 { Image(systemName: "plus").font(.system(size: 26, weight: .medium)).foregroundStyle(Palette.clay) }
                            }
                            .shadow(color: .black.opacity(0.14), radius: 5, y: 3)
                        StringPeg().offset(y: -10)
                    }
                    .frame(width: 82, height: 98)
                    .rotationEffect(.degrees(Double(offset) * -4), anchor: .top)
                    .position(x: width / 2 + offset * min(112, width * 0.27), y: hung + 50)
                }
                Text(title).font(.headline).lineLimit(1).padding(.horizontal, 20)
                    .frame(maxWidth: .infinity)
                    .position(x: width / 2, y: bounds.size.height - 32)
            }
        }
        .contentShape(.rect)
    }
}
