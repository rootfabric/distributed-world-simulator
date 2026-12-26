"""Install and remove a passenger seat and cross both live M3 regions in one car."""

import json
import math
import os
import re
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[3] / "tools"))
from earth_mvp import Session, GODOT, preflight
from live2.live2_automation_client import request


def check_ground(game, trace, car, cmd, walk, look, click, capture, tap, key):
    """Cut under both front wheels, reverse out and drive through the cuts."""
    x, z = car()["shown"]["x"], car()["shown"]["z"]
    walk("a", x - 2.05, 0)
    walk("a", x - 2.05, z + 2.55)
    for rev, side in enumerate((-1, 1), 1):
        walk("a", x + side * 1.9, z + 2.55)
        walk("a", x + side * 0.88, z + 2.55)
        look("a", 0, -0.66)
        click()
        game.wait(lambda: all(cmd("earth.dig", r)["revision"] == rev for r in "ab"),
                  "replicated shovel cut")
    game.wait(lambda: all(car(r)["shown"]["pitch"] < -0.2 for r in "ab"), "nose down")
    walk("a", x + 4.4, z)
    look("a", math.pi / 2, -0.35)
    capture("a", "buggy-pit")
    parked = {r: car(r) for r in "ab"}
    trace.append(dict(parked=parked))
    for row in parked.values():
        assert row["shown"]["lift"] < -0.2
        for field in ("lift", "pitch", "bank"):
            assert abs(row["shown"][field] - parked["a"]["server"][field]) < 0.002
    walk("a", x + 1.85, z)
    tap("E")
    game.wait(lambda: car()["driver"] == "a", "driver")
    for button, direction in (("S", -1), ("W", 1)):
        samples = []
        key("a", button, True)
        try:
            deadline = time.monotonic() + 10
            while time.monotonic() < deadline:
                row = car("b")
                samples.append([row["shown"], row["server"]])
                if (row["server"]["z"] - z) * direction > 3:
                    break
                time.sleep(0.04)
            else:
                raise AssertionError(row["server"])
        finally:
            key("a", button, False)
            key("a", "SPACE", True)
            try:
                game.wait(lambda: abs(car()["server"]["s"]) < 0.01, "stop")
            finally:
                key("a", "SPACE", False)
        trace.append(dict(button=button, samples=samples))
        if button == "W":
            for index in (0, 1):
                assert min(pair[index]["lift"] for pair in samples) < -0.01
        game.wait(lambda: all(abs(car(r)["shown"]["lift"]) < 0.001 for r in "ab"),
                  "level again")
    print("KART GROUND PASS")


