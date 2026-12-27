import SwiftUI

struct DailyQuizView: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showingStreak = false
    @State private var displayedResult: QuizResult?
    var openCountry: (Country) -> Void
    private var quiz: DailyQuizStore { social.quiz }
    private var result: QuizResult? { displayedResult ?? quiz.result }
    private var streak: Int { result?.streak ?? quiz.streak }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(spacing: 20) {
                    if let result, let country = CountryRepository.country(id: result.question.answer) {
                        QuizArrival(country: country, question: result.question, attempt: result.attempt, streak: result.streak,
                                    openCountry: { openCountry(country) }, back: { dismiss() })
                            .onAppear { displayedResult = result }
                            .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: 14)))
                    } else if let q = quiz.question {
                        question(q)
                    } else {
                        Text("Today’s question is unavailable.").font(.headline)
                        Button.haptic("Try again") {
                            Telemetry.shared.record(.quizRetried)
                            Task { await quiz.refresh(api: social.api) }
                        }
                        .foregroundStyle(Crossing.gold)
                        .onAppear { Telemetry.shared.failure(.quizLoad, kind: .unavailable) }
                    }
                }
                .padding(.horizontal, 23).padding(.vertical, 26)
                .frame(maxWidth: 520).frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .id(result?.question.day ?? "question-\(quiz.day)")
            .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: result != nil)
        }
        .foregroundStyle(Crossing.cream)
        .background(CrossingSky())
        .sheet(isPresented: $showingStreak) { QuizStreakView(allowOffer: false) }
    }

    private var header: some View {
        HStack {
            Button.haptic { dismiss() } label: { CrossingControl(icon: "chevron.left") }
                .accessibilityLabel("Close")
                .accessibilityIdentifier("quizClose")
                .frame(minWidth: 60, alignment: .leading)
            Text("Daily quiz")
                .font(.headline)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
            Button.haptic {
                Telemetry.shared.record(.streakOpened)
                showingStreak = true
            } label: {
                Label("\(streak)", systemImage: "flame.fill")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(Crossing.gold)
                    .padding(.horizontal, 10).frame(minWidth: 60, minHeight: 44)
                    .background(Crossing.glass, in: Capsule())
                    .overlay(Capsule().strokeBorder(Crossing.muted.opacity(0.35)))
            }
            .accessibilityLabel("\(streak)-day streak")
            .accessibilityIdentifier("quizStreak")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20).padding(.top, 14)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func question(_ q: QuizQuestion) -> some View {
        VStack(spacing: 20) {
            QuizCompass()
            let format = Date.FormatStyle(timeZone: .gmt)
            Text((quiz.now.formatted(format.weekday(.wide)) + " · " + quiz.now.formatted(format.month(.wide).day())).uppercased())
                .scaledFont(size: 11, weight: .medium, design: .monospaced).tracking(1.5)
                .foregroundStyle(Crossing.gold)
                .multilineTextAlignment(.center)
            Text(q.nightPrompt)
                .scaledFont(size: 33, design: .serif).tracking(-0.9)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(q.prompt)
                .accessibilityIdentifier("quizQuestion")
                .padding(.bottom, 8)
            VStack(spacing: 12) {
                ForEach(Array(q.options.enumerated()), id: \.element) { index, code in
                    if let country = CountryRepository.country(id: code) {
                        Button.haptic { submit(code, for: q) } label: {
                            HStack(spacing: 14) {
                                Text(["A", "B", "C", "D"][index]).font(.subheadline.monospaced())
                                    .foregroundStyle(Crossing.gold)
                                    .padding(5).frame(minWidth: 32, minHeight: 32)
                                    .overlay(Circle().strokeBorder(Crossing.gold.opacity(0.62)))
                                Text(country.name).font(.body.weight(.medium))
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right").font(.footnote)
                                    .foregroundStyle(Crossing.gold).accessibilityHidden(true)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 11).frame(minHeight: 62)
                            .background(Crossing.glass.opacity(0.95), in: RoundedRectangle(cornerRadius: 16))
                            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Crossing.muted.opacity(0.43)))
                            .contentShape(RoundedRectangle(cornerRadius: 16))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("quizChoice-\(code)")
                        .disabled(quiz.submitting || social.deletionPending)
                    }
                }
            }
            if quiz.submitting { ProgressView("Checking answer").tint(Crossing.gold) }
            if let message = quiz.message { Text(message).foregroundStyle(Crossing.gold) }
            Text("One guess keeps your streak.\nA correct answer earns one point.")
                .font(.footnote).foregroundStyle(Crossing.muted)
                .multilineTextAlignment(.center).lineSpacing(3).padding(.top, 5)
        }
    }

    private func submit(_ code: String, for q: QuizQuestion) {
        Task {
            guard quiz.question?.id == q.id, quiz.today == nil, !quiz.submitting, !social.deletionPending else { return }
            let owner = quiz.owner
            Telemetry.shared.record(.quizSubmitted)
            if await quiz.answer(code, question: q, api: social.api) != nil {
                Telemetry.shared.record(.quizCompleted)
            } else if quiz.owner == owner, quiz.day == q.day, quiz.message != nil, !Task.isCancelled {
                Telemetry.shared.failure(.quizSubmit, kind: .unavailable)
            }
        }
    }
}

