import SwiftUI

struct SuggestionSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(SocialStore.self) private var social
    @State private var draft: SuggestionPreferences
    @State private var answers: [TravelChoice]?
    @State private var failed = false
    @State private var turningOff = false
    @State private var showAI = false
    @State private var showDetails = false
    @AccessibilityFocusState private var focusTitle: Bool
    let workspace: UUID
    let didSave: () -> Void
    let enabled: Bool

    init(current: SuggestionPreferences?, workspace: UUID, didSave: @escaping () -> Void) {
        enabled = current != nil
        _draft = State(initialValue: current ?? SuggestionPreferences())
        _answers = State(initialValue: current == nil ? [] : nil)
        self.workspace = workspace
        self.didSave = didSave
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    if let answers {
                        question(answers).id(answers.count)
                            .transition(.opacity)
                    } else {
                        profile
                    }
                }
                .padding(22).frame(maxWidth: 540).frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(Palette.paper)
            .foregroundStyle(Palette.pine)
            .navigationTitle("Travel style")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if let answers, !answers.isEmpty {
                        Button.haptic("Back", systemImage: "chevron.left") {
                            step(Array(answers.dropLast()))
                        }.labelStyle(.iconOnly)
                    } else {
                        Button.haptic("Cancel", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly)
                    }
                }
            }
            .sheet(isPresented: $showAI) { permission }
            .alert("Turn off personalization?", isPresented: $turningOff) {
                Button("Turn off and erase", role: .destructive) { commit(nil) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(social.whereNextAIEnabled
                     ? "Clear this device’s style and feedback. Turn off personal AI picks for your account when connected."
                     : "Clear this device’s style and feedback. To stop personal AI picks on other devices, open Personalize with OpenAI.")
            }
            .alert("Couldn’t save preferences on this device.", isPresented: $failed) { Button("OK", role: .cancel) {} }
            .onChange(of: social.travel.workspaceID) { dismiss() }
        }
        .tint(Palette.pine)
        .presentationDetents(enabled ? [.large] : [.fraction(0.78), .large])
        .presentationDragIndicator(.visible)
    }

    private func step(_ values: [TravelChoice]) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.23)) {
            if values.count == TravelQuestion.all.count {
                draft.answers = values
                answers = nil
            } else {
                answers = values
            }
        }
    }

    private func question(_ values: [TravelChoice]) -> some View {
        let question = TravelQuestion.all[values.count]
        return VStack(spacing: 24) {
            HStack(spacing: 7) {
                ForEach(TravelQuestion.all.indices, id: \.self) { index in
                    Capsule().fill(index <= values.count ? Palette.clay : Palette.line)
                        .frame(height: 4)
                }
            }
            .accessibilityHidden(true)
            VStack(spacing: 12) {
                Eyebrow(text: "Choice \(values.count + 1) of \(TravelQuestion.all.count)")
                Text(question.title).scaledFont(size: 34, design: .serif).tracking(-0.8)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 12)
            .accessibilityElement(children: .combine)
            .accessibilityFocused($focusTitle)
            .accessibilityAddTraits(.isHeader)
            .onAppear { focusTitle = true }
            VStack(spacing: 14) {
                ForEach(question.choices) { choice in
                    Button.haptic { step(values + [choice]) } label: {
                        HStack(spacing: 15) {
                            Image(systemName: choice.symbol)
                                .font(.title2).foregroundStyle(Palette.clay)
                                .frame(width: 44, height: 44)
                                .background(Palette.clay.opacity(0.09), in: Circle())
                            VStack(alignment: .leading, spacing: 5) {
                                Text(choice.title).font(.headline)
                                Text(choice.detail).font(.subheadline).foregroundStyle(Palette.muted)
                            }.fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .multilineTextAlignment(.leading)
                        .editorialCard()
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("choose_\(choice.id)")
                }
            }
            Button.haptic(enabled ? "Back to preferences" : "Skip to preferences") { answers = nil }
                .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                .accessibilityIdentifier("skipStyle")
        }
    }

    @ViewBuilder private var profile: some View {
        if let persona = draft.persona {
            VStack(spacing: 10) {
                Image(systemName: persona.symbol)
                    .font(.system(size: 32, weight: .medium))
                    .foregroundStyle(Palette.clay)
                    .frame(width: 80, height: 80)
                    .background(Palette.clay.opacity(0.07), in: Circle())
                    .overlay(Circle().inset(by: 5).stroke(Palette.clay.opacity(0.6),
                        style: StrokeStyle(lineWidth: 1, dash: [2, 3])))
                    .accessibilityHidden(true)
                Text(persona.title).scaledFont(size: 34, design: .serif).tracking(-1)
                    .accessibilityIdentifier("travelPersona")
                    .accessibilityFocused($focusTitle)
                    .onAppear { focusTitle = true }
                Text(persona.detail).font(.body)
            }.multilineTextAlignment(.center)
        }
        Button.haptic(draft.persona == nil ? "Find my style" : "Retake the quiz", systemImage: "safari") {
            step([])
        }
        .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
        .accessibilityIdentifier("retakeStyle")

        personalization

        DisclosureGroup(isExpanded: $showDetails) {
            interests
        } label: {
            Label("Interests & budget", systemImage: "slider.horizontal.3")
                .font(.headline).frame(minHeight: 44)
        }
        .accessibilityIdentifier("showInterests")
        .padding(18).background(Palette.card, in: RoundedRectangle(cornerRadius: 22))
        if !draft.feedback.isEmpty {
            Button("Clear feedback (\(draft.feedback.count))") { draft.feedback = [:] }
                .accessibilityIdentifier("clearFeedback")
        }
        if enabled {
            Button(role: .destructive) { turningOff = true } label: {
                Text("Turn off personalization").frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }.accessibilityIdentifier("resetStyle")
        }
    }

    private var personalization: some View {
        let personalAI = social.whereNextAIEnabled
        return VStack(spacing: 10) {
            Text(personalAI
                 ? "OpenAI uses your travel style and trip history to personalize your picks."
                 : "Where next? starts with a collection curated with OpenAI. It uses no personal data.")
                .font(.footnote).foregroundStyle(Palette.muted)
                .accessibilityIdentifier("pickPrivacy")
            if !personalAI {
                Text("Choose how to use your preferences, visits, rankings, ratings, trip styles and feedback.")
                    .font(.footnote).foregroundStyle(Palette.muted)
            }
            Button.haptic {
                if personalAI { commit(draft) } else { showAI = true }
            } label: {
                Text(personalAI ? "Save changes" : "Personalize with OpenAI")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(Palette.forest, in: Capsule()).foregroundStyle(.white)
            }
            .buttonStyle(.plain).accessibilityIdentifier(personalAI ? "applySuggestions" : "aiPreferences")
            if personalAI {
                Button.haptic("Manage OpenAI personalization") { showAI = true }
                    .frame(minHeight: 44).accessibilityIdentifier("aiPreferences")
            } else {
                Button.haptic(enabled ? "Save changes on this device" : "Personalize on this device") { commit(draft) }
                    .frame(minHeight: 44).accessibilityIdentifier("applySuggestions")
            }
            if let status = social.whereNextAIStatus {
                Text(status).font(.footnote).foregroundStyle(Palette.muted)
                    .accessibilityIdentifier("aiStatus")
            }
        }
        .multilineTextAlignment(.center)
    }

    private var interests: some View {
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 125))], alignment: .leading) {
                ForEach(TravelStyle.allCases) { style in
                    let selected = draft.interests.contains(style)
                    Button.haptic {
                        if !draft.interests.insert(style).inserted { draft.interests.remove(style) }
                    } label: {
                        Label(style.rawValue, systemImage: selected ? "checkmark" : style.symbol)
                            .font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(selected ? .white : Palette.pine)
                            .background(selected ? Palette.forest : Palette.line, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("interest_\(style.rawValue)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            Picker("Preferred cost", selection: $draft.budget) {
                Text("Any").tag(Int?.none)
                Text("$").tag(Int?.some(1))
                Text("Up to $$").tag(Int?.some(2))
            }
            .pickerStyle(.segmented)
            Text("Local picks use your budget when at least three recent travelers report costs.")
                .font(.footnote).foregroundStyle(Palette.muted)
        }.padding(.top, 12)
    }

    private var permission: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(social.whereNextAIEnabled ? "Personal AI picks are on" : "Let OpenAI personalize your picks?")
                        .scaledFont(size: 30, design: .serif)
                    Text("With your permission, WorldNiche asks OpenAI to rank countries for you as your preferences and trips change. Spins still work offline.")
                    Text("This shares your travel quiz choices, interests, budget, likes, passes, visited and ranked countries, repeat trips, ratings and trip styles. Your name, account ID, cities, dates, notes and photos stay out of the request to OpenAI.")
                        .accessibilityIdentifier("aiDisclosure")
                    Text("Private picks expire after 7 days. Turning off personal AI picks clears them online when connected. Sent requests can’t be recalled. OpenAI may keep security logs for up to 30 days, longer in limited cases.")
                        .font(.footnote).foregroundStyle(Palette.muted)
                    if !social.whereNextAIEnabled {
                        Button.haptic {
                            showAI = false
                            commit(draft, grantAI: true)
                        } label: {
                            Text("Allow OpenAI and save").font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 54)
                                .background(Palette.forest, in: Capsule()).foregroundStyle(.white)
                        }
                        .buttonStyle(.plain).accessibilityIdentifier("grantAI")
                    }
                    Button("Turn off personal AI picks for my account", role: .destructive) {
                        showAI = false
                        guard social.revokeWhereNextAI(workspace: workspace) else { failed = true; return }
                        didSave()
                    }.frame(maxWidth: .infinity, minHeight: 44).accessibilityIdentifier("revokeAI")
                }
                .padding(24).frame(maxWidth: 520)
            }
            .frame(maxWidth: .infinity).background(Palette.paper).foregroundStyle(Palette.pine)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showAI = false }.accessibilityIdentifier("cancelAI")
                }
            }
        }
    }

    private func commit(_ value: SuggestionPreferences?, grantAI: Bool = false) {
        guard social.saveWhereNext(value, ai: grantAI || social.whereNextAIEnabled,
                                   workspace: workspace, grantAI: grantAI) else { failed = true; return }
        didSave()
        dismiss()
    }
}

