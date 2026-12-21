"""Earth Playtest R1, dedicated ENet server and two graphical clients on loopback."""
from pathlib import Path
import json, math, os, secrets, socket, subprocess, sys, time

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools/live2"))
from live2_automation_client import request

GODOT = Path("C:/Godot/godot/bin/godot.windows.editor.double.x86_64.exe")
PROFILE = json.loads((ROOT / "config/release/playtest-r1.json").read_text())
HEAD = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
slot = "lamp-" + secrets.token_hex(5)
out = ROOT / "artifacts" / slot
token = secrets.token_hex(24)
processes = {}
ports = {}
events = []
out.mkdir(parents=True)
print(out, flush=True)


def port(kind):
    with socket.socket(socket.AF_INET, kind) as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


udp = port(socket.SOCK_DGRAM)


def start(role):
    server = role == "server"
    folder = out / role
    folder.mkdir()
    env = {k:v for k,v in os.environ.items() if not k.startswith("DWS_NET_")}
    env.update({k:"0" for k in PROFILE["disabled_environment"]})
    env.update(PROFILE["server_environment" if server else "client_environment"])
    env.update(BREAKPOINT_RUNTIME_DISABLED="1", DWS_PLAYTEST_PROFILE=PROFILE["id"],
               DWS_PLAYTEST_SOURCE_HEAD=HEAD, DWS_PLAYTEST_DATA_ROOT=str(folder),
               APPDATA=str(folder), LOCALAPPDATA=str(folder), USERPROFILE=str(folder), HOME=str(folder))
    engine = [str(GODOT), "--path", str(ROOT), "--max-fps", "60", "--disable-vsync"]
    args = ["--network-debug", "--network-debug-stay-open", "--network-mvp", "--world=earth", "--server-address=127.0.0.1", f"--server-port={udp}",
            f"--instance-id={slot}", f"--node-id={slot}-{role}", "--shutdown-after-ms=300000",
            "--network-build-id=" + PROFILE["network_build_id"], "--network-git-commit=" + HEAD]
    if server:
        engine += ["--headless"]
        args += ["--role=dedicated-server", "--product-seam", f"--persistence-root={folder/'world'}"]
    else:
        ports[role] = port(socket.SOCK_STREAM)
        engine += ["--windowed", "--resolution", "960x600", "--rendering-driver", "opengl3"]
        args += ["--role=game-client", "--player-identity="+role, "--connect-timeout-ms=120000",
                 "--automation-control", f"--automation-control-token={token}",
                 f"--automation-control-port={ports[role]}", f"--automation-control-output-dir={folder}"]
    startup = subprocess.STARTUPINFO()
    startup.dwFlags |= subprocess.STARTF_USESHOWWINDOW
    startup.wShowWindow = subprocess.SW_HIDE
    with (folder/"runtime.log").open("wb") as log:
        processes[role] = subprocess.Popen(engine+["--"]+args, cwd=ROOT, env=env,
                                stdout=log, stderr=subprocess.STDOUT, startupinfo=startup)


def call(role, method, **params):
    reply = request(ports[role], token, method, params, 8)
    if not reply.get("ok"):
        raise RuntimeError((role, method, reply.get("error_code")))
    return reply["result"]


def command(role, line):
    return call(role,"command.execute",line=line)["result"]


def wait_for(fn, label, limit=12):
    until = time.monotonic()+limit
    last = ""
    while time.monotonic() < until:
        for role, proc in processes.items():
            if proc.poll() is not None:
                raise RuntimeError(f"{role} exited {proc.returncode}")
        try:
            if fn():
                print(label, flush=True)
                return
        except (OSError, KeyError, RuntimeError) as err:
            last = str(err)
        time.sleep(0.18)
    raise RuntimeError((label,last,events[-1:]))


def player(role):
    return call(role,"state.get",kind="automation")["automation"]["local_player"]


def sample():
    local = command("a","character.pose")["details"]["engine"]
    remote = command("b","character.remote.status")["details"]["remote_players"]["a"]["engine"]
    events.append(dict(local=local,remote=remote))
    return local,remote


def capture(role, name):
    call(role,"screenshot.capture",filename=name+".png")


def connect():
    start("server")
    wait_for(lambda: '"node_ready"' in (out/"server/runtime.log").read_text(errors="replace"), "server ready", 90)
    for role in "ab":
        start(role)
        wait_for(lambda: player(role).get("connected"), role+" joined", 100)
    wait_for(lambda: all(p["body"] for p in sample()),"both avatars")


