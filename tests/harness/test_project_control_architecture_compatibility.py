from __future__ import annotations

import copy
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts" / "control"))

import project_control as pc


R2 = "GLOBAL-P0-2026-08-10-R2"
R3 = "GLOBAL-P0-2026-08-12-R3-REFRESH-R1"
PROGRAM = "G"
BRANCH = "feature/g8-geomorphology"
PASSPORT_PATH = "config/control/branches/feature__g8-geomorphology.v1.json"
HEAD = "1" * 40
BLOB = "2" * 40
MOVED_HEAD = "3" * 40
OTHER_BLOB = "4" * 40
POLICY = {
    "passport_architecture_compatibility": {
        "mode": "EXPLICIT_PER_PROGRAM_HISTORICAL_ALLOWLIST",
        "central_registry_field": "historical_passport_architecture_revisions",
        "historical_identity_registry_field": "historical_passport_identities",
        "historical_identity_required_for_mismatch": True,
        "historical_identity_required_fields": [
            "program",
            "branch",
            "passport_path",
            "architecture_revision",
            "pinned_head_sha",
            "passport_blob_sha",
        ],
        "new_or_refreshed_post_promotion_frontiers_must_use_canonical_revision": True,
    }
}
LEGACY_R2_PROGRAMS_AT_R3_PROMOTION = {"G", "ECO", "T", "CH", "DOCTRINE", "NX"}


