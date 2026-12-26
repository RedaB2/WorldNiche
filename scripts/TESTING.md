# Testing WorldNiche

Run `bash scripts/check.sh all` for the six local suites. This includes the standalone Swift programs and disposable database. Simulator scenarios are separate. See [native CI](../docs/deployment.md#native-ci) for the hosted and local split.

## Good tests

This review covers the 30 days ending December 26, 2026 at 03:35 UTC. A fix reference identifies the change that addresses the failure. Several tests and fixes landed together. Keep these behaviors when simplifying fixtures or replacing an assertion. Preserve other unique privacy, security, compatibility, provider attribution and accessibility coverage too.

| Test | Failure | Evidence |
| --- | --- | --- |
| QuizReminderUITests.testFirstLaunchQuizReminderPermission (formerly in DailyQuizUITests) | The launch reminder could disappear before a choice. | PRs [#27](https://github.com/RedaB2/WorldNiche/pull/27), [#28](https://github.com/RedaB2/WorldNiche/pull/28), [3ec15e1](https://github.com/RedaB2/WorldNiche/commit/3ec15e1df2fc9e663b55dae0b68d14012895d881), [afbbdbc](https://github.com/RedaB2/WorldNiche/commit/afbbdbcbcc79894993b87ecc2c5b30c599110f2d) |
| AccountGateUITests.testSyntheticDeletionRequiresConfirmationThenLocks | Settings outlived the deleted session. | PR [#31](https://github.com/RedaB2/WorldNiche/pull/31), [ca27fb4](https://github.com/RedaB2/WorldNiche/commit/ca27fb4498c97837b076b999e3535cbc5a7d5431) |
| travel_visits.sql and travel_reviews.sql | A ranking query used an ambiguous column. | Dec 11, [67c93f1](https://github.com/RedaB2/WorldNiche/commit/67c93f19989f97b24a3ceb2c8f4ebf6eca16b7a0) |
| PhotoChecks, camera details stripped | A sanitized photo retained camera metadata. | Dec 11, [5133dce](https://github.com/RedaB2/WorldNiche/commit/5133dce2fe2601a3e6397a35704666c067ef4331) |
| TravelChecks.checkRankingConflictWithPendingDeletes | Two devices disagreed on the order after another visit arrived. | Dec 12, [b886ad9](https://github.com/RedaB2/WorldNiche/commit/b886ad9be3b96cf7fb8ca8f93f154fa16218fb00) |
| SocialChecks.completedSetupSecondaryFailures | A secondary sync failure reopened profile setup. | Dec 12, [2acc011](https://github.com/RedaB2/WorldNiche/commit/2acc0113d3c992bec01b1e474cc8c3136337df02) |
| SuggestionChecks, shared edition cycle | The spin added destinations beyond the approved list. | Dec 13, [317f7b7](https://github.com/RedaB2/WorldNiche/commit/317f7b73dc31d9a6095c049f6b7a7c01458575c5) |
| PassportStudioUITests.testScrollFromPreviewToShareWithLargeText | A swipe on the preview could not reach Share. | Dec 13, [569dfd0](https://github.com/RedaB2/WorldNiche/commit/569dfd0d54055c5b9bca04abe7a0e90c015094e7) |
| AccountGateUITests.testAppleOnlyColdStartAndLegalLinks, testAppleOnlySignInAndLinksAtAccessibilitySize, testCancellationAndFailureStayLocked, testMissingConfigurationKeepsLegalAccess, testWarmAndPendingInvitationCannotBypassSignIn | A launch interaction lock blocked sign-in and legal controls on Duo. | Dec 14, [f475a0d](https://github.com/RedaB2/WorldNiche/commit/f475a0d1a43f2837fe6dac27b353c7f282d98406) |
| IntroUITests.testWelcomeAndGuidedTour | The first tap failed to advance the preview. | Dec 14, [aa3ad20](https://github.com/RedaB2/WorldNiche/commit/aa3ad20745b910841603a46d35f9227b52299ff2) |
| LocalShareUITests.testPostcardUsesOnlySelectedMemoryText | The excerpt picker dismissed before Add. | Dec 16, [0866da1](https://github.com/RedaB2/WorldNiche/commit/0866da1fddbcfc6a4d003227ff30d624d70698e6) |
| ProfileSetupUITests.testProfilePhotoStaysWhenReturningToTheTab | The photo disappeared when returning to Profile. | Dec 23, [3196e33](https://github.com/RedaB2/WorldNiche/commit/3196e3326536a137572ac584a24baccff79b2f68) |
| ProfileSetupUITests.testPullHangsBothStampsAndClosesAgain | The portrait grew while the scroll settled. | Dec 23, [4ba9967](https://github.com/RedaB2/WorldNiche/commit/4ba99676ee8716d77f0b383e1664d458ad541a14) |
| ReplayChecks.geography | Antigua and Barbuda had no drawable outline. | Dec 24, [61f0b8c](https://github.com/RedaB2/WorldNiche/commit/61f0b8c10e943587e6b7404387218c7e8d61b76b) |
| SocialChecks.replayRecovery and ReplayChecks.recovery | Drafts could cross accounts after an offline first pull or lose an import choice on relaunch. | Dec 24, [9536b20](https://github.com/RedaB2/WorldNiche/commit/9536b20a7c668675a2dd6040e1ffe92a4d4716a5) |
| JournalLineUITests.testPageKeepsItsCountryWhenItsStarsDrop | Changing stars switched the selected country. A temporary probe caught it first. | Dec 24, [a2dc993](https://github.com/RedaB2/WorldNiche/commit/a2dc9930f668a8027cbeb1af103445d0a7d73a9d) |
| InventoryTests.test_unmapped_and_missing_tests_fail_even_when_count_matches | Five new Journal methods were missing from CI routing. | Dec 24, [5622f96](https://github.com/RedaB2/WorldNiche/commit/5622f9662f25fbe08d54c58bb02508765918dcc6) |

## Keep, trim and delete

The review covered 105 test and harness files. The decisions below apply to the pre-change suite. Keep every case outside the listed cuts, including the good tests above. A test can still protect an important boundary even if no failure appeared in the available history.

| Area | Files | Decision |
| --- | ---: | --- |
| Swift logic | 26 | Trim duplicate Apple request checks, the second production post-visit run and repeated globe calculations. Keep distinct schedules, event rates, recovery paths and the photo privacy checks. Require the input photo to contain the private fields. |
| Simulator UI | 20 | Keep all scenarios. Delete checks for retired email recovery, old labels and missing buttons. Keep the active Apple gate, legal links, privacy choices, profile saves and replay results. |
| Website | 13 | Delete the catalog minimum-only case and the prelaunch wording blacklist. Trim old copy and duplicate preview checks. Keep the real publication gate, disclosures, downloads, sizing and playback behavior. |
| Database | 30 | Keep the security and migration cases. Trim fixed sleeps and duplicate transaction drivers. Require evidence of lock contention before releasing the first transaction. |
| Edge Functions | 7 | Keep the distinct authorization, provider failure, deletion, moderation and data isolation cases. |
| Automation and analytics | 9 | Delete the unused smoke grouping and arbitrary count checks. Test local suite selection directly. Keep exact inventory, failure propagation, consent and release checks. |

Use the same Swift inventory locally and in CI. Run every suite locally with `bash scripts/check.sh swift`. The disposable PostHog crash probe remains separate.

When the Mac locks, fully protected files become inaccessible. The local check command compiles [a fixture override](../apps/ios/Tests/LocalFixtureStorage.swift) into six command-line test programs so they can still write and reopen their synthetic data. Those programs use protection until first user authentication and still exercise atomic writes, file permissions and recovery. CI, simulator builds and the app use the original Foundation protection options. To exercise those options on an unlocked Mac, run `CI=true bash scripts/check.sh swift`.
