import AuthenticationServices
import LinkPresentation
import SwiftUI
import UIKit

let profileCheckDisclosure = "Allow WorldNiche to send your name and photo to OpenAI for safety checks before sharing with friends? This includes future edits. Change anytime in Settings."

extension View {
    func refreshSocialProfiles(enabled: Bool = true) -> some View {
        modifier(VisibleSocialProfilesModifier(enabled: enabled))
    }
}

private struct VisibleSocialProfilesModifier: ViewModifier {
    @Environment(SocialStore.self) private var social
    @Environment(\.scenePhase) private var scenePhase
    @State private var visible = false
    let enabled: Bool

    private var refreshID: String {
        "\(visible && enabled && scenePhase == .active)|\(social.isSignedIn)|\(social.profile?.id?.uuidString ?? "pending")"
    }

    func body(content: Content) -> some View {
        content
            .onAppear { visible = true }
            .onDisappear { visible = false }
            .task(id: refreshID) {
                guard visible, enabled, scenePhase == .active, social.isSignedIn else { return }
                await social.refreshVisibleProfiles()
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(5)) }
                    catch { return }
                    guard !Task.isCancelled, visible, enabled, scenePhase == .active else { return }
                    await social.refreshVisibleProfiles()
                }
            }
    }
}

struct ProfileView: View {
    @Environment(SocialStore.self) private var social
    @Environment(DiscoveryJournal.self) private var journal
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var editing: ProfileEditDraft?
    @State private var showSettings = false
    @State private var loggingVisit = false
    @State private var selectedFriend: ExplorerFriend?
    @State private var directory = FriendPassports()
    @State private var showPostcards = false

    var body: some View {
        if social.isSignedIn && !social.hasLoadedProfile {
            NavigationStack {
                ScrollView {
                    ProfileLoadStatus()
                        .padding(24)
                        .frame(maxWidth: 480)
                        .frame(maxWidth: .infinity)
                }
                .defaultScrollAnchor(.center, for: .alignment)
                .scrollBounceBehavior(.basedOnSize)
                .background(Palette.paper)
                .navigationTitle("Profile").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button.haptic("Settings", systemImage: "gearshape") { showSettings = true }
                            .accessibilityIdentifier("profileSettings")
                    }
                }
                .sheet(isPresented: $showSettings) { ProfileSettingsView() }
            }
        } else if social.needsProfileSetup {
            ProfileSetupView()
        } else {
            profileContent
        }
    }

    private var profileContent: some View {
        NavigationStack {
            Group {
                if let profile = social.profile {
                    let travel = PassportSummary(social.travel.visits)
                    ProfileStringPage(name: profile.ownerDisplayName, countries: travel.stamps.map(\.country),
                                      stamps: social.profileStamps, visits: travel.visits.count,
                                      disabled: social.deletionPending,
                                      onSelect: { editing = ProfileEditDraft(side: $0) }, onEdit: { editing = ProfileEditDraft() },
                                      onLogVisit: { loggingVisit = true }, refresh: refresh) {
                        ProfilePhotoAvatar(symbol: profile.avatar, displayName: profile.ownerDisplayName,
                                           path: profile.ownerAvatarPath, localID: profile.localAvatarID, fills: true)
                    } sections: {
                        profileSections(profile)
                    }
                } else {
                    ScrollView {
                        if let message = social.errorMessage {
                            ProfileStatusMessage(message: message).padding(23)
                        }
                    }
                    .refreshable { await refresh() }
                }
            }
            .background(Palette.paper)
            .navigationTitle("Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if social.isConfigured {
                    ToolbarItem(placement: .topBarLeading) {
                        Button.haptic("Postcards", systemImage: "envelope") { showPostcards = true }
                            .accessibilityIdentifier("profilePostcards")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button.haptic("Settings", systemImage: "gearshape") { showSettings = true }
                        .accessibilityIdentifier("profileSettings")
                }
            }
            .sheet(item: $editing) { ProfileEditorView(draft: $0) }
            .sheet(isPresented: $showSettings) { ProfileSettingsView() }
            .fullScreenCover(item: $selectedFriend) { friend in
                if let owner = social.passportOwner { ProfileFriendView(owner: owner, friendID: friend.id) }
            }
            .sheet(isPresented: $showPostcards) { FriendsPostcardsView() }
            .sheet(isPresented: $loggingVisit) { VisitEditor() }
            .watchPassports(directory, enabled: selectedFriend == nil && !showPostcards && editing == nil && !showSettings && !loggingVisit)
            .task { await social.refresh() }
            .task(id: social.profile?.id) { await social.refreshProfileStamps() }
            .refreshSocialProfiles(enabled: editing == nil && !showSettings && !loggingVisit && selectedFriend == nil)
        }
    }

    private func refresh() async {
        await social.refresh()
        await social.refreshProfileStamps()
        await directory.refresh(social)
    }

    private func profileSections(_ profile: ExplorerProfile) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if social.isSignedIn, profile.needsProfileAttention {
                ProfileModerationNotice(profile: profile)
                    .editorialCard()
            } else if let message = social.profileSaveMessage {
                Label(message, systemImage: "checkmark.circle")
                    .font(.subheadline).foregroundStyle(Palette.muted)
                    .accessibilityIdentifier("profileSaveConfirmation")
            }
            friendsSection.tourTarget(.profile)
            if !journal.visitedIDs.isEmpty || !journal.savedIDs.isEmpty {
                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading))
                    : AnyLayout(HStackLayout())
                layout {
                    Label("Your library", systemImage: "book.closed")
                    if !dynamicTypeSize.isAccessibilitySize { Spacer() }
                    HStack(spacing: 4) {
                        Text(journal.visitedIDs.count, format: .number)
                        Text("read")
                    }
                    HStack(spacing: 4) {
                        Text(journal.savedIDs.count, format: .number)
                        Text("saved")
                    }
                }
                .font(.footnote).foregroundStyle(Palette.muted)
            }
            if let message = social.errorMessage {
                ProfileStatusMessage(message: message)
            }
        }
        .padding(.horizontal, 23)
    }

    private var friendsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !social.isConfigured {
                Label("Friend invitations are unavailable.", systemImage: "person.2")
                    .font(.subheadline).foregroundStyle(Palette.muted)
            } else {
                InviteFriendButton(showsHeading: true)
                if social.isLoadingFriends || social.friendsLoadFailed {
                    FriendsLoadStatus()
                }
                if social.friends.isEmpty {
                    if !social.isLoadingFriends && !social.friendsLoadFailed {
                        PaperNotice(symbol: "person.2", title: "Travel together",
                                    detail: "Send a personal invitation to compare your maps.")
                            .editorialCard()
                    }
                } else {
                    if let message = directory.message {
                        Label(message, systemImage: "info.circle").font(.footnote).foregroundStyle(Palette.muted)
                    }
                    LazyVStack(spacing: 0) {
                        ForEach(social.friends) { friend in
                            Button.haptic {
                                Telemetry.shared.record(.friendOpened)
                                selectedFriend = friend
                            } label: {
                                FriendRow(friend: friend, passport: directory.passport(friend.id, in: social))
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("friend-\(friend.id.uuidString)")
                            Divider().overlay(Palette.line)
                        }
                    }
                }
            }
        }
    }
}

