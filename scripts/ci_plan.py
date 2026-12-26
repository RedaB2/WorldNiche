"""Select Swift suites and compilation for development, plus hosted UI tests for releases."""
from concurrent.futures import ThreadPoolExecutor
import argparse
import json
import os
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[1]
APP = "apps/ios/WorldNiche/"
UI = "apps/ios/WorldNicheUITests/"
# The PostHog crash probe requires a disposable local simulator and is never a logic suite.
LOGIC = {
    "globe", "intro", "replay", "journal", "avatars", "readings", "feeds", "social", "analytics",
    "guest_import", "travel", "ratings", "suggestions", "photos", "photo_countries", "photo_scan",
    "trip_photos", "post_visits", "post_visit_queue", "reminder_offers",
}


def swift_suites(root):
    scripts = {p.stem[5:]: p for p in (root / "apps/ios/Scripts").glob("test_*.sh")}
    scripts.pop("posthog", None)
    unknown = set(scripts) - LOGIC
    missing = LOGIC - set(scripts)
    if unknown or missing:
        raise ValueError(f"Review Swift suites. Unmapped {sorted(unknown)}, missing {sorted(missing)}")
    return scripts


# A production logic edit also needs an app compile. Standalone test edits do not.
LOGIC_INPUTS = {
    "Models/CountryFeed.swift": "feeds",
    "Models/IntroProgress.swift": "intro social",
    "Models/GlobeInteraction.swift": "globe",
    "Models/PhotoCountryIndex.swift": "photo_countries photo_scan",
    "Models/PhotoCountryScan.swift": "photo_scan trip_photos travel replay social",
    "Models/TripPhotoSearch.swift": "trip_photos",
    "Models/PhotoVisitReview.swift": "travel replay social",
    "Models/JournalCountry.swift": "travel replay social",
    "Models/JournalStrings.swift": "travel",
    "Models/CountryRatings.swift": "ratings travel social replay",
    "Models/TravelSuggestions.swift": "suggestions social",
    "Models/TravelStyleCatalog.swift": "suggestions social",
}
# Include consumers as well as the view itself. Unlisted dependencies are broad by default.
AREAS = {
    "Views/AtlasView.swift": "globe reading",
    "Views/WorldGlobeView.swift": "globe",
    "Views/Replay/FirstProfile.swift": "onboarding replay profile analytics",
    "Views/Replay/ReplayWelcome.swift": "onboarding replay account analytics",
    "Views/Replay/TravelReplayView.swift": "replay travel",
    "Views/Replay/ReplayBuilder.swift": "replay photo",
    "Views/Replay/ReplayPlayer.swift": "replay",
    "Views/Replay/ReplayShow.swift": "replay",
    "Views/Replay/ReplayPainter.swift": "replay",
    "Views/Replay/ReplayLayout.swift": "replay",
    "Models/TravelReplay.swift": "replay account",
    "Models/ReplayWorld.swift": "replay globe",
    "Models/ReplayTripFinder.swift": "replay photo travel account",
    "Models/FirstReplay.swift": "replay onboarding account travel",
    "Services/ReplayPhotos.swift": "replay photo",
    "Services/ReplaySound.swift": "replay",
    "Services/ReplayVideo.swift": "replay",
    "Views/CountryDetailView.swift": "reading journal",
    "Views/CountryExplorationView.swift": "reading friends",
    "Views/CompanionView.swift": "reading",
    "Services/CompanionService.swift": "reading",
    "Services/DiscoveryFeedService.swift": "reading",
    "Services/CountryReadingFixture.swift": "reading",
    "Services/HistoricalFactCatalog.swift": "reading",
    "Models/CountryReadingProgress.swift": "reading journal",
    "Resources/historical-facts.json": "reading",
    "Resources/apple-music-storefronts.json": "reading",
    "Resources/GlobeCountries.geojson": "globe replay",
    "Views/FriendInvitationView.swift": "friends reading",
    "Views/FriendPassports.swift": "friends travel reading",
    "Views/FriendStampComposer.swift": "friends travel",
    "Views/ProfilePhotoAvatar.swift": "profile photo",
    "Views/ProfileView.swift": "profile friends settings analytics",
    "Views/ProfileStampShelf.swift": "profile friends photo travel",
    "Views/ProfileStringPage.swift": "profile friends photo travel",
    "Views/AnalyticsPreferences.swift": "analytics settings",
    "Services/Social/AvatarPhotoProcessor.swift": "profile photo",
    "Views/DailyQuizView.swift": "quiz permission settings",
    "Models/DailyQuiz.swift": "quiz",
    "Resources/daily-quiz.json": "quiz",
    "Services/QuizNotifications.swift": "quiz settings permission",
    "Models/ReminderOfferPolicy.swift": "quiz settings permission",
    "Views/JournalView.swift": "journal",
    "Views/SettingsView.swift": "settings permission",
    "Views/TravelJournalView.swift": "journal travel",
    "Views/DiscoveryLibrary.swift": "journal travel",
    "Views/PassportView.swift": "travel photo replay",
    "Models/PassportSummary.swift": "travel replay account",
    "Views/VisitEditor.swift": "travel journal",
    "Views/VisitPhotos.swift": "travel photo",
    "Views/PhotoCountryReview.swift": "travel photo",
    "Views/SuggestionsView.swift": "travel",
    "Views/JournalLine.swift": "journal travel",
    "Views/StringParts.swift": "journal profile friends travel",
    "Views/CountryPage.swift": "journal travel photo",
    "Views/CountryStars.swift": "journal travel",
    "Views/LibraryPhotoPicker.swift": "photo travel",
    "Services/PhotoLibrarySource.swift": "photo travel",
    "Services/TripPhotoLibrary.swift": "photo travel",
    "Services/Social/JournalUIFixture.swift": "journal travel photo",
    "Views/FriendsPostcardsView.swift": "travel friends",
    "Views/PostcardComposer.swift": "travel friends",
    "Views/PostVisitSettings.swift": "travel settings permission",
}
SWIFT_FOR_AREA = {
    "reading": "readings feeds", "globe": "globe", "onboarding": "intro replay", "replay": "replay", "account": "social guest_import", "journal": "journal social",
    "profile": "avatars social", "friends": "social", "settings": "social", "quiz": "social reminder_offers",
    "permission": "social reminder_offers post_visits post_visit_queue", "travel": "travel ratings suggestions",
    "photo": "avatars photos photo_scan photo_countries trip_photos", "analytics": "analytics",
}
TEST_AREAS = {
    "AdaptiveLayoutUITests": "globe reading profile", "ReplayUITests": "replay onboarding",
    "CountryLocationUITests": "globe", "WorldNicheUITests": "settings profile friends",
    "PostVisitUITests": "permission travel", "RankingSyncUITests": "travel",
    "JournalLineUITests": "journal travel photo",
}
# Linux still runs secret, site, listing and backend security/contract checks on every event.
LINUX = ("docs/", "licenses/", "marketing/", "metadata/", "tools/analytics/",
         "backend/tests/", "backend/scripts/", "backend/supabase/templates/",
         "backend/supabase/functions/moderate-profile/", "backend/supabase/functions/quiz-reminders/")
