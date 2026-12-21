"""Read-only development advice. No Work Order, runtime lease or acceptance."""
from __future__ import annotations

from pathlib import Path
import subprocess
from typing import Any

from .contracts import ContractValidationError
from .mission import _canonical_ref


def _git(root: Path, *args: str) -> bytes:
    return subprocess.run(["git", "--no-replace-objects", *args], cwd=root,
                          capture_output=True, check=True, timeout=30).stdout


def _paths(raw: bytes) -> set[str]:
    return {path.decode("utf-8", "replace") for path in raw.split(b"\0") if path}


def _scope(paths: set[str]) -> str:
    if not paths:
        return "NONE"
    if all(p.startswith("docs/") or p.endswith(".md") for p in paths):
        return "DOCUMENTATION"
    if all(p.startswith(("docs/", "scripts/harness/", "tests/harness/", "scripts/control/",
                         "config/control/", "validation/harness/"))
           or p.endswith(".md") or p in {"CONTROL_DEVELOPMENT.ps1", ".github/workflows/project-control.yml"}
           for p in paths):
        return "CONTROL"
    return "PRODUCT_OR_MIXED"


def checkout_preview(root: Path, canonical_head: str) -> dict[str, Any]:
    """Compare real fork point and committed tips. Include local edits in overlap."""
    head = _git(root, "rev-parse", "--verify", "HEAD").decode().strip()
    bases = _git(root, "merge-base", "--all", head, canonical_head).decode().splitlines()
    if len(bases) != 1:
        raise ContractValidationError("PREFLIGHT_UNIQUE_MERGE_BASE_REQUIRED")
    base = bases[0]

    def changed(start: str, *end: str) -> set[str]:
        return _paths(_git(root, "diff", "--no-renames", "--name-only", "-z", start, *end, "--"))

    upstream = changed(base, canonical_head)
    staged = _paths(_git(root, "diff", "--cached", "--no-renames", "--name-only", "-z", head, "--"))
    local = staged | changed(head) | _paths(_git(root, "ls-files", "--others", "--exclude-standard", "-z"))
    candidate = changed(base, head) | local
    overlap = sorted(upstream & candidate)
    current = base == canonical_head
    return {
        "authority": "ADVISORY_ONLY", "candidate_head": head, "merge_base": base,
        "canonical_head": canonical_head, "contains_main": current,
        "main_scope": _scope(upstream), "main_paths": sorted(upstream),
        "candidate_scope": _scope(candidate), "candidate_path_count": len(candidate),
        "local_edit_count": len(local), "overlapping_paths": overlap,
        "next_action": ("REVIEW_OVERLAPPING_PATHS_AND_REFRESH_BASE" if overlap else
                        "REFRESH_BASE_BEFORE_INTEGRATION" if not current else
                        "RUN_FOCUSED_TESTS_AND_CHECK_CANDIDATE_CONSISTENCY"),
        "integration_check": "CONTROL_DEVELOPMENT.ps1 -CheckConsistency -Candidate",
        "runtime_authorized": False, "dispatch_authorized": False, "merge_authorized": False,
    }


# These pins identify two specific historical owner records in canonical main.
# Never promote the checkout copy, infer a checkpoint verdict, or change a lease.
_ROADMAP = "docs/control/v0-live/V0_LIVE_CLIENT_SERVER_ROADMAP_R1_RU.md"
_BASELINE = "docs/control/PLAYTEST_R1_BASELINE_ACCEPTED_20261031_RU.md"
_MERGE = "eadb2b99320439a608cd6fdc3561993513baf0c0"
_PLAYTEST = "3b634cea35d5ed2ddf3a80952e9bcd0b1916d901"


def development_milestones(root: Path, head: str) -> dict[str, Any] | None:
    try:
        pins = _git(root, "rev-parse", f"{head}:{_ROADMAP}", f"{head}:{_BASELINE}",
                    f"{_MERGE}^2", f"{_MERGE}^{{tree}}").decode().splitlines()
        if pins != ["0841beddc9e210bb061ae68ea58e85e6b77edc2d", "f10110d9b6ea0a187595aa5061df5d8a22270986",
                    "8708cfac56346af0ec8c9e5599eb47fcfb751087", "c6ea0671d4850641daafaf63e79bb3431ff5ef65"]:
            return None
        _git(root, "merge-base", "--is-ancestor", _MERGE, head)
    except subprocess.CalledProcessError:
        return None
    tree = "a990040863885a5c33089f6e801baf7b692bfa7e"
    try:
        available = _git(root, "rev-parse", "--verify", f"{_PLAYTEST}^{{tree}}").decode().strip() == tree
    except subprocess.CalledProcessError:
        available = False
    return {
        "v0": {"source": _ROADMAP, "merge": _MERGE, "tree": pins[3], "status": "COMPLETE_MERGED"},
        "playtest_r1": {"source": _BASELINE, "head": _PLAYTEST, "tree": tree,
                        "status": "OWNER_ACCEPTED_DEVELOPMENT_BASELINE", "local_tree_verified": available},
        "checkpoint_acceptance_granted": False, "runtime_authorized": False,
    }


def preflight(root: Path) -> dict[str, Any]:
    """Skip the scheduler, ledger, secondary tracks and schema checks entirely."""
    ref = _canonical_ref(root, "main")
    canonical = _git(root, "rev-parse", "--verify", ref).decode().strip()
    preview = checkout_preview(root, canonical)
    return {
        "provenance": {"authority": "ADVISORY_ONLY", "canonical_ref": ref,
                       "canonical_head": canonical, "candidate_preview": True,
                       "remote_observation": "LOCAL_GIT_REFS_ONLY_NO_FETCH"},
        "preflight": preview, "lanes": {}, "consistency_findings": [],
        "consistency_checked": False, "runtime_authorized": False, "dispatch_authority": "NONE",
    }