struct ProfileLoadStatus: View {
    var forInvitation = false
    @Environment(SocialStore.self) private var social

    var body: some View {
        VStack(spacing: 18) {
            if social.isLoadingProfile {
                ProgressView("Loading your profile…")
                    .accessibilityIdentifier("loadingProfile")
            } else {
                PaperNotice(symbol: "person.crop.circle.badge.exclamationmark", title: "Profile unavailable",
                            detail: "Check your connection. Your saved choices haven’t changed.")
                Button.haptic("Try again") {
                    Task {
                        if forInvitation { await social.acceptInvitation() }
                        else { await social.refresh() }
                    }
                }
                .buttonStyle(ProfilePrimaryButton())
                .accessibilityIdentifier(forInvitation ? "retryInvitationProfile" : "retryLoadProfile")
            }
        }
        .foregroundStyle(Palette.pine)
    }
}

struct FriendsLoadStatus: View {
    @Environment(SocialStore.self) private var social
    @State private var retrying = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if retrying || social.isLoadingFriends {
                ProgressView("Loading friends…").accessibilityIdentifier("loadingFriends")
            } else if social.friendsLoadFailed {
                Label(social.friends.isEmpty ? "We couldn’t load your friends." : "Your friends list may be out of date.",
                      systemImage: "person.2").font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                Button.haptic("Try again") {
                    retrying = true
                    Task {
                        await social.refreshVisibleProfiles(force: true)
                        retrying = false
                    }
                }
                .buttonStyle(.plain).font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                .disabled(!social.canRefreshFriends)
                .accessibilityIdentifier("retryLoadFriends")
            }
        }
        .foregroundStyle(Palette.pine)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A personal invitation always travels with the same sharing disclosure.
struct InviteFriendButton: View {
    var showsHeading = false
    @Environment(SocialStore.self) private var social
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var creating = false
    @State private var failure: String?
    @State private var sharedItem: ProfileSharedItem?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            let stack = typeSize.isAccessibilitySize || !showsHeading
            let layout = stack ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            layout {
                if showsHeading {
                    Text("Friends").scaledFont(size: 32, weight: .semibold, design: .serif).foregroundStyle(Palette.pine)
                        .accessibilityAddTraits(.isHeader)
                    if !stack { Spacer() }
                }
                Button.haptic(action: invite) {
                    HStack(spacing: 8) {
                        if creating { ProgressView().tint(.white).accessibilityHidden(true) }
                        else { Image(systemName: "person.badge.plus").accessibilityHidden(true) }
                        Text(creating ? "Creating link…" : "Add a friend")
                            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.subheadline.bold()).foregroundStyle(.white)
                    .padding(.vertical, 8).padding(.horizontal, 14).frame(minHeight: 44)
                    .background(Palette.forest, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(creating || social.isBusy || social.deletionPending || social.profile?.communityRestricted == true)
                .accessibilityIdentifier("inviteFriend")
            }
            if let failure {
                ProfileStatusMessage(message: failure)
                    .accessibilityIdentifier("inviteFriendError")
            }
            Text("Send to one person. When they open it in WorldNiche, you both share Passport countries and exploration counts.")
                .font(.footnote).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("friendSharingDisclosure")
        }
        .sheet(item: $sharedItem) { item in ProfileShareSheet(url: item.url, invitationTitle: item.invitationTitle) }
    }

