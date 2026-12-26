"""Launch one local Earth session. Only --test enables the LIVE2 control ports."""
import argparse
import json
import os
from pathlib import Path
import secrets
import shutil
import socket
import subprocess
import time

from spatial_lab.earth import Earth, EAST, MOON, cell_for
from spatial_lab.directory import require
from spatial_lab.world import owner

ROOT = Path(__file__).resolve().parents[1]
PROFILE = json.loads((ROOT / "config/release/playtest-r1.json").read_text())
GODOT = "C:/Godot/godot/bin/godot.windows.editor.double.x86_64.exe"


def preflight(exe):
    console = Path(exe).with_suffix(".console.exe") if os.name == "nt" else Path(exe)
    version = subprocess.check_output([str(console), "--version"], text=True).strip()
    if version != PROFILE["engine_version"]:
        raise RuntimeError("Godot double required: "+PROFILE["engine_version"])
    dest = ROOT / "assets/external/quaternius"
    copied = False
    if not dest.is_dir():
        candidates = [ROOT.parent/"avatar-body-r1/assets/external/quaternius",
                      Path("C:/distributed-world-simulator/assets/external/quaternius")]
        if os.getenv("DWS_QUATERNIUS_ASSET_ROOT"):
            candidates.insert(0, Path(os.environ["DWS_QUATERNIUS_ASSET_ROOT"]))
        source = next((d for d in candidates if (d/"base_characters").is_dir()
                       and (d/"animation_library").is_dir()), None)
        if source is None:
            raise RuntimeError("Set DWS_QUATERNIUS_ASSET_ROOT to the prepared R3 Quaternius package")
        shutil.copytree(source, dest)
        copied = True
    for asset in ("Superhero_Male_FullBody.gltf", "UAL1_Standard.glb"):
        if not any(dest.rglob(asset)):
            raise RuntimeError(f"Missing R3 asset {asset} under {dest}")
    if copied or not (ROOT / ".godot/global_script_class_cache.cfg").is_file():
        (ROOT/"artifacts").mkdir(exist_ok=True)
        with (ROOT/"artifacts/earth-mvp-import.log").open("wb") as log:
            subprocess.run([str(console), "--headless", "--path", str(ROOT), "--import"],
                           cwd=ROOT, check=True, stdout=log, stderr=subprocess.STDOUT)


def copy_shader_cache(source, destination):
    """Keep only GLES program binaries across otherwise private Windows sessions."""
    for path in source.glob("Godot/app_userdata/*/shader_cache/*GLES3/*/*.cache"):
        target = destination / path.relative_to(source)
        try:
            if target.exists() and target.stat().st_mtime_ns >= path.stat().st_mtime_ns:
                continue
            target.parent.mkdir(parents=True, exist_ok=True)
            # Parallel launches must never read a partially written binary.
            temp = target.with_suffix("." + secrets.token_hex(6) + ".tmp")
            try:
                shutil.copy2(path, temp)
                temp.replace(target)
            finally:
                temp.unlink(missing_ok=True)
        except OSError as error:
            print(f"Skipping optional shader cache file {path.name}: {error}", flush=True)


def free_port(kind):
    with socket.socket(socket.AF_INET, kind) as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


class RangeEarth(Earth):
    """Keep fixed Earth A/B and lunar C owners. USER1 primary is the spawn side, physically on B."""
    def __init__(self, godot, folder):
        super().__init__(godot, folder, 100, 1)
        self.initial = {key: "A" if key == EAST else "B" for key in self.initial}
        self.initial[MOON] = "C"
        self.last_hands = {}
        self.last_kart = {}

    def rebalance(self, row):
        # The Moon lease cannot be repurposed for Earth balancing.
        self.policy.status = {"reason": "fixed_pair"}

    def frame(self, msg):
        super().frame(msg)
        states = self.directory.snapshot()
        routes = self.directory.routes()
        cars = msg.get("vehicles", [msg["vehicle"]] if "vehicle" in msg else [])
        require(len({car["id"] for car in cars}) == len(cars), "DUPLICATE_VEHICLE")
        for car in cars:
            keys = [k for k, cell in states.items() if car["id"] in cell.get("vehicles", {})]
            require(keys == [cell_for(car)], "KART_NOT_UNIQUE")
            role = owner(routes[keys[0]])
            stamp = (role, car["driver"], car["epoch"], car["revision"])
            if stamp != self.last_kart.get(car["id"]):
                self.event("vehicle", role=role, pid=self.workers[role].proc.pid, **car)
                self.last_kart[car["id"]] = stamp
        for actor, row in msg["actors"].items():
            if "carried" not in row:
                continue
            key = cell_for(row)
            role = owner(routes[key])
            holders = [cell for cell in states.values() if actor in cell["players"]]
            require(len(holders) == 1 and states[key]["players"][actor]["carried"] == row["carried"],
                    "EARTH_ACTOR_CARRY_MISMATCH")
            stamp = (role, row["crossings"], tuple(row["carried"]), row["session_epoch"])
            if self.last_hands.get(actor) != stamp:
                self.event("presence", actor=actor, role=role, pid=self.workers[role].proc.pid,
                           server_tick=msg["tick"], **row)
                self.last_hands[actor] = stamp


