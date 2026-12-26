import CryptoKit
import Foundation
import Observation

@MainActor @Observable
final class SocialStore {
    private(set) var profile: ExplorerProfile? { didSet { discardHiddenPhotos(previousProfile: oldValue) } }
    private(set) var friends: [ExplorerFriend] = [] { didSet { discardHiddenPhotos() } }
    private(set) var isSignedIn = false { didSet { if !isSignedIn { clearProfilePhotos() } } }
    /// The view reads only memory. Disk and network work happen outside the animation.
    private var visiblePhotos: [String: Data] = [:]
    private let photoCache: ProfilePhotoCache
    @ObservationIgnored private var photoRequests: [String: Task<Data?, Never>] = [:]
    @ObservationIgnored private var retainedPhotoPaths: Set<String>?
    private(set) var resolvingSession = true
    private(set) var startedWithApple = false
    var activeOwner: UUID? {
        guard isSignedIn, !deletionPending, let localOwnerID, journal.owner == localOwnerID,
              quiz.owner == localOwnerID else { return nil }
        return localOwnerID
    }
    let introProgress: IntroProgress
    let guestImport: GuestImport
    let firstReplay: FirstReplay
    private var friendsLoaded = false
    private var friendsRefreshFailed = false
    var canRefreshFriends: Bool { isSignedIn && !deletionPending && !isBusy && !refreshing && !refreshingVisibleProfiles }
    var friendsLoadFailed: Bool { friendsRefreshFailed || (!friendsLoaded && !isLoadingFriends) }
    var isLoadingFriends: Bool { !friendsLoaded && !friendsRefreshFailed && (refreshing || refreshingVisibleProfiles || isBusy) }
    private(set) var hasLoadedProfile = false
    var isLoadingProfile: Bool { !hasLoadedProfile && (refreshing || isBusy) }
    private(set) var isBusy = false
    private(set) var isCheckingProfile = false
    private(set) var profileCheckFailed = false
    private(set) var profileSaveMessage: String?
    private(set) var profilePhotoRefreshID = UUID()
    private var stampIDs: [String] = []
    private var stampRequest = UUID()
    private var savingStamps = false
    private(set) var profileStampsAvailable = true
    /// Travelers' averages by country. Kept in memory for this account only.
    private(set) var countryRatings: [String: CountryRating] = [:]
    var errorMessage: String?
    private(set) var connectedFriend: FriendConnection?
    private(set) var invitationURL: URL?
    private(set) var isConnectingInvitation = false
    var invitationConnected: Bool { connectedFriend != nil }
    private(set) var invitationMessage: String?
    private(set) var deletionPending: Bool { didSet { if deletionPending { clearProfilePhotos() } } }
    private(set) var appleUserID: String?
    private(set) var requiresAppleAuthorizationForDeletion = false
    private(set) var appleRevocationNeedsManualAction = false
    private(set) var presentsInvitation = false
    private let configuration: SocialConfiguration?
    let quiz: DailyQuizStore
    let travel: TravelStore
    let whereNextSession = WhereNextSession()
    let api: SocialAPI?
    private let defaults: UserDefaults
    private let photoDirectory: URL?
    private let onLocalErase: () -> Void
    private let journal: DiscoveryJournal
    private let appleCredentialIsAuthorized: @Sendable (String) async -> Bool?
    private var pendingToken: String?
    private var invitationOwner: UUID?
    private var generation = UUID()
    private var journalSyncTask: Task<Void, Never>?
    private var journalSyncID = UUID()
    private(set) var journalSyncFailed = false
    private(set) var isSyncingJournal = false
    private var refreshing = false
    private var refreshingVisibleProfiles = false
    private var lastVisibleProfileRefresh: Date?
    private var profileCheckTask: Task<Void, Never>?
    private var profileCheckID = UUID()
    private var localOwnerID: UUID?
    private var pendingProfileSetup = false
    private var deletionTargetID: UUID?
    private var invitationGeneration = UUID()
    private var invitationNeedsAttempt = false
    enum InvitationScene { case active, inactive, background }
    private var invitationScene: InvitationScene = .active
    // A choice at the gate applies only to the current link and process.
    var acceptsInvitationOnSignIn = false
    private var openedInvitationWhileRestoring = false
    private var completedInvitationToken: String?
    private var completedInvitationOwner: UUID?

    private struct SavedInvitation: Codable {
        let url: URL
        let receivedAt: Date
        var owner: UUID?
    }
    private static let pendingInvitationKey = "niche.pendingInvitation.v1"

    private struct LocalWorkspace: Codable {
        let profile: ExplorerProfile?
        let explored: [String]
        let saved: [String]
        var journalSnapshot: JournalSnapshot?
    }

