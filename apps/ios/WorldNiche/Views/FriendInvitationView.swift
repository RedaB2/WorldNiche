import SwiftUI

struct FriendInvitationPresentation: ViewModifier {
    let owner: UUID
    @Environment(SocialStore.self) private var social
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    private var needsHelp: Bool {
        guard isEnabled, social.activeOwner == owner, social.presentsInvitation, !social.invitationConnected else { return false }
        return social.invitationMessage != nil || social.needsProfileSetup || !social.isConfigured
            || (!social.hasLoadedProfile && social.errorMessage != nil)
    }

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: Binding(
                get: { needsHelp },
                set: { if !$0 && needsHelp { social.dismissInvitation() } }
            )) {
                FriendInvitationView()
            }
            .overlay(alignment: .top) {
                if isEnabled, social.activeOwner == owner, let friend = social.connectedFriend {
                    banner(friend)
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.25), value: isEnabled && social.invitationConnected)
    }

    private func banner(_ friend: FriendConnection) -> some View {
        let message = "You’re friends with \(ProfileIdentity.displayName(for: friend.displayName))"
        return HStack(spacing: 12) {
            Image(systemName: "person.2.fill")
                .font(.title2).foregroundStyle(PassportMap.gold).accessibilityHidden(true)
            Text(message)
                .font(.headline).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("friendConnectedBanner")
            Button.haptic { social.dismissInvitation() } label: {
                Image(systemName: "xmark")
                    .font(.subheadline.bold()).frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
            .accessibilityIdentifier("dismissFriendBanner")
        }
        .foregroundStyle(.white)
        .padding(.leading, 18).padding(.trailing, 2).padding(.vertical, 5)
        .background(Palette.forest, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
        .padding(.horizontal, 16).padding(.top, 8)
        .privacySensitive()
        .task(id: friend.id) {
            if voiceOver {
                AccessibilityNotification.Announcement(message).post()
                return
            }
            #if DEBUG && targetEnvironment(simulator)
            // The manual dismissal test must only pass when the button closes the banner.
            if SocialUITestFixture.isActive && ProcessInfo.processInfo.arguments.contains("-worldniche-hold-friend-banner") {
                return
            }
            #endif
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            if social.activeOwner == owner && social.connectedFriend?.id == friend.id {
                social.dismissInvitation()
            }
        }
    }
}

private struct FriendInvitationView: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    @State private var showSetup = false

    private func invitationButton(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button.haptic(action: action) {
            Text(title).foregroundStyle(.white)
        }
        .buttonStyle(.glassProminent).tint(Palette.forest)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Spacer()
                if !social.isConfigured {
                    ContentUnavailableView("Invitations unavailable", systemImage: "person.2", description: Text("Try again later."))
                } else if social.deletionPending {
                    ContentUnavailableView("Deletion in progress", systemImage: "person.crop.circle.badge.exclamationmark", description: Text("Finish deleting your account in Settings."))
                } else if social.isSignedIn && !social.hasLoadedProfile && social.hasPendingInvitation {
                    if social.isBusy || social.errorMessage == nil {
                        ProgressView("Loading your profile…")
                    } else {
                        Text("We couldn’t load your profile yet.")
                            .foregroundStyle(Palette.muted).multilineTextAlignment(.center)
                        invitationButton("Try again") { Task { await social.acceptInvitation() } }
                            .accessibilityIdentifier("retryInvitationProfile")
                    }
                } else if social.needsProfileSetup && social.hasPendingInvitation {
                    Text("A friend invited you")
                        .scaledFont(size: 32, design: .serif).multilineTextAlignment(.center)
                    Text("Choose a name to connect. New friends see your Passport countries and exploration count.")
                        .foregroundStyle(Palette.muted).multilineTextAlignment(.center)
                    invitationButton("Finish your profile") { showSetup = true }
                        .accessibilityIdentifier("finishProfileForInvitation")
                } else if social.isConnectingInvitation || (social.hasPendingInvitation && social.invitationMessage == nil) {
                    ProgressView("Connecting you…").accessibilityIdentifier("connectingFriendInvitation")
                }
                if !social.invitationConnected, let message = social.invitationMessage {
                    Text(message).font(.callout).foregroundStyle(Palette.muted).multilineTextAlignment(.center)
                        .accessibilityIdentifier("invitationError")
                    if social.canRetryInvitation {
                        invitationButton("Try again") {
                            Telemetry.shared.record(.inviteRetried)
                            Task { await social.acceptInvitation() }
                        }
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
