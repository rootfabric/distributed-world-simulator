"""Local industry experiment. All public listeners are loopback only."""
import argparse
import json
import os
import secrets
import socket
import subprocess
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from RUN_PLANET_DUO import ROOT, ENGINE

SCRIPT = "res://scripts/runtime/networked_gameplay/planet_duo/industry/"
VERSION = "4.7.1.stable.double.custom_build.a13da4feb"


def dashboard(out, port):
    class Status(BaseHTTPRequestHandler):
        latest = b"{}"

        def log_message(self, *args):
            pass

        def do_GET(self):
            if self.path == "/":
                content = (ROOT / "tools/live2/dashboard/industry.html").read_bytes()
                mime = "text/html"
            elif self.path == "/state":
                try:
                    data = (out / "world.json").read_bytes()
                    json.loads(data)
                    Status.latest = data
                except (OSError, ValueError):
                    pass
                content = Status.latest
                mime = "application/json"
            else:
                return self.send_error(404)
            self.send_response(200)
            self.send_header("Content-Type", mime + "; charset=utf-8")
            self.send_header("Content-Length", str(len(content)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(content)

    server = ThreadingHTTPServer(("127.0.0.1", port), Status)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    print(f"http://127.0.0.1:{server.server_port}/", flush=True)
    return server


def run(args):
    if subprocess.check_output([ENGINE, "--version"], text=True).strip() != VERSION:
        raise RuntimeError("Godot Double 4.7.1 a13da4feb required")
    out = ROOT / "artifacts" / f"industry-{time.time_ns()}"
    out.mkdir()
    print(out, flush=True)
    meta = dict(head=subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip(),
                dirty=bool(subprocess.check_output(["git", "status", "--porcelain"], cwd=ROOT)),
                engine=VERSION, options=vars(args))
    (out / "run.json").write_text(json.dumps(meta, indent=2))
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.bind(("127.0.0.1", 0))
        port = str(sock.getsockname()[1])
    env = dict(os.environ, DWS_DUO_KEY=secrets.token_hex(24), DWS_DUO_OUT=out.as_posix(),
               DWS_DUO_INDEPENDENT="0", DWS_DUO_REGIONS="6", DWS_DUO_WORLD="0",
               DWS_DUO_BOTS="100" if args.load else "", DWS_PLAYER_RANGE_M="32",
               DWS_INDUSTRY_ONE=str(int(args.one)), DWS_INDUSTRY_CAPTURE=str(int(args.graphics and not args.live)), BREAKPOINT_RUNTIME_DISABLED="1")
    env.pop("DWS_CLUSTER_DIR", None)
    jobs = {}
    server = dashboard(out, args.port)
    restarted = set()

    offsets = {}

    def read(role):
        # Bound the cost of supervising long interactive sessions. The audit
        # still reads each complete file in finite runs.
        with (out / f"{role}.log").open("rb") as stream:
            stream.seek(offsets.get(role, 0))
            data = stream.read()
            if args.live:
                offsets[role] = max(0, stream.tell()-128)
        return data.decode("utf8", errors="replace")

    def start(role, extra=()):
        player = role in ("P1", "P2")
        display = ["--headless"]
        if player and args.graphics:
            display = ["--rendering-driver", "opengl3", "--resolution", "800x520",
                       "--position", "15,90" if role == "P1" else "835,90"]
        script = "game.gd"
        if args.load:
            script = "bots.gd" if extra else "load.gd"
        cmd = [ENGINE, *display, "--path", ROOT, "--script", SCRIPT+script, "--", role, port, *map(str, extra)]
        if not args.manual and player:
            cmd.append("auto")
        if not args.live:
            cmd.append("capture")
        child_env = dict(env, DWS_INDUSTRY_FAULT="" if role in restarted else args.fault)
        with (out / f"{role}.log").open("ab") as log:
            jobs[role] = subprocess.Popen(cmd, cwd=ROOT, env=child_env, stdout=log, stderr=subprocess.STDOUT,
                                          creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
        (out / "pids.json").write_text(json.dumps({k: v.pid for k, v in jobs.items()}))

    try:
        if args.load:
            from tools.live2.industry_load import populate
            populate(out)
        start("gateway")
        limit = time.monotonic() + 20
        while "LISTEN " not in read("gateway"):
            if jobs["gateway"].poll() is not None or time.monotonic() >= limit:
                raise RuntimeError(read("gateway")[-1200:])
            time.sleep(.03)
        for name in "ABCDEF":
            start(name)
        if args.load:
            for i in range(0, 100, 10):
                start(f"bots{i}", (i, i+10))
        else:
            for name in ("P1","P2"):
                start(name)
        limit = time.monotonic()+110
        print("STARTED", flush=True)
        while not (out / "stop").exists():
            time.sleep(.12)
            logs = {k: read(k) for k in jobs}
            for name, proc in list(jobs.items()):
                code = proc.poll()
                if code == 77 and name in "EF" and name not in restarted:
                    restarted.add(name)
                    time.sleep(.24)
                    start(name)
                    continue
                if code == 0 and args.live and name in ("P1","P2"):
                    return
                if code is not None or "ERROR:" in logs[name] or "DUO_FAIL" in logs[name]:
                    raise RuntimeError(name + " " + logs[name][-1300:])
            if args.live:
                continue
            if time.monotonic() > limit:
                raise TimeoutError(out)
            if args.load:
                if sum(log.count("BOT_COMPLETE ") for log in logs.values()) < 100:
                    continue
                from tools.live2.industry_load import audit
            else:
                if not all("TOUR_COMPLETE " in logs[p] for p in ("P1","P2")):
                    continue
                from tools.live2.industry_audit import audit
            result = audit(logs, out, args)
            (out / "summary.json").write_text(json.dumps(dict(**meta, **result), indent=2))
            print("INDUSTRY_PASS", json.dumps(result), flush=True)
            return
    finally:
        for proc in jobs.values():
            if proc.poll() is None:
                proc.terminate()
        for proc in jobs.values():
            proc.wait(timeout=10)
        server.shutdown()
        server.server_close()


if __name__ == "__main__":
    cli = argparse.ArgumentParser()
    cli.add_argument("--graphics", action="store_true")
    cli.add_argument("--manual", action="store_true")
    cli.add_argument("--live", action="store_true", help="continue until a client closes or the run receives a stop file")
    cli.add_argument("--load", action="store_true")
    cli.add_argument("--one", action="store_true", help="keep all industrial domains on A")
    cli.add_argument("--port", default=0, type=int)
    cli.add_argument("--fault", choices=("prepare", "active", "collect", "slow"), default="")
    args = cli.parse_args()
    if args.manual and not (args.live and args.graphics):
        cli.error("--manual requires --graphics --live")
    if (args.one and args.fault) or (args.load and (args.one or args.fault or args.graphics or args.live)):
        cli.error("incompatible scenarios")
    run(args)
