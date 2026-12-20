"""Compare one authority with an A/C split using real headless ENet clients."""
import json
import math
import os
import secrets
import socket
import subprocess
import time

from RUN_PLANET_DUO import ENGINE, ROOT
from tools.live2.visibility_audit import arrival, audit_objects

PLAYERS = ("P1", "P2", "P3")
SCRIPT = "res://tests/runtime/visibility_lab.gd"
VERSION = "4.7.1.stable.double.custom_build.a13da4feb"


def require(condition, *why):
    if not condition:
        raise RuntimeError(why)


def run(mode, out):
    out.mkdir()
    env = dict(os.environ, BREAKPOINT_RUNTIME_DISABLED="1", DWS_DUO_KEY=secrets.token_hex(16))
    for kind in ("CRATE", "BUILDING", "SHIP", "CONTAINER"):
        env.pop(f"DWS_{kind}_RANGE_M", None)
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.bind(("127.0.0.1", 0))
        port = str(sock.getsockname()[1])
    roles = ["gateway", "C"] + (["A"] if mode == "split" else []) + list(PLAYERS)
    walk = mode == "walk"
    tour = mode in ("tour", "objects")
    if walk or tour:
        roles = ["gateway", "A", "B", "P1", "P2"]
        env.update(DWS_PLAYER_RANGE_M="5", DWS_DUO_BOTS="", DWS_DUO_REGIONS="2",
                   DWS_DUO_INDEPENDENT="0", DWS_DUO_WORLD="0")
        env.pop("DWS_CLUSTER_DIR", None)
        if tour:
            roles.insert(3, "C")
            env.update(DWS_PLAYER_RANGE_M="1", DWS_DUO_REGIONS="3", DWS_RELAY_ITEMS="1",
                       DWS_RELAY_ROUNDS="1", DWS_RELAY_FREE="0", DWS_MONITOR_TOKEN="")
            if mode == "objects":
                env.update(DWS_CRATE_RANGE_M="2", DWS_CONTAINER_RANGE_M="3",
                           DWS_SHIP_RANGE_M="7.5", DWS_BUILDING_RANGE_M="5.5")
    procs = {}
    paths = {role: out / (role + ".log") for role in roles}
    deadline = time.monotonic() + 40
    try:
        for role in roles:
            script = f"res://tests/runtime/visibility_{mode}.gd" if walk or tour else SCRIPT
            cmd = [ENGINE, "--headless", "--path", ROOT, "--script", script, "--", role, port, mode]
            if walk and role == "P1":
                cmd.append("auto")
            with paths[role].open("wb") as log:
                procs[role] = subprocess.Popen(cmd, cwd=ROOT, env=env, stdout=log,
                    stderr=subprocess.STDOUT, creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
            if role == "gateway":
                while "LISTEN" not in paths[role].read_text(encoding="utf8", errors="replace"):
                    require(time.monotonic() < deadline and procs[role].poll() is None, "listen", out)
                    time.sleep(0.02)
        while any(p.poll() is None for p in procs.values()):
            require(time.monotonic() < deadline, "timeout", out)
            for role, p in procs.items():
                require(p.poll() in (None, 0), "process", role, paths[role])
            if walk or tour:
                logs = {k: path.read_text(encoding="utf8", errors="replace") for k, path in paths.items()}
                require(all("ERROR:" not in log and "DUO_FAIL" not in log for log in logs.values()), "walk", out)
                if mode == "objects" and (end := arrival(logs)):
                    # Wait for the next frame so every log includes the complete arrival cut.
                    if all(logs[r].count("\nREAD ") > end for r in "ABC") and all(
                            logs[p].count("\nWIRE ") > end for p in ("P1", "P2")):
                        return logs
                if tour and all("HIDDEN_DOCK " in logs[p] for p in ("P1", "P2")):
                    require("HIDDEN_GIVE_REJECTED" in logs["P1"], "missing transfer rejection")
                    return dict(player_range_m=1, placed=7, remote_actors=0, hidden_transfer_rejected=True,
                                client_frames=[int(logs[p].split("HIDDEN_DOCK ")[1].split()[0])
                                               for p in ("P1", "P2")])
                if walk and all(logs[p].count("\nRX ") >= 171 for p in ("P1", "P2")):
                    return audit_walk(logs)
            time.sleep(0.03)
        logs = {k: path.read_text(encoding="utf8") for k, path in paths.items()}
        for role, p in procs.items():
            require(p.returncode == 0 and f"COMPLETE {role} 17" in logs[role]
                    and "ERROR:" not in logs[role] and "LAB_FAIL" not in logs[role], role, paths[role])
        return logs
    finally:
        for p in procs.values():
            if p.poll() is None:
                p.terminate()
        for p in procs.values():
            p.wait(timeout=10)


def frames(log, prefix):
    return [json.loads(line.split(" ", 2)[-1] if prefix != "RX" else line[3:])
            for line in log.splitlines() if line.startswith(prefix + " ")]


def audit_walk(logs):
    # The two clients know only their own position when out of range. Join
    # the private transcripts here, offline, by gateway publication sequence.
    left, right = (frames(logs[p], "RX")[:170] for p in ("P1", "P2"))
    require(len(left) == len(right) == 170, "short walk")
    visible = False
    changes = []
    rebinds = 0
    current = {}
    for tick, (a, b) in enumerate(zip(left, right), 1):
        coords = [tuple(map(float, packet["own"]["pos"].strip("()").split(","))) for packet in (a, b)]
        near = math.dist(*coords) <= 5.0
        if near != visible:
            changes.append(near)
        for packet, partner in ((a, b), (b, a)):
            stream = packet["view"]
            require(stream["sequence"] == tick, "sequence")
            events = stream["events"]
            if near:
                if near != visible:
                    require(len(events) == 1 and events[0]["op"] == "ENTER", "walk enter")
                for event in events:
                    current[packet["own"]["id"]] = event["state"]
                    rebinds += event["op"] == "REBIND"
                row = current[packet["own"]["id"]]
                require(all(row[k] == partner["own"][k] for k in ("id", "pos", "epoch", "seq", "owner")),
                        "walk projection", tick)
            elif visible:
                current.pop(packet["own"]["id"])
                require(len(events) == 1 and events[0]["op"] == "LEAVE"
                        and set(events[0]) == {"op","id","generation"}, "walk leave")
            else:
                require(not events and partner["own"]["id"] not in str(packet), "walk leak", tick)
        visible = near
    require(changes == [True, False] and rebinds == 2, "crossings", changes, rebinds)
    return dict(client_frames=340, range_m=5, rebinds=rebinds, visibility_changes=changes)


def audit(logs):
    """Independent, exhaustive oracle. No use of the production index or view planner."""
    clients = {p: frames(logs[p], "RX") for p in PLAYERS}
    views = {p: frames(logs[p], "VIEW") for p in PLAYERS}
    upstream = frames(logs["gateway"], "UPSTREAM")
    source = [line.split() for line in logs["C"].splitlines() if line.startswith("SOURCE ")]
    split = "A" in logs
    if split:
        ghosts = frames(logs["A"], "GHOST")
        server_rx = frames(logs["A"], "RX")
        require(len(ghosts) == len(server_rx) == 17, "server ticks")
    require(len(upstream) == len(source) == 17 and all(
        len(clients[p]) == len(views[p]) == 17 for p in PLAYERS), "missing packets")
    previous = {p: set() for p in PLAYERS}
    result = []
    distances = set()
    exits = 0
    for i in range(17):
        tick = i + 1
        x = {p: float(clients[p][i]["own"]["pos"].strip("()").split(",")[0]) for p in PLAYERS}
        distances.add(x["P1"])
        wanted = {}
        for p in PLAYERS:
            packet = clients[p][i]
            expected = {q for q in PLAYERS if q != p and abs(x[q] - x[p]) <= 250}
            require(set(packet) == {"tick", "own", "view"} and packet["tick"] == tick and
                    packet["own"]["id"] == p and packet["view"]["sequence"] == tick, "envelope", p, tick)
            view = views[p][i]
            if abs(x[p]) <= 1500:
                expected.add("beacon")
                lod = "near" if abs(x[p]) <= 50 else "mid" if abs(x[p]) <= 250 else "far"
                wanted.setdefault(lod, []).append(p)
                row = view["beacon"]
                require(row["lit"] == bool(tick % 2) and row["seq"] == tick and row["lod"] == lod
                        and row["owner"] == "C", "light state", p, tick)
            require(set(view) == expected, "visibility", p, tick, view, expected)
            events = packet["view"]["events"]
            require("PRIVATE_C" not in str(packet) and "inventory" not in str(packet), "privacy", p, tick)
            left = previous[p] - expected
            require({ev["id"] for ev in events if ev["op"] == "LEAVE"} == left, "leave", p, tick)
            for ev in events:
                if ev["op"] == "LEAVE":
                    require(set(ev) == {"op", "id", "generation"}, "leave payload")
                    exits += 1
                else:
                    require(ev["id"] in expected and ev["state"] == view[ev["id"]], "data leak", p, tick)
            if p == "P3":
                require(not events and "beacon" not in str(packet), "bystander leak", tick)
            previous[p] = expected
            result.append((p, tick, {k: {a:b for a,b in v.items() if a != "owner"}
                                     for k,v in view.items()}))
        groups = upstream[i]
        require(source[i][1:] == [str(tick), str(tick % 2), str(len(wanted))], "source", tick)
        require(len(groups) == len(wanted) and "PRIVATE_C" not in str(groups) and
                {g["state"]["lod"]: sorted(g["recipients"]) for g in groups} == wanted, "fanout", tick)
        for group in groups:
            for recipient in group["recipients"]:
                require(group["state"] == views[recipient][i]["beacon"], "source to client", tick)
        if split:
            require(set(ghosts[i]) == ({"beacon"} if wanted else set()), "ghost count", tick)
            if wanted:
                g = ghosts[i]["beacon"]
                best = min(groups, key=lambda item: ("near", "mid", "far").index(item["state"]["lod"]))
                events = server_rx[i]["view"]["events"]
                require(len(events) == 1 and events[0]["state"] == best["state"] == g["state"],
                        "source to A", tick)
                require(g["metadata"]["read_only"] and g["metadata"]["source_owner_node_id"] == "C"
                        and g["state"]["seq"] == tick, "ghost state")
            else:
                require(all(e["op"] == "LEAVE" for e in server_rx[i]["view"]["events"]), "stale ghost")
    require({50, 51, 250, 251, 1000, 1499, 1500, 1501, 10000} <= distances, "coverage")
    return result, dict(client_frames=len(result), removals=exits, active_ticks=sum(bool(u) for u in upstream),
                        quiet_ticks=sum(not u for u in upstream), far_client_updates=0)


def main():
    require(subprocess.check_output([ENGINE, "--version"], text=True).strip() == VERSION, "engine")
    out = ROOT / "artifacts" / f"visibility-{time.time_ns()}"
    out.mkdir(parents=True)
    print(out, flush=True)
    baseline, local = audit(run("local", out / "local"))
    candidate, remote = audit(run("split", out / "split"))
    require(candidate == baseline, "different views across deployments")
    walk = run("walk", out / "walk")
    tour = run("tour", out / "tour")
    objects = audit_objects(run("objects", out / "objects"))
    report = dict(status="PASS", engine=VERSION, local=local, split=remote, walk=walk, tour=tour, objects=objects,
                  identical_views=len(candidate))
    (out / "summary.json").write_text(json.dumps(report, indent=2), encoding="utf8")
    print("VISIBILITY_PASS", json.dumps(report))


if __name__ == "__main__":
    main()
