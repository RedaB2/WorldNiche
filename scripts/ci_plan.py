"""Map repository inputs to reviewed Swift suites, compilation and hosted UI tests."""
import json
import os
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[1]
APP = "apps/ios/WorldNiche/"
UI = "apps/ios/WorldNicheUITests/"
# The PostHog crash probe requires a disposable local simulator and is never a logic suite.
LOGIC = {"globe", "intro", "journal", "avatars", "readings", "feeds", "social"}
FEATURE_LOGIC = {"analytics", "guest_import", "travel", "reviews", "suggestions", "photos",
                 "photo_countries", "photo_scan", "post_visits", "post_visit_queue", "reminder_offers"}


def swift_suites(root):
    scripts = {p.stem[5:]: p for p in (root / "apps/ios/Scripts").glob("test_*.sh")}
    scripts.pop("posthog", None)
    unknown = set(scripts) - LOGIC - FEATURE_LOGIC
    missing = LOGIC - set(scripts)
    if unknown or missing:
        raise ValueError(f"Review Swift suites. Unmapped {sorted(unknown)}, missing {sorted(missing)}")
    return scripts


# A production logic edit also needs an app compile. Standalone test edits do not.
LOGIC_INPUTS = {
    "Models/CountryFeed.swift": "feeds",
    "Models/IntroProgress.swift": "intro",
    "Models/GlobeInteraction.swift": "globe",
    "Models/PhotoCountryIndex.swift": "photo_countries photo_scan",
    "Models/PhotoCountryScan.swift": "photo_scan",
    "Models/TravelSuggestions.swift": "suggestions social",
    "Models/TravelStyleCatalog.swift": "suggestions social",
}
# Include consumers as well as the view itself. Unlisted dependencies are broad by default.
AREAS = {
    "Views/AtlasView.swift": "globe reading",
    "Views/WorldGlobeView.swift": "globe",
    "Views/IntroView.swift": "onboarding analytics",
    "Models/IntroPreviewStore.swift": "onboarding reading",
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
    "Resources/GlobeCountries.geojson": "globe",
    "Views/FriendInvitationView.swift": "friends reading",
    "Views/FriendPassports.swift": "friends travel reading",
    "Views/FriendStampComposer.swift": "friends travel",
    "Views/ProfilePhotoAvatar.swift": "profile photo",
    "Views/ProfileView.swift": "profile friends settings analytics",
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
    "Views/PassportView.swift": "travel photo",
    "Models/PassportSummary.swift": "travel",
    "Views/VisitEditor.swift": "travel journal",
    "Views/VisitPhotos.swift": "travel photo",
    "Views/PhotoCountryReview.swift": "travel photo",
    "Views/SuggestionsView.swift": "travel",
    "Views/CountryReviewsView.swift": "travel reading",
    "Views/FriendsPostcardsView.swift": "travel friends",
    "Views/PostcardComposer.swift": "travel friends",
    "Views/PostVisitSettings.swift": "travel settings permission",
}
SWIFT_FOR_AREA = {
    "reading": "readings feeds", "globe": "globe", "onboarding": "intro", "journal": "journal social",
    "profile": "avatars social", "friends": "social", "settings": "social", "quiz": "social reminder_offers",
    "permission": "social reminder_offers post_visits post_visit_queue", "travel": "travel reviews suggestions",
    "photo": "avatars photos photo_scan photo_countries", "analytics": "analytics",
}
TEST_AREAS = {
    "AdaptiveLayoutUITests": "globe reading profile", "IntroInteractionUITests": "onboarding",
    "CountryLocationUITests": "globe", "WorldNicheUITests": "settings profile friends",
    "PostVisitUITests": "permission travel", "RankingSyncUITests": "travel",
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


def plan(changes, groups, suites, full_reason=None, methods=None):
    """Each change is (status, path, changed Swift lines). Never print untrusted paths."""
    swift, areas, tests, reasons = set(), set(), set(), set()
    build = False
    if full_reason or not changes:
        reasons.add(full_reason or "Empty comparison")
        areas.update(group for group, ids in groups.items() if ids and group != "local")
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
            if methods and methods.get(path):
                tests.update(methods[path])
                reasons.add("Changed test methods and smoke checks")
                continue
            suite = Path(path).stem
            names = {suite}
            if suite == "DailyQuizUITests":
                names.add("QuizReminderUITests")
            selected = {test for label, ids in groups.items() if label != "local"
                        for test in ids if test.split("/")[0] in names}
            if selected or suite in TEST_AREAS:
                tests.update(selected)
                if suite == "JournalUITests":
                    # The journal editor helper is also used by the offline account scenario.
                    tests.update(t for t in groups["full"] if t.endswith("/testOfflineReturnKeepsPrivateEdits"))
                areas.update(TEST_AREAS.get(suite, "").split())
                reasons.add("Changed UI test suite and smoke checks")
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
                areas.update(("full", "account"))
                reasons.add("Account, session or destructive operation")
            if NOTIFICATIONS.search(lines):
                areas.add("permission")
        else:
            areas.add("full")
            if (source.startswith(("Views/AccountGate", "Services/Social/", "Models/Social/", "App/"))
                    or path.startswith(("backend/supabase/migrations/", "backend/supabase/functions/delete-account/"))):
                areas.add("account")
            reasons.add("Schema, security, shared infrastructure or unclassified dependency")
    if any(not groups[area] for area in areas):
        areas.add("full")
        reasons.add("Area has no dedicated hosted checks on this revision")
    if "full" in areas:
        swift.update(suites)
    for area in areas:
        tests.update(groups[area])
        swift.update(set(SWIFT_FOR_AREA.get(area, "").split()) & suites.keys())
    if tests:
        tests.update(groups["smoke"])
    if areas:
        reasons.add("UI groups " + ", ".join(sorted(areas)))
    deny = tests & groups["permission"]
    return {"swift": sorted(swift), "build": build or bool(tests), "ui": sorted(tests),
            "deny": sorted(deny), "diagnostic": False}, sorted(reasons)


def run_swift():
    requested = json.loads(os.environ["CI_SWIFT"])
    scripts = swift_suites(ROOT)
    if not requested or requested != sorted(set(requested)) or not set(requested) <= scripts.keys():
        raise ValueError("Invalid Swift suite selection")
    for name in requested:
        print(f"Running Swift suite {name}", flush=True)
        subprocess.run(["bash", str(scripts[name])], cwd=ROOT, check=True)
    with open(os.environ["GITHUB_OUTPUT"], "a") as output:
        print("verified=" + json.dumps(requested, separators=(",", ":")), file=output)


if __name__ == "__main__":
    run_swift()
