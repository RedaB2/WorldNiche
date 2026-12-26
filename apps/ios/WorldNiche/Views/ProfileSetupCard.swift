import PhotosUI
import SwiftUI

/// Keep the last usable portrait if the photo picker is cancelled or decoding fails.
@MainActor @Observable
final class ProfilePhotoDraft {
    var selection: PhotosPickerItem?
    private(set) var portrait: ProfilePortrait?
    private(set) var data: Data?
    private(set) var removePhoto = false
    private(set) var loading = false
    private(set) var error: String?

    func hasPhoto(_ profile: ExplorerProfile?) -> Bool {
        data != nil || (!removePhoto && (profile?.editableAvatarPath != nil || profile?.localAvatarID != nil))
    }

    func choose(_ choice: ProfilePortrait?, profile: ExplorerProfile?) {
        let jpeg = choice?.jpeg()
        if choice != nil && jpeg == nil {
            error = "We couldn’t open that portrait. Please choose another one."
            return
        }
        selection = nil
        portrait = choice
        data = jpeg
        removePhoto = choice == nil && (profile?.editableAvatarPath != nil || profile?.localAvatarID != nil)
        error = nil
    }

    func load(in social: SocialStore) async {
        guard let item = selection, let owner = social.activeOwner else { loading = false; return }
        loading = true
        error = nil
        defer { if selection == item { loading = false } }
        do {
            let photo = try await item.loadTransferable(type: SelectedAvatarPhoto.self)
            guard selection == item, social.activeOwner == owner, !Task.isCancelled else { return }
            guard let photo else { throw SocialError.invalidPhoto }
            portrait = nil
            data = photo.data
            removePhoto = false
        } catch {
            guard selection == item, social.activeOwner == owner, !Task.isCancelled else { return }
            self.error = "We couldn’t open that photo. Please choose another one."
        }
    }
}

struct ProfilePreview: View {
    let name: String
    let countries: [Country]
    let stamps: [Country]
    let photo: ProfilePhotoDraft
    @Environment(SocialStore.self) private var social

    var body: some View {
        VStack(spacing: 6) {
            ProfileStampShelf(countries: countries, stamps: stamps) { size in
                ProfilePhotoAvatar(symbol: social.profile?.avatar ?? "globe", displayName: name,
                                   path: photo.removePhoto ? nil : social.profile?.editableAvatarPath,
                                   localID: photo.removePhoto ? nil : social.profile?.localAvatarID,
                                   previewData: photo.data, size: size)
            }
            Text(name.isEmpty ? "Your name" : name)
                .scaledFont(size: 27, design: .serif).lineLimit(2).minimumScaleFactor(0.65)
                .multilineTextAlignment(.center)
                .opacity(name.isEmpty ? 0.5 : 1)
        }
        .foregroundStyle(Palette.pine)
        .padding(18)
        .frame(maxWidth: 400)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 26))
        .overlay(RoundedRectangle(cornerRadius: 26).stroke(Palette.line, lineWidth: 0.7))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Profile preview")
        .accessibilityValue(([name.isEmpty ? "Your name" : name] + stamps.map(\.name)).joined(separator: ", "))
        .accessibilityIdentifier("profilePreview")
    }
}

private struct ProfileNameWarning: View {
    let name: String
    var aboveKeyboard = false

    var body: some View {
        if !name.isEmpty, let message = ProfileIdentity.validationMessage(for: name) {
            Text(message).font(.footnote.weight(.semibold)).foregroundStyle(Palette.clay)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("profileNameError")
                .padding(.horizontal, aboveKeyboard ? 16 : 0)
                .padding(.vertical, aboveKeyboard ? 8 : 0)
                .frame(maxWidth: .infinity)
                .background(Palette.paper)
        }
    }
}

extension View {
    /// On a short screen iOS scrolls only the field above the keyboard.
    func profileNameFeedback(_ name: String, focused: Bool) -> some View {
        // The text field has a padded border outside its system focus rectangle.
        safeAreaInset(edge: .bottom, spacing: focused ? 20 : 0) {
            if focused {
                ProfileNameWarning(name: name, aboveKeyboard: true)
            }
        }
    }
}

struct ProfileNameField: View {
    @Binding var name: String
    @FocusState.Binding var focused: Bool

