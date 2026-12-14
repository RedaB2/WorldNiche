import SwiftUI

struct SuggestionSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(SocialStore.self) private var social
    @State private var draft: SuggestionPreferences
    @State private var answers: [TravelChoice]?
    @State private var failed = false
    @State private var turningOff = false
    @State private var showPermission = false
    @State private var showDetails = false
    @AccessibilityFocusState private var focusTitle: Bool
    let workspace: UUID
    let didSave: (Bool) -> Void
    let enabled: Bool

    init(current: SuggestionPreferences?, workspace: UUID, didSave: @escaping (Bool) -> Void) {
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
                            .accessibilityIdentifier("closeStyle")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu("Personal picks", systemImage: "ellipsis.circle") {
                        Button("Turn off personal picks for my account", role: .destructive) {
                            guard social.revokeWhereNextAI(workspace: workspace) else { failed = true; return }
                            didSave(false)
                            dismiss()
                        }.accessibilityIdentifier("revokeAI")
                    }.accessibilityIdentifier("pickOptions")
                }
            }
            .sheet(isPresented: $showPermission) {
                PersonalPicksPermission(workspace: workspace) {
                    showPermission = false
                    commit(draft, grantAI: true)
                }
            }
            .alert("Clear travel style?", isPresented: $turningOff) {
                Button("Clear style", role: .destructive) { commit(nil) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(social.whereNextAIEnabled
                     ? "This clears your style and reactions here and turns off personal picks for your account."
                     : "This clears your style and reactions on this device.")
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
                Text("Clear travel style").frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }.accessibilityIdentifier("resetStyle")
        }
    }

    private var personalization: some View {
        VStack(spacing: 10) {
            Button.haptic {
                if social.whereNextAIEnabled { commit(draft) } else { showPermission = true }
            } label: {
                Text(social.whereNextAIEnabled ? "Save changes" : "Personalize")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(Palette.forest, in: Capsule()).foregroundStyle(.white)
            }
            .buttonStyle(.plain).accessibilityIdentifier("applySuggestions")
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
        }.padding(.top, 12)
    }

    private func commit(_ value: SuggestionPreferences?, grantAI: Bool = false) {
        guard social.saveWhereNext(value, workspace: workspace, grantAI: grantAI) else { failed = true; return }
        didSave(grantAI || (value != nil && social.isGeneratingWhereNext))
        dismiss()
    }
}

struct PersonalPicksPermission: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @State private var expanded = false
    @State private var height: CGFloat = 226
    @State private var approved = false
    let workspace: UUID
    let allow: () -> Void
    var declined: () -> Void = {}

    var body: some View {
        let links = type >= .xxLarge ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 20))
        let actions = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
        ScrollView {
            VStack(spacing: 10) {
                Text("Picks just for you")
                    .scaledFont(size: 27, design: .serif)
                    .accessibilityAddTraits(.isHeader)
                Text("Let our AI partner use your trips, rankings and tastes to suggest places?")
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("aiDisclosure")
                links {
                    Button.haptic {
                        expanded.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Text("AI partner & data")
                            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                .font(.caption2.bold()).accessibilityHidden(true)
                        }.frame(minHeight: 44)
                    }
                    .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                    .accessibilityIdentifier("picksData")
                    if let url = social.privacyPolicyURL {
                        Link("Privacy policy", destination: URL(string: "#where-next", relativeTo: url)?.absoluteURL ?? url)
                            .underline().frame(minHeight: 44).accessibilityIdentifier("picksPrivacy")
                    }
                }
                .font(.footnote.weight(.semibold))
                if expanded {
                    Text("With your permission, OpenAI can receive your travel style answers, interests, budget range, likes, passes, visited countries, rankings, repeat visits, rounded ratings and trip highlights. Turn off personal picks in Travel style to stop sharing updates.")
                        .font(.footnote).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 6)
                        .accessibilityIdentifier("picksDataDetails")
                }
                actions {
                    Button.haptic { dismiss() } label: {
                        Text("Not now").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass).accessibilityIdentifier("cancelAI")
                    Button.haptic {
                        approved = true
                        allow()
                    } label: {
                        Text("Allow").foregroundStyle(Color.white).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent).tint(Palette.forest).accessibilityIdentifier("grantAI")
                }
                .controlSize(.large).font(.headline)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 22).padding(.top, 28).padding(.bottom, 16)
            .frame(maxWidth: 500).frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { height = $0 }
        }
        .frame(idealHeight: height)
        .scrollBounceBehavior(.basedOnSize)
        .background(Palette.paper).foregroundStyle(Palette.pine).tint(Palette.pine)
        .presentationSizing(.form.fitted(horizontal: false, vertical: true))
        .presentationDetents([.height(height)]).presentationDragIndicator(.visible)
        .onDisappear {
            // Both Not now and swiping the sheet away keep ordinary spins available.
            guard !approved, workspace == social.travel.workspaceID else { return }
            social.declinePersonalPicks(workspace: workspace)
            declined()
        }
    }
}

struct StoryPicker: View {
    @EnvironmentObject private var catalog: HistoricalFactCatalog
    @State private var choosingStory = false
    @State private var story: SuggestedStory?
    let country: Country
    let settings: SuggestionPreferences

    var body: some View {
        let options = catalog[country.id].map { SuggestedStory(country: country, fact: $0) }
        if !options.isEmpty {
            Button.haptic(choosingStory ? "Finding a story…" : "Pick a story",
                          systemImage: "book") { choosingStory = true }
                .font(.footnote).frame(minHeight: 44).disabled(choosingStory)
                .task(id: choosingStory) {
                    guard choosingStory else { return }
                    let selected = await SuggestionCompanion.choose(interests: settings.interests, options: options)
                    guard !Task.isCancelled else { return }
                    choosingStory = false
                    let current = options.filter { catalog[$0.country.id].contains($0.fact) }
                    let picked = current.first { $0.id == selected?.id }
                    story = picked ?? current.first
                }
                .sheet(item: $story) { storyReader($0) }
        }
    }

    private func storyReader(_ item: SuggestedStory) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Eyebrow(text: "From the country reading")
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
