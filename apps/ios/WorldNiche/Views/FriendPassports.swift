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
        HStack(spacing: 9) {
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
                    flags(countries, diameter: 32)
                    flags(countries, diameter: 25)
                    Color.clear.frame(width: 0, height: 0)
                }
                .accessibilityHidden(true)
            }
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Palette.muted)
        }
        .foregroundStyle(Palette.pine)
        .frame(minHeight: 80)
        .contentShape(Rectangle())
    }

    private func flags(_ countries: [Country], diameter: CGFloat) -> some View {
        HStack(spacing: -8) {
            ForEach(countries.prefix(3)) { country in
                Text(country.flag).font(.system(size: diameter * 0.6))
                    .frame(width: diameter, height: diameter).background(Palette.card, in: Circle())
                    .overlay(Circle().stroke(Palette.line, lineWidth: 0.7))
            }
        }.fixedSize()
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

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: compact ? 10 : 22) { counts }.fixedSize()
            VStack(alignment: .leading, spacing: 5) { counts }
        }
        .font(compact ? .footnote : .subheadline)
        .foregroundStyle(compact ? Palette.muted : .white)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(summary.countries.count) visited, \(summary.exploredCount) explored")
    }

    @ViewBuilder private var counts: some View {
        count("\(summary.countries.count) visited", symbol: "mappin.and.ellipse")
        count("\(summary.exploredCount) explored", symbol: "globe.europe.africa")
    }

    private func count(_ text: String, symbol: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).foregroundStyle(compact ? Palette.muted : PassportMap.gold)
            Text(text).monospacedDigit()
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
    @State private var bothVisited = false
    @State private var managingShares = false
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
                    // The comparison uses the two shared Passports, never local visits or reading activity.
                    let mine = Set(passport.mine?.countries ?? [])
                    let places = passport.theirs?.places ?? passport.received.countries
                    let comparing = passport.theirs != nil && bothVisited
                    let shown = comparing ? places.filter { mine.contains($0.id) } : places
                    let split = wide && !places.isEmpty
                    let layout = split ? AnyLayout(HStackLayout(alignment: .top, spacing: 30))
                                       : AnyLayout(VStackLayout(alignment: .leading, spacing: 18))
                    layout {
                        VStack(alignment: .leading, spacing: 16) {
                            if passport.theirs != nil {
                                Picker("Passport", selection: $bothVisited) {
                                    Text(name.count <= 10 ? "\(name)’s passport" : "Their passport").tag(false)
                                    Text("Both visited").tag(true)
                                }
                                .pickerStyle(.segmented)
                                .accessibilityIdentifier("passportSide")
                            }
                            FriendBooklet(friend: friend, passport: passport, places: shown,
                                          comparisonOwner: comparing ? profile : nil)
                            if passport.theirs == nil {
                                legacySharing(passport)
                            }
                        }.frame(maxWidth: split ? geometry.size.width * 0.43 : .infinity)
                        if passport.theirs != nil {
                            ConnectedCountries(places: shown, other: comparing ? [] : mine)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else if !passport.received.isEmpty {
                            SharedVisits(stamps: passport.received)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.horizontal, 22).padding(.top, 8).padding(.bottom, 32)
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

    @ViewBuilder private func legacySharing(_ passport: FriendPassport) -> some View {
        Button.haptic {
            composer = Selection(passport: passport)
        } label: {
            Label("Share a visit", systemImage: "plus").frame(maxWidth: .infinity)
        }
        .font(.subheadline.bold()).buttonStyle(.borderedProminent).controlSize(.large)
        .tint(Palette.forest).foregroundStyle(.white)
        .accessibilityIdentifier("sharePassportVisit")
        if let notice {
            Text(notice).font(.footnote).foregroundStyle(Palette.muted)
                .accessibilityIdentifier("passportNotice")
        }
        if !passport.sent.isEmpty {
            DisclosureGroup(isExpanded: $managingShares) {
                SharedVisits(stamps: passport.sent, stop: { pending = $0 }, excerpt: { excerptVisit = $0 })
                    .padding(.top, 12)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Manage shared visits").font(.headline)
                    Text(passport.sent.totals).font(.subheadline).foregroundStyle(Palette.muted)
                }.frame(minHeight: 44)
            }
            .tint(Palette.pine)
            .padding(14)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 16))
            .accessibilityIdentifier("manageSharedVisits")
        }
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
            notice = nil
            managingShares = true
            await directory.refresh(social)
            return nil
        } catch {
            await directory.refresh(social)
            return "Check your shared visits before trying again."
        }
    }

    private func revoke(_ stamp: PassportStamp) async {
        guard !revoking, let api = social.api, owner == social.passportOwner,
              passport?.sent.contains(where: { $0.id == stamp.id }) == true else { return }
        revoking = true
        defer { revoking = false }
        do {
            try await api.revokeStamp(owner: owner, id: stamp.id)
            notice = "Sharing stopped."
        } catch {
            notice = "Couldn’t confirm this change. Refresh and try again."
        }
        directory.clear()
        await directory.refresh(social)
    }
}

private struct FriendBooklet: View {
    let friend: ExplorerFriend
    let passport: FriendPassport
    let places: [Country]
    let comparisonOwner: ExplorerProfile?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var comparing: Bool { comparisonOwner != nil }
    private var ground: Color {
        comparing ? Color(red: 0.49, green: 0.24, blue: 0.17) : Color(red: 0.12, green: 0.26, blue: 0.23)
    }
    private var land: Color {
        comparing ? Color(red: 0.73, green: 0.45, blue: 0.34) : Color(red: 0.34, green: 0.55, blue: 0.48)
    }

