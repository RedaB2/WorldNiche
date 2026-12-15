# WorldNiche 2.0 screenshots

Each en-US set opens with Passport, Journal and Explore, followed by rankings, Where next?, postcards, friend stamps and the daily quiz. The [manifest](manifest.json) records the order within each display type. The upload files are the opaque sRGB PNGs under `en-US/<device>/screenshots/`. The full-resolution [native captures](source/) are inputs to the renderer. Each screenshot entry records SHA-256 for the poster and its corresponding source. The [iPhone preview](preview/README.md) has its own recording notes. App Store Connect processed all 24 posters and the preview for the 2.0 draft. The delivered checksums match the files here.

| Display | Capture | Poster |
| --- | --- | --- |
| [iPhone 17 Pro Max](en-US/iphone/screenshots/) | 1320 × 2868 | 1320 × 2868 |
| [iPhone Duo, unfolded](en-US/duo/screenshots/) | 2853 × 2007 | 2034 × 1398 |
| [iPad Pro 13-inch (M5)](en-US/ipad/screenshots/) | 2064 × 2752 | 2064 × 2752 |

## Render and check

Run from the repository root on macOS with Xcode installed.

```sh
swift marketing/app-store/2.0/render.swift
python3 marketing/app-store/2.0/screenshots.py
bash scripts/check.sh assets
```

The renderer uses the app logo, system serif and Passport Studio colors. It scales each capture proportionally and rounds the display corners. The iPad friend sheet extends past the bottom edge of the poster to show the complete list of stamps at a larger size. All text outside the screen is set by the renderer. No app controls or content are drawn over the capture.

For an intentional refresh, review every poster at full size and at listing size. Update the capture date in the manifest if appropriate. Run `python3 marketing/app-store/2.0/screenshots.py --update` to replace only screenshot entries, then recheck. The verifier checks that Passport comes first and that the order matches across devices. It verifies dimensions, unique hashes and opaque RGB encoding. It rejects exact reuse of 1.0 and 1.1 screenshots or captures. None of these steps uploads media.

## Capture notes

Use fresh iOS 27.2 simulators, Debug build **2.0 (23)** from `f4fe5aa`, light appearance, default text size and English (U.S.). Set the status bar to 9:41. The iPad uses the quiz fixture date via `xcrun simctl status_bar <UDID> override --time '2026-11-25T09:41:00.000-06:00'`. Dismiss the post-visit reminder offer with **Not now** if it appears. In Device Hub, set the Duo to Open before launching the app. Capture the active landscape display with `xcrun simctl io <UDID> screenshot --display=primary-1 --mask=ignored <file.png>`. Use `primary` for iPhone and iPad.

Launch the app with `-worldniche-skip-intro -worldniche-reading-fixture ready -worldniche-social-fixture <fixture>` for each group. The repository's [simulator fixtures](../../../apps/ios/WorldNiche/Services/Social/SocialUITestFixture.swift) supply test accounts, trip details, generated landscapes and intercepted responses. No sign-in, real photos or live recommendation requests are needed.

| Fixture | Views |
| --- | --- |
| `travel` | Passport (Lifetime), Journal (Timeline), Rank countries → Rank all, and the Japan visit’s postcard with the default pine map. On Duo, scroll to the bottom of the ranked list so all six entries and the instructions are visible. |
| `where-next-ranked` | Explore → Where next? → Allow. Wait for the simulated South Korea suggestion. |
| `passports` | Profile → Jun. Show the shared country stamps. |
| `quiz` | Explore at launch and Explore → Daily quiz. Leave the question unanswered. |

The iPad Passport and ranking show a longer synthetic history to fill the larger display. Start with the seven `travel` visits and add trips to Canada, Mexico, Peru, Portugal, Spain, Italy, Greece, Türkiye, Kenya, Vietnam, India and Australia. Use October, June and February of each year from 2022 back through 2019, with durations cycling from four through eight days. This makes 18 countries and 19 visits. Use **Rank all** in Journal. The original fixture supplies the two most recent visits and the illustrated thumbnails. All additions were local to a disposable simulator.
