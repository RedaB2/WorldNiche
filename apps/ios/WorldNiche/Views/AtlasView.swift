import SwiftUI

struct AtlasView: View {
    @State private var search = ""
    @FocusState private var searchFocused: Bool
    @State private var region = "All"
    @State private var detail: Country?
    private let regions = ["All", "Africa", "Asia", "Europe", "Americas", "Oceania"]

    private var countries: [Country] {
        CountryRepository.countries.filter {
            matchesRegion($0) &&
            (search.isEmpty || $0.name.localizedStandardContains(search) || $0.capital.localizedStandardContains(search))
        }
    }

    private func matchesRegion(_ country: Country) -> Bool {
        if region == "All" { return true }
        if region == "Americas" { return country.region.contains("America") || country.region == "Caribbean" }
        if region == "Oceania" { return ["Australia and New Zealand", "Melanesia", "Micronesia", "Polynesia"].contains(country.region) }
        return country.region.localizedCaseInsensitiveContains(region)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 23) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Find yourself somewhere.")
                            .scaledFont(size: 35, design: .serif).tracking(-1).foregroundStyle(Palette.pine)
                        Text("195 countries. Start with one you’re curious about.")
                            .scaledFont(size: 13).foregroundStyle(Palette.muted)
                    }
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(regions, id: \.self) { item in
                                Button.haptic {
                                    if region != item { Telemetry.shared.record(.atlasFiltered) }
                                    region = item
                                } label: {
                                    Text(item).scaledFont(size: 12, weight: .medium)
                                        .padding(.horizontal, 16).padding(.vertical, 10)
                                        .frame(minHeight: 44)
                                        .background(region == item ? Palette.forest : Palette.card, in: Capsule())
                                        .foregroundStyle(region == item ? .white : Palette.pine)
                                }.buttonStyle(.plain)
                            }
                        }
                    }.scrollIndicators(.hidden)
                    if countries.isEmpty {
                        ContentUnavailableView.search(text: search)
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(countries) { country in
                                Button.haptic {
                                    Telemetry.shared.record(.atlasSelected)
                                    searchFocused = false
                                    detail = country
                                } label: { CountryRow(country: country) }.buttonStyle(.plain)
                                Divider().overlay(Palette.line)
                            }
                        }
                    }
                }.padding(24).frame(maxWidth: 760).frame(maxWidth: .infinity)
            }
            .background(Palette.paper)
            .navigationTitle("Atlas")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: "A country or a capital")
            .searchFocused($searchFocused)
            .onChange(of: search.isEmpty) { _, empty in
                if !empty { Telemetry.shared.record(.atlasSearched) }
            }
            .sheet(item: $detail) { CountryDetailView(country: $0) }
        }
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
                    .accessibilityLabel("Includes a sourced historical fact")
            }
            Image(systemName: "chevron.right").scaledFont(size: 11).foregroundStyle(Palette.muted)
        }.padding(.vertical, 16).contentShape(Rectangle())
    }
}

struct JournalView: View {
    @Environment(DiscoveryJournal.self) private var journal
    @Environment(SocialStore.self) private var social
    @State private var detail: Country?
    @State private var noteCountry: Country?
    @State private var showSaved = true

