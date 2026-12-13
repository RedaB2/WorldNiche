import SwiftUI

struct FriendInvitationView: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    @State private var showSetup = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Spacer()
                if social.invitationConnected, let preview = social.pendingInvitation {
                    ProfilePhotoAvatar(symbol: preview.avatar, displayName: preview.displayName, size: 80)
                    Text("You’re friends with \(ProfileIdentity.displayName(for: preview.displayName))")
                        .scaledFont(size: 32, design: .serif).multilineTextAlignment(.center)
                    Text("Find their Passport in Profile → Friends.")
                        .font(.body).foregroundStyle(Palette.muted).multilineTextAlignment(.center)
                    Button.haptic("Done") { social.dismissInvitation() }
                        .buttonStyle(.glassProminent).tint(Palette.forest)
                        .accessibilityIdentifier("friendInvitationDone")
                } else if !social.isConfigured {
                    ContentUnavailableView("Invitations unavailable", systemImage: "person.2", description: Text("Try again later."))
                } else if social.deletionPending {
                    ContentUnavailableView("Deletion in progress", systemImage: "person.crop.circle.badge.exclamationmark", description: Text("Finish deleting your account in Settings."))
                } else if social.isSignedIn && !social.hasLoadedProfile && social.hasPendingInvitation {
                    if social.isBusy || social.errorMessage == nil {
                        ProgressView("Loading your profile…")
                    } else {
                        Text("We couldn’t load your profile yet.")
                            .foregroundStyle(Palette.muted).multilineTextAlignment(.center)
                        Button.haptic("Try again") { Task { await social.refresh() } }
                            .buttonStyle(.glassProminent).tint(Palette.forest)
                            .accessibilityIdentifier("retryInvitationProfile")
                    }
                } else if social.needsProfileSetup && social.hasPendingInvitation {
                    Text("A friend invited you")
                        .scaledFont(size: 32, design: .serif).multilineTextAlignment(.center)
                    Text("Choose a name to continue. A nickname is fine.")
                        .foregroundStyle(Palette.muted).multilineTextAlignment(.center)
                    Button.haptic("Finish your profile") { showSetup = true }
                        .buttonStyle(.glassProminent).tint(Palette.forest)
                        .accessibilityIdentifier("finishProfileForInvitation")
                } else if let preview = social.pendingInvitation, preview.sharesPassport,
                          !social.isConnectingInvitation, social.invitationMessage == nil {
                    ProfilePhotoAvatar(symbol: preview.avatar, displayName: preview.displayName, size: 80)
                    Text("Connect with \(ProfileIdentity.displayName(for: preview.displayName))?")
                        .scaledFont(size: 32, design: .serif).multilineTextAlignment(.center)
                    Text("You’ll both see each other’s Passport countries and exploration count. Your Journal stays private.")
                        .foregroundStyle(Palette.muted).multilineTextAlignment(.center)
                        .accessibilityIdentifier("connectFriendDisclosure")
                    Button.haptic("Connect") { Task { await social.connectFriend(previewID: preview.id) } }
                        .buttonStyle(.glassProminent).tint(Palette.forest).controlSize(.large)
                        .disabled(social.isBusy).accessibilityIdentifier("connectFriend")
                } else if social.isConnectingInvitation || (social.hasPendingInvitation && social.invitationMessage == nil) {
                    ProgressView("Connecting you…").accessibilityIdentifier("connectingFriendInvitation")
                }
                if !social.invitationConnected, let message = social.invitationMessage {
                    Text(message).font(.callout).foregroundStyle(Palette.muted).multilineTextAlignment(.center)
                        .accessibilityIdentifier("invitationError")
                    if social.canRetryInvitation {
                        Button.haptic("Try again") {
                            Telemetry.shared.record(.inviteRetried)
                            Task { await social.acceptInvitation() }
                        }
                            .buttonStyle(.glassProminent).tint(Palette.forest)
                            .disabled(social.isBusy)
                            .accessibilityIdentifier("retryFriendInvitation")
                    }
                }
                Spacer()
            }.padding(28).foregroundStyle(Palette.pine).frame(maxWidth: .infinity)
                .background(Palette.paper)
                .navigationTitle("Friend invitation").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button.haptic("Close") { social.dismissInvitation(); dismiss() } } }
                .sheet(isPresented: $showSetup) {
                    ProfileSetupView(onFinish: { showSetup = false }, onCancel: { showSetup = false })
                }
        }
    }
}

struct CountryFriendsView: View {
    let country: Country
    @Environment(SocialStore.self) private var social
    @State private var directory = FriendPassports()
    @State private var selected: ExplorerFriend?

    private var travelers: [ExplorerFriend] {
        social.friends.filter { friend in
            guard let passport = directory.passport(friend.id, in: social) else { return false }
            return passport.theirs?.countries.contains(country.id) ?? passport.received.contains { $0.countryId == country.id }
        }
    }

    var body: some View {
        Group {
            if !travelers.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Friends who visited").scaledFont(size: 22, design: .serif)
                    ForEach(travelers) { friend in
                        Button.haptic { selected = friend } label: {
                            HStack(spacing: 12) {
                                ProfilePhotoAvatar(symbol: friend.avatar, displayName: friend.displayName,
                                                   path: friend.avatarPath, size: 38)
                                Text(ProfileIdentity.displayName(for: friend.displayName))
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption)
                            }.frame(minHeight: 46).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier("countryFriend-\(friend.id.uuidString)")
                    }
                }
                .foregroundStyle(Palette.pine).editorialCard()
            } else { Color.clear.frame(height: 0) }
        }
        .watchPassports(directory, enabled: selected == nil)
        .fullScreenCover(item: $selected) { friend in
            if let owner = social.passportOwner { ProfileFriendView(owner: owner, friendID: friend.id) }
        }
    }
}
