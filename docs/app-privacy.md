# App Privacy

Reconciled on October 29, 2026 for build 8. All twelve categories were published in App Store Connect on October 29, 2026 and verified in the browser as published by Reda Boutayeb.

All twelve categories use **App Functionality**, are **linked to the user**, and are **not used for tracking**. Optional account features still count as collection. Operational records can be correlated with authenticated requests, so they are not declared anonymous.

| Apple category | What WorldNiche or its providers process |
| --- | --- |
| Name | Chosen display name and a name shared by Sign in with Apple |
| Email Address | Apple sign-in address or private relay address; support correspondence |
| Coarse Location | Approximate country or region derived from an IP address in infrastructure logs, not GPS |
| Contacts | The in-app friend graph, invitations and blocks, not the device address book |
| Photos or Videos | Optional profile photos and moderation submissions |
| Customer Support | Help requests, reports and related correspondence |
| Other User Content | Private journal notes and optional report details |
| User ID | Authentication, profile and social account identifiers |
| Device ID | Journal sync identifier and optional quiz reminder installation and APNs token |
| Product Interaction | Explored countries, bookmarks, exploration dates, quiz answers and reminder delivery status |
| Performance Data | Infrastructure request duration and operational performance records |
| Other Diagnostic Data | Authentication/API errors and related service diagnostics |

The release privacy manifest declares the same twelve categories. It also declares the app's own UserDefaults use under reason CA92.1. There are no tracking domains, advertising identifiers or analytics SDKs. Guest journals and on-device companion conversations are not uploaded by WorldNiche. Signed-in notes and bookmarks sync privately regardless of friend-sharing preference.

The [public privacy policy](https://worldniche.app/privacy) describes account collection, moderation consent, provider requests, IP-derived approximate location, operational logs and deletion limits. Site version 15 was published and checked live. The app's About and Settings text names Global Voices as the replacement news provider. Earlier betas still use the previous source until updated.

Sources used for the classification: [Apple's App Privacy definitions](https://developer.apple.com/app-store/app-privacy-details/), [Supabase log documentation](https://supabase.com/docs/guides/platform/logs), and [Supabase log field reference](https://supabase.com/docs/guides/observability/log-field-reference). Revisit these answers whenever collection, providers or purposes change. Published labels do not replace the remaining release checks in [App Store readiness](app-store-readiness.md).

## Next release review

The integrated project links the PostHog SDK with collection disabled. The draft manifest and [analytics release gate](analytics.md#release-gate) need review alongside public disclosures and App Store answers before any approved build can offer opt-in analytics.

The table above records the previous release. The account branch requires Apple sign-in for access and separates private sync from optional friend profiles. Review account fields, migration, private photos, sharing defaults and the [release copy checklist](account-ux-audit.md#before-release) before submission.

Optional photo matching uses only permitted Photos metadata while the review is open. Source photo identifiers, coordinates, raw capture dates and unconfirmed suggestions stay on device.

Post-visit reminders require a chosen home country and explicit opt-in before requesting or using approximate location while the app is open. Background checks require a separate opt-in and Always access. On-device matching can suggest the country just left, excluding home. A Lock Screen preview may name the country. No visit is logged automatically.

WorldNiche never saves or transmits the coordinates. Local reminder data includes an owner marker, home and current country codes, country changes and timing, and up to six unconfirmed reminders. Each is available for review for seven days from its due time. The next app run or check removes expired entries. Opting out or changing accounts clears this data.

See [travel privacy and rollout checks](travel.md). Reassess the signed-in journal, rankings, photos, reviews and friend postcards for the next release before changing the published disclosures.

## Where next? activation review

The quiz and ordinary globe spins work on device. Before enabling [optional AI picks](where-next.md#privacy-and-refresh), review the public moderation-only language, account-linked personalization purposes, Apple disclosures, retention and withdrawal. This feature needs its own consent. It sends a bounded profile through WorldNiche to OpenAI. Confirmed visits can contribute country codes, including visits added from Photos. Photo dates, unconfirmed suggestions, media, notes and other people’s shared stamps stay out of the profile. No public disclosures change with this branch.
