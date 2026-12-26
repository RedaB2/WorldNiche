import SwiftUI

private struct PostcardFront: View {
    let country: Country
    let byline: String
    let year: Int?
    let styles: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("WorldNiche", systemImage: "globe.europe.africa").font(.headline)
                Spacer()
                if let year { Text(String(year)).font(.headline.monospacedDigit()) }
            }.foregroundStyle(PassportMap.gold)
            PassportMap(countries: [country]).accessibilityHidden(true)
            Text("\(country.flag)  \(country.name)").scaledFont(size: 28, design: .serif)
                .fixedSize(horizontal: false, vertical: true)
            if !styles.isEmpty { Text(styles.joined(separator: " · ")).font(.subheadline) }
            Divider().overlay(.white.opacity(0.4))
            Text(byline).font(.callout.italic())
        }
        .foregroundStyle(.white).padding(20)
        .background(Palette.forest, in: RoundedRectangle(cornerRadius: 22))
        .accessibilityElement(children: .combine)
    }
}

/// Opening either screen still leaves sharing off until the owner opts in.
struct CommunitySettingsButton: View {
    @Environment(SocialStore.self) private var social
    @State private var presenting = false

    var body: some View {
        Button.haptic(social.needsProfileSetup ? "Set up profile" : "Profile settings",
                      systemImage: social.needsProfileSetup ? "person.crop.circle" : "gearshape") {
            presenting = true
        }
        .buttonStyle(.bordered).tint(Palette.pine)
        .sheet(isPresented: $presenting) {
            if social.needsProfileSetup {
                ProfileSetupView(onFinish: { presenting = false }, onCancel: { presenting = false })
            } else {
                ProfileSettingsView()
            }
        }
    }
}