    private var exportDirectory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("WorldNiche-Exports", isDirectory: true)
    }

    static let avatars = ["globe", "leaf", "sun", "moon", "mountain", "wave"]
    static func symbol(for avatar: String) -> String {
        switch avatar {
        case "leaf": "leaf.fill"
        case "sun": "sun.max.fill"
        case "moon": "moon.stars.fill"
        case "mountain": "mountain.2.fill"
        case "wave": "water.waves"
        default: "globe.europe.africa.fill"
        }
    }

    var needsProfileSetup: Bool {
        isSignedIn && hasLoadedProfile && !deletionPending && (pendingProfileSetup || profile?.hasChosenDisplayName != true
            || profile?.profileCheckConsentRecorded != true)
    }
    var suggestedProfileName: String {
        Self.meaningfulProfileName(profile?.editableDisplayName)
            ?? localOwnerID.flatMap { pendingAppleName(for: $0) } ?? ""
    }
    var suggestedProfileSharing: Bool {
        profile?.shareExploration
            ?? localOwnerID.flatMap { defaults.object(forKey: profileSharingKey($0)) as? Bool } ?? false
    }

    var isConfigured: Bool { configuration != nil }
    var isAppleSignInAvailable: Bool { configuration?.appleSignInEnabled == true }
    var privacyPolicyURL: URL? { URL(string: "https://worldniche.app/privacy") }
    var appLicenseURL: URL { URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")! }
    var supportURL: URL? { URL(string: "https://worldniche.app/support") }
    var communityURL: URL { URL(string: "https://worldniche.app/community")! }

    init(journal: DiscoveryJournal, defaults: UserDefaults = .standard, photoDirectory: URL? = nil,
         configuration: SocialConfiguration? = .load(), api: SocialAPI? = nil,
         quizClock: @escaping () -> Date = Date.init, onLocalErase: @escaping () -> Void = {},
         appleCredentialIsAuthorized: @escaping @Sendable (String) async -> Bool? = { _ in nil }) {
        self.guestImport = GuestImport(defaults: defaults)
        self.firstReplay = FirstReplay(defaults: defaults)
        self.introProgress = IntroProgress.appProgress(defaults: defaults)
        self.onLocalErase = onLocalErase
        self.travel = TravelStore(defaults: defaults, startSuspended: true)
        self.quiz = DailyQuizStore(defaults: defaults, clock: quizClock)
        self.journal = journal
        self.defaults = defaults
        self.photoDirectory = photoDirectory
        self.photoCache = ProfilePhotoCache(directory: photoDirectory)
        self.configuration = configuration
        self.api = api ?? configuration.map { SocialAPI(configuration: $0, defaults: defaults) }
        self.appleCredentialIsAuthorized = appleCredentialIsAuthorized
        appleRevocationNeedsManualAction = defaults.bool(forKey: "niche.appleRevocationNeedsManualAction")
        deletionPending = defaults.bool(forKey: "niche.deletionPending")
        if deletionPending { Telemetry.shared.validatedWorkspace(nil) }
        if let data = defaults.data(forKey: "niche.profile") {
            profile = try? JSONDecoder().decode(ExplorerProfile.self, from: data)
        }
        localOwnerID = defaults.string(forKey: "niche.localOwnerID").flatMap(UUID.init(uuidString:)) ?? profile?.id
        if profile?.id != localOwnerID { profile = nil }
        restoreProfileStamps()
        if journal.owner != localOwnerID || defaults.data(forKey: DiscoveryJournal.key(for: localOwnerID)) == nil {
            let archive = archivedWorkspace(localOwnerID)
            journal.activate(localOwnerID, fallback: archive?.journalSnapshot,
                             saved: archive?.saved ?? [], explored: archive?.explored ?? [])
        }
        if quiz.owner != localOwnerID { quiz.activate(localOwnerID) }
        pendingProfileSetup = localOwnerID.map { defaults.bool(forKey: "niche.profileSetupPending.\($0.uuidString)") } ?? false
        deletionTargetID = defaults.string(forKey: "niche.deletionTargetID").flatMap(UUID.init(uuidString:))
        if deletionPending, deletionTargetID == nil { deletionTargetID = localOwnerID }
        defaults.set(localOwnerID?.uuidString, forKey: "niche.localOwnerID")
        defaults.set(deletionTargetID?.uuidString, forKey: "niche.deletionTargetID")
        if let data = defaults.data(forKey: Self.pendingInvitationKey),
           let saved = try? JSONDecoder().decode(SavedInvitation.self, from: data),
           saved.owner == nil, Date().timeIntervalSince(saved.receivedAt) >= 0,
           Date().timeIntervalSince(saved.receivedAt) < 7 * 24 * 60 * 60,
           let token = InvitationLink.token(from: saved.url, allowedHost: configuration?.invitationHost) {
            // Only the signed-out gate can restore a pending choice. A saved
            // URL never authorizes a friendship on launch or account refresh.
            pendingToken = token
            presentsInvitation = true
        } else { defaults.removeObject(forKey: Self.pendingInvitationKey) }
        self.api?.onSessionExpiry = { [weak self] owner in
            guard let self, self.localOwnerID == owner, self.isSignedIn, !self.deletionPending else { return }
            self.record(SocialError.signInRequired)
            self.errorMessage = "Your session ended. Sign in again to reconnect your private journal."
        }
    }

    func refresh() async {
        guestImport.retryIfLocked()
        retryLocalCleanup()
        guard let api else {
            if !deletionPending { switchWorkspace(to: nil) }
            resolvingSession = false
            return
        }
        // A foreground return can overlap a slow social request. The journal
        // has a separate, owner-bound worker that coalesces concurrent pulls.
        guard !refreshing, !refreshingVisibleProfiles, !isBusy else {
            await syncTravel()
            return
        }
        refreshing = true
        var current = generation
        defer { refreshing = false; resolvingSession = false }
        let userID = await api.currentUserID()
        guard generation == current, !Task.isCancelled else { return }
        guard let userID else {
            isSignedIn = false
            appleUserID = nil
            requiresAppleAuthorizationForDeletion = false
            friends = []
            if invitationOwner != nil { dismissInvitation() }
            if await api.storageUnavailable {
                errorMessage = "Unlock this device and reopen WorldNiche to restore your account."
            }
            if !deletionPending { switchWorkspace(to: nil) }
            return
        }
        guard !pendingLocalCleanup.contains(userID) else { return }
        let appleID = await api.currentAppleUserID()
        let hasApple = await api.hasAppleIdentity()
        guard generation == current, !Task.isCancelled else { return }
        appleUserID = appleID
        requiresAppleAuthorizationForDeletion = hasApple
        if deletionPending {
            guard deletionTargetID == userID else { await rejectDeletionIdentity(api: api); return }
            isSignedIn = true
            return
        }
        if let appleID {
            let authorized = await appleCredentialIsAuthorized(appleID)
            guard generation == current, !Task.isCancelled else { return }
            if authorized == false {
                await invalidateAppleSession(userID: appleID)
                return
            }
        }
        var offline = false
        do { try await api.validateRestoredSession(owner: userID) }
        catch SocialError.unavailable { offline = true }
        catch {
            guard generation == current, !Task.isCancelled else { return }
            if !isSignedIn || error is SocialError { record(error) }
            return
        }
        guard generation == current, !Task.isCancelled else { return }
        switchWorkspace(to: userID)
        current = generation
        isSignedIn = true
        restoreAnalytics()
        resolvingSession = false
        if offline {
            errorMessage = "You’re offline. Changes will sync when you reconnect."
            if hasPendingInvitation {
                invitationMessage = errorMessage
                invitationNeedsAttempt = false
            }
            return
        }
        // Secure local session and Apple revocation checks are complete.
        // Publish this account's cache before either network request.
        async let visitSync: Void = syncTravel()
        do {
            let remote = try await api.profile()
            guard generation == current, !Task.isCancelled, !deletionPending else { return }
            guard remote == nil || remote?.id == userID else { throw SocialError.invalidResponse }
            if remote == nil {
                try await api.ensurePrivateAccount(owner: userID)
                guard generation == current, !Task.isCancelled, !deletionPending else { return }
            }
            if !hasLoadedProfile, let path = remote?.ownerAvatarPath {
                let cached = await photoCache.load([path], for: userID)
                guard generation == current, activeOwner == userID, !Task.isCancelled else { return }
                visiblePhotos.merge(cached) { loaded, _ in loaded }
            }
            profile = remote
            hasLoadedProfile = true
            persistProfile()
            await loadFriends(api, generation: current)
            guard generation == current, !Task.isCancelled, !deletionPending else { return }
            profilePhotoRefreshID = UUID()
            lastVisibleProfileRefresh = Date()
            if !presentsInvitation { errorMessage = nil }
            await resumeInvitation()
            await synchronizeExploration()
            await visitSync
            if remote == nil, !travel.canAddSelectedCountries { await syncTravel() }
            resumeProfileCheckIfNeeded()
        } catch {
            guard generation == current, !Task.isCancelled, !deletionPending else { return }
            record(error, operation: .profileLoad)
        }
    }

    private func stampKey(_ owner: UUID) -> String { "niche.profileStamps.\(owner.uuidString)" }

    private func restoreProfileStamps() {
        stampRequest = UUID()
        stampIDs = localOwnerID.flatMap { defaults.stringArray(forKey: stampKey($0)) } ?? []
        profileStampsAvailable = localOwnerID.map { !defaults.bool(forKey: stampKey($0) + ".local") } ?? true
    }

    /// Fill open slots in the same code order on both sides of a connection.
    /// Neither travel dates nor the owner's private rankings affect the order.
    var profileStamps: [Country] {
        guard let owner = activeOwner, travel.owner == owner, profile?.id == owner else { return [] }
        let visited = Set(travel.visits.map(\.countryId))
        let selected = stampIDs.filter(visited.contains)
        let ordered = selected + visited.subtracting(selected).sorted()
        return ordered.prefix(2).compactMap { CountryRepository.country(id: $0) }
    }

    private func cacheProfileStamps(_ ids: [String], owner: UUID, localOnly: Bool) {
        stampIDs = ids
        profileStampsAvailable = !localOnly
        defaults.set(ids, forKey: stampKey(owner))
        defaults.set(localOnly, forKey: stampKey(owner) + ".local")
    }

    func refreshProfileStamps() async {
        guard let owner = activeOwner, profile?.id == owner, let api, !savingStamps else { return }
        let request = UUID()
        stampRequest = request
        do {
            let ids = try await api.profileStamps(owner: owner)
            guard request == stampRequest, activeOwner == owner, !Task.isCancelled else { return }
            // A service upgrade must not silently publish a device-only choice.
            if !profileStampsAvailable, ids.isEmpty, !stampIDs.isEmpty { return }
            cacheProfileStamps(ids, owner: owner, localOnly: false)
        } catch PassportError.unsupported {
            if request == stampRequest, activeOwner == owner { profileStampsAvailable = false }
        } catch {
            // Keep the last good shelf. Other profile features remain usable.
        }
    }

    func saveProfileStamps(_ ids: [String]) async -> Bool {
        guard let owner = activeOwner, profile?.id == owner, travel.owner == owner,
              let api, !savingStamps, !isBusy else { return false }
        guard ids.count <= 2, Set(ids).count == ids.count, Set(ids).isSubset(of: travel.visits.map(\.countryId)) else {
            errorMessage = "Choose different stamps from the countries in your passport."
            return false
        }
        errorMessage = nil
        let request = UUID()
        stampRequest = request
        savingStamps = true
        defer { savingStamps = false }
        if travel.hasPendingChanges { await syncTravel() }
        guard request == stampRequest, activeOwner == owner, !Task.isCancelled else { return false }
        var localOnly = false
        do {
            _ = try await api.profileStamps(owner: owner, saving: ids)
        } catch PassportError.unsupported {
            localOnly = true
        } catch {
            if request == stampRequest, activeOwner == owner, !Task.isCancelled {
                errorMessage = "Couldn’t save your stamps. Check that your visits have synced and try again."
            }
            return false
        }
        guard request == stampRequest, activeOwner == owner, !Task.isCancelled else { return false }
        cacheProfileStamps(ids, owner: owner, localOnly: localOnly)
        return true
    }

    func saveProfile(name: String, avatar: String, sharing: Bool?, photoData: Data? = nil,
                     removePhoto: Bool = false, automaticChecks: Bool? = nil) async {
        guard let owner = activeOwner, let api, beginMutation() else { return }
        let current = generation
        defer { isBusy = false }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let message = ProfileIdentity.validationMessage(for: name) { errorMessage = message; return }
        guard Self.avatars.contains(avatar) else { record(SocialError.invalidName); return }
        if let photoData, !AvatarPhotoReference.isValidJPEG(photoData) { record(SocialError.invalidPhoto); return }
        // Older servers bind this switch to publicizing reading history to
        // friends. Check compatibility before changing any profile or consent.
        if sharing == true {
            do {
                guard try await api.supportsPrivateReading() else { throw PassportError.unsupported }
                guard current == generation, activeOwner != nil, !Task.isCancelled else { return }
            } catch {
                guard current == generation, activeOwner != nil, !Task.isCancelled else { return }
                if case PassportError.unsupported = error {
                    errorMessage = "Quiz and postcard sharing needs a service update. Turn it off to continue."
                } else { record(error, operation: .profileSave) }
                return
            }
        }
        do {
            // The migration adding ensure_private_account also makes a null
            // sharing choice preserve the server value. Older servers clear it.
            // Check before saving any part of the edit, including consent.
            if sharing == nil {
                try await api.ensurePrivateAccount(owner: owner)
                guard current == generation, activeOwner == owner, !Task.isCancelled else { return }
            }
            let hadProfile = profile?.id == owner
            if let automaticChecks, hadProfile {
                let consent = try await api.setProfileCheckConsent(enabled: automaticChecks)
                guard current == generation, consent.id == activeOwner else { throw SocialError.invalidResponse }
                profile = consent
                persistProfile()
            }
            let saved = try await api.updateProfile(name: name, avatar: avatar, sharing: sharing)
            guard current == generation, saved.id == activeOwner else { throw SocialError.invalidResponse }
            profile = saved
            persistProfile()
            if let owner = localOwnerID {
                defaults.removeObject(forKey: appleNameKey(owner))
                defaults.removeObject(forKey: profileSharingKey(owner))
            }
            // A session can exist before profile creation finishes. The
            // first consent RPC needs that row, so save it before asking.
            if let automaticChecks, !hadProfile {
                let consent = try await api.setProfileCheckConsent(enabled: automaticChecks)
                guard current == generation, consent.id == activeOwner else { throw SocialError.invalidResponse }
                profile = consent
                persistProfile()
            }
            if photoData != nil || removePhoto {
                let updated = try await api.updateProfilePhoto(photoData)
                guard current == generation, updated.id == activeOwner else { throw SocialError.invalidResponse }
                profile = updated
            }
            persistProfile()
            profileSaveMessage = "Profile saved."
            profileCheckFailed = false
            if isSignedIn && !pendingProfileSetup { await synchronizeExploration() }
            resumeProfileCheckIfNeeded()
        } catch {
            guard current == generation, activeOwner == owner, !Task.isCancelled else { return }
            record(error, operation: .profileSave)
        }
    }

    /// Setup is unfinished until every selected field and the first privacy
    /// choice reach the service. A failed photo can be retried or skipped.
    func completeProfileSetup(name: String, sharing: Bool?, photoData: Data? = nil,
                              removePhoto: Bool = false, automaticChecks: Bool) async {
        guard !isBusy, !deletionPending, isSignedIn, let owner = localOwnerID else { return }
        guard hasLoadedProfile else { record(SocialError.unavailable); return }
        if let message = ProfileIdentity.validationMessage(for: name) {
            errorMessage = message
            return
        }
        pendingProfileSetup = true
        defaults.set(true, forKey: profileSetupKey(owner))
        await saveProfile(name: name, avatar: profile?.avatar ?? "globe", sharing: sharing,
                          photoData: photoData, removePhoto: removePhoto)
        guard isSignedIn, localOwnerID == owner, !Task.isCancelled, !deletionPending,
              errorMessage == nil, profile?.id == owner else { return }
        guard profile?.nameModerationStatus != .rejected else {
            profileSaveMessage = nil
            errorMessage = "Choose a different display name that follows our community guidelines."
            return
        }
        // A previous choice, including opting out, belongs to this account.
        if profile?.profileCheckConsentRecorded != true {
            await setProfileCheckConsent(enabled: automaticChecks)
        }
        guard isSignedIn, localOwnerID == owner, !Task.isCancelled, !deletionPending,
              errorMessage == nil, profile?.profileCheckConsentRecorded == true else { return }
        pendingProfileSetup = false
        Telemetry.shared.record(.profileSetupCompleted)
        defaults.removeObject(forKey: profileSetupKey(owner))
        defaults.removeObject(forKey: appleNameKey(owner))
        defaults.removeObject(forKey: profileSharingKey(owner))
        profileSaveMessage = "Profile saved."
        await synchronizeExploration()
        await syncTravel()
        await resumeInvitation()
    }

    /// A failed friend list must not undo a successful sign-in, suppress a
    /// pending invitation, or count as proof that nobody shares this Passport.
    private func loadFriends(_ api: SocialAPI, generation current: UUID) async {
        do {
            let updated = try await api.friends()
            guard generation == current, !Task.isCancelled, !deletionPending else { return }
            await receivedFriends(updated)
        } catch {
            guard generation == current, !Task.isCancelled, !deletionPending else { return }
            if case SocialError.signInRequired = error { record(error); return }
            friendsRefreshFailed = true
            if let kind = AnalyticsFailure(social: error) { Telemetry.shared.failure(.profileLoad, kind: kind) }
        }
    }

    private func receivedFriends(_ updated: [ExplorerFriend]) async {
        guard let owner = activeOwner else { return }
        if !friendsLoaded {
            let current = generation
            // Only the live list grants access. The widest Pocket Passports strip shows up to 13 portraits.
            let cached = await photoCache.load(updated.prefix(13).compactMap(\.avatarPath), for: owner)
            guard current == generation, activeOwner == owner, !Task.isCancelled else { return }
            visiblePhotos.merge(cached) { loaded, _ in loaded }
        }
        friendsLoaded = true
        friends = updated
        friendsRefreshFailed = false
        claimFirstReplay()
    }

    /// Fetch only profiles while a social screen is visible. Journal uploads and
    /// credential checks remain in the normal foreground refresh.
    func refreshVisibleProfiles(force: Bool = false, now: Date = Date()) async {
        guard let api, let owner = localOwnerID, canRefreshFriends else { return }
        if !force, let lastVisibleProfileRefresh, now.timeIntervalSince(lastVisibleProfileRefresh) < 4 { return }
        refreshingVisibleProfiles = true
        lastVisibleProfileRefresh = now
        let current = generation
        defer { refreshingVisibleProfiles = false }
        let refreshOwner = profile?.hasPendingContent == true && !isCheckingProfile
        await withTaskGroup(of: VisibleProfileRefresh.self) { group in
            group.addTask {
                do { return .friends(try await api.friends()) }
                catch { return .failure(error, friends: true) }
            }
            if refreshOwner {
                group.addTask {
                    do { return .owner(try await api.profile()) }
                    catch { return .failure(error) }
                }
            }
            for await result in group {
                guard current == generation, owner == localOwnerID, isSignedIn, !deletionPending, !Task.isCancelled else {
                    group.cancelAll()
                    return
                }
                switch result {
                case .friends(let updated):
                    await receivedFriends(updated)
                    guard current == generation, activeOwner == owner, !Task.isCancelled else { return }
                    profilePhotoRefreshID = UUID()
                case .owner(let updated):
                    guard let updated, updated.id == owner else { continue }
                    profile = updated
                    persistProfile()
                    if !updated.hasPendingContent { profileCheckFailed = false }
                    resumeProfileCheckIfNeeded()
                case .failed(let signInRequired, let friends):
                    // Independent refresh failures retain the successful side
                    // and the last saved profile instead of replacing it.
                    if signInRequired { record(SocialError.signInRequired) }
                    else if friends { friendsRefreshFailed = true }
                }
            }
        }
    }

    private enum VisibleProfileRefresh: Sendable {
        case friends([ExplorerFriend])
        case owner(ExplorerProfile?)
        case failed(signInRequired: Bool, friends: Bool)

        static func failure(_ error: Error, friends: Bool = false) -> Self {
            if case SocialError.signInRequired = error { return .failed(signInRequired: true, friends: friends) }
            return .failed(signInRequired: false, friends: friends)
        }
    }

    func retryProfileCheck() async {
        guard let api, isSignedIn, let owner = localOwnerID, profile?.id == owner,
              profile?.automaticProfileChecksEnabled == true,
              profile?.needsAutomaticCheck == true || profile?.canRetryCheck == true || profileCheckFailed,
              profile?.hasPendingContent == true, !isBusy, !deletionPending, !isCheckingProfile else { return }
        let current = generation
        let checkID = UUID()
        profileCheckID = checkID
        isCheckingProfile = true
        profileCheckFailed = false
        defer { if profileCheckID == checkID { isCheckingProfile = false } }
        do {
            let updated = try await api.checkProfileContent()
            guard current == generation, checkID == profileCheckID, owner == localOwnerID,
                  isSignedIn, !deletionPending, !Task.isCancelled else { return }
            guard updated.id == owner else { throw SocialError.invalidResponse }
            profile = updated
            profileCheckFailed = updated.canRetryCheck
            profileSaveMessage = "Profile saved."
            persistProfile()
        } catch {
            guard current == generation, checkID == profileCheckID, owner == localOwnerID,
                  isSignedIn, !deletionPending, !Task.isCancelled else { return }
            profileCheckFailed = true
            if case SocialError.signInRequired = error { record(error) }
        }
    }

    private func resumeProfileCheckIfNeeded() {
        guard isSignedIn, profile?.automaticProfileChecksEnabled == true,
              profile?.needsAutomaticCheck == true, !isCheckingProfile,
              !profileCheckFailed, !deletionPending else { return }
        profileCheckTask?.cancel()
        profileCheckTask = Task { [weak self] in
            // Saving owns the mutation lock until its caller returns. The task
            // then checks the persisted revision without holding the editor open.
            await Task.yield()
            guard !Task.isCancelled else { return }
            await self?.retryProfileCheck()
        }
    }

    private func cancelProfileCheck() {
        profileCheckTask?.cancel()
        profileCheckTask = nil
        profileCheckID = UUID()
        isCheckingProfile = false
    }

    func setProfileCheckConsent(enabled: Bool) async {
        guard beginMutation() else { return }
        defer { isBusy = false }
        guard let api, isSignedIn, let owner = localOwnerID else { record(SocialError.signInRequired); return }
        let current = generation
        do {
            let updated = try await api.setProfileCheckConsent(enabled: enabled)
            guard current == generation, owner == localOwnerID, isSignedIn, !Task.isCancelled else { return }
            guard updated.id == owner else { throw SocialError.invalidResponse }
            profile = updated
            profileCheckFailed = false
            persistProfile()
            if enabled { resumeProfileCheckIfNeeded() }
        } catch { if current == generation, owner == localOwnerID { record(error) } }
    }

    func canSeePhoto(_ path: String) -> Bool {
        guard let owner = activeOwner else { return false }
        return (profile?.id == owner && profile?.referencesPhoto(path) == true) || friends.contains { $0.avatarPath == path }
    }

    /// The last download of a photo that is still visible to this account.
    func loadedPhoto(_ path: String) -> Data? { canSeePhoto(path) ? visiblePhotos[path] : nil }

    /// Start misses as the account opens, even if the user is still on Explore.
    var initialPhotoPaths: [String] {
        guard activeOwner != nil, hasLoadedProfile else { return [] }
        return [profile?.ownerAvatarPath].compactMap { $0 } + friends.prefix(6).compactMap(\.avatarPath)
    }

    func prefetchProfilePhotos() {
        for path in initialPhotoPaths where visiblePhotos[path] == nil {
            _ = photoRequest(path)
        }
    }

    private func discardHiddenPhotos(previousProfile: ExplorerProfile? = nil) {
        guard let owner = activeOwner else { return }
        var allowed = Set(friends.compactMap(\.avatarPath))
        if let path = profile?.avatarPath { allowed.insert(path) }
        if let path = profile?.pendingAvatarPath { allowed.insert(path) }
        for path in photoRequests.keys where !allowed.contains(path) {
            photoRequests.removeValue(forKey: path)?.cancel()
        }
        for path in visiblePhotos.keys where !allowed.contains(path) {
            visiblePhotos[path] = nil
        }
        if !friendsLoaded {
            // An unavailable friend list revokes nothing. The owner's old paths can still be removed.
            if let previousProfile, previousProfile.id == owner {
                for case let path? in [previousProfile.avatarPath, previousProfile.pendingAvatarPath] where !allowed.contains(path) {
                    photoCache.remove(path, for: owner)
                }
            }
        } else if retainedPhotoPaths != allowed {
            retainedPhotoPaths = allowed
            photoCache.retain(allowed, for: owner)
        }
    }

    private func clearProfilePhotos() {
        for request in photoRequests.values { request.cancel() }
        photoRequests.removeAll()
        visiblePhotos.removeAll()
        retainedPhotoPaths = nil
        if let localOwnerID { try? photoCache.erase(for: localOwnerID) }
    }

    /// Always asks the server, so a refused photo disappears even if it was loaded earlier.
    /// Outages and cancelled reads keep the loaded copy.
    func avatarData(path: String) async -> Data? {
        guard !Task.isCancelled, let owner = activeOwner, canSeePhoto(path) else { return nil }
        let data = await photoRequest(path).value
        guard !Task.isCancelled, activeOwner == owner, canSeePhoto(path) else { return nil }
        return data
    }

    /// A view opening during prefetch shares the same authenticated request and retry budget.
    private func photoRequest(_ path: String) -> Task<Data?, Never> {
        if let request = photoRequests[path] { return request }
        let request = Task {
            defer { if !Task.isCancelled { photoRequests[path] = nil } }
            return await downloadPhoto(path)
        }
        photoRequests[path] = request
        return request
    }

    private func downloadPhoto(_ path: String) async -> Data? {
        guard let api, let owner = activeOwner, canSeePhoto(path), !Task.isCancelled else { return nil }
        let current = generation
        func isVisible() -> Bool {
            current == generation && owner == activeOwner && canSeePhoto(path) && !Task.isCancelled
        }
        // A row may be outside the initial batch or move up after a list refresh.
        if visiblePhotos[path] == nil, let cached = await photoCache.load([path], for: owner)[path], isVisible() {
            visiblePhotos[path] = cached
        }
        for attempt in 0..<2 {
            guard isVisible() else { return nil }
            do {
                let data = try await api.avatarData(path: path)
                guard isVisible() else { return nil }
                if visiblePhotos[path] != data {
                    visiblePhotos[path] = data
                    photoCache.save(data, path: path, for: owner)
                }
                return data
            } catch SocialError.unavailable where attempt == 0 {
                do { try await Task.sleep(for: .milliseconds(350)) }
                catch { return nil }
            } catch SocialError.rejected, SocialError.invalidPhoto {
                if isVisible() {
                    visiblePhotos[path] = nil
                    photoCache.remove(path, for: owner)
                }
                return nil
            } catch { return nil }
        }
        return nil
    }

    func signInWithApple(identityToken: String, nonce: String, name: String?, appleUserID: String? = nil,
                         shareExplorationForNewAccount: Bool = false) async {
        guard !isBusy else { return }
        errorMessage = nil
        guard !deletionPending else {
            errorMessage = "Your previous deletion has not been confirmed. Contact support to finish it before creating another account."
            return
        }
        guard let api else { record(SocialError.notConfigured); return }
        if let appleUserID, !appleUserID.isEmpty, appleUserID.utf8.count <= 256,
           let name = Self.meaningfulProfileName(name) {
            // Preserve Apple's one-time name even if the session exchange is
            // offline. It is only used after the server verifies that Apple ID.
            defaults.set(name, forKey: appleAuthorizationNameKey(appleUserID))
        }
        await authenticateWithApple(identityToken: identityToken, nonce: nonce, api: api, suggestedName: name,
                           newProfileSharing: shareExplorationForNewAccount)
    }

    func linkAppleIdentity(identityToken: String, nonce: String) async {
        guard beginMutation() else { return }
        defer { isBusy = false }
        guard let api, isSignedIn, let owner = localOwnerID else { record(SocialError.signInRequired); return }
        let current = generation
        do {
            try await api.linkAppleIdentity(identityToken: identityToken, nonce: nonce)
            guard generation == current, localOwnerID == owner, !Task.isCancelled else { return }
            appleUserID = await api.currentAppleUserID()
            requiresAppleAuthorizationForDeletion = await api.hasAppleIdentity()
        } catch {
            guard generation == current, localOwnerID == owner else { return }
            Telemetry.shared.failure(.authentication, kind: .unavailable)
            errorMessage = "We couldn’t connect this Apple account. Your existing account is unchanged. Try again, or contact support if Apple is already connected to another WorldNiche account."
        }
    }

    private func authenticateWithApple(identityToken: String, nonce: String, api: SocialAPI, suggestedName: String? = nil,
                              newProfileSharing: Bool = false) async {
        isBusy = true
        generation = UUID()
        var current = generation
        isSignedIn = false
        if localOwnerID != nil { travel.suspend() }
        hasLoadedProfile = false
        defer {
            if !isSignedIn && !deletionPending { switchWorkspace(to: nil) }
            isBusy = false
        }
        do {
            let userID = try await api.signInWithApple(identityToken: identityToken, nonce: nonce)
            guard generation == current, !Task.isCancelled else { return }
            retryLocalCleanup()
            guard !pendingLocalCleanup.contains(userID) else { return }
            let appleID = await api.currentAppleUserID()
            let hasApple = await api.hasAppleIdentity()
            guard generation == current, !Task.isCancelled else { return }
            let remembered = appleID.flatMap { defaults.string(forKey: appleAuthorizationNameKey($0)) }
            if let name = Self.meaningfulProfileName(suggestedName) ?? Self.meaningfulProfileName(remembered) {
                defaults.set(name, forKey: appleNameKey(userID))
                if let appleID { defaults.removeObject(forKey: appleAuthorizationNameKey(appleID)) }
            }
            appleUserID = appleID
            requiresAppleAuthorizationForDeletion = hasApple
            if deletionPending {
                guard deletionTargetID == userID else { await rejectDeletionIdentity(api: api); return }
                isSignedIn = true
                return
            }
            startedWithApple = true
            firstReplay.bind(to: userID)
            switchWorkspace(to: userID)
            current = generation
            isSignedIn = true
            restoreAnalytics()
            Telemetry.shared.record(.signedIn)
            async let visitSync: Void = syncTravel()
            if defaults.object(forKey: profileSharingKey(userID)) == nil {
                defaults.set(newProfileSharing, forKey: profileSharingKey(userID))
            }
            let remote = try await api.profile()
            guard generation == current, !Task.isCancelled, !deletionPending else { return }
            guard remote == nil || remote?.id == userID else { throw SocialError.invalidResponse }
            if remote == nil {
                try await api.ensurePrivateAccount(owner: userID)
                guard generation == current, !Task.isCancelled, !deletionPending else { return }
            }
            profile = remote
            hasLoadedProfile = true
            if remote?.hasChosenDisplayName == true, remote?.profileCheckConsentRecorded == true, !pendingProfileSetup {
                defaults.removeObject(forKey: appleNameKey(userID))
                defaults.removeObject(forKey: profileSharingKey(userID))
            }
            guard generation == current, !Task.isCancelled, !deletionPending else { return }
            persistProfile()
            await loadFriends(api, generation: current)
            guard generation == current, !Task.isCancelled, !deletionPending else { return }
            await resumeInvitation(allowWhileBusy: true)
            await synchronizeExploration()
            await visitSync
            if remote == nil, !travel.canAddSelectedCountries { await syncTravel() }
            resumeProfileCheckIfNeeded()
        } catch {
            guard generation == current, !Task.isCancelled else { return }
            record(error, operation: .authentication)
        }
    }

    private func appleNameKey(_ userID: UUID) -> String { "niche.pendingAppleName.\(userID.uuidString)" }
    private func appleAuthorizationNameKey(_ appleID: String) -> String { "niche.pendingAppleAuthorizationName.\(appleID)" }
    private func profileSharingKey(_ userID: UUID) -> String { "niche.pendingProfileSharing.\(userID.uuidString)" }
    private func profileSetupKey(_ userID: UUID) -> String { "niche.profileSetupPending.\(userID.uuidString)" }

    private func pendingAppleName(for userID: UUID) -> String? {
        Self.meaningfulProfileName(defaults.string(forKey: appleNameKey(userID)))
    }

    private static func meaningfulProfileName(_ name: String?) -> String? {
        let value = String((name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(ProfileIdentity.nameLimit))
        return ProfileIdentity.validationMessage(for: value) == nil ? value : nil
    }

    func invalidateAppleSession(userID: String) async {
        guard !deletionPending, appleUserID == userID, let api else { return }
        Telemetry.shared.validatedWorkspace(nil)
        isBusy = true
        defer { isBusy = false }
        generation = UUID()
        let current = generation
        isSignedIn = false
        dismissInvitation()
        travel.suspend()
        friends = []
        var storageError: (any Error)?
        do {
            try await api.revokeAppleSession(userID: userID)
        } catch { storageError = error }
        guard generation == current, await api.currentUserID() == nil else { return }
        isSignedIn = false
        appleUserID = nil
        requiresAppleAuthorizationForDeletion = false
        friends = []
        switchWorkspace(to: nil)
        if let storageError { record(storageError) }
        else { errorMessage = "Apple access has changed. Sign in again to reconnect your account." }
    }

    func dismissAppleRevocationNotice() {
        appleRevocationNeedsManualAction = false
        defaults.removeObject(forKey: "niche.appleRevocationNeedsManualAction")
    }

    func syncTravel() async {
        let workspace = travel.workspaceID
        guard isSignedIn, !deletionPending, let owner = localOwnerID, travel.owner == owner,
              let api, await api.currentUserID() == owner, travel.workspaceID == workspace,
              isSignedIn, !deletionPending else { return }
        await travel.synchronize()
        guard activeOwner == owner, travel.workspaceID == workspace else { return }
        claimFirstReplay()
    }

    /// Trips found before sign-in join a new Journal by themselves. That needs a
    /// completed sync, which shows whether it is new, a settled decision about an
    /// earlier guest journal, and nobody else who would see the countries.
    func claimFirstReplay() {
        guard let owner = activeOwner, hasLoadedProfile, friendsLoaded, !friendsRefreshFailed,
              !guestImport.shouldOffer(to: owner) else { return }
        firstReplay.claim(for: owner, in: travel, asking: !friends.isEmpty || guestImport.canImport(for: owner))
    }

    /// Only someone who has never used this device sees the replay first. A
    /// link, a notice or an earlier journal goes straight to the account gate.
    var offersFirstReplay: Bool {
        !firstReplay.wasWelcomed && !hasPendingInvitation && !deletionPending && errorMessage == nil
            && !appleRevocationNeedsManualAction && !introProgress.hasSignedInBefore && !guestImport.hasLegacyData
    }

    /// Shared files live in one folder that is emptied with the account.
    var replayVideoURL: URL { exportDirectory.appendingPathComponent("WorldNiche travels.mp4") }

    /// Averages are a bonus. Without them the Journal simply shows none.
    func refreshCountryRatings() async {
        guard let owner = activeOwner, let api, let ratings = try? await api.countryRatings(owner: owner),
              activeOwner == owner, ratings != countryRatings else { return }
        countryRatings = ratings
    }

    /// Whether this account's stars can count toward the average.
    var sharesStars: Bool { activeOwner != nil && profile?.communityRestricted != true }

    func synchronizeExploration() async {
        if let journalSyncTask {
            let startedIn = generation
            await journalSyncTask.value
            if generation != startedIn || journal.hasPendingChanges && !journalSyncFailed {
                await synchronizeExploration()
            }
            return
        }
        guard let api, isSignedIn, let owner = localOwnerID,
              journal.owner == owner, profile == nil || profile?.id == owner, !deletionPending, hasLoadedProfile else { return }
        let current = generation
        isSyncingJournal = true
        let syncID = UUID()
        journalSyncID = syncID
        journalSyncTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if journalSyncID == syncID { journalSyncTask = nil; isSyncingJournal = false }
            }
            repeat {
                guard current == generation, !Task.isCancelled, activeOwner == owner else { return }
                let pending = journal.pendingChanges
                do {
                    let remote = try await api.syncJournal(owner: owner, device: journal.snapshot.deviceId, changes: pending)
                    guard current == generation, !Task.isCancelled, !deletionPending, localOwnerID == owner else { return }
                    journal.apply(remote.entries, acknowledging: remote.sent)
                    // Drain notes and bookmarks edited during the request, but
                    // leave deferred reading dates for the next explicit sync.
                    if remote.sent.count < pending.count, journal.pendingChanges.allSatisfy({ $0.field == "explored" }) {
                        journalSyncFailed = journal.hasPendingChanges
                        return
                    }
                    journalSyncFailed = false
                } catch {
                    guard current == generation, !Task.isCancelled, !deletionPending, localOwnerID == owner else { return }
                    // Repeated background attempts are one unresolved sync incident.
                    if !journalSyncFailed, let kind = AnalyticsFailure(social: error) {
                        Telemetry.shared.failure(.journalSync, kind: kind)
                    }
                    journalSyncFailed = true
                    return
                }
            } while journal.hasPendingChanges
        }
        await journalSyncTask?.value
    }

    private func cancelJournalSync() {
        journalSyncID = UUID()
        journalSyncTask?.cancel()
        journalSyncTask = nil
        isSyncingJournal = false
    }

    func createInvitation() async -> URL? {
        guard beginMutation() else { return nil }
        defer { isBusy = false }
        Telemetry.shared.record(.inviteRequested)
        guard let api, let configuration else { record(SocialError.notConfigured); return nil }
        guard isSignedIn else { record(SocialError.signInRequired); return nil }
        guard hasLoadedProfile else { record(SocialError.unavailable); return nil }
        guard !needsProfileSetup else { errorMessage = "Finish your profile to connect with friends."; return nil }
        do {
            guard let owner = activeOwner, owner == profile?.id else { throw SocialError.signInRequired }
            let invite = try await api.createInvite(owner: owner)
            guard owner == activeOwner, !Task.isCancelled else { return nil }
            guard let url = configuration.invitationURL(token: invite.token) else { throw SocialError.invalidResponse }
            invitationURL = url
            Telemetry.shared.record(.inviteCreated)
            return url
        } catch { record(error, operation: .inviteCreate); return nil }
    }

    func updateInvitationScene(_ scene: InvitationScene) {
        invitationScene = scene
        guard scene == .background else { return }
        // A delayed preview must not turn into an acceptance on the next
        // foreground refresh. A signed-out link can still be chosen at login.
        if invitationOwner != nil || openedInvitationWhileRestoring {
            dismissInvitation()
        } else {
            acceptsInvitationOnSignIn = false
            invitationNeedsAttempt = false
        }
    }

    func openInvitation(_ url: URL) async {
        guard !deletionPending, invitationScene != .background else { return }
        guard let token = InvitationLink.token(from: url, allowedHost: configuration?.invitationHost) else {
            dismissInvitation()
            invitationMessage = SocialError.invalidInvitation.localizedDescription
            presentsInvitation = true
            return
        }
        if token == completedInvitationToken, localOwnerID == completedInvitationOwner, invitationConnected {
            presentsInvitation = true
            return
        }
        if token != pendingToken {
            Telemetry.shared.record(.inviteOpened)
            invitationGeneration = UUID()
            acceptsInvitationOnSignIn = false
            pendingToken = token
            connectedFriend = nil
            invitationMessage = nil
            invitationNeedsAttempt = true
            invitationOwner = activeOwner
            if invitationOwner == nil {
                let pending = SavedInvitation(url: url, receivedAt: Date(), owner: nil)
                defaults.set(try? JSONEncoder().encode(pending), forKey: Self.pendingInvitationKey)
            } else {
                defaults.removeObject(forKey: Self.pendingInvitationKey)
            }
        }
        openedInvitationWhileRestoring = resolvingSession && !isBusy
        // Universal links and onOpenURL can deliver the same launch together.
        // One in-flight redemption owns that token until its response arrives.
        if !isConnectingInvitation { invitationNeedsAttempt = true }
        presentsInvitation = true
        if !refreshing { await resumeInvitation() }
    }

    var canRetryInvitation: Bool { pendingToken != nil && isSignedIn && !isConnectingInvitation && !deletionPending && hasLoadedProfile && !needsProfileSetup }
    var hasPendingInvitation: Bool { pendingToken != nil }

    func resumeInvitation() async { await resumeInvitation(allowWhileBusy: false) }

    private func resumeInvitation(allowWhileBusy: Bool) async {
        guard invitationScene == .active, invitationNeedsAttempt, !isConnectingInvitation, !isBusy || allowWhileBusy,
              let api, let activeOwner, invitationOwner == activeOwner, profile?.id == activeOwner,
              hasLoadedProfile, !needsProfileSetup else { return }
        let ownedBusy = !isBusy
        if ownedBusy { isBusy = true }
        isConnectingInvitation = true
        defer {
            isConnectingInvitation = false
            if ownedBusy { isBusy = false }
        }
        while let token = pendingToken, invitationNeedsAttempt, invitationScene == .active {
            invitationNeedsAttempt = false
            invitationMessage = nil
            let current = generation
            let invitation = invitationGeneration
            let owner = localOwnerID
            do {
                let preview = try await api.previewInvite(token)
                guard current == generation, owner == localOwnerID, isSignedIn, !deletionPending, !Task.isCancelled else { return }
                guard token == pendingToken, invitation == invitationGeneration else { continue }
                if preview.status == "self" {
                    finishUnavailableInvitation("This is your own invitation. Share it with a friend to explore together.")
                    return
                }
                guard preview.status == "available", let name = preview.displayName else {
                    finishUnavailableInvitation(SocialError.invalidInvitation.localizedDescription)
                    return
                }
                // Only the current foreground link or an explicit choice at
                // sign-in reaches this request. Preserve legacy stamp grants.
                guard invitationScene == .active else {
                    invitationNeedsAttempt = true
                    return
                }
                let accepted: SocialAPI.AcceptResult
                if preview.sharesPassport == true && preview.alreadyFriends != true {
                    accepted = try await api.connectFriend(token, owner: activeOwner)
                } else {
                    accepted = try await api.acceptInvite(token, owner: activeOwner)
                }
                guard current == generation, owner == localOwnerID, isSignedIn, !deletionPending, !Task.isCancelled else { return }
                guard token == pendingToken, invitation == invitationGeneration else { continue }
                guard ["accepted", "already_friends"].contains(accepted.status), let friendID = accepted.friendId, friendID != owner else {
                    finishUnavailableInvitation(accepted.status == "self" ? "This is your own invitation. Share it with a friend." : SocialError.invalidInvitation.localizedDescription)
                    return
                }
                // Clear before the optional list refresh: a confirmed friendship
                // must not be redeemed again just because that next fetch fails.
                pendingToken = nil
                defaults.removeObject(forKey: Self.pendingInvitationKey)
                connectedFriend = FriendConnection(displayName: name)
                if accepted.status == "accepted" { Telemetry.shared.record(.inviteAccepted) }
                completedInvitationToken = token
                completedInvitationOwner = owner
                invitationMessage = accepted.status == "already_friends" ? "You’re already friends." : "You’re now friends."
                await loadFriends(api, generation: current)
                guard current == generation, owner == localOwnerID, !Task.isCancelled else { return }
                lastVisibleProfileRefresh = Date()
            } catch {
                guard current == generation, owner == localOwnerID, isSignedIn, !deletionPending, !Task.isCancelled else { return }
                guard token == pendingToken, invitation == invitationGeneration else { continue }
                invitationMessage = (error as? SocialError)?.localizedDescription ?? SocialError.unavailable.localizedDescription
                if let kind = AnalyticsFailure(social: error) {
                    Telemetry.shared.failure(.inviteRedeem, kind: kind)
                }
                if case SocialError.signInRequired = error { record(error) }
                return
            }
        }
    }

    /// Retry only an unresolved request. The server makes a lost response safe:
    /// replay returns already_friends and cannot create a duplicate relationship.
    func acceptInvitation() async {
        invitationNeedsAttempt = pendingToken != nil
        if isSignedIn, !hasLoadedProfile || profile?.id != localOwnerID { await refresh() }
        else { await resumeInvitation() }
    }

    private func finishUnavailableInvitation(_ message: String) {
        Telemetry.shared.failure(.inviteRedeem, kind: .unavailable)
        pendingToken = nil
        connectedFriend = nil
        invitationNeedsAttempt = false
        defaults.removeObject(forKey: Self.pendingInvitationKey)
        invitationMessage = message
    }

    func dismissInvitation() {
        invitationGeneration = UUID()
        acceptsInvitationOnSignIn = false
        openedInvitationWhileRestoring = false
        invitationOwner = nil
        pendingToken = nil
        connectedFriend = nil
        invitationNeedsAttempt = false
        invitationMessage = nil
        completedInvitationToken = nil
        completedInvitationOwner = nil
        defaults.removeObject(forKey: Self.pendingInvitationKey)
        presentsInvitation = false
    }

    func revokeInvitations() async {
        guard beginMutation() else { return }
        defer { isBusy = false }
        guard let api, isSignedIn else { record(SocialError.signInRequired); return }
        do { try await api.revokeInvites(); invitationURL = nil }
        catch { record(error) }
    }

    func removeFriend(id: UUID) async { await removeFriend(id: id, block: false) }
    func blockFriend(id: UUID) async { await removeFriend(id: id, block: true) }
    private func removeFriend(id: UUID, block: Bool) async {
        guard beginMutation() else { return }
        defer { isBusy = false }
        guard let api, isSignedIn else { record(SocialError.signInRequired); return }
        do {
            try await api.removeFriend(id, block: block)
            friends.removeAll { $0.id == id }
        } catch { record(error) }
    }

    func reportFriend(id: UUID, reason: String, details: String = "") async {
        guard beginMutation() else { return }
        defer { isBusy = false }
        guard let api, isSignedIn else { record(SocialError.signInRequired); return }
        do { try await api.report(id, reason: reason, details: details) }
        catch { record(error) }
    }

    func signOut() async {
        guard !isBusy, !deletionPending else { return }
        errorMessage = nil
        isBusy = true
        defer { isBusy = false }
        generation = UUID()
        isSignedIn = false
        appleUserID = nil
        requiresAppleAuthorizationForDeletion = false
        friends = []
        invitationURL = nil
        dismissInvitation()
        switchWorkspace(to: nil)
        removeExports()
        do { try await api?.signOut() }
        catch { record(error) }
    }

    /// Local clearing explicitly signs out here; it never claims remote deletion.
    func clearLocalData() async {
        guard let owner = activeOwner, !isBusy else { return }
        errorMessage = nil
        isBusy = true
        generation = UUID()
        defer { isBusy = false }
        Telemetry.shared.validatedWorkspace(nil)
        do { try await api?.forgetSession() }
        catch {
            errorMessage = "You’re signed out. Unlock this device and reopen WorldNiche to finish clearing the saved sign-in."
        }
        clearLocalState(erasing: owner)
    }

    enum DeletionAttempt: Equatable { case complete, appleAuthorizationRequired, incomplete }

    @discardableResult
    func deleteAccountAndData(appleAuthorizationCode: String? = nil, appleNonce: String? = nil, appleManualRevocation: Bool = false) async -> DeletionAttempt {
        guard !isBusy else { return .incomplete }
        errorMessage = nil
        if !isSignedIn {
            if deletionPending {
                errorMessage = "Sign in to your existing account to retry deletion. If it has already been removed and you can’t sign in, contact support to confirm completion."
            } else { record(SocialError.signInRequired) }
            return .incomplete
        }
        guard let api else { record(SocialError.notConfigured); return .incomplete }
        isBusy = true
        defer { isBusy = false }
        guard let userID = await api.currentUserID() else {
            record(SocialError.signInRequired)
            return .incomplete
        }
        if deletionPending {
            guard deletionTargetID == userID else { await rejectDeletionIdentity(api: api); return .incomplete }
        } else {
            guard localOwnerID == userID else { record(SocialError.signInRequired); return .incomplete }
            deletionTargetID = userID
            defaults.set(userID.uuidString, forKey: "niche.deletionTargetID")
        }
        Telemetry.shared.validatedWorkspace(nil)
        deletionPending = true
        travel.suspend()
        defaults.set(true, forKey: "niche.deletionPending")
        if appleManualRevocation { defaults.set(true, forKey: "niche.deletionManualAppleRevocation") }
        generation = UUID()
        do {
            let result = try await api.deleteAccount(appleAuthorizationCode: appleAuthorizationCode, appleNonce: appleNonce, appleManualRevocation: appleManualRevocation)
            let manualRevocation = result.appleRevocation == "manual_required" || defaults.bool(forKey: "niche.deletionManualAppleRevocation")
            if result.credentialCleanupPending {
                errorMessage = "Account deleted. Unlock this device and reopen WorldNiche to remove the saved sign-in."
            }
            clearLocalState(erasing: userID)
            if manualRevocation {
                appleRevocationNeedsManualAction = true
                defaults.set(true, forKey: "niche.appleRevocationNeedsManualAction")
            }
            return .complete
        } catch {
            record(error, operation: .deletion)
            if case SocialError.appleReauthenticationRequired = error {
                requiresAppleAuthorizationForDeletion = true
                return .appleAuthorizationRequired
            }
            errorMessage = "Deletion hasn’t been confirmed. Your online account may still exist. Reconnect and retry here; exploration sharing from this device is paused."
            return .incomplete
        }
    }

    func exportData() async -> URL? {
        guard !isBusy else { return nil }
        guard !deletionPending else {
            errorMessage = "Finish deleting your account before exporting data."
            return nil
        }
        let current = generation
        errorMessage = nil
        isBusy = true
        defer { isBusy = false }
        guard let owner = activeOwner, let api else { return nil }
        guard travel.isAvailable, travel.owner == owner, current == generation else {
            errorMessage = "Reopen your journal before exporting this account."
            return nil
        }
        do {
            struct LocalExport: Encodable {
                let profile: ExplorerProfile?
                let profileStamps: [String]
                let exploredCountryIDs: [String]
                let savedCountryIDs: [String]
                let dailyQuiz: [String: QuizAttempt]
                let visits: [TravelVisit]
                let rankedCountryIDs: [String]
                let suggestionPreferences: SuggestionPreferences?
                let whereNextAIEnabled: Bool
                let whereNextCountries: [String]
                let unresolvedVisitEdits: [TravelVisit]
                let unresolvedRanking: [String]?
                let journalEntries: [JournalEntry]
                let readingProgress: [String: CountryReadingProgress]?
                let factRotations: [String: FactRotation]?
            }
            let local = LocalExport(profile: profile, profileStamps: stampIDs.filter(Set(travel.visits.map(\.countryId)).contains),
                                    exploredCountryIDs: journal.visitedIDs,
                                    savedCountryIDs: journal.savedIDs.sorted(),
                                    dailyQuiz: quiz.attempts,
                                    visits: travel.visits, rankedCountryIDs: travel.rankedCountryIDs,
                                    suggestionPreferences: SuggestionPreferences.read(travel.suggestionSettings),
                                    whereNextAIEnabled: travel.whereNextAccount?.version != nil,
                                    whereNextCountries: whereNextAIIDs,
                                    unresolvedVisitEdits: travel.conflicts, unresolvedRanking: travel.rankingConflict,
                                    journalEntries: journal.snapshot.entries.values.sorted { $0.countryId < $1.countryId },
                                    readingProgress: journal.snapshot.readingProgress,
                                    factRotations: journal.snapshot.factRotations)
            var document: [String: Any] = ["local": try JSONSerialization.jsonObject(with: JSONEncoder().encode(local))]
            if let path = profile?.avatarPath {
                document["profile_photo_jpeg_base64"] = try await api.avatarData(path: path).base64EncodedString()
            }
            if let path = profile?.pendingAvatarPath {
                document["pending_profile_photo_jpeg_base64"] = try await api.avatarData(path: path).base64EncodedString()
            }
            let accountData = try await api.exportData()
            guard var account = try JSONSerialization.jsonObject(with: accountData) as? [String: Any] else {
                throw SocialError.invalidResponse
            }
            if let friends = account["friends"] {
                guard let rows = friends as? [[String: Any]] else { throw SocialError.invalidResponse }
                // Older exports include each friend's reading history. Keep
                // only connection details, without touching the owner's data.
                let keys: Set<String> = ["id", "display_name", "avatar", "avatar_path", "connected_at"]
                account["friends"] = rows.map { $0.filter { keys.contains($0.key) } }
            }
            document["account"] = account
            guard generation == current, !deletionPending, !Task.isCancelled else { return nil }
            let data = try JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted, .sortedKeys])
            let directory = exportDirectory
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent("WorldNiche-\(UUID().uuidString).json")
            try data.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
            return url
        } catch { record(error); return nil }
    }

    private func beginMutation() -> Bool {
        guard !isBusy else { return false }
        errorMessage = nil
        guard !deletionPending else {
            errorMessage = "Finish deleting your account in Settings before making other changes."
            return false
        }
        generation = UUID()
        cancelProfileCheck()
        profileSaveMessage = nil
        isBusy = true
        return true
    }

    private func persistProfile() {
        defaults.set(try? JSONEncoder().encode(profile), forKey: "niche.profile")
    }

    /// A guest journal and each account have separate local workspaces. Signing
    /// into an already-sharing account never silently publishes guest activity.
    private func restoreAnalytics() {
        guard let activeOwner else { return }
        // Match saved permission locally without passing an Apple or account ID to analytics.
        let digest = SHA256.hash(data: Data(("WorldNiche.analytics." + activeOwner.uuidString).utf8))
        Telemetry.shared.validatedWorkspace(Data(digest).base64EncodedString())
    }

    private func switchWorkspace(to owner: UUID?) {
        if owner == nil || localOwnerID != owner { Telemetry.shared.validatedWorkspace(nil) }
        if owner != nil, localOwnerID != owner { clearProfilePhotos() }
        if let invitationOwner, invitationOwner != owner { dismissInvitation() }
        // A fresh URL can arrive before the existing session finishes opening.
        // An unbound link saved on a previous run is never proof of consent.
        if let owner, pendingToken != nil {
            let directLink = openedInvitationWhileRestoring && resolvingSession
            if startedWithApple && !isSignedIn {
                if acceptsInvitationOnSignIn { invitationNeedsAttempt = true }
                else { dismissInvitation() }
            } else if invitationOwner != owner && !directLink {
                dismissInvitation()
            }
        }
        openedInvitationWhileRestoring = false
        if owner != nil || isBusy { acceptsInvitationOnSignIn = false }
        if let owner, pendingToken != nil, invitationOwner == nil {
            invitationOwner = owner
            defaults.removeObject(forKey: Self.pendingInvitationKey)
        }
        if let owner {
            travel.activate(owner, transport: api)
            guard owner != localOwnerID else { return }
        } else {
            startedWithApple = false
            travel.suspend()
        }
        removeExports()
        cancelJournalSync()
        cancelProfileCheck()
        profileCheckFailed = false
        profileSaveMessage = nil
        lastVisibleProfileRefresh = nil
        generation = UUID()
        // Journal edits are already persisted per owner. Keep the old workspace
        // format readable as a fallback, including a legacy guest avatar.
        if localOwnerID != nil || profile != nil {
            let archive = archivedWorkspace(localOwnerID)
            let previous = LocalWorkspace(profile: profile, explored: archive?.explored ?? [], saved: archive?.saved ?? [],
                                          journalSnapshot: archive?.journalSnapshot)
            if let data = try? JSONEncoder().encode(previous) { defaults.set(data, forKey: workspaceKey(localOwnerID)) }
        }
        localOwnerID = owner
        countryRatings = [:]
        restoreProfileStamps()
        if let owner { quiz.activate(owner) } else { quiz.suspend() }
        hasLoadedProfile = false
        pendingProfileSetup = owner.map { defaults.bool(forKey: profileSetupKey($0)) } ?? false
        defaults.set(owner?.uuidString, forKey: "niche.localOwnerID")
        friendsLoaded = false
        friends = []
        friendsRefreshFailed = false
        invitationURL = nil
        if let owner {
            let workspace = archivedWorkspace(owner)
            profile = workspace?.profile?.id == owner ? workspace?.profile : nil
            journal.activate(owner, fallback: workspace?.journalSnapshot,
                             saved: workspace?.saved ?? [], explored: workspace?.explored ?? [])
        } else {
            profile = nil
            journal.suspend()
        }
        journalSyncFailed = false
        persistProfile()
    }

    private func archivedWorkspace(_ owner: UUID?) -> LocalWorkspace? {
        guard let bytes = defaults.data(forKey: workspaceKey(owner)),
              let saved = try? JSONDecoder().decode(LocalWorkspace.self, from: bytes),
              saved.profile?.id == nil || saved.profile?.id == owner else { return nil }
        return saved
    }

    private func workspaceKey(_ owner: UUID?) -> String { "niche.workspace.\(owner?.uuidString ?? "guest")" }

    private func rejectDeletionIdentity(api: SocialAPI) async {
        generation = UUID()
        try? await api.forgetSession()
        isSignedIn = false
        appleUserID = nil
        requiresAppleAuthorizationForDeletion = false
        friends = []
        errorMessage = "Sign in to the same account that requested deletion. No other account or its data has been deleted."
    }

    private func removeExports() {
        try? FileManager.default.removeItem(at: exportDirectory)
    }

    private var pendingLocalCleanup: Set<UUID> {
        get { Set((defaults.stringArray(forKey: "niche.pendingLocalCleanup") ?? []).compactMap(UUID.init(uuidString:))) }
        set {
            if newValue.isEmpty { defaults.removeObject(forKey: "niche.pendingLocalCleanup") }
            else { defaults.set(newValue.map(\.uuidString), forKey: "niche.pendingLocalCleanup") }
        }
    }

    // File protection can outlast the session. Retry only the requested
    // owner's files, before that workspace can accept any new offline edits.
    private func retryLocalCleanup() {
        let notice = "Unlock this device and reopen WorldNiche to finish removing local data."
        for owner in pendingLocalCleanup {
            do {
                try photoCache.erase(for: owner)
                try travel.clearLocalData(for: owner)
                if let avatar = try guestImport.eraseIfClaimed(by: owner) {
                    AvatarPhotoFiles.remove(avatar, directory: photoDirectory)
                }
                pendingLocalCleanup.remove(owner)
            } catch {
                if !isSignedIn || activeOwner == owner { errorMessage = notice }
            }
        }
        if pendingLocalCleanup.isEmpty, errorMessage == notice { errorMessage = nil }
    }

    private func clearLocalState(erasing erased: UUID) {
        pendingLocalCleanup.insert(erased)
        cancelJournalSync()
        cancelProfileCheck()
        profileCheckFailed = false
        profileSaveMessage = nil
        lastVisibleProfileRefresh = nil
        generation = UUID()
        profile = nil
        friends = []
        isSignedIn = false
        appleUserID = nil
        requiresAppleAuthorizationForDeletion = false
        invitationURL = nil
        deletionPending = false
        deletionTargetID = nil
        localOwnerID = nil
        restoreProfileStamps()
        hasLoadedProfile = false
        pendingProfileSetup = false
        dismissInvitation()
        defaults.removeObject(forKey: "niche.profile")
        defaults.removeObject(forKey: "niche.deletionPending")
        defaults.removeObject(forKey: "niche.deletionTargetID")
        defaults.removeObject(forKey: "niche.deletionManualAppleRevocation")
        defaults.removeObject(forKey: "niche.localOwnerID")
        for key in [workspaceKey(erased), "niche.quiz.\(erased.uuidString)", appleNameKey(erased),
                    profileSharingKey(erased), profileSetupKey(erased), stampKey(erased), stampKey(erased) + ".local"] {
            defaults.removeObject(forKey: key)
        }
        introProgress.erase(for: erased)
        firstReplay.erase()
        journal.erase(erased)
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("worldniche.culture.history.")
            || key.hasPrefix("worldniche.culture.reading.") || key.hasPrefix("niche.pendingAppleAuthorizationName.") {
            defaults.removeObject(forKey: key)
        }
        quiz.suspend()
        retryLocalCleanup()
        onLocalErase()
        URLCache.shared.removeAllCachedResponses()
        removeExports()
    }

    private func record(_ error: any Error, operation: AnalyticsOperation? = nil) {
        guard !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
        if case SocialError.signInRequired = error { Telemetry.shared.validatedWorkspace(nil) }
        if let operation, !Task.isCancelled, let kind = AnalyticsFailure(social: error) {
            Telemetry.shared.failure(operation, kind: kind)
        }
        errorMessage = (error as? SocialError)?.localizedDescription ?? SocialError.unavailable.localizedDescription
        if pendingToken != nil, !invitationConnected { invitationMessage = errorMessage }
        if case SocialError.signInRequired = error {
            dismissInvitation()
            isSignedIn = false
            appleUserID = nil
            friends = []
            if !deletionPending { switchWorkspace(to: nil) }
        }
    }
}

private extension AnalyticsFailure {
    init?(social error: any Error) {
        switch error {
        case is CancellationError, URLError.cancelled: return nil
        case is URLError: self = .network
        case is DecodingError, SocialError.invalidResponse: self = .invalidResponse
        case SocialError.storageFailure: self = .storage
        case SocialError.rateLimited: self = .rateLimited
        case SocialError.rejected, SocialError.signInRequired, SocialError.appleSignInFailed: self = .denied
        case SocialError.unavailable, SocialError.invalidInvitation: self = .unavailable
        case SocialError.invalidPhoto, SocialError.invalidName, SocialError.notConfigured,
             SocialError.appleReauthenticationRequired: return nil
        default: self = .unknown
        }
    }
}