    private func invite() {
        guard !creating, !social.isBusy, let owner = social.activeOwner else { return }
        creating = true
        failure = nil
        Task {
            defer { creating = false }
            let url = await social.createInvitation()
            guard social.activeOwner == owner else { return }
            if let url {
                sharedItem = ProfileSharedItem(url: url, invitationTitle: social.profile?.invitationTitle)
            } else {
                failure = social.errorMessage ?? "We couldn’t create a link. Try again."
                social.errorMessage = nil
            }
        }
    }
}

private extension ExplorerProfile {
    var needsProfileAttention: Bool {
        communityRestricted == true || nameModerationStatus == .rejected || photoModerationStatus == .rejected
    }
}

private struct ProfileModerationNotice: View {
    let profile: ExplorerProfile
    @Environment(SocialStore.self) private var social

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if profile.communityRestricted == true {
                Label("Sharing is paused", systemImage: "person.crop.circle.badge.exclamationmark")
                    .font(.headline)
                if let url = social.supportURL { Link("Contact support", destination: url) }
            }
            if profile.nameModerationStatus == .rejected {
                Text("Choose a different name.").font(.headline)
                Text("This name doesn’t meet our community guidelines.")
            }
            if profile.photoModerationStatus == .rejected {
                Text("Choose a different photo.").font(.headline)
                Text("This photo doesn’t meet our community guidelines.")
            }
            Link("Community guidelines", destination: social.communityURL)
        }
        .font(.subheadline)
        .foregroundStyle(Palette.muted)
        .accessibilityIdentifier("profileNeedsAttention")
    }
}

struct ExplorerAvatar: View {
    let avatar: String
    var size: CGFloat = 44

    var body: some View {
        Image(systemName: SocialStore.symbol(for: avatar))
            .font(.system(size: size * 0.41, weight: .light))
            .foregroundStyle(Palette.pine)
            .frame(width: size, height: size)
            .background(Palette.pine.opacity(0.08), in: Circle())
            .accessibilityHidden(true)
    }
}

/// Keep unsaved edits with the presenting profile when iOS replaces its sheet.
@MainActor @Observable
private final class ProfileEditDraft: Identifiable {
    var workspaceID: UUID?
    var name = ""
    var sharing: Bool?
    var automaticChecks = false
    var side: ProfileStampSide
    var stamps: [Country]?
    var photo = ProfilePhotoDraft()
    var submitting = false
    var attemptedSave = false

    init(side: ProfileStampSide = .left) { self.side = side }
}

struct ProfileSetupView: View {
    @State private var draft = ProfileEditDraft()
    var onFinish: (() -> Void)? = nil
    var onCancel: (() -> Void)? = nil

    var body: some View {
        ProfileEditorView(draft: draft, isSetup: true, onFinish: onFinish, onCancel: onCancel)
    }
}

private struct ProfileEditorView: View {
    @Bindable var draft: ProfileEditDraft
    var isSetup = false
    var onFinish: (() -> Void)? = nil
    var onCancel: (() -> Void)? = nil
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    @State private var showSettings = false
    @FocusState private var nameFocused: Bool

