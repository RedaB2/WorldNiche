import SwiftUI

struct UpgradeWelcome: View {
    let skip: () -> Void
    let guide: () -> Void
    let viewPassport: () -> Void

    @Environment(SocialStore.self) private var social
    @Environment(DiscoveryJournal.self) private var journal
    @Environment(\.isEnabled) private var enabled
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showReminders = false
    @State private var arrived = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("WorldNiche 2.0").scaledFont(size: 21, weight: .medium, design: .serif)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                Spacer()
                Button.haptic("Skip", action: skip)
                    .font(.subheadline.weight(.medium)).frame(minWidth: 44, minHeight: 44)
                    .accessibilityIdentifier("upgradeSkip")
            }
            .padding(.horizontal, 24)
            GeometryReader { bounds in
                let wide = bounds.size.width >= 720 && !type.isAccessibilitySize
                let inlineActions = wide || type.isAccessibilitySize
                VStack(spacing: 0) {
                    GeometryReader { viewport in
                        ScrollView {
                            content(wide: wide, inlineActions: inlineActions)
                                .padding(.horizontal, 26).padding(.vertical, 18)
                                .frame(maxWidth: wide ? 920 : 490, minHeight: viewport.size.height)
                                .frame(maxWidth: .infinity)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                    }
                    if !inlineActions { actions.padding(.horizontal, 24).padding(.top, 12) }
                }
            }
        }
        .foregroundStyle(Palette.pine)
        .background(Palette.paper.ignoresSafeArea())
        .accessibilityAction(.escape, skip)
        .onChange(of: enabled, initial: true) { _, visible in
            if visible { arrived = true }
        }
        .sheet(isPresented: $showReminders) {
            NavigationStack {
                Form {
                    PostVisitSettings()
                    QuizReminderSettings()
                }
                .scrollContentBackground(.hidden)
                .background(Palette.paper)
                .navigationTitle("Reminders")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showReminders = false }
                            .accessibilityIdentifier("upgradeRemindersDone")
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func content(wide: Bool, inlineActions: Bool) -> some View {
        let layout = wide ? AnyLayout(HStackLayout(spacing: 48)) : AnyLayout(VStackLayout(spacing: 30))
        return layout {
            greeting
            VStack(spacing: 24) {
                changes
                if inlineActions { actions }
            }
        }
    }

    private var greeting: some View {
        VStack(spacing: 24) {
            UpgradePassport(arrived: arrived || reduceMotion)
            Text(welcome)
                .scaledFont(size: 37, design: .serif).tracking(-1)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("upgradeTitle")
        }
        .frame(maxWidth: .infinity)
    }

    private var welcome: String {
        guard let profile = social.profile, profile.hasChosenDisplayName else { return "Welcome back." }
        return "Welcome back, \(profile.ownerDisplayName)."
    }

    private var changes: some View {
        VStack(alignment: .leading, spacing: 18) {
            let count = journal.savedIDs.count
            let saved = count == 0 ? "saved countries" : count == 1 ? "saved country" : "\(count) saved countries"
            feature("bookmark", "Your library moved to Explore",
                    "Tap the bookmark for your \(saved), private notes and reading history.")
            feature("person.text.rectangle", "Fill your Passport",
                    "Log places you’ve been, by hand or from Photos. Rank your favorites in Journal.")
            Button.haptic { showReminders = true } label: {
                HStack(spacing: 8) {
                    feature("bell", "Choose reminders",
                            "Get a reminder after a trip or on days you haven’t played the quiz.")
                    Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(Palette.muted)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("upgradeReminders")
        }
    }

    private func feature(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Image(systemName: symbol).font(.title3).foregroundStyle(Palette.clay)
                .frame(width: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(Palette.muted)
            }
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private var actions: some View {
        VStack(spacing: 6) {
            Button.haptic(action: guide) {
                Text("Take the tour").fontWeight(.semibold).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 30)
            }
            .buttonStyle(.glassProminent).tint(Palette.forest).controlSize(.large)
            .accessibilityIdentifier("upgradeTour")
            Button.haptic("Open Passport", action: viewPassport)
                .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                .accessibilityIdentifier("upgradePassport")
        }
        .frame(maxWidth: 430).frame(maxWidth: .infinity)
        .padding(.bottom, 8)
    }
}

private struct UpgradePassport: View {
    let arrived: Bool

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Image("AppLogo").renderingMode(.template).resizable().scaledToFit().frame(width: 28)
                Spacer()
                Text("PASSPORT").font(.system(size: 13, weight: .semibold, design: .monospaced)).tracking(3)
            }
            PassportMap(countries: [])
        }
        .foregroundStyle(PassportMap.gold)
        .padding(16)
        .frame(maxWidth: 246)
        .background(LinearGradient(colors: [Palette.forest, Color(red: 0.15, green: 0.33, blue: 0.25)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 19))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(PassportMap.gold.opacity(0.38)).padding(6))
        .shadow(color: .black.opacity(0.16), radius: 10, y: 7)
        .rotationEffect(.degrees(arrived ? -6 : 0))
        .offset(y: arrived ? 0 : 18)
        .opacity(arrived ? 1 : 0)
        .animation(.spring(duration: 0.65, bounce: 0.23), value: arrived)
        .overlay(alignment: .bottomTrailing) {
            VStack(spacing: 1) {
                Image(systemName: "airplane").font(.system(size: 17))
                Text("2.0").font(.system(size: 19, weight: .bold, design: .monospaced))
            }
            .foregroundStyle(Palette.clay)
            .frame(width: 70, height: 70)
            .background(Palette.card, in: Circle())
            .overlay(Circle().stroke(Palette.clay, lineWidth: 1.8).padding(3))
            .overlay(Circle().stroke(Palette.clay, style: StrokeStyle(lineWidth: 1, dash: [2, 2])).padding(7))
            .rotationEffect(.degrees(14)).offset(x: 14, y: 6)
            .scaleEffect(arrived ? 1 : 1.65).opacity(arrived ? 1 : 0)
            .animation(.spring(duration: 0.42, bounce: 0.35).delay(0.28), value: arrived)
        }
        .accessibilityHidden(true)
    }
}
