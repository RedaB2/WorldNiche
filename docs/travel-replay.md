# Travel replay

A globe flies through someone's trips and ends on their totals. New people see it before they have an account. Everyone else opens it from **Passport → Replay my travels**, for any year or all time.

## New people

1. **Welcome.** *Every trip you've ever taken.* **Show me my world** asks for Photos access. **Skip** goes to Sign in with Apple.
2. **Building.** Photo locations and dates are checked on the device while the globe collects a few of the pictures.
3. **Replay.** It ends with **Continue with Apple**, **Edit trips** and **Watch again**. Nothing can be shared yet.
4. **Journal.** Trips from the replay appear under **Not rated yet**. Return visits share one country stamp and keep any stars already given. Tap the stamp to see the visits or set its stars.
5. **Profile.** Name and portrait, then two favorite countries, then the profile check choice. **Later** skips all of it.
6. **Share.** **Share my replay** appears once the profile is done.

A pending invitation always comes first. Someone who has signed in on the device before, or still has a guest journal there, goes straight to the sign-in screen. That screen keeps a link back to the replay.

## What happens when

| Case | Result |
| --- | --- |
| No access, no trips or a failed search | A short message, then sign-in |
| App closed before sign-in | Trips stay on the device for seven days. They are excluded from backups. |
| Someone signs in | The list belongs to that account from then on. If another person signs in, it is deleted. |
| **Add my trips to my Journal** turned off | Watching again or editing trips keeps this choice. Sign-in deletes the list without saving any visits. |
| New account, or an account with an empty Journal | Every trip is saved after the first completed sync |
| Account that already has trips, connected friends or an earlier guest journal | Only trips that aren't there yet are offered. Nothing is added without a tap. The offer survives closing the app. |
| Guest journal waiting on this device | That decision comes first |
| Offline at sign-in | Trips wait for the next completed sync of the same account |
| App deleted and installed again | The welcome returns if the device has no session. Signing in restores the Journal and nothing is added twice. |
| Account or local data deleted | The trip list and any exported video are deleted |

## Trips and length

`ReplayTrips.find` turns photo days into trips. Two stays in one country count separately after 90 days without photos there. A country is treated as home only with at least 45 photo days, more than half of all photo days, and a span of 180 days or longer. The country the phone is set to counts as home as soon as it has the most photo days, so a new phone with only photos from home doesn't invent a trip. Home and very short stops can be added in **Edit trips**.

The replay never grows with the number of trips. It stops at up to nine places and passes the others in flight, with a counter and every country lit. The full version lasts at most about 31 seconds. The shared video lasts at most 15 seconds, with up to four stops. Short lists end sooner.

## Video

`ReplayVideo` draws the same frames as the screen into a 1080 by 1920 H.264 file at 30 frames per second with synthesized sound. The WorldNiche mark stays under the year and moves to the top at the end. The share screen names every stop and counts the pictures. **Show my photos** removes the pictures and the speaker button removes the sound. The file is replaced on each export and deleted on sign-out.

Drawing uses Core Graphics. There are no shaders, so no Metal toolchain is needed.

## Privacy

Photos are read on the device. The replay shows pictures from the trips it stops at. The opening uses a few recent pictures that have a location. Neither uses screenshots or downloads originals from iCloud. Coordinates, capture times and photo identifiers are not saved. Before sign-in, countries and dates stay on the device. Afterward they are ordinary private visits. See [app privacy](app-privacy.md).

## Checks

`bash apps/ios/Scripts/test_replay.sh` covers trip finding, length up to thousands of trips, the camera and every way trips can reach a Journal. `ReplayUITests` covers both flows on a phone and an unfolded Duo.

Simulator arguments: `-worldniche-replay-fixture first` shows the welcome. Combine it with `-worldniche-social-fixture gate-new` for a new account, `gate-history` for an account with trips, or `gate-again` to relaunch without resetting. `-worldniche-photo-hints world` supplies nine synthetic trips, and `crowded` supplies 400. Without it the simulator's photo library is searched.

Only the button hit test passes `-worldniche-replay-hold-for-skip`. It holds playback until Skip is tapped, including after Watch again, so a missed tap cannot pass by waiting out the replay. The 400-trip timing test runs at normal speed.
