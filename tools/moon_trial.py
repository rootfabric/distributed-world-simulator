"""Two real clients, three spatial workers and an isolated lunar voxel site."""
import json
import time

from live2.live2_automation_client import request


def exercise(game, command, capture, walk, look, pos, trace, act, grip, shovel):
    def info(r):
        return command(r, "hill info")["details"]

    def camera(r):
        return command(r, "spec status")["details"]

    def transfer(r, destination, worker):
        mark = len(game.earth.events)
        command(r, "tp " + destination)
        time.sleep(1.)
        assert not camera(r)["teleport"].get("error"), camera(r)
        game.wait(lambda: any(e.get("event") == "presence" and e.get("actor") == r
                              and e["role"] == worker for e in game.earth.events[mark:]),
                  f"{r} presence on {worker}", 20)
        world = destination.split()[0]
        game.wait(lambda: camera(r)["player_world"] == world, "body on " + world, 10)
        print(r, destination, pos(r), camera(r)["teleport"], flush=True)
        trace.append(dict(player=r, target=destination, worker=worker, pose=pos(r)))
        time.sleep(.7)

    def check_items(earth_viewers):
        views = {r: grip(r)["items"] for r in "ab"}
        assert views["a"].keys() == views["b"].keys() and shovel in views["a"]
        # The station seeds five tools inside chests. None has a player
        # owner, but they are not loose WORLD items even on Earth.
        stored = {"item/grip/" + name for name in ("lamp/4", "crate/4", "shovel/6", "lamp/6", "crate/6")}
        assert stored <= views["a"].keys()
        for item, row in views["a"].items():
            assert row["owner"] == views["b"][item]["owner"]
            loose = item not in stored and not row["owner"]
            for r in "ab":
                assert views[r][item]["world"] == (r in earth_viewers and loose), (r, item, views[r][item])
        trace.append(dict(earth_viewers=earth_viewers, items=views))

    check_items("ab")
    earth = info("b")
    start = pos("a")
    command("a", "spec moon")
    time.sleep(1.5)
    assert camera("a")["view_world"] == "moon" and pos("a") == start
    check_items("b")
    capture("a", "moon-overview")
    command("a", "spec earth")
    # In the pitched Earth preset a local up step crosses the mid-plane.
    command("a", "spec move 0 210000000 0")
    assert camera("a")["view_world"] == "moon"
    command("a", "spec move 0 -210000000 0")
    assert camera("a")["view_world"] == "earth"
    command("a", "spec off")
    act("a", "pickup shovel", "a")
    transfer("a", "moon", "C")
    check_items("b")
    look("a", 0, -.45)
    for action in ("drop", "pickup " + shovel):
        sent = command("a", "character.grip " + action)
        assert sent["success"], sent
        def resolved():
            status = grip("a")
            last = status["last"]
            if last.get("operation_id") != sent["operation_id"] or last["status"] == "PENDING":
                return False
            assert last["status"] == "SUCCEEDED", last
            row = status["items"][shovel]
            if action == "drop":
                if not row["world"] or not row.get("rest") or row["owner"]:
                    return False
                assert not grip("b")["items"][shovel]["world"]
            elif row["owner"] != "a" or row["world"]:
                return False
            trace.append(dict(lunar_action=action, result=last, pose=row))
            return True
        game.wait(resolved, "lunar shovel " + action, 12)
    command("a", "spec moon .000155 -.00053 4")
    time.sleep(.6)
    capture("a", "rim")
    command("a", "spec off")
    time.sleep(.3)
    capture("a", "moon-pad")
    assert info("a")["gravity"] == 1.62 and info("b")["body"] == "earth"
    command("a", "spec timing start")
    walk("a", 23999984, -14.6)
    walking = command("a", "spec timing stop")["details"]
    trace.append(dict(walk=walking))
    print("walk", walking, flush=True)
    assert any(e.get("event") == "movement" and e.get("role") == "C"
               and e.get("actor") == "a" for e in game.earth.events)
    look("a", 0, -.16)
    capture("a", "moon-chamber")
    look("a", 0, -1.32)
    previous = info("a")
    command("a", "hill dig")
    game.wait(lambda: info("a")["revision"] > previous["revision"], "moon cut", 15)
    changed = info("a")
    print("lunar edit", changed["accounts"], flush=True)
    assert changed["geometry"] != previous["geometry"] and changed["accounts"]
    assert info("b") == earth
    capture("a", "moon-dig")
    transfer("b", "moon 2", "C")
    check_items("")
    assert info("b") == changed
    trace.append(dict(lunar=changed))
    transfer("a", "earth", "B")
    assert info("a") == earth and info("b") == changed
    assert grip("a")["items"][shovel]["owner"] == "a"
    check_items("a")
    capture("a", "earth-return")
    def soil(r):
        return command(r, "earth.dig")["details"]

    # The second player stays at the range and receives the same remote edits.
    command("a", "spec moon 32.5 151 500000")
    time.sleep(.8)
    capture("a", "orbit")
    command("a", "spec timing start")
    for height in [350000,220000,120000,60000,30000,18000,9000,5500,2000,1000,550,250,100,60,40,25,15,10,5]:
        command("a", "spec moon 32.5 151 "+str(height))
        time.sleep(.18)
    flight = command("a", "spec timing stop")["details"]
    trace.append(dict(approach=flight))
    print("approach", flight, flush=True)
    command("a", "spec moon 32.5 151 12")
    time.sleep(.7)
    capture("a", "far-site")
    command("a", "tp")
    game.wait(lambda: camera("a")["player_world"] == "moon", "land via spectator", 12)
    game.wait(lambda: abs(pos("a")["y"]) < .1, "surface contact", 12)
    for i, (lat, lon) in enumerate([(32.5, 151), (-81, -42), (0, 180)]):
        if i:
            serial = camera("a")["teleport"]["serial"]
            command("a", f"tp moon {lat} {lon}")
            game.wait(lambda: camera("a")["teleport"]["serial"] != serial, "geo tp", 8)
            assert not camera("a")["teleport"].get("error"), camera("a")
            time.sleep(1.7)
        current = soil("a")
        print("landing", lat, lon, current["lat"], current["lon"], pos("a"), flush=True)
        assert abs(current["lat"] - lat) < .001 and abs((current["lon"]-lon+180)%360-180) < .001
        if i == 2:
            # Keep walking in one direction across the longitude wrap.
            command("a", "spec timing start")
            sign = 1 if current["lon"] > 0 else -1
            sent = request(game.ports["a"], game.token, "movement.set",
                           dict(move_x=sign, move_z=0, look_yaw=0, look_pitch=-.1, ttl_ms=2000), 10)
            assert sent.get("ok"), sent
            time.sleep(2.8)
            crossed = soil("a")
            assert crossed["lon"] * sign < -179.99, crossed
            metrics = command("a", "spec timing stop")["details"]
            print("meridian walk", metrics, crossed["lon"], flush=True)
            trace.append(dict(meridian_walk=metrics, crossed=crossed["lon"]))
        look("a", 0, -1.31)
        command("a", "hill dig")
        game.wait(lambda: soil("a")["cuts"] == i+1 and soil("b")["cuts"] == i+1, "replicated stroke", 12)
        game.wait(lambda: soil("a")["mesh_ready"] and soil("a")["mesh_tiles"] > 0, "async mesh", 15)
        after = soil("a")
        assert after["geometry"] == soil("b")["geometry"] and after["geometry"] != current["geometry"]
        game.wait(lambda: pos("a")["y"] < -.2, "player inside excavation", 6)
        capture("a", "moon-hole-"+str(i))
        trace.append(dict(latitude=after["lat"], longitude=after["lon"], ground=after, inside=pos("a")))
    command("a", "spec moon 32.5 151 500000")
    time.sleep(.5)
    command("a", "spec timing start")
    for height in (200000, 40000, 12000, 2000, 600, 300, 150, 120, 90, 60, 40, 25, 14, 8, 4):
        command("a", f"spec moon 32.5 151 {height}")
        time.sleep(.2)
    loaded = command("a", "spec timing stop")["details"]
    trace.append(dict(revisit_approach=loaded))
    print("revisit approach", loaded, flush=True)
    capture("a", "revisit")
    command("a", "tp moon 32.5 151")
    time.sleep(2.6)
    game.wait(lambda: abs(soil("a")["lat"]-32.5)<.001 and pos("a")["y"] < -.2, "revisit first hole", 12)
    assert soil("a")["cuts"] == 3
    transfer("a", "earth", "B")
    for log in game.folder.glob("*/runtime.log"):
        assert "ERROR:" not in log.read_text(encoding="utf-8", errors="replace"), log
    print("MOON PASS", flush=True)