    var body: some View {
        VStack(spacing: 10) {
            TextField("Your name", text: $name)
                .textContentType(.nickname).textInputAutocapitalization(.words).submitLabel(.done)
                .focused($focused).onSubmit { focused = false }
                .font(.title3).multilineTextAlignment(.center)
                .accessibilityIdentifier("profileNameField")
                .padding(.horizontal, focused && !name.isEmpty ? 46 : 20)
                .padding(.vertical, 8).frame(minHeight: 54)
                .background(Palette.card, in: Capsule())
                .overlay(Capsule().stroke(focused ? Palette.pine : Palette.line))
                .overlay(alignment: .trailing) {
                    if focused && !name.isEmpty {
                        Button.haptic("Clear name", systemImage: "xmark.circle.fill") { name = "" }
                            .labelStyle(.iconOnly).buttonStyle(.plain)
                            .foregroundStyle(Palette.muted).frame(width: 44, height: 44)
                            .padding(.trailing, 4)
                            .accessibilityIdentifier("clearProfileName")
                    }
                }
            if !focused { ProfileNameWarning(name: name) }
        }
        .foregroundStyle(Palette.pine)
        .frame(maxWidth: 400)
    }
}

struct ProfilePortraitControls: View {
    let name: String
    @Bindable var photo: ProfilePhotoDraft
    @FocusState.Binding var focused: Bool
    @Environment(SocialStore.self) private var social

    var body: some View {
        let hasPhoto = photo.hasPhoto(social.profile)
        let title = photo.loading ? "Preparing your photo…" : hasPhoto ? "Change photo" : "Use my own photo"
        VStack(spacing: 12) {
            ProfilePortraitPicker(name: name, selection: photo.portrait, hasPhoto: hasPhoto) { choice in
                focused = false
                photo.choose(choice, profile: social.profile)
            }
            PhotosPicker(selection: $photo.selection, matching: .images, preferredItemEncoding: .current) {
                Label(title, systemImage: "photo")
                    .font(.subheadline.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain).accessibilityIdentifier("chooseProfilePhoto")
            if let error = photo.error { ProfileStatusMessage(message: error) }
        }
        .disabled(photo.loading || social.isBusy)
        .foregroundStyle(Palette.pine)
        .frame(maxWidth: .infinity)
    }
}

/// The first sign-in, a deferred setup and an invitation use the same live card.
struct ProfileSetupCard: View {
    @Binding var name: String
    @FocusState.Binding var focused: Bool
    let countries: [Country]
    let stamps: [Country]
    let photo: ProfilePhotoDraft

    var body: some View {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(spacing: 20) {
            VStack(spacing: 8) {
                Text("Who’s the traveler?").scaledFont(size: 33, design: .serif)
                    .tracking(-0.8).accessibilityAddTraits(.isHeader)
                Text("A nickname is fine.").foregroundStyle(Palette.muted)
            }
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            ProfilePreview(name: trimmed, countries: countries, stamps: stamps, photo: photo)
            ProfileNameField(name: $name, focused: $focused)
            ProfilePortraitControls(name: trimmed, photo: photo, focused: $focused)
        }
        .frame(maxWidth: .infinity)
        .foregroundStyle(Palette.pine)
    }
}

struct ProfileCheckDisclosure: View {
    var body: some View {
        VStack(spacing: 14) {
            Text(profileCheckDisclosure).font(.callout)
                .accessibilityIdentifier("signupProfileConsent")
            Text("Without automatic checks, our team reviews updates. This may take longer.")
                .font(.footnote)
        }
        .foregroundStyle(Palette.muted).multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct ProfilePrimaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).foregroundStyle(.white)
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 20).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(Palette.forest, in: RoundedRectangle(cornerRadius: 27, style: .continuous))
            .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.75 : 1)
    }
}

struct ProfileCheckActions: View {
    let needsConsent: Bool
    let saving: Bool
    let enabled: Bool
    let save: (_ allowChecks: Bool) -> Void

    var body: some View {
        VStack(spacing: 8) {
            Button.haptic(saving ? "Saving…" : needsConsent ? "Allow automatic checks" : "Finish") { save(true) }
                .buttonStyle(ProfilePrimaryButton())
                .accessibilityIdentifier("completeProfileSetup")
            if needsConsent {
                Button.haptic("Continue without automatic checks") { save(false) }
                    .buttonStyle(.plain)
                    .font(.subheadline.weight(.medium)).foregroundStyle(Palette.pine)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("completeProfileWithoutChecks")
            }
        }
        .frame(maxWidth: 430)
        .disabled(!enabled || saving)
    }
}
