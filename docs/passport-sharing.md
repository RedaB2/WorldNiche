# Sharing a Passport

**Passport → Share Passport** opens a print of the selected period. Swipe or tap Atlas, Stamp book or Summit. Choose portrait, square or story and a paper color. Only these style choices persist. Use **Image details** to omit countries, hide locations, remove the visit count or include the period. Text totals follow these choices. The print shows at most 12 stamps, with overflow counted. Map and poster captions abbreviate long country lists. Copy, Save, Message and Share use the rendered image. Save requests add-only Photos access when tapped.

Journal postcards, country readings and quiz challenges use the same local controls. Photos, greetings, selected journal text, dates, attributed reading text and scores never enter the Passport link service. Local sharing asks the OS to deliver a copy. Saved copies cannot be withdrawn.

## Anyone with the link

Public link creation and previews start disabled. Local image sharing works independently. Owners can always list, export and revoke their own links.

**Create a link** starts with nothing selected. Pick 1 to 12 synced countries, review the exact selection and confirm **Create 7-day link**. The public fields are country codes, design, palette and format. Counts come from those codes alone. The same link never expands with new trips. The app checks the page, payload and preview image before offering the URL. If verification fails it attempts revocation. Use **Manage Passport links** to check uncertain results, including timeouts. Revocation does not require the original URL.

This is separate from a friend grant, a private postcard and an invitation. Anyone who obtains the URL can open it, including blocked people, forwardees and preview services. Blocking a friend cannot identify a browser. Revoke the link to stop new reads. The service also closes it on expiry, removal of the last synced visit in a selected country, community restriction or account deletion. Copies and cached previews may remain.

The database checks ownership, country membership and allowed styles. It permits ten active links per owner and twenty creations per 24 hours. A 256-bit random capability is returned once. Only its hash is stored. Account exports list active selections without the secret. Never log URLs, request bodies, responses or preview tokens.

The [website routing notes](../apps/web/invite-hosting/README.md) cover the no-script recipient page, image endpoints and association file. The 1200 × 630 server PNG recomposes the design for a wide crop. The page also displays a full-format print. A sender's Link Presentation thumbnail alone cannot supply a recipient preview. [Apple Messages](https://developer.apple.com/documentation/technotes/tn3156-create-rich-previews-for-messages) decides whether to fetch, display, crop or retain it.

## Local verification

From the repository root, use disposable simulators and synthetic fixtures only.

```sh
bash scripts/check.sh web
npm --prefix apps/web run build:vercel
bash scripts/check.sh backend
sh backend/tests/run_database.sh --isolated node backend/tests/passport_local.mjs --test
bash scripts/check.sh swift
```

The backend suite checks that migrations alone deny creation and preview while preserving owner access. It then runs the activation SQL in the disposable cluster. The loopback server also enables links in its own isolated database.

Run the same isolated command without `--test` for a loopback-only database and recipient server. Run `PassportStudioUITests` with `TEST_RUNNER_WORLDNICHE_PASSPORT_LOCAL=1` on one simulator at a time against a fresh fixture. The URL fetch test uses Apple's LPMetadataProvider independently of the app. To test Save, grant add-only access on a disposable simulator and set `TEST_RUNNER_WORLDNICHE_TEST_SAVE_PRINT=1`. Also run `LocalShareUITests` on a phone and unfolded Duo. Stop the server after testing.

## Separate rollout

1. Follow [deployment](deployment.md). Keep applied migrations immutable. Apply Friend Passports and Where Next before `20261213000100_passport_links.sql` to preserve the account export chain. Refresh the existing retention job from `backend/supabase/maintenance.sql`. The migration withholds execution of both creation functions and the preview function. The website can land independently.
2. Before activation, review privacy disclosures and retention. Verify that platform, application and monitoring logs exclude or redact the bearer values on `/p/`, `/p-data/`, `/p-card/` and `/p-og/`, and that database logs exclude sensitive parameters. [Vercel runtime logs](https://vercel.com/docs/logs/runtime) can include the actual request path. Browser cache and referrer controls do not prevent this. Keep activation on hold until verified.
3. Only after the owner authorizes public access, run [enable_passport_links.sql](../backend/supabase/enable_passport_links.sql) separately on the verified target. This opens previews to anyone holding the link and creation to authenticated owners. Verify the Vercel production function using the existing invitation service URL and public key. Check a synthetic link without a session, then revoke and repeat all four reads.
4. Before release, validate actual Messages delivery and disabled previews on consenting test devices. Check revoked and expired URLs, an older app and a browser without the app. Only enable `WORLDNICHE_PASSPORT_APP_LINKS=1` after compatible installs are available. This flag controls Universal Links and the Smart App Banner. Verify both association paths and invitation handling again. The default remains a web link.

To suspend creation and previews together while preserving owner management, revoke the activation grants in one transaction. Any unexpired links still in storage can work again after reactivation.

```sql
begin;
revoke execute on function public.passport_link_preview(text) from anon, authenticated;
revoke execute on function wn_private.create_passport_link(uuid,text[],text,text,text),
  public.create_passport_link(uuid,text[],text,text,text) from authenticated;
notify pgrst, 'reload schema';
commit;
```
