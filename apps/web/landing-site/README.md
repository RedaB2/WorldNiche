# WorldNiche landing page

Serve `index.html` at `/` and the static site at `/landing/`. The invitation router and Apple association document have separate routes. See [deployment](../../../docs/deployment.md) for the package and checks.

## Passport

The homepage and social card lead with Passport and omit release numbers and pricing. The hero pairs Watch preview with the [App Store badge](https://apps.apple.com/app/id6824807927). Download buttons in the header and below the quiz open the same listing. The [update guide](https://worldniche.app/support#update) stays in Support. Preserve the original [Apple badge](https://developer.apple.com/app-store/marketing/guidelines/) with its 48px height and 12px clear space. The page uses no analytics or cookies.

## Media inventory

The screens and recordings come from the simulator build of `f4fe5aa` (PR #52). The capture used the Debug social fixtures and the ready reading fixture. The only fixture adjustments were synthetic visit dates, notes, rankings and the two credited CC0 photos already in the website media. Keep real accounts, invitations and local configuration out of captures. Keep originals and review evidence in ignored `outputs/`.

| Assets under `assets/` | Source and use |
| --- | --- |
| `passport.webp`, `worldniche.jpg` | Passport replaces the Explore and quiz cover. The 1200 × 630 social card uses the same screen and coastal artwork. |
| `log.webp`, `journal.webp`, `postcard.webp` | Log visit, timeline and photo postcard in the travel fixture. |
| `ranking.webp` | Country stamps on the Journal strings in 2.0.1, from `-worldniche-journal-fixture travel` on an iPhone 18 Pro simulator. |
| `discover.webp`, `country.webp` | Explore with Where next? and Morocco’s country guide. Source links are in the story and credits. |
| `friends.webp` | Jun’s country stamps and totals from the passports fixture. No invitation is redeemed. |
| `duo-passport.webp`, `duo-journal.webp`, `duo.webp` | Separate captures of the unfolded 2853 × 2007 inner display. |
| `app-demo.mp4`, `duo-demo.mp4` | Separate, silent, fast-start H.264 simulator recordings at 660 × 1434 and 960 × 676. Log a visit, see the new stamp count, open Journal, rank countries and return to Explore. |
| `app-poster.jpg`, `duo-poster.jpg` | First frames of the matching recordings. Both replace the earlier globe and culture demos. |
| `friend-ari.webp`, `friend-sam.webp` | 256px copies of the original iOS onboarding portraits. The 12% downward placement fills the circles. |
| `hand-phone.png`, `hand-duo.png` | Original illustrated 1024 × 1536 frames. Preserve the phone bleed and separate Duo screen mask. CSS scales only the decorative Duo frame horizontally to match the recording. |
| `essaouira*.webp`, icons, logos, store badge | Existing coastal illustrations and brand assets. Invitation links still use the opaque app icon. |

The invitation illustration plays once when visible, then offers replay. Reduce Motion keeps it connected. The movie dialog opens on the chosen device and loads the Duo recording only after selection. Closing it stops both players. Each device remembers manual pause. Reduce Motion requires an explicit play choice and enabling it during playback pauses both previews. On failure the selected video has native controls and a direct link. Without JavaScript, the movie links open the recordings directly and every travel chapter and Duo screen remains visible.

Run `bash scripts/check.sh web` and `npm --prefix apps/web run build:vercel`. Check phone and desktop sizes, landscape, keyboard and swipe navigation, 200% zoom, both appearances, playback failure and live motion changes. Verify controls stay visible in both video masks. The package checks exact asset bytes and video range requests.
