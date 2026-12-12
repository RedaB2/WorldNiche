"""Check UI routing against the repository without building or booting a simulator."""
import unittest
from pathlib import Path
from unittest.mock import patch

from scripts import ci_inventory

ROOT = Path(__file__).resolve().parents[2]


class InventoryTests(unittest.TestCase):
    def test_checkout_preserves_hosted_suites(self):
        groups = ci_inventory.inventory(ROOT)
        all_tests = set().union(*groups.values())
        entire_suites = {
            "DailyQuizUITests", "QuizReminderUITests", "JournalUITests", "ProfileSetupUITests",
            "TravelUITests", "AccountGateUITests", "AnalyticsUITests",
        }
        required = {test for test in all_tests if test.split("/")[0] in entire_suites}
        required.update({
            "CountryReadingUITests/testOverviewHistoricalSourceAndChartAcrossCountries",
            "CountryReadingUITests/testRadioChartShowsStationSampleAndProviderCredit",
            "CountryReadingUITests/testNextFactPersistsAndMatchesTheCompanionSourceWhenMusicIsUnavailable",
        })
        if groups["travel"]:
            required.add("PhotoImportUITests/testConfirmOnlySelectedVisitsAndRescan")
        self.assertGreaterEqual(len(required), 18)
        self.assertLessEqual(required, groups["full"])
        self.assertTrue(0 < len(groups["smoke"]) <= 2)
        self.assertLessEqual(groups["smoke"], groups["full"])

    def test_conditional_and_local_tests_stay_separate(self):
        groups = ci_inventory.inventory(ROOT)
        self.assertEqual(len(groups["permission"]), 1)
        permission = next(iter(groups["permission"]))
        self.assertTrue(permission.endswith("/testFirstLaunchQuizReminderPermission"))
        self.assertIn(permission, groups["full"])
        self.assertIn("WorldNicheUITests/testCompanionRespondsWhenModelIsAvailable", groups["local"])
        if groups["travel"]:
            self.assertIn("PostVisitUITests/testSystemPostVisit", groups["local"])
        for label, tests in groups.items():
            with self.subTest(group=label):
                if label != "local":
                    self.assertTrue(tests.isdisjoint(groups["local"]))
                if label not in ("permission", "full"):
                    self.assertNotIn(permission, tests)

    def test_unmapped_and_missing_tests_fail_even_when_count_matches(self):
        declared = set().union(*ci_inventory.inventory(ROOT).values())
        declared.remove("JournalUITests/testNoteSaveRelaunchEditCancelAndErase")
        declared.add("NewSuite/testUnknown")
        with patch.object(ci_inventory, "_declared", return_value=declared):
            with self.assertRaises(ValueError) as caught:
                ci_inventory.inventory(ROOT)
        self.assertIn("NewSuite/testUnknown", str(caught.exception))
        self.assertIn("JournalUITests/testNoteSaveRelaunchEditCancelAndErase", str(caught.exception))

    def test_multiple_classes_extensions_and_async_tests(self):
        source = """
            // class Old: XCTestCase { func testDeleted() {} }
            final class First: XCTestCase {
                @MainActor func testOne() async throws {}
                let example = "func testIgnored()"
            }
            /* func testCommentedOut() {} */
            final class Second: XCTestCase {
                @MainActor
                func testTwo() {}
            }
            extension First { func testThree() {} }
        """
        self.assertEqual(ci_inventory._declared([source]), {
            "First/testOne", "Second/testTwo", "First/testThree",
        })

    def test_duplicate_identifiers_are_rejected(self):
        source = "final class Example: XCTestCase { func testOne() {} }"
        with self.assertRaisesRegex(ValueError, "Example/testOne"):
            ci_inventory._declared([source, source])
