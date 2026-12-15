# Passport Launch Week

**Hold for 2.0 and a tested link.** [Settings](event.json) and [English copy](en-US.json) are local drafts based on [PR #53](https://github.com/RedaB2/WorldNiche/pull/53). The link and schedule are unset.

- **Major Update** marks the debut of Passport stamps, the travel map and Journal rankings. The features remain after launch week.
- **Keep active users informed** favors current explorers. Anyone can discover the event. Apple offers no installed-version filter. High priority gives it precedence on the product page.
- **No purchase or subscription required.** Sign in with Apple is required. Friends, Photos, location and notifications are optional. [Stamp sharing choices](../../../docs/travel.md#friend-passports) still apply. Rankings stay private.

## Missing route

Open the signed-in user's **Passport** tab with **Log visit** available and normal navigation. The link itself must never log a visit.

Both live Apple association files ([root](https://worldniche.app/apple-app-site-association) and [well-known](https://worldniche.app/.well-known/apple-app-site-association)) matched only `/invite/*`. The optional [shared Passport route](../../../apps/web/invite-hosting/scripts/configuration.mjs) reads a tokenized snapshot. Keep it disabled. [WorldNicheApp](../../../apps/ios/WorldNiche/App/WorldNicheApp.swift) sends other URLs to invitations.

[Apple](https://developer.apple.com/app-store/in-app-events/) prefers Universal Links and accepts custom URLs. Version 1.1.1 can mistake new paths on the existing domain or scheme for invalid invitations. The proposed route needs a separate scheme in 2.0.

1. Register `worldniche-event` in [AppInfo.plist](../../../apps/ios/Config/AppInfo.plist). Match exactly **`worldniche-event://passport`** before invitation dispatch. Ignore variants. Pass no tokens or account data.
2. Preserve the request through sign-in, guest import and onboarding. Select `.passport` once in [RootView](../../../apps/ios/WorldNiche/Views/RootView.swift). Clear on account change. Preserve drafts, quiz and invitation flows.
3. Before setting `deepLink`, test taps from Notes on phone and unfolded Duo. Check cold and warm launches, fresh installation, in-place 1.x update, empty and populated Passports, and return to Explore.

## Activation

1. After authorization, confirm 2.0 is downloadable and Passport works in each selected storefront. Verify the update path for older clients. Confirm a unique reference name and preview [both crops](../../../marketing/events/2.0/README.md) in App Store Connect.
2. Choose a future start in launch week. Publish at start and end seven days later. No advance promotion or push campaign. [Apple allows](https://developer.apple.com/help/app-store-connect/offer-in-app-events/offer-in-app-events/) 15 minutes to 31 days, up to 14 days' advance visibility and at most 48 hours between regional starts.
3. Request [separate review](https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-an-in-app-event/) against the live 2.0 version. Approval [schedules publication](https://developer.apple.com/help/app-store-connect/reference/in-app-events/in-app-event-statuses/). [Reschedule](https://developer.apple.com/help/app-store-connect/offer-in-app-events/manage-events/) before publication if availability changes. Skip a missed launch window. Verify Open reaches Passport per [App Review 2.3.13](https://developer.apple.com/app-store/review/guidelines/#accurate-metadata).
