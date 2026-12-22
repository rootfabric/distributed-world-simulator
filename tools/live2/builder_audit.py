"""Validate the house at the A/B seam, both inventories and the moving window."""

import json
import re

from RUN_PLANET_CLUSTER import validate_migrations
from tools.live2.planet_duo_audit import require, stats


def audit_builder(logs, args):
    result = validate_migrations(logs, 2, "ABC")
    gw = logs["gateway"]
    require(f"CONSERVED {2 * args.items} 80 7 8\n" in gw, "stock count")
    require("LAUNCH 1 1 true" in gw and "DOCK 1 181 true" in gw, "free sailing")
    require("BLOCKED " in logs["P2"], "no obstruction")
    commands = re.findall(
        r"^ASSEMBLY (P\d+) (\w+) (\d+) (.) (\w+) (\w+) (\S+)$", gw, re.M
    )
    require(len(commands) == gw.count("ASSEMBLY ") == 10, "assembly count")
    unique = {}
    for actor, kind, item, server, ok, replay, op in commands:
        row = actor, kind, int(item), server
        require(ok == "true", row)
        if replay == "true":
            require(unique.get(op) == row, "changed replay")
        else:
            require(replay == "false" and op not in unique, "commit count")
            unique[op] = row
    require(
        list(unique.values())
        == [("P1", "build", i, "A") for i in range(81, 87)]
        + [
            ("P2", "remove", 83, "B"),
            ("P2", "build", 83, "B"),
            ("P1", "build", 87, "C"),
        ],
        "wrong assembly order",
    )
    expected = [
        [81, "floor", 0, False, -5, -1],
        [82, "window", 2, False, -5, 0],
        [84, "wall", 0, False, -5, -2],
        [85, "door", 3, False, -6, -1],
        [86, "roof", 0, False, -5, -1],
        [83, "door", 1, False, -4, -1],
        [87, "window", 0, True, 19, -2],
    ]
    gaps = []
    for p, scrap in (("P1", 22), ("P2", 36)):
        log = logs[p]
        require(f"FINISHED {p} 5 {scrap}\n" in log, "inventory")
        houses = re.findall(r"^HOUSE (.+)$", log, re.M)
        require(len(houses) == 1 and json.loads(houses[0]) == expected, "house")
        for actor in ("P1", "P2"):
            steps = re.findall(rf"^PIVOT {actor} (.) (\d+) (\d+) ", gw, re.M)
            require([x[0] for x in steps] == list("BCBA"), "route")
            for owner, epoch, seq in steps:
                require(f"SEEN {actor} {owner} {epoch} {seq} " in log, "lost pivot")
            gap = re.findall(rf"^GAP {actor} (\d+) (\d+)$", log, re.M)
            require([e for e, _ in gap] == list("2345"), "incomplete gaps")
            gaps.extend(int(ms) for _, ms in gap)
    require(max(gaps) <= 150, "stalled handoff")
    return dict(result, client_gap_ms=stats(gaps), parts=len(expected), materials=80)
