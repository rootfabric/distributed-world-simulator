"""Two real clients, three spatial workers and an isolated lunar voxel site."""
import time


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

    earth = info("b")
    start = pos("a")
    command("a", "spec moon")
    time.sleep(1.5)
    assert camera("a")["view_world"] == "moon" and pos("a") == start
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
    for action in ("drop", "throw"):
        sent = command("a", "character.grip " + action)
        def blocked():
            status = grip("a")
            last = status["last"]
            if last.get("operation_id") != sent["operation_id"] or last["status"] == "PENDING":
                return False
            assert last["error_code"] == "MOON_WORLD_ITEM_UNAVAILABLE", last
            assert status["items"][shovel]["owner"] == "a"
            trace.append(dict(blocked=action, result=last))
            return True
        game.wait(blocked, "protected shovel " + action, 8)
    capture("a", "moon-pad")
    assert info("a")["gravity"] == 1.62 and info("b")["body"] == "earth"
    walk("a", 23999984, -14.6)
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
    assert info("b") == changed
    trace.append(dict(lunar=changed))
    transfer("a", "earth", "B")
    assert info("a") == earth and info("b") == changed
    assert grip("a")["items"][shovel]["owner"] == "a"
    capture("a", "earth-return")
    for log in game.folder.glob("*/runtime.log"):
        assert "ERROR:" not in log.read_text(encoding="utf-8", errors="replace"), log
    print("MOON PASS", flush=True)
