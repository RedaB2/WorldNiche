# Where next?

**Explore → Where next?** spins the globe. The flag opens the usual country reading. A spin neither logs a trip nor advances reading progress. Tap the heart to ask for similar ideas, tap Pass to try another, or spin again without rating. Dragging, search and the daily quiz remain independent.

## Try it with an empty Passport

**Travel style** opens four optional choices. Skip to preferences to use existing visits or select interests and a budget without the quiz. The saved style name reopens the editor. Retake the quiz, clear feedback and save, or turn off personalization to erase this device’s preferences. Existing preferences remain valid.

Two people can both choose food and history and still get different ideas.

| Choices | Style | One possible invitation |
| --- | --- | --- |
| One base, make a plan, solo time, old streets | The Curator | Map a solo walk between the old merchants’ houses of Tallinn in Estonia. |
| One base, follow a side street, meet people, old streets | The Local | Return to a hawker centre in Singapore and ask a tablemate what to try next. |

**Before opt-in**, a shuffled selection starts with editorial ideas. It ignores personal history and feedback. **On-device personalization** compares outings against the four choices. It can use cost consensus, interests and evidence from a person’s visits, ratings, repeated trips, rankings and reactions. For example, the highlight unique to a first choice can distinguish it from a runner-up with otherwise identical interests. The 16 styles are editable starting points. They describe an outing, never a nationality. The full catalog stays reachable.

**Optional AI picks** let a server model choose up to eight countries from the entire eligible catalog. The app uses that order first, checks exclusions again and supplies the wording from the app catalog. It shows the source on the result when AI is on. Each spin takes the next unseen match, continuing locally after the shortlist runs out. Personalization excludes logged and passed countries. When none remain, clear passes or explore by hand. The optional Apple Intelligence story button separately selects a sourced story for the current place on supported devices.

## Privacy and refresh

- **Travel style → AI picks → Allow OpenAI and save** is separate from sign-in, local personalization, profile checks, sharing and analytics. A fresh device cannot start sending a profile based on consent elsewhere. A new grant replaces the previous one. No grant is queued while offline.
- An active, opted-in app checks consent on return. It waits two seconds after a relevant change before requesting a new list. Spinning never requests generation. Missing service, incomplete restores, expired results, failures or limits leave local discovery available. A valid private cache works offline. There is no generation schedule or inactive-account fan-out.
- Supabase receives an authenticated request with the expected owner and consent version. Only a refresh carries the profile. It contains quiz choices, interests, budget tier, likes, passes, visited country codes, up to three top and three lower ranked countries, and up to 12 grouped countries with rounded mean rating, return flag and fixed trip styles. OpenAI receives the eligible catalog and these bounded signals, with at most 12 likes and 12 explicit passes. Exclusions can also be inferred from the eligible catalog. No owner or session IDs, names, device IDs, photos, journal text, coordinates, cities, exact dates or arbitrary text go to OpenAI.
- The protected travel file holds preferences, consent state and a derived shortlist per account. Ordinary visit sync does not include those preferences. The server stores a versioned grant, a fingerprint scoped to that grant and at most one shortlist, without a second copy of the profile. Results expire in seven days. Expired data is removed on the next active device check and by server maintenance. The device export includes local choices and valid picks. Account export adds consent time and unexpired picks.
- **Turn off AI for my account** works from the AI screen even on a fresh device. Turning off personalization on the granting device also withdraws AI consent. The app immediately stops using the cache and retries a pending withdrawal on the next connected foreground with that account. Until it reaches the server, other devices may still have access. After withdrawal, a disconnected device may still display cached results until it reconnects or they expire. Deleting device data before a pending withdrawal syncs removes the retry, so use account-wide withdrawal on a connected device. Removing an account cascades to the cache and consent. A de-identified reservation still counts against the global limit.
- Requests already sent cannot be recalled. [OpenAI data controls](https://developers.openai.com/api/docs/guides/your-data) describe default abuse monitoring retention of up to 30 days, with limited exceptions. The function uses `store: false` and no tools. Do not enable project data sharing or log prompts, bodies, tokens or provider errors.

## Cost and limits

Checked December 12, 2026. [GPT-6 Luna](https://developers.openai.com/api/docs/models/gpt-6-luna) supports Responses and [strict structured output](https://developers.openai.com/api/docs/guides/structured-outputs). A fixed schema permits only catalog IDs. The handler rejects refusals, incomplete output, duplicates, wrong counts and ineligible picks. Reasoning effort is `none`. The output cap is **96 tokens**. The handler limits requests to 8 KiB and provider responses to 32 KiB.

A database transaction reserves each attempt before the provider call. The limits are **two per account and 20 globally per rolling 24 hours**, with a ten-minute account cooldown. Failures count. A claim lasts one minute. A new profile or withdrawal invalidates any older claim. Withdrawal stays available when generation is disabled.

[Standard prices](https://developers.openai.com/api/docs/pricing) are $0.10 per million input tokens and $0.50 per million output tokens. At an illustrative 2,000 uncached input tokens and the full 96 output tokens, one refresh costs $0.000248. Five people refreshing once a week for four weeks would use about **$0.005** in model tokens. Once each day for 30 days would cost **$0.0372**. These estimates exclude hosting, cache write pricing and other adjustments. Actual input size varies. The request caps do not guarantee a dollar ceiling.

## Before any authorized activation

1. Review the public privacy policy, Apple disclosures, product personalization purposes, provider retention and consent copy. This PR makes no public policy or App Store changes.
2. Follow [backend deployment](deployment.md#deploy-the-backend). Confirm the actual migration ledger, including the 15 already applied migrations through `20261212000100`. Never replay or edit those files. Review the dry run for `20261212043000_where_next.sql` and resolve any concurrently added migrations first. Check export chaining, grants, deletion and the existing retention job. Update that job from the reviewed maintenance SQL for expired caches and 24-hour reservations. No new job is needed.
3. Deploy only the `where-next` function with generation off. Its gateway setting delegates authentication to the caller-scoped RPC, which validates the live session and owner. Only the service role can reserve or complete a refresh. Verify the disabled endpoint and withdrawal before enabling generation.
4. The [documented key](moderation.md#automatic-checks) is moderation-only. Keep it unchanged. A separate restricted server secret `WHERE_NEXT_OPENAI_KEY` needs Responses access in a project with the model available. Confirm cost controls and access independently. `WHERE_NEXT_MODEL` defaults to `gpt-6-luna`. Any other value fails closed pending explicit review of capability, schema and price. Only an authorized rollout should set `WHERE_NEXT_ENABLED=true`. Set it false to stop new generation while keeping withdrawal available.
5. Check `bash scripts/check.sh private`, `swift` and `backend`. Run TravelUITests on a phone and unfolded Duo. The `where-next` simulator fixture uses intercepted responses. The backend tests use an isolated PostgreSQL cluster and mocked provider. Neither proves live model quality, project access or billing. Evaluate synthetic profiles with owner authorization before a public rollout.
