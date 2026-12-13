import SwiftUI

extension TravelStore.Removal {
    var title: String {
        let name = visits.first.flatMap { CountryRepository.country(id: $0.countryId)?.name } ?? "this country"
        let period = year.map { " in \($0)" } ?? ""
        return visits.count == 1 ? "Delete this visit to \(name)\(period)?" : "Delete \(visits.count) visits to \(name)\(period)?"
    }

    var warning: String {
        let subject = visits.count == 1 ? "this visit" : "these visits"
        return "Once you delete \(subject), you’ll need to add \(visits.count == 1 ? "it" : "them") again manually. This removes linked memories, journal photos, reviews, shared stamps and postcards. Other visits and country notes stay."
    }
}

extension View {
    func confirmVisitRemoval(_ selection: Binding<TravelStore.Removal?>) -> some View {
        modifier(ConfirmVisitRemoval(selection: selection))
    }
}

private struct ConfirmVisitRemoval: ViewModifier {
    @Environment(SocialStore.self) private var social
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var selection: TravelStore.Removal?
    @State private var failed = false
    @State private var removed = 0

    func body(content: Content) -> some View {
        content
            .alert(selection?.title ?? "", isPresented: Binding(
                get: { selection != nil }, set: { if !$0 { selection = nil } }
            ), presenting: selection) { removal in
                Button("Delete", role: .destructive) {
                    guard !social.deletionPending, let owner = social.activeOwner,
                          owner == social.travel.owner, removal.workspace == social.travel.workspaceID else { return }
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.36)) {
                        if social.travel.delete(removal) { removed += 1 }
                        else { failed = true }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text($0.warning) }
            .sensoryFeedback(.success, trigger: removed)
            .alert("Couldn’t delete visits", isPresented: $failed) {
                Button("OK", role: .cancel) {}
            } message: { Text(social.travel.errorMessage ?? "Check your journal and try again.") }
            .onChange(of: social.travel.workspaceID) { selection = nil }
    }
}

struct SwipeableVisit: View {
    @Environment(SocialStore.self) private var social
    let visit: TravelVisit
    let group: [TravelVisit]
    let year: Int?
    @Binding var removal: TravelStore.Removal?

    var body: some View {
        VisitCard(visit: visit)
            .buttonStyle(.borderless)
            .listRowBackground(Palette.card)
            .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                // Only the confirmation is destructive. Keep the row visible until then.
                Button {
                    removal = social.travel.removal(of: visit)
                } label: {
                    Label(group.count > 1 ? "This visit" : "Delete", systemImage: "trash")
                }
                .tint(.red)
                .accessibilityIdentifier("deleteOne_\(visit.countryId)")
                if group.count > 1 {
                    Button {
                        removal = social.travel.removal(ofCountry: visit.countryId, year: year)
                    } label: {
                        Label("All \(group.count) visits", systemImage: "trash.square")
                    }
                    .tint(Palette.clay)
                    .accessibilityIdentifier("deleteGroup_\(visit.countryId)")
                }
            }
    }
}

struct TravelSyncNotice: View {
    @Environment(SocialStore.self) private var social
    @State private var conflicts = false

    var body: some View {
        let travel = social.travel
        if travel.hasConflicts || travel.errorMessage != nil || travel.status != nil || travel.photos.status != nil {
            VStack(alignment: .leading, spacing: 4) {
                if travel.hasConflicts {
                    Button("Compare edits") { conflicts = true }.bold()
                }
                if let error = travel.errorMessage {
                    Text(error).foregroundStyle(Palette.clay)
                } else if let status = travel.status, !travel.hasConflicts {
                    Text(status).accessibilityIdentifier("visitSyncState")
                }
                if let photos = travel.photos.status { Text(photos) }
            }
            .font(.footnote).foregroundStyle(Palette.muted)
            .sheet(isPresented: $conflicts) { TravelConflictsView() }
        }
    }
}

/// Keep List in its normal interaction mode so a long press can start a
/// native reorder anywhere on the row and a horizontal swipe reveals actions.
struct RankedCountryRow: View {
    let country: Country
    let position: Int
    let total: Int
    let move: (IndexSet, Int) -> Void
    let unrank: () -> Void
    var visits: Int?
    var canRank = true
    var deleteVisits: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            Text(String(position)).font(.title2.monospacedDigit()).fontDesign(.serif)
                .foregroundStyle(position == 1 ? Palette.clay : Palette.pine)
                .frame(minWidth: 24).contentTransition(.numericText())
            Text(country.flag).font(.title2).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(country.name).font(.headline)
                if let visits {
                    Text(visits == 1 ? "1 visit" : "\(visits) visits")
                        .font(.caption).foregroundStyle(Palette.muted)
                }
            }
            Spacer(minLength: 0)
            if canRank && total > 1 {
                Image(systemName: "line.3.horizontal")
                    .font(.title3.weight(.medium)).foregroundStyle(Palette.muted)
                    .frame(width: 52, height: 52).contentShape(Rectangle())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Reorder \(country.name)")
                    .accessibilityValue("\(position) of \(total)")
                    .accessibilityIdentifier("rankHandle_\(country.id)")
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment where position < total: move([position - 1], position + 1)
                        case .decrement where position > 1: move([position - 1], position - 2)
                        default: break
                        }
                    }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if canRank {
                Button(action: unrank) {
                    Label("Unrank", systemImage: "minus.circle")
                }
                .tint(Palette.forest)
                .accessibilityIdentifier("unrank_\(country.id)")
            }
            if let deleteVisits {
                Button(action: deleteVisits) {
                    Label("Delete visits", systemImage: "trash")
                }
                .tint(.red)
                .accessibilityIdentifier("deleteCountry_\(country.id)")
            }
        }
    }
}

