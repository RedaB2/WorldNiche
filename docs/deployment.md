# Where WorldNiche lives

**Merge to `main` to publish the website.** Vercel runs the website checks, builds that commit and updates `worldniche.app` automatically. No chat, local Mac or deployment key in GitHub is required.

| Part | Host or account | Source |
| --- | --- | --- |
| Domain and DNS | Squarespace, `worldniche.app` | Provider settings; leave email records intact |
| Website, demos, invite pages, Apple association file | Vercel project `worldniche`, team `redab2s-projects` | `apps/web/` |
| Auth, PostgreSQL, private photos, Edge Functions | Supabase project `tgsjbjcihobumeirmzgm` | `backend/supabase/` |
| Profile moderation | OpenAI, called only by Supabase | `backend/supabase/functions/moderate-profile/` |
| Sign in with Apple and distribution | Apple team `AD6Q827Z79`, bundle `io.worldniche.app` | `apps/ios/` and App Store Connect |
| Email delivery retained from early beta | Resend SMTP, `mail.worldniche.app` | Supabase SMTP settings; current app uses Apple sign-in only |

Public identifiers are in [`ops/production.json`](../ops/production.json). They are not credentials. The Vercel project is in the owner's existing Hobby account. Squarespace still owns the domain and DNS; the apex A record points to `216.198.79.1`. The backend and iOS signing configuration are separate.

## The website pipeline

```mermaid
flowchart LR
  A[Branch and pull request] --> B[GitHub checks and Vercel preview]
  B --> C[Merge to main]
  C --> D[Vercel website tests and build]
  D --> E[Automatic production deployment]
  E --> F[worldniche.app]
  C --> G[Separate backend and iOS release processes]
```

The Vercel GitHub integration watches `RedaB2/WorldNiche`, with `main` as the production branch and `apps/web` as the root directory. [`apps/web/vercel.json`](../apps/web/vercel.json) owns the build command: `npm test && npm run build:vercel`. It checks the website behavior, exact public asset bytes, routing and headers, the production Apple association file, and invitation/error responses before publishing. A failed build leaves the previous production deployment serving visitors.

GitHub's [`Checks`](../.github/workflows/ci.yml) independently runs the website/package tests, listing checksums, secret scanning, backend security/database suites and native tests. Vercel's website checks are its publication gate; unrelated iOS simulator jobs are not part of the Vercel build.

After Vercel reports success for the current `main` commit, [`Check live website`](../.github/workflows/website-live.yml) verifies the public domain and its serving commit. Preview and superseded commits are skipped. This check can also be run manually from GitHub Actions. A failed live check reports a problem; it does not automatically roll back production.

The generated `.vercel/output` uses Vercel's Build Output API. Pages, images and videos are CDN files. A small Node function handles invitations, unsupported methods and unknown URLs using the existing handler. Its invitation metadata lookup reads only an approved display name and never redeems invites. The build gets the public Apple team/bundle IDs from `ops/production.json`.

### Publishing historical fact corrections

Edit the [website fact catalog](../apps/web/content/v1/historical-facts.json) and increment its integer `revision`. Keep the same fact ID when correcting its text or citation. Give a different story a new country-prefixed ID. Each of the 195 countries has an ordered list of up to five sourced facts. An empty list withdraws every fact for that country. The native bundle supplies an offline copy, so a routine editorial update needs only the website file.

Run `bash scripts/check.sh web` and `npm --prefix apps/web run build:vercel`. The website suite checks all destination codes, IDs, text, source links and response size against the app’s version 1 format. GitHub compares the proposed revision to the target commit. The production build also compares it to the currently published revision before packaging the file. If a correction needs reversing, publish the restored content with a higher revision so devices that downloaded the correction can apply the reversal.