def recover(game, saved):
    """A new M3 process and clean player profile share only the saved voxel root."""
    trace = json.loads((saved/"trial.json").read_text())["trace"]
    previous = [step["ground"] for step in trace if "ground" in step][-1]
    hill = next(step["lunar"] for step in trace if "lunar" in step)
    game.start("a")

    def call(method, **params):
        msg = request(game.ports["a"], game.token, method, params, 45 if method == "state.get" else 10)
        assert msg["ok"], msg
        return msg["result"]

    def command(line):
        return call("command.execute", line=line)["result"]

    def ready():
        soil = command("earth.dig")["details"]
        return (soil.get("body") == "moon" and soil["mesh_ready"] and
                soil["mesh_tiles"] > 0 and soil["local_y"] < -.2)

    game.wait(lambda: call("state.get", kind="automation")["automation"]["local_player"].get("connected"),
              "fresh client joined", 130)
    time.sleep(1)
    assert command("tp moon 32.5 151")["success"]
    game.wait(ready, "saved excavation", 18)
    current = command("earth.dig")["details"]
    for key in ("geometry", "cuts", "revision", "stock_m3"):
        assert previous[key] == current[key], (key, previous, current)
    restored_hill = command("hill info")["details"]
    assert restored_hill == hill, (restored_hill, hill)
    call("screenshot.capture", filename="reloaded.png")
    for log in game.folder.glob("*/runtime.log"):
        assert "ERROR:" not in log.read_text(encoding="utf-8", errors="replace"), log
    (game.folder/"recovery.json").write_text(json.dumps(dict(head=game.head, saved=saved.name,
                                                           ground=current, hill=hill),indent=2))
    print("MOON RELOAD PASS", flush=True)
