"""Synthetic Actions job results, including skipped jobs and partial draft validation."""
import json
import unittest

from scripts.ci_gate import validate


def results(swift=(), build=False, ui=(), deny=(), diagnostic=False):
    plan = dict(swift=swift, build=build, ui=ui, deny=deny, diagnostic=diagnostic)
    native = {"built": "true"} if build else {}
    if ui:
        native["verified"] = json.dumps({"ui": ui, "deny": deny})
    return {
        "secrets": {"result": "success", "outputs": {"plan": json.dumps(plan)}},
        "web": {"result": "success"}, "backend": {"result": "success"},
        "swift": {"result": "success" if swift else "skipped",
                  "outputs": {"verified": json.dumps(swift)} if swift else {}},
        "native": {"result": "success" if build else "skipped", "outputs": native},
    }


PERMISSION = "DailyQuizUITests/testFirstLaunchQuizReminderPermission"
SAVE = "JournalUITests/testNoteSaveRelaunchEditCancelAndErase"


def full():
    return results(["social", "journal"], True, [SAVE, PERMISSION], [PERMISSION])


class GateTests(unittest.TestCase):
    def test_exact_selection_including_intentional_skips(self):
        for needs in [results(), results(["globe"]), results(build=True),
                      results(build=True, ui=[SAVE]), full()]:
            self.assertIn("Verified", validate(needs, "false"))

    def test_job_failure_missing_cancelled_or_wrong_skip_cannot_pass(self):
        for job in full():
            for status in ["failure", "cancelled", "skipped", None]:
                with self.subTest(job=job, status=status), self.assertRaises(ValueError):
                    needs = full()
                    needs[job]["result"] = status
                    validate(needs, "false")
            needs = full()
            del needs[job]
            with self.assertRaises(ValueError):
                validate(needs, "false")
        for job in ["swift", "native"]:
            needs = results()
            needs[job]["result"] = "success"
            with self.assertRaises(ValueError):
                validate(needs, "false")

    def test_malformed_or_missing_evidence_and_wrong_tests(self):
        for job, key, value in [
            ("secrets", "plan", ""), ("secrets", "plan", "{}"),
            ("swift", "verified", '["social","social"]'),
            ("native", "built", ""), ("native", "verified", ""),
            ("native", "verified", json.dumps({"ui": [SAVE, PERMISSION]})),
            ("native", "verified", json.dumps({"ui": [SAVE, PERMISSION], "deny": []})),
            ("native", "verified", json.dumps({"ui": [SAVE, SAVE], "deny": [PERMISSION]})),
            ("native", "verified", json.dumps({"ui": [SAVE, "Other/testCase"], "deny": [PERMISSION]})),
        ]:
            with self.subTest(job=job, key=key, value=value), self.assertRaises(ValueError):
                needs = full()
                needs[job]["outputs"][key] = value
                validate(needs, "false")

    def test_invalid_plan_or_unsupported_evidence(self):
        for needs in [results(ui=[SAVE]), results(build=True, ui=[SAVE], deny=[PERMISSION]),
                      results(build=True, ui=[PERMISSION]), results(["social", "social"]), results(build="false"), results(diagnostic=0)]:
            with self.assertRaises(ValueError):
                validate(needs, "false")
        needs = results(build=True)
        needs["native"]["outputs"]["verified"] = full()["native"]["outputs"]["verified"]
        with self.assertRaises(ValueError):
            validate(needs, "false")

    def test_draft_diagnostics_cannot_clear_the_gate(self):
        needs = results(build=True, ui=[SAVE], diagnostic=True)
        with self.assertRaisesRegex(ValueError, "cannot satisfy"):
            validate(needs, "false")
        with self.assertRaises(ValueError):
            validate(needs, "")
        self.assertIn("::warning::Focused draft", validate(needs, "true"))
        needs["native"]["result"] = "failure"
        with self.assertRaises(ValueError):
            validate(needs, "true")
