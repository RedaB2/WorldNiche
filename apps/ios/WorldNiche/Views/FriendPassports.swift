import SwiftUI

/// A visible surface owns this projection. Never persist it or reuse it across accounts.
@MainActor @Observable
final class FriendPassports {
    private var request = UUID()
    private var owner: UUID?
    private var passports: [FriendPassport] = []
    private(set) var message: String?

    var refreshInterval: Int {
        // Allow room for pull-to-refresh, other devices and multi-page passports.
        let count = passports.reduce(0) { $0 + $1.sent.count + $1.received.count }
        return message == nil ? 24 * (1 + count / 500) : 60
    }

    func passport(_ id: UUID, in social: SocialStore) -> FriendPassport? {
        guard let owner, owner == social.passportOwner, social.friends.contains(where: { $0.id == id }) else { return nil }
        return passports.first { $0.friendId == id }
    }

    func clear() {
        request = UUID()
        passports = []
        owner = nil
        message = nil
    }

    func refresh(_ social: SocialStore) async {
        guard let user = social.passportOwner, let api = social.api, !social.friends.isEmpty else { clear(); return }
        let run = UUID()
        request = run
        do {
            let updated = try await api.friendPassports(owner: user)
            guard run == request, !Task.isCancelled, user == social.passportOwner else { return }
            owner = user
            passports = updated
            let available = Set(updated.map(\.friendId))
            message = social.friends.allSatisfy { available.contains($0.id) } ? nil : "Pull to refresh your friendships."
        } catch {
            guard run == request, !Task.isCancelled, user == social.passportOwner else { return }
            clear()
            if case PassportError.unsupported = error {
                message = "Friend Passports aren’t available on this service yet."
            } else {
                message = "Connect to the internet, then pull down to try again."
            }
        }
    }
}

extension SocialStore {
    var passportOwner: UUID? {
        guard let owner = activeOwner, profile?.id == owner, profile?.communityRestricted != true,
              !needsProfileSetup else { return nil }
        return owner
    }
}

extension View {
    func watchPassports(_ passports: FriendPassports, enabled: Bool = true) -> some View {
        modifier(VisiblePassports(passports: passports, enabled: enabled))
    }
}

private struct VisiblePassports: ViewModifier {
    @Environment(SocialStore.self) private var social
    @Environment(\.scenePhase) private var phase
    let passports: FriendPassports
    let enabled: Bool

    private struct Scope: Equatable {
        let owner: UUID?
        let friends: [UUID]
    }

    func body(content: Content) -> some View {
        let scope = Scope(owner: enabled && phase == .active ? social.passportOwner : nil,
                          friends: social.friends.map(\.id))
        content
            .onDisappear { passports.clear() }
            .onChange(of: scope) { _, _ in passports.clear() }
            .task(id: scope) {
                guard scope.owner != nil, !scope.friends.isEmpty else { return }
                while !Task.isCancelled {
                    await passports.refresh(social)
                    do { try await Task.sleep(for: .seconds(passports.refreshInterval)) } catch { return }
                }
            }
    }
}

struct FriendRow: View {
    let friend: ExplorerFriend
    let passport: FriendPassport?

    var body: some View {
        HStack(spacing: 14) {
            ProfilePhotoAvatar(symbol: friend.avatar, displayName: friend.displayName, path: friend.avatarPath, size: 50)
            VStack(alignment: .leading, spacing: 5) {
                Text(ProfileIdentity.displayName(for: friend.displayName)).font(.headline)
                if let summary = passport?.theirs {
                    PassportCounts(summary: summary, compact: true)
                } else if let passport, !passport.received.isEmpty {
                    Text(passport.received.totals)
                        .font(.subheadline).foregroundStyle(Palette.muted)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            if let passport {
                let countries = passport.theirs?.places ?? passport.received.countries
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: -7) {
                        ForEach(countries.prefix(3)) { country in
                            Text(country.flag).font(.system(size: 22))
                                .frame(width: 34, height: 34).background(Palette.card, in: Circle())
                                .overlay(Circle().stroke(Palette.line, lineWidth: 0.7))
                        }
                    }.fixedSize().accessibilityHidden(true)
                    Color.clear.frame(width: 0, height: 0)
                }
            }
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Palette.muted)
        }
        .foregroundStyle(Palette.pine)
        .frame(minHeight: 84)
        .contentShape(Rectangle())
    }
}

