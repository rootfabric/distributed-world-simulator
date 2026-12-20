"""Run the console suites and cross-check telemetry from their live Godot processes."""

from collections import Counter, defaultdict
import json
from pathlib import Path
import subprocess
import sys
import time

from tools.live2.world_probe import ROLES, query

ROOT = Path(__file__).resolve().parents[2]


def require(condition, message):
    if not condition:
        raise AssertionError(message)


def audit_servers(directory, frames):
    # Match the monitor to the independent command logs, even when the
    # collector did not sample the short interval between warm and activate.
    def rows(role, tag):
        for line in (directory / (role + ".events")).read_text().splitlines():
            if line.startswith(tag + " "):
                yield line.split()[1:]

    manifests = {}
    for role in ROLES[1:]:
        for player, epoch, _, _, count, _, scrap, kits in rows(role, "CARRY"):
            manifests[player, int(epoch)] = (role, int(count) + int(scrap) + int(kits))
    expected = {}
    owners = {}
    routes = []
    for player, target, epoch, _, ms in rows("gateway", "PIVOT"):
        owner = owners.get(player, "A")
        destination, items = manifests[player, int(epoch)]
        require(target == destination, ("log route", player, epoch))
        expected[player, int(epoch) - 1] = (owner, target, items, int(ms))
        routes.append(owner + target)
        owners[player] = target

    witnessed = set()
    shadow_samples = 0
    per_role = Counter()
    for frame in frames:
        world = frame["gateway"]["world"]
        projections = world["projections"]
        active = projections["current"]
        links = Counter(routes[: world["moves"]])
        links.update(p["source"] + p["target"] for p in active)
        require(
            links == projections["links"],
            ("projection totals", links, projections["links"]),
        )
        for p in active + projections["recent"]:
            key = p["id"], p["epoch"]
            origin, destination, items, ms = expected[key]
            require(
                (origin, destination, items) == (p["source"], p["target"], p["bag"]),
                ("copy", key),
            )
            if "ms" in p:
                require(ms == p["ms"], ("pivot time", key))
            witnessed.add(key)
        for role in ROLES[1:]:
            if role not in frame:
                continue
            node = frame[role]
            require(
                node["received"] <= sum(link[1] == role for link in routes),
                ("warm count", role),
            )
            require(node["commands"] >= node["received"], "command count")
            if node["commands"] and node["actors"]:
                per_role[role] += 1
            shadow_samples += node["shadow"]
    require(witnessed, "missing transfer history")
    require(all(per_role[r] for r in ROLES[1:]), ("missing worker roster", per_role))
    return dict(verified_routes=len(witnessed), shadow_observations=shadow_samples)


def audit(case, frames):
    name = case["case"]
    load = name == "signal_load"
    expected_players = 100 if load else 2
    units = 50608 if load else 82 if name == "builder_walk" else 22
    require(len(frames) >= 3, (name, "too few snapshots", len(frames)))
    require(any(set(f) == set(ROLES) for f in frames), (name, "missing region"))
    seen = []
    for frame in frames:
        w = frame["gateway"]["world"]
        regions = w["regions"]
        players = w["players"]
        require(
            len({p["id"] for p in players}) == len(players) == expected_players,
            "roster",
        )
        for role, region in regions.items():
            here = [p for p in players if p["server"] == role]
            require(region["players"] == sum(p["online"] for p in here), "online")
            require(region["bags"] == sum(p["bag"] for p in here), "owner")
        items = sum(r["bags"] + r["loose"] + r["cells"] for r in regions.values())
        kits = sum(p["kits"] for p in players) + sum(
            obj[1] == "kit" for obj in w["objects"]
        )
        parts = sum(r["parts"] for r in regions.values())
        require(items + kits + 2 * parts == units, (name, items, kits, parts, units))
        connected = sum(p["online"] for p in players)
        seen.append((connected, items, parts, w["moves"]))
    require(max(row[3] for row in seen) > 0, (name, "no transfers"))
    require(max(row[0] for row in seen) == expected_players, (name, "player count"))
    if name == "signal_reconnect":
        online = [row[0] for row in seen]
        require(
            1 in online and 2 in online[online.index(1) :],
            (name, "no recovery", online),
        )
    if name == "builder_walk":
        require(any(row[:3] == (2, 68, 7) for row in seen), (name, "house"))
    if load:
        require(any(row[:2] == (100, 50508) for row in seen), (name, "craft"))
    return dict(
        case=name,
        snapshots=len(frames),
        players=expected_players,
        items_min=min(row[1] for row in seen),
        parts_max=max(row[2] for row in seen),
        transfers_seen=max(row[3] for row in seen),
    )


def main():
    command = [
        sys.executable,
        "-u",
        "RUN_NETWORK_CONSOLE.py",
        "--group",
        "builder",
        "--group",
        "signal",
    ]
    frames = defaultdict(list)
    with subprocess.Popen(
        command, stdout=subprocess.PIPE, cwd=ROOT, text=True
    ) as process:
        output = process.stdout.readline().strip()
        print(output, flush=True)
        while process.poll() is None:
            start = time.monotonic()
            batch = defaultdict(dict)
            for info, role, packet, _ in query(ROOT / "artifacts"):
                if info["mode"] == "test":
                    batch[info["id"]][role] = packet
            for identity, frame in batch.items():
                if "gateway" in frame:
                    frames[identity].append(frame)
            time.sleep(max(0, 0.35 - (time.monotonic() - start)))
        print(process.stdout.read(), flush=True)
        require(process.returncode == 0, "console suite failed")
    report = json.loads((Path(output) / "summary.json").read_text())
    results = []
    for case in report["cases"]:
        if "details" in case:
            subject = Path(case["details"][0]).name
            summary = audit(case, frames[subject])
            summary.update(audit_servers(ROOT / "artifacts" / subject, frames[subject]))
            results.append(summary)
            print(results[-1], flush=True)
    require(len(results) == 5, "missing scenarios")
    result = dict(head=report["head"], dirty=report["dirty"], checks=results)
    (Path(output) / "monitor.json").write_text(json.dumps(result, indent=2))
    print("MONITOR_PASS", sum(r["snapshots"] for r in results), "snapshots")


if __name__ == "__main__":
    main()