    private var trimmedName: String { draft.name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var validName: Bool { ProfileIdentity.validationMessage(for: draft.name) == nil }
    private var needsConsent: Bool { social.profile?.profileCheckConsentRecorded != true }

    private var countries: [Country] { PassportSummary(social.travel.visits).stamps.map(\.country) }

    private func portrait(_ size: CGFloat) -> some View {
        ProfilePhotoAvatar(symbol: social.profile?.avatar ?? "globe", displayName: trimmedName,
                           path: draft.photo.removePhoto ? nil : social.profile?.editableAvatarPath,
                           localID: draft.photo.removePhoto ? nil : social.profile?.localAvatarID,
                           previewData: draft.photo.data, size: size)
            .accessibilityIdentifier("profilePhotoPreview")
    }

    var body: some View {
        NavigationStack {
            Form {
                if let profile = social.profile, profile.needsProfileAttention {
                    Section { ProfileModerationNotice(profile: profile) }.paperRows()
                }
                if isSetup {
                    Section {
                        ProfileSetupCard(name: $draft.name, focused: $nameFocused, countries: countries,
                                         stamps: social.profileStamps, photo: draft.photo)
                            .listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 4, trailing: 4))
                            .listRowBackground(Color.clear)
                    }
                } else {
                    Section {
                        ProfileStampPicker(countries: countries, stamps: draft.stamps ?? social.profileStamps,
                                           side: $draft.side, draft: $draft.stamps, portrait: portrait)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                            .onChange(of: countries.map(\.id)) { _, _ in
                                draft.stamps = nil
                                draft.side = .left
                            }
                    }
                    editIdentity
                }
                Section {
                    Toggle("Quiz scores & postcards", isOn: Binding(
                        get: { draft.sharing ?? social.profile?.shareExploration ?? false },
                        set: { draft.sharing = $0 }
                    ))
                        .accessibilityIdentifier("profileSharingToggle")
                        .disabled(!social.isSignedIn || social.profile?.communityRestricted == true)
                } footer: {
                    Text("Compare weekly scores and send postcards. Turning this off revokes sent cards. Your friend connections stay the same.")
                }
                .paperRows()
                if draft.attemptedSave, let message = social.errorMessage {
                    Section { ProfileStatusMessage(message: message) }.paperRows()
                }
                if isSetup {
                    Section {
                        VStack(spacing: 18) {
                            if needsConsent { ProfileCheckDisclosure() }
                            ProfileCheckActions(needsConsent: needsConsent, saving: draft.submitting,
                                                enabled: validName && !social.isBusy && !draft.photo.loading) { allow in
                                if needsConsent { draft.automaticChecks = allow }
                                save()
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 4, trailing: 4))
                        .listRowBackground(Color.clear)
                    }
                }
                Section {
                    Link("Community guidelines", destination: social.communityURL)
                    if let url = social.privacyPolicyURL { Link("Privacy policy", destination: url) }
                }
                .paperRows()
            }
            .profileNameFeedback(draft.name, focused: nameFocused)
            .disabled(social.deletionPending || draft.submitting)
            .scrollDismissesKeyboard(.interactively)
            .paperList()
            .listSectionSpacing(.compact)
            .navigationTitle(isSetup ? "Your profile" : "Customize profile")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if isSetup {
                        if let onCancel {
                            Button.haptic("Not now", action: onCancel).disabled(social.isBusy)
                        } else {
                            Button.haptic("Settings", systemImage: "gearshape") { showSettings = true }
                                .accessibilityIdentifier("setupSettings")
                        }
                    } else {
                        Button.haptic("Cancel") { dismiss() }.disabled(social.isBusy || draft.submitting)
                    }
                }
                if !isSetup {
                    ToolbarItem(placement: .confirmationAction) {
                        Button.haptic(draft.submitting ? "Saving…" : "Done") { save() }
                            .buttonStyle(.glassProminent).tint(Palette.forest)
                            .disabled(!validName || social.isBusy || social.deletionPending || draft.photo.loading || draft.submitting)
                            .accessibilityIdentifier("saveProfile")
                    }
                }
            }
            .interactiveDismissDisabled(social.isBusy || draft.photo.loading || draft.submitting)
            .sheet(isPresented: $showSettings) { ProfileSettingsView() }
            .task(id: draft.photo.selection) { await draft.photo.load(in: social) }
            .onAppear {
                guard draft.workspaceID == nil, social.activeOwner != nil else { return }
                draft.workspaceID = social.travel.workspaceID
                draft.name = isSetup ? social.suggestedProfileName : social.profile?.editableDisplayName ?? ""
                draft.automaticChecks = social.profile?.automaticProfileChecksEnabled == true
            }
        }
    }

    @ViewBuilder private var editIdentity: some View {
        Section {
            ProfileNameField(name: $draft.name, focused: $nameFocused)
                .frame(maxWidth: .infinity)
                .tourTarget(.profile)
                .listRowInsets(EdgeInsets(top: 4, leading: 1, bottom: 4, trailing: 1))
                .listRowBackground(Color.clear)
        } header: { PaperSectionTitle("Display name") }
        Section {
            ProfilePortraitControls(name: trimmedName, photo: draft.photo, focused: $nameFocused)
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                .listRowBackground(Color.clear)
        } header: { PaperSectionTitle("Portrait · Optional") } footer: {
            Text(social.profileStampsAvailable
                 ? "Friends see your approved name and photo. Each friend can only see stamps you already share with them."
                 : "Friends see your approved name and photo. Stamp choices are on this device for now. Pick a stamp and tap Done to try syncing with connected friends.")
                .foregroundStyle(Palette.muted)
        }
    }

    private func save() {
        guard validName, !draft.submitting, !social.deletionPending, !social.isBusy, !draft.photo.loading, let workspaceID = draft.workspaceID else { return }
        nameFocused = false
        draft.attemptedSave = true
        draft.submitting = true
        Task {
            defer { draft.submitting = false }
            guard workspaceID == social.travel.workspaceID, social.activeOwner != nil else { return }
            if isSetup {
                await social.completeProfileSetup(name: trimmedName, sharing: draft.sharing,
                                                  photoData: draft.photo.data,
                                                  removePhoto: draft.photo.removePhoto,
                                                  automaticChecks: draft.automaticChecks)
                guard workspaceID == social.travel.workspaceID, social.activeOwner != nil else { return }
                if social.hasLoadedProfile && !social.needsProfileSetup { onFinish?() }
                return
            }

            if trimmedName != social.profile?.editableDisplayName || draft.sharing != nil || draft.photo.data != nil || draft.photo.removePhoto {
                await social.saveProfile(name: trimmedName, avatar: social.profile?.avatar ?? "globe", sharing: draft.sharing,
                                         photoData: draft.photo.data, removePhoto: draft.photo.removePhoto)
                guard workspaceID == social.travel.workspaceID, social.activeOwner != nil, social.errorMessage == nil else { return }
                // If saving the shelf fails, retrying should not upload the photo again.
                draft.sharing = nil
                draft.photo = ProfilePhotoDraft()
            }
            if let stamps = draft.stamps, stamps != social.profileStamps || !social.profileStampsAvailable {
                guard await social.saveProfileStamps(stamps.map(\.id)),
                      workspaceID == social.travel.workspaceID, social.activeOwner != nil else { return }
            }
            dismiss()
        }
    }
}

struct ProfileSettingsView: View {
    @Environment(WelcomeTour.self) private var tour: WelcomeTour?
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    @State private var showClearConfirmation = false
    @State private var showDeleteConfirmation = false
    @State private var showRevokeConfirmation = false
    @State private var showManualRevocationConfirmation = false
    @State private var showDeletionAlternatives = false
    @State private var showCheckConsent = false
    @State private var apple = AppleSignInCoordinator()
    @State private var authorizingApple = false
    @State private var deletionError: String?
    @State private var sharedItem: ProfileSharedItem?