/// The visit has already been saved. Only the proposed order is provisional.
struct RankNewCountries: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var order: [String]
    @State private var failed = false
    private let invitation: TravelStore.RankingInvitation
    private let onFinish: () -> Void

    init(_ invitation: TravelStore.RankingInvitation, finish: @escaping () -> Void) {
        self.invitation = invitation
        self.onFinish = finish
        _order = State(initialValue: invitation.proposed)
    }

    private func finish() {
        social.travel.finishRankingInvitation(invitation)
        onFinish()
    }

    private func reorder(_ source: IndexSet, _ destination: Int) {
        order.move(fromOffsets: source, toOffset: destination)
    }

    private var headline: String {
        if invitation.added.count == 1, let id = invitation.added.first,
           let country = CountryRepository.country(id: id) {
            return invitation.proposed.count == 1 ? "Start with \(country.name)?" : "Where does \(country.name) rank?"
        }
        return "Which place comes first?"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(order, id: \.self) { id in
                        if let country = CountryRepository.country(id: id), let index = order.firstIndex(of: id) {
                            RankedCountryRow(country: country, position: index + 1, total: order.count,
                                             move: reorder, unrank: {
                                withAnimation(reduceMotion ? nil : .snappy) { order.removeAll { $0 == id } }
                            })
                            .listRowBackground(Palette.card)
                            .accessibilityIdentifier("proposedRank_\(index + 1)_\(id)")
                        }
                    }
                    .onMove(perform: reorder)
                    .moveDisabled(order.count < 2)
                } header: {
                    VStack(alignment: .leading, spacing: 9) {
                        Label(invitation.added.count == 1 ? "Visit saved" : "\(invitation.added.count) visits saved",
                              systemImage: "checkmark.circle.fill").font(.subheadline.weight(.medium))
                            .foregroundStyle(Palette.clay)
                        Text(headline).scaledFont(size: 30, design: .serif)
                            .accessibilityIdentifier("rankInvitation")
                        Text(invitation.proposed.count == 1
                             ? "Start your list of favorite countries. You can change it anytime in Journal."
                             : "Hold and drag a country to reorder. Swipe left to unrank it and keep your visits.")
                            .font(.body).foregroundStyle(Palette.muted)
                    }
                    .foregroundStyle(Palette.pine).textCase(nil).padding(.bottom, 12)
                }
                let omitted = invitation.proposed.filter { !order.contains($0) }
                if !omitted.isEmpty {
                    Section("Unranked") {
                        ForEach(omitted, id: \.self) { id in
                            if let country = CountryRepository.country(id: id) {
                                HStack {
                                    Text("\(country.flag)  \(country.name)").font(.headline)
                                    Spacer()
                                    Button("Rank", systemImage: "plus") {
                                        withAnimation(reduceMotion ? nil : .snappy) { order.append(id) }
                                    }
                                    .buttonStyle(.bordered)
                                    .accessibilityIdentifier("rankCountry_\(id)")
                                }
                                .listRowBackground(Palette.card)
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .frame(maxWidth: 680)
            .safeAreaInset(edge: .bottom) {
                Button {
                    guard !social.deletionPending, let owner = social.activeOwner, owner == social.travel.owner,
                          social.travel.rankCountries(order, replacing: invitation.snapshot) else { failed = true; return }
                    finish()
                } label: {
                    Text(invitation.proposed.count == 1 && order.count == 1 ? "Make it #1" : "Save ranking")
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.borderedProminent).tint(Palette.forest).foregroundStyle(.white)
                .accessibilityIdentifier("saveNewRanking")
                .padding(.horizontal, 20).padding(.vertical, 10).background(.regularMaterial)
            }
            .frame(maxWidth: .infinity)
            .background(Palette.paper)
            .navigationTitle("Rank countries").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Not now", action: finish).accessibilityIdentifier("skipNewRanking")
                }
            }
            .alert("Couldn’t update ranking", isPresented: $failed) {
                Button("Done", action: finish)
            } message: { Text(social.travel.errorMessage ?? "Your visit was saved. Rank your countries in Journal.") }
        }
        .interactiveDismissDisabled()
        .onDisappear { social.travel.finishRankingInvitation(invitation) }
        .privacySensitive()
    }
}
