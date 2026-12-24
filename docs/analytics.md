# Private iOS analytics

WorldNiche uses the [PostHog iOS SDK](https://posthog.com/docs/libraries/ios) for opt-in product events and crash capture. The owner dashboard runs on your Mac. It is separate from the website, iOS app, account service and Supabase. There is no analytics reader in any distributed client.

## Open the preview

From the repo root with Python 3.9 or newer, run the following and open the loopback URL it prints.

```sh
python3 tools/analytics/owner.py demo
```

**Synthetic data** is a deterministic 90-day sample. It includes people who return, incomplete journeys, retries, failed syncs and simulated crashes. This mode never reads credentials or contacts PostHog. It is accessible to other processes on the Mac while running and contains no owner data. Stop with Control-C.

[Metric definitions and Passport integration](analytics-metrics.md) · [Crash test and release symbolication](analytics-crashes.md) · [Event contract](../apps/ios/WorldNiche/Models/AnalyticsEvent.swift)

## Connect the owner account

The repository has no PostHog project credentials. There is no release authorization implied by setting up a dashboard.

1. The owner must [sign in or sign up](https://us.posthog.com/login), select the data region, complete verification and personally review any terms. Use a dedicated private WorldNiche organization and iOS project. Stay on the free plan. Stop if asked to enable billing or make a project public.
2. Confirm the owner is the only member. Require MFA, disable domain auto-join, remove pending invites with authorization and keep sharing, exports, public links, service accounts, additional read keys and integrations off. Use a separate, empty project for any later approved synthetic hosted test. Never seed a live project from this tool.
3. Record the organization UUID and project number from organization and project settings. Check the host matches the region. Choose UTC for comparable reports. Review the provider checks below before ingesting anything.
4. Create an expiring [personal API key](https://posthog.com/docs/api/personal-api-keys) restricted to this dedicated organization. Leave the per-project restriction empty because the owner check also needs to inspect organization membership. Use only `user:read`, `organization_member:read`, `project:read` and `endpoint:read`. For provisioning only, add `endpoint:write`. Enter it at the hidden terminal prompt. Never paste it into code, shell arguments, chat, app settings or a browser page.
5. Substitute the two identifiers locally and select `us` or `eu`. Run `provision` once. It checks the owner, creates the [private SQL endpoint](https://posthog.com/docs/endpoints) if absent, and reads back its query. Reruns verify the same definition without overwriting an existing endpoint. An unexpected definition fails closed.

```sh
python3 tools/analytics/owner.py provision --region us --organization "$ORG_UUID" --project "$PROJECT_ID"
```

6. Revoke the provisioning key. Use the read-only scopes above for the normal launcher. Bookmarking the local tab will not grant access.

```sh
python3 tools/analytics/owner.py open --region us --organization "$ORG_UUID" --project "$PROJECT_ID"
```

The launcher opens a new browser tab using a private temporary file and a one-use ticket valid for 60 seconds. The server binds only to 127.0.0.1 on a random port. The browser exchanges the ticket for a one-hour in-memory bearer. Use **Refresh** in the dashboard. Reloading the page discards the bearer. Close the tab and stop the launcher to end the session. Anyone with access to the unlocked tab can see its current contents. Use a private Mac login and a trusted browser profile.

If a connected owner has already provisioned `worldniche_ios_v1`, skip the write scope and provisioning step. The Mac launcher still needs its own read-only authorization. A project ingestion token cannot open the dashboard. The endpoint runs on demand, without a materialization schedule. Refresh uses PostHog's `force` mode. The `direct` mode requires a materialized endpoint.

The production endpoint selects only `wn_environment = 'production'` and `wn_schema = '1'`. Apply both filters to every production insight. An explicitly authorized simulator check in an empty pre-release project must use a separate QA environment such as `qa_ios`, a reserved build and synthetic identities. Limit its charts to that environment and build. Unfiltered PostHog views can include these test events. Never send a simulator fixture to a project already receiving real users.

Every live refresh verifies the key holder against the sole organization owner, checks for additional access and verifies the project and saved query. The server rejects cross-origin requests, unexpected hosts and expired credentials. It accepts no SQL from the browser. It requests ordered pages from the verified endpoint version, discards unsupported fields and replaces event, actor and session UUIDs with per-refresh aliases. It never writes a live snapshot to disk. Query, permission and size failures never substitute sample data. A refresh over 250,000 rows fails explicitly. For higher volumes use the private PostHog console and plan server-side aggregation. Offset paging can shift slightly during late arrivals. Refresh after ingestion settles before reporting totals.

## What a configured build sends

Collection is off until an approved build is configured **and** the user opts in. While setting up a first profile or in **Profile → Settings → Usage & diagnostics**, the person can review what is sent and change the switch. Declining leaves every other feature available. Profile moderation, reminder and friend-sharing choices give no analytics permission.

- The typed allowlist covers selected screens, actions and results. There is no generic tap logger. Events include UTC timing, a random pseudonym and session, signed-in status, app version and build, iOS version, device class, event order, schema and environment. The device model is reduced locally to phone, tablet or Duo.
- No account identifiers, email, Apple IDs, journal contents, countries, search text, answers, media, invitation URLs, prompts, location, ad identifiers or screen recordings. Error reports contain fixed categories. Fatal reports also have sanitized machine stack and image data. See the [crash guide](analytics-crashes.md) for transient local reports, loss modes and purge behavior.
- A new pseudonym starts only after a validated account opts in. A local workspace digest binds that choice to the same account and never enters the event. Restoring private data offline requires the same match. Guest journals carry no consent and importing old entries records no historical activity. A background location wake starts no analytics session. There is no identity alias or profile merge. A return within 30 minutes reuses the session, including across process restarts and UTC midnight. The SDK keeps a bounded retry queue. Signing out, switching accounts, clearing the device, deleting the account or opting out revokes sharing, drops pending reports and forgets the local analytics identity. Already delivered or in-flight data cannot be recalled by that switch. Account deletion has no provider account-ID mapping. Provider-side erasure and retention need a separate reviewed policy.
- The fixed ingestion host receives network metadata such as the source IP during transport. GeoIP enrichment is disabled on the event. Confirm discard-IP settings in PostHog. Do not enable autocapture, replay, exception breadcrumbs, surveys, flags, person profiles, reverse ETL or data exports. Check the provider's actual data residency, retention and deletion settings for events, issues, processing logs and symbols. Select the shortest suitable window, aiming for at most 90 days for events. The dashboard window is not a deletion policy. If that policy cannot be met on the available plan, keep collection disabled pending owner review.

## Release gate

The currently published policies and App Store answers predate this integration. Leave the public website and production unchanged until separately approved.

1. Review the new SDK, provider terms and subprocessors, opt-in language, privacy policy, data access and deletion, retention and cost ceilings. Update the public privacy and support disclosures before enabling analytics. Review [App Store privacy details](https://developer.apple.com/app-store/app-privacy-details/) including identifiers, product interaction, other usage data, crash and other diagnostic data used for analytics. Check the merged Xcode privacy report for app and SDK manifests and required-reason APIs. Review linkage conservatively. Verify no cross-app tracking or advertising.
2. Only for a separately approved release, put the following entries in ignored `apps/ios/Config/Analytics.local.xcconfig`. The token is the project's public capture-only token. Never include a personal, service account or symbol-upload credential. Do not use a variable that follows the build number automatically.

   ```xcconfig
   WN_ANALYTICS_PROJECT_TOKEN = <public ingestion token>
   WN_ANALYTICS_REGION = us
   WN_ANALYTICS_APPROVED_BUILD = <one approved numeric build>
   ```

3. Inspect the archive privately. The configuration file itself must be absent from resources. Only the three public settings belong in the Release plist. Debug and simulator builds reject remote collection, even with populated settings. Do not install a production-configured Release on a developer device. TestFlight and App Store distributions of the same binary share its settings. Keep test and production builds, tokens and projects separate.
4. Before a real rollout, use an authorized isolated project and synthetic device build to verify opt-in, offline relaunch, identity changes, payload, opt-out and hosted crash symbols. Compare the private QA charts with the provider's event list. Confirm the production charts and Mac dashboard exclude QA activity and that live refresh fails after disabling the owner key. Obtain explicit owner approval before release. To stop collection in the next build, remove the settings. For installed builds disable ingestion for the project in PostHog as an authorized incident response.

## Verification

`bash scripts/check.sh analytics` runs Python authorization and provider contract tests and Node dashboard tests. `bash scripts/check.sh swift` runs typed consent, schema, session and feature checks. To regenerate the server allowlist after reviewing a taxonomy change, run `bash apps/ios/Scripts/test_analytics.sh --schema > tools/analytics/schema.json`. The isolated [native crash test](analytics-crashes.md) is opt-in and separate from CI. Run `AnalyticsUITests` on a phone and an unfolded Duo with the inner display selected. CI uses only synthetic data.
