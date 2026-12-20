"""Compare real observer transcripts against workshop state, without using the spatial index."""
import json
import math
import re
from collections import Counter


def require(condition, *reason):
    if not condition:
        raise AssertionError(reason)


def rows(log, prefix):
    return [json.loads(line.split(" ", 1)[1]) for line in log.splitlines()
            if line.startswith(prefix + " ") and line.endswith("}")]


def xy(text):
    return tuple(map(float, text.strip("()").split(",")))


def expected(cut, eye):
    # Both energy cells stay at the west station throughout this free sailing run.
    candidates = {"ferry": ("ship", (cut["x"], 0), 7.5)}
    for lane in (-1, 1):
        candidates[f"container/west/{lane}"] = ("container", (-9.78, lane), 3.0)
    for key, (model, x, z, _) in cut["items"].items():
        candidates[key] = (model, (x, z), 2.0 if model in ("scrap", "kit") else 5.5)
    return {key: (model, pos) for key, (model, pos, radius) in candidates.items()
            if math.dist(eye, pos) <= radius + 1e-8}


def arrival(logs):
    arrivals = [re.search(rf"^OBJECTS_DOCK {p} (\d+)\n", logs[p], re.M) for p in ("P1", "P2")]
    return max(int(m[1]) for m in arrivals) if all(arrivals) else 0


def audit_objects(logs):
    players = ("P1", "P2")
    truth = rows(logs["gateway"], "TRUTH")
    clients = {p: rows(logs[p], "WIRE") for p in players}
    replicas = {region: {row["tick"]: row["states"] for row in rows(logs[region], "READ")}
                for region in "ABC"}
    views = {p: {} for p in players}
    totals = Counter()
    ever = set()
    count = arrival(logs)
    require(count >= 250 and min(len(clients[p]) for p in players) >= count and len(truth) >= count,
            "incomplete trip", count)
    for index, cut in enumerate(truth[:count]):
        needed = {region: {} for region in "ABC"}
        for p in players:
            frame, current = clients[p][index], views[p]
            own, stream = frame["own"], frame["view"]
            require(own["id"] == p and stream["sequence"] == index + 1, "frame", p, index)
            require(set(frame) == {"own", "view"} and not ({"placed", "loose", "ship_x", "containers"} & set(own)),
                    "bulk fallback", p, index)
            wanted = expected(cut, xy(own["pos"]))
            if not stream["events"]:
                totals["empty_deltas"] += 1
            for event in stream["events"]:
                key, op = event["id"], event["op"]
                totals[op] += 1
                if op == "LEAVE":
                    require(key in current and key not in wanted and set(event) == {"op","id","generation"},
                            "invalid removal", key, index)
                    del current[key]
                    continue
                state = event["state"]
                require(key in wanted and key == state["id"] and state["owner"] == "gateway", "disclosure", p, key, index)
                require(not ({"inventory","parts","ids","change","scrap","kits","cell_id","bundles"} & set(state)),
                        "private payload", state)
                require((op == "ENTER") == (key not in current), "duplicate enter", key, index)
                if key in current:
                    require(state["pos"] != current[key]["pos"], "redundant static payload", key, index)
                current[key] = state
            require(set(current) == set(wanted), "wrong visible set", p, index, set(current) ^ set(wanted))
            for key, (model, pos) in wanted.items():
                state = current[key]
                require(state.get("model", state["kind"]) == model and math.dist(xy(state["pos"]), pos) < 1e-6,
                        "object drift", key, index)
                if key in cut["items"]:
                    require(state["deck"] == cut["items"][key][3], "wrong frame", key)
                if key == "ferry" or state.get("deck"):
                    require(state["publisher"] == "C", "ferry publisher")
                if state["publisher"] != own["owner"]:
                    # This short route stays within the same near representation.
                    shared = needed[own["owner"]].setdefault(key, state)
                    require(shared == state, "different public copies", key, index)
                    ever.add(state["publisher"] + "->" + own["owner"])
            if own["owner"] == "A" and 4 <= own["change"] <= 9 and p == "P1":
                totals["building_near"] += int(any(s["kind"] == "building" for s in current.values()))
            if p == "P2" and own["seq"] < 60 and len(cut["items"]) > 9:
                require(not any(s["kind"] == "building" for s in current.values()), "remote shore leak")
                totals["building_hidden"] += 1
            if p == "P1" and own["change"] in (1, 2, 3):
                loose = [s for s in current.values() if s["kind"] == "crate"]
                require(len(loose) == int(own["change"] == 1), "drop, pickup or private craft", index)
                totals["change_" + str(own["change"])] += 1
            if own["phase"] == "FLIGHT" and any(s.get("deck") and s["kind"] == "crate" for s in current.values()):
                totals["loose_on_deck"] += 1
        for region, wanted_copies in needed.items():
            seen = replicas[region].get(cut["tick"])
            require(seen == wanted_copies, "server projection", region, cut["tick"], seen, wanted_copies)
            totals["server_copies"] += len(wanted_copies)
    for label in ("change_1", "change_2", "change_3", "building_near", "building_hidden", "loose_on_deck",
                  "empty_deltas", "ENTER", "UPDATE", "LEAVE"):
        require(totals[label] > 0, "missing predicate", label)
    require("C->A" in ever and "C->B" in ever, "no cross-server subscription", ever)
    require(all(not any(s["kind"] == "building" for s in v.values()) for v in views.values()), "stale shore")
    return dict(client_frames=count * 2, server_frames=count * 3, routes=sorted(ever), checks=dict(totals))
