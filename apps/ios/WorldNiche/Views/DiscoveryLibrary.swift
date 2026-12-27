import SwiftUI

enum DiscoveryCollection: String, Identifiable, CaseIterable {
    case all = "All", saved = "Saved", notes = "Notes", explored = "Explored"
    var id: Self { self }
}

/// The same catalog serves reading and explicit country selection. Only the reader
/// shows library actions. Selecting a place in the visit picker only edits a draft.
struct DiscoveryLibrary: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(DiscoveryJournal.self) private var journal
    @Environment(SocialStore.self) private var social
    @State private var search = ""
    @FocusState private var searchFocused: Bool
    @State private var collection: DiscoveryCollection
    @State private var region = "All"
    @State private var detail: Country?
    @State private var noteDraft: JournalNoteDraft?
    let picking: Bool
    let select: (Country) -> Void

    init(initial: DiscoveryCollection = .all, picking: Bool = false, select: @escaping (Country) -> Void) {
        _collection = State(initialValue: initial)
        self.picking = picking
        self.select = select
    }

    private var countries: [Country] {
        let items: [Country]
        switch collection {
        case .all: items = CountryRepository.countries
        case .saved:
            let saved = journal.savedIDs
            items = CountryRepository.countries.filter { saved.contains($0.id) }
        case .notes:
            items = journal.snapshot.entries.values.filter { !$0.note.isEmpty }
                .sorted { ($0.noteUpdatedAt ?? 0) > ($1.noteUpdatedAt ?? 0) }
                .compactMap { CountryRepository.country(id: $0.countryId) }
        case .explored: items = journal.visitedIDs.compactMap(CountryRepository.country(id:))
        }
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.filter {
            (collection != .all || region == "All" || $0.travelRegion == region)
            && (term.isEmpty || $0.name.localizedStandardContains(term) || $0.capital.localizedStandardContains(term)
                || $0.id == term.uppercased() || (collection == .notes && journal.note(for: $0.id).localizedStandardContains(term)))
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !picking {
                        Picker("Library", selection: $collection) {
                            ForEach(DiscoveryCollection.allCases) { item in Text(item.rawValue).tag(item) }
                        }.pickerStyle(.segmented)
                    }
                    if collection == .all { regionFilter } else { libraryStatus }
                    let matches = countries
                    if matches.isEmpty { emptyState }
                    LazyVStack(spacing: 0) {
                        ForEach(matches) { country in
                            VStack(spacing: 0) {
                                Button.haptic {
                                    searchFocused = false
                                    select(country)
                                    if picking { dismiss() } else {
                                        Telemetry.shared.record(collection == .all ? .atlasSelected : .journalSelected)
                                        detail = country
                                    }
                                } label: { CountryRow(country: country) }
                                .buttonStyle(.plain).accessibilityIdentifier("countryRow_\(country.id)")
                                if collection != .all { noteButton(country) }
                                Divider().overlay(Palette.line)
                            }.accessibilityElement(children: .contain)
                        }
                    }
                }.padding(20).frame(maxWidth: 760).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Palette.paper)
            .accessibilityIdentifier("journalScroll")
            .navigationTitle(picking ? "Where did you go?" : "Countries")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                        .accessibilityIdentifier("closeLibrary")
                }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: collection == .notes ? "Notes or countries" : "Country or capital")
            .searchFocused($searchFocused)
            .onChange(of: search.isEmpty) { _, empty in
                if !picking && collection == .all && !empty { Telemetry.shared.record(.atlasSearched) }
            }
            .sheet(item: $detail) { CountryDetailView(country: $0) }
            .sheet(item: $noteDraft) { JournalNoteView(note: $0) }
            .onChange(of: collection) { search = "" }
            .task {
                if collection == .all { searchFocused = true }
                if !picking { await social.synchronizeExploration() }
            }
            .refreshable { await social.synchronizeExploration() }
        }
    }

    private var regionFilter: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(["All"] + Country.travelRegions, id: \.self) { item in
                    Button.haptic {
                        if !picking && region != item { Telemetry.shared.record(.atlasFiltered) }
                        region = item
                    } label: {
                        Text(item).scaledFont(size: 13, weight: .medium)
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .frame(minHeight: 44)
                            .background(region == item ? Palette.forest : Palette.card, in: Capsule())
                            .foregroundStyle(region == item ? .white : Palette.pine)
                    }.buttonStyle(.plain).accessibilityAddTraits(region == item ? .isSelected : [])
                }
            }
        }.scrollIndicators(.hidden).accessibilityIdentifier("regionFilter")
    }

    @ViewBuilder private var libraryStatus: some View {
        if collection == .explored {
            HStack(alignment: .firstTextBaseline) {
                Text("\(journal.visitedIDs.count)").font(.largeTitle).foregroundStyle(Palette.clay)
                Text("of 195 country readings").foregroundStyle(Palette.pine)
            }
            ProgressView(value: Double(journal.visitedIDs.count), total: 195).tint(Palette.clay)
        }
        if social.journalSyncFailed {
            Button.haptic("Saved here. Retry sync") {
                Telemetry.shared.record(.journalSyncRetried)
                Task { await social.synchronizeExploration() }
            }
                .font(.footnote).accessibilityIdentifier("retryJournalSync")
        } else if social.isSyncingJournal || journal.hasPendingChanges {
            Label("Saved here · Waiting to sync", systemImage: "lock")
                .font(.footnote).foregroundStyle(Palette.muted)
                .accessibilityIdentifier("journalSyncStatus")
        } else if !journal.hasLocalImport {
            Label("Private notes and bookmarks", systemImage: "lock")
                .font(.footnote).foregroundStyle(Palette.muted)
                .accessibilityIdentifier("journalSyncStatus")
        }
        if journal.hasLocalImport {
            Label("Imported notes, bookmarks and reading history stay on this device.", systemImage: "iphone")
                .font(.footnote).foregroundStyle(Palette.muted)
                .accessibilityIdentifier("localImportStatus")
        }
    }

    @ViewBuilder private var emptyState: some View {
        if !search.isEmpty {
            ContentUnavailableView.search(text: search)
        } else {
            switch collection {
            case .notes: ContentUnavailableView("Your private notes", systemImage: "square.and.pencil",
                description: Text("Tap Note on a country to save a thought."))
            case .saved: ContentUnavailableView("Save a place for later", systemImage: "bookmark",
                description: Text("Tap the bookmark on any country."))
            default: ContentUnavailableView("Read around the world", systemImage: "book.pages",
                description: Text("Finish a country reading to keep it here."))
            }
        }
    }

    private func noteButton(_ country: Country) -> some View {
        let note = journal.note(for: country.id)
        return Button.haptic { noteDraft = JournalNoteDraft(country, journal: journal, social: social) } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "square.and.pencil")
                VStack(alignment: .leading, spacing: 5) {
                    Text(note.isEmpty ? "Add a note" : note).lineLimit(3).multilineTextAlignment(.leading)
                    if !note.isEmpty { Text("Edit private note").font(.caption).foregroundStyle(Palette.muted) }
                }
                Spacer(minLength: 0)
            }.font(.subheadline).foregroundStyle(Palette.pine)
                .padding(.bottom, 18).frame(minHeight: 44)
        }.buttonStyle(.plain).accessibilityIdentifier("journalNote_\(country.id)")
    }
}