class ProjectControlArchitectureCompatibilityTests(unittest.TestCase):
    def _identity(
        self,
        *,
        program: str = PROGRAM,
        branch: str = BRANCH,
        passport_path: str = PASSPORT_PATH,
        architecture_revision: str = R2,
        pinned_head_sha: str = HEAD,
        passport_blob_sha: str = BLOB,
    ) -> dict:
        return {
            "program": program,
            "branch": branch,
            "passport_path": passport_path,
            "architecture_revision": architecture_revision,
            "pinned_head_sha": pinned_head_sha,
            "passport_blob_sha": passport_blob_sha,
        }

    def _central(self, *, identities=None) -> dict:
        return {
            "program": PROGRAM,
            "branch": BRANCH,
            "passport_path": PASSPORT_PATH,
            "historical_passport_architecture_revisions": [R2],
            "historical_passport_identities": (
                [self._identity()] if identities is None else identities
            ),
        }

    def _passport(self, *, program: str = PROGRAM, branch: str = BRANCH, revision: str = R2) -> dict:
        return {
            "program": program,
            "branch": branch,
            "architecture_revision": revision,
        }

    def _decision(
        self,
        *,
        central=None,
        registry=None,
        passport=None,
        policy=None,
        audited_program: str = PROGRAM,
        observed_branch: str = BRANCH,
        observed_passport_path: str = PASSPORT_PATH,
        observed_head_sha: str = HEAD,
        observed_passport_blob_sha: str = BLOB,
    ) -> dict:
        return pc.evaluate_passport_architecture_compatibility(
            self._central() if central is None else central,
            {"architecture_revision": R3} if registry is None else registry,
            self._passport() if passport is None else passport,
            POLICY if policy is None else policy,
            audited_program=audited_program,
            observed_branch=observed_branch,
            observed_passport_path=observed_passport_path,
            observed_head_sha=observed_head_sha,
            observed_passport_blob_sha=observed_passport_blob_sha,
        )

    def _audit_mocked(
        self,
        *,
        central=None,
        passport=None,
        policy=None,
        observed_head_sha: str = HEAD,
        observed_passport_blob_sha: str = BLOB,
        extra_findings=None,
    ) -> dict:
        central = self._central() if central is None else central
        passport = self._passport() if passport is None else passport
        findings = [
            {
                "level": "RED",
                "code": "ARCHITECTURE_REVISION_MISMATCH",
                "detail": f"passport={R2} main={R3}",
            }
        ]
        findings.extend(extra_findings or [])
        original_result = {
            "program": PROGRAM,
            "branch": BRANCH,
            "passport_loaded": True,
            "health_declared": "GREEN",
            "health": "RED",
            "findings": findings,
        }

        def fake_git(*args: str, allow_fail: bool = False) -> str:
            if args == ("rev-parse", f"origin/{BRANCH}"):
                return observed_head_sha
            if args == ("rev-parse", f"origin/{BRANCH}:{PASSPORT_PATH}"):
                return observed_passport_blob_sha
            return ""

        with (
            patch.object(pc, "_ORIGINAL_AUDIT_PROGRAM", return_value=copy.deepcopy(original_result)),
            patch.object(pc._core, "load_branch_json", return_value=copy.deepcopy(passport)),
            patch.object(pc._core, "git", side_effect=fake_git),
        ):
            return pc.audit_program(
                PROGRAM,
                copy.deepcopy(central),
                {"architecture_revision": R3},
                copy.deepcopy(POLICY if policy is None else policy),
                {},
            )

    def assert_architecture_mismatch_red(self, result: dict) -> None:
        self.assertEqual("RED", result["health"], result)
        self.assertTrue(
            any(
                isinstance(finding, dict)
                and finding.get("code") == "ARCHITECTURE_REVISION_MISMATCH"
                and finding.get("level") == "RED"
                for finding in result.get("findings", [])
            ),
            result,
        )

    # A
    def test_a_exact_canonical_match_still_succeeds(self):
        decision = self._decision(
            central={},
            registry={"architecture_revision": R2},
            passport={"architecture_revision": R2},
            policy={},
            audited_program="",
            observed_branch="",
            observed_passport_path="",
            observed_head_sha="",
            observed_passport_blob_sha="",
        )
        self.assertTrue(decision["compatible"])
        self.assertEqual("EXACT_CANONICAL_REVISION", decision["mode"])

    # B
    def test_b_mismatch_without_compatibility_policy_fails_closed(self):
        decision = self._decision(policy={})
        self.assertFalse(decision["compatible"])
        self.assertEqual("STRICT_MISMATCH_POLICY_NOT_ENABLED", decision["mode"])

    # C
    def test_c_missing_central_registry_field_fails_closed(self):
        policy = copy.deepcopy(POLICY)
        policy["passport_architecture_compatibility"].pop("central_registry_field")
        decision = self._decision(policy=policy)
        self.assertFalse(decision["compatible"])
        self.assertEqual("STRICT_MISMATCH_REVISION_POLICY_FIELD_INVALID", decision["mode"])

    # D
    def test_d_empty_central_registry_field_fails_closed(self):
        policy = copy.deepcopy(POLICY)
        policy["passport_architecture_compatibility"]["central_registry_field"] = ""
        self.assertFalse(self._decision(policy=policy)["compatible"])

    # E
    def test_e_wrong_or_non_string_central_registry_field_fails_closed(self):
        for value in ("legacy_revisions", None, 7, ["historical_passport_architecture_revisions"]):
            with self.subTest(value=value):
                policy = copy.deepcopy(POLICY)
                policy["passport_architecture_compatibility"]["central_registry_field"] = value
                self.assertFalse(self._decision(policy=policy)["compatible"])

    # F
    def test_f_missing_historical_identity_registry_field_fails_closed(self):
        policy = copy.deepcopy(POLICY)
        policy["passport_architecture_compatibility"].pop("historical_identity_registry_field")
        decision = self._decision(policy=policy)
        self.assertFalse(decision["compatible"])
        self.assertEqual("STRICT_MISMATCH_IDENTITY_POLICY_FIELD_INVALID", decision["mode"])

    # G
    def test_g_wrong_or_non_string_identity_field_literal_fails_closed(self):
        for value in ("passport_history", "", None, 9):
            with self.subTest(value=value):
                policy = copy.deepcopy(POLICY)
                policy["passport_architecture_compatibility"]["historical_identity_registry_field"] = value
                self.assertFalse(self._decision(policy=policy)["compatible"])

    # H
    def test_h_revision_allowlist_without_identity_list_fails_closed(self):
        central = self._central()
        central.pop("historical_passport_identities")
        decision = self._decision(central=central)
        self.assertFalse(decision["compatible"])
        self.assertEqual("STRICT_MISMATCH_MALFORMED_IDENTITY_LIST", decision["mode"])

    # I
    def test_i_revision_allowlist_plus_exact_immutable_identity_succeeds(self):
        decision = self._decision()
        self.assertTrue(decision["compatible"])
        self.assertEqual("EXPLICIT_HISTORICAL_IDENTITY_ALLOWED", decision["mode"])
        self.assertEqual(1, decision["matching_historical_identities"])

    # J
    def test_j_wrong_program_identity_fails_closed(self):
        central = self._central(identities=[self._identity(program="OTHER")])
        self.assertFalse(self._decision(central=central)["compatible"])

    # K
    def test_k_wrong_branch_identity_fails_closed(self):
        central = self._central(identities=[self._identity(branch="feature/other")])
        self.assertFalse(self._decision(central=central)["compatible"])

    # L
    def test_l_wrong_passport_path_identity_fails_closed(self):
        central = self._central(
            identities=[self._identity(passport_path="config/control/branches/other.json")]
        )
        self.assertFalse(self._decision(central=central)["compatible"])

    # M
    def test_m_wrong_historical_architecture_revision_identity_fails_closed(self):
        central = self._central(identities=[self._identity(architecture_revision="R1")])
        self.assertFalse(self._decision(central=central)["compatible"])

    # N
    def test_n_wrong_pinned_head_fails_closed(self):
        central = self._central(identities=[self._identity(pinned_head_sha=MOVED_HEAD)])
        self.assertFalse(self._decision(central=central)["compatible"])

    # O
    def test_o_wrong_passport_blob_fails_closed(self):
        central = self._central(identities=[self._identity(passport_blob_sha=OTHER_BLOB)])
        self.assertFalse(self._decision(central=central)["compatible"])

    # P
    def test_p_malformed_pinned_sha_fails_closed(self):
        central = self._central(identities=[self._identity(pinned_head_sha="1234")])
        decision = self._decision(central=central)
        self.assertFalse(decision["compatible"])
        self.assertEqual("STRICT_MISMATCH_MALFORMED_IDENTITY_SHA", decision["mode"])

    # Q
    def test_q_malformed_blob_sha_fails_closed(self):
        central = self._central(identities=[self._identity(passport_blob_sha="not-a-sha")])
        self.assertFalse(self._decision(central=central)["compatible"])

    # R
    def test_r_malformed_identity_list_or_record_fails_closed(self):
        cases = [
            "not-a-list",
            [self._identity(), "not-an-object"],
            [{key: value for key, value in self._identity().items() if key != "passport_blob_sha"}],
        ]
        for identities in cases:
            with self.subTest(identities=identities):
                central = self._central(identities=identities)
                self.assertFalse(self._decision(central=central)["compatible"])

    # S
    def test_s_copied_r2_allowlist_to_different_identity_fails_closed(self):
        copied_old_identity = self._identity(
            branch="feature/old-frontier",
            passport_path="config/control/branches/old-frontier.json",
            pinned_head_sha="5" * 40,
            passport_blob_sha="6" * 40,
        )
        central = self._central(identities=[copied_old_identity])
        decision = self._decision(central=central)
        self.assertFalse(decision["compatible"])
        self.assertEqual("STRICT_MISMATCH_HISTORICAL_IDENTITY_NOT_PINNED", decision["mode"])

    # T
    def test_t_new_or_refreshed_r2_frontier_with_copied_allowlist_stays_red(self):
        result = self._audit_mocked(observed_head_sha=MOVED_HEAD)
        self.assert_architecture_mismatch_red(result)

    # U
    def test_u_same_historical_branch_moved_after_pinned_identity_fails_closed(self):
        decision = self._decision(observed_head_sha=MOVED_HEAD)
        self.assertFalse(decision["compatible"])
        self.assertEqual("STRICT_MISMATCH_HISTORICAL_IDENTITY_NOT_PINNED", decision["mode"])

    # V
    def test_v_other_existing_red_finding_remains_red(self):
        result = self._audit_mocked(
            extra_findings=[{"level": "RED", "code": "OTHER_RED", "detail": "still blocking"}]
        )
        self.assertEqual("RED", result["health"])
        self.assertTrue(any(f.get("code") == "OTHER_RED" for f in result["findings"]))
        self.assertFalse(
            any(f.get("code") == "ARCHITECTURE_REVISION_MISMATCH" for f in result["findings"])
        )

    # W
    def test_w_remaining_existing_yellow_remains_yellow(self):
        result = self._audit_mocked(
            extra_findings=[{"level": "YELLOW", "code": "OTHER_YELLOW", "detail": "review"}]
        )
        self.assertEqual("YELLOW", result["health"])
        self.assertTrue(any(f.get("code") == "OTHER_YELLOW" for f in result["findings"]))

    def _load_main_owned_json(self, relative: str) -> dict:
        value = pc._core.load_main_owned(relative)
        self.assertIsInstance(value, dict)
        return value

    def test_live_projection_main_owned_input_delegates_to_origin_main_loader(self):
        path = "config/control/project-program-registry.v1.json"
        sentinel = {"source": "origin/main"}
        with patch.object(pc._core, "load_main_owned", return_value=sentinel) as loader:
            value = self._load_main_owned_json(path)
        self.assertIs(value, sentinel)
        loader.assert_called_once_with(path)

    def _live_refs_available(self, registry: dict) -> bool:
        for key in LEGACY_R2_PROGRAMS_AT_R3_PROMOTION:
            central = registry["programs"].get(key, {})
            branch = str(central.get("branch", ""))
            path = str(central.get("passport_path", ""))
            if not branch or not path or not pc._core.ref_exists(pc._core.remote_ref(branch)):
                return False
            if not pc._core.git(
                "rev-parse", f"{pc._core.remote_ref(branch)}:{path}", allow_fail=True
            ):
                return False
        return True

    def _synthetic_fallback_six(self):
        registry = {
            "architecture_revision": R3,
            "programs": {},
        }
        passports = {}
        for index, key in enumerate(sorted(LEGACY_R2_PROGRAMS_AT_R3_PROMOTION), 1):
            branch = f"feature/{key.lower()}-historical"
            path = f"config/control/branches/{key.lower()}-historical.json"
            head = f"{index:x}" * 40
            blob = f"{index + 6:x}" * 40
            registry["programs"][key] = {
                "program": key,
                "branch": branch,
                "passport_path": path,
                "historical_passport_architecture_revisions": [R2],
                "historical_passport_identities": [
                    {
                        "program": key,
                        "branch": branch,
                        "passport_path": path,
                        "architecture_revision": R2,
                        "pinned_head_sha": head,
                        "passport_blob_sha": blob,
                    }
                ],
            }
            passports[key] = (
                {"program": key, "branch": branch, "architecture_revision": R2},
                head,
                blob,
            )
        return registry, passports

    def _synthetic_r3_inputs(self):
        registry = copy.deepcopy(self._load_main_owned_json("config/control/project-program-registry.v1.json"))
        if not self._live_refs_available(registry):
            if os.environ.get("GITHUB_ACTIONS") == "true":
                self.fail("GitHub Actions must fetch all historical branch refs for the live R3 regression")
            return None

        policy = copy.deepcopy(self._load_main_owned_json("config/control/project-control-policy.v1.json"))
        ownership = copy.deepcopy(self._load_main_owned_json("config/control/architecture-ownership.v1.json"))
        registry["architecture_revision"] = R3
        policy["architecture_revision"] = R3
        ownership["architecture_revision"] = R3

        seen_historical = set()
        seen_canonical = set()
        for key in LEGACY_R2_PROGRAMS_AT_R3_PROMOTION:
            central = registry["programs"][key]
            branch = str(central["branch"])
            path = str(central["passport_path"])
            branch_ref = pc._core.remote_ref(branch)
            passport = pc._core.load_branch_json(branch_ref, path)
            self.assertIsNotNone(passport, (key, branch, path))
            current_revision = passport.get("architecture_revision")
            self.assertIn(current_revision, (R2, R3), key)
            if current_revision == R3:
                seen_canonical.add(key)
                continue

            head = pc._core.git("rev-parse", branch_ref, allow_fail=True)
            blob = pc._core.git("rev-parse", f"{branch_ref}:{path}", allow_fail=True)
            self.assertRegex(head, r"^[0-9a-f]{40}$")
            self.assertRegex(blob, r"^[0-9a-f]{40}$")
            central["historical_passport_architecture_revisions"] = [R2]
            central["historical_passport_identities"] = [
                {
                    "program": key,
                    "branch": branch,
                    "passport_path": path,
                    "architecture_revision": R2,
                    "pinned_head_sha": head,
                    "passport_blob_sha": blob,
                }
            ]
            seen_historical.add(key)
        self.assertEqual(
            LEGACY_R2_PROGRAMS_AT_R3_PROMOTION,
            seen_historical | seen_canonical,
        )
        return registry, policy, ownership

    # X
    def _audit_r3_compatibility(self):
        live = self._synthetic_r3_inputs()
        if live is None:
            registry, passports = self._synthetic_fallback_six()
            for key, central in registry["programs"].items():
                passport, head, blob = passports[key]
                decision = pc.evaluate_passport_architecture_compatibility(
                    central,
                    registry,
                    passport,
                    POLICY,
                    audited_program=key,
                    observed_branch=central["branch"],
                    observed_passport_path=central["passport_path"],
                    observed_head_sha=head,
                    observed_passport_blob_sha=blob,
                )
                self.assertTrue(decision["compatible"], (key, decision))
            self.assertEqual(LEGACY_R2_PROGRAMS_AT_R3_PROMOTION, set(registry["programs"]))
            return []

        registry, policy, ownership = live
        results = []
        seen_historical = set()
        seen_canonical = set()
        for key, central in registry["programs"].items():
            if not isinstance(central, dict):
                continue
            branch = str(central.get("branch", ""))
            passport_path = str(central.get("passport_path", ""))
            passport_revision = None
            if branch and passport_path:
                passport = pc._core.load_branch_json(pc._core.remote_ref(branch), passport_path)
                if passport:
                    passport_revision = passport.get("architecture_revision")
                    if passport_revision == R2:
                        self.assertIn(key, LEGACY_R2_PROGRAMS_AT_R3_PROMOTION, (key, branch, passport_path))
                        seen_historical.add(key)
                    elif passport_revision == R3 and key in LEGACY_R2_PROGRAMS_AT_R3_PROMOTION:
                        seen_canonical.add(key)
            result = pc.audit_program(key, central, registry, policy, ownership)
            results.append(result)
            if key in LEGACY_R2_PROGRAMS_AT_R3_PROMOTION and result.get("passport_loaded"):
                self.assertFalse(
                    any(f.get("code") == "ARCHITECTURE_REVISION_MISMATCH" for f in result.get("findings", [])),
                    (key, result.get("findings")),
                )
                expected_mode = (
                    "EXPLICIT_HISTORICAL_IDENTITY_ALLOWED"
                    if passport_revision == R2
                    else "EXACT_CANONICAL_REVISION"
                )
                self.assertEqual(
                    expected_mode,
                    result.get("architecture_compatibility", {}).get("mode"),
                    key,
                )

        self.assertEqual(
            LEGACY_R2_PROGRAMS_AT_R3_PROMOTION,
            seen_historical | seen_canonical,
        )
        return results

    PRE_EARTH_MAIN = "2f24e415d955eb1cccf8b64cc5bfb2395a2112a1"
    EARTH_MAIN = "185f80d21c55abea0a4694bad924f709cd5f9e25"
    REGIONAL_MAIN = "dbdfd95c7ab8c826cc2ada9ff6c27f03dba48952"
    LOGGING_MAIN = "a6c1de3508e2a20bd824e53aeefdf24cb15566a1"
    STATION_MAIN = "bdc5b8dfd23e0f996d1e7b6ee042b8436baa0621"

    FABRIC_MAIN = "e8993aee8926874b6ccd1d234a383f3692f57610"
    PLANET_MAIN = "edf827cf7868ae6c91c0269d234bb96056716dd4"
    INVENTORY_BASE = "999c00c23c0777923f74014b6c6405783465ff8e"
    INVENTORY_M4_TREE = "8d2c9824baa811bb388c0bc1a0418f682bfb667f"

    INVENTORY_MAIN = "2e6a13e536e1c539abe29a566aba728c01d27190"
    GRID_M4_TREE = "6c291d335213eabfe43e2791c4067df4c8d2d656"

    GRID_MAIN = "bbe87737e55dcedd5c4147c86236e07fabfa2063"
    PASSENGER_M4_TREE = "4096d83487852d143a3e9057a4cde84809b05956"

    def _reviewed_m4_tail(self, main):
        # Walk first-parent changes, including changes reverted before the tip.
        # The merge SHA of #947 is unknown before integration. Bind that one
        # transition to the exact reviewed M4 tree, never to a branch name.
        git = pc._core.git
        m4 = "scripts/runtime/networked_gameplay/m4"
        changes = git("log", "--first-parent", "--reverse", "--format=%H",
                      self.REGIONAL_MAIN + ".." + main, "--", m4).splitlines()
        self.assertEqual([self.FABRIC_MAIN, self.PLANET_MAIN], changes[:2])
        self.assertLessEqual(len(changes), 5, changes)
        expected = [
            {"earth_backpack.gd", "earth_regional_graph.gd"},  # #941
            {"canonical_multiplayer_grip.gd"},  # #944
        ]
        if len(changes) >= 3:
            self.assertEqual(self.INVENTORY_BASE, git("merge-base", self.INVENTORY_BASE, changes[2]))
            self.assertEqual(self.INVENTORY_M4_TREE, git("rev-parse", changes[2] + ":" + m4))
            expected.append({
                "canonical_multiplayer_grip.gd",
                "canonical_multiplayer_item_graph_service.gd",
                "canonical_multiplayer_item_graph_service_p1.gd",
                "earth_backpack.gd", "earth_chests.gd",
                "earth_regional_graph.gd", "earth_regional_items.gd",
            })
        if len(changes) >= 4:
            self.assertEqual(self.INVENTORY_MAIN, changes[2])
            self.assertEqual(self.GRID_M4_TREE, git("rev-parse", changes[3] + ":" + m4))
            expected.append({
                "canonical_multiplayer_grip.gd", "earth_chests.gd",
                "earth_grid_mounts.gd", "earth_regional_graph.gd",
            })
        if len(changes) == 5:
            self.assertEqual(self.GRID_MAIN, changes[3])
            self.assertEqual(self.PASSENGER_M4_TREE, git("rev-parse", changes[4] + ":" + m4))
            expected.append({"canonical_multiplayer_grip.gd", "earth_grid_mounts.gd"})
        reviewed = set()
        for commit, names in zip(changes, expected, strict=True):
            delta = git("diff", "--no-renames", "--name-only", commit + "^1", commit, "--", m4)
            self.assertEqual({m4 + "/" + name for name in names}, set(delta.splitlines()))
            reviewed.update(delta.splitlines())
        return reviewed

    def test_x_historical_r2_and_refreshed_r3_passports_use_correct_compatibility_mode(self):
        # Live passport and ownership checks remain strict. The Earth merge touched
        # critical dependencies watched by older branches. PC0 still reports them.
        results = self._audit_r3_compatibility()
        for result in results:
            if not result.get("blocks_global_progress", True) or result["health"] != "RED":
                continue
            self.assertEqual("V0", result["program"], result)
            errors = [f["code"] for f in result["findings"] if f["level"] == "RED"]
            self.assertEqual(["CRITICAL_DEPENDENCY_DRIFT"], errors, result)
            paths = set(result["critical_dependency_drift"])
            self.assertTrue(paths)
            reviewed = {
                "scripts/runtime/networked_gameplay/m4/" + name for name in (
                    "canonical_multiplayer_grip.gd",
                    "canonical_multiplayer_item_graph_service.gd",
                    "canonical_multiplayer_item_graph_service_base.gd",
                    "canonical_multiplayer_item_graph_service_p3.gd",
                    "canonical_multiplayer_item_graph_service_p4.gd",
                    "canonical_multiplayer_item_graph_service_p5.gd",
                    "earth_backpack.gd",
                )
            }
            changed = pc._core.git("diff", "--name-only", self.PRE_EARTH_MAIN, self.EARTH_MAIN)
            self.assertLessEqual(reviewed, set(changed.splitlines()))

            # PR #915 changed four reviewed files and added exactly two. Keep
            # both review boundaries, including the interval between merges.
            m4 = "scripts/runtime/networked_gameplay/m4/"
            station = {m4 + name for name in (
                "canonical_multiplayer_grip.gd",
                "canonical_multiplayer_item_graph_service.gd",
                "canonical_multiplayer_item_graph_service_base.gd",
                "canonical_multiplayer_item_graph_service_p5.gd",
                "earth_chests.gd",
                "earth_chests.gd.uid",
            )}
            before_station = self.STATION_MAIN + "^1"
            delta = pc._core.git("diff", "--no-renames", "--name-only",
                                 before_station, self.STATION_MAIN, "--", m4)
            self.assertEqual(station, set(delta.splitlines()))
            # PR #931 added the axe to the backpack and grip. Check the exact
            # merge delta and keep the intervals on either side protected.
            before_logging = self.LOGGING_MAIN + "^1"
            logging = {m4 + "canonical_multiplayer_grip.gd", m4 + "earth_backpack.gd"}
            delta = pc._core.git("diff", "--no-renames", "--name-only",
                                 before_logging, self.LOGGING_MAIN, "--", m4)
            self.assertEqual(logging, set(delta.splitlines()))
            # PR #936 introduces only the regional graph and item handoff.
            before_regional = self.REGIONAL_MAIN + "^1"
            regional = {m4 + "earth_regional_graph.gd", m4 + "earth_regional_items.gd"}
            delta = pc._core.git("diff", "--no-renames", "--name-only",
                                 before_regional, self.REGIONAL_MAIN, "--", m4)
            self.assertEqual(regional, set(delta.splitlines()))
            tail = self._reviewed_m4_tail("origin/main")
            self.assertLessEqual(paths, reviewed | station | logging | regional | tail)
            for start, end in (
                (self.EARTH_MAIN, before_station),
                (self.STATION_MAIN, before_logging),
                (self.LOGGING_MAIN, before_regional),
                (self.REGIONAL_MAIN, self.FABRIC_MAIN + "^1"),
                (self.FABRIC_MAIN, self.PLANET_MAIN + "^1"),
            ):
                subsequent = pc._core.git("diff", "--no-renames", "--name-only", start, end)
                self.assertEqual(set(), paths.intersection(subsequent.splitlines()), (start, end))

    def test_x_pre_earth_r2_projection_has_no_blocking_red(self):
        # Reproduce the aggregate assertion on the exact refs before PR #892.
        heads = {
            "G": "cf9bf347dbdd0b0641d9f734849b6a1746cf6750",
            "ECO": "36d07b608b10af536620f0328ec975b3c97565b1",
            "T": "629645cacd3b0dbf3a6787c0cfb5a5793c82c7dd",
            "CH": "32b161cfacee44f7a44f72b99471903c1affa817",
            "DOCTRINE": "f16ecbae0a60b3f2c1cf58416d3c6b63c14f1463",
            "NX": "8a3e62920c016ad30f69d4089c1e63182c44a6da",
            "V0": "d942601cca0790c7e1bcdca817cca66e144dd832",
        }
        registry = json.loads(pc._core.git(
            "show", f"{self.PRE_EARTH_MAIN}:config/control/project-program-registry.v1.json"
        ))
        refs = {"main": self.PRE_EARTH_MAIN}
        refs.update({registry["programs"][key]["branch"]: sha for key, sha in heads.items()})
        with tempfile.TemporaryDirectory() as directory:
            tree = Path(directory)
            subprocess.run(["git", "init", "--quiet", str(tree)], check=True)
            objects = pc._core.git("rev-parse", "--path-format=absolute", "--git-path", "objects")
            (tree / ".git/objects/info/alternates").write_bytes((objects + "\n").encode("utf-8"))
            for branch, sha in refs.items():
                subprocess.run(["git", "update-ref", "refs/remotes/origin/" + branch, sha],
                               cwd=tree, check=True)
            with patch.object(pc._core, "ROOT", tree):
                results = self._audit_r3_compatibility()
        self.assertTrue(results)
        blocking_health = "GREEN"
        for result in results:
            if not result.get("blocks_global_progress", True):
                continue
            if pc.HEALTH_RANK.get(result.get("health", "GREEN"), 0) > pc.HEALTH_RANK[blocking_health]:
                blocking_health = result["health"]
        self.assertNotEqual(
            "RED",
            blocking_health,
            [(r["program"], r["health"], r.get("findings")) for r in results],
        )

    def _live_or_mocked_g_result(self, mutator):
        live = self._synthetic_r3_inputs()
        if live is None:
            central = self._central()
            mutator(central)
            return self._audit_mocked(central=central)
        registry, policy, ownership = live
        central = registry["programs"]["G"]
        mutator(central)
        return pc.audit_program("G", central, registry, policy, ownership)

    # Y
    def test_y_remove_g_revision_allowlist_restores_red(self):
        def mutate(central):
            central.pop("historical_passport_architecture_revisions", None)

        result = self._live_or_mocked_g_result(mutate)
        self.assert_architecture_mismatch_red(result)

    # Z
    def test_z_alter_only_g_pinned_head_restores_red(self):
        def mutate(central):
            central["historical_passport_identities"][0]["pinned_head_sha"] = "a" * 40

        result = self._live_or_mocked_g_result(mutate)
        self.assert_architecture_mismatch_red(result)

    # AA
    def test_aa_alter_only_g_passport_blob_restores_red(self):
        def mutate(central):
            central["historical_passport_identities"][0]["passport_blob_sha"] = "b" * 40

        result = self._live_or_mocked_g_result(mutate)
        self.assert_architecture_mismatch_red(result)


if __name__ == "__main__":
    unittest.main()
