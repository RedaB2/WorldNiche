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
            || (!social.hasLoadedProfile && (!social.isLoadingProfile || social.errorMessage != nil))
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
                if isEnabled, social.activeOwner == owner, social.isConnectingInvitation, social.hasPendingInvitation, !needsHelp {
                    ProgressView("Connecting you…")
                        .tint(Palette.pine).foregroundStyle(Palette.pine)
                        .padding(.horizontal, 24).padding(.vertical, 12)
                        .background(Palette.card, in: RoundedRectangle(cornerRadius: 24))
                        .shadow(color: .black.opacity(0.1), radius: 8, y: 3)
                        .padding(16).accessibilityIdentifier("connectingFriendInvitation")
                } else if isEnabled, social.activeOwner == owner, let friend = social.connectedFriend {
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

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    if !social.isConfigured {
                        PaperNotice(symbol: "person.2", title: "Invitations unavailable", detail: "Try again later.")
                    } else if social.deletionPending {
                        PaperNotice(symbol: "person.crop.circle.badge.exclamationmark", title: "Deletion in progress",
                                    detail: "Finish deleting your account in Settings.")
                    } else if social.isSignedIn && !social.hasLoadedProfile && social.hasPendingInvitation {
                        ProfileLoadStatus(forInvitation: true)
                    } else if social.needsProfileSetup && social.hasPendingInvitation {
                        Image(systemName: "person.2.fill")
                            .font(.largeTitle).foregroundStyle(Palette.clay).accessibilityHidden(true)
                        Text("A friend invited you")
                            .scaledFont(size: 32, design: .serif).accessibilityAddTraits(.isHeader)
                        Text("Choose a name to connect. New friends see your Passport countries and exploration count.")
                            .foregroundStyle(Palette.muted)
                            .accessibilityIdentifier("invitationSharingDisclosure")
                        Button.haptic("Finish your profile") { showSetup = true }
                            .buttonStyle(ProfilePrimaryButton())
                            .accessibilityIdentifier("finishProfileForInvitation")
                    } else if social.isConnectingInvitation || (social.hasPendingInvitation && social.invitationMessage == nil) {
                        ProgressView("Connecting you…").accessibilityIdentifier("connectingFriendInvitation")
                    } else if !social.invitationConnected, let message = social.invitationMessage {
                        Image(systemName: "envelope.badge").font(.largeTitle).foregroundStyle(Palette.clay)
                            .accessibilityHidden(true)
                        Text("Invitation unavailable").scaledFont(size: 30, design: .serif)
                            .accessibilityAddTraits(.isHeader)
                        Text(message).foregroundStyle(Palette.muted).accessibilityIdentifier("invitationError")
                        if social.canRetryInvitation {
                            Button.haptic("Try again") {
                                Telemetry.shared.record(.inviteRetried)
                                Task { await social.acceptInvitation() }
                            }
                            .buttonStyle(ProfilePrimaryButton())
                            .disabled(social.isBusy)
                            .accessibilityIdentifier("retryFriendInvitation")
                        }
                    }
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 430).padding(24)
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.center, for: .alignment)
            .scrollBounceBehavior(.basedOnSize)
            .foregroundStyle(Palette.pine).background(Palette.paper)
            .navigationTitle("Friend invitation").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button.haptic("Close") { social.dismissInvitation(); dismiss() }
                }
            }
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
