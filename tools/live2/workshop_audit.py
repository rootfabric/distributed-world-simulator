"""Cross-check authoritative mutations, ownership and independent observations."""
import json
import math
import re

from tools.live2.planet_duo_audit import require


def audit_workshop(logs):
    gw = logs["gateway"]
    actions = re.findall(r"^ASSEMBLY (P.) (?:build|remove) (\d+) (.) true (true|false) (\S+)$", gw, re.M)
    require(len(actions) == gw.count("ASSEMBLY ") == 19 and gw.count(" remove ") == 2, "workshop operations")
    require([a[2] for a in actions] == list("A"*15+"BBAA"), "wrong region")
    require(actions[2][3] == "true" and actions[1][-1] == actions[2][-1]
            and len({a[-1] for a in actions}) == 18, "duplicate timber")
    require("CONSERVED 2 80 1 8" in gw, "inventory")
    clients = {}
    for player in ("P1", "P2"):
        stages = {k: json.loads(v) for k, v in re.findall(r"^LEAF (\w+) (.+)$", logs[player], re.M)}
        require("OBSTACLE 81 82" in logs[player] and (
            "FINISHED P1 1 1" if player == "P1" else "FINISHED P2 0 2"
        ) in logs[player], "frame, bin and hand inventory")
        clients[player] = stages
        left, right = stages["left"], stages["right"]
        require(left == clients["P1"]["left"] and right == clients["P1"]["right"]
                and math.isclose(left["kg"], 13.9) and left["left"] > left["right"]
                and math.isclose(left["left"], right["right"])
                and math.isclose(left["right"], right["left"]), "shelf reactions")
        blocked = stages["blocked"]
        require(blocked == clients["P1"]["blocked"] and blocked["stop"] == "blocked"
                and 0 < blocked["angle"] < math.pi/2 and blocked["speed"] == 0, "obstruction")
        require(stages["bare"] == clients["P1"]["bare"] and stages["bare"]["wood"] == ""
                and blocked["revision"] < stages["bare"]["revision"] < stages["rehung"]["revision"],
                "detach and replace")
        for stage in ("closed", "open", "closed_again", "return", "rehung"):
            j = stages[stage]
            opened = stage in ("open", "return")
            require(j["stop"] == ("open" if opened else "closed") and j["speed"] == 0
                    and math.isclose(j["angle"], math.pi/2 if opened else 0)
                    and math.isclose(j["kg"], 11.9), stage)
            require(j == clients["P1"][stage], "different clients")
    p2 = clients["P2"]
    require(p2["hidden"]["x"] < -11.5 and p2["back"] == p2["blocked"], "door re-entry")
    require(-6.4 < p2["contact"]["x"] <= -6.28 and p2["crossed"]["x"] >= -4.42
            and p2["crossed"]["owner"] == "B" and p2["crossed"]["epoch"] == 2, "passage")
    return dict(commits=18, replays=1, materials=80, observations=clients)
