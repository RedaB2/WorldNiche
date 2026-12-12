# Travel journal and Passport

This branch adds native travel features and four database migrations. The submitted app and hosted services remain unchanged. See [deployment](deployment.md) for the existing release process.

## Local setup

The checked-in app configuration runs in guest mode. Xcode 27 builds the app from `apps/ios/WorldNiche.xcodeproj`. Use the WorldNiche scheme. No signing keys, live login or AI credentials are needed for synthetic tests.

The local PostgreSQL harness applies the existing ten migrations through `20261125011621_quiz_reminders.sql`, then these files in order from [backend/supabase/migrations](../backend/supabase/migrations).

| Migration | Adds |
| --- | --- |
| `20261211000100_travel_visits.sql` | Owner-only visits, revisioned sync, private country rankings and export |
| `20261211000200_travel_reviews.sql` | Country reviews, recommendation signals, reporting and a human moderation queue |
| `20261211000300_travel_photos.sql` | Private photo storage, transfer and deletion |
| `20261211000400_friend_postcards.sql` | Individual, revocable postcards between friends |

Run these checks from the repository root. The backend suite creates a disposable local database. Never run its bootstrap or fixtures against a hosted project.

```sh
bash scripts/check.sh private
bash scripts/check.sh swift
bash scripts/check.sh backend
```

## What counts

Reading, bookmarks, country notes and shared exploration keep their existing meaning. Travel comes from **Log visit** or countries you explicitly confirm in **Find visits in Photos**. Use **Log visit** for each return trip. Passport groups visits into country stamps and counts only dated entries in each year. A duration contributes only when entered. Changing the country of a saved visit requires logging a new visit and removing the old one.

**Find visits in Photos** skips countries already in the active journal. Confirmation rechecks the account and current visits, then saves at most one visit per new country in a single local write. Signed-in users need a complete journal before confirming. A completed sync, even of an empty journal, stays valid offline across launches. A partial restore must finish first.

Each guest or account has a separate protected local log. Signing in leaves guest data on the device. Saves commit the visit and pending change together before the editor closes. The service checks the live session and expected owner on each request. A network failure with pending edits schedules retries after 3, 15 and 60 seconds. Another save, opening Journal, returning to the app or tapping **Refresh** starts a new attempt. A fresh signed-in installation restores acknowledged changes in pages. Guest visits, unsynced changes, conflict drafts and suggestion preferences cannot be restored from the server.

**Journal → Rank countries** shows the last saved order for the active account once the local session and Apple authorization checks finish. Edits update the cache and queue together. A profile or friend request cannot block the travel refresh. Pull down on the ranking, timeline or Passport to refresh. Only a completed journal response and local write show **Synced privately**. Photo transfers have separate progress.

The existing `sync_travel_visits` RPC reads and writes one private `wn_private.travel_rankings` row per account. Ranking revisions can change without a new visit. Repeated trips keep one spot until the last matching visit is deleted. If two devices reorder offline, compare both orders before choosing which to keep. Guest rankings stay local and separate after sign-in.

Concurrent edits retain a private draft under **Journal → Compare edits**. A deleted visit leaves a marker without the country or trip details. A stale edit cannot bring it back. If another device deletes a visit while this device has pending photo additions, those photos stay in the private conflict until you recover or discard them. Only an explicit **Save as new visit** creates a replacement. Deleting a visit also removes its linked review, photos and friend postcards when the deletion syncs. Signing out retains the local workspace for the same account. Clearing device data or completing account deletion removes all local workspaces.

## Privacy and sharing