private extension QuizQuestion {
    // Some questions concern legislative seats, multiple capitals or historical
    // events. Only restate questions whose wording supports the same claim.
    var capitalInPrompt: String? {
        let start = "Which country has ", end = " as its capital?"
        guard prompt.hasPrefix(start), prompt.hasSuffix(end) else { return nil }
        return String(prompt.dropFirst(start.count).dropLast(end.count))
    }

    var nightPrompt: AttributedString {
        var result = AttributedString(prompt)
        if let capitalInPrompt, let range = result.range(of: capitalInPrompt) {
            result[range].inlinePresentationIntent = .emphasized
            result[range].foregroundColor = Crossing.gold
        }
        return result
    }
}

private struct QuizCompass: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var settled = false

    var body: some View {
        Canvas { context, size in
            context.translateBy(x: size.width / 2, y: size.height / 2)
            let brass = GraphicsContext.Shading.color(Crossing.gold)
            for radius in [32.0, 44.0] {
                context.stroke(Path(ellipseIn: CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius)),
                               with: brass, lineWidth: 0.7)
            }
            for tick in 0..<48 {
                var mark = Path()
                mark.move(to: CGPoint(x: 0, y: -41))
                mark.addLine(to: CGPoint(x: 0, y: tick.isMultiple(of: 3) ? -35 : -38))
                context.stroke(mark, with: brass, lineWidth: 1)
                if tick.isMultiple(of: 6) {
                    for side in [-7.0, 7.0] {
                        var point = Path()
                        point.move(to: CGPoint(x: 0, y: -53))
                        point.addLine(to: CGPoint(x: side, y: -7))
                        point.addLine(to: .zero)
                        point.closeSubpath()
                        if side > 0 { context.fill(point, with: brass) }
                        context.stroke(point, with: brass, lineWidth: 1)
                    }
                }
                context.rotate(by: .degrees(7.5))
            }
            context.fill(Path(ellipseIn: CGRect(x: -4, y: -4, width: 8, height: 8)), with: .color(Crossing.ink))
        }
        .frame(width: 108, height: 108)
        .rotationEffect(.degrees(settled || reduceMotion ? 17 : -95))
        .onAppear { withAnimation(.spring(duration: 1.15, bounce: 0.35)) { settled = true } }
        .accessibilityHidden(true)
    }
}

private struct QuizArrival: View {
    let country: Country
    let question: QuizQuestion
    let attempt: QuizAttempt
    let streak: Int
    let openCountry: () -> Void
    let back: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turning = false
    @State private var landed = false
    @AccessibilityFocusState private var outcomeFocused: Bool

    private var guess: Country? { CountryRepository.country(id: attempt.choice) }

    private var explanation: String {
        let answer = question.capitalInPrompt.map { "\($0) is the capital of \(country.nameInSentence)." }
            ?? "\(question.prompt)\n\(country.name)"
        guard !attempt.correct, let guess else { return answer }
        return answer + " Your guess was \(guess.nameInSentence)."
    }

