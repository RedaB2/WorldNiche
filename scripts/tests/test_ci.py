"""Keep routing conservative and never retry an application test failure."""
import json
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

from scripts import ci_changes as CHANGES, ci_simulator as SIMULATOR
from scripts.ci_inventory import inventory
from scripts.ci_shards import MAX_SHARDS, ui_shards
from scripts.ci_plan import APP, UI, swift_suites

ROOT = Path(__file__).resolve().parents[2]


class ChangeRoutingTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.git("init", "-q", "-b", "main")
        self.git("config", "user.name", "CI Fixture")
        self.git("config", "user.email", "ci@example.invalid")
        self.base = self.add("README.md")
        self.groups = inventory(ROOT)
        for method, value in [("inventory", self.groups), ("swift_suites", swift_suites(ROOT))]:
            mock = patch.object(CHANGES, method, return_value=value)
            mock.start()
            self.addCleanup(mock.stop)

    def git(self, *args):
        return subprocess.check_output(["git", "-C", str(self.root), *args], text=True).strip()

    def add(self, path, text="fixture"):
        target = self.root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text + "\n")
        self.git("add", ".")
        self.git("commit", "-qm", "fixture")
        return self.git("rev-parse", "HEAD")

    def pr(self, head, action="opened", before=None, draft=True, base=None, branch="main",
           ref="feature", **overrides):
        event = {"action": action, "before": before, "after": head, "pull_request": {
            "draft": draft, "base": {"ref": branch, "sha": base or self.base},
            "head": {"sha": head, "ref": ref},
        }}
        return CHANGES.route("pull_request", {**event, **overrides}, self.root)[0]

    def broad(self, selected, hosted=False):
        self.assertTrue(selected["build"])
        tests = set().union(*(ids for name, ids in self.groups.items() if name != "local"))
        self.assertEqual(selected["ui"], sorted(tests) if hosted else [])
        self.assertEqual(selected["deny"], sorted(self.groups["permission"]) if hosted else [])
        self.assertEqual(selected["swift"], sorted(swift_suites(ROOT)))
        self.assertFalse(selected["diagnostic"])

    def test_docs_after_native_then_ready_without_new_commit(self):
        native = self.add(APP + "Views/RootView.swift")
        self.broad(self.pr(native))
        docs = self.add("docs/update.md")
        partial = self.pr(docs, "synchronize", native)
        self.assertTrue(partial["diagnostic"])
        self.assertFalse(partial["build"] or partial["swift"])
        for action in ("ready_for_review", "reopened", "edited", "synchronize"):
            self.broad(self.pr(docs, action, native, draft=False))
        self.assertFalse(self.pr(docs, base=native)["build"])

    def test_all_commits_in_draft_update_are_compared_against_event_before(self):
        native = self.add(APP + "Services/Social/SocialStore.swift")
        self.add(UI + "JournalUITests.swift")
        head = self.add("apps/web/index.html")
        selected = self.pr(head, "synchronize", native)
        self.assertTrue(selected["build"])
        self.assertFalse(selected["ui"] or selected["deny"])
        self.assertTrue(selected["diagnostic"])
        self.broad(self.pr(head, "ready_for_review", draft=False))
        push, _ = CHANGES.route("push", {"before": native, "after": head}, self.root)
        self.assertEqual({**selected, "diagnostic": False}, push)
        self.assertFalse(push["diagnostic"])

    def test_ui_test_edits_compile_without_booting_a_phone(self):
        path = UI + "AnalyticsUITests.swift"
        before = self.add(path)
        head = self.add(path, "waitForSwitch()")
        for selection in [self.pr(head, "synchronize", before),
                          self.pr(head, "ready_for_review", draft=False),
                          CHANGES.route("push", {"before": before, "after": head}, self.root)[0]]:
            self.assertTrue(selection["build"])
            self.assertFalse(selection["swift"] or selection["ui"] or selection["deny"])

    def test_feature_internal_testflight_and_main_do_not_repeat_hosted_ui(self):
        head = self.add("apps/ios/Config/Shared.xcconfig")
        for ref in ("feature", "beta/preview", "release/2.0-internal-21", "release/2.0.1-internal-22"):
            with self.subTest(ref=ref):
                self.broad(self.pr(head, draft=False, ref=ref))
        self.broad(CHANGES.route("push", {"before": self.base, "after": head}, self.root)[0])

    def test_full_ui_for_ready_releases_and_manual_checks_only(self):
        head = self.add("docs/update.md")
        for ref in ("release/2.0", "release/v2.0.1", "release/2.0-internal-21-public"):
            with self.subTest(ref=ref):
                self.assertFalse(self.pr(head, ref=ref)["build"])
                self.broad(self.pr(head, "ready_for_review", draft=False, ref=ref), hosted=True)
                self.broad(self.pr(head, "synchronize", draft=False, ref=ref), hosted=True)
                text = self.pr(head, "edited", draft=False, ref=ref, changes={"title": {}})
                self.assertFalse(text["ui"] or text["build"])
        manual, summary = CHANGES.route("workflow_dispatch", {}, self.root)
        self.broad(manual, hosted=True)
        self.assertIn("Full validation", summary)
        self.assertIn(next(iter(self.groups["permission"])), summary)

    def test_stacked_pr_includes_parent_even_on_a_tiny_followup(self):
        self.git("update-ref", "refs/remotes/origin/main", self.base)
        parent = self.add("backend/supabase/migrations/private.sql")
        feature = self.add(UI + "JournalUITests.swift")
        head = self.add("docs/typo.md")
        self.broad(self.pr(head, base=parent, branch="parent"))
        self.assertTrue(self.pr(head, "synchronize", feature, base=parent, branch="parent")["diagnostic"])
        self.broad(self.pr(head, "ready_for_review", draft=False, base=parent, branch="parent"))

    def test_missing_history_force_pushes_and_unknown_events_are_broad(self):
        previous = self.add("docs/first.md")
        self.git("checkout", "-qb", "rewritten", self.base)
        head = self.add("docs/second.md")
        for before in (previous, None, "0" * 40, "--help", "f" * 40):
            self.broad(self.pr(head, "synchronize", before))
        self.broad(self.pr(head, "synchronize", self.base, after=previous))
        self.broad(self.pr(head, "synchronize", self.base, forced=True))
        self.broad(self.pr(head, base="0" * 40))
        self.broad(self.pr(head, branch="missing-stack"))
        for event in ("push", "merge_group"):
            self.broad(CHANGES.route(event, {}, self.root)[0])
        self.broad(CHANGES.route("unknown", {}, self.root)[0], hosted=True)

    def test_missing_release_metadata_falls_back_to_full_checks(self):
        for pr in [None, {}, {"head": {"ref": "release/2.0"}}, {"head": {"ref": None}, "draft": False}]:
            with self.subTest(pr=pr):
                self.broad(CHANGES.route("pull_request", {"pull_request": pr}, self.root)[0], hosted=True)

    def test_deleted_or_renamed_native_inputs_and_changed_workflows(self):
        start = self.add(APP + "Views/AtlasView.swift")
        self.git("mv", APP + "Views/AtlasView.swift", "outside.swift")
        moved = self.add("docs/other.md")
        self.broad(self.pr(moved, base=start))
        self.git("rm", "outside.swift")
        removed = self.add("apps/web/readme.md")
        self.broad(self.pr(removed, base=moved))
        self.broad(self.pr(self.add(".github/workflows/ci.yml"), base=removed))

    def test_integrating_a_merge_uses_cumulative_validation(self):
        self.git("checkout", "-qb", "feature")
        native = self.add(APP + "Views/RootView.swift")
        self.git("checkout", "-q", "main")
        advanced = self.add("docs/other.md")
        self.git("checkout", "-q", "feature")
        self.git("merge", "-q", "--no-edit", "main")
        merged = self.git("rev-parse", "HEAD")
        self.broad(self.pr(merged, "synchronize", native, base=advanced))

    def test_base_advancing_does_not_charge_web_for_unrelated_changes(self):
        self.git("checkout", "-qb", "web")
        head = self.add("apps/web/site.html")
        self.git("checkout", "-q", "main")
        base = self.add(APP + "Views/RootView.swift")
        self.assertFalse(self.pr(head, base=base)["build"])

    def test_text_edit_does_not_supersede_code_checks_but_retargeting_does(self):
        native = self.add(APP + "Views/RootView.swift")
        text = self.pr(native, "edited", draft=False, changes={"body": {"from": "old"}})
        self.assertFalse(text["build"] or text["swift"])
        self.broad(self.pr(native, "edited", draft=False, changes={"base": {}, "title": {}}))

    def test_workflow_uses_distinct_always_running_gate_names(self):
        workflow = (ROOT / ".github/workflows/ci.yml").read_text()
        self.assertIn("ready_for_review", workflow)
        self.assertIn("checks-${{ github.event_name }}-${{ github.ref }}", workflow)
        self.assertIn("github.event_name == 'workflow_dispatch' && 'Full UI checks'", workflow)
        self.assertIn("draft == true && 'Draft feedback' || 'Required checks'", workflow)
        self.assertIn("if: always()\n    needs: [secrets, web, backend, swift, native, ui]", workflow)


