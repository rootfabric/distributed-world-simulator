"""Compare the same audited Builder crossing with the observer on and off."""

import copy
import json
import os
from pathlib import Path
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT))
from tools.live2.world_probe import query, valid_fabric

OUT = ROOT / "artifacts" / "fabric"
KINDS = {"wall", "floor", "roof", "door", "window"}


def require(ok, detail):
    if not ok:
        raise RuntimeError(detail)


def exercise(enabled):
    mode = "on" if enabled else "off"
    name = f"FABRIC-{os.getpid()}-{mode}"
    output = OUT / (mode + ".out")
    worlds = []
    with output.open("wb") as stream, subprocess.Popen(
        [sys.executable, "-u", "RUN_SIGNAL.py", "--headless", "--builder", "--name", name],
        cwd=ROOT, env=dict(os.environ, DWS_FABRIC_SHADOW=str(int(enabled)),
                           BREAKPOINT_RUNTIME_DISABLED="1"),
        stdout=stream, stderr=subprocess.STDOUT,
    ) as job:
        while job.poll() is None:
            for info, role, packet, _ in query(ROOT / "artifacts", timeout=0.1):
                if info["name"] == name and role == "gateway":
                    worlds.append(packet["world"])
            time.sleep(0.05)

    log = output.read_text(encoding="utf8", errors="replace")
    require(job.returncode == 0 and "SIGNAL_PASS" in log, log[-1400:])
    folder = Path(log.splitlines()[0])
    audit = json.loads((folder / "summary.json").read_text(encoding="utf8"))
    require(worlds, "no gateway samples")
    generation = 0
    ready = {}
    for w in worlds:
        f = w.get("fabric")
        require(valid_fabric(w), f)
        if not enabled:
            require(f == {"status": "off"}, f)
            continue
        require(f["status"] in ("pending", "ready"), f)
        require(generation <= f["generation"] <= 9, f)
        generation = f["generation"]
        if f["status"] == "ready":
            require(ready.setdefault(generation, f) == f, "unstable result")
    if enabled:
        require(9 in ready and len(ready[9]["parts"]) == 7, sorted(ready))
        require(abs(ready[9]["mass_kg"] - 278.12864) < 1e-6, ready[9])
        for key, value in (("kg", float("nan")), ("id", 999), ("links", [86]),
                           ("load_n", -1), ("settlement_m", 0.01)):
            bad = copy.deepcopy(worlds[-1])
            bad["fabric"]["parts"][0][key] = value
            require(not valid_fabric(bad), key)
    registry = sorted([o[0], o[1], o[4], o[5]] for o in worlds[-1]["objects"] if o[1] in KINDS)
    require(len(registry) == 7, registry)
    print(mode, len(worlds), sorted(ready), audit["client_gap_ms"], flush=True)
    return dict(audit=audit, registry=registry, samples=len(worlds),
                generations=sorted(ready), final=worlds[-1]["fabric"])


if __name__ == "__main__":
    OUT.mkdir(exist_ok=True, parents=True)
    on, off = exercise(True), exercise(False)
    require(on["registry"] == off["registry"], "placement mismatch")
    require(on["audit"]["head"] == off["audit"]["head"], "source changed")
    (OUT / "comparison.json").write_text(
        json.dumps(dict(on=on, off=off), indent=2) + "\n", encoding="utf8"
    )
    print("FABRIC_BUILDER_PASS")
