"""Godot Double bridge validation. Use a clean linked worktree."""
from contextlib import ExitStack
import hashlib
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[3]
OUT = ROOT / "artifacts/bridge"
GODOT = Path(os.environ["GODOT_BIN"])
ENV = dict(os.environ, BREAKPOINT_RUNTIME_DISABLED="1")
SUITES = ("statics", "lifecycle", "dynamics", "reduction", "scale", "world", "burst", "scene")
BASE = "3b634cea35d5ed2ddf3a80952e9bcd0b1916d901"


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT, text=True).strip()


def command(name, suite, *args):
    return [GODOT, "--headless", "--path", ROOT, "--log-file", OUT / (name + ".log"),
            "--script", f"res://tests/research/fabric_bridge/{suite}.gd", "--", *args]


def inspect_log(name, marker):
    data = (OUT / (name + ".out")).read_text(encoding="utf-8", errors="replace")
    if marker not in data or any(flag in data for flag in ("ERROR:", "SCRIPT ERROR", "FATAL:")):
        raise RuntimeError(f"{name} failed: {data[-1400:]}")
    print(name, marker, flush=True)
    return data


def network(restart):
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = str(sock.getsockname()[1])
    mode = "restart" if restart else "fresh"
    jobs = {}
    with ExitStack() as stack:
        for slot in (2, 0, 1):
            name = f"{mode}-{slot}"
            outfile = OUT / (name + ".out")
            sink = stack.enter_context(outfile.open("wb"))
            job = subprocess.Popen(command(name, "network", str(slot), port, mode),
                                   cwd=ROOT, env=ENV, stdout=sink, stderr=subprocess.STDOUT)
            jobs[name] = job
            stack.callback(lambda p=job: p.poll() is None and p.kill())
            if slot == 2 or slot == 0:
                marker = b"LISTENING" if slot == 2 else b"JOINED"
                timeout = time.monotonic() + 15
                while marker not in outfile.read_bytes():
                    if job.poll() is not None or time.monotonic() > timeout:
                        raise RuntimeError(outfile.read_text(errors="replace")[-1200:])
                    time.sleep(0.02)
        outputs = []
        for name, proc in jobs.items():
            code = proc.wait(40)
            outputs.append(inspect_log(name, "TRUSS_NET_PASS"))
            if code:
                raise RuntimeError(name)
    digest = outputs[0].split("FINAL ")[1].split()[0]
    if not all("OBSERVED " + digest in text for text in outputs[1:]):
        raise ValueError("two-client mismatch")
    return digest, outputs[1:]


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    if "--network-only" not in sys.argv:
        subprocess.run(["git", "merge-base", "--is-ancestor", BASE, "HEAD"], cwd=ROOT, check=True)
        subprocess.run([sys.executable, "tests/research/fabric_two_ties/run.py",
                        "--godot", GODOT], cwd=ROOT, env=ENV, check=True, timeout=720)
        for suite in SUITES:
            with (OUT / (suite + ".out")).open("wb") as sink:
                result = subprocess.run(command(suite, suite), cwd=ROOT, env=ENV, stdout=sink,
                                        stderr=subprocess.STDOUT, timeout=240)
            marker = "STATIC" if suite == "statics" else suite.upper()
            inspect_log(suite, f"TRUSS_{marker}_PASS")
            result.check_returncode()
    damaged, _ = network(False)
    repaired, clients = network(True)
    if repaired == damaged or not all("RESTORED " + damaged in log for log in clients):
        raise RuntimeError("unexpected recovery")
    if "--network-only" not in sys.argv:
        manifest = {"head": git("rev-parse", "HEAD"), "tree": git("rev-parse", "HEAD^{tree}"),
                    "base": BASE, "godot_sha256": hashlib.sha256(GODOT.read_bytes()).hexdigest(),
                    "damaged": damaged, "repaired": repaired, "suites": list(SUITES),
                    "two_ties": json.loads((ROOT / "artifacts/ties/manifest.json").read_bytes()),
                    "measurements": {key: json.loads((OUT / (key + ".json")).read_bytes())
                                     for key in ("timing", "scale", "burst")}}
        (OUT / "validation.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print("TRUSS_NETWORK_PASS", flush=True)


if __name__ == "__main__":
    main()
