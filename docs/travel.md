# Travel journal and Passport

The 2.0 backend adds ten migrations after the original ten. Profile stamp choices add a separate migration after those. Public Passport links require separate activation. See [deployment](deployment.md) for the existing release process.

## Local setup

The checked-in app configuration stops at sign-in. Use synthetic simulator fixtures for journeys past the gate. Xcode 27 builds the app from `apps/ios/WorldNiche.xcodeproj`. Use the WorldNiche scheme. No signing keys, live login or AI credentials are needed for synthetic tests.

The local PostgreSQL harness applies the existing ten migrations through `20261125011621_quiz_reminders.sql`, then these files in order from [backend/supabase/migrations](../backend/supabase/migrations).

| Migration | Adds |
| --- | --- |
| `20261211000100_travel_visits.sql` | Owner-only visits, revisioned sync, private country rankings and export |
| `20261211000200_travel_reviews.sql` | Country reviews, recommendation signals, reporting and a human moderation queue |
| `20261211000300_travel_photos.sql` | Private photo storage, transfer and deletion |
| `20261211000400_friend_postcards.sql` | Individual, revocable postcards between friends |
| `20261212000100_private_account.sql` | Private account storage before optional friend profile setup |
| `20261212000200_friend_passports.sql` | One visit per friend grant, private reading history and scoped revocation |
| `20261212043000_where_next.sql` | Private consent, bounded model usage and expiring picks |
| `20261213000100_passport_links.sql` | Owner inventory, export, cleanup and revocation with creation and preview disabled |
| `20261213173042_connected_passports.sql` | Single-use friend invitations, shared country stamps and exploration totals |
| `20261214032533_where_next_spend_guards.sql` | [Where next](where-next.md#cost-and-limits) burst limits, cost reservations and ranking refreshes |
| `20261217204600_profile_stamps.sql` | Ordered profile stamps from existing visits, visible only to the owner and connected Passports |

Run these checks from the repository root. The backend suite creates a disposable local database. Never run its bootstrap or fixtures against a hosted project.

```sh
bash scripts/check.sh private
bash scripts/check.sh swift
bash scripts/check.sh backend
```

## What counts

Reading, bookmarks and country notes are private and never count as travel. Travel comes from **Log visit** or countries you explicitly confirm in **Find visits in Photos**. Use **Log visit** for each return trip. Passport groups visits into country stamps and counts only dated entries in each year. A duration contributes only when entered. Changing the country of a saved visit requires logging a new visit and removing the old one.

**Find visits in Photos** suggests the latest observed day for each country. Tap the date to choose another photo day, enter a date, save just the year or leave a new visit undated. A photo day does not establish arrival or duration. When the country's time zones disagree, suggestions use the common month or year if available.

Earlier imports kept at most a year. To fill a missing date, scan again and select **Update existing visit** only if the photo date matches that trip. Confirmation updates the same entry. Countries with a date, multiple visits or unresolved edits are skipped. For those, edit the specific visit in Journal. Confirmation rechecks the account and current visits, then saves at most one visit per new country in a single local write. Signed-in users need a complete journal before confirming. A completed sync, even of an empty journal, stays valid offline across launches. A partial restore must finish first.

Each account has a separate protected local log. Earlier guest data stays separate until [explicit import](journal.md). Saves commit the visit and pending change together before the editor closes. The service checks the live session and expected owner on each request. A network failure with pending edits schedules retries after 3, 15 and 60 seconds. Another save, opening Journal, returning to the app or pulling down to refresh starts a new attempt. A fresh signed-in installation restores acknowledged changes in pages. Guest visits, unsynced changes, conflict drafts and suggestion preferences cannot be restored from the server.

Pull down on the timeline, ranking or Passport to refresh. A profile or friend request cannot block the travel refresh. Pending changes, errors, conflicts and photo transfers show their own status. The status clears after sync succeeds.

Tap the place or date in a Journal entry to view or edit the visit. **My rating** stays private. Tap any of the five **Review** stars to start or update your country review. Only **Publish review** or **Publish changes** makes that choice public. Changing the public stars leaves your private rating alone. The Journal shows the last public rating you viewed during this session. Opening a review checks the latest version.

## Ranking new countries

After a manual visit or a confirmed photo import, you can rank the newly added countries. Choose **Make it #1** to start your list. Later additions appear below the existing order. Press and hold a row or its handle, glide to the new position and release. Tap **Save ranking** when ready. **Not now** keeps the visits and leaves the ranking unchanged. Editing visits, filling missing dates or revisiting an already ranked country skips this step.

Use **Rank countries** in Journal or Passport to review the full list. Hold and drag to reorder favorites. Use **Rank** or **Rank all** to include unranked countries. Swipe left and choose **Unrank** to keep the visits and remove only the ranking. The ranking stays private and independent of a Passport year filter.

The existing `sync_travel_visits` RPC reads and writes one private `wn_private.travel_rankings` row per account. Ranking revisions can change without a new visit. Repeated trips keep one spot until the last matching visit is deleted. If two devices reorder offline, compare both orders before choosing which to keep. Importing an older ranking preserves the account’s existing order.

## Removing visits and stamps

Swipe left on a Journal visit to delete it. For a return trip, you can choose that visit or all visits to the country, including ones hidden by a search. To delete all visits from **Rank countries**, swipe left and choose **Delete visits**. In Passport, press and hold a stamp to delete it or tap to review individual visits. **Lifetime** includes all visits. A yearly stamp applies only to that year.

Confirm the country, visit count and any year filter before deleting. You’ll have to add deleted visits again manually. Country notes and other visits stay. The app checks that the selected visits and account are unchanged, then saves all local deletions together. A country keeps its ranking until the last visit is gone.

Concurrent edits retain a private draft under **Journal → Compare edits**. A deleted visit leaves a marker without the country or trip details. A stale edit cannot bring it back. If another device deletes a visit while this device has pending photo additions, those photos stay in the private conflict until you recover or discard them. Only an explicit **Save as new visit** creates a replacement. Deleting a visit also removes its linked review, photos and friend postcards when the deletion syncs. Signing out retains the local workspace for the same account. Clearing device data or completing account deletion removes this account’s workspace and any backup it claimed.

## Friend Passports

Choose **Profile → Friends → Add a friend** to send a single-use invitation. Send directly to the intended friend. Opening the invitation in WorldNiche with a signed-in friend profile connects the two accounts. A brief banner shows the friend’s approved name. If signed out, choose **Continue with invitation** at sign-in and complete profile setup. When both apps support this invitation, each friend sees one stamp per country visited and an exploration count. Current and future synced visits appear automatically. Country names come from the catalog. Website and messaging previews never connect accounts.

Choose **Customize profile** to edit your display name, select an illustrated portrait, add a photo or use initials. Photos and portraits use the same approval process. Tap either stamp to change that side. Picking the other side’s stamp swaps the pair. The picker lists countries in your Passport, with **See all stamps** for more than ten. Tap **Done** to save or **Cancel** to discard the preview.

Your connected friends see your chosen stamps only for countries already in your shared Passport. Unfilled slots use country-code order so they reveal neither dates nor private rankings. A single country appears once. Older services store an edit on the device only.

Open a friend’s Passport and choose **Both visited** for the countries on both connected Passports. Your own Passport is in the Passport tab. **Visited** counts countries with synced trips. **Explored** counts countries you read about in the app. Individual readings, visit dates, repeat trips, photos, ratings, notes and bookmarks stay private. Deleting the final synced visit to a country removes its stamp. Pull down to refresh. Removing or blocking the friend ends access immediately on the server. Replaying a used invitation cannot reconnect you.

Existing friendships, older links and older clients keep individual grants. To manage those, choose a person under **Profile → Friends** and tap **Share a visit**. Each stamp starts with only the country of a synced visit. Preview an optional year, month with year or selected highlights before sharing. Expand **Manage shared visits** to inspect or stop sharing a stamp. The map and counts include only stamps shared with that friend. Return visits count separately. Visits without a shared year appear below dated trips.

Individually selected stamps are snapshots. Editing the private visit does not expand the grant. Stop sharing and choose the visit again to change the selection. Deleting a visit removes its stamps when the deletion syncs. Removing a friend, blocking, account deletion or a restriction revokes access in both directions. Reconnecting does not restore stamps. A stale send cannot reopen access. Revocation takes effect on the server immediately. An open screen updates on refresh. A screenshot or other saved copy cannot be recalled.

**Journal excerpt** previews one passage from a visit memory on device. The iOS share sheet receives only that text. Pick the recipient there. The excerpt is never attached to the friend grant, published as a review or sent to a reviewer. External copies cannot be revoked.

## Privacy and sharing

- **Find visits in Photos** is available during onboarding, in Journal and beside **Log visit** on Passport, including filtered years. Opening the screen never requests permission. Allow limited or full library access, or skip it. The search matches existing photo coordinates to bundled country shapes and suggests calendar dates on the device. It never requests the device’s location or image contents. Scan results stay in memory. The app saves only the countries and optional visit dates you confirm as ordinary private visits. It never attaches or uploads images from a scan.
- **Photos** supports eight private images per visit. The profile and journal photo pickers work independently of library permission. The app re-encodes selected journal images without source metadata, up to 1,600 pixels and 768 KiB per JPEG. The originals stay in Photos. Photo transfer has a separate progress state. Account JSON exports exclude album image bytes.
- [**Share Passport**](passport-sharing.md) creates a local image or text summary. Seven-day links are available only in isolated simulator testing until separate activation. **Make a postcard** renders a local image with the country, up to three chosen photos, an optional date, greeting and a confirmed excerpt. Copies outside the app cannot be revoked.
- **Send to a friend** requires the sender’s sharing preference and a selected friend. The recipient sees the country and any explicitly selected year or highlights. Revoke from **Journal → Postcards → Sent**. Opting out, blocking, ending the friendship or a community restriction revokes access. Restoring the friendship or account does not restore previous postcards.
- **Reviews** are self-reported. One synced visit supports one review per account and country. Publishing is a separate action, independent of Friends. Signed-in readers see the selected trip details without a profile name or photo. Free text requires human approval on each revision. See [moderation](moderation.md#travel-reviews-on-the-travel-branch).
- [**Where next?**](where-next.md) automatically combines travel style, visits and Journal rankings after permission. With a visit or saved style, tap **Explore → Where next? → Allow**. You can also start from Travel style or a reaction. Choosing **Not now** spins the shared collection instead. Personal picks lead in model order. Recent cost reports add context without changing that order. Private notes, cities, exact dates and photos stay out of recommendation inputs.

Spinning the globe counts toward neither visits nor reading progress. A valid cached list and the shared collection work offline. Apple Intelligence can separately select a sourced story for the current place on supported devices.

## QA and rollout limits

Run `WorldNicheUITests/FriendPassportUITests`, `WorldNicheUITests/TravelUITests`, `WorldNicheUITests/RankingSyncUITests` and `WorldNicheUITests/PhotoImportUITests` with the existing regression suites on a phone and an unfolded Duo. Inspect signed-out access, the empty account log, the upgrade from a guest journal, repeat visits, rankings, photo and share previews, yearly Passport, recommendations and review controls. Synthetic Swift tests exercise lost acknowledgements, offline changes, account expiry, account switching and reinstall. Database tests independently check grants, moderation, privacy, pagination and deletion cascades.

The disposable PostgreSQL race test uses separate sessions for two clients and another account. The Swift travel checks cover pending writes, concurrent reorders, lost acknowledgements and account changes. `RankingSyncUITests` separately verifies the native UI against intercepted transport, including a slow refresh and a clean workspace.

Use synthetic photo records to check limited access, full access, denial and cancellation. Verify that changing accounts or photo access invalidates the old selection. Confirm a country with no year, retry, and check that a single private visit appears without attachments. Verify that both photo pickers still work when library access is denied.

Simulator fixtures use intercepted responses. They do not exercise hosted Auth, a real Apple account, device model availability or production operations. Before an authorized rollout, review privacy disclosures, plan review queue coverage and assess photo storage capacity. The updated retention schedule in `backend/supabase/maintenance.sql` is a separate operational change. The Where next Edge Function is needed only for personal OpenAI picks.

## Reminder choices

The daily quiz and post-visit reminders have separate controls in **Profile → Settings**. Both start with the person’s existing choice. The daily quiz card appears after answering a quiz or opening a completed streak. Leaving that card or choosing **Not now** pauses the quiz offer for 14 days. Choosing **No thanks** on the quiz card or turning off quiz reminders stops future quiz offers. Only a deliberate action starts a permission request. A system notification denial affects both types of alerts.

### Post-visit reminders

Select **Post-visit reminders**, choose your home country and tap **Turn on reminders**. You can start abroad. Without a confirmed home country this feature stays off. Allow location while using WorldNiche and notifications. **Check in background** is an additional choice. It requests **Always** access so [significant location changes](https://developer.apple.com/documentation/corelocation/cllocationmanager/startmonitoringsignificantlocationchanges/) can wake the app. If iOS keeps While Using access, foreground checks continue. Earlier arrival settings and notifications are retired without converting consent.

After onboarding, Explore and Passport share an in-app offer to set up post-visit reminders. When foreground reminders are on, the card offers **Check in background** on supported devices. The tour and recent stops take priority. Only tapping the button requests **Always**. If access stays at **While Using**, the card explains how to change it in Settings.

Seeing a card or choosing **Not now** pauses that offer across both tabs for 48 hours. **Not now** dismisses the whole card without showing settings or changing existing permissions. Setup and background checks have separate timers, so finishing setup can reveal the background option right away. Turning off reminders or background checks in **Profile → Settings** stops future offers for that feature. No notification is sent to promote the feature.

The first reliable country sets a baseline. After at least three hours in a country other than home, a reliable reading in a different country schedules a local notification about the country just left. iOS runs the 20-minute delay independently of the app. With a US home and qualifying stops in the UK and France, entering France prompts for the UK. Returning to the US prompts for France. Home never prompts. A quick return during the delay cancels that departure when the device detects it.

The Lock Screen may show the departed country. Tapping opens a private draft with the date unknown. Cancel dismisses it. Only **Save** creates a visit. Passport also lists recent stops with controls to review or dismiss each one. Saving does not post a rating or review. Connected Passports show the country once it syncs.

Matching uses bundled country outlines. Uncertain borders, fast travel and stale readings are skipped. The app never saves or transmits coordinates. Consent, home, the active account marker and recent country codes and times stay in protected local storage outside backups. Up to six unanswered suggestions expire after seven days each. A later departure from the same country replaces its unanswered suggestion. Earlier logged visits do not block a new trip. A manual entry added during a stay or before review can suppress that suggestion. After 30 days without a usable sample the next reading starts fresh. Cleanup runs on launch or the next check.

Changing home, switching accounts, disabling the feature or losing access clears affected reminders when WorldNiche learns of the change. A location event or a synced visit can arrive too late to cancel an alert. Location samples are intermittent and cannot prove the length or purpose of a stay. Long layovers can trigger suggestions. Force quitting, locked journal data on a cold wake, reduced accuracy, low power, disabled Background App Refresh or notification settings can delay or prevent delivery. Test locked-device delivery and power use on consenting hardware before rollout.

### Verification

Run `bash scripts/check.sh swift` for the offline detector, queue and offer policy. Use `PhotoImportUITests/testPassportPhotoAccess`, `QuizReminderUITests` and `PostVisitUITests` with synthetic data on a phone and an unfolded Duo. Run system permission scenarios on fresh, isolated simulators.

For `PostVisitUITests/testSystemPostVisit`, set `TEST_RUNNER_WORLDNICHE_POST_VISIT_TEST=live`. Set a simulated location in France with `xcrun simctl location "$id" set 48.57,7.76` at least a minute before launch. The test picks Germany as home. After `BACKGROUND_CHANGE` move across the Rhine into Germany with `xcrun simctl location "$id" set 48.57,7.84`. Leave WorldNiche in the background and watch for the France notification. This debug simulator mode uses a five-second minimum stay and a seven-second delay.

The `background`, `cold`, `cancel` and `off` modes supply synthetic UK and France samples to the same handler. All use real local notifications with an accelerated clock. Cold launch allows 15 seconds for delivery. The `deny` and `deny-notifications` modes decline location and notification permission respectively. No remote push credentials are required.

Use `nudge` and `nudge-keep` to set up reminders from Explore after onboarding and choose **Always** or **While Using**. Use `nudge-explore-later` to finish setup in Explore and verify that **Not now** dismisses the background offer without revealing settings. Use `nudge-later` to choose **Not now** in Explore, enable reminders in Settings, then choose **Not now** for background checks in Passport. Each mode needs a fresh simulator.
