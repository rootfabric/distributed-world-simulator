"""Real Git regressions for the fast path and non-authorizing development view."""
from __future__ import annotations

from contextlib import nullcontext, redirect_stdout
from fnmatch import fnmatchcase
from io import StringIO
import json
from pathlib import Path
import subprocess
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))

from harness import cli
from harness.contracts import ContractValidationError
from harness.development_preview import development_milestones
from harness.evidence_provenance import committed_bytes
from harness.git_snapshot import active, pinned_reads, pinned_text, scoped_reads
from harness.state_builder import _validate_event_git_provenance

PREFIX = "config/control/harness/executions/E-TEST/events/WO"
EVENT = PREFIX + "/0001.json"


class GitFlowTests(unittest.TestCase):
    def git(self, *args):
        return subprocess.check_output(["git", *args], cwd=self.root).decode().strip()

    def save(self, name, data):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)

    def commit(self, reason):
        self.git("add", "-A")
        self.git("commit", "-qm", reason)
        return self.git("rev-parse", "HEAD")

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.git("init", "-q", "-b", "main")
        self.git("config", "user.name", "Harness fixture")
        self.git("config", "user.email", "fixture@example.invalid")
        self.git("config", "core.autocrlf", "false")
        self.save(".gitattributes", b"*.json text eol=lf\n")
        self.base = self.commit("baseline")
        self.git("update-ref", "refs/remotes/origin/main", self.base)
        self.event = {"event_id": "one", "head_sha": self.base}
        self.data = json.dumps(self.event).encode() + b"\n"
        self.save(EVENT, self.data)
        self.tip = self.commit("record")

    def invoke(self, *args):
        stream = StringIO()
        with redirect_stdout(stream):
            code = cli.main([*args, "--root", str(self.root)])
        return code, json.loads(stream.getvalue())

    def test_batch_count_independent_of_fanout_and_dirty_bytes_never_cached(self):
        for n in range(30):
            self.save(f"{PREFIX}/more-{n}.json", self.data)
        self.commit("more")
        with patch("subprocess.run", wraps=subprocess.run) as run:
            with scoped_reads(self.root):
                for n in range(30):
                    self.assertEqual(self.data, committed_bytes(self.root, f"{PREFIX}/more-{n}.json"))
                self.assertEqual(self.data, committed_bytes(self.root, EVENT))
                self.assertLess(run.call_count, 12)
                self.save(EVENT, b"{}\n")
                with self.assertRaisesRegex(ContractValidationError, "PROVENANCE_WORKTREE_MODIFIED"):
                    committed_bytes(self.root, EVENT)
        self.assertIsNone(active(self.root))

    def test_rewrite_revert_and_delete_readd_never_become_immutable(self):
        self.save(EVENT, b"{}\n")
        self.commit("rewrite")
        self.save(EVENT, self.data)
        self.commit("restore bytes")
        for deleted in (False, True):
            if deleted:
                (self.root / EVENT).unlink()
                self.commit("delete")
                self.save(EVENT, self.data)
                self.commit("re-add")
            with scoped_reads(self.root) as snapshot:
                self.assertIsNone(snapshot.single_add(EVENT))
                with self.assertRaisesRegex(ContractValidationError, "PROVENANCE_NOT_APPEND_ONLY"):
                    committed_bytes(self.root, EVENT)

    def test_merge_with_two_different_histories_cannot_use_single_add(self):
        self.git("checkout", "-qb", "other", self.base)
        self.save(EVENT, b"{}\n")
        self.commit("unrelated introduction")
        self.git("checkout", "-q", "main")
        self.git("merge", "-q", "-s", "ours", "--no-edit", "other")
        with scoped_reads(self.root) as snapshot:
            self.assertIsNone(snapshot.single_add(EVENT))

    def test_hidden_edit_and_unreachable_subject_cannot_bypass_event_check(self):
        path = self.root / EVENT
        self.git("update-index", "--assume-unchanged", "--", EVENT)
        self.save(EVENT, b"{}\n")
        with scoped_reads(self.root), self.assertRaisesRegex(ContractValidationError, "EVENT_WORKTREE_MUTATION"):
            _validate_event_git_provenance(self.root, [path], [self.event], self.tip)
        self.save(PREFIX + "/note.txt", b"force individual status checks")
        for use_batch in (True, False):
            with self.subTest(batch=use_batch):
                if use_batch:
                    with scoped_reads(self.root), self.assertRaisesRegex(ContractValidationError, "EVENT_WORKTREE_MUTATION"):
                        _validate_event_git_provenance(self.root, [path], [self.event], self.tip)
                else:
                    with self.assertRaisesRegex(ContractValidationError, "EVENT_WORKTREE_MUTATION"):
                        _validate_event_git_provenance(self.root, [path], [self.event], self.tip)
        self.git("update-index", "--no-assume-unchanged", "--", EVENT)
        sibling = self.git("commit-tree", self.base + "^{tree}", "-p", self.base, "-m", "sibling")
        event = dict(self.event, head_sha=sibling)
        self.save(EVENT, self.data)
        sibling_path = PREFIX + "/0002.json"
        self.save(sibling_path, json.dumps(event).encode())
        path = self.root / sibling_path
        tip = self.commit("other subject")
        with scoped_reads(self.root), self.assertRaisesRegex(ContractValidationError, "EVENT_SUBJECT_NOT_ANCESTOR"):
            _validate_event_git_provenance(self.root, [path], [event], tip)

    def test_parent_link_cannot_substitute_event_from_another_work_order(self):
        other = dict(self.event, event_id="other")
        self.save(PREFIX + "-other/0001.json", json.dumps(other).encode())
        tip = self.commit("another work order")
        path = self.root / EVENT
        directory = path.parent
        other_dir = self.root / (PREFIX + "-other")
        self.git("update-index", "--assume-unchanged", "--", EVENT)
        path.unlink()
        directory.rmdir()
        if sys.platform == "win32":
            import _winapi
            _winapi.CreateJunction(str(other_dir), str(directory))
        else:
            directory.symlink_to(other_dir, target_is_directory=True)
        self.assertEqual(other, json.loads(path.read_bytes()))
        for batch in (True, False):
            with self.subTest(batch=batch), (scoped_reads(self.root) if batch else nullcontext()):
                with self.assertRaisesRegex(ContractValidationError, "EVENT_WORKTREE_MUTATION"):
                    _validate_event_git_provenance(self.root, [path], [other], tip)

    def test_concurrent_main_update_during_acceptance_cannot_mix_snapshots(self):
        state = {"active_work_order": {"goal_checkpoint": "EXAMPLE"},
                 "repository": {"origin_main_head_sha": self.base}}
        bundle = SimpleNamespace(contracts={"harness_policy": {"canonical_branch": "main"},
                                            "continuation_policy": {}})

        def advance(*args, **kwargs):
            self.git("update-ref", "refs/remotes/origin/main", self.tip)
            return {"status": "ACCEPTED"}

        with patch.object(cli, "load_checkpoint_acceptance", side_effect=advance) as lookup:
            with patch.object(cli, "build_continuation", side_effect=AssertionError("mixed snapshot")):
                with self.assertRaisesRegex(ContractValidationError, "GIT_SNAPSHOT_CHANGED_RETRY"):
                    cli._attach_mission_state(self.root, state, bundle)
        self.assertEqual(self.base, lookup.call_args.kwargs["canonical_head"])

    def test_moving_ref_and_scope_cleanup(self):
        with self.assertRaisesRegex(ContractValidationError, "GIT_SNAPSHOT_CHANGED_RETRY"):
            with scoped_reads(self.root):
                self.git("update-ref", "refs/remotes/origin/main", self.tip)
        self.assertIsNone(active(self.root))
        args = ("show", self.tip + ":" + EVENT)
        with pinned_reads():
            self.assertEqual(self.data.decode().strip(), pinned_text(self.root, args))
            self.assertIsNone(pinned_text(self.root, ("show", "HEAD:" + EVENT)))
        self.assertIsNone(pinned_text(self.root, args))

    def test_preflight_reports_docs_drift_overlap_and_never_dispatches(self):
        self.git("checkout", "-qb", "upstream", self.base)
        self.save("docs/readme.md", b"upstream")
        main = self.commit("docs")
        self.git("update-ref", "refs/remotes/origin/main", main)
        self.git("checkout", "-q", "main")
        self.save("docs/readme.md", b"untracked conflict")
        with patch.object(cli, "build_state", side_effect=AssertionError("ledger loaded")):
            code, payload = self.invoke("preflight")
        self.assertEqual(0, code)
        view = payload["overview"]
        self.assertFalse(view["consistency_checked"])
        p = view["preflight"]
        self.assertEqual("DOCUMENTATION", p["main_scope"])
        self.assertEqual("CONTROL", p["candidate_scope"])
        self.assertEqual(self.base, p["merge_base"])
        self.assertEqual(["docs/readme.md"], p["overlapping_paths"])
        for flag in ("contains_main", "runtime_authorized", "dispatch_authorized", "merge_authorized"):
            self.assertFalse(p[flag])
        for extra in (("--checkpoint", "V0"), ("--execution", "x"), ("--candidate",)):
            self.assertEqual(2, self.invoke("preflight", *extra)[0])
        self.assertIsNone(development_milestones(self.root, main))


