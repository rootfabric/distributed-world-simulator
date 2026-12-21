from __future__ import annotations

import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts" / "control"))

import project_control as pc


class MergedBranchOverlapTests(unittest.TestCase):
    def _program(self, name: str, head: str) -> dict:
        return {
            "program": name,
            "branch": f"feature/{name.lower()}",
            "head": head,
            "scope_changed_files": ["tests/harness/shared_contract.py"],
            "health": "GREEN",
            "findings": [],
        }

    @staticmethod
    def _policy() -> dict:
        return {"overlap_policy": {"ignored_patterns": [], "yellow_patterns": []}}

    def test_fully_merged_branch_does_not_create_concurrent_overlap(self) -> None:
        merged_head = "a" * 40
        active_head = "b" * 40
        programs = [self._program("V0", merged_head), self._program("NX", active_head)]

        def fake_git(*args: str, allow_fail: bool = False) -> str:
            self.assertEqual(("merge-base",), args[:1])
            head = args[1]
            return merged_head if head == merged_head else "c" * 40

        with patch.object(pc._core, "git", side_effect=fake_git):
            overlaps = pc.apply_cross_branch_overlap(programs, self._policy())

        self.assertEqual([], overlaps)
        self.assertEqual("GREEN", programs[0]["health"])
        self.assertEqual("GREEN", programs[1]["health"])
        self.assertEqual("FULLY_MERGED_INTO_MAIN", programs[0]["overlap_scope_state"])
        self.assertEqual(["tests/harness/shared_contract.py"], programs[0]["scope_changed_files"])

    def test_two_unmerged_branches_still_fail_red_on_contract_overlap(self) -> None:
        left_head = "d" * 40
        right_head = "e" * 40
        programs = [self._program("V0", left_head), self._program("NX", right_head)]

        with patch.object(pc._core, "git", return_value="f" * 40):
            overlaps = pc.apply_cross_branch_overlap(programs, self._policy())

        self.assertEqual(1, len(overlaps))
        self.assertEqual("RED", programs[0]["health"])
        self.assertEqual("RED", programs[1]["health"])
        self.assertEqual("CROSS_BRANCH_RUNTIME_OR_CONTRACT_OVERLAP", programs[0]["findings"][0]["code"])


    def test_dev_flow_exact_copies_only_and_real_conflicts_survive(self):
        paths = list(pc._DEV_FLOW_PATHS)
        shared = "scripts/runtime/networked_gameplay/m4/canonical_multiplayer_item_graph_service.gd"
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)

            def git(*args: str) -> str:
                return subprocess.check_output(
                    ["git", "-c", "user.name=PC0 fixture", "-c", "user.email=pc0@example.invalid",
                     "-c", "core.autocrlf=false", *args], cwd=root, text=True,
                ).strip()

            git("init", "-q")
            for path in paths:
                target = root / path
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(path.encode())
            git("add", "--", *paths)
            git("commit", "-qm", "activation")
            activation = git("rev-parse", "HEAD")
            git("update-ref", "refs/remotes/origin/main", activation)

            def commit(label: str) -> str:
                git("commit", "--allow-empty", "-qm", label)
                return git("rev-parse", "HEAD")

            left = commit("V0")
            right = commit("NX")
            git("update-index", "--chmod=+x", paths[-1])
            mode_change = commit("mode drift")
            git("read-tree", activation)
            git("update-index", "--force-remove", paths[0])
            missing = commit("missing document")
            git("read-tree", activation)
            (root / paths[-1]).write_bytes(b"modified logic")
            git("add", "--", paths[-1])
            different = commit("content drift")

            def run(a, b, extra=()):
                programs = [self._program("V0", a), self._program("NX", b)]
                for item in programs:
                    item["scope_changed_files"] = paths + list(extra)
                result = pc.apply_cross_branch_overlap(programs, self._policy())
                for item in programs:
                    self.assertEqual(paths + list(extra), item["scope_changed_files"])
                return result, programs

            with patch.object(pc._core, "ROOT", root), patch.object(pc, "_DEV_FLOW_ACTIVATION", activation):
                overlaps, programs = run(left, right)
                self.assertEqual([], overlaps)
                self.assertEqual(paths, programs[0]["overlap_main_equivalent_files"])
                overlaps, programs = run(left, right, [shared])
                self.assertEqual([shared], overlaps[0]["files"])
                self.assertEqual("RED", programs[1]["health"])
                for head in (mode_change, missing, different, "f" * 40):
                    with self.subTest(head=head):
                        overlaps, programs = run(left, head)
                        self.assertEqual("RED", overlaps[0]["level"])
                        self.assertEqual(paths, overlaps[0]["files"])
                        self.assertNotIn("overlap_main_equivalent_files", programs[0])
                # Even two identical participants cannot replace canonical main.
                self.assertEqual("RED", run(different, different)[0][0]["level"])
                git("update-ref", "refs/remotes/origin/main", different)
                # Keep the participant commits outside the new main history.
                git("read-tree", activation)
                new_left = commit("left")
                new_right = commit("right")
                self.assertEqual("RED", run(new_left, new_right)[0][0]["level"])
                git("update-ref", "-d", "refs/remotes/origin/main")
                self.assertEqual("RED", run(new_left, new_right)[0][0]["level"])

    def test_dev_flow_activation_and_observed_branch_heads_match(self):
        activation = pc._dev_flow_tree(pc._DEV_FLOW_ACTIVATION)
        self.assertTrue(activation)
        for head in ("8a3e62920c016ad30f69d4089c1e63182c44a6da", "d942601cca0790c7e1bcdca817cca66e144dd832", "e3e9a3b98845a936e42826910f8162e6ec5df2e4"):
            self.assertEqual(activation, pc._dev_flow_tree(head))


if __name__ == "__main__":
    unittest.main()