    var body: some View {
        VStack(spacing: 22) {
            Text(attempt.correct ? "CORRECT · +1 POINT" : "TODAY’S ANSWER")
                .scaledFont(size: 12, weight: .bold, design: .monospaced)
                .tracking(1.5).foregroundStyle(Crossing.clay)
            arrivalGlobe
            Text(attempt.correct ? "You got it!" : country.name)
                .scaledFont(size: 35, design: .serif).tracking(-1)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("quizResultTitle")
                .accessibilityLabel(attempt.correct ? "Correct. You got it!" : "Incorrect. Today’s answer is \(country.nameInSentence).")
                .accessibilityFocused($outcomeFocused)
                .onAppear { outcomeFocused = true }
            Text(explanation)
                .accessibilityIdentifier("quizExplanation")
                .foregroundStyle(Crossing.ink.opacity(0.84))
            Label("\(streak)-day streak · See you tomorrow", systemImage: "flame.fill")
                .font(.footnote.weight(.semibold)).foregroundStyle(Crossing.clay)
            Button.haptic(action: openCountry) {
                HStack {
                    Text("Explore \(country.name)")
                    Image(systemName: "arrow.right").accessibilityHidden(true)
                }
                .padding(.horizontal, 14).padding(.vertical, 11)
                .frame(maxWidth: .infinity, minHeight: 54)
                .foregroundStyle(Crossing.cream)
                .background(Crossing.ink, in: Capsule())
            }
            .font(.body.weight(.medium))
            .accessibilityIdentifier("quizExploreCountry")
            Button.haptic("Back to Explore", action: back)
                .font(.headline)
                .frame(minHeight: 44)
                .accessibilityIdentifier("quizBackToExplore")
        }
        .buttonStyle(.plain)
        .multilineTextAlignment(.center)
        .foregroundStyle(Crossing.ink)
        .padding(.horizontal, 22).padding(.vertical, 40)
        .frame(maxWidth: .infinity)
        .background(Crossing.paper, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Crossing.gold, lineWidth: 2))
        .sensoryFeedback(.impact(weight: .light), trigger: landed)
    }

    private var arrivalGlobe: some View {
        let start = attempt.correct ? CountryRepository.country(id: "MA") : guess
        return WorldGlobeView(countries: CountryRepository.countries, selectedCountry: turning || reduceMotion ? country : start,
                       spinToken: turning ? 1 : 0, allowsCountrySelection: false, mode: .quiz,
                       onSpinFinished: { landed = true }, onSelect: { _ in })
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .aspectRatio(1, contentMode: .fit).frame(maxWidth: 245)
            .overlay {
                Circle().inset(by: 12).stroke(Color(red: 0.78, green: 0.52, blue: 0.16), lineWidth: 1)
            }
            .overlay(alignment: .bottomTrailing) {
                if landed || reduceMotion {
                    StampBookArtwork(country: country, index: 3, ground: Crossing.paper)
                        .frame(width: 94).rotationEffect(.degrees(6))
                        .shadow(color: .black.opacity(0.2), radius: 4, y: 3)
                        .transition(.scale(scale: 1.35).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? nil : .spring(duration: 0.44, bounce: 0.27), value: landed)
            .task(id: reduceMotion) {
                if reduceMotion {
                    turning = true
                    landed = true
                    return
                }
                guard !turning else { return }
                do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
                turning = true
            }
    }
}

struct QuizStreakView: View {
    var allowOffer = true
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    @State private var sharing: QuizQuestion?
    @Environment(\.dynamicTypeSize) private var type
    private var quiz: DailyQuizStore { social.quiz }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Label("\(quiz.streak)-day streak", systemImage: "flame.fill")
                        .scaledFont(size: 32, design: .serif).foregroundStyle(Palette.clay)
                    VStack(alignment: .leading, spacing: 16) {
                        Eyebrow(text: "This week")
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0)), count: type.isAccessibilitySize ? 4 : 7),
                                  spacing: 16) {
                            ForEach(QuizClock.week(quiz.now), id: \.self) { date in
                                let hit = quiz.attempts[QuizClock.key(date)] != nil
                                let format = Date.FormatStyle(timeZone: .gmt)
                                VStack(spacing: 9) {
                                    Text(date.formatted(format.weekday(.narrow))).font(.caption.bold())
                                    Image(systemName: hit ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(hit ? Palette.clay : Palette.muted)
                                }.frame(maxWidth: .infinity)
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel(date.formatted(format.weekday(.wide)) + (hit ? ", completed" : ", incomplete"))
                            }
                        }
                        Text("A new quiz opens at midnight UTC.").font(.footnote).foregroundStyle(Palette.muted)
                    }.editorialCard()
                    if allowOffer, QuizNotifications.shared.canSuggest(social) {
                        QuizReminderOffer().id(quiz.owner)
                    }
                    Text("Friends leaderboard").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Text("Correct answers this week · Monday to Sunday").font(.footnote).foregroundStyle(Palette.muted)
                    if social.needsProfileSetup {
                        Text("Set up your profile and add friends to compare scores.")
                        CommunitySettingsButton()
                    } else if !social.hasLoadedProfile && social.profile == nil {
                        ProfileLoadStatus()
                    } else if social.profile?.communityRestricted == true {
                        Text("Sharing is paused. Contact support in Settings.")
                        CommunitySettingsButton()
                    } else if social.profile?.shareExploration != true {
                        Text("Your score is private. Turn on “Quiz scores & postcards” in Settings to compare scores.")
                        CommunitySettingsButton()
                    } else if quiz.standingsUnavailable {
                        Button.haptic("Couldn’t load scores. Try again") { Task { await quiz.refresh(api: social.api) } }
                            .onAppear { Telemetry.shared.failure(.quizStandings, kind: .unavailable) }
                    } else if quiz.board.isEmpty && quiz.loadingStandings {
                        ProgressView("Loading scores")
                    } else {
                        ForEach(quiz.board) { row in
                            let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                            layout {
                                Text("\(1 + quiz.board.prefix { $0.score > row.score }.count)").monospacedDigit().foregroundStyle(Palette.muted)
                                Text(row.id == quiz.owner ? "You" : row.name)
                                if !type.isAccessibilitySize { Spacer() }
                                Text("\(row.score) / 7").monospacedDigit().bold()
                            }.padding(.vertical, 6)
                        }
                        if quiz.board.isEmpty {
                            Text("No scores yet this week. Play the daily quiz to get started.").foregroundStyle(Palette.muted)
                        }
                        if quiz.board.count <= 1 {
                            InviteFriendButton().editorialCard()
                        }
                    }
                }.padding(24).frame(maxWidth: 560).frame(maxWidth: .infinity)
            }
            .background(Palette.paper).foregroundStyle(Palette.pine)
            .navigationTitle("Your streak").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if quiz.today != nil, let question = quiz.question, question.valid {
                        Button.haptic("Share a challenge", systemImage: "square.and.arrow.up") { sharing = question }
                            .labelStyle(.iconOnly).accessibilityIdentifier("shareQuiz")
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button.haptic("Done") { dismiss() } }
            }
            .fullScreenCover(item: $sharing) { QuizShareStudio(question: $0, streak: quiz.streak) }
            .onChange(of: quiz.day) { sharing = nil }
            .onChange(of: quiz.owner) { sharing = nil }
            .task(id: social.profile?.shareExploration) { await quiz.refresh(api: social.api) }
            .refreshable { await quiz.refresh(api: social.api) }
        }
    }
}

