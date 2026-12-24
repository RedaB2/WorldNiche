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

## WorldNiche 2.0 privacy review

The table above is historical. The 2.0 [privacy manifest](../apps/ios/WorldNiche/Resources/PrivacyInfo.xcprivacy) and [website policy](../apps/web/landing-site/privacy.html) describe the new build. Editing those files does not change App Store Connect. Before public submission, reconcile the archived privacy report with the [Apple data types and purposes](https://developer.apple.com/app-store/app-privacy-details/) and the [release copy checklist](account-ux-audit.md#before-release).

The 2.0 beta links PostHog with collection disabled. The draft manifest also covers Analytics and Crash Data. Follow the [analytics release gate](analytics.md#release-gate) before enabling collection.

### Accounts, travel and sharing

- Apple sign-in is required. Friend profiles remain optional. Earlier guests can choose to import their own data. Visits, photos and rankings then queue for private sync. Imported notes, bookmarks and reading history stay local until edited.
- The [travel replay](travel-replay.md) finds trips and displays some library pictures on the device before sign-in. Countries and dates wait locally for up to seven days and are saved to the Journal after sign-in, unless the person turns that off. The replay never uploads pictures. A video leaves only through the iOS share sheet.
- Stars a person gives a country count toward its average without a name. The average appears once three travelers have rated the country. Ratings saved on visits before this version are not sent. Clearing the stars, or deleting the last visit to the country, removes them. See [Travelers’ average](travel.md#travelers-average).
- Adding photos to a visit reads the photo library on the device and only after the person taps to add them. To find the ones from the trip, it compares the dates and places of photos on the device. It keeps and sends none of that. Only the chosen photos are opened in full, stripped of metadata and stored privately. Nothing else is uploaded.
- Photo matching runs locally. Source photo identifiers, coordinates, capture timestamps and unconfirmed suggestions stay on device. Selected countries and confirmed calendar dates, including corrections to existing visits, become ordinary private journal data. Explicitly attached photos sync separately and count under Photos or Videos.
- The [Friends migration](travel.md#friend-passports) ends access to reading history even on older clients. New profiles begin with quiz and postcard sharing off. Preserve existing choices. New connections share synced countries and a total exploration count when the recipient opens a new invitation in the app with a signed-in friend profile. Removing or blocking a friend ends access. Older connections retain their existing individual grants. Signed-in readers can see a published review without the author’s name or photo. A moderator checks written tips.
- [Passport link](passport-sharing.md) creation and previews start disabled. After activation, anyone with the URL can see the selected countries and design for up to seven days. Revocation stops new reads. Copies and cached previews may persist. Keep link tokens out of logs. Photos and selected memory excerpts can leave through the iOS share sheet and are excluded from friend stamps and link previews.

Post-visit reminders require a chosen home country and explicit opt-in before requesting or using approximate location while the app is open. Background checks require a separate opt-in and Always access. On-device matching can suggest the country just left, excluding home. A Lock Screen preview may name the country. No visit is logged automatically.

WorldNiche never saves or transmits the coordinates. Local reminder data includes an owner marker, home and current country codes, country changes and timing, and up to six unconfirmed reminders. Each is available for review for seven days from its due time. The next app run or check removes expired entries. Opting out or changing accounts clears this data.

### Where next?

General OpenAI picks use only the public country catalog. With a visit or saved style, Where next? offers permission on the first spin. After approval, travel style, visited countries and the Journal ranking inform each refresh together. An existing style or ranking alone grants no permission to send travel information to OpenAI. Following [Apple guideline 5.1.2(i)](https://developer.apple.com/app-store/review/guidelines/#data-use-and-sharing), the app asks separately before sending [personalized requests](where-next.md#privacy-and-refresh). Before agreeing, open **AI partner & data** in the prompt to see the recipient and shared fields, or **Privacy policy** for the complete policy. Automatic profile checks also have their own permission.

The manifest adds [Product Personalization](https://developer.apple.com/documentation/technotes/tn3184-adding-data-collection-details-to-your-privacy-manifest) to four linked categories. None is used for tracking.

| Category | How personalization uses it |
| --- | --- |
| User ID | WorldNiche associates permission, usage limits and cached picks with the account. OpenAI receives no account, session or device ID. |
| Coarse Location | Confirmed countries from visits, including those added from Photos, can influence the eligible country list. Recorded cities, photo coordinates and reminder locations stay out of recommendations. |
| Other User Content | Travel style choices, interests, budget tier, the full ordered list of ranked countries, repeat visits, rounded ratings and trip highlights can influence picks. Private notes, photos and exact dates stay out. |
| Product Interaction | Likes and passes can influence ranking and exclusions. Daily quiz answers and friends’ stamps stay out. |

Personal picks expire after seven days. Withdrawal clears them locally and at the service when connected. Another offline device may retain picks until reconnection or expiry. Attempts count toward a 24-hour limit even after deletion removes the account association. The provider request uses `store: false`. [OpenAI’s data controls](https://developers.openai.com/api/docs/guides/your-data) describe default abuse monitoring retention of up to 30 days and limited exceptions.
