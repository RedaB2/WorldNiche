import SwiftUI

struct FriendStampDraft {
    let visit: TravelVisit
    let year: Int?
    let month: Int?
    let styles: [String]
}

struct FriendStampComposer: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    let owner: UUID
    let friend: ExplorerFriend
    let passport: FriendPassport
    let submit: (FriendStampDraft) async -> String?

    @State private var selection: TravelVisit?
    @State private var choosingExcerpt = false
    @State private var excerptVisit: TravelVisit?
    @State private var sending = false
    @State private var error: String?
    @State private var search = ""

    private var travel: TravelStore { social.travel }
    private var recipient: String { ProfileIdentity.displayName(for: friend.displayName) }
    private var available: Bool {
        social.passportOwner == owner && travel.owner == owner && travel.isAvailable &&
        passport.friendId == friend.id && social.friends.contains { $0.id == friend.id && $0.displayName == friend.displayName }
    }

    var body: some View {
        NavigationStack {
            picker
                .navigationTitle("Share a visit").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button.haptic("Cancel") { dismiss() } } }
                .navigationDestination(item: $selection) { visit in
                    if travel.isSynced(visit), let country = CountryRepository.country(id: visit.countryId) {
                        StampOptions(visit: visit, country: country, recipient: recipient, sending: sending, send: send)
                    } else {
                        ContentUnavailableView("Visit changed", systemImage: "arrow.triangle.2.circlepath",
                                               description: Text("Go back and choose a synced visit."))
                    }
                }
        }
        .tint(Palette.pine)
        .privacySensitive()
        .disabled(sending)
        .interactiveDismissDisabled(sending)
        .opacity(available && phase == .active ? 1 : 0)
        .accessibilityHidden(!available || phase != .active)
        .onChange(of: available, initial: true) { if !available { dismiss() } }
        .sheet(item: $excerptVisit) { visit in
            FriendExcerptComposer(visit: visit, owner: owner)
        }
        .alert("Couldn’t confirm sharing", isPresented: Binding(
            get: { error != nil }, set: { if !$0 { error = nil } }
        )) { Button("Close") { dismiss() } } message: { Text(error ?? "") }
    }

    @ViewBuilder private var picker: some View {
        let shared = Set(passport.sent.compactMap(\.visitId))
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = choosingExcerpt ? travel.visits.filter { !$0.memory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } : travel.visits
        let visits = source.filter {
            term.isEmpty || $0.city.localizedStandardContains(term) || $0.travelDate.localizedStandardContains(term)
            || CountryRepository.country(id: $0.countryId)?.name.localizedStandardContains(term) == true
        }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Picker("Share", selection: $choosingExcerpt) {
                    Text("Passport stamp").tag(false)
                    Text("Journal excerpt").tag(true)
                }.pickerStyle(.segmented).accessibilityIdentifier("stampMode")
                    .padding(.bottom, 22).onChange(of: choosingExcerpt) { search = "" }
                Text(choosingExcerpt ? "From your journal" : "For \(recipient)").scaledFont(size: 32, design: .serif)
                    .accessibilityAddTraits(.isHeader)
                Text(choosingExcerpt ? "Pick a memory to share outside WorldNiche." : "Choose a visit, then preview what you’ll share.")
                    .font(.subheadline).foregroundStyle(Palette.muted).padding(.top, 4).padding(.bottom, 18)
                if source.count > 8 || !search.isEmpty {
                    HStack {
                        Image(systemName: "magnifyingglass")
                        TextField("Find a place or date", text: $search)
                        if !search.isEmpty {
                            Button("Clear", systemImage: "xmark.circle.fill") { search = "" }.labelStyle(.iconOnly)
                        }
                    }.padding(.horizontal, 14).frame(minHeight: 44).background(Palette.card, in: Capsule()).padding(.bottom, 12)
                }
                if travel.hasPendingChanges || !travel.canAddSelectedCountries || travel.errorMessage != nil {
                    if travel.isSyncing { ProgressView("Syncing visits…") }
                    else {
                        Button.haptic("Sync journal", systemImage: "arrow.triangle.2.circlepath") {
                            Task { await social.syncTravel() }
                        }.frame(minHeight: 44)
                    }
                }
                if choosingExcerpt && source.isEmpty {
                    ContentUnavailableView("No memories yet", systemImage: "book.closed",
                                           description: Text("Add a memory to a visit in Journal."))
                } else if travel.visits.isEmpty && travel.canAddSelectedCountries {
                    ContentUnavailableView("Your first stamp", systemImage: "book.closed",
                                           description: Text("Log a visit in Passport to share it here."))
                } else if visits.isEmpty && !term.isEmpty {
                    ContentUnavailableView.search(text: term)
                }
                ForEach(visits) { visit in
                    if let country = CountryRepository.country(id: visit.countryId) {
                        visitRow(visit, country: country, shared: shared.contains(visit.id))
                        Divider()
                    }
                }
            }
            .foregroundStyle(Palette.pine).padding(22).frame(maxWidth: 580).frame(maxWidth: .infinity)
        }
        .background(Palette.paper)
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await social.syncTravel() }
        .task { if available && (!travel.canAddSelectedCountries || travel.hasPendingChanges) { await social.syncTravel() } }
    }

    private func visitRow(_ visit: TravelVisit, country: Country, shared: Bool) -> some View {
        let synced = travel.isSynced(visit)
        return Button.haptic {
            if choosingExcerpt { excerptVisit = visit } else { selection = visit }
        } label: {
            HStack(spacing: 14) {
                Text(country.flag).font(.title).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(country.name).scaledFont(size: 21, weight: .medium, design: .serif)
                    Text(visit.city.isEmpty ? visit.travelDate : visit.city + " · " + visit.travelDate)
                        .font(.subheadline).foregroundStyle(Palette.muted)
                }
                Spacer(minLength: 0)
                if choosingExcerpt { Image(systemName: "book").accessibilityHidden(true) }
                else if shared { Label("Shared", systemImage: "checkmark").font(.caption.weight(.medium)) }
                else if !synced { Text("Waiting to sync").font(.caption) }
                else { Image(systemName: "chevron.right").font(.caption.bold()).accessibilityHidden(true) }
            }
            .multilineTextAlignment(.leading).padding(.vertical, 14).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!choosingExcerpt && (shared || !synced))
        .accessibilityIdentifier("stampVisit_\(country.id)")
    }

    private func send(_ draft: FriendStampDraft) {
        guard phase == .active, !sending else { return }
        guard available, selection == draft.visit, travel.isSynced(draft.visit),
              !passport.sent.contains(where: { $0.visitId == draft.visit.id }) else {
            error = "Refresh this passport and choose the visit again."
            return
        }
        sending = true
        Task {
            defer { sending = false }
            guard available, travel.isSynced(draft.visit) else { dismiss(); return }
            error = await submit(draft)
            if error == nil { dismiss() }
        }
    }
}

