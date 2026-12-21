"""ACT0 compatibility tests for current-main MVP verification carriers.

The canonical ACT0 suite is reused from the current main blob. Only the fixture
lineage and the MVP-progress-specific assertions are specialized here: synthetic
authority fixtures start from the fetched canonical control main, where later MVP
progress events never existed, so append-only history is preserved without
presenting an old policy snapshot as current H0 provenance.
"""
from __future__ import annotations

from contextlib import contextmanager
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

from tests.harness import mvp_act0_base as base

ROOT = base.ROOT
BASE = base.BASE
P7 = base.P7
MVP = base.MVP
BRANCH = base.BRANCH
EPOCH = base.EPOCH
WO = base.WO
H = base.H
EX = base.EX
git = base.git
read = base.read

V0_ACCEPTED_HEAD = "a1db0c66762bee887f0bf2643f7c000961e64520"
ACT0_CONTROL_MAIN = "6b336af8faeadbd7f69c96b62dc30d25150f45a7"
V0_FINAL_MERGE_HEAD = "eadb2b99320439a608cd6fdc3561993513baf0c0"
CRITICAL_V0_PREFIXES = (
    "scripts/runtime/networked_gameplay/mvp",
    "scripts/runtime/networked_gameplay/m4",
    "scripts/runtime/networked_gameplay/services",
    "scripts/runtime/networked_gameplay/networked_gameplay_service_p2.gd",
    "scripts/network/prediction/predicted_item_interaction_journal.gd",
    "scripts/simulation",
    "scenes/labs/mvp",
    "tests/runtime/test_v0_mvp_",
    "tests/integration/test_v0_mvp_",
    "tests/fixtures/v0_mvp",
)


class MVPAct0Tests(base.MVPAct0Tests):
    @contextmanager
    def fixture(self, adopted: bool):
        """Use canonical authority plus the exact candidate Harness implementation.

        Authority JSON stays on the historical control base. Overlay the exact
        committed Python package together, including dependencies of the reducer
        and routing code. A single copied module can silently exercise old logic.

        Teardown is intentionally non-authorizing: the fixture directory is ephemeral
        test scratch space, so a transient filesystem cleanup race must not replace the
        already-computed Harness verdict with a false test failure.
        """
        tmp = tempfile.mkdtemp(prefix="act0-authority-")
        try:
            root = Path(tmp) / "repo"
            subprocess.run(
                [
                    "git", "clone", "--quiet", "--shared",
                    "-c", "maintenance.auto=false",
                    "-c", "gc.auto=0",
                    "-c", "gc.autoDetach=false",
                    str(ROOT), str(root),
                ],
                check=True,
            )
            current_main = git(ROOT, "rev-parse", "origin/main")
            subprocess.run(
                ["git", "merge-base", "--is-ancestor", ACT0_CONTROL_MAIN, current_main],
                cwd=ROOT,
                check=True,
            )
            control_main = ACT0_CONTROL_MAIN
            candidate_head = git(ROOT, "rev-parse", "HEAD")
            git(root, "checkout", "--quiet", "-B", BRANCH, control_main)
            git(root, "update-ref", "refs/remotes/origin/main", control_main if adopted else BASE)

            package = "scripts/harness"
            if git(root, "diff", "--name-only", control_main, candidate_head, "--", package):
                git(root, "restore", "--source", candidate_head, "--staged", "--worktree", "--", package)
                git(
                    root,
                    "-c", "user.name=ACT0 candidate harness fixture",
                    "-c", "user.email=fixture@example.invalid",
                    "commit", "-qm", "test-only candidate Harness implementation",
                )
            yield root
        finally:
            shutil.rmtree(tmp, ignore_errors=True)


    def test_adopted_control_routes_to_mvp_and_requires_epoch_audit(self):
        # The frozen ACT0 module predates the Director-first movement policy.
        with self.fixture(adopted=True) as root:
            code, payload = self.cli(root, "drive")
            self.assertEqual(0, code, payload)
            self.assertEqual(MVP, payload["selected_checkpoint"])
            self.assertEqual("MAIN_MOVED_REVIEW_REQUIRED", payload["epoch"]["validation"]["status"])
            self.assertTrue(payload["continuation_blocked"])
            self.assertFalse(payload["next"]["mission_complete"])
            self.assertEqual("DIRECTOR", payload["next"]["next_actor"])
            self.assertEqual("RUN_MAIN_MOVEMENT_EPOCH_AUDIT_AND_ROUTE_RESULT", payload["next"]["next_action"])
            code, closed = self.cli(root, "close-mission")
            self.assertEqual(8, code, closed)

    def test_all_p7_execution_and_acceptance_blobs_are_unchanged(self):
        """Freeze the accepted V0 merge, without reserving successor runtime forever."""
        current_main = git(ROOT, "rev-parse", "origin/main")
        subprocess.run(
            ["git", "merge-base", "--is-ancestor", V0_FINAL_MERGE_HEAD, current_main],
            cwd=ROOT,
            check=True,
        )
        subprocess.run(
            ["git", "merge-base", "--is-ancestor", V0_ACCEPTED_HEAD, V0_FINAL_MERGE_HEAD],
            cwd=ROOT,
            check=True,
        )

        for prefix in CRITICAL_V0_PREFIXES:
            with self.subTest(prefix=prefix):
                self.assertEqual(
                    "",
                    git(
                        ROOT,
                        "diff",
                        "--name-only",
                        V0_ACCEPTED_HEAD,
                        V0_FINAL_MERGE_HEAD,
                        "--",
                        prefix,
                    ),
                    prefix,
                )

        historical_main_act0 = subprocess.check_output(
            ["git", "show", f"{ACT0_CONTROL_MAIN}:tests/harness/test_v0_mvp_act0.py"],
            cwd=ROOT,
        )
        self.assertEqual(
            historical_main_act0,
            (ROOT / "tests/harness/mvp_act0_base.py").read_bytes(),
            "ACT0 base module must remain the exact historical control-main test blob",
        )

    def test_current_mvp_work_order_snapshot_matches_latest_committed_event(self):
        order = read(EX + "/work-orders/" + WO + ".v1.json")
        directory = ROOT / EX / "events" / WO
        events = [json.loads(path.read_text(encoding="utf-8")) for path in directory.glob("*.json")]
        self.assertTrue(events)
        latest = max(events, key=lambda event: event["sequence"])
        self.assertEqual(latest["work_state"], order["state"])

    def test_preimplementation_fixture_never_deletes_future_ledger_events(self):
        with self.fixture(adopted=True) as root:
            event_dir = root / EX / "events" / WO
            self.assertFalse((event_dir / "0004-mvp1-shared-graphical-scene-implementation.v1.json").exists())
            control_main = git(ROOT, "rev-parse", "origin/main")
            deleted = git(
                root,
                "log",
                "--diff-filter=D",
                "--format=%H",
                control_main + "..HEAD",
                "--",
                EX + "/events/" + WO,
            )
            self.assertEqual("", deleted)