Once a reviewed change reaches `main`, Vercel serves the canonical JSON at [the historical facts endpoint](https://worldniche.app/content/v1/historical-facts.json). The live website check compares its response bytes to the merged catalog. Future iOS releases can refresh their bundled offline copy from the validated website file.

### Personalized friend previews

The Add a friend change requires migration `202611010009_invitation_link_metadata.sql` and these Vercel runtime environment variables:

- `WORLDNICHE_INVITE_SERVICE_URL`: the project's HTTPS Supabase URL.
- `WORLDNICHE_INVITE_PUBLIC_KEY`: a publishable key or legacy anon key. Secret and service-role keys are rejected.

Apply the migration through the explicit backend deployment process below, then configure the variables for the intended Vercel environment and deploy the website commit. This is a prerequisite for personalized website previews, not an automatic consequence of opening the PR. Until configured, the website still serves a usable generic friend invitation; the new app supplies its personalized share-sheet title locally. CI uses injected synthetic responses and no hosted account data.

The RPC allows holders of a valid, unexpired invitation token to read only its owner's approved display name. It returns no name for revoked links, deleted or restricted accounts, or an unapproved first name. Pending edits, photos, account IDs, email, exploration and journals are not included. Responses are not cached by the website, and preview requests never consume the invitation or the owner's invitation quotas. Messaging apps may keep their own cached previews. The existing invitation URL and Apple association rules stay compatible with released app versions.

## Make a website change

1. Create a branch and edit `apps/web/landing-site`, `apps/web/invite-site` or the shared hosting code.
2. Run `bash scripts/check.sh web` and `npm --prefix apps/web run build:vercel`. Open a PR and inspect its checks and Vercel preview.
3. Merge to `main`. Vercel publishes the checked website automatically. There is no separate publish button to press.
4. Check the production deployment in [Vercel](https://vercel.com/redab2s-projects/worldniche). Its source commit should match GitHub. The public `/deployment.json` endpoint identifies the serving commit.
5. For a live verification, run:

   ```sh
   node apps/web/invite-hosting/scripts/check-live.mjs https://worldniche.app <full-commit-sha>
   ```

   This verifies all public policy pages, the historical fact catalog, direct JSON AASA responses, both demo videos' byte ranges, invitation/error behavior and commit provenance. Its invitation token is synthetic and never connects accounts. Apple/iMessage testing is still needed if the association rules change.

Project settings: framework `Other`, Node `24.x`, root `apps/web`, include source outside the root directory so `ops/production.json` is available. Keep build settings in `vercel.json`; do not add production API secrets or enable analytics as part of deployment maintenance. Existing preview access controls can remain in place while the production domain stays public.

Rollback uses Vercel's previous successful production deployment. Also revert the bad commit in GitHub so the next merge preserves the correction. No DNS edits are needed for routine deployments or Vercel rollbacks.

## Previous hosting

Before October 30, 2026, the website ran on Sites project `appgprj_6ad5354a0da481919ffcd3a148d379bf`, using Cloudflare Workers. Version 16 and the `v1.0.0` release record remain historical snapshots. The `sitesProjectID` field and `scripts/prepare_site.py` remain for archival packaging; they are not the production deployment path.

The former apex A records were `162.159.143.30` and `172.66.3.26`. Do not restore them unless intentionally rolling back the hosting migration. Email and domain verification records were preserved. All source now lives in the single `/Users/rb/dev/WorldNiche` checkout.

## Native CI

For a feature, fix or internal TestFlight build, test the affected UI on a phone and an unfolded Duo during development. [Checks](../.github/workflows/ci.yml) compiles the app and UI test target together and runs the selected Swift logic suites in parallel with compilation. GitHub skips simulator setup and execution on these PRs and on pushes to `main`. Every run keeps the secret scan, private file checks, website and listing validation, and isolated backend security and database tests. The selection summary lists the planned native checks.

| Change or event | Native checks on GitHub |
| --- | --- |
| Documentation, listing, website content, backend tests and isolated server tools | No Mac. Universal Links, the fact format and APNs payloads have explicit native checks. |
| Standalone Swift test source | Owning Swift suites only. |
| Mapped logic, views, assets or UI test source | Compile with `build-for-testing` and run any related Swift suites. |
| Auth, session, destructive operations, schema, shared navigation, CI, unknown dependencies, unverifiable history or merge queue | Compile and run all Swift suites. |
| Internal TestFlight PR such as `release/2.0-internal-21` | Same rules as a feature PR. Use `release/<version>-internal-<build>` with a numeric version and build, or keep the feature branch. |
| Ready PR from any other `release/` branch, or **Actions → Checks → Run workflow** on any ref | Compile, run all Swift suites and run every hosted UI test, including Allow and Deny on separate fresh phones. |

Draft updates compare all pushed commits against the previous verified head. **Draft feedback** cannot satisfy **Required checks**. Marking ready runs the cumulative PR checks, including parent changes for a stack. A main push checks all commits in that push. Title and body edits report **PR details** separately and leave code checks intact.

For branch protection, require only **Required checks**. The final job verifies all six job outcomes, including the UI matrix. It checks intentional skips, compilation and the exact selected test results. Missing, failed, cancelled or unexpectedly skipped checks cannot pass. Manual runs report **Full UI checks** separately so a push to the same ref cannot cancel them or reuse their result.

### Full UI runs

For wider regression testing, run [Checks](https://github.com/RedaB2/WorldNiche/actions/workflows/ci.yml) on the intended ref. For public release candidates, use a ready `release/` PR or verify the manual full run on the candidate commit. CI never signs the app or sends it to Apple.

The `xcode-27` runner uses Xcode 27.2. The build job gets 20 minutes and compiles once. Only full runs upload the unsigned test products. Up to five Macs download the same build and run `test-without-building` with its `.xctestrun` file. Each job has 120 minutes and uses disposable iPhone 17 Pro Max simulators with iOS 27.2 build 24B8117. The permission test runs Allow and Deny on separate fresh phones in the same job.

The runner starts each disposable phone with `simctl bootstatus -b` and unloads `com.apple.PosterBoard` inside that simulator. Each of these two commands gets up to five minutes because a [cold Mac](https://github.com/RedaB2/WorldNiche/actions/runs/51919124750/job/160524057629) took 160 seconds to connect to CoreSimulator. Generating lock screen wallpaper previews coincided with [delayed app exit notifications](https://github.com/RedaB2/WorldNiche/actions/runs/51913236390/job/160505011899) that timed out in XCTest. The job summary reports how long unloading took or warns if it failed. A warning still runs the full test selection. Check `posterboard.log` for command errors when updating the iOS runtime.

[UI scheduling](../scripts/ci_shards.py) reserves one Mac for the first-launch permission test. Each response gets its own XCTest session and a fresh simulator. Before launching the app, the test waits up to 12 minutes for the runner’s notification settings to respond. The other jobs can run throughout that wait.

The remaining four Macs split the other tests, assigning the longest tests first to the least busy job. The [timing estimates](../scripts/ci_ui_seconds.json) are rounded seconds from [the 109-test run](https://github.com/RedaB2/WorldNiche/actions/runs/51699056686). Refresh them from successful Allow logs when the groups become uneven. New tests use the median. The inventory selects tests independently of timings.

Each job reports its exact test IDs. The gate rejects missing or mismatched groups and checks their combined results against the original selection. Test data is synthetic. GitHub retains the shared build, logs, summaries and result bundles for seven days. Only the known XCTest bootstrap stall before the first test can trigger one retry on a fresh phone. Assertions, hangs after test start, missing results and unexpected IDs fail the job.

Run `bash scripts/check.sh private` for routing, inventory, gate and retry regression tests. Review the [event comparison](../scripts/ci_changes.py) and [input rules](../scripts/ci_plan.py) when adding dependencies. Assign each UI method to hosted or local coverage in the [inventory](../scripts/ci_inventory.py). Keep the Swift inventory aligned with `scripts/check.sh swift`.

## Deploy the backend

Use the Supabase dashboard or an authenticated Supabase CLI for the project above. Verify the selected project before any write. Add a new migration for a database change; do not rewrite applied migrations. Run `bash scripts/check.sh backend` first. The test runner creates an isolated local PostgreSQL cluster and does not accept a production URL.

Link the CLI to the project, inspect remote migration history, then review `supabase db push --dry-run` before applying. Some original migrations were applied through the dashboard, so reconcile the ledger against the actual schema before the first CLI push. Never blindly replay the entire migration directory on production.

The November 24 production rollout compared the live schema and grants against the historical migrations, recorded the seven matching versions as applied, then installed the invitation metadata and two quiz migrations. The December rollout added the [eight travel and discovery migrations](travel.md#local-setup). A production dry run after `20261213000100` found no pending migrations. The 18-version ledger includes the staged, closed-by-default Passport links migration. Never replay an older copy from a feature branch. Verify the ledger and deployed grants before each rollout.

**Friend Passports** followed the 15 migrations through `20261212000100_private_account.sql`, including the review and export corrections. The `20261212000200_friend_passports.sql` migration removes friend access to readings for older clients too. Existing friendships start with zero shared visits. No storage, worker or Edge Function changes are needed.

Verify `supports_private_reading`, the empty legacy friend projection, selected fields, revocation and cross-account isolation before distributing a client. Older services can still show previously shared readings to older apps until migration or opt-out. This client ignores those fields, holds new reading dates locally and disables new quiz and postcard opt-ins on an incompatible service. Keep the migration in place if reverting the app. Recheck public privacy disclosures before release. See [Friend Passports](travel.md#friend-passports).

**Connected Passports** require `20261213173042_connected_passports.sql` after the 18-version baseline. Verify the dry run shows only this migration when deploying from that baseline. Install before distributing a client that calls `create_passport_invite` and `connect_friend`. Check that a fresh invitation opened in the foreground connects eligible signed-in profiles exactly once. A website preview, stored URL or ordinary app resume must never connect accounts. Older clients and existing relationships retain individual grants. Public Passport links remain disabled. No scheduler or Edge Function change is needed.

In the disposable database, verify single-use redemption, older clients, concurrent redemption and removal with `bash scripts/check.sh backend`. After deployment, check role grants and the owner-only reading policy. Use consenting test accounts to verify the two maps and removal before public release.

**Where next and Passport links** extend the account export in order. [Where next](where-next.md) uses an authenticated Edge Function and a dedicated provider key. For the Spin cost controls, apply `20261214032533_where_next_spend_guards.sql` after connected Passports, then deploy `where-next`. Check the [limits, compatibility and rollback steps](where-next.md#before-any-authorized-activation). [Passport link activation](passport-sharing.md#separate-rollout) is separate from applying the schema. The existing `worldniche-retention` job was updated in place for both features.

**Profile stamps** use `20261217204600_profile_stamps.sql` after the 20-version baseline. Before an authorized rollout, run `bash scripts/check.sh backend` and confirm the dry run contains only the expected pending migration. Check owner-only reads and writes, export and deletion, and confirm only active connected Passports get the ordered subset of already shared countries. The old client ignores the optional field. The new client keeps choices on this device if the RPCs are absent. No storage, worker, public link or Edge Function changes are required.

**Country stars** use `20261223230000_country_stars.sql` after profile stamps. Before an authorized rollout, run `bash scripts/check.sh backend` and confirm the dry run contains only the expected pending migration. `rate_country` stores one rating per traveler and country and requires a synced visit that carries the same stars. `country_ratings` returns an average only when at least three travelers rated a country. Ratings already saved on private visits are not published. Installed 2.0 apps keep the same review responses, and their review stars count toward the average. The new app keeps stars on the device and retries if the RPCs are absent. No storage, worker or Edge Function changes are required.

Deploy functions from `backend/` with `supabase functions deploy delete-account` or `supabase functions deploy moderate-profile`. Both have gateway JWT verification disabled in `config.toml`; their handlers verify the caller themselves. Keep that authentication intact. Local `[auth]` defaults and legacy email templates are not an authoritative snapshot of hosted Auth settings; do not push project-wide Auth configuration as part of a function deploy.

Schedules are separate operational SQL, not ordinary migrations:

| Job | Schedule (UTC) | Definition |
| --- | --- | --- |
| `worldniche-profile-checks` | Every minute | `backend/supabase/configure_profile_checks.sql` |
| `worldniche-profile-check-retention` | 03:17 daily | Same file |
| `worldniche-retention` | 03:17 daily | `backend/supabase/maintenance.sql` |

They were installed and verified before submission. Inspect jobs and recent executions before changing them; do not create duplicates. General retention preserves accounts, journals, active invitations and unresolved reports. Never run `backend/tests/bootstrap.sql` or other fixtures against the hosted database.

## Daily country quiz and Apple push reminders

The first edition assigns 195 shuffled capital questions, one per catalog country, to consecutive UTC dates from November 24, 2026 through June 6, 2027. Signed-in attempts are accepted online once per account and date. Any answer maintains the streak, and a correct answer adds one weekly point. Leaderboards use approved profile names and existing friend, block, moderation and exploration-sharing rules.

Extend the calendar with new capital clues, such as a country’s former capital, in a new migration with fresh IDs, prompts and dates. Shuffle new questions and their four country choices once before assigning dates. Append the identical rows to the native daily-quiz.json offline edition. The database prevents reusing IDs, dates and prompt text. CI compares every installed row against the native bundle. A weekly GitHub check flags the first missing question in the next 45 UTC days. Old clients can fetch a newly scheduled day from the today_quiz RPC after their bundled edition ends. When no question is published the app shows an unavailable state and the server skips reminders.

For an authorized backend rollout:

1. Apply the daily_country_quiz and quiz_reminders migrations using the backend deployment process above. Verify today_quiz returns the expected UTC day. The RPC also supports anonymous reads by older clients. The new native gate requires an account.
2. Enable Push Notifications for the existing app identifier in Apple Developer and regenerate the app’s signing profiles for the push entitlement. Debug builds target the sandbox and release builds target production. Check the signed archive’s aps-environment before uploading.
3. Set APNS_TOPIC to the bundle identifier for this environment. Configure the Edge secrets APNS_TEAM_ID, APNS_KEY_ID, APNS_PRIVATE_KEY and QUIZ_WORKER_SECRET. Supply an APNs signing key authorized for the app and intended environment. Use separate sandbox credentials with APNS_SANDBOX_KEY_ID and APNS_SANDBOX_PRIVATE_KEY when the Apple key is environment-scoped. The worker secret must contain at least 32 random characters. Keep the key material in secret storage.
4. Deploy the quiz-reminders Edge Function. Enable pg_cron, pg_net and Vault. Put its project HTTPS endpoint in Vault as quiz_worker_url and the matching worker secret as quiz_worker_secret. Run backend/supabase/configure_quiz_reminders.sql once for that environment. The named cron job can be updated by rerunning the file. Verify its HTTP responses without logging tokens or credentials.
5. On an authorized sandbox device and then a TestFlight device with no saved reminder choice, answer the daily quiz, close the country detail, choose **Remind me** and allow notifications. Verify the reminder is on in Profile → Settings, an alert opens the quiz in Explore and completing the quiz suppresses that evening’s reminder. Turn the reminder off and verify the registration is removed and the choice survives a relaunch. CI exercises signing, sandbox and production routing, expiry, retries and cancellation with synthetic inputs.

The worker claims unfinished quizzes around 7 p.m. in the device’s last reported time zone. The delivery lease, daily receipt, APNs collapse ID and UTC expiration bound retries and stale alerts. Apple controls final presentation. Disable the named cron job to pause dispatch.

## Build and distribute iOS

Open `/Users/rb/dev/WorldNiche/apps/ios/WorldNiche.xcodeproj`, scheme `WorldNiche`, directly from this repo. Editing, signing and release builds use this same checkout. The checked-in configuration stops at the account screen with public links available. Synthetic simulator fixtures provide isolated test accounts. Before releasing this branch, verify the [ordered backend migrations](travel.md#local-setup) and [review access and disclosures](account-ux-audit.md#before-release).

For a configured build, put the owner's app configuration in ignored `apps/ios/WorldNiche/Resources/SocialConfiguration.local.json` and signing overrides in ignored `apps/ios/Config/Signing.local.xcconfig`. The loader prefers the local JSON. Use the Supabase **publishable/anon client key**, never a service-role key or an OpenAI key. Set the production service URL and `appleSignInEnabled: true`. Use the existing resource JSON as the field template. Keep its tracked service URL and client key blank, with Apple sign-in disabled.

Run the Swift suites and affected UI suites on phone and Duo, then live discovery, real Apple sign-in, friend access and account deletion checks when those paths change. Live Apple authorization and deletion require the owner's consent and a disposable account. Inspect the final bundle, privacy manifest, entitlements, source credits and release configuration with `apps/ios/Scripts/check_release_readiness.py` plus the release checklist.

For an authorized internal TestFlight build, you can archive the tested feature commit before merging. Use the same checkout, record the source commit and build number, and verify the affected phone and unfolded Duo scenarios. A full hosted UI run is optional for internal builds. Apple processing and distribution remain separate from GitHub checks.

Archive/export using the owner's Apple Distribution certificate and WorldNiche App Store profile. The owner's export settings are in ignored `.local/ExportOptions.local.plist`; they export a local IPA rather than uploading automatically. Put archives, IPAs and validation evidence in `outputs/`. Upload via App Store Connect only for an authorized release, wait for processing and verify the exact build and intended TestFlight group. New uploads need a new build number in `apps/ios/Config/Shared.xcconfig`. Credentials and configured IPAs remain private. GitHub does not currently hold signing or App Store upload credentials, so iOS distribution is an operator-run release step.

Listing source lives in `metadata/app-info/` and `metadata/version/`. The frozen submitted listing beside the 1.0 media is a readback snapshot. Use the current App Store metadata sync tools to validate and review a future metadata diff before applying it.

Version **1.1 (16)** was submitted November 24, 2026 with automatic release after approval. Check the submission and attached build with these commands.

```sh
asc --profile WorldNiche submit status --id 5f12c066-7b50-4b9d-9d9e-37049029d4ea
asc --profile WorldNiche versions view --version-id 4dbad769-db86-4262-9bdb-474fcc4fe7fc --include-build
```

The replacement Mac uses the `WorldNiche` ASC keychain profile with the `WorldNiche Push App Store November 2026` distribution profile for quiz releases. The signing private key was generated in the owner's login keychain. Open the existing checkout and use its ignored export options. Verify the app, bundle and team IDs before distribution.

## Credential locations

| Credential | Where it belongs |
| --- | --- |
| `OPENAI_API_KEY` | Supabase Edge secrets for moderation only |
| `WHERE_NEXT_OPENAI_KEY` | Separate Supabase Edge secret for Where next Responses access |
| `WORLDNICHE_MODERATION_WORKER_SECRET` | Supabase Edge secrets and Vault entry `worldniche_moderation_worker_secret` |
| Worker URL | Vault entry `worldniche_moderation_url` |
| `APPLE_CLIENT_ID`, `APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_PRIVATE_KEY` | Supabase Edge secrets for Apple revocation |
| Supabase service-role credentials | Backend secret store only; platform supplies Edge runtime values |
| Resend restricted SMTP key | Supabase Auth SMTP password |
| Apple distribution certificate/private key and ASC API key | Owner's Keychain/private credential storage |
| App client config | Ignored `SocialConfiguration.local.json`; only public client access |

On the existing Mac, an operator-only OpenAI copy is in `/Users/rb/dev/WorldNiche/backend/.env.local`. Do not source or print it just to inspect the project. Cloud moderation does not depend on this Mac staying on. New agents can work on code and CI without these secrets; production operations require authenticated service access. Private files, local archives and generated build products are ignored and checked by the [repository safeguards](local-workspace.md).

## Release tags

`v1.0.0` identifies the first submitted app, **1.0 (8)**, plus its website/backend source, media and handoff docs. It is not an App Store approval announcement. Release notes must retain that distinction. Future tags are immutable; use a new version for a new release. Keep public release artifacts limited to source and public marketing media, never signed configured binaries or private review evidence.

`v1.0.1` identifies the source for **1.0.1 (13)** and its submission documentation. The owner authorized automatic App Store release after approval. The tag does not mean Apple has approved the update. See [current submission status](app-store-readiness.md).

`v1.0.2` identifies the source used for **1.0.2 (14)**. [GitHub release](https://github.com/RedaB2/WorldNiche/releases/tag/v1.0.2)

`v1.1.0` identifies the submission source for **1.1 (16)** and its updated store listing and media. [GitHub release](https://github.com/RedaB2/WorldNiche/releases/tag/v1.1.0)
