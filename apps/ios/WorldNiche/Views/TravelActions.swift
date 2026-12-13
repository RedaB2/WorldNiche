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
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 7, leading: 20, bottom: 7, trailing: 20))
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

    private var headline: String {
        if invitation.added.count == 1, let id = invitation.added.first,
           let country = CountryRepository.country(id: id) {
            return order.count == 1 ? "Start with \(country.name)?" : "Where does \(country.name) rank?"
        }
        return "Which place comes first?"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(order, id: \.self) { id in
                        if let country = CountryRepository.country(id: id), let index = order.firstIndex(of: id) {
                            HStack(spacing: 12) {
                                Text("\(index + 1)").font(.title2.monospacedDigit()).fontDesign(.serif)
                                    .foregroundStyle(index == 0 ? Palette.clay : Palette.muted)
                                    .contentTransition(.numericText())
                                Text(country.flag).font(.title2).accessibilityHidden(true)
                                Text(country.name).font(.headline)
                                Spacer(minLength: 0)
                                Button {
                                    withAnimation(reduceMotion ? nil : .snappy) {
                                        order = [id] + order.filter { $0 != id }
                                    }
                                } label: {
                                    Image(systemName: index == 0 ? "crown.fill" : "crown")
                                        .foregroundStyle(index == 0 ? Palette.clay : Palette.muted)
                                        .frame(width: 44, height: 44)
                                }
                                .buttonStyle(.plain)
                                .disabled(index == 0)
                                .accessibilityLabel(index == 0 ? "First place" : "Move \(country.name) to first")
                                .accessibilityIdentifier("favorite_\(id)")
                            }
                            .listRowBackground(Palette.card)
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("proposedRank_\(index + 1)_\(id)")
                        }
                    }
                    .onMove { order.move(fromOffsets: $0, toOffset: $1) }
                    .moveDisabled(order.count == 1)
                } header: {
                    VStack(alignment: .leading, spacing: 9) {
                        Label(invitation.added.count == 1 ? "Visit saved" : "\(invitation.added.count) visits saved",
                              systemImage: "checkmark.circle.fill").font(.subheadline.weight(.medium))
                            .foregroundStyle(Palette.clay)
                        Text(headline).scaledFont(size: 30, design: .serif)
                            .accessibilityIdentifier("rankInvitation")
                        Text(order.count == 1
                             ? "Start your list of favorite countries. You can change it anytime in Journal."
                             : "Tap a crown to choose your favorite. Drag the handles to put the rest in order.")
                            .font(.body).foregroundStyle(Palette.muted)
                    }
                    .foregroundStyle(Palette.pine).textCase(nil).padding(.bottom, 12)
                }
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden)
            .frame(maxWidth: 680)
            .safeAreaInset(edge: .bottom) {
                Button {
                    guard !social.deletionPending, let owner = social.activeOwner, owner == social.travel.owner,
                          social.travel.rankCountries(order, replacing: invitation.snapshot) else { failed = true; return }
                    finish()
                } label: {
                    Text(order.count == 1 ? "Make it #1" : "Save ranking")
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