class SimulatorVerdictTests(unittest.TestCase):
    def test_large_batches_leave_time_for_the_fresh_permission_run(self):
        self.assertEqual(SIMULATOR.test_minutes(1), 45)
        self.assertEqual(SIMULATOR.test_minutes(38), 45)
        self.assertEqual(SIMULATOR.test_minutes(49), 74)
        self.assertEqual(SIMULATOR.test_minutes(60), 90)
        self.assertEqual(SIMULATOR.test_minutes(80), 120)
        self.assertEqual(SIMULATOR.test_minutes(109), 150)
        workflow = (ROOT / ".github/workflows/ci.yml").read_text()
        native, ui = workflow.split("\n  native:", 1)[1].split("\n  ui:", 1)
        self.assertIn("timeout-minutes: 20", native)
        self.assertIn("mkdir -p outputs/ci\n          xcodebuild build-for-testing", native)
        self.assertIn("if: fromJSON(needs.secrets.outputs.plan).ui[0] != null", ui)
        self.assertIn("needs: [secrets, native]", ui)
        self.assertIn("fail-fast: false", ui)
        self.assertIn("timeout-minutes: 120", ui)
        self.assertNotIn("build-for-testing", ui)
        for i in range(1, MAX_SHARDS + 1):
            self.assertIn(f"shard_{i}: ${{{{ matrix.number == {i} && steps.simulator.outputs.verified", ui)
        for flag in (" --check-environment", ""):
            self.assertIn(f"run: python3 scripts/ci_simulator.py{flag}\n", ui)

    def test_balanced_matrix_covers_the_full_inventory_and_new_tests_once(self):
        plan, _ = CHANGES.route("workflow_dispatch", {})
        shards = ui_shards(plan)
        self.assertEqual(len(shards), MAX_SHARDS)
        self.assertEqual(shards, ui_shards({**plan, "ui": list(reversed(plan["ui"]))}))
        self.assertEqual(ui_shards({"ui": [], "deny": []}), [])
        self.assertEqual([part["number"] for part in shards], list(range(1, MAX_SHARDS + 1)))
        self.assertEqual(shards[0]["ui"], plan["deny"])
        self.assertEqual(len(shards[0]["ui"]), 1)
        for key in ("ui", "deny"):
            self.assertCountEqual([test for part in shards for test in part[key]], plan[key])
        for part in shards:
            self.assertTrue(part["ui"])
            self.assertEqual(part["deny"], [test for test in part["ui"] if test in plan["deny"]])
        new = ["FutureTests/testOne", "FutureTests/testTwo"]
        self.assertCountEqual([test for part in ui_shards({"ui": new, "deny": []}) for test in part["ui"]], new)

    def test_permission_alone_gets_both_runs_and_no_empty_shards(self):
        permission = ["QuizReminderUITests/testFirstLaunchQuizReminderPermission"]
        self.assertEqual(ui_shards({"ui": permission, "deny": permission}),
                         [{"number": 1, "ui": permission, "deny": permission}])

    def test_only_permission_reserves_a_worker_before_balancing(self):
        names = [f"Suite/test{i}" for i in range(7)]
        costs = dict(zip(names, [1, 100, 80, 60, 40, 20, 10]))
        with patch("scripts.ci_shards.Path.read_text", return_value=json.dumps(costs)):
            parts = ui_shards({"ui": names, "deny": [names[0]]})
            ordinary = ui_shards({"ui": names, "deny": []})
        # The permission test stays alone, even when it has the shortest duration.
        self.assertEqual([p["ui"] for p in parts],
                         [[names[0]], [names[1]], [names[2]], [names[3], names[6]], [names[4], names[5]]])
        self.assertEqual([p["ui"] for p in ordinary],
                         [[names[1]], [names[2]], [names[3]], [names[4]], [names[0], names[5], names[6]]])

    def test_shared_build_requires_a_single_test_manifest(self):
        with tempfile.TemporaryDirectory() as directory, patch.object(SIMULATOR, "PRODUCTS", Path(directory)):
            with self.assertRaises(ValueError):
                SIMULATOR.test_manifest()
            manifest = Path(directory) / "app.xctestrun"
            manifest.touch()
            self.assertEqual(SIMULATOR.test_manifest(), manifest)
            (Path(directory) / "stale.xctestrun").touch()
            with self.assertRaises(ValueError):
                SIMULATOR.test_manifest()

    def setUp(self):
        self.ui = ["JournalUITests/testExample", "DailyQuizUITests/testAnother"]
        self.log = ("Test Case '-[WorldNicheUITests.DailyQuizUITests testAnother]' "
                    "passed (90.452 seconds).\nTest Case '-[WorldNicheUITests.JournalUITests testExample]' "
                    "passed (0.123 seconds).\n")
        env = patch.dict(SIMULATOR.os.environ, {"CI_UI": json.dumps(self.ui), "CI_DENY": "[]"}, clear=True)
        env.start()
        self.addCleanup(env.stop)
        # Sanitized summary of PR5's actual XCTest startup failure.
        self.startup = {
            "result": "Failed", "passedTests": 0, "failedTests": 1, "skippedTests": 0,
            "totalTestCount": 1,
            "testFailures": [{
                "testIdentifierString": "WorldNiche-Runner (79080) encountered an error",
                "failureText": "Early unexpected exit, operation never finished bootstrapping - no restart will be attempted. "
                               "(Underlying Error: The test runner crashed while preparing to run tests: "
                               "WorldNiche-Runner at -[XCTWaiter(StallHandling) handleStalledWait:])",
            }],
        }
        self.passed = {"result": "Passed", "passedTests": 2, "failedTests": 0,
                       "skippedTests": 0, "totalTestCount": 2, "testFailures": []}

    def test_recorded_pre_test_runner_crash_is_retryable(self):
        self.assertEqual(SIMULATOR.classify(65, self.startup, "Testing started\n", self.ui), "runner-startup")

    def test_started_test_or_assertion_is_never_retryable(self):
        log = "Test Case '-[WorldNicheUITests.JournalUITests testExample]' started."
        self.assertEqual(SIMULATOR.classify(65, self.startup, log, self.ui), "test-failure")
        self.assertEqual(SIMULATOR.classify(65, self.startup, self.log, self.ui), "test-failure")
        self.startup["testFailures"][0]["testIdentifierString"] = "JournalUITests/testExample()"
        self.assertEqual(SIMULATOR.classify(65, self.startup, "", self.ui), "test-failure")

    def test_launch_timeout_after_eight_passes_is_not_retried(self):
        self.startup.update(passedTests=8, totalTestCount=9)
        self.startup["testFailures"][0]["failureText"] = "Failed to launch io.worldniche.app: Timed out"
        self.assertEqual(SIMULATOR.classify(65, self.startup, "", self.ui), "test-failure")

    def test_unknown_runner_failure_is_not_retried(self):
        self.startup["testFailures"][0]["failureText"] = "unexpected application crash"
        self.assertEqual(SIMULATOR.classify(65, self.startup, "", self.ui), "test-failure")

    def test_success_requires_exit_code_and_complete_results(self):
        self.assertEqual(SIMULATOR.classify(0, self.passed, self.log, self.ui), "passed")
        self.assertNotEqual(SIMULATOR.classify(65, self.passed, self.log, self.ui), "passed")
        for summary in [{}, {**self.passed, "passedTests": 1}, {**self.passed, "totalTestCount": 3},
                        {**self.passed, "skippedTests": 1}, {**self.passed, "testFailures": [{}]},
                        {**self.passed, "failedTests": 1}, {**self.passed, "result": "Failed"}]:
            self.assertNotEqual(SIMULATOR.classify(0, summary, self.log, self.ui), "passed")

    def test_exact_passes_required_even_if_counts_match(self):
        first, second = self.log.splitlines(keepends=True)
        for log in ["", first, first + first, first + second + second,
                    self.log.replace("testExample", "testOther"), self.log.replace("JournalUI", "OtherUI")]:
            with self.subTest(log=log):
                self.assertNotEqual(SIMULATOR.classify(0, self.passed, log, self.ui), "passed")

    def test_bad_selection_stops_before_simulator_creation(self):
        for key, values in [
            ("CI_UI", ["", "[]", "null", "{}", "[1]", '["Class"]', '["X/testOne","X/testOne"]',
                       '["X/testOne/extra"]', '["-only-testing:X/testOne"]']),
            ("CI_DENY", ["", "null", "{}", '["JournalUITests/testExample"]',
                         '["Other/testFirstLaunchQuizReminderPermission"]']),
        ]:
            for value in values:
                with self.subTest(key=key, value=value), patch.dict(SIMULATOR.os.environ, {key: value}), \
                        patch.object(SIMULATOR, "report"):
                    attempt = Mock()
                    self.assertEqual(SIMULATOR.run_tests(attempt), 1)
                    attempt.assert_not_called()

    def test_deny_failure_never_outputs_partial_success_and_retry_is_local_to_batch(self):
        deny = ["DailyQuizUITests/testFirstLaunchQuizReminderPermission"]
        self.ui[1:] = deny
        SIMULATOR.os.environ["CI_UI"] = json.dumps(self.ui)
        with self.assertRaises(ValueError):
            SIMULATOR.selection()
        with tempfile.TemporaryDirectory() as directory, patch.object(SIMULATOR, "report"):
            output = Path(directory) / "outputs"
            SIMULATOR.os.environ.update(CI_DENY=json.dumps(deny), GITHUB_OUTPUT=str(output))
            self.assertEqual(SIMULATOR.run_tests(Mock(side_effect=["passed", "test-failure"])), 1)
            self.assertFalse(output.exists())
            attempt = Mock(side_effect=["passed", "runner-startup", "passed"])
            self.assertEqual(SIMULATOR.run_tests(attempt), 0)
            self.assertEqual([call.args for call in attempt.call_args_list],
                             [(1, "allow", self.ui), (1, "deny", deny), (2, "deny", deny)])
            key, value = output.read_text().strip().split("=", 1)
            self.assertEqual(key, "verified")
            self.assertEqual(json.loads(value), {"ui": self.ui, "deny": deny})

    def test_retry_is_bounded_and_does_not_mask_later_failure(self):
        for outcomes, expected_code, calls in [
            (["passed"], 0, 1), (["runner-startup", "passed"], 0, 2),
            (["runner-startup", "runner-startup"], 1, 2),
            (["runner-startup", "test-failure"], 1, 2),
            (["test-failure"], 1, 1), (["unverified"], 1, 1), (["environment-failure"], 1, 1),
        ]:
            with self.subTest(outcomes=outcomes), patch.object(SIMULATOR, "report"):
                attempt = Mock(side_effect=outcomes)
                self.assertEqual(SIMULATOR.run_tests(attempt), expected_code)
                self.assertEqual(attempt.call_count, calls)

    def test_attempt_waits_for_boot_and_preserves_results_before_cleanup(self):
        commands = []

        def capture(command, path, timeout, check=True, env=None):
            commands.append(command)
            if command[2] in ("bootstatus", "spawn"):
                # A hosted simctl client needed 160s to connect during cold startup.
                self.assertGreater(timeout, 160)
            if "create" in command:
                path.write_text("fixture-device\n")
            elif "test-without-building" in command:
                self.assertEqual(env["TEST_RUNNER_WORLDNICHE_REMINDER_PERMISSION"], "allow")
                path.write_text(self.log)
            elif "xcresulttool" in command:
                path.write_text(json.dumps(self.passed))
            else:
                path.write_text("")
            return 0

        with tempfile.TemporaryDirectory() as directory, patch.object(SIMULATOR, "OUTPUT", Path(directory)), \
                patch.object(SIMULATOR, "test_manifest", return_value=Path("app.xctestrun")), \
                patch.object(SIMULATOR, "capture", side_effect=capture), patch.object(SIMULATOR, "report"):
            self.assertEqual(SIMULATOR.run_tests(), 0)
            self.assertTrue((Path(directory) / "allow/attempt-1/summary.json").exists())
        actions = [command[2] if command[0] == "xcrun" else command[1] for command in commands]
        self.assertEqual(actions, ["create", "bootstatus", "spawn", "test-without-building", "get", "shutdown", "delete"])
        self.assertIn(SIMULATOR.RUNTIME, commands[0])
        self.assertEqual(commands[1], ["xcrun", "simctl", "bootstatus", "fixture-device", "-b"])
        self.assertEqual(commands[2], ["xcrun", "simctl", "spawn", "fixture-device", "launchctl", "bootout",
                                      "user/501/com.apple.PosterBoard"])
        invocation = commands[3]
        self.assertIn("platform=iOS Simulator,id=fixture-device", invocation)
        self.assertEqual(invocation[2:4], ["-xctestrun", "app.xctestrun"])
        self.assertNotIn("-project", invocation)
        self.assertEqual([arg for arg in invocation if arg.startswith("-only-testing:")],
                         [f"-only-testing:WorldNicheUITests/{test}" for test in self.ui])
        self.assertTrue(all(command[-1] == "fixture-device" for command in commands[-2:]))

    def test_wallpaper_service_is_optional(self):
        timeout = subprocess.TimeoutExpired("launchctl", SIMULATOR.SIMULATOR_SETUP_TIMEOUT)
        for error in [RuntimeError("Service not loaded"), timeout]:
            with self.subTest(error=error), patch.object(SIMULATOR, "capture", side_effect=error), \
                    patch.object(SIMULATOR, "report") as report:
                SIMULATOR.stop_wallpaper_previews("fixture-device", Path("attempt-1"))
                report.assert_called_once()
                self.assertEqual(report.call_args.args[1], "warning")

    def test_boot_timeout_never_starts_tests_and_still_cleans_up(self):
        commands = []

        def capture(command, path, timeout, check=True):
            commands.append(command)
            path.write_text("fixture-device\n" if "create" in command else "")
            if "bootstatus" in command:
                raise subprocess.TimeoutExpired(command, timeout)
            return 0

        with tempfile.TemporaryDirectory() as directory, patch.object(SIMULATOR, "OUTPUT", Path(directory)), \
                patch.object(SIMULATOR, "test_manifest", return_value=Path("app.xctestrun")), \
                patch.object(SIMULATOR, "capture", side_effect=capture), patch.object(SIMULATOR, "report"):
            self.assertEqual(SIMULATOR.run_attempt(1, "allow", self.ui), "environment-failure")
        self.assertFalse(any(command[0] == "xcodebuild" for command in commands))
        self.assertEqual([command[2] for command in commands[-2:]], ["shutdown", "delete"])

    def test_runtime_must_be_available_and_support_the_selected_phone(self):
        valid = {"identifier": SIMULATOR.RUNTIME, "isAvailable": True, "buildversion": "24B8117",
                 "supportedDeviceTypes": [{"identifier": SIMULATOR.DEVICE}]}
        SIMULATOR.validate_runtime([valid])
        for runtimes in [[], [{**valid, "isAvailable": False}], [{**valid, "buildversion": "24B91016s"}],
                         [{**valid, "supportedDeviceTypes": [{"identifier": "iPhone-Duo"}]}]]:
            with self.subTest(runtimes=runtimes), self.assertRaises(RuntimeError):
                SIMULATOR.validate_runtime(runtimes)


if __name__ == "__main__":
    unittest.main()
