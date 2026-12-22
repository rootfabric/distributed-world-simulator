"""Loopback integration: four rotating quadrants, V2 peers and SM1 transfers."""

import argparse
import json
import os
import re
import secrets
import socket
import subprocess
import time

from RUN_PLANET_DUO import ENGINE, ROOT, ENTRY
from tools.live2.planet_duo_audit import require, stats

SERVERS = "ABCD"
BOTS = "res://tests/runtime/planet_duo_bots.gd"
BUILD = "res://tests/runtime/planet_duo_build.gd"


def validate_migrations(logs, count, servers=SERVERS):
    gw = logs["gateway"]
    require(f"READY gateway {count} {len(servers)}\n" in gw, "not all peers admitted")
    versions = re.findall(r"^LAYOUT (\d+) ", gw, re.M)
    if servers == SERVERS:
        require(versions[:3] == ["2", "3", "4"], "missing dynamic partitions")
    workers = {}
    freezes = {}
    for region in servers:
        for op, target in (("FREEZE", freezes), ("ACTIVE", workers)):
            for p, epoch, seq in re.findall(
                rf"^{op} (P\d+) (\d+) (\d+)$", logs[region], re.M
            ):
                key = p, int(epoch), int(seq)
                require(key not in target, ("duplicate", op, key))
                target[key] = region
    names = {f"P{i + 1}" for i in range(count)}
    epochs, last, latency, sequences = {}, {}, [], {}
    step_events = re.findall(r"^STEP_MS (P\d+) (\d+) \d+$", gw, re.M)
    steps = set(step_events)
    require(len(steps) == len(step_events), "duplicate timed step")
    for p, dest, e, seq, ms in re.findall(
        r"^PIVOT (P\d+) (.) (\d+) (\d+) (\d+)$", gw, re.M
    ):
        require((p, e) in steps, ("missing step", p, e))
        steps.remove((p, e))
        e, seq = int(e), int(seq)
        source = freezes.pop((p, e - 1, seq), None)
        require(
            source in list(servers)
            and source != dest
            and workers.pop((p, e, seq), None) == dest,
            ("worker disagreement", p, e),
        )
        require(
            epochs.get(p, 1) + 1 == e and last.get(p, source) == source, ("epoch", p, e)
        )
        require(seq > sequences.get(p, 0), ("sequence", p, e))
        sequences[p] = seq
        epochs[p], last[p] = e, dest
        latency.append(int(ms))
    require(set(epochs) == names, "missing or unknown player")
    require(not steps and not freezes and not workers, "unmatched worker events")
    return dict(
        crossings=len(latency),
        pivot_ms=stats(latency),
        min_crossings=min(epochs.values()) - 1,
    )


def validate_load(logs, count):
    lines = "\n".join(v for k, v in logs.items() if k.startswith("bots"))
    bots = re.findall(
        r"^BOT (P\d+) (\d+) (\d+) (\d+) (\d+) ([\d.]+) (\d+)$", lines, re.M
    )
    names = {f"P{i + 1}" for i in range(count)}
    require(len(bots) == count and {b[0] for b in bots} == names, "bot identities")
    require(
        all(
            int(s) >= 185 and int(e) >= 3 and int(n) >= 25 and float(m) >= 5
            for p, s, e, n, g, m, t in bots
        ),
        "insufficient simulation progress",
    )
    for p, s, e, *_ in bots:
        transfers = re.findall(rf"^PIVOT {p} . \d+ (\d+) ", logs["gateway"], re.M)
        require(
            int(e) == 1 + sum(int(seq) <= int(s) for seq in transfers), ("bot epoch", p)
        )
    moved = set(re.findall(r"^REZONE (P\d+) 1 2 ", logs["gateway"], re.M))
    expected = {f"P{i + 1}" for i in range(count) if i % 4 != 0}
    require(moved == expected, "stationary migration mismatch")
    return dict(
        **validate_migrations(logs, count),
        stationary=len(moved),
        max_snapshot_gaps_ms=stats(int(b[4]) for b in bots),
        slowest_bot_ms=max(int(b[-1]) for b in bots),
    )


