import SwiftUI

struct TravelJournalView: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dynamicTypeSize) private var type
    @State private var ranking = false
    @State private var logging = false
    @State private var findingVisits = false
    @State private var conflicts = false
    @State private var signIn = false
    @State private var explainSignIn = false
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
                    syncStatus
                    Picker("View", selection: $ranking) {
                        Text("Timeline").tag(false)
                        Text("Rank countries").tag(true)
                    }.pickerStyle(.segmented)
                }.frame(maxWidth: 860).padding(.horizontal, 20).padding(.vertical, 12)
                if travel.visits.isEmpty {
                    ContentUnavailableView {
                        Label(ranking ? "Your favorite places" : "Where have you been?",
                              systemImage: ranking ? "list.number" : "book.closed")
                    } description: {
                        Text(ranking ? "Log a visit to add a country to your private ranking." :
                             "Start with a place you remember. Add a photo, a highlight or just the country.")
                    } actions: {
                        Button("Find visits in Photos", systemImage: "photo.on.rectangle.angled") { findingVisits = true }
                            .buttonStyle(.borderedProminent).tint(Palette.forest).foregroundStyle(.white)
                            .accessibilityIdentifier("journalFindVisits")
                        Button("Log your first visit") { logging = true }.buttonStyle(.bordered)
                    }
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
            .alert("Open your account journal?", isPresented: $explainSignIn) {
                Button("Sign in") { signIn = true }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Visits and private rankings in your account sync across devices. Existing guest entries stay here. Sign out to see them again.")
            }
            .sheet(isPresented: $signIn) { ProfileSignInView() }
            .sheet(isPresented: $conflicts) { TravelConflictsView() }
            .sheet(isPresented: $friends) { FriendsPostcardsView() }
            .task { await social.syncTravel() }
        }
    }

    private var syncStatus: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                let guest = travel.isAvailable && travel.owner == nil
                Label(guest ? "Guest journal · Local only" : travel.status,
                      systemImage: guest ? "person.crop.circle" : "lock.fill")
                    .accessibilityIdentifier("visitSyncState")
                Spacer()
                if travel.hasConflicts {
                    Button("Compare edits") { conflicts = true }.bold()
                } else if guest && social.isConfigured {
                    Button("Sign in") { explainSignIn = true }.bold()
                        .accessibilityIdentifier("journalSignIn")
                } else if social.isSignedIn && !travel.isSyncing {
                    Button("Refresh", systemImage: "arrow.triangle.2.circlepath") { Task { await social.syncTravel() } }
                        .accessibilityIdentifier("refreshTravel")
                } else if travel.isSyncing {
                    ProgressView().controlSize(.small)
                }
            }
            if let message = travel.errorMessage { Text(message).foregroundStyle(Palette.clay) }
            if !ranking, let message = travel.photos.status { Text(message) }
        }.font(.footnote).foregroundStyle(Palette.muted)
    }

    private var timeline: some View {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = travel.visits.filter { visit in
            term.isEmpty || visit.city.localizedStandardContains(term) || visit.memory.localizedStandardContains(term)
                || visit.travelDate.localizedStandardContains(term) || visit.styles.joined(separator: " ").localizedStandardContains(term)
                || CountryRepository.country(id: visit.countryId)?.name.localizedStandardContains(term) == true
        }
        let groups = Dictionary(grouping: matches, by: { $0.year ?? 0 })
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if travel.visits.count > 3 || !search.isEmpty {
                    HStack {
                        Image(systemName: "magnifyingglass")
                        TextField("Find a place or memory", text: $search)
                        if !search.isEmpty { Button("Clear", systemImage: "xmark.circle.fill") { search = "" }.labelStyle(.iconOnly) }
                    }.padding(.horizontal, 14).frame(minHeight: 42).background(Palette.card, in: Capsule())
                }
                if matches.isEmpty { ContentUnavailableView.search(text: term) }
                ForEach(groups.keys.sorted(by: >), id: \.self) { year in
                    let rows = groups[year] ?? []
                    HStack(spacing: 12) {
                        Text(year == 0 ? "Undated" : String(year)).scaledFont(size: 23, design: .serif)
                        Rectangle().fill(Palette.line).frame(height: 1)
                        Text(rows.count == 1 ? "1 visit" : "\(rows.count) visits").font(.caption)
                    }.foregroundStyle(Palette.muted).accessibilityAddTraits(.isHeader)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 350), spacing: 16, alignment: .top)], spacing: 14) {
                        ForEach(rows) { visit in VisitCard(visit: visit) }
                    }
                }
            }.frame(maxWidth: 860).padding(20).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("visitTimeline")
        .refreshable { await social.syncTravel() }
    }
}

struct VisitCard: View {
    @Environment(SocialStore.self) private var social
    let visit: TravelVisit
    @State private var editing = false
    @State private var reviews = false
    @State private var postcard = false
    @State private var album = false
    @State private var friendShare = false
    @State private var expanded = false