LINUX_FILES = {"README.md", "AGENTS.md", "backend/package.json", "backend/package-lock.json",
               "backend/supabase/configure_profile_checks.sql", "backend/supabase/configure_quiz_reminders.sql"}
SENSITIVE = re.compile(r"sign(?:In|Out)|isSignedIn|session|delet(?:eAccount|ionPending)|clearLocalData|"
                       r"revoke|exportMyData|appleAuthorization|removeAll\(|eraseAll|accessToken", re.I)
NOTIFICATIONS = re.compile(r"remind|notification|requestAuthorization", re.I)


def all_native(groups, suites, *, run_ui):
    """Compile and run every Swift suite. Only full runs boot disposable phones."""
    tests = set().union(*(ids for group, ids in groups.items() if group != "local")) if run_ui else set()
    return {"swift": sorted(suites), "build": True, "ui": sorted(tests),
            "deny": sorted(tests & groups["permission"]), "diagnostic": False}


def plan(changes, groups, suites):
    """Development checks for (status, path, changed Swift lines). Never print untrusted paths."""
    swift, areas, reasons = set(), set(), set()
    build = False
    if not changes:
        return all_native(groups, suites, run_ui=False), ["Empty comparison"]
    for status, path, lines in changes:
        if path == "backend/supabase/functions/quiz-reminders/sender.ts":
            areas.update(("quiz", "permission"))
            reasons.add("APNs payload contract")
            continue
        if path in LINUX_FILES or path.startswith(LINUX):
            reasons.add("Documentation, listing, tooling or isolated backend inputs")
            continue
        if path.startswith("apps/web/"):
            if path in {"apps/web/invite-hosting/scripts/build.mjs", "apps/web/invite-hosting/scripts/build-vercel.mjs",
                        "apps/web/invite-site/invite.js"}:
                areas.add("friends")
                reasons.add("Universal Link contract")
            elif path == "apps/web/invite-hosting/scripts/fact-catalog.mjs":
                swift.add("readings")
                reasons.add("Published fact format and native decoder")
            else:
                reasons.add("Website and publication checks")
            continue
        if status not in ("M", "A"):
            areas.add("full")
            reasons.add("Removed, renamed or type-changed native or shared input")
            continue
        if path.startswith("apps/ios/Tests/"):
            owners = {name for name, script in suites.items() if Path(path).name in script.read_text()}
            if owners:
                swift.update(owners)
                reasons.add("Standalone Swift test sources")
                continue
        if path.startswith(UI) and path.endswith(".swift"):
            suite = Path(path).stem
            if suite in TEST_AREAS or any(test.startswith(suite + "/") for name, tests in groups.items()
                                         if name != "local" for test in tests):
                build = True
                areas.update(TEST_AREAS.get(suite, "").split())
                reasons.add("Compile UI test sources")
                continue
        source = path.removeprefix(APP) if path.startswith(APP) else ""
        if source.endswith(".swift"):
            # Include every Swift compiler invocation consuming this file, including feature suites.
            swift.update(name for name, script in suites.items() if Path(source).name in script.read_text())
        if source.startswith("Assets.xcassets/"):
            build = True
            reasons.add("Bundled assets need compilation")
        elif source in LOGIC_INPUTS:
            required = set(LOGIC_INPUTS[source].split())
            if required <= suites.keys():
                swift.update(required)
                build = True
                reasons.add("Logic dependencies and app compilation")
            else:
                areas.add("full")
                reasons.add("Missing logic mapping")
        elif source in AREAS:
            areas.update(AREAS[source].split())
            if source == "Resources/GlobeCountries.geojson" and "photo_scan" in suites:
                swift.add("photo_scan")
            if source == "Resources/historical-facts.json" and "suggestions" in suites:
                swift.add("suggestions")
            if SENSITIVE.search(lines):
                areas.add("full")
                reasons.add("Account, session or destructive operation")
            if NOTIFICATIONS.search(lines):
                areas.add("permission")
        else:
            areas.add("full")
            reasons.add("Schema, security, shared infrastructure or unclassified dependency")
    if "full" in areas or any(not groups[area] for area in areas):
        reasons.add("All Swift suites and app compilation")
        return all_native(groups, suites, run_ui=False), sorted(reasons)
    for area in areas:
        swift.update(set(SWIFT_FOR_AREA.get(area, "").split()) & suites.keys())
    if areas:
        reasons.add("Affected areas " + ", ".join(sorted(areas)))
    return {"swift": sorted(swift), "build": build or bool(areas), "ui": [],
            "deny": [], "diagnostic": False}, sorted(reasons)


