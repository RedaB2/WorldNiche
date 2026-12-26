"""Exercise native selection and evidence without invoking Swift or a simulator."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import threading
import unittest
from unittest.mock import patch

from scripts.ci_inventory import inventory
from scripts.ci_plan import APP, UI, plan, run_swift, swift_suites

ROOT = Path(__file__).resolve().parents[2]


class PlanTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.groups, cls.suites = inventory(ROOT), swift_suites(ROOT)

    def select(self, *paths, lines="", status="M"):
        selected, reasons = plan([(status, p, lines) for p in paths], self.groups, self.suites)
        self.assertTrue(reasons)
        self.assertEqual((selected["ui"], selected["deny"]), ([], []))
        return selected

    def test_isolated_linux_changes_and_native_contract(self):
        linux = self.select("README.md", "metadata/listing.json", "apps/web/landing-site/privacy.html",
                            "backend/tests/social_security.sql", "backend/scripts/moderate.mjs",
                            "backend/supabase/functions/moderate-profile/handler.ts", "tools/analytics/owner.py")
        self.assertFalse(linux["swift"] or linux["build"] or linux["ui"])
        for path in ["apps/web/invite-site/invite.js", "apps/web/invite-hosting/scripts/build.mjs"]:
            self.assertEqual(self.select(path)["swift"], ["social"])
            self.assertTrue(self.select(path)["build"])
        sender = self.select("backend/supabase/functions/quiz-reminders/sender.ts")
        self.assertTrue(sender["build"])
        self.assertIn("reminder_offers", sender["swift"])
        self.assertEqual(self.select("apps/web/invite-hosting/scripts/fact-catalog.mjs")["swift"], ["readings"])
        self.assertIn("avatars", self.select(APP + "Models/DailyQuiz.swift")["swift"])

    def test_known_logic_vs_standalone_tests_and_assets(self):
        for path, suites, build in [
            ("apps/ios/Tests/FeedChecks.swift", ["feeds"], False),
            (APP + "Models/GlobeInteraction.swift", ["globe"], True),
            (APP + "Assets.xcassets/Flag.imageset/flag.png", [], True),
        ]:
            result = self.select(path)
            self.assertEqual((result["swift"], result["build"], result["ui"]), (suites, build, []))

    def test_focused_views_select_related_swift_suites_and_build(self):
        for view, expected in [
            ("WorldGlobeView", {"globe"}),
            ("Replay/FirstProfile", {"intro", "replay", "analytics", "avatars", "social"}),
            ("FriendInvitationView", {"social", "readings", "feeds"}),
            ("ProfileView", {"social", "avatars", "analytics"}),
            ("PassportView", {"travel", "ratings", "replay", "suggestions", "avatars", "photos", "photo_scan", "photo_countries", "trip_photos"}),
        ]:
            with self.subTest(view=view):
                result = self.select("docs/a.md", APP + f"Views/{view}.swift", UI + "JournalUITests.swift")
                self.assertTrue(result["build"])
                self.assertEqual(expected, set(result["swift"]))
        reminders = self.select(APP + "Services/QuizNotifications.swift")
        self.assertTrue(reminders["build"])
        self.assertLessEqual({"post_visits", "post_visit_queue", "reminder_offers"}, set(reminders["swift"]))
        self.assertTrue(self.select(UI + "DailyQuizUITests.swift")["build"])

    def test_replay_and_journal_dependencies(self):
        for model in ["JournalCountry", "CountryRatings", "PhotoCountryScan", "PhotoVisitReview", "PassportSummary"]:
            with self.subTest(model=model):
                selected = self.select(APP + f"Models/{model}.swift")
                self.assertLessEqual({"replay", "social", "travel"}, set(selected["swift"]))

    def test_broad_changes_require_compilation_and_all_swift_checks(self):
        for path, lines in [
            ("backend/supabase/migrations/next.sql", ""), ("backend/supabase/functions/delete-account/index.ts", ""),
            (APP + "Views/ProfileView.swift", "await social.signOut()"), (APP + "Views/RootView.swift", ""),
            (APP + "Services/Social/SocialStore.swift", ""), (APP + "Services/NewDependency.swift", ""),
            ("scripts/ci_simulator.py", ""), (".github/workflows/ci.yml", ""),
        ]:
            with self.subTest(path=path):
                selected = self.select("apps/web/index.html", path, lines=lines)
                self.assertTrue(selected["build"])
                self.assertEqual(selected["swift"], sorted(self.suites))

    def test_local_swift_runs_every_reviewed_suite_once(self):
        with patch("scripts.ci_plan.subprocess.run") as run, patch.dict(os.environ, {}, clear=True):
            run_swift(local=True)
        self.assertEqual(run.call_args.kwargs["env"]["WORLDNICHE_LOCAL_FIXTURES"], "1")
        self.assertCountEqual([call.args[0][1] for call in run.call_args_list],
                              [str(script) for script in self.suites.values()])

    def test_swift_inventory_rejects_missing_or_unmapped_scripts(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp) / "apps/ios/Scripts"
            folder.mkdir(parents=True)
            for name in set(self.suites) | {"posthog"}:
                (folder / f"test_{name}.sh").touch()
            self.assertEqual(set(swift_suites(Path(tmp))), set(self.suites))
            (folder / "test_travel.sh").rename(folder / "test_unreviewed.sh")
            with self.assertRaisesRegex(ValueError, "unreviewed.*travel"):
                swift_suites(Path(tmp))

    def test_swift_compiles_overlap_and_preserve_exact_evidence(self):
        names = ["globe", "journal", "replay", "social", "travel", "trip_photos"]
        started = threading.Barrier(3, timeout=5)
        first = {"replay", "social", "trip_photos"}

        def compile_suite(command, cwd, check, env):
            self.assertNotIn("WORLDNICHE_LOCAL_FIXTURES", env)
            self.assertEqual(cwd, ROOT)
            self.assertTrue(check)
            if Path(command[1]).stem[5:] in first:
                started.wait()

        with tempfile.TemporaryDirectory() as tmp, patch("scripts.ci_plan.subprocess.run", side_effect=compile_suite) as run:
            output = Path(tmp) / "output"
            with patch.dict(os.environ, CI_SWIFT=json.dumps(names), GITHUB_OUTPUT=str(output),
                            WORLDNICHE_LOCAL_FIXTURES="1"):
                run_swift()
            scripts = [call.args[0][1] for call in run.call_args_list]
            self.assertCountEqual(scripts[:3], [str(self.suites[name]) for name in first])
            self.assertCountEqual(scripts, [str(self.suites[name]) for name in names])
            self.assertEqual(json.loads(output.read_text().split("=", 1)[1]), names)

    def test_swift_evidence_is_emitted_only_after_complete_success(self):
        with tempfile.TemporaryDirectory() as tmp, patch("scripts.ci_plan.subprocess.run") as run:
            output = Path(tmp) / "output"
            names = ["globe", "journal"]
            with patch.dict(os.environ, CI_SWIFT=json.dumps(names), GITHUB_OUTPUT=str(output)):
                run.side_effect = [None, subprocess.CalledProcessError(1, "fixture")]
                with self.assertRaises(subprocess.CalledProcessError):
                    run_swift()
                self.assertFalse(output.exists())
                run.side_effect = None
                run_swift()
                self.assertEqual(output.read_text().strip(), 'verified=["globe","journal"]')
                for requested in [[], ["globe", "globe"], ["posthog"]]:
                    os.environ["CI_SWIFT"] = json.dumps(requested)
                    with self.assertRaises(ValueError):
                        run_swift()
                self.assertEqual(run.call_count, 4)
