import SwiftUI

struct TravelConflictsView: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    @State private var failure: String?

    var body: some View {
        let travel = social.travel
        NavigationStack {
            List {
                if !travel.hasConflicts {
                    PaperNotice(symbol: "checkmark.circle", title: "All changes reviewed",
                                detail: "Your journal is up to date on this device.").paperRows()
                }
                if let draft = travel.rankingConflict {
                    let remote = travel.rankedCountryIDs
                    Section {
                        ranking("This device", draft)
                        ranking("Account", remote)
                        Button("Use this device’s order") {
                            resolve(travel.resolveRanking(draft, keepLocal: true, replacing: remote))
                        }
                        Button("Keep account order") {
                            resolve(travel.resolveRanking(draft, keepLocal: false, replacing: remote))
                        }
                    } header: { PaperSectionTitle("Journal order") }
                    .paperRows()
                }
                ForEach(travel.conflicts) { draft in
                    let remote = travel.visits.first { $0.id == draft.id }
                    Section {
                        version("This device", draft)
                        if let remote { version("Account", remote) }
                        else {
                            Label("Deleted on another device", systemImage: "trash")
                            let count = travel.photos.pendingCount(for: draft.id)
                            if count > 0 {
                                Label(count == 1 ? "1 unsynced photo" : "\(count) unsynced photos", systemImage: "photo")
                                    .foregroundStyle(Palette.clay)
                                Text("Save as a new visit to keep these photos. Discarding the edit removes them from this device.")
                                    .font(.footnote)
                            }
                        }
                        Button(remote == nil ? "Save as new visit" : "Use this device’s edit") {
                            resolve(travel.resolve(draft, keepLocal: true, replacing: remote))
                        }
                        Button(remote == nil ? "Discard local edit" : "Keep account version", role: .destructive) {
                            resolve(travel.resolve(draft, keepLocal: false, replacing: remote))
                        }
                    } header: { PaperSectionTitle(names([draft.countryId])) }
                    .paperRows()
                }
            }
            .paperList()
            .navigationTitle("Review changes")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .alert("Couldn’t save", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("OK") { failure = nil }
            } message: { Text(failure ?? "") }
        }
    }

    private func names(_ ids: [String]) -> String {
        ids.isEmpty ? "None" : ids.compactMap { CountryRepository.country(id: $0)?.name }.joined(separator: ", ")
    }

    private func ranking(_ label: String, _ ids: [String]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Eyebrow(text: label)
            Text(names(ids)).foregroundStyle(Palette.pine)
        }.fixedSize(horizontal: false, vertical: true)
    }

    private func version(_ label: String, _ visit: TravelVisit) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Eyebrow(text: label)
            Text(([visit.city, visit.travelDate] + visit.styles)
                .filter { !$0.isEmpty }.joined(separator: " · "))
            let details = [visit.rating.map { "\($0)/5" }, visit.budget.map { String(repeating: "$", count: $0) },
                           visit.durationDays.map { $0 == 1 ? "1 day" : "\($0) days" }].compactMap { $0 }
            if !details.isEmpty { Text(details.joined(separator: " · ")).font(.subheadline).foregroundStyle(Palette.muted) }
            if !visit.memory.isEmpty { Text(visit.memory).textSelection(.enabled) }
        }.foregroundStyle(Palette.pine).fixedSize(horizontal: false, vertical: true)
    }

    private func resolve(_ success: Bool) {
        if !success { failure = social.travel.errorMessage ?? "Please try again." }
        else if !social.travel.hasConflicts { dismiss() }
    }
}