    var body: some View {
        // A presented sheet can outlive its root during dismissal. Remove its
        // controls immediately, including any pushed pages and export sheet.
        if !social.isSignedIn {
            Palette.paper.ignoresSafeArea()
        } else if social.deletionPending && social.isBusy {
            ProgressView("Deleting account…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Palette.paper)
        } else {
            settings
        }
    }

    private var settings: some View {
        NavigationStack {
            Form {
                if !social.deletionPending {
                    accountSettings
                    if let tour {
                        Section {
                            Button {
                                dismiss()
                                tour.start()
                            } label: {
                                Label("Take the tour", systemImage: "map")
                            }
                            .accessibilityIdentifier("replayTour")
                        }
                        .paperRows()
                    }
                } else {
                    Section {
                        Label("Deletion isn’t confirmed. Reconnect and try again.", systemImage: "exclamationmark.circle")
                        if let url = social.supportURL {
                            Link("Contact support", destination: url).accessibilityIdentifier("pendingDeletionSupport")
                        }
                        if let url = social.privacyPolicyURL { Link("Privacy policy", destination: url) }
                        AppLicenseLink()
                        Link("Community guidelines", destination: social.communityURL)
                    }
                    .paperRows()
                }
                Section {
                    if !social.deletionPending {
                        Button.haptic("Clear data on this device", role: .destructive) { showClearConfirmation = true }
                            .disabled(social.isBusy)
                            .accessibilityIdentifier("clearLocalData")
                    }
                    if social.isSignedIn || social.deletionPending {
                        Button.haptic(social.deletionPending ? "Finish deleting account and data" : "Delete account and all data", role: .destructive) {
                            showDeleteConfirmation = true
                        }
                        .disabled(social.isBusy)
                        .accessibilityIdentifier("deleteAccountAndData")
                    }
                } header: { PaperSectionTitle("Data controls") } footer: {
                    if !social.deletionPending {
                        Text("Clearing removes this account’s local data, including unsynced edits. Deleting also removes the online account and requires internet access.")
                    }
                }
                .paperRows()
                if authorizingApple {
                    Section { ProgressView("Confirming your Apple account…") }.paperRows()
                }
                if (showDeletionAlternatives || social.deletionPending) && social.requiresAppleAuthorizationForDeletion {
                    Section {
                        Button.haptic("Delete without Apple authorization…", role: .destructive) {
                            showManualRevocationConfirmation = true
                        }
                        .disabled(social.isBusy || authorizingApple)
                        .accessibilityIdentifier("deleteWithManualAppleRevocation")
                    } footer: {
                        Text("If Apple can’t confirm, delete your account here, then remove WorldNiche from Sign in with Apple in Settings.")
                    }
                    .paperRows()
                }
                if let message = deletionError ?? social.errorMessage {
                    Section { ProfileStatusMessage(message: message) }.paperRows()
                }
            }
            .paperList()
            .navigationTitle("Settings")
            .disabled(authorizingApple)
            .interactiveDismissDisabled(authorizingApple || social.isBusy)
            .toolbar {
                if !social.deletionPending {
                    ToolbarItem(placement: .confirmationAction) {
                        Button.haptic("Done") { dismiss() }.disabled(authorizingApple || social.isBusy)
                    }
                }
            }
            .sheet(item: $sharedItem) { item in ProfileShareSheet(url: item.url) }
            .confirmationDialog("Check your profile before sharing?", isPresented: $showCheckConsent, titleVisibility: .visible) {
                Button("Allow") { Task { await social.setProfileCheckConsent(enabled: true) } }
                Button("Not now", role: .cancel) { }
            } message: { Text(profileCheckDisclosure) }
            .confirmationDialog("Clear data on this device?", isPresented: $showClearConfirmation, titleVisibility: .visible) {
                Button("Clear device data", role: .destructive) {
                    Task { await social.clearLocalData() }
                }
            } message: {
                Text("This signs you out and erases this account’s local data, including unsynced edits and any imported Journal backup. Your online data and sharing stay in place.")
            }
            .confirmationDialog("Delete your account and all data?", isPresented: $showDeleteConfirmation, titleVisibility: .visible) {
                Button("Delete account and all data", role: .destructive) { deleteAccount() }
                    .accessibilityIdentifier("confirmDeleteAccount")
            } message: {
                Text("This permanently deletes your account, Journal, photos, stars, postcards, profile, friendships, links and exploration. Unsynced edits and any imported Journal backup on this device will be lost. This can’t be undone.")
            }
            .confirmationDialog("Delete WorldNiche data and finish Apple removal manually?", isPresented: $showManualRevocationConfirmation, titleVisibility: .visible) {
                Button("Delete account and all data", role: .destructive) {
                    deletionError = nil
                    Task { await social.deleteAccountAndData(appleManualRevocation: true) }
                }
            } message: {
                Text("This permanently deletes your account and data, including unsynced edits and any imported Journal backup. We’ll show how to remove WorldNiche from your Apple Account. This can’t be undone.")
            }
            .confirmationDialog("Revoke your invitation links?", isPresented: $showRevokeConfirmation, titleVisibility: .visible) {
                Button("Revoke links", role: .destructive) { Task { await social.revokeInvitations() } }
            } message: {
                Text("Unused links will stop working. Your friendships stay connected.")
            }
        }
    }

    @ViewBuilder private var accountSettings: some View {
        Section {
            Button.haptic("Sign out") { Task { await social.signOut() } }
                .disabled(social.isBusy)
                .accessibilityIdentifier("signOut")
            if !social.requiresAppleAuthorizationForDeletion, social.isAppleSignInAvailable {
                Button.haptic("Connect Sign in with Apple") { connectApple() }
                    .disabled(social.isBusy)
                    .accessibilityIdentifier("connectAppleIdentity")
                Text("Use Apple next time and keep this profile and friends.")
                    .font(.footnote).foregroundStyle(Palette.muted)
            }
        } header: { PaperSectionTitle("Account") }
        .paperRows()
        QuizReminderSettings().paperRows()
        PostVisitSettings().paperRows()
        #if DEBUG && targetEnvironment(simulator)
        if PostVisitReminders.shared.canSimulate {
            Button("Simulate departure") { PostVisitReminders.shared.simulatePostVisit() }
                .paperRows()
                .accessibilityIdentifier("simulatePostVisit")
        }
        #endif
        if !social.needsProfileSetup, let profile = social.profile {
            Section {
                Toggle("Quiz scores & postcards", isOn: Binding(
                    get: { social.profile?.shareExploration ?? false },
                    set: { value in
                        Task {
                            guard let owner = social.activeOwner, profile.id == owner else { return }
                            await social.saveProfile(name: profile.editableDisplayName, avatar: profile.avatar, sharing: value)
                        }
                    }
                ))
                .disabled(social.isBusy || profile.communityRestricted == true)
                .accessibilityIdentifier("settingsSharingToggle")
                Button.haptic("Revoke invitation links") { showRevokeConfirmation = true }
                    .disabled(social.isBusy)
            } header: { PaperSectionTitle("Sharing") } footer: {
                Text("Compare weekly scores and send postcards. Turning this off revokes sent cards. Remove a friend in Profile to stop sharing your Passport.")
            }
            .paperRows()
            Section {
                Toggle("Automatic profile checks", isOn: Binding(
                    get: { social.profile?.automaticProfileChecksEnabled == true },
                    set: { enabled in
                        if enabled { showCheckConsent = true }
                        else { Task { await social.setProfileCheckConsent(enabled: false) } }
                    }
                ))
                .disabled(social.isBusy)
                .accessibilityIdentifier("automaticProfileChecks")
            } header: { PaperSectionTitle("Profile safety") } footer: {
                Text(social.profile?.automaticProfileChecksEnabled == true
                     ? "OpenAI checks your name and photo before friends see them."
                     : "Our team reviews changes manually. This may take longer.")
            }
            .paperRows()
        }
        Section {
            GuestImportLink()
            if Telemetry.shared.available {
                NavigationLink("Usage & diagnostics") { AnalyticsPreferences() }
                    .accessibilityIdentifier("settingsAnalytics")
            }
            NavigationLink("Privacy & your data") { ProfilePrivacyView() }
                .accessibilityIdentifier("profilePrivacyDetails")
            if let url = social.privacyPolicyURL {
                Link("Privacy policy", destination: url)
            }
            if let url = social.supportURL {
                Link("Contact support", destination: url)
            }
            AppLicenseLink()
            Link("Community guidelines", destination: social.communityURL)
            Button.haptic("Export my data", systemImage: "square.and.arrow.up") {
                Task {
                    if let url = await social.exportData() { sharedItem = ProfileSharedItem(url: url) }
                }
            }
            .disabled(social.isBusy || social.deletionPending)
            .accessibilityIdentifier("exportMyData")
        } header: { PaperSectionTitle("Privacy") }
        .paperRows()
    }

    private func deleteAccount() {
        deletionError = nil
        let workspaceID = social.travel.workspaceID
        Task {
            guard workspaceID == social.travel.workspaceID, social.isSignedIn else { return }
            if social.deletionPending || !social.requiresAppleAuthorizationForDeletion {
                // A previous request may have deleted the account and revoked
                // Apple access. Confirm it with retained proof before asking
                // Apple for another authorization that may no longer exist.
                let result = await social.deleteAccountAndData()
                guard result == .appleAuthorizationRequired, social.isSignedIn else { return }
            }
            let authorizationWorkspace = social.travel.workspaceID
            showDeletionAlternatives = true
            authorizingApple = true
            do {
                let authorization = try await apple.authorize()
                authorizingApple = false
                guard authorizationWorkspace == social.travel.workspaceID, social.isSignedIn else { return }
                await social.deleteAccountAndData(appleAuthorizationCode: authorization.authorizationCode,
                                                  appleNonce: authorization.nonce)
            } catch {
                authorizingApple = false
                if !AppleSignInCoordinator.isCancellation(error) {
                    deletionError = "Apple authorization couldn’t be completed. Try again, or delete your WorldNiche account and finish Apple removal manually."
                }
            }
        }
    }

    private func connectApple() {
        deletionError = nil
        let workspaceID = social.travel.workspaceID
        authorizingApple = true
        Task {
            defer { authorizingApple = false }
            do {
                let authorization = try await apple.authorize()
                guard workspaceID == social.travel.workspaceID, social.activeOwner != nil else { return }
                await social.linkAppleIdentity(identityToken: authorization.identityToken, nonce: authorization.nonce)
            } catch {
                if !AppleSignInCoordinator.isCancellation(error) {
                    deletionError = "Apple authorization couldn’t be completed. Your existing account is unchanged."
                }
            }
        }
    }
}

struct ProfileFriendView: View {
    let owner: UUID
    let friendID: UUID
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    @State private var showRemove = false
    @State private var showBlock = false
    @State private var report: ProfileReportDraft?