class CISelectionTests(unittest.TestCase):
    def test_only_control_changes_skip_gameplay_runner(self):
        workflow = ROOT / ".github/workflows/v0-live2-r1-targeted-windows.yml"
        section = workflow.read_text().split("paths-ignore:\n", 1)[1].split("  workflow_dispatch:", 1)[0]
        patterns = [s[6:].strip("'") for s in section.splitlines() if s.startswith("    - ")]

        def runs(paths):
            return any(not any(fnmatchcase(path, pat) for pat in patterns) for path in paths)

        control = ["scripts/harness/cli.py", "tests/harness/test_flow_optimization_r2.py",
                   "config/control/harness/contract.json", "CONTROL_DEVELOPMENT.ps1"]
        self.assertFalse(runs(control))
        for runtime in ("scripts/runtime/test.gd", "tests/network/test.gd", "config/release/profile.json",
                        "project.godot", "scripts/launcher.py", ".github/workflows/" + workflow.name):
            self.assertTrue(runs(control + [runtime]), runtime)

    def test_control_errors_do_not_hide_independent_checks(self):
        source = (ROOT / ".github/workflows/project-control.yml").read_text()
        self.assertNotIn("continue-on-error:", source)
        self.assertEqual(1, source.count("unittest discover -s tests/harness"))
        self.assertEqual(3, source.count("!cancelled() && steps.validated.outcome == 'success'"))