- **Find visits in Photos** is optional. Allow limited or full library access, or skip it. The search matches existing photo coordinates to bundled country shapes and suggests years from available photo dates on the device. It never requests the device’s location or image contents. Scan results stay in memory. The app saves only the countries and optional years you confirm as ordinary private visits. It never attaches or uploads images from a scan.
- **Photos** supports eight private images per visit. The profile and journal photo pickers work independently of library permission. The app re-encodes selected journal images without source metadata, up to 1,600 pixels and 768 KiB per JPEG. The originals stay in Photos. Photo transfer has a separate progress state. Account JSON exports exclude album image bytes.
- **Share totals** previews the period and counts. **Make a postcard** renders a single image with the selected country, up to three chosen photos, an optional date and a new greeting. Sharing outside the app creates copies the app cannot revoke.
- **Share with friends** requires the sender’s sharing preference and a selected friend. The recipient sees the country and any explicitly selected year or highlights. Revoke from **Journal → Postcards → Sent**. Opting out, blocking, ending the friendship or a community restriction revokes access. Restoring the friendship or account does not restore previous postcards.
- **Reviews** are self-reported. One synced visit supports one review per account and country. Publishing is a separate action, independent of exploration sharing. Signed-in readers see the selected trip details without a profile name or photo. Free text requires human approval on each revision. See [moderation](moderation.md#travel-reviews-on-the-travel-branch).
- **Where next?** starts with rotating ideas. Opting in uses device-local preferences, private rankings, trip highlights, ratings and feedback. Budget signals require at least three recent cost reports and a two-thirds majority to influence order. They describe traveler impressions. On supported devices Apple Intelligence can choose a sourced story from the shortlist. The local list works offline. Notes, cities, exact dates and photos stay out of recommendation inputs.

## QA and rollout limits

Run `WorldNicheUITests/TravelUITests` with the existing regression suites on a phone and an unfolded Duo. Inspect the empty guest log, repeat visits, rankings, photo and share previews, yearly Passport, recommendations and review controls. Synthetic Swift tests exercise lost acknowledgements, offline changes, account expiry, account switching and reinstall. Database tests independently check grants, moderation, privacy, pagination and deletion cascades.

The disposable PostgreSQL race test uses separate sessions for two clients and another account. The Swift travel checks cover pending writes, concurrent reorders, lost acknowledgements and account changes. `RankingSyncUITests` separately verifies the native UI against intercepted transport, including a slow refresh and a clean workspace.

Use synthetic photo records to check limited access, full access, denial and cancellation. Verify that changing accounts or photo access invalidates the old selection. Confirm a country with no year, retry, and check that a single private visit appears without attachments. Verify that both photo pickers still work when library access is denied.

Simulator fixtures use intercepted responses. They do not exercise hosted Auth, a real Apple account, device model availability or production operations. Before an authorized rollout, review privacy disclosures, plan review queue coverage and assess photo storage capacity. The updated retention schedule in `backend/supabase/maintenance.sql` is a separate operational change. No new Edge Function or paid AI service is required.

## Arrival reminders

Turn on **Profile → Settings → Arrival reminders** separately from daily quiz reminders. Opening Settings for the first time leaves Core Location idle. Choose **Continue** on the arrival prompt to check location access. Choose **While Using** and allow notifications to check for arrivals while WorldNiche is open. The optional **Check in background** switch requests **Always** access so [significant location changes](https://developer.apple.com/documentation/corelocation/cllocationmanager/startmonitoringsignificantlocationchanges/) can wake the app. If iOS keeps the previous permission, foreground checks continue.

The first reliable reading sets your starting country. When WorldNiche detects a change to a country missing from your journal, it immediately asks iOS to deliver a local reminder 20 minutes later. No second reading or foreground timer is needed. With either permission, the reminder can arrive after you close the app. A notification preview may show the country on your Lock Screen. Tap to review a private visit with the date left unknown. Cancel leaves your journal unchanged.

During those 20 minutes, WorldNiche asks iOS to cancel the reminder if a new reading rules out the arrival, you log the country, revoke permission, switch accounts or turn off reminders. The app can only respond once it learns of the change. An alert may still appear if iOS delays an update or a visit from another device has yet to sync.

Country matching runs on the device without continuous GPS tracking. WorldNiche never saves or sends coordinates. It keeps only country codes, consent, timing, the local account reference and the outstanding reminder. Turning off reminders or switching accounts clears this state. Checks skip stale readings, fast transit, uncertain borders and unsupported places. A cooldown limits repeat alerts.

iOS may delay or miss a location change. Force quitting, unavailable protected data, disabled Background App Refresh, reduced accuracy or low power can affect detection. Notification settings can also affect delivery. Verify locked-device background delivery and power use on consenting hardware before rollout.

Run `bash apps/ios/Scripts/test_arrivals.sh` and `ArrivalUITests` on isolated simulators with synthetic locations. For the optional system test set `TEST_RUNNER_WORLDNICHE_ARRIVAL_TEST` on a fresh simulator. Set a synthetic location in Germany using `xcrun simctl location "$id" set 48.57,7.84` at least a minute before launch. After `BACKGROUND_CHANGE` move across the Rhine into France with `xcrun simctl location "$id" set 48.57,7.76`. Core Location can discard an implausibly fast intercontinental jump. Leave WorldNiche in the background and wait for the iOS banner. The `live` mode shortens the delay to five seconds. The `passive` mode keeps the full 20 minutes. Use `-test-timeouts-enabled NO` for that run.

The `background`, `cold`, `cancel` and `off` modes supply synthetic samples to the same handler with a shorter delay. All use the real iOS notification service. The `deny` and `deny-notifications` modes decline location and notification permission respectively. These tests require no remote push credentials.
