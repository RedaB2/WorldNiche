# Accounts and native copy

This is a draft against [Passport #29](https://github.com/RedaB2/WorldNiche/pull/29). The examples cover the shared iPhone and unfolded Duo screens. [Draft reviewer instructions](testflight.md#review-notes) are separate from the submitted listing.

| Screen | Before | Now |
| --- | --- | --- |
| Entry and tour | Separate Apple prompts in the tour, Journal, Profile and Settings | One account screen. After sign-in, “Set up profile” and “Explore on my own” make the social choice explicit. |
| Discover, search and Ask Niche | “Curious? Ask Niche”, then another introduction above suggested questions | “Ask Niche” opens the prompts and sources. Country and capital search, historical readings and chart credits remain intact. |
| Quiz and suggestions | “Daily quiz” repeated in the date. “Ideas for your next trip.” repeated the screen title. | Date, question and scoring rule. Travel ideas lead with preferences and any relevant cost evidence. |
| Profile and friends | “Make yourself at home.” and a quiz reminder inside the profile editor | Start with a display name. Reminders live in Settings. Invitations can be dismissed before sign-in. The sharing switch explains quiz scores and postcard revocation. |
| About and privacy | A long summary included “No analytics SDK or location permission.” | About links to privacy topics. Expand Photos or post-visit reminders for local processing and access details. |
| Journal and rankings | Two ways to log the same first visit and an account-switch alert | One Log visit action, a separate Photos choice and “Drag to reorder countries.” Imported notes explain what saving an edit does. |
| Passport and reminders | Two lines introducing the first stamp, repeated reminder setup text | “Log a visit for your first stamp.” Photos remains beside Log visit. Home exclusion, departure timing, optional background checks and Lock Screen visibility remain explicit. |
| Sharing and reviews | “Share with friends” for one recipient, separate profile setup before reviews | “Send to a friend” shows one recipient and how to revoke. External image copies cannot be recalled. Reviews need no public profile and disclose their audience before publication. |
| Photo suggestions | Three paragraphs before scanning | Explain device-only date and location checks, selection, private sync and manual entry. The scan attaches no images. |

## Privacy checks

A legacy guest journal has no verified owner. Until someone signs in and confirms ownership twice, the app shows no contents. The first confirmed claim binds the local backup to one account. Existing entries win conflicts. Visits, visit photos and an eligible ranking queue for private sync. Earlier notes, bookmarks and reading history stay local. See [Journal storage](journal.md).

The private database row has no friend profile. There is no public directory or friend search endpoint. [Two-account checks](../backend/tests/private_account.sql) cover profile visibility, invitations, friend lists, quiz standings and reviews. An unchanged sharing switch leaves the current server choice intact, even across devices.

## Before release

- **Review access.** [Apple 5.1.1(v) and 2.1(a)](https://developer.apple.com/app-store/review/guidelines/) distinguish substantial account features from unnecessary login. Reviewers may still consider discovery usable independently. Demonstrate private sync, history, recovery, rankings and revocable sharing. Arrange full demo account access privately in App Store Connect. A friend link alone cannot unlock the app. If legal or security constraints preclude an account, a full demo mode needs prior Apple approval. No production bypass is provided.
- **Links and copy.** The site has no service Terms route, and `/terms` returned 404. Confirm the applicable app license privately before release. “App License” opens [Apple’s standard EULA](https://www.apple.com/legal/internet-services/itunes/dev/stdeula/). [Community guidelines](https://worldniche.app/community) are separate. Obtain an approved service Terms URL if applicable. No consent is inferred from either link.
- **Public material.** Reconcile [Privacy](https://worldniche.app/privacy), [Support](https://worldniche.app/support), [Security](https://worldniche.app/security), [deletion help](https://worldniche.app/delete-account), invite copy, Store privacy answers and the next listing with required accounts, default-off sharing, optional friend profiles and local backups. The [1.1.1 description](../metadata/version/1.1.1/en-US.json) still advertises guest use. Preserve historical submissions and update public copy separately with owner approval.
- **Verification.** Follow [the migration order](travel.md#local-setup) after Passport. Confirm Apple authorization, revocation, same-account recovery, deletion and background delivery on authorized test hardware with disposable data. Compare account and device-only backup contents before clearing either. Synthetic UI checks cannot establish hosted behavior.
- **Analytics.** Keep [#30](https://github.com/RedaB2/WorldNiche/pull/30) independent. Any analytics choice must be explicit, optional, revocable and separate from login, profile checks and sharing. Exclude account identifiers and private content. Revisit in-app and public privacy text before combining changes.
