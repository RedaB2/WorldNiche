import SwiftUI

struct TravelJournalView: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dynamicTypeSize) private var type
    @State private var ranking = false
    @State private var logging = false
    @State private var findingVisits = false
    @State private var removal: TravelStore.Removal?
    @State private var friends = false
    @State private var search = ""

    private var travel: TravelStore { social.travel }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 14) {
                    let heading = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                                         : AnyLayout(HStackLayout(spacing: 8))
                    heading {
                        Text("Journal").scaledFont(size: 36, design: .serif).tracking(-1)
                            .accessibilityAddTraits(.isHeader)
                        HStack(spacing: 8) {
                            if !type.isAccessibilitySize { Spacer(minLength: 0) }
                            if !travel.visits.isEmpty {
                                Button("Find visits in Photos", systemImage: "photo.on.rectangle.angled") { findingVisits = true }
                                    .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle)
                                    .accessibilityIdentifier("journalFindVisits")
                            }
                            Button("Postcards", systemImage: "envelope.open") { friends = true }
                                .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle)
                                .accessibilityIdentifier("friendPostcards")
                            Button("Log visit", systemImage: "plus") { logging = true }
                                .font(.subheadline.bold()).buttonStyle(.borderedProminent)
                                .controlSize(.large).tint(Palette.forest).foregroundStyle(.white)
                                .accessibilityIdentifier("journalLogVisit")
                        }
                    }
                    TravelSyncNotice()
                    Picker("View", selection: $ranking) {
                        Text("Timeline").tag(false)
                        Text("Rank countries").tag(true)
                    }.pickerStyle(.segmented).tourTarget(.journal)
                }.frame(maxWidth: 860).padding(.horizontal, 20).padding(.vertical, 12)
                if travel.visits.isEmpty {
                    ScrollView {
                        ContentUnavailableView {
                            Label(ranking ? "Your favorite places" : "Where have you been?",
                                  systemImage: ranking ? "list.number" : "book.closed")
                        } description: {
                            Text(ranking ? "Log a visit to start your private ranking." :
                                 "A country is enough. Add photos and memories anytime.")
                        } actions: {
                            Button("Find visits in Photos", systemImage: "photo.on.rectangle.angled") { findingVisits = true }
                                .buttonStyle(.borderedProminent).tint(Palette.forest).foregroundStyle(.white)
                                .accessibilityIdentifier("journalFindVisits")
                        }
                        .padding(.top, 48)
                    }
                    .refreshable { await social.syncTravel() }
                    .accessibilityIdentifier("emptyTravelJournal")
                } else if ranking {
                    CountryRankingView()
                } else {
                    timeline
                }
            }
            .background(Palette.paper).foregroundStyle(Palette.pine)
            .toolbar(.hidden, for: .navigationBar)
            .fullScreenCover(isPresented: $findingVisits) {
                PhotoCountryReview { ranking = false; search = "" }
            }
            .sheet(isPresented: $logging) { VisitEditor() }
            .confirmVisitRemoval($removal)
            .sheet(isPresented: $friends) { FriendsPostcardsView() }
        }
    }

    private var timeline: some View {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = travel.visits.filter { visit in
            term.isEmpty || visit.city.localizedStandardContains(term) || visit.memory.localizedStandardContains(term)
                || visit.travelDate.localizedStandardContains(term) || visit.styles.joined(separator: " ").localizedStandardContains(term)
                || CountryRepository.country(id: visit.countryId)?.name.localizedStandardContains(term) == true
        }
        let groups = Dictionary(grouping: matches, by: { $0.year ?? 0 })
        let countries = Dictionary(grouping: travel.visits, by: \.countryId)
        return List {
            if travel.visits.count > 3 || !search.isEmpty {
                HStack {
                    Image(systemName: "magnifyingglass")
                    TextField("Find a place or memory", text: $search)
                        .accessibilityIdentifier("searchVisits")
                    if !search.isEmpty {
                        Button("Clear", systemImage: "xmark.circle.fill") { search = "" }.labelStyle(.iconOnly)
                    }
                }
                .padding(.horizontal, 14).frame(minHeight: 42).background(Palette.card, in: Capsule())
                .listRowSeparator(.hidden).listRowBackground(Color.clear)
            }
            if matches.isEmpty {
                ContentUnavailableView.search(text: term).listRowSeparator(.hidden).listRowBackground(Color.clear)
            }
            ForEach(groups.keys.sorted(by: >), id: \.self) { year in
                let rows = groups[year] ?? []
                Section {
                    ForEach(rows) { visit in
                        SwipeableVisit(visit: visit, group: countries[visit.countryId] ?? [], year: nil, removal: $removal)
                    }
                } header: {
                    HStack(spacing: 12) {
                        Text(year == 0 ? "Undated" : String(year)).scaledFont(size: 23, design: .serif)
                        Spacer()
                        Text(rows.count == 1 ? "1 visit" : "\(rows.count) visits").font(.caption)
                    }
                    .textCase(nil).foregroundStyle(Palette.muted).accessibilityAddTraits(.isHeader)
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(10)
        .scrollContentBackground(.hidden)
        .frame(maxWidth: 800)
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("visitTimeline")
        .refreshable { await social.syncTravel() }
    }
}

struct VisitCard: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var type
    let visit: TravelVisit
    @State private var editing = false
    @State private var review: StarChoice?
    @State private var postcard = false
    @State private var album = false
    @State private var friendShare = false

    private struct StarChoice: Identifiable {
        let id: Int
    }

    var body: some View {
        if let country = CountryRepository.country(id: visit.countryId) {
            let wide = width == .regular && !type.isAccessibilitySize
            let controls = wide ? AnyLayout(HStackLayout(spacing: 20)) : AnyLayout(VStackLayout(spacing: 4))
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 12) {
                    Button { editing = true } label: {
                        summary(country)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Open visit details")
                    .accessibilityIdentifier("editVisit_\(country.id)")
                    VisitPhotoStrip(visit: visit) { album = true }
                }
                controls {
                    reviewStars(country)
                    actions(country)
                }
            }
            .foregroundStyle(Palette.pine)
            .sheet(isPresented: $editing) { VisitEditor(editing: visit) }
            .sheet(item: $review) { choice in
                CountryReviewsView(country: country, preferredVisitID: visit.id, selectedRating: choice.id)
            }
            .sheet(isPresented: $album) { VisitAlbum(visit: visit) }
            .fullScreenCover(isPresented: $postcard) { PostcardComposer(visit: visit, country: country) }
            .sheet(isPresented: $friendShare) { ShareWithFriendsView(visit: visit) }
        }
    }

    private func summary(_ country: Country) -> some View {
        let details = [visit.city, visit.travelDate,
                       visit.durationDays.map { $0 == 1 ? "1 day" : "\($0) days" } ?? ""]
        let extras = [visit.rating.map { "My rating \($0)/5" } ?? "",
                      visit.budget.map { String(repeating: "$", count: $0) } ?? ""] + visit.styles
        return HStack(spacing: 10) {
            Text(country.flag).font(.title).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(country.name).scaledFont(size: 22, design: .serif)
                Text(details.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(Palette.muted)
                if extras.contains(where: { !$0.isEmpty }) {
                    Text(extras.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.footnote).foregroundStyle(Palette.muted).lineLimit(2)
                }
                if !visit.memory.isEmpty {
                    Text(visit.memory).font(.subheadline).fontDesign(.serif).lineLimit(2)
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func reviewStars(_ country: Country) -> some View {
        let stars = social.travel.publicStars(for: visit)
        return HStack(spacing: 0) {
            if !type.isAccessibilitySize {
                Text("Review").font(.subheadline.weight(.medium))
                Spacer(minLength: 4)
            }
            ForEach(1...5, id: \.self) { score in
                Button {
                    review = StarChoice(id: score)
                } label: {
                    Image(systemName: score <= (stars ?? 0) ? "star.fill" : "star")
                        .font(.title3).foregroundStyle(Palette.clay)
                        .frame(maxWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Review \(country.name), \(score) of 5 stars")
                .accessibilityHint("Opens a public review draft")
                .accessibilityAddTraits(stars == score ? .isSelected : [])
                .accessibilityIdentifier("visitStar_\(country.id)_\(score)")
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func actions(_ country: Country) -> some View {
        HStack(spacing: 10) {
            Button { album = true } label: {
                actionLabel("Photos", symbol: "photo")
            }
            .accessibilityIdentifier("visitPhotos_\(country.id)")
            Menu {
                Button("Make a postcard", systemImage: "photo.on.rectangle") { postcard = true }
                    .accessibilityIdentifier("makePostcard")
                Button("Send to a friend", systemImage: "person.2") { friendShare = true }
                    .accessibilityIdentifier("sendPostcard")
            } label: {
                actionLabel("Share", symbol: "square.and.arrow.up")
            }
            .menuIndicator(.hidden)
            .accessibilityIdentifier("visitShare_\(country.id)")
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
    }

    private func actionLabel(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .labelStyle(.titleAndIcon)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Palette.pine)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Palette.pine.opacity(0.07), in: Capsule())
            .contentShape(Capsule())
    }
}

struct CountryRankingView: View {
    @Environment(SocialStore.self) private var social
    @State private var failed = false
    @State private var removal: TravelStore.Removal?
    private var travel: TravelStore { social.travel }

    var body: some View {
        let snapshot = travel.rankingSnapshot
        let order = snapshot.ids
        let summary = PassportSummary(travel.visits)
        let byID = Dictionary(uniqueKeysWithValues: summary.stamps.map { ($0.id, $0) })
        let unranked = summary.stamps.filter { !order.contains($0.id) }
        let reorder: (IndexSet, Int) -> Void = { source, destination in
            var updated = order
            updated.move(fromOffsets: source, toOffset: destination)
            apply(updated, snapshot)
        }
        List {
            Section {
                ForEach(order, id: \.self) { id in
                    if let stamp = byID[id], let index = order.firstIndex(of: id) {
                        RankedCountryRow(country: stamp.country, position: index + 1, total: order.count,
                                         move: reorder, unrank: {
                            apply(order.filter { $0 != id }, snapshot)
                        }, visits: stamp.visits.count, canRank: travel.canRankCountries, deleteVisits: {
                            removal = travel.removal(ofCountry: id)
                        })
                        .accessibilityIdentifier("rank_\(index + 1)_\(id)")
                    }
                }
                .onMove(perform: reorder)
                .moveDisabled(!travel.canRankCountries || order.count < 2)
            } header: {
                Text("My favorites")
            } footer: {
                VStack(alignment: .leading, spacing: 5) {
                    if travel.rankingConflict != nil {
                        Text("Compare edits to choose an order.")
                    } else if !travel.canRankCountries {
                        Text("Finish syncing to edit your ranking.")
                    } else {
                        Text(order.isEmpty ? "Tap Rank beside a country to start." : "Hold and drag to reorder. Swipe left to unrank a country without deleting visits.")
                    }
                }
            }.listRowBackground(Palette.card)
            if !unranked.isEmpty {
                Section {
                    ForEach(unranked) { stamp in
                        HStack {
                            label(stamp)
                            Spacer()
                            Button("Rank", systemImage: "plus") { apply(order + [stamp.id], snapshot) }
                                .font(.subheadline.weight(.medium)).buttonStyle(.bordered)
                                .disabled(!travel.canRankCountries)
                                .accessibilityIdentifier("rankCountry_\(stamp.id)")
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            deleteCountry(stamp)
                        }
                    }
                } header: {
                    HStack {
                        Text("Unranked")
                        Spacer()
                        if unranked.count > 1 {
                            Button("Rank all") {
                                apply(order + unranked.map(\.id), snapshot)
                            }
                            .font(.subheadline.bold()).textCase(nil).foregroundStyle(Palette.pine)
                            .disabled(!travel.canRankCountries)
                            .accessibilityIdentifier("rankAll")
                        }
                    }
                }.listRowBackground(Palette.card)
            }
        }
        .scrollContentBackground(.hidden)
        .accessibilityIdentifier("rankingList")
        .confirmVisitRemoval($removal)
        .refreshable { await social.syncTravel() }
        .frame(maxWidth: 840)
        .alert("Couldn’t update ranking", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        } message: { Text(travel.errorMessage ?? "Try again.") }
    }

    private func deleteCountry(_ stamp: PassportSummary.Stamp) -> some View {
        Button {
            removal = travel.removal(ofCountry: stamp.id)
        } label: {
            Label("Delete visits", systemImage: "trash")
        }
        .tint(.red)
        .accessibilityIdentifier("deleteCountry_\(stamp.id)")
    }

    private func label(_ stamp: PassportSummary.Stamp) -> some View {
        HStack {
            Text(stamp.country.flag).font(.title2)
            VStack(alignment: .leading) {
                Text(stamp.country.name).font(.headline)
                Text(stamp.visits.count == 1 ? "1 visit" : "\(stamp.visits.count) visits")
                    .font(.caption).foregroundStyle(Palette.muted)
            }
        }
    }

    private func apply(_ order: [String], _ snapshot: TravelStore.RankingSnapshot) {
        failed = !travel.rankCountries(order, replacing: snapshot)
    }
}
