import SwiftUI

/// Don't preview the journal or identify the old guest before the owner claims it.
struct GuestImportView: View {
    @Environment(SocialStore.self) private var social
    @Environment(DiscoveryJournal.self) private var journal
    @Environment(\.dismiss) private var dismiss
    @State private var confirming = false
    @State private var working = false
    @State private var error: String?
    var inSettings = false

    var body: some View {
        if let owner = social.activeOwner {
            let workspace = social.travel.workspaceID
            let account = accountLabel(owner)
            GeometryReader { bounds in
                ScrollView {
                    VStack(spacing: 20) {
                        Image(systemName: "book.closed.fill")
                            .font(.largeTitle).foregroundStyle(Palette.pine)
                            .padding(20).background(Palette.card, in: Circle())
                            .accessibilityHidden(true)
                        Text("Keep your journal?")
                            .scaledFont(size: 34, design: .serif)
                            .accessibilityAddTraits(.isHeader)
                        Text("This device has an older journal. Add it to \(account) only if it’s yours.")
                        VStack(alignment: .leading, spacing: 16) {
                            Label("Visits, rankings and photos will sync to your account.", systemImage: "lock")
                            Label("Notes, bookmarks and reading history stay on this device.", systemImage: "iphone")
                            Label("Existing entries take priority. Find the original in Settings on this device.", systemImage: "archivebox")
                        }
                        .multilineTextAlignment(.leading).font(.subheadline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .editorialCard()
                        if let error {
                            Text(error).font(.callout).accessibilityIdentifier("guestImportError")
                        }
                        VStack(spacing: 8) {
                            Button { confirming = true } label: {
                                Group {
                                    if working { ProgressView("Importing…") }
                                    else { Text(error == nil ? "Add to my account" : "Try again") }
                                }
                                .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(.borderedProminent).tint(Palette.forest).foregroundStyle(.white)
                            .accessibilityIdentifier("guestImport")
                            Button {
                                social.guestImport.later(for: owner)
                                if inSettings { dismiss() }
                            } label: {
                                Text(inSettings ? "Cancel" : "Later in Settings").frame(minHeight: 44)
                            }
                            .accessibilityIdentifier("guestImportLater")
                        }
                        .disabled(working || social.guestImport.isImporting)
                    }
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(24).frame(maxWidth: 500)
                    .frame(maxWidth: .infinity, minHeight: bounds.size.height)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(Palette.paper).foregroundStyle(Palette.pine)
            .alert("Is this journal yours?", isPresented: $confirming) {
                Button("Import journal") {
                    working = true
                    Task { await importJournal(owner: owner, workspace: workspace) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Only \(account) will have access to this backup. You can’t move it to another account. Connected friends see imported country stamps after sync. Dates, rankings and photos stay private.")
            }
        }
    }

    private func accountLabel(_ owner: UUID) -> String {
        let name = social.profile.flatMap { $0.id == owner && $0.hasChosenDisplayName ? $0.ownerDisplayName : nil }
        return "\(name ?? "your Apple sign-in") · \(owner.uuidString.suffix(6))"
    }

    private func importJournal(owner: UUID, workspace: UUID) async {
        defer { working = false }
        guard social.activeOwner == owner, social.travel.workspaceID == workspace else { return }
        if !social.hasLoadedProfile { await social.refresh() }
        if !social.travel.canAddSelectedCountries { await social.syncTravel() }
        guard social.activeOwner == owner, social.travel.workspaceID == workspace else { return }
        guard social.hasLoadedProfile, social.travel.canAddSelectedCountries else {
            error = "Connect to check your account’s existing entries, then try again."
            return
        }
        do {
            try await social.guestImport.confirm(for: owner, journal: journal, travel: social.travel)
            if inSettings { dismiss() }
        } catch {
            self.error = "Import paused. Your original is safe. Check device storage and retry."
        }
    }
}

struct GuestImportLink: View {
    @Environment(SocialStore.self) private var social

    var body: some View {
        if let owner = social.activeOwner {
            if social.guestImport.canImport(for: owner) {
                NavigationLink("Import earlier journal") { GuestImportView(inSettings: true) }
                    .accessibilityIdentifier("guestImportSettings")
            }
            if social.guestImport.hasBackup(for: owner) {
                NavigationLink("Original journal") { GuestBackupView(owner: owner) }
                    .accessibilityIdentifier("guestImportBackup")
            }
        }
    }
}

private struct GuestBackupView: View {
    @Environment(SocialStore.self) private var social
    @State private var original: GuestImport.Backup?
    let owner: UUID

    var body: some View {
        List {
            if let original, social.activeOwner == owner, original.owner == owner {
                PaperNotice(symbol: "archivebox", title: "Read-only backup",
                            detail: "Clearing this account’s data on this device or deleting the account removes this backup.")
                    .paperRows()
                if let profile = original.profile {
                    Section {
                        Text(profile.displayName)
                        if let id = profile.localAvatarID, let data = AvatarPhotoFiles.load(id, directory: nil),
                           let image = UIImage(data: data) {
                            Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 160)
                                .clipShape(RoundedRectangle(cornerRadius: 16)).accessibilityLabel("Earlier profile photo")
                        }
                    } header: { PaperSectionTitle("Earlier profile") }
                    .paperRows()
                }
                if !original.ranking.isEmpty {
                    Section {
                        ForEach(original.ranking.indices, id: \.self) { index in
                            Text("\(index + 1). \(country(original.ranking[index]))")
                        }
                    } header: { PaperSectionTitle("Ranking") }
                    .paperRows()
                }
                if !original.visits.isEmpty {
                    Section {
                        ForEach(original.visits) { visit in
                            DisclosureGroup(country(visit.countryId)) {
                                Text(visit.travelDate)
                                if let days = visit.durationDays { Text(days == 1 ? "1 day" : "\(days) days") }
                                if let rating = visit.rating {
                                    Label("\(rating)", systemImage: "star.fill").foregroundStyle(Palette.clay)
                                }
                                if let budget = visit.budget { Text(String(repeating: "$", count: budget)) }
                                if !visit.styles.isEmpty { Text(visit.styles.joined(separator: " · ")) }
                                if !visit.city.isEmpty { Text(visit.city) }
                                if !visit.memory.isEmpty { Text(visit.memory).textSelection(.enabled) }
                                ForEach(original.photos.filter { $0.visitID == visit.id }) { photo in
                                    if let url = social.guestImport.photoURL(photo.id, for: owner),
                                       let image = UIImage(contentsOfFile: url.path()) {
                                        Image(uiImage: image).resizable().scaledToFit().accessibilityLabel("Visit photo")
                                    }
                                }
                            }
                        }
                    } header: { PaperSectionTitle("Visits") }
                    .paperRows()
                }
                if !original.journal.entries.isEmpty {
                    countrySection(original)
                }
                if !original.quiz.isEmpty {
                    Section {
                        ForEach(original.quiz.values.sorted { $0.day > $1.day }, id: \.day) { attempt in
                            Label("\(attempt.day) · \(country(attempt.choice))", systemImage: attempt.correct ? "checkmark" : "xmark")
                        }
                    } header: { PaperSectionTitle("Quiz history") }
                    .paperRows()
                }
            } else {
                Section {
                    PaperNotice(symbol: "lock", title: "Couldn’t open the original",
                                detail: "Unlock this device and try again.")
                    Button("Try again", action: load)
                }.paperRows()
            }
        }
        .paperList()
        .foregroundStyle(Palette.pine)
        .navigationTitle("Original journal")
        .onAppear(perform: load)
    }

    private func countrySection(_ original: GuestImport.Backup) -> some View {
        Section {
            ForEach(original.journal.entries.values.sorted { $0.countryId < $1.countryId }) { entry in
                VStack(alignment: .leading, spacing: 8) {
                    Text(country(entry.countryId)).font(.headline)
                    if entry.saved { Label("Saved", systemImage: "bookmark") }
                    if let last = entry.lastExploredAt {
                        Text("Explored \(Date(timeIntervalSince1970: last), style: .date)")
                    }
                    if !entry.note.isEmpty { Text(entry.note).textSelection(.enabled) }
                }
            }
        } header: { PaperSectionTitle("Countries") }
        .paperRows()
    }

    private func load() {
        guard social.activeOwner == owner else { return }
        original = try? social.guestImport.backup(for: owner)
    }

    private func country(_ id: String) -> String { CountryRepository.country(id: id)?.name ?? id }
}
