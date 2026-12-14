import AuthenticationServices
import SwiftUI

/// This is the root of a signed-out scene. There is no underlying tab stack,
/// restored sheet or navigation destination to uncover by dismissing it.
struct AccountGate: View {
    let showWelcome: Bool
    let step: WelcomeStep
    let firstFrame: () -> Void
    @Environment(SocialStore.self) private var social
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var apple = AppleSignInCoordinator()
    @State private var authorizing = false

    var body: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width >= 660 && !typeSize.isAccessibilitySize
            ScrollView {
                let layout = wide ? AnyLayout(HStackLayout(spacing: 44)) : AnyLayout(VStackLayout(spacing: 24))
                layout {
                    WelcomeArtwork(wide: wide, compact: geometry.size.height < 780 || social.hasPendingInvitation,
                                   stage: geometry.size, step: step, firstFrame: firstFrame)
                        .frame(maxWidth: wide ? 360 : 420)
                    if showWelcome { accountControls }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 28).padding(.vertical, 16)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDisabled(step < .place)
        }
        .coordinateSpace(name: "welcomeStage")
        .multilineTextAlignment(.center)
        .foregroundStyle(Palette.pine)
        .background(Palette.paper.ignoresSafeArea())
    }

    private var accountControls: some View {
        VStack(spacing: 20) {
            if social.deletionPending {
                Text("Deletion hasn’t been confirmed. Contact support before signing in again.")
            } else {
                if social.hasPendingInvitation {
                    invitationChoice
                }
                appleButton
                    .frame(height: typeSize.isAccessibilitySize ? 64 : 54)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .accessibilityIdentifier("accountApple")
                    .disabled(authorizing || social.isBusy || !social.isAppleSignInAvailable)
                    .welcomeArrival(step >= .apple, fromY: 42)
                if !social.isAppleSignInAvailable {
                    Text(SocialError.notConfigured.localizedDescription)
                        .accessibilityIdentifier("appleSignInNotConfigured")
                        .welcomeArrival(step >= .apple)
                } else if step >= .apple && (authorizing || social.isBusy) {
                    ProgressView().accessibilityLabel("Signing in")
                }
            }
            if let message = social.errorMessage {
                Text(message).font(.callout).accessibilityIdentifier("accountError")
            }
            if social.appleRevocationNeedsManualAction {
                Text("Account deleted. In Settings, tap your name, then Sign in with Apple. Select WorldNiche and tap Delete.")
                Button("Got it") { social.dismissAppleRevocationNotice() }
                    .frame(minHeight: 44)
            }
            VStack(spacing: 0) {
                legalLinks
                Link("Community guidelines", destination: social.communityURL)
                    .font(.subheadline).frame(minHeight: 44)
                    .accessibilityIdentifier("accountCommunity")
                    .welcomeArrival(step >= .complete)
            }
        }
        .frame(maxWidth: typeSize.isAccessibilitySize ? 560 : 350)
    }

    private var invitationChoice: some View {
        @Bindable var social = social
        return VStack(spacing: 10) {
            Toggle("Accept friend invitation", isOn: $social.acceptsInvitationOnSignIn)
                .font(.headline)
                .accessibilityIdentifier("accountAcceptInvitation")
            Text("If on, you’ll connect automatically after sign-in and profile setup. Your new friend can see your name, photo and shared activity.")
                .font(.callout)
                .accessibilityIdentifier("accountInvitationDisclosure")
            Button("Dismiss invitation") { social.dismissInvitation() }
                .frame(minHeight: 44)
                .accessibilityIdentifier("accountDismissInvitation")
        }
        .disabled(authorizing || social.isBusy)
    }

    private var legalLinks: some View {
        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 20))
        return layout {
            if let privacy = social.privacyPolicyURL {
                Link("Privacy", destination: privacy)
                    .frame(minHeight: 44).accessibilityIdentifier("accountPrivacy")
                    .welcomeArrival(step >= .privacy)
            }
            Link("App License", destination: social.appLicenseURL)
                .frame(minHeight: 44).accessibilityIdentifier("accountAppLicense")
                .welcomeArrival(step >= .license)
                .accessibilityHint("Apple’s standard app license")
            if let support = social.supportURL {
                Link("Support", destination: support)
                    .frame(minHeight: 44).accessibilityIdentifier("accountSupport")
                    .welcomeArrival(step >= .support)
            }
        }
        .font(.subheadline.weight(.medium))
    }

    @ViewBuilder private var appleButton: some View {
        #if DEBUG && targetEnvironment(simulator)
        if let mode = SocialUITestFixture.gateMode {
            Button {
                guard mode != "gate-cancel" else {
                    social.acceptsInvitationOnSignIn = false
                    return
                }
                Task {
                    await social.signInWithApple(identityToken: "synthetic", nonce: "fixture", name: nil)
                }
            } label: {
                Label("Continue with Apple", systemImage: "apple.logo")
                    .font(.headline).lineLimit(1).minimumScaleFactor(0.5)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .foregroundStyle(scheme == .dark ? Color.black : .white)
                    .background(scheme == .dark ? Color.white : .black)
            }.buttonStyle(.plain).accessibilityValue("simulated")
        } else { nativeSignIn }
        #else
        nativeSignIn
        #endif
    }

    private var nativeSignIn: some View {
        SignInWithAppleButton(.continue) { request in
            social.errorMessage = nil
            do {
                // The account service requires verified email. A display name
                // and photo are separate choices when setting up friends.
                try apple.prepare(request, scopes: [.email])
                authorizing = true
            } catch { social.errorMessage = error.localizedDescription }
        } onCompletion: { result in
            defer { authorizing = false }
            do {
                let authorization = try apple.complete(result)
                Task {
                    await social.signInWithApple(identityToken: authorization.identityToken,
                                                 nonce: authorization.nonce, name: nil,
                                                 appleUserID: authorization.userID)
                }
            } catch {
                social.acceptsInvitationOnSignIn = false
                if !AppleSignInCoordinator.isCancellation(error) {
                    social.errorMessage = SocialError.appleSignInFailed.localizedDescription
                }
            }
        }
        .signInWithAppleButtonStyle(scheme == .dark ? .white : .black)
    }
}
