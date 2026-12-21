"""Confirm physical changes, idle snapshots and a replay across two clients."""
import json
import re

from tools.live2.planet_duo_audit import require


def audit_bricks(logs):
    gateway = logs["gateway"]
    ops = [line.split() for line in gateway.splitlines() if line.startswith("ASSEMBLY ")]
    require("CONSERVED 2 80 1 8" in gateway, "Builder material ledger")
    require(len(ops) == 5 and all(row[5] == "true" for row in ops), "brick commands")
    require(sum(row[6] == "true" for row in ops) == 1 and
            len({row[-1] for row in ops}) == 4, "replayed shot")
    idle = [line for line in gateway.splitlines() if line.startswith("BRICKS_IDLE ")]
    require(len(idle) == 3, "three completed shots")
    copies = []
    for p in ("P1", "P2"):
        stages = {k: json.loads(v) for k,v in
                  re.findall(r"^BRICK_STAGE (\w+) (.+)$", logs[p], re.M)
                  if k not in ("flight", "cascade")}
        require(list(stages) == ["born","hole","gap","sleep","ready"], "stages " + p)
        copies.append(stages)
    s = copies[0]
    require(copies[1] == s, "different brick replicas")
    require(s["hole"][1:4] == [9,0,0] and s["sleep"][2] > 0 and s["sleep"][3] > 0,
            "missing penetration or support loss")
    require(s["sleep"][5:7] == [3,0], "three impacts")
    require(s["ready"][7:9] == s["born"][7:9], "wall reset")
    timings = json.loads(next(line.removeprefix("BRICK_TIMING ") for line in gateway.splitlines()
                             if line.startswith("BRICK_TIMING ")))
    require(all(timings[tag] for tag in ("idle_before", "idle_between", "idle_after", "idle_reset"))
            and len(timings["impact"]) == 3,
            "missing timing intervals")
    return {"gateway_tick_us":timings, "clients":2, "builder_materials":80, "bricks":320, "shots":3,
            "replays":1, "idle":idle, "stages":s}
