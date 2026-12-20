"""Read the gateway audit and two independent ENet client observations."""
import json
import math
import re

from tools.live2.planet_duo_audit import require
from tools.live2.world_probe import valid_fabric


def audit_depot(logs, away=False):
    gw = logs["gateway"]
    require("CONSERVED 2 80 1 8\n" in gw, "inventory")
    require(len(re.findall(r"^DEPOT_BREAK 81 1 \d+$", gw, re.M)) == 1, "failure count")
    traffic = {}
    if away:
        frames = re.findall(r"^INTEREST (\w+) (\d+)$", logs["P1"], re.M)
        for phase in ("visible", "leave", "hidden", "return", "idle"):
            sizes = [int(b) for k, b in frames if k == phase]
            require(sizes, phase)
            traffic[phase] = dict(ticks=len(sizes), events=sum(bool(b) for b in sizes),
                                  event_bytes=sum(sizes))
        require(traffic["idle"]["ticks"] >= 30 and not traffic["idle"]["events"], "idle data")
        require(traffic["hidden"]["ticks"] >= 30 and not traffic["hidden"]["events"]
                and traffic["leave"]["ticks"] == traffic["return"]["ticks"] == 1, "hidden data")
        require(re.search(r"^ASSEMBLY P1 build 81 B true true ", gw, re.M), "replay across owners")
    owners = re.findall(r"^ASSEMBLY P1 build 81 (.) ", gw, re.M)
    require("".join(owners) == ("A"*13 + "B" if away else "A"*14), "operation regions")
    ops = re.findall(r"^ASSEMBLY P1 build 81 [AB] true (true|false) (\S+)$", gw, re.M)
    require(len(ops) == gw.count("ASSEMBLY ") == 14, "committed operations")
    seen = set()
    for replay, op in ops:
        require((op in seen) == (replay == "true"), "replayed write")
        seen.add(op)
    require(len(seen) == 12, "unique commits")
    clients = {}
    for p, scrap, route in (("P1", 32, "B"), ("P2", 36, "BAB")):
        log = logs[p]
        path = "".join(re.findall(rf"^PIVOT {p} (.) ", gw, re.M))
        require(route == path and f"FINISHED {p} {scrap} {1+len(route)}" in log, "handoff " + p)
        stages = {k: json.loads(s) for k, s in re.findall(r"^DEPOT_SEEN (\w+) (.+)$", log, re.M)}
        expected = ["box", "loaded", "overload", "broken", "repaired"]
        if away and p == "P1":
            expected.remove("overload")
        require(list(stages) == expected, list(stages))
        for stage in stages.values():
            part = dict(stage, id=81)
            world = dict(objects=[[81, "floor", -5, -1, "B", 0]], tick=1,
                         fabric=dict(profile="depot-v1", status="ready", generation=1, parts=[part]))
            require(valid_fabric(world), "monitor rejected observation")
            part["load_n"] += 100
            require(not valid_fabric(world), "monitor accepted unbalanced load")
        for label, kg in (("box", 14), ("loaded", 34), ("overload", 181), ("repaired", 294)):
            if label not in expected:
                continue
            require(math.isclose(stages[label]["load_n"], kg * 9.81), label)
        b, r = stages["broken"], stages["repaired"]
        require(b["damage"] == 30 and b["breaks"] == 1 and b["load_n"] == 0, "broken")
        require(r["repairs"] == r["breaks"] == 1 and r["damage"] == 0 and r["state"] == "ok"
                and r["limit_n"] == 3400 and r["units"] == 0, "recovery")
        clients[p] = stages
    for key in ("box", "loaded", "broken", "repaired"):
        require(clients["P1"][key] == clients["P2"][key], "replica mismatch " + key)
    return dict(commits=len(seen), replays=2, crossings=4, materials=80, observations=clients, traffic=traffic)