private extension ConnectedPassport {
    var places: [Country] {
        countries.compactMap { CountryRepository.country(id: $0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

private struct PassportCounts: View {
    let summary: ConnectedPassport
    var compact = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if compact {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { counts }.fixedSize()
                    VStack(alignment: .leading, spacing: 4) { counts }
                }
                .font(.subheadline)
                .foregroundStyle(Palette.muted)
            } else {
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: 14))
                    : AnyLayout(HStackLayout(spacing: 18))
                layout { counts }
                    .foregroundStyle(.white)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(summary.countries.count) visited, \(summary.exploredCount) explored")
    }

    @ViewBuilder private var counts: some View {
        count(summary.countries.count, title: "Visited", symbol: "mappin.and.ellipse")
        count(summary.exploredCount, title: "Explored", symbol: "globe.europe.africa")
    }

    @ViewBuilder private func count(_ value: Int, title: String, symbol: String) -> some View {
        if compact {
            HStack(spacing: 4) {
                Image(systemName: symbol).foregroundStyle(Palette.pine)
                Text("\(value) \(title)").monospacedDigit()
            }
        } else {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.title2).foregroundStyle(PassportMap.gold)
                VStack(alignment: .leading, spacing: 1) {
                    Text(value, format: .number).scaledFont(size: 24, weight: .semibold, design: .serif)
                    Text(title).font(.subheadline)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

private extension Array where Element == PassportStamp {
    var countries: [Country] {
        var seen: Set<String> = []
        return compactMap { stamp in
            guard seen.insert(stamp.countryId).inserted else { return nil }
            return CountryRepository.country(id: stamp.countryId)
        }
    }

    var totals: String {
        let places = countries.count
        return (places == 1 ? "1 country" : "\(places) countries") + " · " + (count == 1 ? "1 visit" : "\(count) visits")
    }
}

struct FriendPassportView: View {
    let owner: UUID
    let friend: ExplorerFriend
    @Environment(SocialStore.self) private var social
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var phase
    @State private var directory = FriendPassports()
    @State private var preview = false
    @State private var composer: Selection?
    @State private var excerptVisit: TravelVisit?
    @State private var pending: PassportStamp?
    @State private var revoking = false
    @State private var notice: String?

    private struct Selection: Identifiable {
        let passport: FriendPassport
        var id: UUID { passport.version }
    }

    private var name: String { ProfileIdentity.displayName(for: friend.displayName) }
    private var passport: FriendPassport? { directory.passport(friend.id, in: social) }

    var body: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width >= 740 && !typeSize.isAccessibilitySize
            ScrollView {
                if let passport, phase == .active, let profile = social.profile {
                    let visits = preview ? passport.sent : passport.received
                    let summary = preview ? passport.mine : passport.theirs
                    let split = wide && !(summary?.countries.isEmpty ?? visits.isEmpty)
                    let layout = split ? AnyLayout(HStackLayout(alignment: .top, spacing: 30))
                                      : AnyLayout(VStackLayout(alignment: .leading, spacing: 24))
                    layout {
                        VStack(spacing: 17) {
                            Picker("Passport", selection: $preview) {
                                Text(name.count <= 10 ? "\(name)’s passport" : "Their passport").tag(false)
                                Text(name.count <= 10 ? "What \(name) sees" : "What they see").tag(true)
                            }.pickerStyle(.segmented).accessibilityIdentifier("passportSide")
                            FriendBooklet(
                                name: preview ? ProfileIdentity.displayName(for: profile.displayName) : name,
                                avatar: preview ? profile.avatar : friend.avatar,
                                path: preview ? profile.avatarPath : friend.avatarPath,
                                stamps: visits, summary: summary
                            )
                            if summary == nil {
                                shareButton(passport)
                            } else if preview {
                                Text("Your Passport updates when trips sync. Dates, photos and notes stay private.")
                                    .font(.footnote).foregroundStyle(Palette.muted).multilineTextAlignment(.center)
                            }
                            if let notice {
                                Text(notice).font(.footnote).foregroundStyle(Palette.muted)
                                    .accessibilityIdentifier("passportNotice")
                            }
                        }.frame(maxWidth: split ? geometry.size.width * 0.43 : .infinity)
                        if let summary, !summary.countries.isEmpty {
                            ConnectedCountries(places: summary.places,
                                other: Set((preview ? passport.theirs : passport.mine)?.countries ?? []))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else if !visits.isEmpty {
                            SharedVisits(stamps: visits, preview: preview, stop: { pending = $0 },
                                         excerpt: { excerptVisit = $0 })
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 32)
                    .frame(maxWidth: split ? 1024 : 560).frame(maxWidth: .infinity)
                } else if let message = directory.message {
                    ContentUnavailableView {
                        Label("Passport unavailable", systemImage: "person.text.rectangle")
                    } description: {
                        Text(message)
                    }.accessibilityIdentifier("friendPassportUnavailable")
                } else {
                    ProgressView("Opening passport…").padding(.vertical, 72)
                }
                if let message = social.errorMessage {
                    Text(message).font(.footnote).foregroundStyle(Palette.muted).padding()
                }
            }
            .accessibilityIdentifier("friendPassportScroll")
            .refreshable { await refresh() }
        }
        .background(Palette.paper)
        .foregroundStyle(Palette.pine)
        .privacySensitive()
        .watchPassports(directory)
        .onChange(of: preview) { _, _ in notice = nil }
        .onChange(of: phase) { _, phase in
            if phase != .active { pending = nil; composer = nil; excerptVisit = nil }
        }
        .sheet(item: $excerptVisit) { visit in
            FriendExcerptComposer(visit: visit, owner: owner)
        }
        .sheet(item: $composer) { selection in
            FriendStampComposer(owner: owner, friend: friend, passport: selection.passport) { draft in
                await share(draft, with: selection.passport)
            }
        }
        .confirmationDialog("Stop sharing this visit with \(name)?", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), titleVisibility: .visible, presenting: pending) { stamp in
            Button.haptic("Stop sharing", role: .destructive) { Task { await revoke(stamp) } }
        } message: { _ in Text("The stamp disappears from their Passport view. Your journal stays intact. Copies shared outside WorldNiche can’t be recalled.") }
        .disabled(revoking)
    }

    private func shareButton(_ passport: FriendPassport) -> some View {
        Button.haptic {
            composer = Selection(passport: passport)
        } label: {
            Label("Share a visit", systemImage: "plus").frame(maxWidth: .infinity)
        }
        .font(.subheadline.bold()).buttonStyle(.borderedProminent).controlSize(.large)
        .tint(Palette.forest).foregroundStyle(.white)
        .accessibilityIdentifier("sharePassportVisit")
    }

    private func refresh() async {
        async let profiles: Void = social.refreshVisibleProfiles(force: true)
        await directory.refresh(social)
        await profiles
    }

    private func share(_ draft: FriendStampDraft, with snapshot: FriendPassport) async -> String? {
        guard let api = social.api, social.passportOwner == owner, snapshot.friendId == friend.id,
              social.travel.owner == owner, social.travel.isSynced(draft.visit),
              social.friends.contains(where: { $0.id == snapshot.friendId }) else { return "Refresh this passport and choose the visit again." }
        do {
            try await api.shareStamp(owner: owner, passport: snapshot, visit: draft.visit, year: draft.year,
                                     month: draft.month, styles: draft.styles)
            guard social.passportOwner == owner else { return "This account has changed." }
            directory.clear()
            preview = true
            await directory.refresh(social)
            return nil
        } catch {
            await directory.refresh(social)
            return "Check what they see before trying again."
        }
    }

    private func revoke(_ stamp: PassportStamp) async {
        guard !revoking, let api = social.api, owner == social.passportOwner,
              passport?.sent.contains(where: { $0.id == stamp.id }) == true else { return }
        revoking = true
        defer { revoking = false }
        do {
            try await api.revokeStamp(owner: owner, id: stamp.id)
            notice = "Sharing stopped. Your visit is still in Journal."
        } catch {
            notice = "Couldn’t confirm this change. Refresh and try again."
        }
        directory.clear()
        await directory.refresh(social)
    }
}

private struct FriendBooklet: View {
    let name: String
    let avatar: String
    let path: String?
    let stamps: [PassportStamp]
    let summary: ConnectedPassport?

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                ProfilePhotoAvatar(symbol: avatar, displayName: name, path: path, size: 52)
                    .background(Palette.card, in: Circle())
                    .overlay(Circle().stroke(PassportMap.gold.opacity(0.8), lineWidth: 1.4))
                VStack(alignment: .leading, spacing: 3) {
                    Text("PASSPORT").scaledFont(size: 11, weight: .semibold, design: .monospaced)
                        .tracking(2.8).foregroundStyle(PassportMap.gold)
                    Text(name).scaledFont(size: 30, design: .serif).foregroundStyle(.white)
                }
                Spacer(minLength: 0)
                Image("AppLogo").renderingMode(.template).resizable().scaledToFit().frame(width: 43, height: 43)
                    .foregroundStyle(PassportMap.gold).accessibilityHidden(true)
            }
            PassportMap(countries: summary?.places ?? stamps.countries)
            Divider().overlay(PassportMap.gold.opacity(0.6))
            if let summary {
                PassportCounts(summary: summary)
                    .accessibilityIdentifier("sharedVisitTotals")
                if summary.countries.isEmpty {
                    Text("No stamps yet").font(.subheadline).foregroundStyle(PassportMap.gold)
                }
            } else if stamps.isEmpty {
                Text("No stamps to show")
                    .font(.subheadline).multilineTextAlignment(.center).foregroundStyle(.white)
            } else {
                HStack(spacing: 12) {
                    Text(stamps.totals).scaledFont(size: 20, weight: .medium, design: .serif)
                        .accessibilityIdentifier("sharedVisitTotals")
                    Spacer(minLength: 0)
                    Text("SHARED").scaledFont(size: 11, weight: .medium, design: .monospaced).tracking(1.6)
                        .foregroundStyle(PassportMap.gold)
                }.foregroundStyle(.white)
            }
        }
        .padding(21)
        .background(LinearGradient(colors: [Color(red: 0.07, green: 0.19, blue: 0.18),
                                             Color(red: 0.15, green: 0.32, blue: 0.25)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 19).inset(by: 6).stroke(PassportMap.gold.opacity(0.4), lineWidth: 0.6))
        .shadow(color: .black.opacity(0.09), radius: 10, y: 5)
    }
}

private struct ConnectedCountries: View {
    let places: [Country]
    let other: Set<String>

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 14) {
            Text("Country stamps").scaledFont(size: 27, design: .serif).accessibilityAddTraits(.isHeader)
            ForEach(places) { country in
                HStack(spacing: 14) {
                    Text(country.flag).font(.system(size: 26)).frame(width: 49, height: 49)
                        .background(Palette.clay.opacity(0.06), in: Circle())
                        .overlay(Circle().stroke(Palette.clay.opacity(0.65), lineWidth: 1))
                        .overlay(Circle().inset(by: 4).stroke(Palette.clay.opacity(0.65),
                                 style: StrokeStyle(lineWidth: 1, dash: [1, 2])))
                        .rotationEffect(.degrees(-7)).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(country.name).scaledFont(size: 21, weight: .medium, design: .serif)
                        if other.contains(country.id) {
                            Label("Both visited", systemImage: "person.2.fill")
                                .font(.caption.weight(.medium)).foregroundStyle(Palette.forest)
                        }
                    }
                }
                Divider().overlay(Palette.line)
            }
        }
    }
}