struct ShareWithFriendsView: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    let visit: TravelVisit
    @State private var updatedVisit: TravelVisit?
    private var preview: TravelVisit { updatedVisit ?? visit }
    private var latest: TravelVisit? { social.travel.visits.first { $0.id == visit.id } }
    @State private var selected: UUID?
    @State private var shareYear = false
    @State private var shareStyles = false
    @State private var sending = false
    @State private var error: String?
    @State private var sent = false
    private var year: Int? { shareYear ? preview.year : nil }
    private var styles: [String] { preview.styles.filter { TravelStyle(rawValue: $0) != nil } }
    private var chosen: [String] { shareStyles ? styles : [] }
    private var recipient: ExplorerFriend? { social.friends.first { $0.id == selected } }

    var body: some View {
        NavigationStack {
            Group {
                if !social.isSignedIn || social.deletionPending {
                    unavailable("Sharing is unavailable for this account.")
                } else if sent {
                    notice("Postcard shared", "Stop sharing in Profile → Postcards → Sent.", symbol: "checkmark.circle")
                } else if social.needsProfileSetup {
                    unavailable("Set up your profile and add a friend to exchange postcards.", settings: true)
                } else if !social.hasLoadedProfile && social.profile == nil {
                    ScrollView { ProfileLoadStatus().padding(20) }
                } else if social.profile?.communityRestricted == true {
                    unavailable("Community sharing is paused.", settings: true)
                } else if social.profile?.shareExploration != true {
                    unavailable("Turn on “Quiz scores & postcards” in Profile settings.", settings: true)
                } else if social.friendsLoadFailed || (social.friends.isEmpty && social.isLoadingFriends) {
                    ScrollView { FriendsLoadStatus().padding(20) }
                } else if social.friends.isEmpty {
                    notice("Friend postcards", "Add a friend to exchange postcards.") {
                        InviteFriendButton()
                    }
                } else if !sending && latest != preview {
                    if let latest {
                        notice("This visit changed", "Review the updated visit and choose what to share again.") {
                            Button.haptic("Review updated visit") {
                                selected = nil
                                shareYear = false
                                shareStyles = false
                                error = nil
                                updatedVisit = latest
                            }
                        }
                    } else {
                        unavailable("This visit is no longer in your Journal.")
                    }
                } else if let country = CountryRepository.country(id: preview.countryId), let owner = social.travel.owner,
                          let profile = social.profile, profile.id == owner, let api = social.api {
                    editor(country: country, profile: profile, owner: owner, api: api)
                } else {
                    unavailable("Open this visit from your Journal and try again.")
                }
            }
            .background(Palette.paper)
            .navigationTitle("Share with a friend").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) {
                Button.haptic("Close") { dismiss() }.disabled(sending).accessibilityIdentifier("closeFriendShare")
            } }
            .interactiveDismissDisabled(sending)
            .onChange(of: social.travel.owner) { dismiss() }
            .task { await social.refreshVisibleProfiles(force: true) }
        }
    }

    private func unavailable(_ text: String, settings: Bool = false) -> some View {
        notice("Friend postcards", text) {
            if settings { CommunitySettingsButton() }
        }
    }

    private func notice<Actions: View>(_ title: String, _ detail: String, symbol: String = "person.2",
                                       @ViewBuilder actions: () -> Actions = { EmptyView() }) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                PaperNotice(symbol: symbol, title: title, detail: detail)
                actions()
            }
            .editorialCard().padding(20).frame(maxWidth: 530).frame(maxWidth: .infinity)
        }
    }

    private func editor(country: Country, profile: ExplorerProfile, owner: UUID, api: SocialAPI) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PostcardFront(country: country, byline: "From \(profile.displayName)", year: year, styles: chosen)
                if preview.year != nil { Toggle("Include visit year", isOn: $shareYear) }
                if !styles.isEmpty { Toggle("Include trip styles", isOn: $shareStyles) }
                Eyebrow(text: "Choose one friend")
                ForEach(social.friends) { friend in
                    Button.haptic {
                        selected = friend.id == selected ? nil : friend.id
                    } label: {
                        HStack {
                            Image(systemName: friend.id == selected ? "checkmark.circle.fill" : "circle")
                            Text(friend.displayName)
                            Spacer()
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(friend.id == selected ? .isSelected : [])
                    .accessibilityIdentifier("chooseFriend-\(friend.id.uuidString)")
                }
                Text("Only this friend can open the card. Revoke access in Profile → Postcards → Sent.")
                    .font(.footnote).foregroundStyle(Palette.muted)
                if let error { Text(error).font(.callout).foregroundStyle(Palette.clay) }
                if !social.travel.isSynced(preview) {
                    TravelSyncNotice()
                    if social.travel.isSyncing { ProgressView("Syncing visit") }
                    else if !social.travel.hasConflicts { Button.haptic("Sync visit before sharing") { Task { await social.syncTravel() } } }
                }
                Button.haptic {
                    guard let recipient else { return }
                    Task { await send(api: api, owner: owner, to: recipient.id) }
                } label: {
                    Label(sending ? "Sharing…" : "Share with \(recipient?.displayName ?? "a friend")", systemImage: "paperplane")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large).tint(Palette.forest).foregroundStyle(.white)
                .disabled(recipient == nil || !social.travel.isSynced(preview))
                .accessibilityIdentifier("sharePostcard")
            }
            .foregroundStyle(Palette.pine).padding(20).frame(maxWidth: 530).frame(maxWidth: .infinity)
        }
        .disabled(sending)
    }

    private func send(api: SocialAPI, owner: UUID, to friend: UUID) async {
        guard !sending, !social.friendsLoadFailed, social.travel.owner == owner, social.travel.isSynced(preview), recipient?.id == friend,
              social.isSignedIn, !social.deletionPending, !social.needsProfileSetup,
              social.profile?.shareExploration == true, social.profile?.communityRestricted != true else { return }
        sending = true
        defer { sending = false }
        do {
            try await api.sendPostcard(owner: owner, recipient: friend, visit: preview.id, country: preview.countryId, year: year, styles: chosen)
            sent = true
        } catch SocialError.rejected {
            self.error = "Check your friendship and sharing settings. If this visit is already shared, stop sharing the old card first."
        } catch {
            self.error = "Couldn’t confirm sharing. Check Sent before trying again."
        }
    }
}

struct FriendsPostcardsView: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    // Keep navigation on return, but reload private cards before showing them.
    @State private var detail: Country?
    @State private var sent = false

    var body: some View {
        NavigationStack {
            Group {
                if let owner = social.travel.owner, owner == social.profile?.id, let api = social.api,
                   social.isSignedIn, !social.deletionPending, phase == .active {
                    PostcardMailbox(owner: owner, api: api, sent: $sent, detail: $detail).id(owner)
                } else if phase == .active {
                    ContentUnavailableView("Postcards unavailable", systemImage: "envelope",
                        description: Text("Check your connection and try again."))
                } else {
                    Palette.paper
                }
            }
            .background(Palette.paper)
            .navigationTitle("Postcards").navigationBarTitleDisplayMode(.inline)
            .sheet(item: $detail) { CountryDetailView(country: $0) }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button.haptic("Close") { dismiss() } } }
        }
    }
}