struct CountryRow: View {
    @EnvironmentObject private var factCatalog: HistoricalFactCatalog
    let country: Country
    var body: some View {
        HStack(spacing: 16) {
            Text(country.flag).scaledFont(size: 31).frame(width: 45)
            VStack(alignment: .leading, spacing: 5) {
                Text(country.name).scaledFont(size: 19, design: .serif).foregroundStyle(Palette.pine)
                Text(country.capital).scaledFont(size: 11).foregroundStyle(Palette.muted)
            }
            Spacer()
            if !factCatalog[country.id].isEmpty {
                Image(systemName: "sparkle").scaledFont(size: 12).foregroundStyle(Palette.clay)
                    .accessibilityLabel("Includes a historical fact")
            }
            Image(systemName: "chevron.right").scaledFont(size: 11).foregroundStyle(Palette.muted)
        }.padding(.vertical, 16).contentShape(Rectangle())
    }
}

/// The presenter holds the draft so a replacement sheet on an unfolded phone can reuse it.
@MainActor @Observable
final class JournalNoteDraft: Identifiable {
    let country: Country
    let workspaceID: UUID
    var text: String

    init(_ country: Country, journal: DiscoveryJournal, social: SocialStore) {
        self.country = country
        workspaceID = social.travel.workspaceID
        text = journal.note(for: country.id)
    }
}

struct JournalNoteView: View {
    @Bindable var note: JournalNoteDraft
    private var country: Country { note.country }
    @Environment(DiscoveryJournal.self) private var journal
    @Environment(\.dismiss) private var dismiss
    @Environment(SocialStore.self) private var social
    @FocusState private var focused: Bool

