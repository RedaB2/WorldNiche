import AuthenticationServices
import LinkPresentation
import PhotosUI
import SwiftUI
import UIKit

private let profileCheckDisclosure = "Allow WorldNiche to send your name and photo to OpenAI for safety checks before sharing with friends? This includes future edits. Change anytime in Settings."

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
    @State private var editing: ProfileStampSide?
    @State private var showSettings = false
    @State private var selectedFriend: ExplorerFriend?
    @State private var directory = FriendPassports()
    @State private var showPostcards = false
    @State private var sharedItem: ProfileSharedItem?

    var body: some View {
        if social.isSignedIn && !social.hasLoadedProfile {
            NavigationStack {
                VStack(spacing: 18) {
                    if social.isBusy || social.errorMessage == nil {
                        ProgressView("Loading your profile…")
                    } else {
                        Text("Profile unavailable").scaledFont(size: 30, design: .serif)
                        Text("Check your connection. Your saved choices haven’t changed.")
                            .multilineTextAlignment(.center).foregroundStyle(Palette.muted)
                        Button.haptic("Try again") { Task { await social.refresh() } }
                            .buttonStyle(.glassProminent).tint(Palette.forest)
                            .accessibilityIdentifier("retryLoadProfile")
                    }
                }
                .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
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
            ScrollView {
                VStack(spacing: 24) {
                    if let profile = social.profile {
                        profileHeader(profile)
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
                        }
                        .padding(.horizontal, 23)
                    }
                    if let message = social.errorMessage {
                        ProfileStatusMessage(message: message).padding(.horizontal, 23)
                    }
                }
                .padding(.bottom, 24)
                .frame(maxWidth: 650)
                .frame(maxWidth: .infinity)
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
            .sheet(item: $editing) { side in ProfileEditorView(initialSide: side) }
            .sheet(isPresented: $showSettings) { ProfileSettingsView() }
            .fullScreenCover(item: $selectedFriend) { friend in
                if let owner = social.passportOwner { ProfileFriendView(owner: owner, friendID: friend.id) }
            }
            .sheet(isPresented: $showPostcards) { FriendsPostcardsView() }
            .sheet(item: $sharedItem) { item in ProfileShareSheet(url: item.url, invitationTitle: item.invitationTitle) }
            .refreshable {
                await social.refresh()
                await social.refreshProfileStamps()
                await directory.refresh(social)
            }
            .watchPassports(directory, enabled: selectedFriend == nil && !showPostcards && editing == nil && !showSettings)
            .task { await social.refresh() }
            .task(id: social.profile?.id) { await social.refreshProfileStamps() }
            .refreshSocialProfiles(enabled: editing == nil && !showSettings && selectedFriend == nil)
        }
    }

    private func profileHeader(_ profile: ExplorerProfile) -> some View {
        let countries = PassportSummary(social.travel.visits).stamps.map(\.country)
        return VStack(spacing: 0) {
            ProfileStampShelf(countries: countries, stamps: social.profileStamps,
                              onSelect: { editing = $0 }, onEdit: { editing = .left }) { size in
                ProfilePhotoAvatar(symbol: profile.avatar, displayName: profile.ownerDisplayName,
                                   path: profile.ownerAvatarPath, localID: profile.localAvatarID, size: size)
            }
            Text(profile.ownerDisplayName)
                .scaledFont(size: 38, weight: .semibold, design: .serif)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
                .accessibilityIdentifier("profileName")
            Button.haptic { editing = .left } label: {
                Label("Customize profile", image: "ProfileCustomize")
                    .font(.callout.weight(.semibold))
                    .frame(minHeight: 28)
            }
            .buttonStyle(.glass)
            .padding(.top, 12)
            .padding(.horizontal, 16)
            .accessibilityIdentifier("editProfile")
        }
        .foregroundStyle(Palette.pine)
        .disabled(social.deletionPending)
    }

    private var friendsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading))
                                                             : AnyLayout(HStackLayout())
            layout {
                Text("Friends").scaledFont(size: 32, weight: .semibold, design: .serif).foregroundStyle(Palette.pine)
                    .accessibilityAddTraits(.isHeader)
                if !dynamicTypeSize.isAccessibilitySize { Spacer() }
                if social.isConfigured {
                    Button.haptic {
                        Task {
                            if let url = await social.createInvitation() {
                                sharedItem = ProfileSharedItem(url: url, invitationTitle: social.profile?.invitationTitle)
                            }
                        }
                    } label: {
                        Label("Add a friend", systemImage: "person.badge.plus")
                            .font(.subheadline.bold()).frame(minHeight: 28)
                    }
                    .buttonStyle(.glassProminent).tint(Palette.forest)
                    .disabled(social.isBusy || social.deletionPending || social.profile?.communityRestricted == true)
                    .accessibilityIdentifier("inviteFriend")
                }
            }
            if !social.isConfigured {
                Label("Friend invitations are unavailable.", systemImage: "person.2")
                    .font(.subheadline).foregroundStyle(Palette.muted)
            } else {
                Text("Send to one person. When they open it in WorldNiche, you both share Passport countries and exploration counts.")
                    .font(.footnote).foregroundStyle(Palette.muted)
                    .accessibilityIdentifier("friendSharingDisclosure")
                if social.friends.isEmpty {
                    ContentUnavailableView("Travel together", systemImage: "person.2",
                        description: Text("Send a personal invitation to compare your maps."))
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

struct ProfileSetupView: View {
    var onFinish: (() -> Void)? = nil
    var onCancel: (() -> Void)? = nil

    var body: some View {
        ProfileEditorView(isSetup: true, onFinish: onFinish, onCancel: onCancel)
    }
}

private struct ProfileEditorView: View {
    var isSetup = false
    var initialSide: ProfileStampSide = .left
    var onFinish: (() -> Void)? = nil
    var onCancel: (() -> Void)? = nil
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var sharing: Bool?
    @State private var automaticChecks = false
    @State private var workspaceID: UUID?
    @State private var attemptedSave = false
    @State private var submitting = false
    @State private var stampSide = ProfileStampSide.left
    @State private var stampDraft: [Country]?
    @State private var selectedPortrait: ProfilePortrait?
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var selectedPhotoData: Data?
    @State private var removePhoto = false
    @State private var photoLoading = false
    @State private var photoError: String?
    @State private var showSettings = false
    @FocusState private var nameFocused: Bool

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var validName: Bool {
        !trimmedName.isEmpty && trimmedName.caseInsensitiveCompare("Explorer") != .orderedSame
    }
    private var hasPhoto: Bool {
        selectedPhotoData != nil || (!removePhoto && (social.profile?.editableAvatarPath != nil || social.profile?.localAvatarID != nil))
    }

    private var countries: [Country] { PassportSummary(social.travel.visits).stamps.map(\.country) }

    private func portrait(_ size: CGFloat) -> some View {
        ProfilePhotoAvatar(symbol: social.profile?.avatar ?? "globe", displayName: trimmedName,
                           path: removePhoto ? nil : social.profile?.editableAvatarPath,
                           localID: removePhoto ? nil : social.profile?.localAvatarID,
                           previewData: selectedPhotoData, size: size)
            .accessibilityIdentifier("profilePhotoPreview")
    }

    var body: some View {
        NavigationStack {
            Form {
                if let profile = social.profile, profile.needsProfileAttention {
                    Section { ProfileModerationNotice(profile: profile) }
                }
                if !isSetup {
                    Section {
                        ProfileStampPicker(countries: countries, stamps: stampDraft ?? social.profileStamps,
                                           side: $stampSide, draft: $stampDraft, portrait: portrait)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                            .onChange(of: countries.map(\.id)) { _, _ in
                                stampDraft = nil
                                stampSide = .left
                            }
                    }
                }
                nameSection
                photoSection
                Section {
                    Toggle("Quiz scores & postcards", isOn: Binding(
                        get: { sharing ?? social.profile?.shareExploration ?? false },
                        set: { sharing = $0 }
                    ))
                        .accessibilityIdentifier("profileSharingToggle")
                        .disabled(!social.isSignedIn || social.profile?.communityRestricted == true)
                } footer: {
                    Text("Compare weekly scores and send postcards. Turning this off revokes sent cards. Your friend connections stay the same.")
                }
                if attemptedSave, let message = social.errorMessage {
                    Section { ProfileStatusMessage(message: message) }
                }
                if isSetup {
                    Section {
                        if social.profile?.profileCheckConsentRecorded != true {
                            Text(profileCheckDisclosure)
                                .font(.footnote).foregroundStyle(Palette.muted)
                                .accessibilityIdentifier("signupProfileConsent")
                        }
                        Button.haptic(submitting ? "Saving…" : social.profile?.profileCheckConsentRecorded == true ? "Continue" : "Allow automatic checks") {
                            if social.profile?.profileCheckConsentRecorded != true { automaticChecks = true }
                            save()
                        }
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .buttonStyle(.glassProminent).tint(Palette.forest)
                        .disabled(!validName || social.isBusy || social.deletionPending || photoLoading)
                        .accessibilityIdentifier("completeProfileSetup")
                        if social.profile?.profileCheckConsentRecorded != true {
                            Button.haptic("Continue without automatic checks") {
                                automaticChecks = false
                                save()
                            }
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .disabled(!validName || social.isBusy || social.deletionPending || photoLoading)
                            .accessibilityIdentifier("completeProfileWithoutChecks")
                        }
                    } footer: {
                        if social.profile?.profileCheckConsentRecorded != true {
                            Text("Without automatic checks, our team reviews updates. This may take longer.")
                        }
                    }
                }
                Section {
                    Link("Community guidelines", destination: social.communityURL)
                    if let url = social.privacyPolicyURL { Link("Privacy policy", destination: url) }
                }
            }
            .disabled(social.deletionPending || submitting)
            .scrollContentBackground(.hidden)
            .background(Palette.paper)
            .listSectionSpacing(.compact)
            .navigationTitle(isSetup ? "Your profile" : "Customize profile")
            .navigationBarTitleDisplayMode(.inline)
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
                        Button.haptic("Cancel") { dismiss() }.disabled(social.isBusy || submitting)
                    }
                }
                if !isSetup {
                    ToolbarItem(placement: .confirmationAction) {
                        Button.haptic(submitting ? "Saving…" : "Done") { save() }
                            .buttonStyle(.glassProminent).tint(Palette.forest)
                            .disabled(!validName || social.isBusy || social.deletionPending || photoLoading || submitting)
                            .accessibilityIdentifier("saveProfile")
                    }
                }
            }
            .interactiveDismissDisabled(social.isBusy || photoLoading || submitting)
            .sheet(isPresented: $showSettings) { ProfileSettingsView() }
            .task(id: selectedPhoto) {
                guard let selectedPhoto else { photoLoading = false; return }
                photoLoading = true
                photoError = nil
                defer { if self.selectedPhoto == selectedPhoto { photoLoading = false } }
                do {
                    guard let photo = try await selectedPhoto.loadTransferable(type: SelectedAvatarPhoto.self), !Task.isCancelled else { return }
                    guard workspaceID == social.travel.workspaceID, social.activeOwner != nil else { return }
                    selectedPortrait = nil
                    selectedPhotoData = photo.data
                    removePhoto = false
                } catch {
                    guard !Task.isCancelled else { return }
                    photoError = "We couldn’t open that photo. Please choose another one."
                }
            }
            .onAppear {
                guard workspaceID == nil, social.activeOwner != nil else { return }
                workspaceID = social.travel.workspaceID
                stampSide = initialSide
                name = isSetup ? social.suggestedProfileName : social.profile?.editableDisplayName ?? ""
                automaticChecks = social.profile?.automaticProfileChecksEnabled == true
            }
        }
    }

    private var nameSection: some View {
        Section {
            TextField("Your name", text: $name)
                .textContentType(.nickname)
                .textInputAutocapitalization(.words)
                .submitLabel(.done)
                .focused($nameFocused)
                .onSubmit { nameFocused = false }
                .accessibilityIdentifier("profileNameField")
                .tourTarget(.profile)
                .onChange(of: name) { _, value in
                    if value.count > 32 { name = String(value.prefix(32)) }
                }
        } header: {
            Text("Display name").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.pine)
        } footer: {
            if isSetup { Text("Set up a profile to connect with friends. A nickname is fine.") }
        }
    }

    private var photoSection: some View {
        let photoTitle = hasPhoto ? "Change photo" : "Add a photo"
        return Section {
            if isSetup {
                portrait(84).frame(maxWidth: .infinity).padding(.vertical, 8)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            ProfilePortraitPicker(name: trimmedName, selection: selectedPortrait,
                                  hasPhoto: hasPhoto, choose: choosePortrait)
                .frame(maxWidth: .infinity)
                .disabled(photoLoading || social.isBusy)
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            PhotosPicker(selection: $selectedPhoto, matching: .images, preferredItemEncoding: .current) {
                Label(photoTitle, systemImage: "photo")
            }
            .disabled(photoLoading || social.isBusy)
            .listRowBackground(Palette.card.clipShape(RoundedRectangle(cornerRadius: 16)))
            .accessibilityIdentifier("chooseProfilePhoto")
            if photoLoading { ProgressView("Preparing your photo…") }
            if let photoError { ProfileStatusMessage(message: photoError) }
        } header: {
            Text("Portrait · Optional").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.pine)
        } footer: {
            if !isSetup {
                Text(social.profileStampsAvailable
                     ? "Friends see your approved name and photo. Each friend can only see stamps you already share with them."
                     : "Friends see your approved name and photo. Stamp choices are on this device for now. Pick a stamp and tap Done to try syncing with connected friends.")
                    .foregroundStyle(Palette.muted)
            }
        }
    }

    private func choosePortrait(_ choice: ProfilePortrait?) {
        nameFocused = false
        let data = choice?.jpeg()
        if choice != nil && data == nil {
            photoError = "We couldn’t open that portrait. Please choose another one."
            return
        }
        selectedPhoto = nil
        selectedPortrait = choice
        selectedPhotoData = data
        removePhoto = choice == nil && (social.profile?.editableAvatarPath != nil || social.profile?.localAvatarID != nil)
        photoError = nil
    }

    private func save() {
        guard !submitting, !social.deletionPending, !social.isBusy, !photoLoading, let workspaceID else { return }
        nameFocused = false
        attemptedSave = true
        submitting = true
        Task {
            defer { submitting = false }
            guard workspaceID == social.travel.workspaceID, social.activeOwner != nil else { return }
            if isSetup {
                await social.completeProfileSetup(name: trimmedName, sharing: sharing,
                                                  photoData: selectedPhotoData,
                                                  removePhoto: removePhoto && selectedPhotoData == nil,
                                                  automaticChecks: automaticChecks)
                guard workspaceID == social.travel.workspaceID, social.activeOwner != nil else { return }
                if social.hasLoadedProfile && !social.needsProfileSetup { onFinish?() }
                return
            }

            if trimmedName != social.profile?.editableDisplayName || sharing != nil || selectedPhotoData != nil || removePhoto {
                await social.saveProfile(name: trimmedName, avatar: social.profile?.avatar ?? "globe", sharing: sharing,
                                         photoData: selectedPhotoData, removePhoto: removePhoto)
                guard workspaceID == social.travel.workspaceID, social.activeOwner != nil, social.errorMessage == nil else { return }
                // If saving the shelf fails, retrying should not upload the photo again.
                sharing = nil
                selectedPortrait = nil
                selectedPhotoData = nil
                removePhoto = false
            }
            if let stampDraft, stampDraft != social.profileStamps || !social.profileStampsAvailable {
                guard await social.saveProfileStamps(stampDraft.map(\.id)),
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
                } header: { Text("Data controls") } footer: {
                    if !social.deletionPending {
                        Text("Clearing removes this account’s local data, including unsynced edits. Deleting also removes the online account and requires internet access.")
                    }
                }
                if authorizingApple {
                    Section { ProgressView("Confirming your Apple account…") }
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
                }
                if let message = deletionError ?? social.errorMessage {
                    Section { ProfileStatusMessage(message: message) }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.paper)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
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
                Text("This permanently deletes your account, Journal, photos, reviews, postcards, profile, friendships, links and exploration. Unsynced edits and any imported Journal backup on this device will be lost. This can’t be undone.")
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
        Section("Account") {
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
        }
        QuizReminderSettings()
        PostVisitSettings()
        #if DEBUG && targetEnvironment(simulator)
        if PostVisitReminders.shared.canSimulate {
            Button("Simulate departure") { PostVisitReminders.shared.simulatePostVisit() }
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
            } header: { Text("Sharing") } footer: {
                Text("Compare weekly scores and send postcards. Turning this off revokes sent cards. Remove a friend in Profile to stop sharing your Passport.")
            }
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
            } header: { Text("Profile safety") } footer: {
                Text(social.profile?.automaticProfileChecksEnabled == true
                     ? "OpenAI checks your name and photo before friends see them."
                     : "Our team reviews changes manually. This may take longer.")
            }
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
        } header: { Text("Privacy") }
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
    @State private var showReport = false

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
            .refreshSocialProfiles(enabled: !showReport)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button.haptic("Done") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Friend options", systemImage: "ellipsis") {
                        Button("Report profile", systemImage: "flag") { showReport = true }
                        Button("Remove friend", systemImage: "person.badge.minus", role: .destructive) { showRemove = true }
                        Button("Block person", systemImage: "hand.raised", role: .destructive) { showBlock = true }
                    }.disabled(social.isBusy)
                }
            }
            .sheet(isPresented: $showReport) { ProfileReportView(friend: friend) }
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