struct StoryPicker: View {
    @EnvironmentObject private var catalog: HistoricalFactCatalog
    @State private var choosingStory = false
    @State private var story: SuggestedStory?
    @State private var usedFallback = false
    let country: Country
    let settings: SuggestionPreferences

    var body: some View {
        let options = catalog[country.id].map { SuggestedStory(country: country, fact: $0) }
        if !options.isEmpty {
            Button.haptic(choosingStory ? "Finding a story…" : "Pick a story · Apple Intelligence",
                          systemImage: "book") { choosingStory = true }
                .font(.footnote).frame(minHeight: 44).disabled(choosingStory)
                .task(id: choosingStory) {
                    guard choosingStory else { return }
                    let selected = await SuggestionCompanion.choose(interests: settings.interests, options: options)
                    guard !Task.isCancelled else { return }
                    choosingStory = false
                    let current = options.filter { catalog[$0.country.id].contains($0.fact) }
                    let picked = current.first { $0.id == selected?.id }
                    usedFallback = picked == nil
                    story = picked ?? current.first
                }
                .sheet(item: $story) { storyReader($0) }
        }
    }

    private func storyReader(_ item: SuggestedStory) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Eyebrow(text: usedFallback ? "From the country reading" : "Picked by Apple Intelligence")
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
