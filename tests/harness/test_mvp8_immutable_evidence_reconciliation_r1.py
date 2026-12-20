"""Focused fail-closed tests for immutable MVP8 legacy evidence quarantine.

Canonical evidence history remains unchanged; the per-epoch reconciliation
manifest is the only new authorization filter. These tests run against an
exact Git checkout, not copied fixture claims.
"""
from __future__ import annotations

import copy
import json
import subprocess
import sys
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))

from harness.contracts import ContractBundle, ContractValidationError, read_json
from harness.state_builder import _load_evidence_maps, _select_authoritative_evidence_paths
import harness.state_builder as state_builder

EPOCH = ROOT / "config/control/harness/executions/E2026-09-09-V0-MVP-R1"
MANIFEST = EPOCH / "evidence-ledger-reconciliation.v1.json"
PRELIM = EPOCH / "evidence/MVP8-EVIDENCE-MAP-90BC1026-R1.v1.json"
VALID = EPOCH / "evidence/MVP7-EVIDENCE-MAP-AD48B24D-R1.v1.json"
WORK_ORDER = "V0-MVP-R1-WO-001"
PIN = "9d6d6c676fdca3501ec35b8962c8dca36eaccfd7"


class TestImmutableMvp8EvidenceReconciliation(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.bundle = ContractBundle.load(ROOT)
        cls.manifest = read_json(MANIFEST)
        cls.prelim = read_json(PRELIM)

    def test_history_preserved_and_exact_pin(self) -> None:
        self.assertTrue(PRELIM.is_file())
        self.assertEqual(
            subprocess.check_output(
                ["git", "rev-parse", "HEAD:" + PRELIM.relative_to(ROOT).as_posix()],
                cwd=ROOT, text=True,
            ).strip(), PIN)
        history = subprocess.check_output(
            ["git", "log", "--format=%H", "--", PRELIM.relative_to(ROOT).as_posix()],
            cwd=ROOT, text=True,
        ).strip().splitlines()
        self.assertEqual(history, ["918672b63af4fc938465ad726c6290a0be6a2402"])
        self.assertEqual(self.manifest["quarantined_evidence"][0]["git_blob_sha"], PIN)

    def test_raw_claim_still_rejected_by_unmodified_schema(self) -> None:
        # RED control: the historical file is invalid, and quarantine must
        # not silently translate PENDING to PASS or soften schema enums.
        with self.assertRaisesRegex(ContractValidationError, "SCHEMA_INVALID") as result:
            self.bundle.validate("evidence_map_schema", self.prelim, "raw-historical")

        for field in ("focused_validation", "full_regression", "pc0", "directional_pc0", "review_verdict"):
            self.assertIn(field + ":", str(result.exception))

    def test_authoritative_selection_excludes_only_pinned_history(self) -> None:
        selected = _select_authoritative_evidence_paths(
            self.bundle, EPOCH / "evidence", WORK_ORDER)
        self.assertNotIn(PRELIM, selected)
        self.assertIn(VALID, selected)
        maps = _load_evidence_maps(self.bundle, EPOCH / "evidence", WORK_ORDER)
        self.assertTrue(maps)
        for item in maps:
            self.bundle.validate("evidence_map_schema", item, "selected")
            self.assertNotEqual(item.get("evidence_head_sha"), self.prelim["evidence_head_sha"])
        self.assertEqual(
            self.bundle.contracts["evidence_map_schema"]["properties"]["pc0"]["enum"],
            ["NON_RED", "RED", "NOT_RUN"])

    def test_final_leaf_matches_event_and_exact_independent_results(self):
        event = read_json(EPOCH / "events" / WORK_ORDER / "0068-mvp8-evidence-map-final.v1.json")
        review, verification, closure = [read_json(ROOT / path) for path in event["evidence_paths"]]
        maps = _load_evidence_maps(self.bundle, EPOCH / "evidence", WORK_ORDER)
        final = read_json(EPOCH / "evidence/MVP8-EVIDENCE-MAP-DC6E7FFF-R1.v1.json")
        self.assertEqual(maps[:2], [read_json(VALID), final])
        self.assertEqual(final["evidence_head_sha"], "dc6e7fffa27d764ea09ded949d50b99a32fa4d9b")
        for head, tree in [(event["head_sha"], event["tree_sha"]),
                           (review["reviewed_head"], review["reviewed_tree"]),
                           (verification["product_head"], verification["product_tree"]),
                           (closure["product"]["head"], closure["product"]["tree"])]:
            self.assertEqual(head, final["evidence_head_sha"])
            self.assertEqual(tree, "8fc0044ff42ad502e6457593a185465af7d2a825")
        self.assertEqual(final["review_verdict"], review["verdict"])
        self.assertEqual(verification["verdict"], "VERIFIED")
        self.assertEqual(closure["exact_windows"]["checks"], "20/20")
        self.assertEqual(closure["exact_windows"]["negative_controls"], "14/14")
        self.assertTrue(closure["world_core"]["windows"]["passed"])
        self.assertEqual(closure["world_core"]["linux_exact_final_subject"]["result"], "SUCCESS")
        self.assertEqual((final["focused_validation"], final["full_regression"]), ("PASS", "PASS"))
        self.assertEqual(verification["pc0"]["bound_subject_head"], self.prelim["evidence_head_sha"])
        self.assertEqual((final["pc0"], final["directional_pc0"]), ("NOT_RUN", "NOT_RUN"))

    def test_tampered_blob_pin_fails_closed(self) -> None:
        bad = copy.deepcopy(self.manifest)
        bad["quarantined_evidence"][0]["git_blob_sha"] = "0" * 40
        original = state_builder._read_exact_git_blob_json

        def substitute(root, path: Path, *args):
            return bad if path.resolve() == MANIFEST.resolve() else original(root, path, *args)

        with mock.patch.object(state_builder, "_read_exact_git_blob_json", side_effect=substitute):
            with self.assertRaisesRegex(
                ContractValidationError, "EVIDENCE_RECONCILIATION_BLOB_MISMATCH"
            ):
                _select_authoritative_evidence_paths(
                    self.bundle, EPOCH / "evidence", WORK_ORDER)

    def test_wildcard_or_missing_quarantine_refused(self) -> None:
        for kind in ("wildcard", "empty", "missing", "duplicate"):
            with self.subTest(kind=kind):
                bad = copy.deepcopy(self.manifest)
                if kind == "wildcard":
                    bad["quarantined_evidence"][0]["path"] += "*"
                    expected = "EVIDENCE_RECONCILIATION_RECORD_INVALID"
                elif kind == "missing":
                    bad["quarantined_evidence"][0]["path"] += ".missing"
                    expected = "EVIDENCE_RECONCILIATION_PATH_INVALID"
                elif kind == "duplicate":
                    bad["quarantined_evidence"] *= 2
                    expected = "EVIDENCE_RECONCILIATION_PATH_DUPLICATE"
                else:
                    bad["quarantined_evidence"] = []
                    expected = "EVIDENCE_RECONCILIATION_QUARANTINE_EMPTY"
                original = state_builder._read_exact_git_blob_json

                def substitute(root, path: Path, *args):
                    return bad if path.resolve() == MANIFEST.resolve() else original(root, path, *args)

                with mock.patch.object(state_builder, "_read_exact_git_blob_json", side_effect=substitute):
                    with self.assertRaisesRegex(ContractValidationError, expected):
                        _select_authoritative_evidence_paths(
                            self.bundle, EPOCH / "evidence", WORK_ORDER)


if __name__ == "__main__":
    unittest.main()