private struct ProfileReportView: View {
    let friend: ExplorerFriend
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    @State private var reason = ProfileReportReason.inappropriateName
    @State private var submitted = false
    @State private var details = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Reason", selection: $reason) {
                        ForEach(ProfileReportReason.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                } header: { Text("Report \(friend.displayName)") } footer: {
                    Text("We receive this profile’s ID, your reason and any details. The other person won’t see who reported them. You can block them from their profile.")
                }
                Section {
                    TextField("Anything else we should know?", text: $details, axis: .vertical)
                        .lineLimit(3...6)
                        .accessibilityIdentifier("reportDetails")
                        .onChange(of: details) { _, value in
                            if value.count > 500 { details = String(value.prefix(500)) }
                        }
                } header: { Text("Details, optional") } footer: {
                    Text("Please leave out passwords, private contact details and other sensitive information.")
                }
                if let message = social.errorMessage { Section { ProfileStatusMessage(message: message) } }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.paper)
            .navigationTitle("Report profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button.haptic("Cancel") { dismiss() }.disabled(social.isBusy) }
                ToolbarItem(placement: .confirmationAction) {
                    Button.haptic("Submit") {
                        Task {
                            await social.reportFriend(id: friend.id, reason: reason.rawValue, details: details)
                            if social.errorMessage == nil { submitted = true }
                        }
                    }.disabled(social.isBusy)
                }
            }
            .alert("Report sent", isPresented: $submitted) {
                Button("Done") { dismiss() }
            } message: {
                Text("Our team will review your report. The other person won’t be notified.")
            }
            .interactiveDismissDisabled(social.isBusy)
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
                Text("Visits, rankings, photos, notes, bookmarks and reading dates sync to your account. Changes made offline need to sync before they’re available on another device.")
                DisclosureGroup("Importing an older Journal") {
                    Text("Only import your own entries. Visits, rankings and photos sync to your account. Connected friends see imported country stamps. The backup, imported notes, bookmarks and reading history stay on this device. Saving a new edit syncs the change.")
                }
            }
            Section {
                DisclosureGroup("Profile and friends") {
                    Text("Sign in with Apple protects your account. Friends never see your email. WorldNiche doesn’t request contacts.")
                    Text("Use a nickname and optional photo for friends. Only approved updates appear to them. Profile photos lose their original camera and location metadata.")
                    Text("With your permission, OpenAI checks profile names and photos. Otherwise our team reviews them. Change future checks in Settings.")
                    Text("WorldNiche stores your profile, sharing choice, friendships, invitations, blocks and reports online. Open a friend’s profile to remove, report or block them.")
                }
                DisclosureGroup("What others can see") {
                    Text("When you connect Passports, you both see the countries you’ve visited and how many countries you’ve explored. New trips update the map as they sync. Dates, ratings, photos, notes, bookmarks and the places you read about stay private.")
                    Text("Open a friend’s Passport to compare countries. Remove or block that friend to stop sharing. Older friendships keep their selected stamps until you withdraw them. Copies sent through iOS can’t be recalled.")
                    Text("Quiz scores and postcards are optional. Turning them off revokes sent cards. Reviews are published separately without your name or photo. A human checks tips before publication.")
                }
                DisclosureGroup("Photos") {
                    Text("Find visits in Photos checks dates and locations on this device. Choose selected photos or your library. Change access in iOS Settings.")
                    Text("The scan never opens, uploads or attaches images. Results aren’t saved. Only confirmed countries and optional visit dates become private visits.")
                    Text("To add a profile or Journal photo, use Apple’s picker. It shares only what you choose and needs no library access.")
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
            Section {
                if let url = social.privacyPolicyURL { Link("Read the privacy policy", destination: url) }
                AppLicenseLink()
                if let url = social.supportURL { Link("Contact support", destination: url) }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Palette.paper)
        .navigationTitle("Privacy & your data")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ProfileStatusMessage: View {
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