    private var countries: [Country] {
        if showSaved { return CountryRepository.countries.filter { journal.savedIDs.contains($0.id) } }
        return journal.visitedIDs.compactMap { CountryRepository.country(id: $0) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Eyebrow(text: "Keep a little of everywhere")
                    Text("Your world,\ngetting bigger.")
                        .scaledFont(size: 38, design: .serif).tracking(-1.2).foregroundStyle(Palette.pine)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(journal.visitedIDs.count)").scaledFont(size: 48, design: .serif).foregroundStyle(Palette.clay)
                        Text("of 195 countries explored").scaledFont(size: 13).foregroundStyle(Palette.muted)
                    }
                    ProgressView(value: Double(journal.visitedIDs.count), total: 195).tint(Palette.clay)
                    if social.isSignedIn {
                        if social.journalSyncFailed {
                            Button.haptic("Your changes are saved on this device. Retry sync") {
                                Telemetry.shared.record(.journalSyncRetried)
                                Task { await social.synchronizeExploration() }
                            }
                                .font(.footnote).accessibilityIdentifier("retryJournalSync")
                        } else {
                            Text(social.isSyncingJournal || journal.hasPendingChanges ? "Saved on this device. Syncing your journal…" : "Your journal is synced. Notes are just for you.")
                                .font(.footnote).foregroundStyle(Palette.muted)
                                .accessibilityIdentifier("journalSyncStatus")
                        }
                    } else {
                        Text("Your journal is saved on this device. Account journals sync privately when you sign in.")
                            .font(.footnote).foregroundStyle(Palette.muted)
                    }
                    Picker("Collection", selection: $showSaved) {
                        Text("Saved").tag(true)
                        Text("Recently explored").tag(false)
                    }.pickerStyle(.segmented)
                    if countries.isEmpty {
                        VStack(spacing: 15) {
                            Image(systemName: showSaved ? "bookmark" : "globe.europe.africa").scaledFont(size: 30, weight: .ultraLight)
                            Text(showSaved ? "Some places stay with you." : "A whole world is waiting.")
                                .scaledFont(size: 23, design: .serif)
                            Text(showSaved ? "Tap the bookmark on a country to keep it here." : "Open a country or spin the globe to begin.")
                                .scaledFont(size: 13).foregroundStyle(Palette.muted).multilineTextAlignment(.center)
                        }.foregroundStyle(Palette.pine).frame(maxWidth: .infinity).padding(.vertical, 35).editorialCard()
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(countries) { country in
                                VStack(spacing: 0) {
                                    Button.haptic {
                                        Telemetry.shared.record(.journalSelected)
                                        detail = country
                                    } label: { CountryRow(country: country) }.buttonStyle(.plain)
                                    if showSaved || !journal.note(for: country.id).isEmpty {
                                        Button.haptic { noteCountry = country } label: {
                                            HStack(alignment: .top, spacing: 10) {
                                                Image(systemName: "square.and.pencil")
                                                VStack(alignment: .leading, spacing: 5) {
                                                    Text(journal.note(for: country.id).isEmpty ? "Add a note" : journal.note(for: country.id))
                                                        .lineLimit(3).multilineTextAlignment(.leading)
                                                    if !journal.note(for: country.id).isEmpty { Text("Edit private note").font(.caption).foregroundStyle(Palette.muted) }
                                                }
                                                Spacer(minLength: 0)
                                            }.font(.subheadline).foregroundStyle(Palette.pine)
                                                .padding(.bottom, 18).frame(minHeight: 44)
                                        }.buttonStyle(.plain).accessibilityIdentifier("journalNote_\(country.id)")
                                    }
                                    Divider()
                                }.accessibilityElement(children: .contain)
                            }
                        }
                    }
                }.padding(24).frame(maxWidth: 760).frame(maxWidth: .infinity)
            }.background(Palette.paper).accessibilityIdentifier("journalScroll")
                .navigationTitle("Journal").navigationBarTitleDisplayMode(.inline)
                .sheet(item: $detail) { CountryDetailView(country: $0) }
                .sheet(item: $noteCountry) { JournalNoteView(country: $0) }
                .task { await social.synchronizeExploration() }
                .refreshable { await social.synchronizeExploration() }
        }
    }
}

