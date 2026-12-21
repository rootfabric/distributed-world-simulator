"""Check the two observers against the authority for both failure cycles."""
import json
import re

from tools.live2.planet_duo_audit import require


def audit_house(logs):
    gateway = logs["gateway"]
    ops = [line.split() for line in gateway.splitlines() if line.startswith("ASSEMBLY ")]
    require("CONSERVED 2 80 1 8" in gateway, "Builder material ledger")
    require(len(ops) == 4 and all(row[5] == "true" for row in ops), "house commands")
    require(sum(row[6] == "true" for row in ops) == 1 and
            len({row[-1] for row in ops}) == 3, "replayed shot")
    idle = [list(map(int, line.split()[1:])) for line in gateway.splitlines()
            if line.startswith("HOUSE_IDLE ")]
    require(len(idle) == 2, "two completed shots")
    replicas = []
    for p in ("P1", "P2"):
        stages = {k: json.loads(v) for k, v in
                  re.findall(r"^HOUSE_STAGE (\w+) (.+)$", logs[p], re.M)
                  if k not in ("flight", "fall")}
        require(list(stages) == ["born", "pile", "sleep", "ready"], "stages " + p)
        replicas.append(stages)
    s = replicas[0]
    require(replicas[1] == s, "different house replicas")
    for i, stage in enumerate(("pile", "sleep")):
        r = s[stage]
        require(r[9] == 0 and r[10] == i + 1 and r[5] == i + 1, "still moving")
        require(idle[i] == [r[0], r[6], r[7], sum(r[1:4]), r[8], idle[i][5], r[4], r[10]]
                and idle[i][5] > 0, "gateway collapse")
    require(s["pile"][6:8] == [3, 6] and s["sleep"][6] > 3, "no bearing failure")
    require(s["born"][11:13] == s["ready"][11:13], "reset failed")
    return {"clients": 2, "materials": 80, "replays": 1, "idle": idle, "stages": s}