private struct StampOptions: View {
    enum Precision { case hidden, year, month }

    let visit: TravelVisit
    let country: Country
    let recipient: String
    let sending: Bool
    let send: (FriendStampDraft) -> Void

    @State private var date = Precision.hidden
    @State private var styles = Set<String>()
    @State private var previewing = false

    var body: some View {
        let highlights = visit.styles.compactMap(TravelStyle.init(rawValue:))
        let draft = FriendStampDraft(visit: visit, year: date == .hidden ? nil : visit.year,
            month: date == .month ? visit.month : nil, styles: visit.styles.filter(styles.contains))
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("\(country.flag)  \(country.name)").scaledFont(size: 30, design: .serif)
                    Text(visit.year == nil && highlights.isEmpty
                         ? "Only the country will appear." : "Share the country on its own or add details.")
                        .fixedSize(horizontal: false, vertical: true)
                        .font(.subheadline).foregroundStyle(Palette.muted)
                }
                if let year = visit.year {
                    Picker("Visit date", selection: $date) {
                        Text("No date").tag(Precision.hidden)
                        Text(String(year)).tag(Precision.year)
                        if let month = visit.month {
                            Text("\(TravelVisit.tripCalendar.shortMonthSymbols[month - 1]) \(String(year))").tag(Precision.month)
                        }
                    }.pickerStyle(.segmented).accessibilityIdentifier("stampDate")
                }
                if !highlights.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Eyebrow(text: "Highlights")
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 125))]) {
                            ForEach(highlights) { style in styleButton(style) }
                        }
                    }
                }
                Label("Journal text and photos stay private.", systemImage: "lock")
                    .font(.footnote).foregroundStyle(Palette.muted)
            }
            .foregroundStyle(Palette.pine).padding(22).frame(maxWidth: 580).frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button.haptic { previewing = true } label: {
                Label("Preview", systemImage: "eye").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.large).tint(Palette.forest).foregroundStyle(.white)
            .accessibilityIdentifier("stampPreview")
            .padding(.vertical, 10).padding(.horizontal, 22).frame(maxWidth: 580)
            .frame(maxWidth: .infinity).background(.regularMaterial)
        }
        .background(Palette.paper)
        .navigationTitle("For \(recipient)").navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $previewing) { preview(draft) }
    }

    private func styleButton(_ style: TravelStyle) -> some View {
        let active = styles.contains(style.rawValue)
        return Button.haptic {
            if active { styles.remove(style.rawValue) } else { styles.insert(style.rawValue) }
        } label: {
            Label(style.rawValue, systemImage: active ? "checkmark" : style.symbol)
                .font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(active ? .white : Palette.pine)
                .background(active ? Palette.forest : Palette.card, in: RoundedRectangle(cornerRadius: 14))
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
            .accessibilityIdentifier("stampStyle_\(style.rawValue)")
    }

    private func preview(_ draft: FriendStampDraft) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Label("For \(recipient)", systemImage: "lock.fill").font(.headline)
                VStack(alignment: .leading, spacing: 12) {
                    PassportMap(countries: [country]).accessibilityHidden(true)
                    Text("\(country.flag)  \(country.name)").scaledFont(size: 27, design: .serif)
                    if let year = draft.year {
                        let month = draft.month.map { TravelVisit.tripCalendar.monthSymbols[$0 - 1] + " " } ?? ""
                        Text(month + String(year)).foregroundStyle(PassportMap.gold).font(.subheadline.bold())
                    }
                    if !draft.styles.isEmpty { Text(draft.styles.joined(separator: " · ")).font(.subheadline) }
                }
                .padding(20).foregroundStyle(.white)
                .background(Palette.forest, in: RoundedRectangle(cornerRadius: 22))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("stampPreviewCard")
                Button.haptic { send(draft) } label: {
                    Text(sending ? "Sharing…" : "Share visit")
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).controlSize(.large).tint(Palette.forest).foregroundStyle(.white)
                    .accessibilityIdentifier("stampSubmit")
                Text("Stop sharing anytime in Friends.").font(.footnote).foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity)
            }
            .foregroundStyle(Palette.pine).padding(22).frame(maxWidth: 520).frame(maxWidth: .infinity)
        }
        .background(Palette.paper)
        .navigationTitle("Preview").navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(sending)
    }
}

