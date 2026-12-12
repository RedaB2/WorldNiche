import SwiftUI

struct SuggestionsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(SocialStore.self) private var social
    @EnvironmentObject private var catalog: HistoricalFactCatalog
    @State private var signals: [String: ReviewSignal] = [:]
    @State private var edition = Int(Date.now.timeIntervalSince1970 / 86_400)
    @State private var limit = 4
    @State private var editing = false
    @State private var detail: Country?
    @State private var failedToSave = false
    @State private var choosingStory = false
    @State private var story: SuggestedStory?
    @State private var usedFallback = false

    private var preferences: SuggestionPreferences? {
        SuggestionPreferences.read(social.travel.suggestionSettings)
    }

    private var reviewOwner: UUID? {
        guard preferences != nil, social.isSignedIn, !social.deletionPending else { return nil }
        return social.travel.owner
    }

    var body: some View {
        let owner = social.travel.owner
        let settings = preferences
        let ranked = TravelSuggestions.ranked(preferences: settings, visits: social.travel.visits,
                                               personalOrder: social.travel.rankedCountryIDs, evidence: signals, seed: edition)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    introduction(settings)
                    if ranked.isEmpty {
                        ContentUnavailableView("No new places left", systemImage: "globe.americas",
                            description: Text("You’ve visited or passed on every country. You can clear your feedback in Preferences."))
                    } else {
                        if let settings { companion(settings, places: Array(ranked.prefix(4))) }
                        let columns = typeSize.isAccessibilitySize
                            ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 294), spacing: 16, alignment: .top)]
                        LazyVGrid(columns: columns, spacing: 16) {
                            ForEach(ranked.prefix(limit)) { place in
                                card(place, settings: settings, owner: owner)
                            }
                        }
                        if limit < ranked.count {
                            Button.haptic("More ideas", systemImage: "arrow.down") { limit += 4 }
                                .frame(maxWidth: .infinity, minHeight: 44).font(.subheadline.weight(.semibold))
                        }
                    }
                }
                .padding(20).frame(maxWidth: 820).frame(maxWidth: .infinity)
            }
            .background(Palette.paper)
            .navigationTitle("Where next?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button.haptic("Close", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly)
                }
            }
            .sheet(isPresented: $editing) {
                SuggestionSettingsView(current: settings) { value in
                    guard save(value, owner: owner) else { return false }
                    limit = 4
                    return true
                }
            }
            .sheet(item: $detail) { country in CountryDetailView(country: country) }
            .sheet(item: $story) { item in
                storyReader(item)
            }
            .alert("Couldn’t save feedback on this device.", isPresented: $failedToSave) {
                Button("OK", role: .cancel) {}
            }
        }
        .tint(Palette.pine)
        .foregroundStyle(Palette.pine)
        .task(id: reviewOwner) {
            signals = [:]
            guard let id = reviewOwner, let api = social.api,
                  let fresh = try? await api.reviewSignals(owner: id),
                  !Task.isCancelled, reviewOwner == id else { return }
            signals = fresh
        }
    }

    private func introduction(_ settings: SuggestionPreferences?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(settings == nil ? "Follow your curiosity." : "Ideas for your next trip.")
                .scaledFont(size: 32, design: .serif).tracking(-0.8).accessibilityAddTraits(.isHeader)
            if let settings {
                if let budget = settings.budget {
                    let hasCosts = signals.values.contains { $0.costReport(budget: budget) != nil }
                    Text(hasCosts
                         ? "Cost impressions come from travelers who visited this year or last year."
                         : "No recent cost reports available. These picks are based on your taste.")
                        .font(.footnote).foregroundStyle(Palette.muted)
                }
            } else {
                Text("A fresh mix each day. Personalize it with your favorite ways to travel.")
                    .font(.subheadline).foregroundStyle(Palette.muted)
            }
            Button.haptic { editing = true } label: {
                Label(settings == nil ? "Personalize picks" : "Preferences", systemImage: "slider.horizontal.3")
                    .font(.subheadline.weight(.semibold)).padding(.horizontal, 18).frame(minHeight: 44)
                    .foregroundStyle(settings == nil ? Color.white : Palette.pine)
                    .background(settings == nil ? Palette.forest : Palette.pine.opacity(0.08), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("suggestionPreferences")
        }
    }

    private func card(_ place: PlaceSuggestion, settings: SuggestionPreferences?, owner: UUID?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Button.haptic { detail = place.country } label: {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(place.country.flag).font(.title2).accessibilityHidden(true)
                        Text(place.country.name).scaledFont(size: 24, design: .serif)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(Palette.muted)
                    }
                    if let first = place.themes.first {
                        Label(place.themes.prefix(3).map(\.rawValue).joined(separator: " · "), systemImage: first.symbol)
                            .font(.footnote.weight(.semibold))
                    }
                    Text(place.reason).font(.subheadline).foregroundStyle(Palette.muted)
                    if let cost = place.cost {
                        Text(cost).font(.footnote.weight(.medium))
                    }
                }
                .multilineTextAlignment(.leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("suggestedCountry_\(place.id)")
            if let settings {
                Divider()
                let liked = settings.feedback[place.id] == true
                HStack(spacing: 12) {
                    Button.haptic {
                        respond(to: place, with: liked ? nil : true, settings: settings, owner: owner)
                    } label: {
                        Label(liked ? "Liked" : "More like this", systemImage: liked ? "hand.thumbsup.fill" : "hand.thumbsup")
                            .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("moreLike_\(place.id)")
                    Spacer(minLength: 0)
                    Button.haptic {
                        respond(to: place, with: false, settings: settings, owner: owner)
                    } label: {
                        Label("Pass", systemImage: "hand.thumbsdown").frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("pass_\(place.id)")
                }
                .font(.subheadline.weight(.medium)).buttonStyle(.plain)
                .padding(.vertical, -6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .editorialCard()
    }

    private func respond(to place: PlaceSuggestion, with feedback: Bool?,
                         settings: SuggestionPreferences, owner: UUID?) {
        var next = settings
        next.feedback[place.id] = feedback
        if !save(next, owner: owner) { failedToSave = true }
    }

    private func save(_ value: SuggestionPreferences?, owner: UUID?) -> Bool {
        guard owner == social.travel.owner, !social.deletionPending else { return false }
        guard let value else { return social.travel.setSuggestionSettings(nil) }
        guard let data = try? JSONEncoder().encode(value) else { return false }
        return social.travel.setSuggestionSettings(data)
    }

    @ViewBuilder private func companion(_ settings: SuggestionPreferences, places: [PlaceSuggestion]) -> some View {
        if !settings.interests.isEmpty && SuggestionCompanion.available {
            let options = places.flatMap { place in
                catalog[place.id].prefix(2).map { SuggestedStory(country: place.country, fact: $0) }
            }
            if !options.isEmpty {
                Button.haptic { choosingStory = true } label: {
                    HStack(spacing: 12) {
                        if choosingStory { ProgressView() } else { Image(systemName: "sparkles") }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(choosingStory ? "Finding a story…" : "Pick a story for me")
                                .font(.subheadline.weight(.semibold))
                            Text("Apple Intelligence · On this device").font(.caption).foregroundStyle(Palette.muted)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .frame(minHeight: 44)
                }
                .buttonStyle(.plain).disabled(choosingStory)
                .task(id: choosingStory) {
                    guard choosingStory else { return }
                    let selected = await SuggestionCompanion.choose(interests: settings.interests, options: options)
                    guard !Task.isCancelled else { return }
                    choosingStory = false
                    guard preferences == settings, detail == nil, !editing else { return }
                    let current = options.filter { catalog[$0.country.id].contains($0.fact) }
                    let picked = current.first { $0.id == selected?.id }
                    usedFallback = picked == nil
                    story = picked ?? current.first
                }
            }
        }
    }

    private func storyReader(_ item: SuggestedStory) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Eyebrow(text: usedFallback ? "From your shortlist" : "Picked by Apple Intelligence")
                    Text(item.country.flag + "  " + item.country.name).font(.headline)
                    Text(item.fact.title).scaledFont(size: 32, design: .serif)
                    Text(item.fact.body).lineSpacing(5)
                    Link(destination: item.fact.sourceURL) {
                        Label(item.fact.sourceName, systemImage: "arrow.up.right.square").font(.subheadline)
                    }
                }
                .padding(24).frame(maxWidth: 620)
            }
            .frame(maxWidth: .infinity)
            .background(Palette.paper)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { story = nil } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct SuggestionSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: SuggestionPreferences
    @State private var failed = false
    @State private var turningOff = false
    let enabled: Bool
    let save: (SuggestionPreferences?) -> Bool

    init(current: SuggestionPreferences?, save: @escaping (SuggestionPreferences?) -> Bool) {
        enabled = current != nil
        _draft = State(initialValue: current ?? SuggestionPreferences())
        self.save = save
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Rank new places on this device using countries you visited, your rankings, ratings, trip styles and feedback. Notes, cities and photos stay out of recommendations.")
                        .font(.subheadline)
                }
                Section("Interests") {
                    ForEach(TravelStyle.allCases) { style in
                        Button.haptic {
                            if !draft.interests.insert(style).inserted { draft.interests.remove(style) }
                        } label: {
                            HStack {
                                Label(style.rawValue, systemImage: style.symbol)
                                Spacer()
                                if draft.interests.contains(style) { Image(systemName: "checkmark") }
                            }.frame(minHeight: 32).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("interest_\(style.rawValue)")
                        .accessibilityAddTraits(draft.interests.contains(style) ? .isSelected : [])
                    }
                }
                Section {
                    Picker("Preferred cost", selection: $draft.budget) {
                        Text("Any").tag(Int?.none)
                        Text("$").tag(Int?.some(1))
                        Text("Up to $$").tag(Int?.some(2))
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Budget")
                } footer: {
                    Text("Signed-in picks favor your budget when at least three recent reviewers report costs. Costs reflect traveler impressions.")
                }
                if enabled {
                    Section {
                        if !draft.feedback.isEmpty {
                            Button("Clear feedback (\(draft.feedback.count))") { draft.feedback = [:] }
                        }
                        Button("Turn off personalization", role: .destructive) { turningOff = true }
                    }
                }
            }
            .scrollContentBackground(.hidden).background(Palette.paper)
            .navigationTitle("Travel preferences").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(enabled ? "Save" : "Personalize") { commit(draft) }
                        .accessibilityIdentifier("applySuggestions")
                }
            }
            .confirmationDialog("Erase your interests, budget and feedback on this device?", isPresented: $turningOff, titleVisibility: .visible) {
                Button("Turn off and erase", role: .destructive) { commit(nil) }
            }
            .alert("Couldn’t save preferences on this device.", isPresented: $failed) { Button("OK", role: .cancel) {} }
        }
    }

    private func commit(_ value: SuggestionPreferences?) {
        if save(value) { dismiss() } else { failed = true }
    }
}
