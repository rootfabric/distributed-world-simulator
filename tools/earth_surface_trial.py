"""Exercise the actual operator, spectator, snapshot and HUD on both clients."""
import math
import time

from live2.live2_automation_client import request


def exercise_surface(game, command, call, capture, trace):
    def info(role):
        return command(role, "surface")["details"]

    def select(line, key):
        time.sleep(.95)
        if line == "F4":
            for pressed in (True, False):
                call("a", "input.key", key="F4", pressed=pressed)
        else:
            assert command("a", line)["success"]
        game.wait(lambda: all(info(r)["key"] == key for r in "ab"), "both " + key)
        trace.append(dict(profile=key, clients=[info(r) for r in "ab"]))

    assert info("a")["method"] == "Площадка"
    for role, line, code in (("b","surface next","SURFACE_DENIED"),
                             ("a","surface -5","SURFACE_USAGE")):
        result = request(game.ports[role], game.token, "command.execute", {"line":line}, 10)
        assert not result["ok"] and result["error_code"] == code, result
    for role in "ab":
        command(role, "earth.spectator earth 46.560 7.910 420")
    game.wait(lambda: all(info(r)["method"] != "Площадка" for r in "ab"), "detached")
    select("surface 0 base", "base 0")
    baseline = info("a")
    capture("a", "base")
    select("surface 829 rock", "rock 829")
    rock = info("a")
    capture("a", "rock")
    select("surface 829 drain", "drain 829")
    initial = info("a")
    time.sleep(1)
    capture("a", "drain")
    select("F4", "drain 830")
    alternate = info("a")
    time.sleep(1)
    capture("a", "alternate")
    select("surface 829 drain", "drain 829")
    assert math.isclose(initial["height"], info("a")["height"], abs_tol=.001)
    assert math.isclose(initial["height"], info("b")["height"], abs_tol=.001)
    assert abs(alternate["height"] - initial["height"]) > .01
    assert abs(rock["height"] - baseline["height"]) > .01
    for name, coords in (("plain","48.86 2.35 140"), ("hills","43.81 134.14 360"),
                         ("alps","46.58 7.91 130"), ("approach","46.58 7.91 1500")):
        command("a","earth.spectator earth " + coords)
        time.sleep(.8)
        capture("a", name)
        trace.append(dict(site=name, info=info("a")))
    for log in list(game.folder.glob("*/runtime.log")) + list((game.folder/"spatial").glob("*.log")):
        assert "ERROR:" not in log.read_text(encoding="utf-8", errors="replace"), log
    print("EARTH_SURFACE PASS", flush=True)