/// A separate system share. The selected string is the entire payload.
struct FriendExcerptComposer: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    let visit: TravelVisit
    let owner: UUID
    @State private var excerpt: String?
    @State private var preview: String?

    private var available: Bool {
        social.passportOwner == owner && social.travel.owner == owner &&
        social.travel.isAvailable && social.travel.visits.contains(visit)
    }

    var body: some View {
        NavigationStack {
            let lines = Self.excerpts(in: visit.memory)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if let country = CountryRepository.country(id: visit.countryId) {
                        Text("\(country.flag)  \(country.name)").scaledFont(size: 30, design: .serif)
                            .accessibilityAddTraits(.isHeader)
                    }
                    if lines.isEmpty {
                        ContentUnavailableView("No excerpt available", systemImage: "book.closed")
                    } else {
                        Text("Pick one excerpt. Only the selected text leaves WorldNiche.")
                            .font(.subheadline).foregroundStyle(Palette.muted).padding(.bottom, 6)
                        ForEach(lines.indices, id: \.self) { index in
                            excerptButton(lines[index], index: index)
                        }
                    }
                }
                .foregroundStyle(Palette.pine).padding(22).frame(maxWidth: 580).frame(maxWidth: .infinity)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button.haptic { preview = excerpt } label: {
                    Label("Preview", systemImage: "eye").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large).tint(Palette.forest).foregroundStyle(.white)
                .disabled(excerpt == nil).accessibilityIdentifier("excerptPreview")
                .padding(.vertical, 10).padding(.horizontal, 22).frame(maxWidth: 580)
                .frame(maxWidth: .infinity).background(.regularMaterial)
            }
            .background(Palette.paper)
            .navigationTitle("Journal excerpt").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button.haptic("Close") { dismiss() } } }
            .navigationDestination(item: $preview) { text in
                if available { sharePreview(text) }
            }
        }
        .tint(Palette.pine)
        .privacySensitive()
        .disabled(!available || phase != .active)
        .opacity(available && phase == .active ? 1 : 0)
        .accessibilityHidden(!available || phase != .active)
        .onChange(of: available, initial: true) { if !available { dismiss() } }
    }

    private func excerptButton(_ line: String, index: Int) -> some View {
        let selected = excerpt == line
        return Button.haptic { excerpt = selected ? nil : line } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Palette.clay : Palette.muted)
                Text(verbatim: line).font(.body).fontDesign(.serif).lineSpacing(3)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(selected ? Palette.clay.opacity(0.08) : Palette.card, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(selected ? Palette.clay : Palette.line))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("stampExcerpt_\(index)")
    }

    private func sharePreview(_ text: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 10) {
                    Image(systemName: "quote.opening").font(.title).foregroundStyle(Palette.clay).accessibilityHidden(true)
                    Text(verbatim: text).scaledFont(size: 24, design: .serif).lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("excerptText")
                }
                .frame(maxWidth: .infinity, alignment: .leading).editorialCard()
                Text("Choose the recipient in the share sheet. Copies outside WorldNiche can’t be revoked.")
                    .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                ShareLink(item: text) {
                    Label("Share excerpt", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large).tint(Palette.forest).foregroundStyle(.white)
                .accessibilityIdentifier("excerptShare")
            }
            .foregroundStyle(Palette.pine).padding(22).frame(maxWidth: 520).frame(maxWidth: .infinity)
        }
        .background(Palette.paper)
        .navigationTitle("Preview").navigationBarTitleDisplayMode(.inline)
    }

    // Keep each choice a literal slice of the memory, including punctuation.
    // Break long sentences at word boundaries without splitting graphemes.
    private static func excerpts(in memory: String) -> [String] {
        var lines: [String] = []
        var seen: Set<String> = []
        memory.enumerateSubstrings(in: memory.startIndex..<memory.endIndex, options: .bySentences) { _, range, _, _ in
            var rest = memory[range]
            while !rest.isEmpty {
                var scalars = 0
                let chunk = rest.prefix { character in
                    scalars += character.unicodeScalars.count
                    return scalars <= 240
                }
                guard !chunk.isEmpty else { rest = rest.dropFirst(); continue }
                var end = chunk.endIndex
                if end < rest.endIndex, let gap = chunk.lastIndex(where: \.isWhitespace) {
                    end = chunk.index(after: gap)
                }
                let line = rest[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
                if !line.isEmpty, seen.insert(line).inserted { lines.append(line) }
                rest = rest[end...]
            }
        }
        return lines
    }
}
