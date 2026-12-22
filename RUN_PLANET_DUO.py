"""Local two-player Earth lab. Windows, Python 3.11 and Godot Double."""
import argparse
import os
import pathlib
import re
import secrets
import socket
import subprocess
import time

ROOT = pathlib.Path(__file__).resolve().parent
ENGINE = pathlib.Path(os.environ.get("GODOT_BIN", r"C:\Godot\godot\bin\godot.windows.editor.double.x86_64.console.exe"))
ENTRY = "res://scripts/runtime/networked_gameplay/planet_duo/duo.gd"
PLAYERS = ("P1", "P2")


# Local lab budgets, including one 30 Hz sample interval on the client.
MAX_PIVOT_MS = 100
MAX_GAP_MS = 150


def validate(logs, rounds, graphical=True):
    if not any(int(ms) >= 6000 for ms in re.findall(r"^IDLE_A_MS (\d+)", logs["gateway"], re.M)):
        return False
    if graphical:
        for client in PLAYERS:
            for actor in PLAYERS:
                if not re.search(rf"^MODEL {actor} QUATERNIUS_(RETARGET|EMBEDDED)$", logs[client], re.M):
                    raise RuntimeError("CHAR2 missing on " + client)
    for p, owners in zip(PLAYERS, ("AB", "BA")):
        events = re.findall(rf"^PIVOT {p} (\w+) (\d+) (\d+) (\d+)", logs["gateway"], re.M)
        if len(events) < rounds:
            return False
        for i, (dest, epoch, seq, ms) in enumerate(events[:rounds], 1):
            source = owners[(i-1) % 2]
            if (int(ms) > MAX_PIVOT_MS or dest != owners[i % 2] or int(epoch) != i + 1
                    or f"FREEZE {p} {i} {seq}\n" not in logs[source]
                    or f"ACTIVE {p} {epoch} {seq}\n" not in logs[dest]):
                raise RuntimeError("Invalid handoff " + p + " " + epoch)
            for client in PLAYERS:
                if f"SEEN {p} {dest} {epoch} {seq} " not in logs[client]:
                    return False
                gap = re.search(rf"^GAP {p} {epoch} (\d+)$", logs[client], re.M)
                if not gap:
                    return False
                if int(gap[1]) > MAX_GAP_MS:
                    raise RuntimeError("snapshot stall on " + client)
                live = re.findall(r"^LIVE (\d+) (\d+)", logs[client], re.M)
                if not live or int(live[-1][PLAYERS.index(p)]) <= int(seq) + 5:
                    return False
    return True


