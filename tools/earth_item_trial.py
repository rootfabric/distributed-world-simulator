"""Exercise regional rigid bodies through two real player connections."""
import math
import time

import psutil


def exercise(game, command, capture, walk, look, trace):
    def meter():
        return command("b", "fps status")["details"]["server"]

    def blocks(region):
        return meter()["loose"].get(region, {})

    def issue(mode):
        result = command("a", "cassette "+mode)
        assert result["success"], result

    walk("b", -3, 0)
    walk("b", -3, 18)
    walk("b", 18, 18)
    walk("b", 18, 86)
    look("b", 0, .25)
    game.wait(lambda: meter()["region"] == "A", "observer on A")
    walk("a", 18, 10)
    look("a", 0, .70)
    try:
        command("b", "cassette throw")
    except RuntimeError as exc:
        assert exc.args[0] == ("b", "command.execute", "CASSETTE_DENIED"), exc
    else:
        raise AssertionError("observer allowed to spawn load")
    started = time.monotonic()
    issue("drop")
    game.wait(lambda: blocks("B").get("moving") == 192, "B simulating the cassette", 8)
    first = meter()
    assert first["loose"].get("A", {}).get("count", 0) == 0
    assert first["loose"]["B"]["shown"] == 20 and first["loose"]["B"]["pages"] == 1, first
    game.wait(lambda: command("a", "fps status")["details"]["server"]["loose"].get("B", {}).get("shown") == 192,
              "near observer received every page", 6)
    close = command("a", "fps status")["details"]["server"]["loose"]["B"]
    assert close["count"] == close["shown"] == 192 and close["pages"] == 10, close
    print("LOCAL", first, flush=True)
    capture("a", "cassette-drop")
    samples = []
    for _ in range(6):
        time.sleep(.4)
        local = command("a", "fps status")["details"]
        far = command("b", "fps status")["details"]
        samples.append((local["client"]["fps"], far["client"]["fps"], local["server"].get("fps"),
                        far["server"]["outside"].get("fps")))
    print("FPS near far B A", samples, flush=True)
    assert blocks("B")["count"] == 192
    issue("drop")
    game.wait(lambda: blocks("B").get("count") == 384, "two persistent batches", 8)
    walk("b", 18, 122)
    game.wait(lambda: blocks("B").get("shown") == 0, "beyond 100 m", 8)
    culled = meter()["loose"]
    assert culled["B"]["count"] == 384 and not culled["B"]["size"], culled
    time.sleep(.8)
    capture("b", "cassette-culled")
    walk("b", 18, 32)
    game.wait(lambda: blocks("B").get("shown") == 384, "near detail restored", 8)
    capture("b", "cassette-accumulated")
    walk("a", 18, 14)
    time.sleep(max(0, started+31-time.monotonic()))
    look("a", math.pi, .18)
    assert blocks("B")["count"] == 384, meter()["loose"]
    issue("throw")
    game.wait(lambda: blocks("A").get("count") == 192, "handoff to A", 8)
    source = psutil.Process(game.processes["server"].pid)
    source.suspend()
    try:
        before = blocks("A")
        time.sleep(.48)
        after = blocks("A")
        print("MIGRATED", before, after, flush=True)
        assert after["received"] == 192 and after["count"] == 192
        assert after["seq"] > before["seq"] and after["y"] < before["y"] - .2
        capture("b", "cassette-arrival")
    finally:
        source.resume()
    game.wait(lambda: blocks("B").get("sent") == 192 and blocks("B")["count"] == 384, "B retained first two batches")
    time.sleep(1)
    issue("clear")
    game.wait(lambda: all(blocks(r).get("count") == 0 for r in "AB"), "clear")
    walk("b", 18, 86)
    look("a", 0, .4)
    for _ in range(16):
        issue("drop")
        time.sleep(.76)
    game.wait(lambda: meter().get("items", {}).get("loose", 0) >= 3000, "3072 blocks on B", 35)
    game.wait(lambda: blocks("B").get("count", 0) >= 3000 and blocks("B").get("shown") == 20,
              "limited detail for the other player", 12)
    time.sleep(2)
    loaded = command("a", "fps status")["details"]["server"]
    print("STRESS", loaded, flush=True)
    assert loaded["region"] == "B" and loaded["items"]["solver"], loaded
    assert loaded["steps_hz"] >= 45 and meter()["outside"]["steps_hz"] >= 45, loaded
    for region in "AB":
        assert loaded["links"][region]["hz"] > 0 and loaded["links"][region]["rtt_ms"] >= 0, loaded
    capture("a", "cassette-stress")
    capture("b", "cassette-neighbor")
    start_walk = time.monotonic()
    walk("a", 10, 14)
    elapsed = time.monotonic()-start_walk
    print("WALK 8m", elapsed, flush=True)
    assert elapsed < 4, elapsed
    # A fully stalled local solver must not block input or keep reporting stale Hz.
    worker = psutil.Process(game.workers["cubes-B"].pid)
    worker.suspend()
    try:
        walk("a", 18, 14)
        game.wait(lambda: meter()["items"].get("solver")=={}, "stale solver hidden", 6)
        paused = command("a", "fps status")["details"]["server"]
        assert paused["region"] == "B" and paused["steps_hz"] >= 45 and not paused["items"]["solver"], paused
        print("WALK while solver suspended", paused["steps_hz"], flush=True)
    finally:
        worker.resume()
    issue("clear")
    game.wait(lambda: all(blocks(r).get("count") == 0 for r in "AB"), "clear stress", 15)
    trace.append({"loaded": loaded, "walk_seconds": elapsed})
    for path in game.folder.glob("*/runtime.log"):
        log = path.read_text(errors="replace")
        for error in ("ERROR:", "REMOTE_SESSION_CHANGED_WITHOUT_EPOCH", "above the MTU"):
            assert error not in log, (path, error)
    trace.append({"drop": first, "before": before, "after": after})
    print("EARTH_REGIONAL_ITEMS PASS", flush=True)