private struct PostcardMailbox: View {
    let owner: UUID
    let api: SocialAPI
    @Binding var sent: Bool
    @State private var cards: [FriendPostcard]?
    @State private var pending: FriendPostcard?
    @Binding var detail: Country?
    @State private var message: String?
    @State private var loading = false
    @State private var revoking = false
    @State private var refreshFailed = false
    @State private var request = UUID()

    var body: some View {
        VStack(spacing: 0) {
            Picker("Postcards", selection: $sent) {
                Text("Received").tag(false)
                Text("Sent").tag(true).accessibilityIdentifier("sentPostcards")
            }.pickerStyle(.segmented).padding(.horizontal, 20).padding(.vertical, 12)
                .onChange(of: sent) { _, showingSent in
                    if !showingSent && refreshFailed { cards = nil; Task { await refresh() } }
                }
            ScrollView {
                VStack(spacing: 16) {
                    if let message {
                        Text(message).font(.callout)
                        if (cards == nil || refreshFailed) && !loading {
                            Button.haptic("Try again") { Task { await refresh() } }
                        }
                    }
                    if let cards {
                        let visible = cards.filter { $0.sent == sent }
                        if visible.isEmpty {
                            PaperNotice(symbol: "envelope.open", title: sent ? "No shared postcards" : "Your inbox is empty",
                                        detail: sent ? "Open a country in Journal and share a visit to send one." :
                                            "Cards from friends will appear here.")
                                .editorialCard()
                        } else {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 310), spacing: 16, alignment: .top)], spacing: 16) {
                                ForEach(visible) { card in
                                    if let country = CountryRepository.country(id: card.countryId) {
                                        VStack {
                                            PostcardFront(country: country, byline: (sent ? "To " : "From ") + card.name,
                                                          year: card.year, styles: card.styles)
                                            Text(Date(timeIntervalSince1970: card.sharedAt), style: .date).font(.caption)
                                            if sent {
                                                Button.haptic("Revoke access", role: .destructive) { pending = card }
                                                    .accessibilityIdentifier("revokePostcard")
                                            } else {
                                                Button.haptic("Explore \(country.name)") { detail = country }
                                            }
                                        }.buttonStyle(.bordered)
                                    }
                                }
                            }
                        }
                    } else if loading { ProgressView("Getting postcards") }
                }.padding(20)
            }
            .refreshable { await refresh() }
        }
        .frame(maxWidth: 820).frame(maxWidth: .infinity)
        .disabled(revoking)
        .task {
            while !Task.isCancelled {
                await refresh()
                do { try await Task.sleep(for: .seconds(20)) } catch { break }
            }
        }
        .confirmationDialog("Stop sharing this postcard?", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), titleVisibility: .visible, presenting: pending) { card in
            Button.haptic("Stop sharing", role: .destructive) { Task { await revoke(card) } }
        } message: { card in Text("\(card.name) will lose access. Your private visit stays in Journal.") }
    }

    private func refresh() async {
        guard !loading, !revoking else { return }
        let run = UUID()
        request = run
        loading = true
        defer { if request == run { loading = false } }
        do {
            let updated = try await api.friendPostcards(owner: owner)
            guard request == run, !Task.isCancelled else { return }
            cards = updated
            refreshFailed = false
            message = nil
        } catch {
            guard request == run else { return }
            refreshFailed = true
            // Keep the owner's sent cards through a transient refresh failure.
            // A received card may have been revoked while offline.
            if let saved = cards?.filter(\.sent), !saved.isEmpty, sent {
                cards = saved
                message = "Couldn’t refresh. Sent postcards may be out of date."
            } else {
                cards = nil
                message = "Couldn’t load your postcards. Check your connection."
            }
        }
    }

    private func revoke(_ card: FriendPostcard) async {
        guard !revoking, card.sent else { return }
        request = UUID()
        loading = false
        revoking = true
        defer { revoking = false }
        do {
            try await api.revokePostcard(owner: owner, id: card.id)
            cards?.removeAll { $0.id == card.id }
            message = "Sharing stopped."
        } catch {
            cards = nil
            message = "Couldn’t confirm this change. Refresh and try again."
        }
    }
}
