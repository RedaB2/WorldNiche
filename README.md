<picture>
  <source media="(max-width: 600px)" srcset="docs/images/worldniche/cover-mobile.webp">
  <img src="docs/images/worldniche/cover.webp" width="100%" alt="WorldNiche. A little more world, every day. Preview of Morocco on the globe and a travel journal from Essaouira.">
</picture>

<p align="center">
  <a href="https://worldniche.app">worldniche.app</a> ·
  <a href="https://apps.apple.com/app/id6824807927">App Store</a> ·
  <a href="https://github.com/RedaB2/WorldNiche/releases">Releases</a>
</p>

**WorldNiche** is a travel journal and globe for iPhone and iPhone Duo. Explore 195 countries through stories, music and a daily quiz.

**[Preview WorldNiche 2.0](https://worldniche.app)** to see Passport stamps, trip rankings and postcards. The update requires Sign in with Apple. [Moving from 1.x?](https://worldniche.app/support#update) Keep the app installed on the device with your journal.

## A postcard from Essaouira

[Which country has Rabat as its capital?](docs/images/worldniche/quiz.webp) The globe turns to [Morocco](docs/images/worldniche/country.webp). Read how one earthen wall surrounded the whole village of Ait-Ben-Haddou, then open the UNESCO source.

Country readings work offline. Music loads separately from Apple Music charts or, where available, Tuneping’s local radio charts.

Exploring Morocco leaves your Passport unchanged. To add a stamp, choose **Log visit** after a trip to Essaouira or confirm a suggestion in **Find visits in Photos**. The scan runs on your device without uploading photos.

<img src="docs/images/worldniche/duo-passport.webp" width="100%" alt="Passport on an unfolded iPhone Duo. A map of six countries sits beside six stamps. Two trips to France bring the total to seven visits.">

Your [journal](docs/images/worldniche/duo-journal.webp), attached photos and [country ranking](docs/images/worldniche/ranking.webp) sync privately with your account. Choose a photo and a greeting to make a [postcard](docs/images/worldniche/postcard.webp).

A friend profile is optional. Opening a new Passport invitation can connect both profiles and share country stamps and an exploration count. Your reading history, bookmarks and notes stay private.

<details>
<summary>Why WorldNiche?</summary>

On a drive with friends, we started talking about a country whose culture I knew almost nothing about. I built WorldNiche to change that, a little each day. In LA, it feels like everyone wants to be niche. Knowing about the world shouldn’t be.

</details>

## Working on WorldNiche

Open [WorldNiche.xcodeproj](apps/ios/WorldNiche.xcodeproj) in Xcode 27 and select the **WorldNiche** scheme. The checked-in configuration stops at sign-in. [Simulator tests](apps/ios/WorldNicheUITests) use synthetic accounts.

- [iOS](apps/ios) uses Swift 6, SwiftUI and SceneKit. [Country readings](apps/ios/WorldNiche/Resources) ship with the app. Ask Niche runs locally on devices that support Apple Intelligence.
- [Web](apps/web) serves the site, invitations and fact updates. Merges to `main` publish through Vercel.
- [Backend](backend) uses Supabase Auth, PostgreSQL row-level security and private Storage. OpenAI supports optional [profile moderation](docs/moderation.md) and [personal travel picks](docs/where-next.md). The [travel and account migrations](docs/travel.md#local-setup) and iOS release are separate deployment steps.

Install Python 3 and Gitleaks, then enable the commit guard and run the local checks.

```sh
git config core.hooksPath .githooks
bash scripts/check.sh private
bash scripts/check.sh assets
```

Run the relevant [check suites](scripts/check.sh) for code changes. Test native UI changes on a phone and an unfolded Duo.

[Local setup](docs/local-workspace.md) · [Architecture](docs/architecture.md) · [Handoff](docs/handoff.md) · [Deployment](docs/deployment.md) · [Listing assets](marketing/app-store)
