"""Exercise local camera and motion with two graphical Earth clients and LIVE2."""
import csv
import math
import os
import time

from earth_mvp import GODOT, Session, preflight
from live2.live2_automation_client import request


def exercise(game):
    def call(role, method, **params):
        reply = request(game.ports[role], game.token, method, params, 20)
        if not reply.get("ok"):
            raise RuntimeError((role, method, reply.get("error_code")))
        return reply["result"]

    def connected(role):
        state = call(role, "state.get", kind="automation")["automation"]
        return state["local_player"].get("connected")

    def move(seconds, x=0, z=0, yaw=0):
        call("b", "movement.set", move_x=x, move_z=z, look_yaw=yaw, look_pitch=-.14, ttl_ms=8000)
        time.sleep(seconds)

    for role in "ab":
        game.start(role)
        game.wait(lambda: connected(role), role + " joined", 150)
        game.wait(lambda: (game.folder / role / "range-ready").exists(), role + " ready", 60)
    for yaw in (3.14, 0, 3.14, 0):
        move(.85, yaw=yaw)
    move(2.7, 0, -1)
    move(.6)
    move(3.4, 1)
    move(.8)
    move(3.8, .35)
    move(.7)
    move(3.8, -.35)
    move(.7)
    for i in range(60):
        move(.056, -.65, yaw=.45 * math.sin(i * .20))
    move(1)
    move(3.1, 1)
    move(1)
    if not all(connected(r) for r in "ab"):
        raise RuntimeError("Client disconnected")


def summarize(path):
    with path.open() as stream:
        rows = [{k: float(v) for k, v in row.items()} for row in csv.DictReader(stream)]
    for name, lo, hi in [("turn", 1, 1), ("repeat", 3, 3), ("run_z", 5, 5), ("run_x", 7, 7),
                         ("walk_out", 9, 9), ("walk_back", 11, 11), ("curve", 13, 72), ("return", 74, 74)]:
        times, errors = [], []
        backward = 0
        for prev, row in zip(rows, rows[1:]):
            if not lo <= row["phase"] <= hi:
                continue
            times.append((row["us"] - prev["us"]) / 1000)
            vx, vz = row["vx"], row["vz"]
            if not (vx or vz):
                continue
            dx, dz = row["sx"] - prev["sx"], row["sz"] - prev["sz"]
            backward += dx * vx + dz * vz < -1e-5
            errors.append(math.hypot(dx - vx * row["dt"], dz - vz * row["dt"]) * 1000)
        if not times or (lo >= 5 and not errors):
            raise RuntimeError("Empty leg: " + name)
        p95 = sorted(errors)[math.floor(.95 * (len(errors) - 1))] if errors else 0
        print(f"{name}: frames={len(times)} max_ms={max(times):.2f} "
              f"p95_mm={p95:.2f} backward={backward}")


def main():
    preflight(GODOT)
    os.environ.pop("DWS_EARTH_TEST_START", None)
    os.environ["DWS_EARTH_MVP"] = "1"
    game = Session(GODOT, test=True)
    game.trace_motion = True
    try:
        game.boot()
        exercise(game)
        summarize(game.folder / "b/motion.csv")
        for log in game.folder.glob("*/runtime.log"):
            if "ERROR:" in log.read_text(encoding="utf-8", errors="replace"):
                raise RuntimeError(log)
    finally:
        game.close()


if __name__ == "__main__":
    main()