def validate_world(logs):
    gw = logs["gateway"]
    offline = re.findall(r"^OFFLINE P2 (\d+) (\d+)$", gw, re.M)
    online = re.findall(r"^ONLINE P2 (\d+) (\d+)$", gw, re.M)
    require(
        len(offline) == len(online) == 1 and "LEAVING" in logs["P2"],
        "missing reconnect",
    )
    progress = int(online[0][1]) - int(offline[0][1])
    require(progress >= 45 and int(online[0][0]) > int(offline[0][0]), "client stalled")
    require(not re.search(r"^BUILD \S+ \S+ false ", gw, re.M), "build rejected")
    for client in ("P1", "P2", "resume"):
        for p in ("P1", "P2"):
            pivots = re.findall(rf"^PIVOT {p} (.) (\d+) (\d+) ", gw, re.M)
            seen = re.findall(rf"^SEEN {p} (.) (\d+) (\d+) ", logs[client], re.M)
            require(seen, ("missing initial snapshot", client, p))
            start = int(seen[0][1])
            if client == "resume":
                require(
                    start > 1 and pivots[start - 2][0] == seen[0][0],
                    ("resume owner", p),
                )
            else:
                require(start == 1, ("initial epoch", client, p))
            require(
                seen[1:] == pivots[start - 1 : start - 1 + len(seen) - 1],
                ("client route", client, p),
            )
            live = re.findall(r"^LIVE (\d+) (\d+)", logs[client], re.M)
            floor = int(live[-1][int(p[1]) - 1]) if live else 0
            require(
                int(seen[-1][1]) >= 1 + sum(int(t[2]) <= floor for t in pivots),
                ("missing observed migration", client, p),
            )
    expected_ids = []
    final = []
    carries = "\n".join(logs[s] for s in SERVERS)
    for region in SERVERS:
        active = re.findall(r"^ACTIVE (P\d+ \d+) ", logs[region], re.M)
        carried = re.findall(r"^CARRY (P\d+ \d+) ", logs[region], re.M)
        require(active == carried, ("incomplete carry", region))
    for p in ("P1", "P2"):
        arr = re.search(rf"^ARRIVE {p} \d+ 1 (.+)$", logs[p], re.M)
        require(arr, ("no initial bag", p))
        items = json.loads(arr[1])["item_ids"]
        require(len(items) == 2, "incorrect initial bag")
        expected_ids.extend(items)
        builds = re.findall(rf"^BUILD {p} (\S+) true (\w+) ", gw, re.M)
        require(
            builds
            == [(p + "-one", "false"), (p + "-one", "true"), (p + "-two", "false")],
            builds,
        )
        transfers = [
            json.loads(body)
            for body in re.findall(rf"^CARRY {p} \d+ (.+)$", carries, re.M)
        ]
        for s in transfers:
            require(
                s["parts"] == len(set(s["attached_ids"])) == s["revision"]
                and s["count"] == len(s["item_ids"])
                and s["item_ids"] == [i for i in items if i not in s["attached_ids"]],
                "bad carry",
            )
        require(
            any(
                s["item_ids"] == items[1:] and items[0] in s["attached_ids"]
                for s in transfers
            ),
            "carry across seam",
        )
        frames = re.findall(
            r"^CONVERGED (.+)$", logs[p if p == "P1" else "resume"], re.M
        )
        require(len(frames) == 1, ("convergence", p))
        final.append(json.loads(frames[0]))
    resumed = re.search(r"^ARRIVE P2 (\d+) (\d+) (.+)$", logs["resume"], re.M)
    require(
        resumed
        and int(resumed[1]) >= int(online[0][0])
        and int(resumed[2]) >= 2
        and json.loads(resumed[3])["item_ids"] == expected_ids[3:],
        "resume changed inventory",
    )
    require(
        len(set(expected_ids)) == 4
        and final[0] == final[1]
        and final[0]["count"] == 0
        and not final[0]["item_ids"]
        and final[0]["parts"] == final[0]["revision"] == 4
        and sorted(final[0]["attached_ids"]) == sorted(expected_ids),
        "inventory conservation",
    )
    return dict(
        **validate_migrations(logs, 2), parts=4, replayed=2, independent_steps=progress
    )


