import SwiftUI

struct DailyQuizView: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    var openCountry: (Country) -> Void
    @State private var reveal: Country?
    @State private var target: Country?
    @State private var spin = 0
    @State private var landed = false
    private var quiz: DailyQuizStore { social.quiz }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Eyebrow(text: quiz.now.formatted(Date.FormatStyle(timeZone: .gmt).month(.wide).day()))
                    if let q = quiz.question {
                        if let attempt = quiz.today, let country = CountryRepository.country(id: q.answer) {
                            VStack(spacing: 20) {
                                Label(attempt.correct ? "You got it!" : "Today’s answer", systemImage: attempt.correct ? "checkmark.circle.fill" : "globe")
                                    .foregroundStyle(Palette.clay)
                                Text(country.name).scaledFont(size: 38, design: .serif)
                                if reveal != nil {
                                    WorldGlobeView(countries: CountryRepository.countries, selectedCountry: target, spinToken: spin,
                                                   allowsCountrySelection: false, onSpinFinished: { landed = true }, onSelect: { _ in })
                                        .allowsHitTesting(false)
                                        .frame(maxWidth: .infinity).frame(height: 270)
                                        .accessibilityLabel("Globe turning to \(country.name)")
                                        .task {
                                            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                                            target = country
                                            spin += 1
                                        }
                                        .task(id: landed) {
                                            guard landed else { return }
                                            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
                                            openCountry(country)
                                        }
                                } else {
                                    Text(q.prompt).font(.body)
                                    Button.haptic("Explore \(country.name)") { openCountry(country) }
                                        .buttonStyle(.borderedProminent).tint(Palette.forest).foregroundStyle(.white)
                                }
                                Label("Today counts toward your streak.", systemImage: "flame.fill").foregroundStyle(Palette.clay)
                            }
                            .frame(maxWidth: .infinity)
                            .multilineTextAlignment(.center)
                        } else {
                            Text(q.prompt).scaledFont(size: 30, design: .serif)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("quizQuestion")
                            ForEach(Array(q.options.enumerated()), id: \.element) { index, code in
                                if let country = CountryRepository.country(id: code) {
                                    Button.haptic {
                                        Task {
                                            guard quiz.question?.id == q.id, quiz.today == nil, !quiz.submitting else { return }
                                            let owner = quiz.owner
                                            Telemetry.shared.record(.quizSubmitted)
                                            if await quiz.answer(code, question: q, api: social.api) != nil {
                                                Telemetry.shared.record(.quizCompleted)
                                                reveal = CountryRepository.country(id: q.answer)
                                            } else if quiz.owner == owner, quiz.day == q.day, quiz.message != nil, !Task.isCancelled {
                                                Telemetry.shared.failure(.quizSubmit, kind: .unavailable)
                                            }
                                        }
                                    } label: {
                                        HStack(spacing: 14) {
                                            Text(["A","B","C","D"][index]).font(.caption.monospaced().bold())
                                                .foregroundStyle(Palette.muted)
                                            Text(country.name).font(.body.weight(.medium))
                                            Spacer()
                                        }
                                        .padding(16).background(Palette.card, in: RoundedRectangle(cornerRadius: 16))
                                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Palette.line))
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("quizChoice-\(code)")
                                    .disabled(quiz.submitting || social.deletionPending)
                                }
                            }
                            if quiz.submitting { ProgressView("Checking answer") }
                            if let message = quiz.message { Text(message).foregroundStyle(Palette.clay) }
                            Text("One guess a day keeps your streak. Correct answers earn a point.")
                                .font(.footnote).foregroundStyle(Palette.muted)
                        }
                    } else {
                        Text("Today’s question is unavailable.").font(.headline)
                        Button.haptic("Try again") {
                            Telemetry.shared.record(.quizRetried)
                            Task { await quiz.refresh(api: social.api) }
                        }
                        .onAppear { Telemetry.shared.failure(.quizLoad, kind: .unavailable) }
                    }
                }.padding(24).frame(maxWidth: 560).frame(maxWidth: .infinity)
            }
            .background(Palette.paper).foregroundStyle(Palette.pine)
            .navigationTitle("Daily country quiz").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button.haptic("Close") { dismiss() } } }
        }
    }
}

struct QuizStreakView: View {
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
                    if QuizNotifications.shared.canSuggest(social) {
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
