"""Run from the repository root with unittest discovery."""
import unittest

from RUN_NETWORK_CONSOLE import GROUPS, command, validate_output


class ConsoleTests(unittest.TestCase):
    def check(self, text, group="sm1", code=0):
        row = dict(group=group, case="runtime/v0_sm1_authority_recovery", exit_code=code)
        validate_output(row, text)
        return row["status"]

    def test_no_window(self):
        for group, cases in GROUPS.items():
            for case in cases:
                cmd = command(group, case)
                self.assertIn("--headless", cmd)
                if group == "sm1":
                    self.assertEqual(cmd[-2:], ["--", "--console-clients=true"])

    def test_reject_false_success(self):
        summary = "SM1.7.10 Authority recovery: 86 assertions, 0 failures\n"
        marker = "SM1_CONSOLE_PROCESS_PASS\n"
        good = summary + marker
        self.assertEqual(self.check(good), "PASS")
        self.assertEqual(self.check(good, code=1), "FAIL")
        for bad in [summary, marker, good + marker, good + "SM1_6_GRAPHICAL_PROCESS_PASS\n",
                    good + "44 assertions, 4 failures\n", good + "SCRIPT ERROR: invalid\n",
                    good + "failures=1\n", good + "DUO_FAIL\n", good + summary]:
            with self.subTest(log=bad):
                self.assertEqual(self.check(bad), "FAIL")

    def test_item_contract(self):
        text = "MVP6_NATIVE_ITEM_HANDOFF assertions=408 failures=0 cases=6 passed=true"
        self.assertEqual(self.check(text, "world"), "PASS")
        self.assertEqual(self.check(text.replace("true", "false"), "world"), "FAIL")

    def test_cluster_requires_one_success(self):
        marker = "CLUSTER_PASS {}\n"
        self.assertEqual(self.check(marker, "cluster"), "PASS")
        for bad in ["DRAINED", marker * 2, marker + "DUO_FAIL", "Traceback " + marker]:
            self.assertEqual(self.check(bad, "cluster"), "FAIL")

    def test_duo_requires_one_success(self):
        marker = "DUO_CHECK_PASS\n"
        self.assertEqual(self.check(marker, "duo"), "PASS")
        for bad in ["DUO_READY", marker * 2, marker + "DUO_FAIL"]:
            self.assertEqual(self.check(bad, "duo"), "FAIL")
