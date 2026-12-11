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

struct ShareWithFriendsView: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    let visit: TravelVisit
    @State private var selected: UUID?
    @State private var shareYear = false
    @State private var shareStyles = false
    @State private var sending = false
    @State private var error: String?
    @State private var sent = false
    private var year: Int? { shareYear ? visit.year : nil }
    private var styles: [String] { visit.styles.filter { TravelStyle(rawValue: $0) != nil } }
    private var chosen: [String] { shareStyles ? styles : [] }
    private var recipient: ExplorerFriend? { social.friends.first { $0.id == selected } }

    var body: some View {
        NavigationStack {
            Group {
                if !social.isSignedIn || social.deletionPending {
                    unavailable("Sign in and log a visit in your account to share a postcard.")
                } else if social.profile?.communityRestricted == true {
                    unavailable("Community sharing is paused.")
                } else if social.profile?.shareExploration != true {
                    unavailable("Friend sharing is off. You can change who sees your explored countries in Profile settings.")
                } else if social.friends.isEmpty {
                    unavailable("Add a friend from Profile to exchange postcards.")
                } else if let country = CountryRepository.country(id: visit.countryId), let owner = social.travel.owner,
                          let profile = social.profile, profile.id == owner, let api = social.api {
                    if sent {
                        ContentUnavailableView("Postcard shared", systemImage: "checkmark.circle",
                            description: Text("To stop sharing, open Postcards in Journal and choose Sent."))
                    } else {
                        editor(country: country, profile: profile, owner: owner, api: api)
                    }
                }
            }
            .background(Palette.paper)
            .navigationTitle("Share with a friend").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) {
                Button.haptic("Close") { dismiss() }.disabled(sending)
            } }
            .interactiveDismissDisabled(sending)
            .onChange(of: social.travel.owner) { dismiss() }
            .task { await social.refreshVisibleProfiles(force: true) }
        }
    }

    private func unavailable(_ text: String) -> some View {
        ContentUnavailableView("Friend postcards", systemImage: "person.2", description: Text(text))
    }

    private func editor(country: Country, profile: ExplorerProfile, owner: UUID, api: SocialAPI) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Eyebrow(text: "Postcard preview")
                PostcardFront(country: country, byline: "From \(profile.displayName)", year: year, styles: chosen)
                if visit.year != nil { Toggle("Include visit year", isOn: $shareYear) }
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
                Text("Only your selected friend can open this card. You can revoke access from Sent in Journal.")
                    .font(.footnote).foregroundStyle(Palette.muted)
                if let error { Text(error).font(.callout).foregroundStyle(.red) }
                if !social.travel.isSynced(visit) {
                    if social.travel.isSyncing { ProgressView("Syncing visit") }
                    else { Button.haptic("Sync visit before sharing") { Task { await social.syncTravel() } } }
                }
                Button.haptic {
                    guard let recipient else { return }
                    Task { await send(api: api, owner: owner, to: recipient.id) }
                } label: {
                    Label(sending ? "Sharing…" : "Share with \(recipient?.displayName ?? "a friend")", systemImage: "paperplane")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large).tint(Palette.forest).foregroundStyle(.white)
                .disabled(recipient == nil || !social.travel.isSynced(visit))
                .accessibilityIdentifier("sharePostcard")
            }
            .foregroundStyle(Palette.pine).padding(20).frame(maxWidth: 530).frame(maxWidth: .infinity)
        }
        .disabled(sending)
    }

    private func send(api: SocialAPI, owner: UUID, to friend: UUID) async {
        guard !sending, social.travel.owner == owner, social.travel.isSynced(visit), recipient?.id == friend else { return }
        sending = true
        defer { sending = false }
        do {
            try await api.sendPostcard(owner: owner, recipient: friend, visit: visit.id, country: visit.countryId, year: year, styles: chosen)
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

    var body: some View {
        NavigationStack {
            Group {
                if let owner = social.travel.owner, owner == social.profile?.id, let api = social.api,
                   social.isSignedIn, !social.deletionPending, phase == .active {
                    PostcardMailbox(owner: owner, api: api).id(owner)
                } else if phase == .active {
                    ContentUnavailableView("Friend postcards", systemImage: "envelope",
                        description: Text("Sign in from Profile to see postcards sent by your friends."))
                } else {
                    Palette.paper
                }
            }
            .background(Palette.paper)
            .navigationTitle("Postcards").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button.haptic("Close") { dismiss() } } }
        }
    }
}

private struct PostcardMailbox: View {
    let owner: UUID
    let api: SocialAPI
    @State private var sent = false
    @State private var cards: [FriendPostcard]?
    @State private var pending: FriendPostcard?
    @State private var detail: Country?
    @State private var message: String?
    @State private var loading = false
    @State private var revoking = false
    @State private var request = UUID()

    var body: some View {
        VStack(spacing: 0) {
            Picker("Postcards", selection: $sent) {
                Text("Received").tag(false)
                Text("Sent").tag(true).accessibilityIdentifier("sentPostcards")
            }.pickerStyle(.segmented).padding(.horizontal, 20).padding(.vertical, 12)
            ScrollView {
                VStack(spacing: 16) {
                    if let message { Text(message).font(.callout) }
                    if let cards {
                        let visible = cards.filter { $0.sent == sent }
                        if visible.isEmpty {
                            ContentUnavailableView(sent ? "No shared postcards" : "Your inbox is empty",
                                systemImage: "envelope.open",
                                description: Text(sent ? "Share a visit from your journal to send a postcard." :
                                    "Postcards friends share with you will appear here."))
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
                    else { Button.haptic("Try again") { Task { await refresh() } } }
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
        .sheet(item: $detail) { CountryDetailView(country: $0) }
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
            message = nil
        } catch {
            guard request == run else { return }
            cards = nil
            message = "Connect to refresh postcards."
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