    var body: some View {
        if let country = CountryRepository.country(id: visit.countryId) {
            VStack(alignment: .leading, spacing: 0) {
                VisitPhotoStrip(visit: visit) { album = true }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 12) {
                        Text(country.flag).font(.title)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(country.name).scaledFont(size: 24, design: .serif)
                            if !visit.city.isEmpty { Text(visit.city).font(.subheadline.weight(.medium)) }
                            Text(visit.travelDate + (visit.durationDays.map { $0 == 1 ? " · 1 day" : " · \($0) days" } ?? ""))
                                .font(.footnote).foregroundStyle(Palette.muted)
                        }
                        Spacer(minLength: 0)
                        Button("Edit", systemImage: "pencil") { editing = true }
                            .labelStyle(.iconOnly).buttonStyle(.bordered).buttonBorderShape(.circle)
                            .accessibilityIdentifier("editVisit_\(country.id)")
                    }
                    if visit.rating != nil || visit.budget != nil || !visit.styles.isEmpty {
                        HStack {
                            if let rating = visit.rating {
                                Label("\(rating)", systemImage: "star.fill").foregroundStyle(Palette.clay)
                            }
                            if let budget = visit.budget { Text(String(repeating: "$", count: budget)) }
                            if !visit.styles.isEmpty { Text(visit.styles.joined(separator: " · ")) }
                        }.font(.footnote.weight(.medium))
                    }
                    if !visit.memory.isEmpty {
                        Button { expanded.toggle() } label: {
                            Text(visit.memory).font(.body).fontDesign(.serif).lineSpacing(3)
                                .lineLimit(expanded ? nil : 3).multilineTextAlignment(.leading)
                        }.buttonStyle(.plain)
                    }
                    Divider()
                    ViewThatFits(in: .horizontal) {
                        HStack { cardActions(country) }.fixedSize(horizontal: true, vertical: false)
                        VStack(alignment: .leading) { cardActions(country) }
                    }.font(.subheadline.weight(.medium))
                }.padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 6)
            }
            .foregroundStyle(Palette.pine)
            .background(Palette.card).clipShape(RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).stroke(Palette.line, lineWidth: 0.6))
            .sheet(isPresented: $editing) { VisitEditor(editing: visit) }
            .sheet(isPresented: $reviews) { CountryReviewsView(country: country, preferredVisitID: visit.id) }
            .sheet(isPresented: $album) { VisitAlbum(visit: visit) }
            .sheet(isPresented: $postcard) { PostcardComposer(visit: visit, country: country) }
            .sheet(isPresented: $friendShare) { ShareWithFriendsView(visit: visit) }
        }
    }

    @ViewBuilder private func cardActions(_ country: Country) -> some View {
        Button("Photos", systemImage: "photo") { album = true }
            .frame(minHeight: 44).accessibilityIdentifier("visitPhotos_\(country.id)")
        Button("Review", systemImage: "star.bubble") { reviews = true }
            .frame(minHeight: 44).accessibilityIdentifier("visitReview_\(country.id)")
        Menu {
            Button("Make a postcard", systemImage: "photo.on.rectangle") { postcard = true }
                .accessibilityIdentifier("makePostcard")
            Button("Share with friends", systemImage: "person.2") { friendShare = true }
                .accessibilityIdentifier("sendPostcard")
        } label: {
            Label("Share", systemImage: "square.and.arrow.up").frame(minHeight: 44)
        }.accessibilityIdentifier("visitShare_\(country.id)")
    }
}

private struct CountryRankingView: View {
    @Environment(SocialStore.self) private var social
    @State private var failed = false
    private var travel: TravelStore { social.travel }

    var body: some View {
        let snapshot = travel.rankingSnapshot
        let order = snapshot.ids
        let summary = PassportSummary(travel.visits)
        let byID = Dictionary(uniqueKeysWithValues: summary.stamps.map { ($0.id, $0) })
        let unranked = summary.stamps.filter { !order.contains($0.id) }
        List {
            Section {
                ForEach(order, id: \.self) { id in
                    if let stamp = byID[id], let index = order.firstIndex(of: id) {
                        HStack(spacing: 12) {
                            Text("\(index + 1)").font(.title2).fontDesign(.serif)
                                .foregroundStyle(index == 0 ? Palette.clay : Palette.pine).frame(minWidth: 24)
                            label(stamp)
                            Spacer()
                            Menu {
                                Button("Move to first", systemImage: "arrow.up.to.line") {
                                    apply([id] + order.filter { $0 != id }, snapshot)
                                }.disabled(index == 0)
                                Button("Remove from ranking", systemImage: "minus.circle") { apply(order.filter { $0 != id }, snapshot) }
                            } label: {
                                Image(systemName: "ellipsis.circle").frame(width: 40, height: 44)
                            }.accessibilityIdentifier("rankOptions_\(id)")
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("rank_\(index + 1)_\(id)")
                    }
                }
                .onMove { source, destination in
                    var updated = order
                    updated.move(fromOffsets: source, toOffset: destination)
                    apply(updated, snapshot)
                }
            } header: {
                Label("My favorites · Private", systemImage: "lock.fill")
            } footer: {
                VStack(alignment: .leading, spacing: 5) {
                    if travel.rankingConflict != nil {
                        Text("Compare edits to choose which order to keep.")
                    } else if !travel.canRankCountries {
                        Text("Waiting for the full journal before changing your ranking.")
                    } else {
                        Text(order.isEmpty ? "Pick a country to start your list." : "Drag to change the order. Each country gets one spot.")
                    }
                    if let last = travel.lastSyncedAt, !travel.isSyncing, !travel.hasConflicts {
                        Text("Last synced \(last, style: .relative) ago")
                    }
                }
            }.listRowBackground(Palette.card)
            if !unranked.isEmpty {
                Section("Unranked") {
                    ForEach(unranked) { stamp in
                        HStack {
                            label(stamp)
                            Spacer()
                            Button("Rank", systemImage: "plus") { apply(order + [stamp.id], snapshot) }
                                .font(.subheadline.weight(.medium)).buttonStyle(.bordered)
                                .accessibilityIdentifier("rankCountry_\(stamp.id)")
                        }
                    }
                }.listRowBackground(Palette.card)
            }
        }
        .scrollContentBackground(.hidden)
        .environment(\.editMode, .constant(.active))
        .disabled(!travel.canRankCountries)
        .refreshable { await social.syncTravel() }
        .frame(maxWidth: 840)
        .alert("Couldn’t update ranking", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        } message: { Text(travel.errorMessage ?? "Try again.") }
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
