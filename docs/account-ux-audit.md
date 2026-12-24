# Accounts and native copy

iPhone and unfolded Duo, stacked on [Passport #29](https://github.com/RedaB2/WorldNiche/pull/29). [Draft reviewer instructions](testflight.md#review-notes) are separate from the submitted listing.

| Screen | Before | Now |
| --- | --- | --- |
| Entry and tour | Apple prompts across the tour, Journal and Profile | A spinning globe opens into a welcome screen with three swipeable feature previews and Continue with Apple. A signed-in user can start a Passport, try a preview, set up a profile or follow a five-stop tour. |
| Discovery and search | “Curious? Ask Niche” and another introduction | “Ask Niche” opens suggestions and sources. Country and capital search, cultural readings and chart credits remain. |
| Quiz and suggestions | Titles repeated in the date and “Ideas for your next trip.” | Date, question and scoring rule. Travel ideas lead with preferences and costs. |
| Profile and friends | “Agree and continue” | “Allow automatic checks” and “Continue without automatic checks” follow the OpenAI disclosure. Invitations can be dismissed before sign-in. |
| About and privacy | “No analytics SDK or location permission.” | Expand Photos or reminders for access choices and on-device processing. |
| Journal and rankings | Duplicate first-visit actions and an account-switch alert | One Log visit action, a separate Photos choice and “Drag to reorder countries.” |
| Passport | “Your first stamp” and “Add a place you’ve visited to put it on your map.” | “Log a visit for your first stamp.” Photos stays beside Log visit. Reminders explain departure timing, home exclusion, background access and Lock Screen visibility. |
| Sharing and reviews | “Share with friends” for one recipient | “Send to a friend” explains revocation and external copies. Reviews show their audience before publication. |
| Photo suggestions | Three paragraphs before scanning | Explain on-device date and location checks, selection, private sync and manual entry. Scanning attaches no images. |

## Privacy checks

A guest journal has no verified owner. The app hides its contents until someone signs in and confirms ownership. The [backup](journal.md) binds to that account. Existing entries win conflicts. Visits, photos and eligible rankings queue for private sync. Imported notes, bookmarks and reading history stay local until edited.

There is no friend search endpoint or public directory. [Two-account checks](../backend/tests/private_account.sql) cover visibility, invitations, friend lists, standings and reviews. Editing a name or photo preserves the latest sharing choice across devices.

## Before release

- **App Review** may view discovery as independently usable under [5.1.1(v)](https://developer.apple.com/app-store/review/guidelines/). Demonstrate private sync and recovery. Arrange full demo account access privately. A friend link alone is insufficient. Under 2.1(a), a demo mode for legal or security constraints requires prior approval.
- **Legal links** need owner verification. No service Terms page was found. `/terms` returned 404. Confirm the applicable license and obtain an approved Terms URL if applicable. “App License” opens [Apple’s standard EULA](https://www.apple.com/legal/internet-services/itunes/dev/stdeula/). [Community guidelines](https://worldniche.app/community) stay separate. Neither link records consent.
- **Guest claims** remain in the [1.1.1 description](../metadata/version/1.1.1/en-US.json). Update future Store copy, privacy answers, [Privacy](https://worldniche.app/privacy), [Support](https://worldniche.app/support), [Security](https://worldniche.app/security), [deletion help](https://worldniche.app/delete-account) and invitation copy separately.
- **Hardware checks** follow [Passport and the private account migration](travel.md#local-setup). Verify Apple sign-in, revocation, recovery, deletion and background delivery with disposable test data.
- **Analytics** stays in [#30](https://github.com/RedaB2/WorldNiche/pull/30). Keep consent optional, separate and revocable. Exclude identifiers and private content.


## First launch and the tour

Session restoration runs alongside the globe. Restored accounts fade straight into the app. When signed out, the wordmark slips behind the rotating globe and settles above it. The preview, page indicator, Apple button and links arrive in sequence over about five seconds. Tap during the opening to finish early. Sign-in works as soon as its button appears.

Reduce Motion, VoiceOver, accessibility text sizes and pending invitations skip the sequence. The welcome screen uses example trips. Opening a Passport link while signed out queues it until sign-in. A sign-out clears both the presented Passport and the previous account’s pending links.

A new user sees the [travel replay](travel-replay.md) before this screen. After sign-in, their trips are in the Journal and they set up a profile. Later goes straight to Explore, and the last page offers the tour. Each tip highlights a real control on the current tab. Profile → Settings → Take the tour replays the guide on demand. An incoming invitation or daily quiz notification takes priority.
