# Pick up from here

**Source of truth:** [RedaB2/WorldNiche](https://github.com/RedaB2/WorldNiche), branch `main`. No access to the original chat is needed to work on the code. Deploying needs the owner's access to the relevant service.

## World Niche 2.0

**2.0.1 (29)** is in [internal TestFlight](testflight.md) and was submitted to beta review for the public group on December 24, 2026. It includes the star Journal, the [travel replay](travel-replay.md) and photo suggestions for the whole trip. The immutable `v2.0.0` tag identifies build 20. Version 2.0 is live on the [App Store](https://apps.apple.com/app/id6824807927), so Apple accepts no more 2.0 uploads. New builds use **2.0.1** or later. Check the live version with `asc --profile WorldNiche versions list --app 6824807927` before choosing a number.

Sign in with Apple, then log two countries in Passport and rank them in Journal. Use test entries only. Pending edits stay on the device and can sync later. Analytics collection stays off.

The production ledger has all 22 migrations through `20261223230000`. The existing daily retention job covers [Where next?](where-next.md) cache expiry and Passport link expiry. [Friend Passports](travel.md#friend-passports) keep reading history private on all clients. Connected Passports enables country stamps and an exploration total for newly accepted Passport invitations. Existing friends keep their selected stamps. [Public links](passport-sharing.md#separate-rollout) remain disabled pending log redaction and authorization.

After logging a trip, try **Explore → Where next? → Allow**. Picks automatically combine saved travel style, visits and Journal rankings. With an empty Passport, try **Travel style → Personalize → Allow** instead. The globe spins automatically after permission. Changing a ranking updates the next spin quietly. The live [Where next function](where-next.md#before-any-authorized-activation) matches the ranking-aware source. Shared suggestions remain available when personalized picks are unavailable.

### Updating from 1.x

Install over the existing app. If asked, use the same Apple Account. A validated session opens its own workspace. An earlier guest journal requires confirmation on the original device. The bookmark in Explore opens Saved, Notes and Explored. A reading is never counted as a visit.

The 2.0 welcome runs once per account on each device after any guest import decision. It recognizes restored sessions, existing profiles and journal activity, including earlier 2.0 testers. New sign-ins without prior activity set up a profile, with the trips from their [travel replay](travel-replay.md) already in the Journal. A quiz or invitation can interrupt either flow. Finishing or skipping saves the choice. Profile → Settings → Take the tour replays the standard guide.

For an in-place simulator check, start the tagged 1.1.1 Debug build with `-worldniche-social-fixture marketing` on a fresh simulator. Open Journal and check the Brazil note. Install 2.0 over it and launch with `-worldniche-social-fixture resume`, without intro flags. Both builds simulate the same account. Check the welcome shows ten saved countries, review reminders, take the tour and check Passport starts empty. Relaunch with the same arguments and open Explore’s bookmark to verify the note. Real Apple restoration still needs a consenting test account.

## Earlier releases

**1.1 (16) is submitted for automatic release after approval.** Apple returned **Waiting for Review** on November 24 at 8:08 p.m. Pacific. The daily quiz, reminder worker and scheduler are live on the production backend. [Submission record](app-store-readiness.md#november-24-2026-submission) · [Release source](https://github.com/RedaB2/WorldNiche/releases/tag/v1.1.0)

The owner released **1.0.2 (14)** on November 21, 2026 at 11:50 a.m. Pacific after Apple approved it. App Store Connect confirmed **Ready for Distribution** with phased release off. All 174 enabled territories showed available. Apple lists mainland China as ineligible for sale. [WorldNiche on the App Store](https://apps.apple.com/app/id6824807927)

The [v1.0.2 release](https://github.com/RedaB2/WorldNiche/releases/tag/v1.0.2) identifies the archive source at `c6a0f630bb0ee08eddf0ceef0a5273d50aa9106b`. It includes the country readings and radio charts from [PR #15](https://github.com/RedaB2/WorldNiche/pull/15), the onboarding invitation fix from [PR #16](https://github.com/RedaB2/WorldNiche/pull/16) and the version and listing from [PR #17](https://github.com/RedaB2/WorldNiche/pull/17). See the [submission record](app-store-readiness.md), [TestFlight checks](testflight.md) and [version metadata](../metadata/version/1.0.2/en-US.json).

Production includes the invitation metadata RPC. The website uses Vercel runtime configuration for personalized invitation previews and provides a generic fallback. [Deployment guide](deployment.md#personalized-friend-previews)

## Find the right place

| Want to change | Edit |
| --- | --- |
| Globe, onboarding, country screens, profile, journal | `apps/ios/WorldNiche/` |
| Travel replay and first launch | `apps/ios/WorldNiche/Views/Replay/`, [guide](travel-replay.md) |
| Bundled country histories, population figures, initial facts and chart mappings | `apps/ios/WorldNiche/Resources/` |
| Published fact catalog for installed apps | `apps/web/content/v1/historical-facts.json` |
| Landing page, demos, friends animation, public policies | `apps/web/landing-site/` |
| Friend link fallback and Universal Link routing | `apps/web/invite-site/`, `apps/web/invite-hosting/` |
| Accounts, friendship access, journal sync, moderation | `backend/supabase/` |
| App Store screenshots and preview | `marketing/app-store/2.0/manifest.json` |
| App Store title, description, keywords and URLs | `metadata/app-info/`, `metadata/version/` |
| Logo and onboarding portraits | `apps/ios/WorldNiche/Assets.xcassets/`; website copies in `apps/web/landing-site/assets/` |
| Deployments, service IDs and current release | `docs/deployment.md`, `ops/` |

## A normal change

1. Pull `main`, check `AGENTS.md`, and create a branch. Inspect existing changes before editing.
2. Enable the local commit guard with `git config core.hooksPath .githooks` (Python 3 and Gitleaks required). Run `bash scripts/check.sh private` and the relevant suites: `web`, `backend`, `swift`, or `assets`. `all` runs everything on a Mac with Swift 6, Node 24+ and PostgreSQL installed.
3. For native changes, use XcodeBuildMCP to test the affected scenarios on a phone and an unfolded Duo. [Routine CI](deployment.md#native-ci) compiles native changes and runs related Swift tests. Full hosted UI runs are for ready public release PRs or manual checks. An authorized internal TestFlight build can use the tested feature commit before merge.
4. Review the diff for credentials and private data, then commit under the owner's GitHub identity. Open a PR and inspect [GitHub Actions](https://github.com/RedaB2/WorldNiche/actions).
5. Merge passing changes. Website changes publish through Vercel automatically; check `/deployment.json` against the merged commit. Backend and iOS publishing remain separate. Follow the [deployment guide](deployment.md) for the affected service.

## Important behavior

- This branch requires Sign in with Apple. The separate friend profile is optional. See the [native copy and account audit](account-ux-audit.md) before preparing the next release.
- Country overviews and historical facts work offline and link to their sources. Music loads independently. Keep Apple Music and Tuneping radio charts labeled with the provider and listening community they represent.
- Private journal notes and bookmarks never become friend-visible. New accounts start with quiz and postcard sharing off. Existing sharing choices are preserved. New Passport connections share synced country stamps and an exploration count.
- Profile edits are immediate for their owner. Approved versions become visible to friends. Backend quotas and a scheduled worker process the latest eligible revision.
- Friend profile setup remembers the user's automatic-check choice. Do not reintroduce per-upload consent or remove the required privacy choice.
- Account deletion revokes Apple authorization and removes account data. Never test it with a real profile unless its owner explicitly agrees.

## Release handoff

The owner verified the private reviewer invite, five countries and duplicate prevention on TestFlight build 7, then completed Apple account deletion. Backend erasure and removal from Apple settings were confirmed. Build 8 changes the shared account-entry button, with 14 focused scenarios passing on each phone and Duo. Daily retention is installed and verified. Details are in [App Store readiness](app-store-readiness.md).

The private friendship invitation carried over for 2.0 expires **December 25, 2026 at 04:05 UTC**. Its token and reviewer contact information belong in App Store Connect and private release evidence.

The owner monitors `boutayeb.reda@icloud.com` and the private moderation queue. Keep the backend and public support/privacy pages available during review.

## Existing local files

On Reda's Mac, **`/Users/rb/dev/WorldNiche` is the single working repository** for the app, website, backend, App Store builds and GitHub PRs. Open this folder as the Codex project for new chats. Open `apps/ios/WorldNiche.xcodeproj` in Xcode, scheme `WorldNiche`.

The former `WorldNiche-Public` checkout was moved here without changing Git history. The older configured folder and clean `WorldNiche2` clone were verified and preserved as private recovery archives in `.local/archive/`. They are backups, not alternate workspaces. App source, assets and UI tests matched before consolidation; newer repository tests and website deployment code were preserved.

Private local files are `apps/ios/Config/Signing.local.xcconfig`, `apps/ios/WorldNiche/Resources/SocialConfiguration.local.json`, `backend/.env.local`, and `.local/ExportOptions.local.plist`. They are ignored. Signing certificates and private keys stay in the owner's Keychain. The checked-in service template has no service URL or client key and disables Apple sign-in; public invitation, privacy and support URLs remain populated. See [local workspace setup](local-workspace.md).

Private archives, IPAs and signing diagnostics are under `/Users/rb/dev/WorldNiche/outputs/testflight/1.0-8/`. Private reviewer/deletion evidence is under `/Users/rb/dev/WorldNiche/outputs/app-store-1.0/submission-review/`. The `127.0.0.1:8767` submission preview was just a local review page, not website hosting. These private files are not prerequisites for ordinary development.

## Brief for another agent

> Work in /Users/rb/dev/WorldNiche, the RedaB2/WorldNiche repository. Read AGENTS.md, docs/handoff.md and docs/deployment.md. Preserve the submitted v1.0.0 release. Make the requested change on a branch or worktree, run the private-file check, relevant suites and simulator tests, and show the diff and deployment target. Use this same source for App Store builds. Website merges to main publish automatically through Vercel; verify the live commit afterward. Use the service IDs in ops/production.json. Keep secrets and reviewer invitations private. Report separately what is committed, what passed CI and what is actually deployed.

## Private iOS analytics

[Open the synthetic preview, configure owner access and review the release gate](analytics.md). Collection is disabled by default. No PostHog deployment is part of the website or backend pipeline.
