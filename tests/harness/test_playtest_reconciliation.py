from pathlib import Path
import json
import subprocess
import unittest
from unittest.mock import patch

from harness.playtest_reconciliation import EPOCH, HISTORY, ORDER, reconcile

ROOT = Path(__file__).resolve().parents[2]
CONTROL = ROOT / "config/control"
EXECUTION = CONTROL / "harness/executions" / EPOCH


class PlaytestHistory(unittest.TestCase):
    def setUp(self):
        self.order = json.loads((EXECUTION / "work-orders" / (ORDER + ".v1.json")).read_bytes())
        self.missing = [name for item in HISTORY.values() for name in item["subgates"]]
        self.missing += ["CRITICAL_CROSS_BRANCH_OVERLAP_ZERO", "HUMAN_ATTENTION_QUEUE_EMPTY_OR_RESOLVED"]
        self.head = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()

    def test_exact_records_do_not_grant_any_new_predicate(self):
        before = list(self.missing)
        report = reconcile(ROOT, self.head, self.order, self.missing, [{"status": "OPEN"}])
        self.assertEqual(before, self.missing)
        self.assertEqual([], report["ledger_updates"])
        self.assertEqual(0, report["attention"]["resolved"])
        self.assertEqual(self.missing[-2:], report["requires_current_check"])
        for group, count in (("MVP5", 3), ("MVP6", 11)):
            info = report["historical"][group]
            self.assertEqual(count, len(info["related_predicates"]))
            self.assertTrue(set(info["related_predicates"]) <= set(self.order["required_predicates"]))
            records = [json.loads((ROOT / path).read_bytes()) for path in info["sources"]]
            for record in records:
                self.assertEqual(record["project_epoch"], EPOCH)
                self.assertEqual(record["work_order_id"], ORDER)
                self.assertEqual(record["predicate"], info["verified_parent"])
            event = records[0]
            self.assertEqual("PREDICATE_VERIFIED", event["event_type"])
            self.assertEqual(info["subject"], event["head_sha"])
            self.assertEqual(info["sources"][1:], event["evidence_paths"])
            for record in records[1:-1]:
                self.assertEqual(info["subject"], record["frozen_product"]["head_sha"])
                self.assertEqual(info["tree"], record["frozen_product"]["tree_sha"])
            self.assertEqual("PREDICATE_VERIFIED", records[-1]["director_leaf_decision"])
            self.assertFalse(records[-1]["whole_mvp_acceptance"])
            if group == "MVP5":
                self.assertTrue(all(records[1]["required_subgates"][key] == "VERIFIED"
                                    for key in info["related_predicates"]))
            else:
                self.assertEqual("GROUP_ONLY_REQUIRES_MAPPING", info["coverage"])
                self.assertEqual("PASS", records[1]["independent_reviewer"]["verdict"])
                self.assertEqual("PASS", records[2]["independent_verifier"]["verdict"])

    def test_missing_or_altered_proof_is_never_counted(self):
        for name, entry in HISTORY.items():
            for path in entry["pins"]:
                blobs = {path: value for rec in HISTORY.values() for path, value in rec["pins"].items()}
                blobs[path] = "0" * 40
                with patch("harness.playtest_reconciliation._observed", return_value=blobs):
                    state = reconcile(ROOT, self.head, self.order, self.missing, [])
                    self.assertNotIn(name, state["historical"])
                    self.assertTrue(set(entry["subgates"]) <= set(state["requires_current_check"]))

    def test_other_orders_and_untrusted_refs(self):
        self.assertEqual({}, reconcile(ROOT, self.head, dict(self.order, project_epoch="other"), self.missing, []))
        self.assertEqual({}, reconcile(ROOT, self.head, dict(self.order, work_order_id="other"), self.missing, []))
        self.assertEqual({}, reconcile(ROOT, "HEAD", self.order, self.missing, [])["historical"])

    def test_only_historical_heads_advanced(self):
        registry = json.loads((CONTROL / "project-program-registry.v1.json").read_bytes())
        self.assertEqual(set(registry["coordination"]["playtest_observations"]), {"PLAYTEST", "ECO", "VOXELS", "FABRIC"})
        for name, blob in (
            ("T", "a6c3094e72ce8a8bce3557b6db8366747a6d0f12"),
            ("CH", "68138e7ca9b790ab58fa0e1692d2476200926a9e"),
            ("DOCTRINE", "c8e4f1212b789bbf407819cb606ae801cad3726d"),
        ):
            row, = registry["programs"][name]["historical_passport_identities"]
            self.assertEqual(row["passport_blob_sha"], blob)