struct QuizReminderOffer: View {
    @Environment(SocialStore.self) private var social
    @State private var visible = false
    private let notifications = QuizNotifications.shared

    var body: some View {
        VStack(spacing: 0) {
            if visible {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "bell").accessibilityHidden(true)
                        Text("Daily quiz reminder?").accessibilityAddTraits(.isHeader)
                    }.font(.headline)
                    Text("Around 7 p.m. if you haven’t played. Change anytime in Profile settings.")
                        .font(.subheadline).foregroundStyle(Palette.muted)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 14) { choices }.fixedSize(horizontal: true, vertical: false)
                        VStack(alignment: .leading, spacing: 4) { choices }
                    }
                    .font(.subheadline.weight(.medium))
                }
                .foregroundStyle(Palette.pine)
                .frame(maxWidth: .infinity, alignment: .leading)
                .editorialCard()
                .padding(.vertical, 4)
            }
        }
        .task(id: social.quiz.day) { visible = await notifications.beginOffer(social) }
        .onDisappear { visible = false }
    }

    @ViewBuilder private var choices: some View {
        Button.haptic("Remind me") {
            Task { await notifications.setEnabled(true, social: social) }
        }
        .buttonStyle(.borderedProminent).tint(Palette.forest).foregroundStyle(.white)
        Button.haptic("Not now") { visible = false }
            .buttonStyle(.plain).frame(minHeight: 44)
            .accessibilityHint("Wait at least two weeks before asking again.")
        Button.haptic("No thanks") { notifications.clearPreference() }
            .buttonStyle(.plain).frame(minHeight: 44)
            .accessibilityHint("Stop offering daily quiz reminders.")
    }
}

struct QuizReminderSettings: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.openURL) private var openURL
    private let notifications = QuizNotifications.shared
    var body: some View {
        Section {
            Toggle("Daily quiz reminder", isOn: Binding(get: { notifications.enabled }, set: { value in
                Task { await notifications.setEnabled(value, social: social) }
            })).disabled(notifications.working || social.api == nil)
                .accessibilityIdentifier("quizReminderToggle")
            if notifications.blocked {
                Button.haptic("Open notification settings") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                }
            }
            if let message = notifications.message { Text(message).font(.footnote) }
        } header: { PaperSectionTitle("Notifications") } footer: {
            Text("Around 7 p.m. local time if you haven’t played.")
        }
    }
}
