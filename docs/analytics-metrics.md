# Reading the iOS dashboard

[Open the dashboard and configure access](analytics.md). The source badge says **Synthetic data** for the deterministic preview or **PostHog** for the private project. Preview events exist only in the browser. They never seed a project.

Use **Refresh** inside the dashboard to load a new snapshot. Opening a new tab or reloading a live page requires the owner launcher again. If the query exceeds the local event limit, the dashboard stops before displaying partial totals. Use the private provider console for a narrower query.

## Overview

Choose 7, 14, 30 or 60 UTC days ending today. Hover over a trend or focus a point with the keyboard to inspect the day. The dashed segment reaches **today so far**. For comparisons, prefer completed days. Release, audience, iOS and device filters apply before aggregation. Guest examples in the dashboard are synthetic. The app sends events only for opted-in accounts. The chart can also show daily sessions and counts of active actions.

| Metric | What counts |
| --- | --- |
| Daily active users | One pseudonym per UTC date with at least one meaningful interaction. |
| Weekly and monthly active users | Unique active pseudonyms over the last 7 or 30 UTC dates, inclusive. The trend uses earlier history even when showing only 7 days. |
| Sessions | Distinct pseudonym and session pairs with any event in the window. A session crossing midnight can count on two daily points but only once in the total. |
| Day 1, 7 and 30 retention | Of users whose target return date has ended within the selected range, the share active on that exact date. Day zero is their first active date observed in up to 90 days of filtered data. |
| Crash-free sessions | Share of observed sessions with no received fatal report. |

The [native event list](../apps/ios/WorldNiche/Models/AnalyticsEvent.swift) defines which actions qualify. Examples include spinning the globe, selecting a country from the library, requesting a quiz, opening Journal and saving a changed note. Launches, onboarding, passive Discover impressions, reminder opens and diagnostics alone do not qualify. Each event ID counts once even if delivery retries. Distinct actions retain their own counts.

The sample includes only opted-in activity. A pseudonym belongs to one device and identity period. Each new opt-in starts a separate period after account validation. Signing out or revoking consent ends it. The same person can count twice after a change or across devices. Session IDs rotate after 30 minutes of inactivity. Returns measure observed use within this history. A filter change or an older user first appearing in the window can change the apparent starting cohort. **N/A** means there was no denominator.

## Journeys

Select a journey to see its steps. A session can qualify once at each step in order, with intervening actions allowed. The denominator is sessions entering the first step within the filtered window. A session that starts earlier, crosses an identity boundary or continues outside the range can have incomplete steps.

| Journey | Start → outcome |
| --- | --- |
| Discovery | Discover → spin → open country → complete exploration |
| Atlas | Country library → select → open country |
| Quiz | Open quiz → submit → completion recorded |
| Journal | Journal → open note editor → save a change |
| Friends | Profile → request invitation → create invitation |
| Invitation | Open incoming link → accept invitation |
| Onboarding | Start → discoveries → friends → complete |

Invites sent and accepted belong to separate journeys. There is no sender-to-recipient join. A completed quiz says nothing about the answer. A saved note carries no country or note text. The onboarding funnel only sees people who opted in early enough.

**Next action** and **Common journeys** show the 12 most frequent consecutive pairs and triples in a session. The starting event menu filters both tables. The share divides occurrences by all occurrences of the first event, including those at session end. The sequence skips diagnostics and session starts. This can show how often a globe spin leads to a card tap without capturing raw gestures or recording screens.

## Reliability and activity

Compare reported crashes and nonfatal errors separately. Each rate divides affected sessions by all observed sessions. A session with three errors contributes three events and one affected session. A user with both a crash and a nonfatal error counts once in the combined affected total.

Select a group for counts by version, build, iOS and device, plus the latest occurrences. Errors group by operation and category. Crashes group by release, reported type and app instruction offset where present. Multiple underlying problems can share a group, especially with no offset. Use matching build symbols in PostHog for diagnosis. Some crashes arrive only after relaunch. Never reopening, withdrawing consent, interrupted uploads and queue limits can all reduce observed counts.

**Previous action** shows the last observed product event in the same filtered session before an issue. It may help reproduce an issue. The sequence alone cannot establish a cause.

**Activity** lists screen and action totals plus the last 50 observed events. Choose an event type to narrow the list. There are no per-person profiles in the dashboard. The local [metrics tests](../tools/analytics/metrics.test.mjs) exercise both examples and the full fixture with the same calculations as live mode.

## Future Passport integration

The app sends no travel events. After a separate privacy review, a possible funnel is Journal → open Passport → open editor. Use fixed action names at deliberate taps and classify activity in the native event list. Keep country, dates, visits, rankings, photo access, locations, reminders and sharing details out of telemetry. Avoid one event per imported or synced record.

Update the dashboard query allowlist, [journey definitions](../tools/analytics/metrics.mjs), fixture and tests together. Verify that importing previous guest entries produces no historical events. Recheck opt-out and account changes before enabling a new build.