    private var currentFriend: ExplorerFriend? {
        guard social.passportOwner == owner else { return nil }
        return social.friends.first { $0.id == friendID }
    }

    var body: some View {
        NavigationStack {
            if let friend = currentFriend {
                detail(friend)
            } else {
                Palette.paper.ignoresSafeArea().onAppear { dismiss() }
            }
        }
    }

    private func detail(_ friend: ExplorerFriend) -> some View {
        FriendPassportView(owner: owner, friend: friend)
            .navigationTitle("Friend")
            .refreshSocialProfiles(enabled: report == nil)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button.haptic("Done") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Friend options", systemImage: "ellipsis") {
                        Button("Report profile", systemImage: "flag") { report = ProfileReportDraft() }
                        Button("Remove friend", systemImage: "person.badge.minus", role: .destructive) { showRemove = true }
                        Button("Block person", systemImage: "hand.raised", role: .destructive) { showBlock = true }
                    }.disabled(social.isBusy)
                }
            }
            .sheet(item: $report) { ProfileReportView(friend: friend, draft: $0) }
            .confirmationDialog("Remove \(friend.displayName)?", isPresented: $showRemove, titleVisibility: .visible) {
                Button("Remove friend", role: .destructive) {
                    Task {
                        await social.removeFriend(id: friend.id)
                        if social.errorMessage == nil { dismiss() }
                    }
                }
            } message: {
                Text("You’ll stop seeing each other’s Passport, exploration count and postcards. Your own trips stay in your Journal.")
            }
            .confirmationDialog("Block \(friend.displayName)?", isPresented: $showBlock, titleVisibility: .visible) {
                Button("Block person", role: .destructive) {
                    Task {
                        await social.blockFriend(id: friend.id)
                        if social.errorMessage == nil { dismiss() }
                    }
                }
            } message: {
                Text("This removes your friendship and prevents this person from connecting with you through an invitation.")
            }
    }
}

