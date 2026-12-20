"""Verify the two client views against the gateway's ordered chest trial."""
import json
import math
import re

from tools.live2.planet_duo_audit import require


def audit_chest(logs):
    gateway = logs["gateway"]
    if "resume" in logs:
        require("LEFT" in logs["P2"] and "OFFLINE P2 " in gateway
                and "BOX carrying " in logs["resume"], "rejoin while carrying")
        logs = dict(logs, P2=logs["P2"]+"\n"+logs["resume"])
    ops = re.findall(r"^ASSEMBLY (P.) (?:build|remove) (\d+) (.) (\w+) (\w+) (\S+)$", gateway, re.M)
    require(len(ops) == gateway.count("ASSEMBLY ") == 32 and gateway.count(" remove ") == 1, "command count")
    require([row[0] for row in ops] == ["P1"]*23 + ["P2"]*9, "actors")
    require("".join(row[2] for row in ops) == "A"*24 + "B"*8, "owners")
    seen = set()
    for i, (_, item, _, success, replay, key) in enumerate(ops):
        require((success == "false") == (i == 7), "only shelf should deny access")
        require((key in seen) == (replay == "true") == (i == 14), "put replay")
        if replay == "true":
            require(key == ops[i-1][-1] and item == "81", "same operation")
        seen.add(key)
    require("CONSERVED 2 80 2 8" in gateway and "DEPOT_BREAK" not in gateway, "inventory")
    require("ACCESS_DENIED 0" in logs["P1"] and "ARRIVED B 2 10.0" in logs["P2"], "transfer")
    clients = {}
    for player in ("P1", "P2"):
        stages = {k: json.loads(v) for k, v in re.findall(r"^BOX (\w+) (.+)$", logs[player], re.M)}
        require(list(stages) == ["shelf", "prop", "cargo", "bolted", "carrying", "moved", "bare"],
                "observations " + player)
        require(f"FINISHED {player} 83 8.0 true" in logs[player], "empty and reassembled")
        clients[player] = stages
    state = clients["P1"]
    require("HIDDEN " in logs["P2"] and "BACK " in logs["P2"], "leave and return")
    restored = json.loads(re.search(r"^BACK (.+)$", logs["P2"], re.M).group(1))
    require(restored == state["bolted"], "chest after re-entry")
    require(state == clients["P2"], "divergent replicas")
    for stage, kg, count, angle in (
        ("shelf", 8, 0, math.asin(0.64)), ("prop", 8, 0, math.radians(75)),
        ("cargo", 14, 2, math.atan2(0.08, 0.085)+math.asin(0.03/math.hypot(0.08, 0.085))), ("bolted", 10, 1, 0), ("bare", 6, 1, 0),
    ):
        c = state[stage]
        require(c["id"] == 83 and c["mode"] == stage and c["speed"] == 0
                and c["count"] == count and c["kg"] == kg
                and math.isclose(c["angle"], angle, abs_tol=1e-8), stage)
    require(state["carrying"] == {"id": 83, "kg": 0} and state["moved"] == state["bolted"],
            "single portable chest")
    return dict(reconnect="resume" in logs, commits=30, replays=1, denials=1, crossings=1, materials=80, observations=clients)
