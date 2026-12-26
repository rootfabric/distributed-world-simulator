"""Exercise two observed slope regressions through Earth MVP's LIVE2 adapter."""
import math
import time

from live2.live2_automation_client import request


def run(game):
    def call(role, method, **params):
        reply = request(game.ports[role], game.token, method, params, 45)
        assert reply["ok"], (role, method, reply.get("error_code"))
        return reply["result"]

    def cmd(role, line):
        result = call(role, "command.execute", line=line)["result"]
        assert result["success"], (role, line, result)
        return result.get("details", {})

    def player(role):
        return call(role, "state.get", kind="automation")["automation"]["local_player"]

    def pos(role):
        return player(role)["position"]

    def stream(role):
        return cmd(role, "earth.spectator planet")

    sites = {"a": "62.4059835360733 94.714416791238", "b": "45.3070805720715 7.64006277928317"}
    for role in sites:
        game.start(role)
        game.wait(lambda: player(role).get("connected"), role + " joined", 150)
        game.wait(lambda: (game.folder / role / "range-ready").exists(), role + " range", 100)
        assert not cmd(role, "earth.spectator status")["active"]
        p = pos(role)
        print("SPAWN", role, p, flush=True)
        assert math.hypot(p["x"], p["z"]) < 100 and abs(p["y"]) < 1
        call(role, "screenshot.capture", filename="spawn.png")
    # Walk out of the range grove into the former 3–4 km gap.
    cmd("a", "earth.spectator earth 46.64609951335 8.03828210552 120")
    game.wait(lambda: stream("a")["full_ms"] >= 0, "range boundary", 200)
    time.sleep(3)
    print("BOUNDARY", stream("a"), flush=True)
    call("a", "screenshot.capture", filename="boundary.png")
    # Mountain flight from the saved pose, then 310 m east across the page window.
    for lon, height in [(7.98639524957,112), (7.99045353534,415), (7.99045353534,1050)]:
        cmd("a", f"earth.spectator earth 46.64609951335 {lon} {height}")
        time.sleep(1)
        expected = 98 if height < 950 else 0
        def ridge_loaded():
            view = stream("a")
            return (view["wanted"] == view["pages"] == expected
                    and (height != 415 or view["retained_trees"] > 0))
        game.wait(ridge_loaded,
                  f"ridge {height}", 150)
        if height == 415:
            game.wait(lambda: stream("a")["lod_trees"] > 0, "actual distant trees", 90)
        if height == 1050:
            game.wait(lambda: stream("a")["lod_trees"] > 0, "canopy without detail", 90)
        report = stream("a")
        print("RIDGE", height, report, flush=True)
        if height == 415:
            assert 0 < report["trailing"] <= 64 and report["retained_trees"] > 0
        if height == 1050:
            assert report["trailing"] == 0
        call("a", "screenshot.capture", filename=f"ridge-{height}.png")
    for role, site in sites.items():
        cmd(role, "earth.spectator earth " + site + " 4")
        game.wait(lambda: stream(role)["full_ms"] >= 0, role + " forest", 240)
        if role == "b":
            for height in (124, 333, 750, 1050, 4):
                cmd(role, f"earth.spectator earth {site} {height}")
                time.sleep(1)
                def loaded():
                    view = stream(role)
                    if height == 1050:
                        return view["pages"] == view["wanted"] == 0
                    return view["pages"] == view["wanted"] == 98 and view["full_ms"] >= 0
                game.wait(loaded, f"LOD {height}", 90)
                print("LOD", height, stream(role)["pages"], flush=True)
                call(role, "screenshot.capture", filename=f"lod-{height}.png")
        target = stream(role)["camera_site"]
        cmd(role, "tp")
        game.wait(lambda: not cmd(role, "earth.spectator status")["active"] and abs(pos(role)["y"]) < .05,
                  role + " landed", 45)
        time.sleep(2)
        cmd(role, "character.camera.toggle")
        time.sleep(.8)
        p = pos(role)
        state = stream(role)
        print("FEET", role, p, state, flush=True)
        assert math.dist(target[::2], [p["x"], p["z"]]) < .1
        assert abs(state["body_site"][1] - p["y"]) < .05
        call(role, "screenshot.capture", filename="standing.png")
        if role == "a":
            assert state["trunk_boxes"] > 0
        call(role, "movement.set", move_z=-1, look_yaw=0, ttl_ms=800)
        time.sleep(1.5)
        q = pos(role)
        print("WALK", role, q, flush=True)
        assert math.hypot(q["x"]-p["x"], q["z"]-p["z"]) > .25
        assert abs(q["y"]) < .05
        call(role, "screenshot.capture", filename="walking.png")
    cmd("a", "earth.spectator earth 46.64609951335 7.98639524957 415")
    game.wait(lambda: stream("a")["full_ms"] >= 0 and stream("a")["lod_trees"] > 0
              and abs(stream("a")["camera_site"][0]+3963.477748)<.1, "ridge revisit", 150)
    time.sleep(8)
    print("REVISIT", stream("a"), flush=True)
    call("a", "screenshot.capture", filename="revisit.png")
    assert all(player(r)["connected"] for r in sites)
    for log in game.folder.glob("*/runtime.log"):
        text = log.read_text(encoding="utf-8", errors="replace")
        assert "ERROR:" not in text and "Graphical game client server disconnected" not in text, log
    print("PLANET_FOOTING_PASS", game.head, flush=True)