@MainActor @Observable
private final class ProfileReportDraft: Identifiable {
    var reason = ProfileReportReason.inappropriateName
    var details = ""
    var submitted = false
}

private struct ProfileReportView: View {
    let friend: ExplorerFriend
    @Bindable var draft: ProfileReportDraft
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss

    private var count: Int { draft.details.trimmingCharacters(in: .whitespacesAndNewlines).count }
    private var tooLong: Bool { count > ProfileReportReason.detailsLimit }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Reason", selection: $draft.reason) {
                        ForEach(ProfileReportReason.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                } header: { PaperSectionTitle("Report \(friend.displayName)") } footer: {
                    Text("We receive this profile’s ID, your reason and any details. The other person won’t see who reported them. You can block them from their profile.")
                }
                .paperRows()
                Section {
                    TextField("Anything else we should know?", text: $draft.details, axis: .vertical)
                        .lineLimit(3...6)
                        .accessibilityIdentifier("reportDetails")
                } header: { PaperSectionTitle("Details, optional") } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(tooLong ? "Use \(ProfileReportReason.detailsLimit) characters or fewer. You entered \(count)."
                             : "\(count) of \(ProfileReportReason.detailsLimit) characters")
                            .font(.footnote.monospacedDigit()).foregroundStyle(tooLong ? Palette.pine : Palette.muted)
                            .accessibilityIdentifier("reportDetailsCount")
                        Text("Please leave out passwords, private contact details and other sensitive information.")
                    }
                }
                .paperRows()
                if let message = social.errorMessage { Section { ProfileStatusMessage(message: message) }.paperRows() }
            }
            .paperList()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Report profile")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button.haptic("Cancel") { dismiss() }.disabled(social.isBusy) }
                ToolbarItem(placement: .confirmationAction) {
                    Button.haptic("Submit") {
                        Task {
                            await social.reportFriend(id: friend.id, reason: draft.reason.rawValue, details: draft.details)
                            if social.errorMessage == nil { draft.submitted = true }
                        }
                    }
                    .buttonStyle(.glassProminent).tint(Palette.forest)
                    .disabled(social.isBusy || tooLong)
                }
            }
            .alert("Report sent", isPresented: $draft.submitted) {
                Button("Done") { dismiss() }
            } message: {
                Text("Our team will review your report. The other person won’t be notified.")
            }
            .interactiveDismissDisabled(social.isBusy || count > 0)
        }
    }
}

private struct AppLicenseLink: View {
    @Environment(SocialStore.self) private var social

    var body: some View {
        Link("App License", destination: social.appLicenseURL)
            .accessibilityHint("Apple’s standard app license")
    }
}

struct ProfilePrivacyView: View {
    @Environment(SocialStore.self) private var social