    var body: some View {
        let cover = UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 12,
                                           bottomTrailingRadius: 24, topTrailingRadius: 24)
        VStack(spacing: 10) {
            header
            PassportMap(countries: places, land: land)
                .accessibilityIdentifier("friendPassportMap")
            Divider().overlay(PassportMap.gold.opacity(0.55))
            totals
        }
        .padding(.leading, 26).padding(.trailing, 20)
        .padding(.top, 21).padding(.bottom, 17)
        .background {
            cover.fill(ground.gradient)
                .overlay(alignment: .leading) {
                    LinearGradient(colors: [.black.opacity(0.28), .clear],
                                   startPoint: .leading, endPoint: .trailing).frame(width: 12)
                }
                .clipShape(cover)
                .overlay(cover.inset(by: 6).stroke(PassportMap.gold.opacity(0.65), lineWidth: 0.8))
                .background(cover.fill(PassportMap.gold).offset(y: 2))
                .background(cover.fill(ground).offset(y: 4))
                .shadow(color: .black.opacity(0.15), radius: 9, y: 6)
        }
    }

    private var featured: [Country] {
        guard !comparing, passport.theirs != nil else { return [] }
        let chosen = passport.featuredStamps
        let remaining = places.filter { !chosen.contains($0) }.sorted { $0.id < $1.id }
        return Array((chosen + remaining).prefix(2))
    }

    private var header: some View {
        let stamps = featured
        let codes = places.map(\.id).sorted()
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12))
                                                 : AnyLayout(HStackLayout(spacing: 11))
        return layout {
            HStack(spacing: -15) {
                if let profile = comparisonOwner {
                    avatar(profile.avatar, name: profile.displayName, path: profile.avatarPath)
                }
                avatar(friend.avatar, name: friend.displayName, path: friend.avatarPath)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("PASSPORT").scaledFont(size: 11, weight: .semibold, design: .monospaced)
                    .tracking(2.8).foregroundStyle(PassportMap.gold)
                Text(comparing ? "In common" : ProfileIdentity.displayName(for: friend.displayName))
                    .scaledFont(size: 30, weight: .medium, design: .serif)
                    .foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            if !stamps.isEmpty {
                HStack(spacing: -4) {
                    ForEach(stamps.enumerated(), id: \.element.id) { offset, country in
                        StampBookArtwork(country: country, index: codes.firstIndex(of: country.id) ?? offset, ground: ground)
                            .frame(width: 48)
                            .rotationEffect(.degrees(offset == 0 ? -6 : 10))
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Featured stamps, \(stamps.map(\.name).joined(separator: ", "))")
                .accessibilityIdentifier("friendFeaturedStamps")
            }
        }
    }

    private func avatar(_ symbol: String, name: String, path: String?) -> some View {
        ProfilePhotoAvatar(symbol: symbol, displayName: name, path: path, size: comparing ? 48 : 54)
            .background(Palette.card, in: Circle())
            .overlay(Circle().stroke(PassportMap.gold, lineWidth: 1.4))
    }

    @ViewBuilder private var totals: some View {
        if comparing {
            Text(places.count == 1 ? "1 country in common" : "\(places.count) countries in common")
                .font(.subheadline).foregroundStyle(.white)
                .accessibilityIdentifier("sharedVisitTotals")
        } else if let summary = passport.theirs {
            PassportCounts(summary: summary).accessibilityIdentifier("sharedVisitTotals")
        } else if passport.received.isEmpty {
            Text("No stamps to show").font(.subheadline).foregroundStyle(.white)
        } else {
            Text(passport.received.totals).font(.subheadline).foregroundStyle(.white)
                .accessibilityIdentifier("sharedVisitTotals")
        }
    }
}

private struct ConnectedCountries: View {
    let places: [Country]
    let other: Set<String>
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            Text(places.isEmpty ? "No shared stamps yet" : "Country stamps")
                .scaledFont(size: 26, weight: .medium, design: .serif)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, 4)
            ForEach(places) { country in
                HStack(spacing: 12) {
                    Text(country.flag).font(.system(size: 21)).frame(width: 39, height: 39)
                        .overlay(Circle().stroke(Palette.clay.opacity(0.8),
                                                 style: StrokeStyle(lineWidth: 0.9, dash: [3, 3])))
                        .accessibilityHidden(true)
                    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                                              : AnyLayout(HStackLayout(spacing: 8))
                    layout {
                        Text(country.name).font(.body.weight(.medium))
                        if other.contains(country.id) {
                            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                            Label("Both visited", systemImage: "person.2")
                                .font(.footnote).foregroundStyle(Palette.muted)
                        }
                    }
                }
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("friendCountry_\(country.id)")
                Divider().overlay(Palette.line)
            }
        }
    }
}

private struct SharedVisits: View {
    let stamps: [PassportStamp]
    var stop: ((PassportStamp) -> Void)?
    var excerpt: ((TravelVisit) -> Void)?
    @Environment(SocialStore.self) private var social
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 14) {
            section(stop == nil ? "Recent visits" : nil, stamps.filter { $0.year != nil })
            section("Date not shared", stamps.filter { $0.year == nil })
        }
    }

    @ViewBuilder private func section(_ title: String?, _ entries: [PassportStamp]) -> some View {
        if !entries.isEmpty {
            if let title {
                Text(title).scaledFont(size: stop == nil ? 27 : 17, design: .serif).accessibilityAddTraits(.isHeader)
            }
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
                            if let stop, let excerpt {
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
