"""Locate old verification evidence without making new acceptance decisions."""
from __future__ import annotations

from pathlib import Path
import re
import subprocess

ORDER = "V0-MVP-R1-WO-001"
EPOCH = "E2026-09-09-V0-MVP-R1"
# Pins bind director events to verification, independent review (MVP6) and
# closure documents. Matching titles or a branch name are insufficient.
HISTORY = {
    "MVP5": {
        "subject": "b78de4980328bb7b4d19e030bb7f0fa5d9976cd8",
        "tree": "0bfdd7595e10f007815bb666e62e7c5575172173",
        "predicate": "MVP_EXACTLY_ONCE_MATERIAL_OUTPUT",
        "pins": {
            "config/control/harness/executions/E2026-09-09-V0-MVP-R1/events/V0-MVP-R1-WO-001/0018-mvp5-exactly-once-material-output-verified.v1.json": "bb4bb39b9af5f3620bc01845c80c45994bfd432d",
            "config/control/harness/executions/E2026-09-09-V0-MVP-R1/verifications/MVP5-INDEPENDENT-VERIFICATION-B78DE498-R1.v1.json": "862a0f92c197b2425b9eff4df35ad950700d8ef0",
            "config/control/harness/executions/E2026-09-09-V0-MVP-R1/evidence/MVP5-LEAF-CLOSURE-B78DE498-R1.v1.json": "6a72db6063b9cab6b79a27d810fb470188a2db52"
        },
        "subgates": [
            "LIVE_TOOL_GATED_DIG_TO_CANONICAL_OUTPUT",
            "OUTPUT_EXACTLY_ONCE_UNDER_REPLAY",
            "NO_SECOND_ITEM_IDENTITY_FOR_DUPLICATE_OPERATION"
        ]
    },
    "MVP6": {
        "subject": "1d51b410925407ad1f83dc4ffa37b8a909bb6811",
        "tree": "fb51a7cab464404fc843cb1da2fac5419a1c6ee3",
        "predicate": "MVP_ITEM_CONSTRUCTION_PERSISTENCE_CONVERGENCE",
        "pins": {
            "config/control/harness/executions/E2026-09-09-V0-MVP-R1/events/V0-MVP-R1-WO-001/0021-mvp6-item-construction-persistence-convergence-verified.v1.json": "a49f720632f9047f7f73537b8761e2878ca041e9",
            "config/control/harness/executions/E2026-09-09-V0-MVP-R1/verifications/MVP6-INDEPENDENT-REVIEW-1D51B410-R1.v1.json": "8253daf1ad84f1ff4d1da14400d1d7f7ace67a63",
            "config/control/harness/executions/E2026-09-09-V0-MVP-R1/verifications/MVP6-INDEPENDENT-VERIFICATION-1D51B410-R1.v1.json": "5c9a05cffb99e7c8a96dd21a2fd9449e8cb19e64",
            "config/control/harness/executions/E2026-09-09-V0-MVP-R1/evidence/MVP6-LEAF-CLOSURE-1D51B410-R1.v1.json": "968916784b3a756881e6c8a7951b7fb0281e39a3"
        },
        "subgates": [
            "MVP6_LIVE_ITEM_PICKUP_DROP_SHARED",
            "MVP6_ITEM_IDENTITY_AND_QUANTITY_CONSERVED",
            "MVP6_TWO_CLIENT_ITEM_CONTENTION_SINGLE_WINNER",
            "MVP6_SHARED_CONTAINER_INTERACTION",
            "MVP6_NONEMPTY_ITEM_CARRY_ACROSS_SEAM",
            "MVP6_LIVE_CANONICAL_TOOL_EQUIPMENT",
            "MVP6_REAL_RESOURCE_CONSTRUCTION_COMMIT",
            "MVP6_TWO_CLIENT_CONSTRUCTION_REPLICATION",
            "MVP6_CONSTRUCTION_COLLISION_PRESENT",
            "MVP6_NO_PRIVATE_OR_DUPLICATE_TRUTH",
            "MVP6_CROSS_AUTHORITY_CONSTRUCTION_SEAM"
        ]
    }
}


def _observed(root: Path, head: str) -> dict[str, str]:
    if not re.fullmatch(r"[0-9a-f]{40}", head):
        return {}
    paths = [path for entry in HISTORY.values() for path in entry["pins"]]
    listing = subprocess.run(
        ["git", "--no-replace-objects", "ls-tree", "-rz", head, "--", *paths],
        cwd=root, capture_output=True, timeout=10, check=True,
    )
    files = {}
    for row in listing.stdout.split(b"\0"):
        if not row:
            continue
        meta, path = row.split(b"\t", 1)
        mode, kind, sha = meta.split()
        if mode == b"100644" and kind == b"blob":
            files[path.decode()] = sha.decode()
    return files


def reconcile(root: Path, head: str, order: dict, missing: list[str], attention: list[dict]) -> dict:
    """Advisory only. Always leave the event reducer and blocker list intact."""
    if (order.get("project_epoch"), order.get("work_order_id")) != (EPOCH, ORDER):
        return {}
    try:
        observed = _observed(root, head)
    except (OSError, subprocess.SubprocessError, ValueError):
        observed = {}
    result = {"authority": "ADVISORY_ONLY", "main": head, "historical": {},
              "requires_current_check": list(missing), "ledger_updates": []}
    for name, entry in HISTORY.items():
        subset = [key for key in entry["subgates"] if key in missing]
        if not subset or not entry["pins"].items() <= observed.items():
            continue
        result["historical"][name] = {
            "coverage": "EXPLICIT_SUBGATES" if name == "MVP5" else "GROUP_ONLY_REQUIRES_MAPPING",
            "subject": entry["subject"], "tree": entry["tree"],
            "verified_parent": entry["predicate"], "sources": list(entry["pins"]),
            "related_predicates": subset,
        }
        for key in subset:
            result["requires_current_check"].remove(key)
    result["attention"] = {
        "total": len(attention), "resolved": sum(x.get("status") == "RESOLVED" for x in attention)
    }
    return result