    private var clearButton: some View {
        Button.haptic("Clear note", role: .destructive) { note.text = ""; focused = false }
            .font(.subheadline).disabled(note.text.isEmpty).frame(minHeight: 44)
            .accessibilityIdentifier("clearJournalNote")
    }

    private var characterCount: some View {
        Text("\(note.text.unicodeScalars.count)/\(DiscoveryJournal.noteLimit)")
            .font(.caption).monospacedDigit().foregroundStyle(Palette.muted)
    }

    var body: some View {
        NavigationStack {
            GeometryReader { space in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        TextEditor(text: $note.text)
                            .font(.body).foregroundStyle(Palette.pine).scrollContentBackground(.hidden)
                            .padding(12).frame(minHeight: 150, maxHeight: .infinity)
                            .background(Palette.card, in: RoundedRectangle(cornerRadius: 18))
                            .focused($focused)
                            .accessibilityLabel("Private note for \(country.name)")
                            .accessibilityIdentifier("journalNoteEditor")
                            .onChange(of: note.text) { _, value in
                                if value.unicodeScalars.count > DiscoveryJournal.noteLimit {
                                    note.text = String(String.UnicodeScalarView(value.unicodeScalars.prefix(DiscoveryJournal.noteLimit)))
                                }
                            }
                        Label(journal.snapshot.localImport?.contains("\(country.id).note") == true
                              ? "This note is on this device. Saved edits sync privately."
                              : "Only you can see this", systemImage: "lock")
                            .font(.caption).foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("journalNotePrivacy")
                        ViewThatFits(in: .horizontal) {
                            HStack { clearButton; Spacer(); characterCount }
                            VStack(alignment: .leading) { characterCount; clearButton }
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: 720, minHeight: space.size.height, alignment: .top)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .scrollBounceBehavior(.basedOnSize)
            }
            .background(Palette.paper)
            .navigationTitle(country.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button.haptic("Cancel") { dismiss() }.accessibilityIdentifier("cancelJournalNote") }
                ToolbarItem(placement: .confirmationAction) {
                    Button.haptic("Save") {
                        guard note.workspaceID == social.travel.workspaceID, let owner = social.activeOwner,
                              owner == journal.owner else { return }
                        let previous = journal.note(for: country.id)
                        journal.saveNote(note.text, for: country)
                        if previous != journal.note(for: country.id) { Telemetry.shared.record(.noteSaved) }
                        dismiss()
                    }.accessibilityIdentifier("saveJournalNote")
                }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button.haptic("Done") { focused = false } }
            }
            .onAppear { Telemetry.shared.record(.noteOpened) }
            .onChange(of: social.travel.workspaceID, initial: true) { _, current in
                if current != note.workspaceID { note.text = ""; dismiss() }
            }
            .interactiveDismissDisabled(note.text != journal.note(for: country.id))
        }
    }
}

struct AboutView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 25) {
                    Image("AppLogo").renderingMode(.template).resizable().scaledToFit()
                        .frame(width: 180, height: 180)
                        .padding(.leading, -25)
                        .accessibilityLabel("WorldNiche")
                    Text("A little more local.").scaledFont(size: 24, design: .serif).italic()
                    Label("Drag to turn the globe. Pinch to zoom or pan with two fingers. Tap a country, then its name to explore.", systemImage: "hand.draw")
                    Text("WorldNiche includes 193 UN member states plus Palestine and the Holy See. Borders follow Natural Earth’s cartographic dataset and aren’t a statement of political recognition.")
                    NavigationLink {
                        ProfilePrivacyView()
                    } label: {
                        Label("Privacy & your data", systemImage: "lock")
                            .frame(minHeight: 44)
                    }
                    Link(destination: URL(string: "https://worldniche.app/sources")!) {
                        Label("Sources & credits", systemImage: "arrow.up.right.square")
                            .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("websiteSources")
                    .recordLinkTap(.sourceTapped)
                    if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                        Text("WorldNiche · \(version)")
                            .scaledFont(size: 11, design: .monospaced).tracking(2).padding(.top, 12)
                            .accessibilityIdentifier("appVersion")
                    }
                }.scaledFont(size: 14).lineSpacing(5).foregroundStyle(Palette.pine).padding(26).frame(maxWidth: 650).frame(maxWidth: .infinity)
            }.background(Palette.paper)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button.haptic("Done") { dismiss() } } }
        }
    }
}
