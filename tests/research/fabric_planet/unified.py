"""Re-run the integrated FABRIC labs from a clean, imported Godot Double checkout."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[3]
OUT = ROOT / "artifacts/unified"
GODOT = os.environ.get("GODOT_BIN", r"C:\Godot\godot\bin\godot.windows.editor.double.x86_64.console.exe")
MODEL = {
    "shadow": "FABRIC_SHADOW ", "depot_test": "DEPOT_TEST ",
    "workshop_test": "WORKSHOP checks=", "chest_test": "CHEST checks=",
    "menu_test": "MENU checks=", "toolbox_test": "TOOLBOX checks=",
    "room_test": "ROOM_TEST ", "brick_test": "BRICK_TEST_PASS ",
    "house_test": "HOUSE_TEST ", "collapse_test": "COLLAPSE_PASS",
    "mono_test": "MONO_TEST ", "m8_test": "M8_TEST ", "m9_test": "M9_TEST ",
    "highrise_test": "HIGHRISE_TEST ", "crash_test": "CRASH_TEST ",
    "crash_flex_test": "FLEX_TEST ", "crash_material_test": "MATERIAL_TEST ",
    "crash_layers_test": "LAYERS_TEST failed=false",
    "crash_payload_test": "PAYLOAD_TEST failed=false",
}
MODES = ("depot", "workshop", "chest", "menu", "toolbox", "room", "bricks",
         "house", "barrage", "settlement")


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT, text=True).strip()


def cases(prefix=""):
    yield "bridge", [sys.executable, "tests/research/fabric_bridge/run.py"], "TRUSS_NETWORK_PASS"
    for name, marker in [("undercut", "TRUSS_UNDERCUT_PASS"), *MODEL.items()]:
        folder = "fabric_bridge" if name == "undercut" else "fabric_planet"
        script = f"res://tests/research/{folder}/{name}.gd"
        yield name, [GODOT, "--headless", "--fixed-fps", "60", "--path", ".",
                     "--quit-after", "50000", "--log-file", str(OUT / (prefix + name + ".log")),
                     "--script", script], marker
    yield "builder", [sys.executable, "tests/research/fabric_planet/check.py"], "FABRIC_BUILDER_PASS"
    for mode in MODES:
        yield mode, [sys.executable, "RUN_SIGNAL.py", "--headless", "--" + mode], "SIGNAL_PASS"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--only", nargs="+", choices=[name for name, *_ in cases()])
    args = parser.parse_args()
    env = dict(os.environ, GODOT_BIN=GODOT, BREAKPOINT_RUNTIME_DISABLED="1", PYTHONUTF8="1")
    OUT.mkdir(parents=True, exist_ok=True)
    if git("status", "--porcelain", "-uno"):
        sys.exit("Commit tracked changes before running the checkpoint.")
    head = git("rev-parse", "HEAD")
    for sha in json.loads((Path(__file__).with_name("unified_sources.json")).read_text("utf8")).values():
        subprocess.run(["git", "merge-base", "--is-ancestor", sha, head], cwd=ROOT, check=True)
    report = {"head": head, "tree": git("rev-parse", "HEAD^{tree}"),
              "engine": subprocess.check_output([GODOT, "--version"], env=env, text=True).strip(),
              "cases": {}}
    target = OUT / ("focused.json" if args.only else "report.json")
    prefix = "focused-" if args.only else ""
    for name, cmd, marker in cases(prefix):
        if args.only and name not in args.only:
            continue
        start = time.monotonic()
        print("RUN", name, flush=True)
        log = OUT / (prefix + name + ".txt")
        with log.open("wb") as stream:
            job = subprocess.run(cmd, cwd=ROOT, env=env, stdout=stream, stderr=subprocess.STDOUT,
                                 timeout=1200 if name == "bridge" else 300)
        raw = log.read_bytes()
        text = raw.decode("utf8", errors="replace")
        ok = job.returncode == 0 and marker in text and not any(
            flag in text for flag in ("SCRIPT ERROR", "ERROR:", "FATAL:", "Traceback (most recent call last)"))
        result = next((line[:180] for line in text.splitlines() if marker in line), "")
        report["cases"][name] = dict(ok=ok, exit=job.returncode, marker=result,
                                     seconds=round(time.monotonic()-start, 2),
                                     sha256=hashlib.sha256(raw).hexdigest())
        print("PASS" if ok else "FAIL", name, result[:70] if ok else text[-400:], flush=True)
        target.write_text(json.dumps(report, ensure_ascii=False, indent=2)+"\n", encoding="utf8")
    if git("rev-parse", "HEAD") != head or git("status", "--porcelain", "-uno"):
        sys.exit("Tracked checkout changed during the suite.")
    if not all(item["ok"] for item in report["cases"].values()):
        sys.exit(1)
    print("FABRIC_UNIFIED_PASS", len(report["cases"]))


if __name__ == "__main__":
    main()
