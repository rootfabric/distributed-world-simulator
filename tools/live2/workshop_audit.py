"""Cross-check authoritative mutations, ownership and independent observations."""
import json
import math
import re

from tools.live2.planet_duo_audit import require


def audit_workshop(logs):
    gw = logs["gateway"]
    actions = re.findall(r"^ASSEMBLY (P.) build (\d+) (.) true (true|false) (\S+)$", gw, re.M)
    require(len(actions) == gw.count("ASSEMBLY ") == 7, "workshop operations")
    require([a[2] for a in actions] == list("AAAAABB"), "wrong region")
    require(actions[2][3] == "true" and actions[1][-1] == actions[2][-1]
            and len({a[-1] for a in actions}) == 6, "duplicate timber")
    require("CONSERVED 2 80 1 8" in gw, "inventory")
    clients = {}
    for player in ("P1", "P2"):
        stages = {k: json.loads(v) for k, v in re.findall(r"^LEAF (\w+) (.+)$", logs[player], re.M)}
        clients[player] = stages
        for stage in ("closed", "open", "closed_again", "return"):
            j = stages[stage]
            opened = stage in ("open", "return")
            require(j["stop"] == ("open" if opened else "closed") and j["speed"] == 0
                    and math.isclose(j["angle"], math.pi/2 if opened else 0)
                    and math.isclose(j["kg"], 11.9), stage)
            require(j == clients["P1"][stage], "different clients")
    p2 = clients["P2"]
    require(-6.4 < p2["contact"]["x"] <= -6.28 and p2["crossed"]["x"] >= -4.42
            and p2["crossed"]["owner"] == "B" and p2["crossed"]["epoch"] == 2, "passage")
    return dict(commits=6, replays=1, materials=80, observations=clients)
