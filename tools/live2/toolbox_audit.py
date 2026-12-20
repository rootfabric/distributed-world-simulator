"""Check material balance and both projections of the cassette transfer."""
import json
import re

from tools.live2.planet_duo_audit import require


def audit_toolbox(logs):
    events = logs["gateway"]
    ops = [line.split() for line in events.splitlines() if line.startswith("ASSEMBLY ")]
    require("CONSERVED 2 80 2 8" in events and "DEPOT_BREAK" not in events, "material balance")
    require(all(row[5] == "true" for row in ops), "assembly rejected")
    require(sum(row[6] == "true" for row in ops) == 1, "one replay")
    require(len(set(row[-1] for row in ops)) == len(ops)-1, "unique commands")
    incoming = []
    outgoing = []
    for p in ["P1","P2"]:
        before = re.search(r"^TRAY_IN (.+) (\d+) ([\d.]+)$", logs[p], re.M)
        after = re.search(r"^TRAY_OUT (.+) ([\d.]+)$", logs[p], re.M)
        require(before and after, "missing tray " + p)
        incoming.append((json.loads(before[1]), int(before[2]), float(before[3])))
        outgoing.append((json.loads(after[1]),float(after[2])))
    tray, loose, kg = incoming[0]
    require(incoming[0] == incoming[1] and kg == 24, "both replicas")
    require([i["kind"] for i in tray["clips"]] == ["hammer","wrench"], "tool order")
    require(outgoing == [({},16),(tray,16)], "receiver and remaining mass")
    frames = {k: json.loads(v) for k, v in re.findall(r"^BOX (\w+) (.+)$", logs["P1"], re.M)}
    require(list(frames) == ["mount","frame","incline","empty"], "frame order")
    require(frames["mount"]["center"] != frames["incline"]["center"], "centre shift")
    require(frames["incline"]["rig"]["lean"] == 1 and frames["empty"]["rig"]["lean"] == 0, "tilt")
    require(f"TOOL_CROSS {frames['mount']['id']} B 24" in logs["P2"], "border transfer")
    return {"materials":80,"tray":tray,"loose":loose,"kg":kg,"after_kg":16,
            "commands":len(ops)-1,"replays":1,"frames":frames}