private struct SharedVisits: View {
    let stamps: [PassportStamp]
    let preview: Bool
    let stop: (PassportStamp) -> Void
    let excerpt: (TravelVisit) -> Void
    @Environment(SocialStore.self) private var social
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 14) {
            section("Recent visits", stamps.filter { $0.year != nil })
            section("Date not shared", stamps.filter { $0.year == nil })
        }
    }

    @ViewBuilder private func section(_ title: String, _ entries: [PassportStamp]) -> some View {
        if !entries.isEmpty {
            Text(title).scaledFont(size: 27, design: .serif).accessibilityAddTraits(.isHeader)
            ForEach(entries) { stamp in
                if let country = CountryRepository.country(id: stamp.countryId) {
                    HStack(alignment: .top, spacing: 14) {
                        Text(country.flag).font(.system(size: 26))
                            .frame(width: 49, height: 49)
                            .background(Palette.clay.opacity(0.06), in: Circle())
                            .overlay(Circle().stroke(Palette.clay.opacity(0.65), lineWidth: 1))
                            .overlay(Circle().inset(by: 4).stroke(Palette.clay.opacity(0.65), style: StrokeStyle(lineWidth: 1, dash: [1, 2])))
                            .rotationEffect(.degrees(-7)).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 6) {
                            let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading))
                                                                 : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
                            layout {
                                Text(country.name).scaledFont(size: 21, weight: .medium, design: .serif)
                                if let year = stamp.year {
                                    if !type.isAccessibilitySize { Spacer(minLength: 4) }
                                    let month = stamp.month.map { TravelVisit.tripCalendar.shortMonthSymbols[$0 - 1] + " " } ?? ""
                                    Text(month + String(year)).font(.subheadline).foregroundStyle(Palette.muted)
                                        .fixedSize(horizontal: true, vertical: false)
                                }
                            }
                            if !stamp.styles.isEmpty {
                                let highlights = stamp.styles.compactMap(TravelStyle.init(rawValue:))
                                ViewThatFits(in: .horizontal) {
                                    HStack(spacing: 12) {
                                        ForEach(highlights) { style in Label(style.rawValue, systemImage: style.symbol) }
                                    }.fixedSize()
                                    Text(stamp.styles.joined(separator: " · "))
                                }.font(.subheadline).foregroundStyle(Palette.muted)
                            }
                            if preview {
                                layout {
                                    if let visit = social.travel.visits.first(where: { $0.id == stamp.visitId }),
                                       !visit.memory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        Button.haptic("Send excerpt", systemImage: "square.and.arrow.up") { excerpt(visit) }
                                            .frame(minHeight: 44).accessibilityIdentifier("sendExcerpt_\(country.id)")
                                    }
                                    if !type.isAccessibilitySize { Spacer(minLength: 6) }
                                    Button.haptic("Stop sharing", role: .destructive) { stop(stamp) }
                                        .frame(minHeight: 44).accessibilityIdentifier("stopStamp_\(country.id)")
                                }.font(.subheadline)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Divider().overlay(Palette.line)
                }
            }
        }
    }
}