def run_swift(*, local=False):
    scripts = swift_suites(ROOT)
    requested = sorted(scripts) if local else json.loads(os.environ["CI_SWIFT"])
    if not requested or requested != sorted(set(requested)) or not set(requested) <= scripts.keys():
        raise ValueError("Invalid Swift suite selection")

    # Never forward an inherited fixture override to a CI compiler.
    environment = os.environ.copy()
    environment.pop("WORLDNICHE_LOCAL_FIXTURES", None)
    if local and not environment.get("CI"):
        print("Using synthetic Mac fixtures that remain available while locked", flush=True)
        environment["WORLDNICHE_LOCAL_FIXTURES"] = "1"

    def run(name):
        print(f"Running Swift suite {name}", flush=True)
        subprocess.run(["bash", str(scripts[name])], cwd=ROOT, check=True, env=environment)

    # The hosted Mac has three cores. Start the longest compiles first so
    # short suites can fill the gaps. Each script owns a temporary directory.
    longest = ("social", "replay", "trip_photos", "travel")
    order = sorted(requested, key=lambda name: longest.index(name) if name in longest else len(longest))
    with ThreadPoolExecutor(max_workers=3) as workers:
        # Consume every result so a failed child cannot produce gate evidence.
        list(workers.map(run, order))
    if local:
        return
    with open(os.environ["GITHUB_OUTPUT"], "a") as output:
        print("verified=" + json.dumps(requested, separators=(",", ":")), file=output)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--local", action="store_true", help="Run every Swift suite without GitHub outputs")
    run_swift(local=parser.parse_args().local)