class Session:
    def __init__(self, exe, test=False, regional=False):
        self.regional = regional
        if regional:
            self.admission = secrets.token_hex(32)
            self.bridge_port = free_port(socket.SOCK_STREAM)
            self.outside_port = free_port(socket.SOCK_DGRAM)
        self.exe, self.test = exe, test
        self.head = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
        self.slot = "earth-pair-" + secrets.token_hex(5)
        self.folder = ROOT / "artifacts" / self.slot
        self.folder.mkdir(parents=True)
        self.udp = free_port(socket.SOCK_DGRAM)
        while regional and self.udp == self.outside_port:
            self.udp = free_port(socket.SOCK_DGRAM)
        self.token = secrets.token_hex(24)
        self.probe_key = secrets.token_hex(32)
        self.ports = {}
        self.processes = {}
        self.workers = {}
        self.shader_cache = ROOT / "artifacts" / "earth-shader-cache"
        self.planet = False
        self.client_data = {}
        self.earth = RangeEarth(exe, self.folder / "spatial")
        print(self.folder, flush=True)

    def terrain_folder(self, folder=None):
        key = os.environ.get("DWS_EARTH_SURFACE", "drain 20260726")
        suffix = "" if key == "base 0" else ".surface-v2-" + key.replace(" ", "-")
        return (folder or self.folder) / ("excavation" + suffix)

    def start(self, role, *, data_name=None):
        server = role in ("server", "server-A")
        outside = role == "server-A"
        data = self.folder / (data_name or role)
        data.mkdir()
        env = {k:v for k,v in os.environ.items() if not k.startswith(("DWS_NET_", "DWS_SPATIAL_"))}
        env.update({k:"0" for k in PROFILE["disabled_environment"]})
        env.update(PROFILE["server_environment" if server else "client_environment"])
        env.update(BREAKPOINT_RUNTIME_DISABLED="1", DWS_PLAYTEST_PROFILE=PROFILE["id"],
                   DWS_EARTH_MVP="1", DWS_PLAYTEST_SOURCE_HEAD=self.head,
                   DWS_PLAYTEST_DATA_ROOT=str(data), APPDATA=str(data), LOCALAPPDATA=str(data),
                   USERPROFILE=str(data), HOME=str(data))
        # The key is private to this session's server and the local operator.
        env["DWS_PLANET_SURFACE"] = "1" if self.planet else "0"
        env.pop("DWS_EARTH_PROBE_KEY", None)
        for k in list(env):
            if k.startswith(("DWS_M3_PAIR_", "DWS_BUILDING_")):
                del env[k]
        if self.regional:
            if server:
                env.update(self.physics_env["A" if outside else "B"])
                env.update(DWS_M3_PAIR_ROLE="A" if outside else "B",
                           DWS_M3_PAIR_PORT=str(self.bridge_port), DWS_M3_PAIR_KEY=self.admission)
            else:
                env["DWS_M3_PAIR_CLIENT"] = str(self.outside_port)
        env.pop("DWS_PLANET_HOST", None)
        env.pop("DWS_PLANET_VIEW", None)
        if self.planet and not outside:
            env["DWS_PLANET_HOST" if server else "DWS_PLANET_VIEW"] = self.planet
        if server or role == "a":
            env["DWS_EARTH_PROBE_KEY"] = self.probe_key
        engine = [self.exe, "--path", str(ROOT), "--max-fps", "60", "--disable-vsync"]
        args = ["--network-debug", "--network-debug-stay-open", "--network-mvp", "--world=earth",
                "--server-address=127.0.0.1", f"--server-port={self.outside_port if outside else self.udp}", f"--instance-id={self.slot}",
                f"--node-id={self.slot}-{role.lower()}", "--network-build-id=earth-mvp-r1",
                "--network-git-commit=" + self.head]
        if server:
            if not outside:
                env.update(self.earth.start())
                if not self.regional:
                    env.update(self.building_env)
            root = self.folder / "excavation" if self.test else ROOT / "artifacts/earth-voxel-world-v1"
            env["DWS_EARTH_VOXEL_ROOT"] = str(getattr(self, "ground_root", root))
            if env.get("DWS_EARTH_WORKSHOP") == "1":
                env["DWS_WORKSHOP_LIBRARY"] = str((self.folder if self.test else ROOT / "artifacts") / "workshop-plans")
            engine.append("--headless")
            world = getattr(self, "outside_world_root" if outside else "world_root", data / "world")
            args += ["--role=dedicated-server", "--product-seam", f"--persistence-root={world}"]
        else:
            if os.name == "nt":
                copy_shader_cache(self.shader_cache, data)
                self.client_data[role] = data
            left = "8,42" if role == "a" else "960,42"
            engine += ["--windowed", "--resolution", "944x600", "--position", left,
                       "--rendering-driver", "opengl3"]
            args += ["--role=game-client", "--player-identity="+role, "--connect-timeout-ms=120000"]
            if self.test:
                if getattr(self, "trace_motion", False):
                    engine += ["--script", "res://validation/earth-motion/observe.gd"]
                self.ports[role] = free_port(socket.SOCK_STREAM)
                args += ["--automation-control", f"--automation-control-token={self.token}",
                         f"--automation-control-port={self.ports[role]}", f"--automation-control-output-dir={data}"]
        startup = None
        if os.name == "nt" and (self.test or server):
            startup = subprocess.STARTUPINFO()
            startup.dwFlags |= subprocess.STARTF_USESHOWWINDOW
            startup.wShowWindow = subprocess.SW_HIDE
        with (data/"runtime.log").open("wb") as log:
            proc = subprocess.Popen(engine + ["--"] + args, cwd=ROOT, env=env, stdout=log,
                                    stderr=subprocess.STDOUT, startupinfo=startup)
        self.processes[role] = proc
        if server and not outside:
            self.earth.bind(proc)
        print(role, proc.pid, flush=True)

    def check(self):
        for name, proc in self.workers.items():
            if proc.poll() is not None:
                raise RuntimeError(f"Physics exited, see {self.folder / name / 'runtime.log'}")
        if self.earth.error:
            raise RuntimeError(self.earth.error)
        for role, proc in self.processes.items():
            if proc.poll() is not None:
                raise RuntimeError(f"{role}: exit {proc.returncode}")

    def wait(self, fn, label, seconds=20):
        end = time.monotonic() + seconds
        last = None
        while time.monotonic() < end:
            self.check()
            try:
                if fn():
                    print(label, flush=True)
                    return
            except (OSError, KeyError) as err:
                last = str(err)
            time.sleep(.12)
        raise TimeoutError((label, last))

    def start_worker(self, name):
        data = self.folder / name
        data.mkdir()
        ready = data / "port"
        key = secrets.token_hex(32)
        env = dict(os.environ, BREAKPOINT_RUNTIME_DISABLED="1", DWS_BUILDING_KEY=key,
                   DWS_BUILDING_READY=str(ready), DWS_WORKER_REGION=name[-1] if self.regional else "", APPDATA=str(data), LOCALAPPDATA=str(data),
                   USERPROFILE=str(data), HOME=str(data))
        env["DWS_PLANET_SURFACE"] = "1" if self.planet else "0"
        env.pop("DWS_EARTH_PROBE_KEY", None)
        args = [self.exe, "--path", str(ROOT), "--headless", "--max-fps", "60",
                "--audio-driver", "Dummy", "--script", "res://scripts/world/earth/earth_building_worker.gd"]
        with (data/"runtime.log").open("wb") as log:
            self.workers[name] = subprocess.Popen(args, cwd=ROOT, env=env, stdin=subprocess.DEVNULL,
                                             stdout=log, stderr=subprocess.STDOUT,
                                             creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
        self.wait(lambda: ready.exists() and ready.stat().st_size, name+" ready", 120)
        return dict(DWS_BUILDING_KEY=key, DWS_BUILDING_PID=str(self.workers[name].pid),
                    DWS_BUILDING_PORT=ready.read_text().strip())

    def boot(self):
        if self.regional:
            self.physics_env = {r: self.start_worker("physics-"+r) for r in "BA"}
            self.buildings = self.workers["physics-B"]
        else:
            self.building_env = self.start_worker("buildings-B")
            self.buildings = self.workers["buildings-B"]
        self.start("server")
        log = self.folder / "server/runtime.log"
        self.wait(lambda: self.ready(log), "M3 ready", 120)
        if self.regional:
            self.start("server-A")
            self.wait(lambda: self.ready(self.folder / "server-A/runtime.log") and
                      "[regions] linked B" in log.read_text(errors="replace"), "M3 A+B ready", 120)

    @staticmethod
    def ready(log):
        data = log.read_text(errors="replace")
        if "SCRIPT ERROR:" in data or "ERROR:" in data:
            raise RuntimeError(f"Godot startup failed; see {log}")
        return '"node_ready"' in data

    def close(self):
        self.earth.expect_disconnect.set()
        for proc in reversed(list(self.processes.values())):
            if proc.poll() is None:
                proc.terminate()
            proc.wait(timeout=10)
        for worker in self.workers.values():
            if worker.poll() is None:
                worker.terminate()
            worker.wait(timeout=10)
        if self.earth.thread.ident is not None:
            self.earth.close()
        for data in self.client_data.values():
            if (data / "range-ready").is_file():
                copy_shader_cache(data, self.shader_cache)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--godot", default=GODOT)
    parser.add_argument("--surface-seed", type=int, default=20260726)
    parser.add_argument("--surface-mode", choices=("base","rock","drain"), default="drain")
    parser.add_argument("--test", action="store_true")
    parser.add_argument("--planet", action="store_true", help="Earth spectator with server-generated terrain and forests")
    parser.add_argument("--test-planet-footing", action="store_true", help="Check Earth spawn and slope contacts")
    parser.add_argument("--measure-planet", action="store_true", help="Run the two-client Earth flight trial")
    parser.add_argument("--regional", action="store_true", help="Separate M3 processes for the range and exterior")
    parser.add_argument("--test-regional-items", action="store_true", help="Drop and throw 192 blocks across the regional seam")
    parser.add_argument("--test-regional", action="store_true", help="Suspend the neighbouring M3 during gameplay")
    vehicles = parser.add_mutually_exclusive_group()
    vehicles.add_argument("--on-foot", action="store_true", help="start Earth without vehicles")
    vehicles.add_argument("--duel", action="store_true", help="two buggies (default)")
    parser.add_argument("--kart-start", nargs=2, type=float, metavar=("LAT","LON"))
    vehicles.add_argument("--kart", action="store_true")
    parser.add_argument("--kart-delay-ms", type=int, default=0)
    parser.add_argument("--kart-drop", type=int, default=0)
    trials = parser.add_mutually_exclusive_group()
    trials.add_argument("--test-station", action="store_true", help="check tables and chests with both buggies")
    trials.add_argument("--test-houses", action="store_true")
    trials.add_argument("--test-dig", action="store_true")
    trials.add_argument("--test-moon", action="store_true")
    trials.add_argument("--test-hill", action="store_true")
    trials.add_argument("--test-support", action="store_true")
    trials.add_argument("--test-duel", action="store_true")
    trials.add_argument("--test-kart", action="store_true")
    trials.add_argument("--station", choices=("deep","far","return","boundary","slope","surface"))
    trials.add_argument("--test-fabric", action="store_true")
    trials.add_argument("--test-teleport", action="store_true")
    trials.add_argument("--test-reset", action="store_true")
    trials.add_argument("--test-probe", action="store_true")
    trials.add_argument("--test-border", action="store_true")
    trials.add_argument("--test-isolation", action="store_true")
    trials.add_argument("--test-towers", action="store_true")
    args = parser.parse_args()
    if not 0 <= args.surface_seed <= 2147483647:
        parser.error("surface seed must be in [0, 2147483647]")
    os.environ["DWS_EARTH_SURFACE"] = ("base 0" if args.surface_mode == "base"
                                       else f"{args.surface_mode} {args.surface_seed}")
    # World probes set their own player spawn, which takes lower priority than duel spawn.
    if (args.test_kart and (args.duel or args.on_foot)) or (args.test_duel and (args.kart or args.on_foot)):
        parser.error("vehicle test and selected vehicle mode disagree")
    single = args.kart or args.test_kart
    duel = not (single or args.on_foot or args.station)
    if args.station and args.duel:
        parser.error("--station requires the world probe spawn")
    if args.test_station and (not duel or args.kart_start):
        parser.error("--test-station requires the default two buggies at the range")
    if args.kart_start and (not duel or not -89.99 <= args.kart_start[0] <= 89.99 or not -180 <= args.kart_start[1] <= 180):
        parser.error("--kart-start needs two buggies and a valid surface latitude/longitude away from the exact poles")
    os.environ["DWS_DUEL"] = "1" if duel else "0"
    os.environ["DWS_EARTH_KART"] = "1" if single or duel else "0"
    args.test = args.test or args.test_duel or args.test_station
    os.environ["DWS_KART_DELAY"] = str(max(0, min(240, args.kart_delay_ms)))
    os.environ["DWS_KART_DROP"] = str(max(0, args.kart_drop))
    args.test = args.test or args.test_kart or args.test_isolation
    args.test = args.test or args.test_moon or args.test_border or args.test_towers or args.test_hill or args.test_houses or args.test_dig or args.test_support or args.test_fabric or args.test_probe or args.test_reset or args.test_teleport or bool(args.station)
    os.environ.pop("DWS_EARTH_TEST_START", None)
    if os.getenv("DWS_EARTH_WORKSHOP") == "1" and args.on_foot and not args.test:
        os.environ["DWS_EARTH_TEST_START"] = "12,0,3"
    preflight(args.godot)
    os.environ["DWS_EARTH_MVP"] = "1"  # inherited by both simulation processes
    if args.test_regional_items:
        args.test = args.regional = True
    if args.test_regional:
        args.test = args.regional = args.test_isolation = True
    if args.test_planet_footing:
        args.test = args.planet = args.regional = True
    if args.measure_planet:
        args.test = args.planet = True
    game = Session(args.godot, args.test, args.regional)
    if args.planet:
        game.planet = f"{free_port(socket.SOCK_STREAM)},{secrets.token_hex(24)}"
    try:
        game.moon = args.test_moon
        game.border = args.test_border
        game.duel = args.test_duel
        if args.kart_start:
            os.environ["DWS_KART_START"] = ",".join(map(str,args.kart_start))
        else:
            os.environ.pop("DWS_KART_START", None)
        game.kart = args.test_kart
        game.towers = args.test_towers
        game.item_trial = args.test_regional_items
        game.isolation = args.test_isolation
        game.hill = args.test_hill
        game.station = args.station
        if game.station:
            from earth_world_trial import prepare
            prepare(game)
        game.boot()
        if args.test_planet_footing:
            from earth_planet_footing import run
            run(game)
        elif args.measure_planet:
            from earth_planet_trial import run
            run(game)
        elif args.test_station:
            from earth_station_trial import run
            run(game, check_fleet=True)
        elif args.test:
            from earth_mvp_trial import run
            run(game, args.test_houses, args.test_dig, args.test_support, args.test_fabric, args.test_probe, args.test_reset, args.test_teleport)
            if args.test_moon:
                from moon_trial import recover
                saved = game.folder
                game.close()
                game = Session(args.godot, True)
                game.ground_root = saved / "excavation"
                game.boot()
                recover(game, saved)
        else:
            for client in "ab":
                game.start(client)
                log = game.folder / client / "runtime.log"
                game.wait(lambda: game.ready(log), client+" ready", 150)
            while any(game.processes[r].poll() is None for r in "ab"):
                if game.regional and game.processes["server-A"].poll() is not None:
                    raise RuntimeError("Exterior M3 stopped")
                if game.earth.error or game.processes["server"].poll() is not None:
                    raise RuntimeError(game.earth.error or "Server stopped")
                time.sleep(.5)
    finally:
        game.close()


if __name__ == "__main__":
    main()