def run():
    connect()
    a, b = [player(r)["position"] for r in "ab"]
    print(a,b,flush=True)
    if math.hypot(b["x"]-a["x"], b["z"]-a["z"]) < 2:
        call("b","movement.set", move_x=0.65, ttl_ms=900, look_yaw=0)
        time.sleep(1.6)
        b=player("b")["position"]
    if b["x"] - a["x"] > 9:
        call("b","movement.set", move_x=-0.78, ttl_ms=1350, look_yaw=0)
        time.sleep(2)
        b=player("b")["position"]
        print("observer",b,flush=True)
    yaw = math.atan2(a["x"]-b["x"], a["z"]-b["z"])
    call("b","movement.set",look_yaw=yaw+math.pi,look_pitch=-0.24,ttl_ms=9000)
    call("a","movement.set",look_yaw=yaw,look_pitch=-0.40,ttl_ms=9000)
    call("a","movement.set",look_yaw=0,look_pitch=-0.7,ttl_ms=2000)
    time.sleep(0.6)
    command("a","character.pose draw")
    wait_for(lambda: all(p["body"]["held"] and not p["body"]["light"] for p in sample()),"draw")
    call("a","movement.set",look_yaw=yaw,look_pitch=-0.40,ttl_ms=9000)
    command("a","player.flashlight.toggle")
    wait_for(lambda: command("a", "character.grip")["details"]["items"]["item/grip/lamp/1"]["lit"]
             and all(p["body"]["light"] for p in sample()), "light on")
    time.sleep(0.6)
    capture("a","lamp")
    capture("b","observer")
    command("a","character.pose crouch")
    command("a","character.pose right")
    wait_for(lambda: all(p["semantic"]=="crouch_idle" and p["body"]["lean"]>0.9 and
                         p["body"]["crouch"]>0.98 and abs(p["body"]["pitch"]+0.4)<0.05 and
                         p["body"]["grip_distance_m"]<0.13 for p in sample()),"crouch, tilt, grip")
    def beams_aligned():
        local, remote = sample()
        return math.dist(local["body"]["beam_direction"], remote["body"]["beam_direction"]) < 0.025
    wait_for(beams_aligned, "matching beam direction")
    capture("a","crouch")
    capture("b","crouch")
    command("a","character.camera.toggle")
    time.sleep(0.35)
    capture("a","third")
    assert all(p["body"]["light"] for p in sample())
    command("a","character.camera.toggle")
    command("a","character.pose right")
    call("a","movement.set",look_yaw=yaw,move_x=0.2,look_pitch=-0.8,ttl_ms=1200)
    wait_for(lambda: all(p["semantic"]=="crouch_walk" for p in sample()),"low walk")
    command("a","character.pose crouch")
    call("a","movement.set",look_yaw=yaw,jump=True,look_pitch=-1.25,ttl_ms=6500)
    wait_for(lambda: all(p["semantic"]=="jump" and p["body"]["light"] for p in sample()),"jump")
    time.sleep(0.35)
    wait_for(beams_aligned, "matching beam in flight")
    capture("a","jump")
    capture("b","jump")
    wait_for(lambda: all(p["semantic"]=="idle" for p in sample()),"land")
    command("a","player.flashlight.toggle")
    wait_for(lambda: all(not p["body"]["light"] and p["body"]["held"] for p in sample()),"light off")
    command("a","character.pose draw")
    wait_for(lambda: all(not p["body"]["held"] for p in sample()),"drop")


def execute(scenario):
    passed = False
    try:
        scenario()
        for role in processes:
            runtime = (out/role/"runtime.log").read_text(encoding="utf-8",errors="replace")
            if "SCRIPT ERROR:" in runtime or "ERROR:" in runtime:
                raise RuntimeError(f"{role}: Godot reported errors")
        passed = True
    finally:
        for proc in reversed(list(processes.values())):
            if proc.poll() is None:
                proc.terminate()
            proc.wait(timeout=10)
        (out/"trial.json").write_text(json.dumps(dict(head=HEAD,passed=passed,udp=udp,events=events,
                  pids={r:p.pid for r,p in processes.items()}), indent=2))


if __name__=="__main__":
    execute(run)