def run(
    count,
    construction=False,
    graphics=False,
    *,
    items=None,
    elastic=False,
    retire=False,
    turns=3,
    fault=False,
):
    nested = items is not None
    servers = "ABC" if nested else SERVERS
    entry = (
        "res://scripts/runtime/networked_gameplay/planet_duo/nested.gd"
        if nested
        else ENTRY
    )
    client = "res://tests/runtime/planet_nested_walk.gd" if nested else BUILD
    bots = "res://tests/runtime/planet_nested_bots.gd" if nested else BOTS
    out = ROOT / "artifacts" / ("cluster-" + str(time.time_ns()))
    out.mkdir()
    print(out, flush=True)
    env = dict(
        os.environ,
        BREAKPOINT_RUNTIME_DISABLED="1",
        DWS_DUO_KEY=secrets.token_hex(16),
        DWS_DUO_OUT=out.as_posix(),
        DWS_CLUSTER_DIR=out.as_posix(),
        DWS_DUO_REGIONS=str(len(servers)),
        DWS_NESTED_ITEMS=str(items or 0),
        DWS_NESTED_ELASTIC=str(int(elastic)),
        DWS_NESTED_RETIRE=str(int(retire)),
        DWS_NESTED_TURNS=str(turns),
        DWS_DUO_BOTS="" if construction else str(count),
        DWS_DUO_WORLD="1" if construction and not nested else "0",
        DWS_DUO_INDEPENDENT="0",
    )
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.bind(("127.0.0.1", 0))
        port = str(sock.getsockname()[1])
    jobs = {}

    def launch(name, entry=entry, *extra):
        role = "P2" if name == "resume" else name
        display = ["--headless"]
        if graphics and entry == client:
            display = [
                "--rendering-driver",
                "opengl3",
                "--resolution",
                "800x520",
                "--position",
                "15,90" if role == "P1" else "835,90",
            ]
        cmd = [
            str(ENGINE),
            *display,
            "--path",
            str(ROOT),
            "--script",
            entry,
            "--",
            role,
            port,
            *map(str, extra),
        ]
        with (out / (name + ".log")).open("wb") as stream:
            jobs[name] = subprocess.Popen(
                cmd,
                cwd=ROOT,
                env=env,
                stdout=stream,
                stderr=subprocess.STDOUT,
                creationflags=subprocess.CREATE_NO_WINDOW,
            )

    def read(name):
        log = (out / (name + ".log")).read_text(encoding="utf8", errors="replace")
        events = out / (name + ".events")
        return log + ("\n" + events.read_text() if events.is_file() else "")

    start = time.monotonic()
    try:
        launch("gateway")
        while "LISTEN " not in read("gateway"):
            if jobs["gateway"].poll() is not None or time.monotonic() - start > 15:
                raise RuntimeError(read("gateway"))
            time.sleep(0.1)
        for region in servers:
            if fault and region == "C":
                launch(region, "res://tests/runtime/planet_nested_fault.gd")
            else:
                launch(region)
        if construction:
            launch("P1", client)
            launch("P2", client)
        else:
            for i in range(0, count, 10):
                launch(f"bots{i}", bots, i, min(i + 10, count))
        offline = None
        while time.monotonic() - start < (max(100, turns * 8 + 20) if nested else 100):
            time.sleep(0.25)
            logs = {name: read(name) for name in jobs}
            if fault and "FAULT room_warm " in logs["C"]:
                if jobs["gateway"].poll() is None or jobs["C"].poll() is None:
                    continue
                from tools.live2.planet_nested_audit import validate_fault

                require(
                    jobs["C"].returncode == 77 and jobs["gateway"].returncode == 1,
                    "unexpected fault exit codes",
                )
                result = validate_fault({name: read(name) for name in jobs})
                (out / "summary.json").write_text(
                    json.dumps(result, indent=2), encoding="utf8"
                )
                print("CLUSTER_PASS", result, flush=True)
                return
            for name, log in logs.items():
                if "ERROR:" in log or "DUO_FAIL" in log:
                    raise RuntimeError(name + " " + log[-800:])
                if jobs[name].poll() is not None:
                    if (
                        retire
                        and name == "C"
                        and jobs[name].returncode == 0
                        and "VACATED C" in log
                    ):
                        continue
                    if (
                        construction
                        and name == "P2"
                        and jobs[name].returncode == 0
                        and "LEAVING" in log
                    ):
                        continue
                    raise RuntimeError(name + " exited " + log[-800:])
            if nested and construction:
                if fault and "ARRIVED " in logs["P1"]:
                    raise RuntimeError("fault not injected")
                if not all("ARRIVED " in logs[p] for p in ("P1", "P2")):
                    continue
                if retire and jobs["C"].poll() is None:
                    continue
                if graphics:
                    for p in ("P1", "P2"):
                        require(
                            (out / (p + ".png")).stat().st_size > 1024, "missing frame"
                        )
            elif construction:
                if "OFFLINE P2 " in logs["gateway"] and offline is None:
                    offline = time.monotonic()
                if (
                    offline
                    and "resume" not in jobs
                    and time.monotonic() - offline > 3
                    and jobs["P2"].poll() == 0
                ):
                    launch("resume", BUILD, "resume")
                    continue
                if not all("CONVERGED" in logs.get(p, "") for p in ("P1", "resume")):
                    continue
                if graphics and not all(
                    "CAPTURED" in logs[p] for p in ("P1", "resume")
                ):
                    continue
                if graphics:
                    for p in ("P1", "P2"):
                        require(
                            (out / (p + ".png")).stat().st_size > 1024, "missing frame"
                        )

            else:
                if sum(log.count("BOT P") for log in logs.values()) < count:
                    continue
            if "DRAINED" not in logs["gateway"]:
                (out / "drain").touch()
                continue
            for name, log in logs.items():
                if name.startswith("bots") or (
                    graphics and name in ("P1", "P2", "resume")
                ):
                    continue
                role = "P2" if name == "resume" else name
                require(f"HEADLESS {role}\n" in log, ("unexpected display", name))
            if nested:
                from tools.live2.planet_nested_audit import validate_nested

                result = validate_migrations(logs, count, servers)
                result.update(
                    validate_nested(
                        logs, count, items, construction, elastic, retire, turns
                    )
                )
            else:
                result = (
                    validate_world(logs) if construction else validate_load(logs, count)
                )
            result.update(
                players=count,
                seconds=round(time.monotonic() - start, 3),
                construction=construction,
                graphics=graphics,
            )
            (out / "summary.json").write_text(
                json.dumps(result, indent=2), encoding="utf8"
            )
            print("CLUSTER_PASS", result, flush=True)
            return
        raise TimeoutError(out)
    finally:
        for job in jobs.values():
            if job.poll() is None:
                job.terminate()
        for job in jobs.values():
            job.wait(timeout=10)


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--bots", type=int, choices=(10, 50, 100), nargs="+")
    cli.add_argument("--construction", action="store_true")
    display = cli.add_mutually_exclusive_group()
    display.add_argument(
        "--headless", action="store_true", help="explicit console mode (default)"
    )
    display.add_argument(
        "--graphics", action="store_true", help="render the construction clients"
    )
    args = cli.parse_args()
    if args.graphics and not args.construction:
        cli.error("--graphics requires --construction")
    require(
        subprocess.check_output([ENGINE, "--version"], text=True).strip()
        == "4.7.1.stable.double.custom_build.a13da4feb",
        "wrong engine",
    )
    for size in args.bots or ([] if args.construction else [10, 50, 100]):
        run(size)
    if args.construction or not args.bots:
        run(2, True, args.graphics)