def run(game):
    trace = []
    identities = {}

    def call(role, method, **params):
        # A newly joined client may still be loading the station and both terrains.
        timeout = 45 if role not in identities and method == "state.get" else 10
        reply = request(game.ports[role], game.token, method, params, timeout)
        if not reply.get("ok"):
            raise RuntimeError((role, method, reply.get("error_code")))
        return reply["result"]

    def command(role, line):
        return call(role, "command.execute", line=line)["result"]

    def status(role):
        state = call(role, "state.get", kind="automation")["automation"]
        row = state["local_player"]
        if role in identities:
            assert row["connected"] and identities[role] == identity(row), (role, row)
        return state

    def identity(row):
        return [
            row[k]
            for k in ("player_entity_id", "transport_session_id", "ownership_epoch")
        ]

    def pos(role):
        return status(role)["local_player"]["position"]

    def capture(role, name):
        call(role, "screenshot.capture", filename=name + ".png")

    def look(role, yaw, pitch=-0.35):
        call(role, "movement.set", look_yaw=yaw, look_pitch=pitch, ttl_ms=5500)
        time.sleep(0.5)

    def walk(role, x, z):
        for _ in range(8):
            here = pos(role)
            dx, dz = x - here["x"], z - here["z"]
            if math.hypot(dx, dz) < 0.23:
                return
            seconds = max(0.28, math.hypot(dx, dz) / 10)
            call(
                role,
                "movement.set",
                move_x=dx / seconds / 12,
                move_z=-dz / seconds / 12,
                sprint=True,
                ttl_ms=round(seconds * 1000),
                look_yaw=0,
                look_pitch=-0.14,
            )
            time.sleep(seconds + 0.55)
        raise AssertionError((role, pos(role), x, z))

    def checkpoint(stage, regions):
        game.wait(
            lambda: all(
                status(r)["region_id"] == "region/user1/" + reg
                for r, reg in zip("ab", regions)
            ),
            stage,
        )
        states = {r: status(r) for r in "ab"}
        trace.append(dict(stage=stage, states=states))
        for r in "ab":
            capture(r, stage)
        print(
            [
                (s["region_id"], s["seam_crossings"], s["local_player"]["position"])
                for s in states.values()
            ],
            flush=True,
        )

    passed = False
    try:
        for role in "ab":
            game.start(role)
            game.wait(
                lambda: status(role)["local_player"].get("connected"),
                role + " joined",
                205,
            )
            identities[role] = identity(status(role)["local_player"])

        game.wait(
            lambda: all((game.folder / r / "range-ready").exists() for r in "ab"),
            "warmup",
            110,
        )

        def cmd(line, r="a"):
            res = command(r, line)
            assert res["success"], res
            return res.get("details", {})

        def car(r="a"):
            return cmd("earth.kart", r)

        def pack(r="a"):
            return cmd("inventory.pack", r)

        def grid():
            return cmd("earth.grid")

        def key(r, k, pressed):
            call(r, "input.key", key=k, pressed=pressed)

        def tap(k, r="a"):
            key(r, k, True)
            key(r, k, False)
            time.sleep(0.35)

        def click():
            for d in (True, False):
                call(
                    "a", "input.pointer_button", x=500, y=360, button="left", pressed=d
                )
            time.sleep(0.7)

        def aim(x, y, z):
            dx, dz = pos("a")["x"] - x, pos("a")["z"] - z
            pitch = math.atan2(y - 1.75, math.hypot(dx, dz))
            for _ in range(3):
                look("a", math.atan2(dx, dz), pitch)
                eye = cmd("earth.spectator")["camera"]
                pitch = math.atan2(y - eye[1], math.hypot(eye[0] - x, eye[2] - z))

        def equip(item, slot):
            cmd("inventory.toggle")
            game.wait(lambda: pack()["visible"], "bag")
            idx = pack()["player"].index(item) + 1
            cmd(f"inventory.pack move player {idx} hotbar {slot}")
            game.wait(lambda: pack()["hotbar"][slot - 1] == item, "bar " + item)
            cmd("inventory.toggle")
            game.wait(lambda: not pack()["visible"], "closed")

        seat = "item/player/a/passenger-seat"
        wrench = "item/player/a/wrench"
        game.wait(lambda: all(car(r)["serial"] for r in "ab"), "replicated vehicle")
        x, z = car()["shown"]["x"], car()["shown"]["z"]
        if "--ground" in sys.argv:
            check_ground(game, trace, car, cmd, walk, look, click, capture, tap, key)
            for log in game.folder.glob("*/runtime.log"):
                assert "ERROR:" not in log.read_text(errors="replace"), log
            passed = True
            return
        walk("a", x + 1.65, z)
        equip(wrench, 5)
        if "--modules" in sys.argv:
            from earth_modules_trial import exercise
            exercise(game, car, pack, grid, equip, tap, click, aim, call, trace)
            for log in game.folder.glob("*/runtime.log"):
                assert "ERROR:" not in log.read_text(errors="replace"), log
            passed = True
            return
        equip(seat, 6)
        tap("6")
        aim(x, 0.8, z - 1)
        assert grid()["visible"] and grid()["placement"]["turn"] == 2, grid()
        capture("a", "preview")

        assert grid()["placement"]["turn"] == 2, grid()
        click()
        game.wait(
            lambda: all(car(r)["sockets"] == ["p1"] for r in "ab"), "seat mounted"
        )
        tap("5")
        aim(x, 1.15, z - 1)
        print(grid())
        assert grid()["slot"] == "p1"
        capture("a", "wrench")
        click()
        game.wait(
            lambda: seat in pack()["player"] and not car()["sockets"], "seat returned"
        )
        equip(seat, 6)
        tap("6")
        aim(x, 0.8, z - 1)
        print(grid())
        for _ in range((2 - grid()["placement"]["turn"]) % 4):
            tap("R")
        click()
        game.wait(lambda: all(car(r)["sockets"] == ["p3"] for r in "ab"), "remounted")
        bars = {r: pack(r)["hotbar"] for r in "ab"}
        for r in "ab":
            tap("1", r)
            assert bars[r][0] == f"item/player/{r}/shovel"
        # The camera still targets the passenger seat just mounted.
        aim(x, 0.8, z + 0.6)
        tap("E")
        game.wait(lambda: all(car(r)["driver"] == "a" for r in "ab"), "driver")

        # Jump onto the chassis without taking the spare seat.
        walk("b", x + 1.6, z + 0.87)
        call("b", "movement.set", jump=True, move_x=-0.22,
             look_yaw=0, look_pitch=-0.4, ttl_ms=660)
        game.wait(lambda: all("b" in car(r)["deck"] for r in "ab"), "standing")
        time.sleep(0.6)
        anchor = car("b")["deck"]["b"]
        standing = []
        key("a", "W", True)
        try:
            for _ in range(60):
                row = car("b")
                assert not row["passenger"] and math.dist(row["deck"]["b"], anchor) < 0.05, row
                standing.append(dict(deck=row["deck"], shown=row["shown"], feet=pos("b")))
                if row["server"]["z"] > z + 4:
                    break
                time.sleep(0.08)
            else:
                raise AssertionError("vehicle did not move")
        finally:
            key("a", "W", False)
            key("a", "SPACE", True)
            try:
                game.wait(lambda: abs(car()["shown"]["s"]) < 0.01, "braked")
            finally:
                key("a", "SPACE", False)
        time.sleep(0.8)
        trace.append(dict(standing=standing))
        assert math.dist(car("b")["deck"]["b"], anchor) < 0.05 and pos("b")["y"] > 0.4
        capture("b", "on-deck")
        call("b", "movement.set", jump=True, move_x=1,
             look_yaw=0, look_pitch=-0.4, ttl_ms=500)
        game.wait(lambda: "b" not in car("b")["deck"] and pos("b")["y"] < 0.1, "dismount")
        x, z = car()["shown"]["x"], car()["shown"]["z"]
        walk("b", x + 2.55, z - 1)
        print("near", pos("a"), pos("b"))
        tap("E", "b")
        game.wait(
            lambda: all(
                car(r)["passenger"] == "b" and car(r)["passenger_visible"] for r in "ab"
            ),
            "passenger",
        )
        for r in "ab":
            capture(r, "both-seated")

        def pair():
            return {r: car(r) for r in "ab"}

        def check_seats(rows):
            for r, d in rows.items():
                assert (
                    d["driver"] == "a"
                    and d["passenger"] == "b"
                    and d["riding"] == (r == "b")
                    and d["mine"]
                ), (r, d)
                assert (
                    d["seat_frames"] > 0
                    and 0 <= d["seat_error_m"] <= d["seat_peak_m"] < 0.001
                ), (r, d["seat_error_m"], d["seat_peak_m"])
                assert (
                    d["sockets"] == ["p3"]
                    and d["grid_revision"] == 3
                    and d["rider"]
                    and d["passenger_visible"]
                ), (r, d)

        def drive(k, target, count):
            samples = []
            start = car()
            try:
                key("a", k, True)
                deadline = time.monotonic() + 18
                while time.monotonic() < deadline:
                    rows = pair()
                    check_seats(rows)
                    samples.append(rows)
                    z0 = rows["a"]["shown"]["z"]
                    if len(samples) % 10 == 1:
                        print(
                            "drive",
                            k,
                            round(z0, 3),
                            rows["b"]["region"],
                            rows["a"]["ack"],
                        )
                    if z0 >= target if k == "W" else z0 <= target:
                        break
                    time.sleep(0.08)
                else:
                    raise AssertionError(rows["a"]["server"])
            finally:
                key("a", k, False)
                key("a", "SPACE", True)
                try:
                    game.wait(lambda: abs(car()["shown"]["s"]) < 0.01, "stopped", 10)
                finally:
                    key("a", "SPACE", False)
            game.wait(
                lambda: all(status(r)["seam_crossings"] == count for r in "ab"),
                "both crossed",
            )
            time.sleep(0.8)
            rows = pair()
            check_seats(rows)
            print(
                "after",
                [(r, rows[r]["region"], rows[r]["crossings"], pos(r)) for r in "ab"],
            )
            trace.append(dict(drive=k, samples=samples, stop=rows))
            checkpoint("seam" + str(count), "bb" if count == 1 else "aa")
            assert all(
                d["crossings"] == count and d["epoch"] == start["epoch"]
                for d in rows.values()
            )
            assert abs(rows["a"]["shown"]["z"] - rows["b"]["shown"]["z"]) < 0.02
            assert abs(pos("a")["z"] - pos("b")["z"]) < 0.05
            assert (
                status("a")["item_graph_checksum"]
                == status("b")["item_graph_checksum"]
                != ""
            )

        check_seats(pair())
        tap("TAB", "b")
        game.wait(
            lambda: cmd("earth.grid", "b").get("part") == seat, "passenger terminal"
        )
        tap("TAB", "b")
        game.wait(
            lambda: not cmd("earth.grid", "b")["terminal"], "passenger terminal closed"
        )
        key("b", "W", True)
        time.sleep(0.4)
        key("b", "W", False)
        assert abs(car()["server"]["s"]) < 0.01
        drive("W", 22, 1)
        drive("S", 17, 2)
        tap("E", "b")
        game.wait(
            lambda: all(
                not car(r)["passenger"] and car(r)["driver"] == "a" for r in "ab"
            ),
            "guest exit",
        )
        tap("E")
        game.wait(
            lambda: all(not car(r)["mine"] and not car(r)["driver"] for r in "ab"),
            "driver exit",
        )
        for r in "ab":
            assert pack(r)["hotbar"] == bars[r]

        for folder in ("server", "server-A"):
            log = (game.folder / folder / "runtime.log").read_text(
                encoding="utf8", errors="replace"
            )
            for event in ("retire", "active"):
                rows = re.findall(
                    r"\[regions\] "
                    + event
                    + r" [AB] ([ab]) epoch=([0-9]+) tick=([0-9]+)",
                    log,
                )
                assert (
                    len(rows) == 2
                    and {r[0] for r in rows} == {"a", "b"}
                    and rows[0][1:] == rows[1][1:]
                ), (folder, event, rows)
                trace.append(dict(server=folder, event=event, actors=rows))
        for log in game.folder.glob("*/runtime.log"):
            assert "ERROR:" not in log.read_text(errors="replace"), log
        passed = True
        print("PASSENGER ROUNDTRIP PASS")
    finally:
        (game.folder / "passenger.json").write_text(
            json.dumps(
                dict(head=game.head, passed=passed, identities=identities, trace=trace),
                indent=2,
            )
        )


if __name__ == "__main__":
    os.environ.update(
        DWS_EARTH_SURFACE="drain 20260726",
        DWS_EARTH_MVP="1",
        DWS_DUEL="0",
        DWS_EARTH_KART="1",
        DWS_KART_START="",
    )
    preflight(GODOT)
    game = Session(GODOT, True, True)
    try:
        game.boot()
        run(game)
    finally:
        game.close()