struct JournalNoteView: View {
    let country: Country
    @Environment(DiscoveryJournal.self) private var journal
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @State private var loaded = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("A detail to remember. A question for next time.")
                    .font(.subheadline).foregroundStyle(Palette.muted)
                TextEditor(text: $draft)
                    .font(.body).scrollContentBackground(.hidden)
                    .padding(12).background(Palette.card, in: RoundedRectangle(cornerRadius: 18))
                    .focused($focused)
                    .accessibilityLabel("Private note for \(country.name)")
                    .accessibilityIdentifier("journalNoteEditor")
                    .onChange(of: draft) { _, value in
                        if value.unicodeScalars.count > DiscoveryJournal.noteLimit { draft = String(String.UnicodeScalarView(value.unicodeScalars.prefix(DiscoveryJournal.noteLimit))) }
                    }
                VStack(alignment: .leading, spacing: 8) {
                    Label("Only you can see this", systemImage: "lock")
                        .font(.caption).foregroundStyle(Palette.muted)
                    HStack {
                        Button.haptic("Clear note", role: .destructive) { draft = ""; focused = false }
                            .disabled(draft.isEmpty).frame(minHeight: 44)
                            .accessibilityIdentifier("clearJournalNote")
                        Spacer()
                        Text("\(draft.unicodeScalars.count)/\(DiscoveryJournal.noteLimit)")
                            .font(.caption).monospacedDigit().foregroundStyle(Palette.muted)
                    }.font(.subheadline)
                }
            }
            .padding(24).frame(maxWidth: 720).frame(maxWidth: .infinity)
            .background(Palette.paper)
            .navigationTitle(country.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button.haptic("Cancel") { dismiss() }.accessibilityIdentifier("cancelJournalNote") }
                ToolbarItem(placement: .confirmationAction) {
                    Button.haptic("Save") {
                        let previous = journal.note(for: country.id)
                        journal.saveNote(draft, for: country)
                        if previous != journal.note(for: country.id) { Telemetry.shared.record(.noteSaved) }
                        dismiss()
                    }
                        .accessibilityIdentifier("saveJournalNote")
                }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button.haptic("Done") { focused = false } }
            }
            .onAppear {
                guard !loaded else { return }
                Telemetry.shared.record(.noteOpened)
                draft = journal.note(for: country.id)
                loaded = true
            }
            .interactiveDismissDisabled(draft != journal.note(for: country.id))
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
                    Text("A little more local.").scaledFont(size: 21, design: .serif).italic()
                    Text("Small discoveries that make the world feel closer. Find a song, learn a local ritual, and have a better question to ask the next person you meet.")
                    Divider()
                    Text("A world of perspectives").scaledFont(size: 24, design: .serif)
                    Text("The atlas includes 193 UN member states plus Palestine and the Holy See. Borders follow Natural Earth’s cartographic dataset and aren’t a statement of political recognition.")
                    Text("Built for curiosity, with privacy").scaledFont(size: 24, design: .serif)
                    Text("Guest journals stay on this device. With an account, saved countries, private notes and exploration history sync to your account. Friends only see explored countries when sharing is enabled. Sharing starts on for new accounts and can be turned off in Settings. Ask Niche uses Apple Intelligence on supported devices. Apple and Tuneping receive requests for country music charts. WorldNiche doesn’t request your location. Optional analytics and crash reports are off by default. Profile settings include privacy details, export and deletion controls.")
                    Text("Sources & credits").scaledFont(size: 24, design: .serif)
                    Link("Natural Earth · public-domain map data", destination: URL(string: "https://www.naturalearthdata.com/about/terms-of-use/")!)
                    Link("Country data · mledoze/countries · ODbL", destination: URL(string: "https://github.com/mledoze/countries")!)
                    Link("Open Database License", destination: URL(string: "https://opendatacommons.org/licenses/odbl/1-0/")!)
                    Text("Each country opens with a short history and a dated population figure. Its fact changes the next day you visit. Tap Next fact to read another sourced story. Apple Music charts reflect local streams. Where a country has no Apple chart, Tuneping may have a chart of songs played by monitored local radio stations.")
                    Link("Radio chart data by Tuneping", destination: URL(string: "https://tuneping.com/")!)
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
