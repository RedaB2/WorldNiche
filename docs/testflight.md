# TestFlight

## December 24, 2026 internal and external TestFlight

[WorldNiche 2.0.1 (29)](https://github.com/RedaB2/WorldNiche/commit/b55faab822f5294c1042fadd7a8b91ee34159e40) is in beta testing for **Release Checks**. It was submitted to beta review for **WorldNiche Public Beta** at 9:50 a.m. Pacific and was waiting for review at the last check. After approval Apple notifies that group automatically. Its previous build was 1.0 (8). The App Store version stays 2.0.

The archive changes only the build number on top of [`f9a9dd7`](https://github.com/RedaB2/WorldNiche/commit/f9a9dd7da0adece80a119fa86e644041dca37642). Since 2.0 it adds the [star Journal](travel.md), the [travel replay](travel-replay.md) and [photo suggestions for the whole trip](https://github.com/RedaB2/WorldNiche/pull/68). The replay, Journal and photo import UI suites passed on a phone and an unfolded Duo: 40 of 40 on the Duo, 39 of 40 on the phone with one wide-screen test skipped. The signed archive and IPA passed release checks. IPA SHA-256: `81689670bc857130c8c43af3e06ce42eef1dfdf4a7df7cb050a57ae4fcdff876`.

The beta review notes now describe 2.0.1 and Sign in with Apple. They contain no friend invitation, because the earlier ones expire. Reviewers are asked to use the contact details to request one. Packages, test results and both versions of the notes are in ignored `outputs/testflight/2.0.1-29/`.

## December 15, 2026 internal TestFlight

[WorldNiche 2.0 (24)](https://github.com/RedaB2/WorldNiche/commit/00e4a42a97160b04e35fdd8e67c484a3a5d1db66) is valid and in beta testing for **Release Checks** only. The archive includes the [upgrade welcome](https://github.com/RedaB2/WorldNiche/pull/52) and [Passport event link](../metadata/events/2.0/README.md). The signed archive and IPA passed release checks. Six focused UI scenarios passed on each of iPhone and unfolded Duo. The [full hosted suite](https://github.com/RedaB2/WorldNiche/actions/runs/49648366164) runs against the archive commit.

Update in place on the original device with the same Apple Account. Check the one-time welcome, guest import if applicable, saved notes in Explore and an unfinished visit when opening the event link. Verify optional Photos, foreground and background location, notifications and personal picks separately.

Use consenting disposable accounts for Apple sign-in, recovery, friend sharing, removal and deletion. Opening a new Passport invitation can immediately share synced country stamps and an exploration count. Delete only the test account. Keep the signed packages and verification records in ignored `outputs/testflight/2.0-24/`.

## November 20, 2026 internal TestFlight

**1.0.2 (14)** is valid and in internal beta testing. App Store Connect confirmed the exact build belongs to **Release Checks**, with one tester, verified What to Test notes and automatic notifications enabled. Open TestFlight, choose WorldNiche and select Update or Install.

The archive and IPA were signed with the replacement Mac’s Apple Distribution identity. Both passed signature, provisioning, entitlements, privacy manifest, production client configuration and bundled catalog checks. The IPA SHA-256 is `146e5d79321debee3d86ef278cfd6e6c0e8c6289edfe0d89a54fbce08c51894e`. Packages and verification records are ignored under `outputs/testflight/1.0.2-14/`.

All 13 focused UI scenarios passed on both the phone and unfolded Duo. The Swift suite and release PR checks passed. The live Apple Music check reached the France chart. The live Cuba radio check encountered a TLS connection error on the release Mac. The deterministic radio tests and UI tests for unavailable music passed.

In the [post-merge hosted UI run](https://github.com/RedaB2/WorldNiche/actions/runs/44835463887), 13 of 14 tests passed. In profile setup, XCTest tapped the sharing switch and immediately read it as on. The same test passed in the [release PR run](https://github.com/RedaB2/WorldNiche/actions/runs/44685890582). A focused run on each local simulator subsequently verified that both sharing and automatic checks stayed off after signup. The hosted failure remains recorded. [App Review submission](app-store-readiness.md)

## Owner acceptance and App Store submission: November 2, 2026

The owner confirmed testing the latest build and authorized App Store submission. **1.0.1 (13)** is now **WAITING_FOR_REVIEW**, with **automatic release after approval**. PR #13 is merged, and build 13's iOS source matches the merged feature commit `c8842bb153575d58ecbceddf28d78a2c461ffe22`, whose five CI jobs all passed. [Submission details](app-store-readiness.md) contain the live record IDs. The distribution evidence below remains the historical upload record. Release Checks still contains build 13; the public beta remains on build 8.

## Discover exploration fix: November 2, 2026

**1.0.1 (13) is uploaded, valid and available in internal TestFlight.** It fixes the owner's report that Take me somewhere immediately added a country to explored history. Both random selection and direct globe taps now leave completion to the card's existing scroll-and-hold flow. The design and animation are unchanged. Archive source: `2b04f3f49978c4386e25584d55a2d5979bbb1ab0`, on `feat/country-reading-progress` / [PR #13](https://github.com/RedaB2/WorldNiche/pull/13).

App Store Connect build ID: `aa77e426-2b58-43f4-9287-68ff5d08fce3`. Readback confirms `VALID`, `IN_BETA_TESTING`, automatic notification enabled, exact membership in **Release Checks**, and the owner as its sole tester. The What to Test notes match the uploaded instructions. Open TestFlight, select WorldNiche and update to **1.0.1 (13)**. Test with a previously unexplored country; existing exploration records are preserved. Installation of build 13 itself has not been verified.

The final selection passes **7/7 on iPhone 17 Pro and 7/7 on unfolded Duo**, with no failures or skips. The new regressions reproduce both premature-completion paths before the fix, then verify zero initial progress, unchanged journal counts, shared Discover/Atlas progress and completion only after the hold. Existing gradual progress, relaunch persistence, cancellation, pull-and-hold, unavailable-feed and large-text checks also pass. Runtime and UI-test sources match tested commit `d236057800345ecc42c6aa11d32458d26c179ccf`; the archive changes only the build number.

Initial results remain in the private evidence: the phone test needed to reveal Atlas search after returning to its tab, and one Duo completion run stalled at 99 percent. The Duo focused diagnostic and final full selection passed without changing reading behavior. Local globe, intro and journal logic pass 32,676, 12 and 42 assertions; the local avatar suite hits the existing protected-file failure. The full Swift suite passes in [Checks for the archive source](https://github.com/RedaB2/WorldNiche/actions/runs/41426997138); its separate native CI job was still running at distribution readback.

The signed archive and exported IPA pass version, signature, App Store profile, entitlements, production client configuration, privacy, source-credit and fixture-exclusion checks. IPA SHA-256: `f9b053789a03fe286c06385aedda12b1c3cef2769f6d476eaa5287ff79f1a7a6`. Private packages, test results, provenance and independent distribution readbacks are under `outputs/testflight/1.0.1-13/` and `outputs/country-reading-progress/discover-fix/`.

Build 13 is absent from **WorldNiche Public Beta**. App Store readback remains **1.0 (8), READY_FOR_DISTRIBUTION**. PR #13 remains open and unmerged.

## Continuous country progress candidate: November 2, 2026

**1.0.1 (12) is uploaded, valid and available in internal TestFlight.** It includes build 11's changes plus the continuous country scroll progress and hold-to-complete feature from [PR #13](https://github.com/RedaB2/WorldNiche/pull/13). Archive source: `91f73b83b6f2a29c41c9d89604f660578c06459a`, on `feat/country-reading-progress`.

App Store Connect build ID: `c05b18a7-f004-4d9e-8d7d-79b15811c483`. Readback confirms `VALID`, `IN_BETA_TESTING`, automatic notification enabled, and exact membership in **Release Checks**. The owner is the group's sole tester. Installation of build 12 itself has not been verified. Open TestFlight, select WorldNiche and update to **1.0.1 (12)**. Choose a country that has not already been explored to try the new progress flow.

All five feature UI tests pass on iPhone 17 Pro and unfolded Duo, including gradual progress, scrolling backward without regression, relaunch persistence, cancelled holds, completion, unavailable feeds and large text. The archive's runtime and UI-test sources match tested feature commit `20a4bb1`; only the build number changed. Journal checks pass 42 assertions. The full Swift suite passes in [GitHub Checks](https://github.com/RedaB2/WorldNiche/actions/runs/41422034809); its separate iOS CI job was still running at distribution readback. Local photo/export checks encounter macOS protected-file permissions, as recorded in the private evidence.

The distribution archive and exported IPA pass strict signature, version, App Store profile, Apple sign-in, associated-domain, disabled-debugger, production client configuration, privacy-manifest, source-credit and fixture-exclusion checks. IPA SHA-256: `cc1aeee000e4995262e1add7e7d62c8ff6bd2a1d7024610f38809ba6561efd63`. Private packages and readbacks are under `outputs/testflight/1.0.1-12/`, including `validation-provenance.json` and `test-evidence.json`.

The What to Test notes are verified. Build 12 is absent from **WorldNiche Public Beta**. App Store readback remains **1.0 (8), READY_FOR_DISTRIBUTION**. This operation did not merge PR #13, deploy the backend or website, change public access, or submit an App Store release.

## Combined PR #8 and PR #9 candidate: November 1, 2026

**1.0.1 (10) is uploaded, valid and available in internal TestFlight.** It combines the native friend invitation changes from [PR #8](https://github.com/RedaB2/WorldNiche/pull/8), head `e2350b777a1d3b9b1aad25f3a01e2b3d5698d4aa`, and the country-location globe from [PR #9](https://github.com/RedaB2/WorldNiche/pull/9), head `d3102eafc1f591bde812128afd6120e44aed0ded`. Both heads are ancestors of archive source `d90d229ab7c66562a40873d421f7df2b6694d7ab` on `beta/pr8-pr9-testflight`.

App Store Connect build ID: `7b7b1f41-f84d-48fa-a323-cfbb0c07b952`. Readback confirms `VALID`, internal state `IN_BETA_TESTING`, automatic notification enabled, and exact assignment to **Release Checks**. The owner is the sole enrolled tester. The tester record is `INSTALLED`, indicating existing TestFlight participation; installation of build 10 itself has not been verified. Open TestFlight, select WorldNiche and update to **1.0.1 (10)**.

Owner acceptance, November 1: the owner subsequently confirmed testing PRs #8 and #9 in this build and approved merging all changes to `main`, explicitly without an App Store submission. Both PRs are merged. The build-10 version and validation record are included in the merge follow-up. The website publishes through its normal main-branch pipeline; the invitation metadata migration and runtime configuration remain a separate deployment step.

The same combined selection passes **25/25 on iPhone 17 Pro (iOS 27.0)** and **25/25 on unfolded Duo (iOS 27.1)**, with zero failures or skips. It covers all three country-location tests, fourteen globe regressions, seven profile setup/invitation preview tests, and warm/cold invitation opening. The full Swift suite passes, including 32,676 globe assertions and 411 social assertions. Private-file checks, website tests and packaging, Vercel HTTP/metadata validation, and isolated backend tests pass. The database run uses `PGTZ=UTC` for the existing local daylight-saving boundary issue.

Initial failures remain in the private evidence. The first Swift run and one focused rerun hit four temporary-file write failures; an instrumented run, an unchanged focused run, and the final unchanged full Swift run subsequently passed. The cause is unconfirmed. The initial Duo run began folded and continued with synthetic gestures targeting its outer display. Its replacement began unfolded and used `WORLDNICHE_UI_TEST_DISPLAY_ID=3`; all 25 scenarios passed. No app runtime changes were needed beyond the two PRs.

The distribution archive and exported IPA pass strict signature, version, App Store profile, Apple sign-in, associated-domain and disabled-debugger validation. The bundled production configuration matches the ignored local input and uses only a public client key. Privacy manifest, app icons and source credits are present; simulator fixture markers and private-key patterns are absent. Static release readiness passes against the live production AASA. IPA SHA-256: `cf4be080fe30efc2e8110b2cfbbc90a863c5f630b2618f176949ef9ac4cc2bc3`.

What to Test notes cover the country globe, Add a friend, approved-name privacy, main-globe regressions and both layouts. Personalized website previews from PR #8 still require its migration and Vercel deployment. This operation did not deploy the website or backend, merge either PR, change public access, or submit an App Store release. Build 10 is absent from **WorldNiche Public Beta**; the App Store readback remains **1.0 (8), READY_FOR_DISTRIBUTION** with build ID `47bfd9d3-1dd9-4322-8df7-4f7b3263d660`.

Private packages, logs, test results, package provenance and distribution readbacks are in `outputs/testflight/1.0.1-10/`. The final packages are `WorldNiche-distribution.xcarchive` and `WorldNiche-distribution.ipa`; `test-evidence.json` and `validation-provenance.json` identify their checks and source.

## Owner globe candidate: November 1, 2026

**1.0.1 (9) is uploaded, processed and in internal testing.** The archive source is `f912909c7dd302d349c8428782380ae2f4fff8f2` on `feat/globe-interactions` / [PR #4](https://github.com/RedaB2/WorldNiche/pull/4). It preserves the owner-approved globe runtime from `8352c453f18b94155786b1e7557bf5173a21d9e8`; only version/build configuration and documentation changed for preparation. Build 9 was the next available number across processed builds and in-flight uploads.

App Store Connect build ID: `81a13535-f895-4c8f-95a0-90dcf4ec474c`. Processing is `VALID`, internal state is `IN_BETA_TESTING`, and external state is `READY_FOR_BETA_SUBMISSION`. The existing internal **Release Checks** group contains this build and the owner as its sole tester. The owner's state is `INVITED`; accepting the TestFlight invitation and installing on a device remain owner actions. The saved What to Test notes cover rotation, flick/re-grab, pinch, repositioning, borders/fade, country previews, first-touch Reset and both device layouts.

The candidate is absent from **WorldNiche Public Beta**. A final App Store Connect readback still shows production 1.0 (8), `READY_FOR_DISTRIBUTION`, attached to build `47bfd9d3-1dd9-4322-8df7-4f7b3263d660`. No App Store version, submission, release, public access, main merge or production deployment was changed. The `v1.0.0` tag is intact.

The approved source passed Swift checks including 32,676 globe assertions. Exact full and focused phone/Duo outcomes remain in [globe review notes](globe-interactions.md). The earlier GitHub simulator job failed while its runner bootstrapped. On candidate [run 41300420574](https://github.com/RedaB2/WorldNiche/actions/runs/41300420574), Swift, secret, website and backend checks passed; the native UI job was still running at the upload readback. These checks are separate from package validation and do not imply a clean full globe UI suite.

The Release archive and exported IPA both passed strict signature, bundle/version, distribution profile, Sign in with Apple, associated-domain and disabled-debugger checks. The packaged production client configuration matches the ignored local input and uses only a public client key. Privacy manifest, icons and source credits are present; simulator fixture markers and private-key patterns are absent. Static release readiness passed using the live production AASA. Xcode 27.2 (27B52), iPhoneOS 27.2 SDK. IPA SHA-256: `e45d00ecdc61643bcd930baaf93d8d8ffb0786e6c6cce9bf31080dc77128a444`.

Private archive/export, upload and readback evidence is in `outputs/testflight/1.0.1-9/`, including `validation-provenance.json`. Preparation evidence is in `outputs/testflight/globe-preparation-2026-11-01/`. Configured binaries, signing files and tester details remain ignored.

## Existing public beta

The external **WorldNiche Public Beta** group has a [public signup link](https://testflight.apple.com/join/kqpQhYFw) with 100 places. Build 1.0 (8) is in external testing, with licensed Global Voices news, visible author/date credits and updated privacy declarations. Private journal notes, cloud sync and friend features remain available.

Build 5 adds a practice globe, expandable live music and news previews, a local-culture example, and an animated friend invitation. Only one preview opens at a time. The intro adapts to folded and unfolded displays and larger text. All email sign-in and recovery screens are removed. The matching website help is live in site version 12.

All 16 final simulator scenarios pass on both iPhone 17 Pro Max and an unfolded iPhone Duo, following an earlier 11-scenario phone run. They cover globe gestures without navigation, one-open-preview behavior, independent retry, Reduce Motion, large text, guest access, Apple-only sign-in, profile setup, remembered consent, and sharing choices. Also passed: 400 native social assertions twice, 12 intro state checks, the feed regression suite, and 31 website checks. Manual checks cover real United States charts and headlines on both devices, all three intro pages, and switching Duo from closed to unfolded without losing progress.

Apple currently requires an internal group before an external group can be created. If needed, create that prerequisite without adding testers, then use the external group for public distribution. Do not upload the build as TestFlight Internal Only. [Apple's external testing instructions](https://developer.apple.com/help/app-store-connect/test-a-beta-version/invite-external-testers/).

## Draft beta description for the account branch

Sign in with Apple to keep a private travel Journal and Passport. Explore country histories and music, save places and play the daily quiz. Add a friend profile only if you want to connect.

## What to test

- Cancel sign-in and check that only the account screen and public links remain. Sign in, reopen offline, sign out and check a second account for isolation.
- On an upgrade with synthetic local history, defer import, reopen it in Settings, confirm once and interrupt a retry. Check the original backup, private notes, rankings, photos and visits.
- Try the optional tour folded, unfolded and with larger text. Skip profile setup, log a visit and open Passport. Check that Photos, reminders and location remain optional.
- Search for Morocco, save it, add a private note and reopen it. Verify saved edits on another device after sync. Check the music chart, history and source links independently.
- Open an invitation while signed out. Sign in without accepting it, then repeat with acceptance enabled.
- Set up a friend profile with a nickname and optional photo. Verify quiz and postcard sharing starts off and existing choices survive. Open a new invitation from a consenting test account. Check the friendship banner and both Passport counts. Decline automatic checks, edit, and verify that the choice is remembered.
- Check invitations, postcards, reviews, reporting and blocking with consenting test accounts. Friends must never see private notes, rankings or bookmarks.
- Verify export and in-app deletion only with a consenting disposable account. Deletion is permanent.

Send feedback through TestFlight or [support](https://worldniche.app/support). Keep credentials, codes, private invitations and personal data out of reports.

## Review notes

WorldNiche requires Sign in with Apple to keep visits, photos, country rankings and Journal entries tied to one account. Passport uses those visits. Only synced data can be recovered across devices. Earlier on-device entries require a separate import confirmation.

Choose **Continue with Apple**, then skip the optional tour. In **Journal**, choose **Log visit**, select a country and save. Open **Passport** to see the stamp. **Find visits in Photos** is optional. Notifications, location and photo access can all be declined.

A friend profile is optional. Choose a nickname to add friends. Opening a new Passport invitation in the app with a signed-in friend profile connects both accounts and shares visited countries and exploration totals. Quiz and postcard sharing starts off for new profiles. Approved names and photos appear to friends. Declining automatic OpenAI checks keeps human review available. Reviews require a separate publication action. Friend profiles and reviews offer reporting and blocking.

Open **Profile → Settings** for sharing controls, export, sign-out and **Delete account and all data**. Account deletion needs internet access and may request fresh Apple authorization. Privacy, support, community guidelines and the app license are available before sign-in.

## Test information

| Field | Value |
|---|---|
| Feedback email | boutayeb.reda@icloud.com |
| Marketing URL | https://worldniche.app |
| Privacy policy | https://worldniche.app/privacy |
| Support | https://worldniche.app/support |

Arrange full reviewer access privately before submitting. A friend invitation alone cannot sign a reviewer in. Keep Apple passwords and verification codes on Apple’s authorization screen. See [review risks](account-ux-audit.md#before-release) and [Apple's test information requirements](https://developer.apple.com/help/app-store-connect/test-a-beta-version/provide-test-information/).

Before inviting testers, confirm native Apple sign-in, persistent sessions, and the social and deletion flows on the submitted build. Regularly monitor the profile queue and support inbox. The native Apple revocation and account deletion flow passed on build 7 with a consenting disposable profile; backend erasure and removal from Apple settings were both confirmed.

## Current state

October 18, 2026: Release 1.0 (1) is exported as an App Store distribution-signed IPA. The installed WorldNiche App Store profile uses the existing distribution certificate. Signature verification passes; the exported app has Sign in with Apple, the worldniche.app associated domain, disabled debugger access, the configured service, and its privacy manifest. The warm/cold invitation simulator test also passes. Signing artifacts and configured binaries stay outside the public repository.

October 19, 2026: The agreement block is resolved. WorldNiche's app record was created, and Release 1.0 (1) uploaded and processed successfully. The beta description, privacy and marketing URLs, feedback contact, test notes, and reviewer access instructions are saved. TestFlight preflight reported no errors or warnings.

The build was submitted for external review on October 19 at 11:07 p.m. Pacific. At submission, App Store Connect showed **Waiting for Review**. The external group has this build, its public link is enabled, feedback is enabled, and the limit is 100 testers. Automatic notification after approval is enabled. The empty Release Checks internal group satisfies Apple's prerequisite; the build is assigned to the external group.

October 20, 2026: Apple's API confirms that build 1.0 (1) is approved, and App Store Connect shows Testing for the public group. Build 1.0 (2) carries the new planet logo across the app icon, light and dark mode headers, About, and friend invitation previews. It passed release signing and TestFlight preflight with no errors or warnings, is approved, and is in external testing with automatic notification enabled. The App Store 1.0 draft also uses build 2; the full App Store listing has not been submitted.

An Agreements and Contracts support case was submitted after the earlier agreement mismatch. No reply was found in Mail or the support portal at this check. The cause of the earlier mismatch remains unconfirmed. Correspondence, reviewer contact details, configured binaries, and signing artifacts stay outside this repository.

October 27, 2026: Release 1.0 (3) passed all 18 simulator tests, 54 avatar checks, 348 social assertions, and the deterministic culture checks. A discovery filter that rejected valid musical styles and plural traditions was fixed with a regression test. The signed IPA passed signature, entitlement, app icon, privacy manifest, and configured-service verification.

The hosted moderation checks passed for safe names and JPEGs, exact approved friend-photo bytes, consent isolation, flagged content, cooldown recovery, and deletion. Temporary test accounts were removed. Updated privacy, security, and community disclosures are live. Reviewer notes now match automatic checks, the human-review choice, Apple sign-in, and sharing enabled by default. Build 1.0 (3) uploaded, processed successfully, and was approved for external testing on October 27. Fresh App Store Connect reads confirm `VALID`, `APPROVED`, and `IN_BETA_TESTING`, plus its assignment to WorldNiche Public Beta. The existing public link remains enabled with 100 places, the new What to Test notes are saved, and automatic notification is enabled. The build declares that it does not use non-exempt encryption. No Apple review is pending for this beta.

October 28, 2026: Release 1.0 (4) is approved and available to the existing public beta group. App Store Connect confirms `VALID`, `APPROVED`, and `IN_BETA_TESTING`. The exact build is assigned to WorldNiche Public Beta, the public signup link remains enabled, updated What to Test notes are saved, and automatic tester notification is enabled. All release checks above passed before upload. No Apple review is pending for this beta.

October 28, 2026: Release 1.0 (5) is approved and available to the existing public beta group. Fresh App Store Connect reads confirm `VALID`, `APPROVED`, and `IN_BETA_TESTING`, its exact public-group assignment, saved test and reviewer notes, and automatic notification. The public signup link remains enabled with 100 places. The signed IPA contains both intro avatars, the app icon, privacy manifest, production configuration, Apple sign-in, and the worldniche.app associated domain. Signature and secret/test-fixture exclusion checks pass, and strict TestFlight preflight has no errors or warnings.

October 29, 2026: Release 1.0 (6) is approved and in external testing for WorldNiche Public Beta. It adds private destination notes and account sync for bookmarks and exploration dates, independent of friend sharing. Guest journals remain device-only. The backend migration and website privacy update are deployed. All 12 selected intro, profile and journal scenarios pass on both iPhone 17 Pro Max and unfolded Duo, including large text, with 21 journal checks, 408 social checks, local database access checks, hosted rollback-only checks and 32 website checks. The signed package passed entitlement, production configuration, privacy manifest, and secret/test-fixture checks. Strict TestFlight preflight has zero errors or warnings; updated test/reviewer notes and automatic notification are verified. No production App Store review was submitted.

October 29, 2026: Build 1.0 (7) is `VALID` and `IN_BETA_TESTING` in the existing public group, with automatic tester notification enabled. Live Swift checks pass across sixteen country feeds, including an expected empty Vatican City result; France also returns its Apple Music chart. Both news UI scenarios pass on iPhone 17 Pro Max and unfolded Duo, and the final phone news/profile run passes all seven tests. Feed regressions, culture image-license checks, screenshot fixtures, release signing, privacy/entitlement checks and the secret scan pass. Strict TestFlight preflight has no errors or warnings. App Store version 1.0 now selects this build; final production review has not been requested.


October 29, 2026: Release 1.0 (8) is approved and available in WorldNiche Public Beta. App Store Connect readback confirms `VALID`, `APPROVED`, `IN_BETA_TESTING`, exact public-group membership and automatic notification. The existing public link and 100-place limit remain enabled. Profile and the final intro page offer one Continue with Apple entry for both new and returning users. Account, friend and deletion services are unchanged. Fourteen focused scenarios pass on each of iPhone 17 Pro Max and unfolded Duo, including larger text, new/returning profile behavior, optional photos, remembered choices and guest access. The culture smoke test now begins with a cleared local guest history; deterministic source, exhaustion and history checks also pass. The owner completed real Apple account deletion and reviewer-friend testing on build 7, with backend verification and confirmation that Apple authorization was removed. Daily retention is installed and verified. After the owner approved the complete submission overview, build 8 was submitted to App Review on October 29 at 6:28 p.m. Pacific. Apple confirms `WAITING_FOR_REVIEW`. Release remains manual after approval; this does not change public TestFlight availability.
