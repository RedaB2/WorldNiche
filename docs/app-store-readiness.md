# App Store readiness

## December 15, 2026 draft

[2.0 (24)](https://appstoreconnect.apple.com/apps/6824807927/distribution/ios/version/d5f64954-1efd-4bea-8e2a-1ff6a4a9e8f0) is set to manual release. Travel is primary and Education is secondary. The [listing](../metadata/version/2.0/en-US.json), [24 screenshots and preview](../marketing/app-store/2.0/README.md) and review notes are in the draft. The public API found no blockers. The marketing URL intentionally leads to the [product homepage](https://worldniche.app).

- Before submission, check the [TestFlight results](testflight.md), hosted UI run and App Store Connect declarations. Reviewers use Sign in with Apple to create a full account. The private friendship invitation only exercises social features. Check it is still valid before review. Keep it out of source control.
- At launch, apply the held [privacy labels](2.0-privacy.md) before making 2.0 available. Keep the [Major Update event](../metadata/events/2.0/README.md) unscheduled until the update is downloadable.

## November 24, 2026 submission

Apple accepted **WorldNiche 1.1 (16)** on November 25 at 04:08:59 UTC (November 24 at 8:08 p.m. Pacific). The submission and version both returned `WAITING_FOR_REVIEW`. The production build is attached, release type is `AFTER_APPROVAL`, and phased release is off. [App Store Connect](https://appstoreconnect.apple.com/apps/6824807927/distribution/ios/version/4dbad769-db86-4262-9bdb-474fcc4fe7fc)

| Record | App Store Connect ID |
| --- | --- |
| Version 1.1 | `4dbad769-db86-4262-9bdb-474fcc4fe7fc` |
| Build 16 | `8ffc23a2-0801-430c-9e43-70bfe2c8997b` |
| App Review submission | `5f12c066-7b50-4b9d-9d9e-37049029d4ea` |

The six English listing fields matched their source. Apple processed seven iPhone, four unfolded Duo and three iPad screenshots, plus the existing iPhone preview. Six new captures show Discover, the daily quiz and weekly friends scores. Validation found zero blocking issues and flagged the product homepage as the marketing URL. App Privacy was published, including Device ID and Product Interaction. Apple also received an App Enhancements featuring nomination for the daily capitals quiz. [English listing](../metadata/version/1.1/en-US.json) · [Media manifest](../marketing/app-store/1.1/manifest.json)

The production quiz matched the signed app’s question for the current UTC day. The minute schedule ran successfully, and the authenticated worker returned HTTP 200 with zero registered devices at verification. The team verified reminder delivery, opening the quiz, suppression after completion and opt-out on the staging simulator used for this submission. See the [production rollout instructions](deployment.md#daily-country-quiz-and-apple-push-reminders).

## November 21, 2026 public release

At the owner’s request, build 14 was released from **Pending Developer Release** at 11:50 a.m. Pacific. App Store Connect then returned **READY_FOR_DISTRIBUTION** for iOS version 1.0.2 with build 14 attached. Phased release was off. All 174 enabled territories had availability status `AVAILABLE`. Mainland China was disabled and marked `CANNOT_SELL`. [App Store listing](https://apps.apple.com/app/id6824807927)

## November 20, 2026 submission

Apple accepted **1.0.2 (14)** at 23:26:08 UTC. The version and submission both returned **WAITING_FOR_REVIEW**, with the verified build attached and manual release selected. App Store Connect matched the [English listing](../metadata/version/1.0.2/en-US.json) and the current reviewer instructions. Submission validation returned zero blocking issues and one keyword overlap warning.

| Record | App Store Connect ID |
| --- | --- |
| Version 1.0.2 | `bb4a5f96-cbc9-4ab0-8ac4-a704db2ff806` |
| Build 14 | `ede52843-8f7c-4feb-bf89-adba8425d9bc` |
| App Review submission | `b47c84a3-1b35-40d3-ba7f-5959e1127e41` |

The existing private reviewer invitation expires November 29, 2026 at 00:54 UTC. Its value and reviewer contact details are stored in App Store Connect. See the [build verification](testflight.md) and [source release](https://github.com/RedaB2/WorldNiche/releases/tag/v1.0.2).

## November 2, 2026 submission

The owner confirmed TestFlight testing and authorized **1.0.1 (13)** for App Store review and automatic distribution after approval. Apple accepted the submission on November 2 at **23:16:26 UTC / 3:16 p.m. Pacific**. Independent submission and version readbacks show **WAITING_FOR_REVIEW**; release type is **AFTER_APPROVAL**. Version 1.0 (8) remains the live App Store version while review is pending.

| Record | Identifier |
| --- | --- |
| Version 1.0.1 | `c5197f2b-7821-4a8c-a76f-186617b2c1c1` |
| Build 13 | `aa77e426-2b58-43f4-9287-68ff5d08fce3` |
| Review submission | `a945db30-b3a0-4199-abf4-8ad73f5c02df` |
| Archive source | `2b04f3f49978c4386e25584d55a2d5979bbb1ab0` |
| Merged feature source | `c8842bb153575d58ecbceddf28d78a2c461ffe22` |

The archive and merged source have identical `apps/ios` trees. All five CI jobs passed for the merged source; existing final UI evidence passes 7/7 reading scenarios on phone and 7/7 on unfolded Duo. Package provenance and earlier globe/friend tests are recorded in [TestFlight status](testflight.md). No replacement binary was built for submission.

Canonical [English metadata](../metadata/version/1.0.1/en-US.json) matches Apple's readback. Release notes describe the new features for an App Store audience. Ten inherited screenshots and the app preview are processed. Validation reports zero errors, the existing CLI warning for `APP_IPHONE_DUO`, and the API's App Privacy publication advisory. Published privacy disclosures were verified on the public App Store listing. Reviewer instructions were updated for the reading flow; the existing private invitation and contact details remain only in App Store Connect and ignored evidence. Its November 29 expiry is unchanged.

The existing free pricing, territory availability and privacy settings are retained. This submission does not deploy personalized website invitation previews: the metadata RPC is still absent, and the website retains its generic invitation fallback. The app supplies its personalized share-sheet title locally. Private submission results and readbacks are under `outputs/app-store-1.0.1/`.

## First submission: October 29, 2026

Version 1.0 with **build 8** was submitted with the owner’s approval on October 29, 2026 at 6:28 p.m. Pacific. Apple confirms `WAITING_FOR_REVIEW`. Release remains manual after approval. The listing now has its description, keywords, subtitle, support and privacy links, Education and Travel categories, copyright, and App Review contact and notes. Pricing is free in 174 selected territories, with future territories enabled. Mainland China is excluded at the owner's request because the app includes news and has no configured news permit. Readback confirms that China is the only excluded territory.

Apple calculates **13+ in 172 regions**, with regional ratings of 16+ in Vietnam, 14+ in Brazil and 12+ in Korea. Mature or suggestive themes are marked infrequent for the app's incidental news and music content. The rating reflects the questionnaire, not a forced override. Reassess if the content or social features change.

The [listing media](../marketing/app-store/README.md) is uploaded and processed: five iPhone screenshots, three iPad screenshots, two unfolded iPhone Duo screenshots, and a 20-second Morocco app preview. These use actual simulator UI. Metadata and supported screenshot format validation pass. The revised Journal shows 20 explored and 10 saved countries; Mira has the existing girl portrait. All ten screenshot checksums match the processed uploads. The current CLI reports **zero errors** and **one warning**, because its size catalog does not yet recognize `APP_IPHONE_DUO`. The content-rights declaration is saved as `USES_THIRD_PARTY_CONTENT` and verified in the browser. Apple's browser accepts that display type and reports both Duo images processed at 2034 by 1398.

All twelve App Privacy categories are saved with app-functionality use, linked identity and no tracking. They were published on October 29 and verified in the browser as published by Reda Boutayeb. The [category mapping](app-privacy.md), release manifest and live website policy are reconciled. The API validator cannot verify publication, so the browser confirmation is the source of truth. TestFlight approval does not approve the App Store listing.

Completed submission checks:

1. Build 8 is selected and retains the replacement of the previous news provider with attributed Global Voices country feeds under CC BY 3.0. The [source notices](../licenses/README.md) document the news, music, cultural text and map basis. Image filtering excludes noncommercial and no-derivatives licenses. Keep checking item-specific exceptions and attribution as dynamic content changes.
2. App Privacy is published. The owner accepted the updated Developer Program agreement on October 29; the Free Apps Agreement now shows Active without the previous warning. EU DSA compliance also shows Active after the owner's non-trader declaration for a personal hobby project with no commercial intent.
3. Native Apple deletion passed on TestFlight build 7 using an explicitly disposable profile. The owner completed Apple authorization without the manual fallback and confirmed WorldNiche disappeared from Sign in with Apple. Server readback confirmed account, identity, session, photo, journal, social and moderation data removal; unrelated accounts remained intact.
4. A fictional App Review Demo friend is ready, with five shared countries and no login credentials or personal data. The owner verified its Universal Link opens build 7, shows all five countries and creates no duplicate on a second tap. Its 30-day invitation belongs only in private App Store Connect notes; renew it if review extends beyond expiry.
5. The owner confirmed responsibility for support and the moderation queue. The production audit found no unresolved reports. Approved general retention cleanup is installed and its exact SQL passed a real scheduled execution. Provider-controlled logs and backups remain subject to their configured retention; do not promise immediate backup erasure.
6. EU trader requirements are complete. Mainland China is excluded for launch; obtain the applicable permits before enabling that storefront. [Apple's regional requirements](https://developer.apple.com/help/app-store-connect/reference/app-information/app-information).

The journal migration is deployed. Hosted rollback-only checks passed for private sync, repeated-request handling, friend isolation, export and deletion cascades. They preserved the existing account and all 195 countries, and left no test accounts. Notes and bookmarks are private even when friend exploration sharing is on. See [journal behavior](journal.md).

The owner reviewed and approved the complete private submission overview. Apple accepted the review request for version 1.0, build 8. Independent submission and version readbacks both show `WAITING_FOR_REVIEW`, and the release setting remains `MANUAL`. TestFlight remains available while App Review is pending. Submission acceptance is not App Store approval.

## Website and app disclosures

- The public [privacy policy](https://worldniche.app/privacy) explains data collection, uses, providers, sharing, retention, deletion, and consent controls. Site version 15 updates the policy for private journal sync, Global Voices, IP-derived approximate location and operational logs; it was verified live on October 29. Existing moderation, security and community disclosures remain available.
- The [support page](https://worldniche.app/support) lists the operator-approved contact, [boutayeb.reda@icloud.com](mailto:boutayeb.reda@icloud.com), for help, privacy requests, and abuse reports. The owner confirmed they monitor this inbox for support and abuse reports.
- Keep both links accessible in the app, including without an account or a configured social service. Enter the same URLs in App Store Connect.
- Describe implemented security controls without claiming certification or guaranteed safety. Published policies must match the released app and operated services.

Apple requires accessible privacy disclosures and contact information. A website does not replace app behavior or operational safeguards. [Review Guidelines, sections 1.2, 1.5, 1.6 and 5.1](https://developer.apple.com/app-store/review/guidelines/), [Support URL requirements](https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information/).

## Verified safety work

On October 18, 2026, the hosted service passed a three-account disposable workflow for profile quarantine and approval, private photos, reciprocal and repeated invitation acceptance, sharing opt-out, reports, blocking, revoked links, account deletion, safe deletion retry, and stale-session denial. The workflow sends no emails and removes its disposable accounts. The account-deletion fixture suite covers 32 cases, including signed Apple token validation and failure recovery.

On October 27, migrations 005, 006 and 007 and the guarded moderation worker were installed with cloud secrets, account/shared request limits and an active minute-based retry job. The OpenAI key is restricted to moderation: moderation succeeded and unrelated model-catalog access returned 403. Its project has a verified $5 monthly hard spend limit, subject to enforcement delay. Eight hosted moderation groups passed, covering real approval, friend visibility, held unsafe content, cooldown recovery of the latest edit, consent isolation and deletion. All four disposable identities and their photos were removed. Scheduled runs succeeded with HTTP 200 responses. Separate validation passed 124 database abuse assertions, 81 handler tests, 348 native social checks, 54 avatar checks and all 18 iOS 27.0 simulator tests. Build 1.0 (3) has a verified distribution-signed archive and export; its upload status is tracked in [public beta notes](testflight.md).

Custom names and photos require server-side review before sharing. With separate permission, automatic checks can approve the exact saved revision; otherwise human review remains available. Pending content stays private, selected images cannot be swapped, and only server operators can review reports or restrict sharing. See [moderation operations](moderation.md).

Hosted testing found that the storage CDN can replay a previously authorized photo response. Native photo reads now use a fresh cache nonce to reach current access rules, with valid no-store upload directives. Previously downloaded or externally cached copies cannot be recalled. [Supabase CDN guidance](https://supabase.com/docs/guides/storage/cdn/smart-cdn).

## Final QA and operating checks

- **Apple account deletion:** The native automatic-revocation path passed on build 7 with a consenting disposable Apple profile. Backend verification found zero remaining account-linked rows and photos. The owner confirmed WorldNiche was absent from Apple settings before signing in again. Local fixtures additionally cover interruption, stale-session denial and retry. [Account deletion guidance](https://developer.apple.com/help/app-review/guideline-reference/5-1-1-account-deletion).
- **Moderation operations:** Server-enforced prepublication review, reports, removal and account restrictions are deployed and tested. The operator must review the private queue and published inbox regularly, handle urgent reports promptly, and respond to appeals. A working queue alone does not establish ongoing staffing. [Review Guidelines, section 1.2](https://developer.apple.com/app-store/review/guidelines/).
- **Native end-to-end review:** The owner verified the reviewer invitation, five shared countries, repeated-link deduplication and Apple account deletion on TestFlight build 7. Build 8 changes account-entry presentation without changing auth, friendship or deletion services. Keep that distinction explicit in the private review evidence.
- **Retention:** The approved `worldniche-retention` job is active at 03:17 UTC daily. It removes rate events older than 24 hours, expired invites, invites revoked over 24 hours ago and resolved reports older than 90 days. It preserves active accounts, journals, active invites and unresolved reports. The actual SQL passed local boundary/preservation tests, and a one-off cron execution succeeded before removing its own verification schedule. Existing moderation worker and reservation cleanup jobs remain active. No production rows qualified at installation.
- **Privacy labels:** All twelve categories are saved and reconciled with the website and build 8 manifest, including private journal notes, sync identifiers and provider diagnostics. Published and verified on October 29; no remaining publication action. [Category mapping](app-privacy.md). On-device-only processing and optional cloud collection are different. [App Privacy Details](https://developer.apple.com/app-store/app-privacy-details/).
- **Review access:** Native Apple sign-in plus the verified fictional friend invitation provides the reviewer route. Keep the service running, monitor support and renew the private invite before expiry if needed. No reviewer token or personal identifier is committed to this repository. [Review Guidelines, sections 2.1 and 2.3](https://developer.apple.com/app-store/review/guidelines/).
- **Content and age rating:** Check rights and attribution for music artwork, news, cultural text, images, and marketing media. The questionnaire is saved and calculates 13+ with regional exceptions. Keep it aligned with actual dynamic content and social features. [Review Guidelines, sections 4.5 and 5.2](https://developer.apple.com/app-store/review/guidelines/), [age-rating definitions](https://developer.apple.com/help/app-store-connect/reference/app-information/age-ratings-values-and-definitions/).
- **Submission configuration:** Verify release signing, required-reason API declarations, encryption answers, distribution-territory requirements, and the current upload toolchain requirements before submitting. [Privacy manifests](https://developer.apple.com/documentation/bundleresources/privacy-manifest-files), [current requirements](https://developer.apple.com/news/upcoming-requirements/).

Recheck this list against the exact build and deployed service submitted for review.

## Public TestFlight

The external WorldNiche Public Beta group has a [public signup link](https://testflight.apple.com/join/kqpQhYFw) with a 100-tester limit. Release 1.0 (1) uploaded and processed successfully. Its distribution-signed IPA includes the expected Apple sign-in and Universal Link entitlements, production service configuration, and privacy manifest.

The agreement block is resolved. Apple approved build 1.0 (1), verified on October 20, and the public group shows Testing. Beta metadata and review instructions are saved, and the first TestFlight preflight reported no errors or warnings. Beta approval does not replace the App Store submission checks above. [Public beta notes](testflight.md) contain the distribution status, beta metadata, and remaining native validation and operational checks.

Public TestFlight is now on build 8 with the unified Apple account entry and licensed Global Voices headlines. The release passed live feed checks across sixteen countries, phone and unfolded news UI checks, seven final phone news/profile scenarios, culture license regressions, distribution-signature checks and a secret scan. Strict TestFlight validation has zero errors or warnings. The remaining App Store gates above are tracked separately from beta upload requirements. Their unfinished status is not evidence that Apple has rejected a TestFlight upload.

The landing page friends section was published as Site version 16 on October 29. It reuses the two onboarding portraits and animates an invite into a completed connection. It supports replay and Reduce Motion, stops motion offscreen, and passed 37 website checks plus desktop and 390-pixel browser inspection. The existing phone and Duo previews are unchanged.


October 29, final build 8 check: 14 focused simulator scenarios passed on iPhone 17 Pro Max and 14 on unfolded iPhone Duo. They cover the shared account entry, intro, cancellation, name/photo setup, larger text, remembered consent/sharing and live culture rotation. An initial live rotation check inherited thirteen previously read topics and reached the documented source-filter fallback. That smoke test now clears the signed-out simulator's local data through Settings before testing an unread catalog; both device runs passed. Deterministic history, exhaustion and source validation checks remain unchanged and pass. The release package has a valid distribution signature, production service configuration, expected entitlements and privacy manifest, no debug fixtures and no backend secrets. The public repository secret scan passed. TestFlight validation reports zero errors or warnings, and Apple marks build 8 approved and in external testing with automatic notification enabled. App Store validation has no blocking issues and only the known Duo catalog warning. The owner subsequently approved submission, and Apple now shows `WAITING_FOR_REVIEW`.