    var body: some View {
        List {
            Section {
                Label("Your Journal and Passport start private.", systemImage: "lock")
                    .scaledFont(size: 22, design: .serif).foregroundStyle(Palette.pine)
                Text("Visits, rankings, photos, notes, bookmarks and reading dates sync to your account. Changes made offline need to sync before they’re available on another device.")
                DisclosureGroup("Importing an older Journal") {
                    Text("Only import your own entries. Visits, rankings and photos sync to your account. Connected friends see imported country stamps. The backup, imported notes, bookmarks and reading history stay on this device. Saving a new edit syncs the change.")
                }
            }
            .paperRows()
            Section {
                DisclosureGroup("Profile and friends") {
                    Text("Sign in with Apple protects your account. Friends never see your email. WorldNiche doesn’t request contacts.")
                    Text("Use a nickname and optional photo for friends. Only approved updates appear to them. Profile photos lose their original camera and location metadata.")
                    Text("With your permission, OpenAI checks profile names and photos. Otherwise our team reviews them. Change future checks in Settings.")
                    Text("WorldNiche stores your profile, sharing choice, friendships, invitations, blocks and reports online. Open a friend’s profile to remove, report or block them.")
                }
                DisclosureGroup("What others can see") {
                    Text("When you connect Passports, you both see the countries you’ve visited and how many countries you’ve explored. New trips update the map as they sync. Dates, your own stars, photos, notes, bookmarks and the places you read about stay private.")
                    Text("Open a friend’s Passport to compare countries. Remove or block that friend to stop sharing. Older friendships keep their selected stamps until you withdraw them. Copies sent through iOS can’t be recalled.")
                    Text("Quiz scores and postcards are optional. Turning them off revokes sent cards. When you give a country stars, they count toward its travelers’ average, never with your name. The average shows once three travelers have rated it. Clear your stars to take them out.")
                }
                DisclosureGroup("Photos") {
                    Text("Find visits in Photos checks dates and locations on this device. Choose selected photos or your library. Change access in iOS Settings.")
                    Text("The scan never opens, uploads or attaches images. Results aren’t saved. Only confirmed countries and optional visit dates become private visits.")
                    Text("Your travel replay shows some of your pictures on this device. The replay never uploads them. A video leaves only when you share it.")
                    Text("To add photos to a visit, you choose them from your library inside WorldNiche. Only the ones you add are kept, privately. Your profile photo uses Apple’s picker, which needs no library access.")
                }
                DisclosureGroup("Post-visit reminders") {
                    Text("Optional reminders use approximate location to suggest countries you’ve left, excluding home. Coordinates are never saved or sent. Always access enables background checks. The country may appear on your Lock Screen.")
                    Text("Home, current country and up to six suggestions stay on this device. Suggestions expire after seven days and clear at the next check. Turning reminders off or switching accounts clears this information. Only you can add a visit.")
                }
                DisclosureGroup("Readings, music and Ask Niche") {
                    Text("Overviews and population figures are bundled. The full facts catalog downloads together. Reading position stays on this device.")
                    Text("Music charts tell Apple or Tuneping which country you requested. Opening a link connects to its publisher. Ask Niche uses Apple Intelligence on supported devices. Your chat stays on this device.")
                    Text("WorldNiche has no ads or cross-app tracking. Where available, sharing usage and crash reports with PostHog is optional and off by default. You can change this in Settings.")
                }
                DisclosureGroup("Export or delete data") {
                    Text("Use Settings to export your data, clear this account’s data on this device or delete your account online. Clearing or deleting removes unsynced changes and imported backups. Deletion requires internet access.")
                }
            }
            .paperRows()
            Section {
                if let url = social.privacyPolicyURL { Link("Read the privacy policy", destination: url) }
                AppLicenseLink()
                if let url = social.supportURL { Link("Contact support", destination: url) }
            }
            .paperRows()
        }
        .paperList()
        .navigationTitle("Privacy & your data")
    }
}

struct ProfileStatusMessage: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "exclamationmark.circle")
            .font(.footnote)
            .foregroundStyle(Palette.muted)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("profileStatusMessage")
    }
}

private struct ProfileSharedItem: Identifiable {
    let id = UUID()
    let url: URL
    var invitationTitle: String? = nil
}

private struct ProfileShareSheet: UIViewControllerRepresentable {
    let url: URL
    var invitationTitle: String? = nil

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let item: Any
        if let invitationTitle {
            item = ProfileInviteShareSource(url: url, title: invitationTitle)
        } else {
            item = url
        }
        return UIActivityViewController(activityItems: [item], applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

@MainActor
private final class ProfileInviteShareSource: NSObject, @MainActor UIActivityItemSource {
    private let url: URL
    private let metadata: LPLinkMetadata

    init(url: URL, title: String) {
        self.url = url
        let metadata = LPLinkMetadata()
        metadata.originalURL = url
        metadata.url = url
        metadata.title = title
        if let logo = UIImage(named: "BrandIcon") {
            metadata.iconProvider = NSItemProvider(object: logo)
            metadata.imageProvider = NSItemProvider(object: logo)
        }
        self.metadata = metadata
        super.init()
    }

    func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
        url
    }

    func activityViewController(_ activityViewController: UIActivityViewController,
                                itemForActivityType activityType: UIActivity.ActivityType?) -> Any? {
        url
    }

    func activityViewController(_ activityViewController: UIActivityViewController,
                                subjectForActivityType activityType: UIActivity.ActivityType?) -> String {
        metadata.title ?? "Connect Passports with me"
    }

    func activityViewControllerLinkMetadata(_ activityViewController: UIActivityViewController) -> LPLinkMetadata? {
        // Supply local artwork and text so the share sheet never needs to preview the token URL.
        metadata
    }
}
