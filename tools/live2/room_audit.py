"""Observe both replicas and the unique gateway event stream for F13."""
import json
import re

from tools.live2.planet_duo_audit import require


def audit_room(logs):
    gateway = logs["gateway"]
    ops = [line.split() for line in gateway.splitlines() if line.startswith("ASSEMBLY ")]
    require("CONSERVED 2 80 1 8" in gateway, "room material conservation")
    require(len(ops) == 73 and all(row[5] == "true" for row in ops), "assembly commands")
    require(sum(row[6] == "true" for row in ops) == 1 and
            len({row[-1] for row in ops}) == 72, "exactly one replay")
    failures = re.findall(r"^ROOM_BREAK (\d+) (\d+) (\d+)", gateway, re.M)
    require(len(failures) >= 3, "missing progressive failure")
    copies = []
    for p in ("P1", "P2"):
        stages = {k: json.loads(v) for k,v in
                  re.findall(r"^ROOM_STAGE (\w+) (.+)$", logs[p], re.M)}
        require(list(stages) == ["built","loaded","fall","restored","braced","held","ready"], "stages " + p)
        copies.append(stages)
    stages = copies[0]
    require(copies[1] == stages, "room replicas diverged")
    require([s[0] for s in stages.values()] == [110,120,100,120,136,128,120], "supported mass")
    require(all(abs(s[5] - s[0]*9.81) < 0.01 for s in stages.values()), "reaction")
    require(stages["fall"][1:4] == [6,4,5], "failure and detached groups")
    require(stages["loaded"][4:] == stages["restored"][4:], "restored assembly")
    require(stages["held"][1:5] == [7,7,0,63] and stages["held"][6] < 1, "props")
    require(stages["ready"][4:] == stages["loaded"][4:], "temporary props removed")
    return {"clients":2, "materials":80, "commands":72, "replays":1,
            "failures":failures, "stages":stages}