def main():
    cli = argparse.ArgumentParser()
    cli.add_argument("--check", action="store_true", help="verify four crossings per player then exit")
    cli.add_argument("--headless", action="store_true")
    cli.add_argument("--manual", action="store_true")
    cli.add_argument("--scenario", choices=("edges", "probe", "boundary"),
                     help="run rapid reversals then both boundaries, controlled stalls, or headless motion along exact boundaries")
    cli.add_argument("--soak-crossings", type=int, help="continuous headless crossings per player")
    cli.add_argument("--regions", type=int, choices=(2, 3, 4), default=2)
    cli.add_argument("--items", type=int, default=100, help="panels per player in nested mode")
    cli.add_argument("--elastic", action="store_true", help="delegate room to C on occupancy")
    args = cli.parse_args()
    if args.soak_crossings is not None:
        if args.soak_crossings < 1 or args.scenario:
            cli.error("soak requires a positive crossing count and no scenario")
        args.headless = args.check = True
    if args.scenario:
        args.check = True
    entry = "res://tests/runtime/planet_duo_stress.gd" if args.scenario else ENTRY
    if args.scenario == "boundary":
        args.headless = True
        entry = "res://tests/runtime/planet_duo_boundary.gd"
    if args.soak_crossings:
        entry = "res://tests/runtime/planet_duo_soak.gd"
    if args.regions == 3:
        if args.check:
            cli.error("use RUN_PLANET_NESTED.py to check nested regions")
        if not 1 <= args.items <= 500:
            cli.error("use 1 to 500 items per player")
        entry = "res://scripts/runtime/networked_gameplay/planet_duo/nested.gd"
    elif args.elastic:
        cli.error("--elastic requires --regions 3")
    if args.regions == 4 and args.check:
        cli.error("use RUN_PLANET_CLUSTER.py to check the four-region layout")
    if args.manual and (args.check or args.headless):
        cli.error("manual mode requires interactive windows")
    if subprocess.check_output([ENGINE, "--version"], text=True).strip() != "4.7.1.stable.double.custom_build.a13da4feb":
        raise RuntimeError("unexpected Godot build")
    out = ROOT / "artifacts" / ("duo-" + time.strftime("%Y%m%d-%H%M%S") + "-" + str(os.getpid()))
    out.mkdir()
    print(out, flush=True)
    env = dict(os.environ, BREAKPOINT_RUNTIME_DISABLED="1", DWS_DUO_KEY=secrets.token_hex(16), DWS_DUO_OUT=out.as_posix())
    env.pop("DWS_CLUSTER_DIR", None)
    env.update(DWS_DUO_BOTS="", DWS_DUO_REGIONS=str(args.regions),
               DWS_DUO_INDEPENDENT=str(int(not args.check)), DWS_DUO_WORLD=str(int(not args.check and args.regions != 3)),
               DWS_NESTED_ITEMS=str(args.items), DWS_NESTED_RETIRE="0", DWS_NESTED_ELASTIC=str(int(args.elastic)))
    if args.soak_crossings:
        env["DWS_DUO_CROSSINGS"] = str(args.soak_crossings)
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.bind(("127.0.0.1", 0))
        port = str(sock.getsockname()[1])
    processes = {}
    start = time.monotonic()

    def read(role):
        return (out / (role + ".log")).read_text(encoding="utf-8", errors="replace")

    try:
        for role in ("gateway", *"ABCD"[:args.regions], *PLAYERS):
            cmd = [str(ENGINE), "--path", str(ROOT)]
            if args.headless or role not in PLAYERS:
                cmd += ["--headless"]
            else:
                cmd += ["--rendering-driver", "opengl3", "--resolution", "800x520",
                        "--position", "15,90" if role == "P1" else "835,90"]
            cmd += ["--script", entry, "--", role, port]
            if not args.manual:
                cmd.append("auto")
            if args.check:
                cmd.append("capture")
                if args.scenario:
                    cmd.append(args.scenario)
            with (out / (role + ".log")).open("wb") as log:
                processes[role] = subprocess.Popen(cmd, cwd=ROOT, env=env, stdout=log,
                    stderr=subprocess.STDOUT, creationflags=subprocess.CREATE_NO_WINDOW)
            if role == "gateway":
                while "LISTEN " not in read(role):
                    if processes[role].poll() is not None or time.monotonic() - start > 10:
                        raise RuntimeError(read(role))
                    time.sleep(.1)
        (out / "pids.txt").write_text(str({k: v.pid for k, v in processes.items()}))
        checked = False
        while True:
            time.sleep(.3)
            if not args.check and all(processes[p].poll() is not None for p in PLAYERS):
                if any(processes[p].returncode for p in PLAYERS):
                    raise RuntimeError(f"clients exited with errors, see {out}")
                return
            for role, proc in processes.items():
                if not args.check and role in PLAYERS:
                    request = out / ("rejoin-" + role)
                    if request.exists():
                        request.unlink()
                        if proc.poll() is not None:
                            with (out / (role + ".log")).open("ab") as log:
                                processes[role] = subprocess.Popen(proc.args, cwd=ROOT, env=env, stdout=log,
                                    stderr=subprocess.STDOUT, creationflags=subprocess.CREATE_NO_WINDOW)
                            (out / "pids.txt").write_text(str({k: v.pid for k, v in processes.items()}))
                    continue
                if proc.poll() is not None:
                    raise RuntimeError(read(role)[-1200:])
            if checked:
                continue
            logs = {k: read(k) for k, proc in processes.items() if args.check or proc.poll() is None}
            for role, log in logs.items():
                if "ERROR:" in log or "DUO_FAIL" in log:
                    raise RuntimeError(role + ": " + log[-1200:])
            if time.monotonic() - start > 150 + 5 * (args.soak_crossings or 0):
                raise TimeoutError(out)
            if not all("READY " in log for log in logs.values()):
                continue
            for role, log in logs.items():
                if (args.headless or role not in PLAYERS) and f"HEADLESS {role}\n" not in log:
                    raise RuntimeError("unverified headless mode: " + role)
            if args.soak_crossings:
                if not all("FINISH " in logs[p] for p in PLAYERS):
                    continue
                from tools.live2.planet_duo_audit import check_soak
                check_soak(logs, args.soak_crossings)
            elif args.scenario:
                if not all("FINISH " in logs[p] for p in PLAYERS):
                    continue
                from tools.live2.planet_duo_audit import check_scenario
                check_scenario(logs, args.scenario, not args.headless)
            elif args.check and not validate(logs, 4, not args.headless):
                continue
            if args.check and not args.headless:
                for p in PLAYERS:
                    if not (out / (p + ".png")).is_file():
                        raise RuntimeError("missing viewport " + p)
            print("DUO_CHECK_PASS" if args.check else "DUO_READY", flush=True)
            if args.check:
                return
            checked = True
    finally:
        for proc in processes.values():
            if proc.poll() is None:
                proc.terminate()
        for proc in processes.values():
            proc.wait(timeout=10)


if __name__ == "__main__":
    main()
