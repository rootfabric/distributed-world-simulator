"""Сигнал. Свободная мастерская на двух берегах, паром и два клиента."""

import argparse
import json
import os
import secrets
import socket
import subprocess
import time

from RUN_PLANET_DUO import ROOT, ENGINE
from tools.live2.signal_audit import audit
from tools.live2.builder_audit import audit_builder
from tools.live2.planet_duo_audit import require

ENTRY = "res://scripts/runtime/networked_gameplay/planet_duo/relay.gd"
TEST = "res://tests/runtime/signal_walk.gd"
TOUR = "res://tests/runtime/monitor_tour.gd"
VISUAL_TOUR = "res://scripts/runtime/networked_gameplay/planet_duo/tour_client.gd"
BOTS = "res://tests/runtime/signal_bots.gd"


def run(args):
    out = ROOT / "artifacts" / f"signal-{time.time_ns()}-{os.getpid()}"
    out.mkdir()
    print(out, flush=True)
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.bind(("127.0.0.1", 0))
        port = str(sock.getsockname()[1])
    env = dict(
        os.environ,
        BREAKPOINT_RUNTIME_DISABLED="1",
        DWS_DUO_OUT=out.as_posix(),
        DWS_TOOLBOX=str(int(args.toolbox)),
        DWS_HOUSE_VILLAGE=str(int(args.settlement)),
        DWS_DUO_KEY=secrets.token_hex(16),
        DWS_MONITOR_TOKEN=secrets.token_hex(16),
        DWS_DUO_INDEPENDENT=str(int(not args.check)),
        DWS_DUO_WORLD="0",
        DWS_DUO_REGIONS="3",
        DWS_DUO_BOTS=str(args.bots or ""),
        DWS_RELAY_ITEMS=str(args.items),
        DWS_RELAY_FREE=str(int(args.sandbox)),
        DWS_RELAY_DISCONNECT=str(int(args.disconnect)),
        DWS_RELAY_ROUNDS=str(args.rounds),
    )
    env.pop("DWS_CLUSTER_DIR", None)
    for name in ("player", "crate", "building", "ship", "container"):
        env["DWS_" + name.upper() + "_RANGE_M"] = str(getattr(args, name + "_range"))
    if args.depot_away or (args.workshop and (args.tour or args.check)):
        env["DWS_BUILDING_RANGE_M"] = "5.5"
    env["DWS_DEPOT_TEST"] = "away" if args.depot_away else "standard"
    if args.check:
        env["DWS_CLUSTER_DIR"] = out.as_posix()
    jobs = {}

    runtime = ENTRY.replace("relay.gd", "builder.gd") if args.builder else ENTRY
    walkthrough = "res://tests/runtime/builder_walk.gd" if args.builder else TEST
    if args.depot:
        runtime = "res://scripts/research/fabric_planet/depot.gd"
        walkthrough = "res://tests/research/fabric_planet/depot_walk.gd"

    if args.workshop:
        runtime = "res://scripts/research/fabric_planet/workshop.gd"
        walkthrough = "res://tests/research/fabric_planet/workshop_walk.gd"

    if args.chest:
        runtime = "res://scripts/research/fabric_planet/chest_game.gd"
        walkthrough = "res://tests/research/fabric_planet/chest_walk.gd"

    if args.menu:
        walkthrough = "res://tests/research/fabric_planet/menu_walk.gd"

    if args.toolbox:
        walkthrough = "res://tests/research/fabric_planet/toolbox_walk.gd"

    if args.room:
        runtime = "res://scripts/research/fabric_planet/room.gd"
        walkthrough = "res://tests/research/fabric_planet/room_walk.gd"

    if args.house:
        runtime = "res://scripts/research/fabric_planet/house_game.gd"
        walkthrough = "res://tests/research/fabric_planet/house_walk.gd"

    if args.barrage:
        walkthrough = "res://tests/research/fabric_planet/house_barrage.gd"
    if args.bricks:
        runtime = "res://scripts/research/fabric_planet/brick_game.gd"
        walkthrough = "res://tests/research/fabric_planet/brick_walk.gd"

    def start(name, entry=runtime, *extra):
        role = "P2" if name == "resume" else name
        visual = role in ("P1", "P2") and (
            args.graphics or not (args.tour or args.check)
        )
        display = (
            [
                "--rendering-driver",
                "opengl3",
                "--resolution",
                "800x520",
                "--position",
                "15,90" if role == "P1" else "835,90",
            ]
            if visual
            else ["--headless"]
        )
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
        if role in ("P1", "P2"):
            if args.check or (not args.manual and role == "P2"):
                cmd.append("auto")
            if args.check:
                cmd.append("capture")
        with (out / (name + ".log")).open("ab") as stream:
            jobs[name] = subprocess.Popen(
                cmd,
                cwd=ROOT,
                env=env,
                stdout=stream,
                stderr=subprocess.STDOUT,
                creationflags=subprocess.CREATE_NO_WINDOW,
            )
        (out / "pids.json").write_text(json.dumps({k: v.pid for k, v in jobs.items()}))

    def read(name):
        events = out / (name + ".events")
        return (out / (name + ".log")).read_text(encoding="utf8", errors="replace") + (
            "\n" + events.read_text(encoding="utf8") if events.is_file() else ""
        )

    registry = ROOT / "artifacts" / "worlds"
    registry.mkdir(exist_ok=True)
    descriptor = registry / (out.name + ".json")
    mode = (
        "tour"
        if args.tour
        else "test"
        if args.check
        else "builder"
        if args.builder
        else "relay"
    )
    descriptor.write_text(
        json.dumps(
            {
                "name": args.name,
                "mode": mode,
                "port": int(port),
                "token": env["DWS_MONITOR_TOKEN"],
                "started": int(time.time()),
            }
        ),
        encoding="utf8",
    )

    t = time.monotonic()
    try:
        start("gateway")
        while "LISTEN " not in read("gateway"):
            if jobs["gateway"].poll() is not None or time.monotonic() - t > 20:
                raise RuntimeError(read("gateway")[-1200:])
            time.sleep(0.1)
        for server in "ABC":
            start(server)
        if args.bots:
            for i in range(0, args.bots, 10):
                start(f"bots{i}", BOTS, i, i + 10)
        else:
            client = walkthrough if args.check else runtime
            if args.tour:
                client = walkthrough if args.depot else (VISUAL_TOUR if args.graphics else TOUR)
            for role in ["P1", "P2"]:
                start(role, client)
        delayed = None
        ready = False
        while True:
            time.sleep(0.25)
            if not args.check:
                if args.tour:
                    if (out / "stop").exists():
                        return
                    for name, job in jobs.items():
                        if job.poll() is not None:
                            if (
                                args.graphics
                                and name in ("P1", "P2")
                                and job.returncode == 0
                            ):
                                return
                            raise RuntimeError(read(name)[-1200:])
                if all(jobs[p].poll() is not None for p in ["P1", "P2"]):
                    require(all(jobs[p].returncode == 0 for p in ["P1", "P2"]), out)
                    return
                for name, job in jobs.items():
                    if name in ("P1", "P2"):
                        flag = out / ("rejoin-" + name)
                        if flag.exists():
                            flag.unlink()
                            if job.poll() is not None:
                                start(name)
                    elif job.poll() is not None:
                        raise RuntimeError(read(name)[-1200:])
                if not ready and all("READY " in read(k) for k in jobs):
                    print("SIGNAL_READY", flush=True)
                    ready = True
                continue
            if time.monotonic() - t > 110 + args.rounds * 25:
                raise TimeoutError(out)
            logs = {k: read(k) for k in jobs}
            for k, v in logs.items():
                if "ERROR:" in v or "DUO_FAIL" in v:
                    raise RuntimeError(k + " " + v[-1300:])
                if jobs[k].poll() is not None:
                    if (
                        args.disconnect
                        and k == "P2"
                        and jobs[k].returncode == 0
                        and "LEFT" in v
                    ):
                        continue
                    raise RuntimeError(k + " exited " + v[-1000:])
            if args.disconnect and "resume" not in jobs:
                if "OFFLINE P2 " in logs["gateway"] and jobs["P2"].poll() == 0:
                    if delayed is None:
                        delayed = time.monotonic()
                    if time.monotonic() - delayed >= 1.5:
                        start("resume", walkthrough if args.chest else TEST, "resume")
                continue
            if args.bots:
                if sum(log.count("COMPLETE P") for log in logs.values()) < args.bots:
                    continue
            elif not all(
                "FINISHED " in logs[p]
                for p in ["P1", "resume" if args.disconnect else "P2"]
            ):
                continue
            if "DRAINED" not in logs["gateway"]:
                (out / "drain").touch()
                continue
            if args.barrage:
                from tools.live2.house_audit import audit_barrage
                result = audit_barrage(logs)
            elif args.house:
                from tools.live2.house_audit import audit_house
                result = audit_house(logs)
            elif args.bricks:
                from tools.live2.brick_audit import audit_bricks
                result = audit_bricks(logs)
            elif args.room:
                from tools.live2.room_audit import audit_room
                result = audit_room(logs)
            elif args.toolbox:
                from tools.live2.toolbox_audit import audit_toolbox
                result = audit_toolbox(logs)
            elif args.menu:
                require("CONSERVED 2 80 4 8" in logs["gateway"], "material conservation")
                for p in ("P1", "P2"):
                    require("MENU_MATCH " in logs[p], "private inventory " + p)
                ops = [line for line in logs["gateway"].splitlines() if line.startswith("ASSEMBLY ")]
                require(len(ops) == 17 and all(" true false " in line for line in ops), "menu operations")
                matches = [next(line for line in logs[p].splitlines() if line.startswith("MENU_MATCH "))
                           for p in ("P1", "P2")]
                require(matches[0] == matches[1], "different item serials")
                result = {"menu": True, "materials": 80, "clients": 2}
            elif args.chest:
                from tools.live2.chest_audit import audit_chest
                result = audit_chest(logs)
            elif args.workshop:
                from tools.live2.workshop_audit import audit_workshop
                result = audit_workshop(logs)
            elif args.depot:
                from tools.live2.depot_audit import audit_depot
                result = audit_depot(logs, args.depot_away)
            else:
                result = audit_builder(logs, args) if args.builder else audit(logs, args)
            result.update(
                seconds=round(time.monotonic() - t, 3),
                graphics=args.graphics,
                head=subprocess.check_output(
                    ["git", "rev-parse", "HEAD"], cwd=ROOT, text=True
                ).strip(),
                dirty=bool(
                    subprocess.check_output(["git", "status", "--porcelain"], cwd=ROOT)
                ),
            )
            if args.graphics:
                shots = (
                    ["P1-preview", "P1-door", "P1-house", "P1-deck"]
                    if args.builder
                    else ["P1-deck"]
                    + ([] if args.sandbox else ["P1-beacon", "P2-beacon"])
                )
                if args.barrage:
                    shots = ["P1-busy", "P1-woken", "P1-extracted"]
                elif args.house:
                    shots = ["P1-born", "P1-fall", "P1-pile", "P1-sleep", "P1-ready"]
                elif args.bricks:
                    shots = ["P1-born", "P1-flight", "P1-hole", "P1-cascade", "P1-sleep"]
                elif args.room:
                    shots = ["P1-built", "P1-loaded", "P1-fall", "P1-restored", "P1-held", "P1-ready"]
                elif args.toolbox:
                    shots = ["P1-mount", "P1-frame", "P1-incline", "P1-empty"]
                elif args.menu:
                    shots = ["P1-closed", "P1-loaded", "P1-jam", "P1-taken"]
                elif args.chest:
                    shots = ["P1-shelf", "P1-prop", "P1-cargo", "P1-bolted", "P1-moved", "P1-bare"]
                elif args.workshop:
                    shots = ["P1-left", "P1-right", "P1-closed", "P1-blocked", "P1-open", "P1-return", "P1-bare", "P1-rehung"]
                elif args.depot:
                    shots = ["P1-loaded", "P1-broken", "P1-repaired"]
                for shot in shots:
                    require((out / (shot + ".png")).stat().st_size > 1024, shot)
            (out / "summary.json").write_text(
                json.dumps(result, indent=2), encoding="utf8"
            )
            print("SIGNAL_PASS", result, flush=True)
            return
    finally:
        for job in jobs.values():
            if job.poll() is None:
                job.terminate()
        for job in jobs.values():
            job.wait(timeout=10)
        descriptor.unlink(missing_ok=True)


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument(
        "--manual", action="store_true", help="both players start with manual input"
    )
    cli.add_argument(
        "--check", action="store_true", help="verify two automated clients"
    )
    display = cli.add_mutually_exclusive_group()
    display.add_argument("--headless", action="store_true")
    display.add_argument("--graphics", action="store_true")
    cli.add_argument(
        "--sandbox", action="store_true", help="check free sailing without a mission"
    )
    cli.add_argument(
        "--builder", action="store_true", help="construction and first-person camera"
    )
    cli.add_argument("--player-range", type=float, default=250.0,
                     help="server-side player visibility radius in metres for interactive play")
    cli.add_argument("--crate-range", type=float, default=40.0, help="loose material visibility, metres")
    cli.add_argument("--building-range", type=float, default=800.0, help="structure visibility, metres")
    cli.add_argument("--ship-range", type=float, default=800.0, help="ferry visibility, metres")
    cli.add_argument("--container-range", type=float, default=40.0, help="cargo box visibility, metres")
    cli.add_argument("--disconnect", action="store_true")
    cli.add_argument("--rounds", type=int, choices=(1, 2, 3), default=1)
    cli.add_argument("--bots", type=int, choices=(10, 50, 100))
    cli.add_argument(
        "--items", type=int, default=1, help="cargo plus ballast per player"
    )
    cli.add_argument(
        "--name", default="", help="world name shown on the local dashboard"
    )
    cli.add_argument(
        "--tour",
        action="store_true",
        help="continuous builder demo, add --graphics to watch both clients",
    )
    cli.add_argument("--depot", action="store_true", help="experimental FABRIC storage platforms")
    cli.add_argument("--workshop", action="store_true", help="FABRIC timber, shelves and hinges")
    cli.add_argument("--depot-away", action="store_true", help="check depot outside visibility")
    cli.add_argument("--chest", action="store_true", help="FABRIC portable chest with hinged lid")
    cli.add_argument("--menu", action="store_true", help="FABRIC storage menu trial")
    cli.add_argument("--toolbox", action="store_true", help="FABRIC tool case and detachable cassette")
    cli.add_argument("--room", action="store_true", help="F13 destructible block workshop")
    cli.add_argument("--bricks", action="store_true", help="FABRIC brick wall impact trial")
    cli.add_argument("--house", action="store_true", help="FABRIC destructible masonry house")
    cli.add_argument("--settlement", action="store_true", help="three houses including a two-storey building")
    cli.add_argument("--barrage", action="store_true", help="check shots during collapse, debris and recovery")
    args = cli.parse_args()
    if args.barrage and (args.settlement or not (args.check or args.headless)):
        cli.error("--barrage requires the one-storey house check")
    if args.settlement or args.barrage:
        args.house = True
    if args.room or args.bricks or args.house:
        if sum((args.house, args.room, args.bricks, args.depot, args.depot_away,
                args.workshop, args.chest, args.menu, args.toolbox)) > 1:
            cli.error("choose a single FABRIC mode")
        args.depot = True
    if args.toolbox and args.menu:
        cli.error("choose --toolbox or --menu")
    if args.menu or args.toolbox:
        if args.disconnect:
            cli.error("use --chest for the reconnect walkthrough")
        args.chest = True
    if args.chest:
        args.workshop = True
    if args.depot_away:
        if args.workshop or args.tour or args.manual:
            cli.error("--depot-away is a standalone check")
        args.depot = args.check = True
    if args.workshop:
        args.depot = True
    if args.depot:
        if args.items != 1 or args.sandbox:
            cli.error("depot uses two Builder players and one standard loadout")
        args.builder = True
    if args.tour:
        if args.manual or args.check or args.sandbox or args.headless:
            cli.error("--tour is a standalone run, use --name to label it")
        args.builder = True
    if not 1 <= args.items <= 500:
        cli.error("items must be between 1 and 500")
    if args.builder and (args.bots or (args.disconnect and not args.chest) or args.rounds != 1):
        cli.error("builder check uses two players and one free crossing")
    if args.bots and (
        args.disconnect or args.graphics or args.sandbox or args.rounds != 1
    ):
        cli.error("bot test uses a single headless crossing")
    if args.sandbox and args.rounds != 1:
        cli.error("free crossing has one leg")
    if (
        args.headless
        or args.sandbox
        or args.disconnect
        or args.bots
        or args.rounds != 1
    ):
        args.check = True
    if not 0 <= args.player_range <= 20000 or (
        args.player_range != 250 and (args.check or (args.tour and not args.graphics))
    ):
        cli.error("--player-range requires interactive play and a radius between 0 and 20000 m")
    for kind, minimum, default in (("ship", 4, 800), ("building", 5.5, 800),
                                   ("crate", 1.55, 40), ("container", 2.1, 40)):
        value = getattr(args, kind + "_range")
        if not minimum <= value <= 20000 or (
            value != default and (args.check or (args.tour and not args.graphics))
        ):
            cli.error(f"--{kind}-range requires interactive play and {minimum}..20000 m")
    if args.check and args.manual:
        cli.error("manual controls require interactive play")
    require(
        subprocess.check_output([ENGINE, "--version"], text=True).strip()
        == "4.7.1.stable.double.custom_build.a13da4feb",
        "wrong engine",
    )
    run(args)
