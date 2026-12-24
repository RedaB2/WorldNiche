import SwiftUI

extension TravelStore.Removal {
    var title: String {
        let name = visits.first.flatMap { CountryRepository.country(id: $0.countryId)?.name } ?? "this country"
        let period = year.map { " in \($0)" } ?? ""
        return visits.count == 1 ? "Delete this visit to \(name)\(period)?" : "Delete \(visits.count) visits to \(name)\(period)?"
    }

    var warning: String {
        let subject = visits.count == 1 ? "this visit" : "these visits"
        return "Once you delete \(subject), you’ll need to add \(visits.count == 1 ? "it" : "them") again manually. This removes linked memories, journal photos, shared stamps and postcards. Other visits and country notes stay."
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

struct TravelSyncNotice: View {
    @Environment(SocialStore.self) private var social
    /// Leaves out progress that is over in a moment, so nothing below it jumps.
    var isQuiet = false
    @State private var conflicts = false
    @State private var lasting: [String?] = []

    var body: some View {
        let travel = social.travel
        let now = [travel.status, travel.photos.status]
        if isQuiet {
            lines(status: lasting == now ? now[0] : nil, photos: lasting == now ? now[1] : nil)
                .task(id: now) {
                    try? await Task.sleep(for: .seconds(4))
                    if !Task.isCancelled { lasting = now }
                }
        } else if travel.hasConflicts || travel.errorMessage != nil || now != [nil, nil] {
            lines(status: now[0], photos: now[1])
        }
    }

    private func lines(status: String?, photos: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if social.travel.hasConflicts {
                Button("Compare edits") { conflicts = true }.bold()
            }
            if let error = social.travel.errorMessage {
                Text(error).foregroundStyle(Palette.clay)
            } else if let status, !social.travel.hasConflicts {
                Text(status).accessibilityIdentifier("visitSyncState")
            }
            if let photos { Text(photos) }
        }
        .font(.footnote).foregroundStyle(Palette.muted)
        .sheet(isPresented: $conflicts) { TravelConflictsView() }
    }
}
