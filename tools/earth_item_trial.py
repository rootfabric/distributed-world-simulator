"""Exercise regional rigid bodies through two real player connections."""
import math
import time

import psutil


def exercise(game, command, capture, walk, look, trace, call):
    def meter():
        return command("b", "fps status")["details"]["server"]

    def blocks(region):
        return meter()["loose"].get(region, {})

    def issue(mode):
        result = command("a", "cassette "+mode)
        assert result["success"], result

    def hotkey(key):
        for down in (True, False):
            call("a", "input.key", key=key, pressed=down, alt=True)

    def client(role):
        return command(role, "fps status")["details"]["client"]

    def stations():
        anchors = client("a")["chests"]
        assert len(anchors) == 4 and not any(row["interpolated"] for row in anchors.values()), anchors
        return {key: row["at"] for key, row in anchors.items()}

    def pass_station(name):
        walk("a", 4, 0)
        call("a", "movement.set", move_x=-.32, move_z=0, sprint=True, ttl_ms=2200,
             look_yaw=0, look_pitch=-.55)
        samples = []
        started = time.monotonic()
        while time.monotonic() - started < 2.4:
            row = call("a", "state.get", kind="automation")["automation"]["local_player"]
            now = stations()
            samples.append((row["position"]["x"], max(math.dist(original[key], now[key]) for key in original)))
            if len(samples) == 4:
                capture("a", name)
            time.sleep(.08)
        drift = max(d for _, d in samples)
        print("STATION walk samples", name, len(samples), "x", samples[0][0], samples[-1][0], "drift m", drift, flush=True)
        assert len(samples) >= 5 and samples[0][0] - samples[-1][0] > 5 and drift < .001, samples
        camera = client("a")["camera"]
        print("CAMERA", name, camera, flush=True)
        assert 0 <= camera["origin_gap_cm"] < .5 and camera["step_error_cm"] >= 0, camera

    original = stations()
    walk("b", -3, 0)
    walk("b", -3, 18)
    # The original x=18 route runs through trunks at z=57.39 and 113.97.
    # Pass the fence between posts before moving into the clearing at x=16.
    walk("b", 18, 18)
    walk("b", 18, 26)
    walk("b", 16, 32)
    walk("b", 16, 86)
    look("b", 0, .25)
    game.wait(lambda: meter()["region"] == "A", "observer on A")
    pass_station("baseline-chests")
    walk("a", 18, 10)
    look("a", 0, .70)
    try:
        command("b", "cassette throw")
    except RuntimeError as exc:
        assert exc.args[0] == ("b", "command.execute", "CASSETTE_DENIED"), exc
    else:
        raise AssertionError("observer allowed to spawn load")
    started = time.monotonic()
    hotkey("1")
    game.wait(lambda: blocks("B").get("moving") == 192, "B simulating the cassette", 8)
    first = meter()
    assert first["loose"].get("A", {}).get("count", 0) == 0
    assert first["loose"]["B"]["shown"] == 20 and first["loose"]["B"]["pages"] == 1, first
    game.wait(lambda: command("a", "fps status")["details"]["server"]["loose"].get("B", {}).get("shown") == 192,
              "near observer received every page", 6)
    close = command("a", "fps status")["details"]["server"]["loose"]["B"]
    assert close["count"] == close["shown"] == 192 and close["pages"] == 10, close
    game.wait(lambda: client("a")["cube_instances"] == 192 and client("b")["cube_instances"] == 20,
              "Alt+1 client instance buffers", 6)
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
    walk("b", 16, 122)
    game.wait(lambda: blocks("B").get("shown") == 0, "beyond 100 m", 8)
    culled = meter()["loose"]
    assert culled["B"]["count"] == 384 and not culled["B"]["size"], culled
    game.wait(lambda: client("b")["cube_instances"] == 0, "far instance buffer cleared", 4)
    capture("b", "cassette-culled")
    walk("b", 16, 32)
    game.wait(lambda: blocks("B").get("shown") == 384, "near detail restored", 8)
    capture("b", "cassette-accumulated")
    walk("a", 18, 14)
    time.sleep(max(0, started+31-time.monotonic()))
    # Leave time for all ten pages to reach the observer before touchdown.
    # The first complete sample can arrive more than a second after launch.
    look("a", math.pi, .50)
    assert blocks("B")["count"] == 384, meter()["loose"]
    hotkey("2")
    game.wait(lambda: blocks("A").get("count") == 192, "handoff to A", 8)
    source = psutil.Process(game.processes["server"].pid)
    source.suspend()
    try:
        # Sample the descending arc while the source is already stopped.
        game.wait(lambda: blocks("A").get("z", 0) >= 30, "airborne on A", 3)
        before = blocks("A")
        assert before["y"] > 1, before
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
    hotkey("3")
    game.wait(lambda: all(blocks(r).get("count") == 0 for r in "AB"), "clear")
    game.wait(lambda: all(client(r)["cube_instances"] == 0 for r in "ab"), "Alt+3 client clear")
    walk("b", 16, 86)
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
    assert set(game.workers) == {"physics-A", "physics-B"}, game.workers
    for region, sample in (("B", loaded), ("A", meter()["outside"])):
        dynamics = sample["items"]
        assert dynamics["pid"] == game.workers["physics-"+region].pid, dynamics
        assert dynamics["controlled"] > 0, dynamics
        assert dynamics["dynamic_items"] == dynamics["owned"], dynamics
    assert loaded["items"]["dynamic_items"] > 0, loaded
    assert loaded["steps_hz"] >= 45 and meter()["outside"]["steps_hz"] >= 45, loaded
    for region in "AB":
        assert loaded["links"][region]["hz"] > 0 and loaded["links"][region]["rtt_ms"] >= 0, loaded
    for sample in (loaded, meter()):
        motion = sample["movement"]
        queue = motion["queue"]
        assert queue["epoch"] == sample["epoch"] and 0 <= queue["pending"] <= queue["capacity"], sample
        assert motion["ack_ms"] >= 0 and motion["correction_cm"] >= 0, sample
        assert sample["links"][sample["region"]]["gap_ms"] > 0, sample
    capture("a", "cassette-stress")
    capture("b", "cassette-neighbor")
    start_walk = time.monotonic()
    walk("a", 10, 14)
    elapsed = time.monotonic()-start_walk
    print("WALK 8m", elapsed, flush=True)
    assert elapsed < 4, elapsed
    # A fully stalled local solver must not block input or keep reporting stale Hz.
    worker = psutil.Process(game.workers["physics-B"].pid)
    worker.suspend()
    try:
        walk("a", 18, 14)
        game.wait(lambda: meter()["items"].get("solver")=={}, "stale solver hidden", 6)
        paused = command("a", "fps status")["details"]["server"]
        assert paused["region"] == "B" and paused["steps_hz"] >= 45 and not paused["items"]["solver"], paused
        print("WALK while solver suspended", paused["steps_hz"], flush=True)
    finally:
        worker.resume()
    # Walk past the station while the pile is still present. A static item
    # should track the same render origin as the camera at every sample.
    walk("a", 10, 0)
    pass_station("cassette-chests")
    # Retain every batch until the same physical world recovers from the
    # load. Clearing the pile must not be necessary to resume other work.
    def settled():
        items = meter()["items"]
        return (items.get("loose", 0) >= 3000
                and items.get("resting_cubes", 0) >= .85 * items["loose"]
                and items["solver"].get("steps_hz", 0) >= 45)
    game.wait(settled, "shared physics recovered without clearing cubes", 100)
    game.wait(lambda: client("a")["cube_instances"] >= 3000, "near client accumulated the batches", 15)
    now = stations()
    drift = max(math.dist(original[key], now[key]) for key in original)
    print("STATION drift m", drift, "INSTANCES", client("a")["cube_instances"], flush=True)
    assert drift < .001, (original, now)
    print("REST", meter()["items"], flush=True)
    capture("b", "cassette-rest")
    issue("clear")
    game.wait(lambda: all(blocks(r).get("count") == 0 for r in "AB"), "clear stress", 15)
    # Contrast a stalled physics worker with a real pause of the input owner.
    def local():
        return command("a", "fps status")["details"]["server"]

    baseline = local()["movement"]["stops"]
    source.suspend()
    try:
        call("a", "movement.set", move_x=-.4, move_z=0, sprint=False, ttl_ms=1800,
             look_yaw=0, look_pitch=0)
        time.sleep(.65)
        stall = local()
        print("INPUT STALL", stall["movement"], stall["links"], flush=True)
        assert stall["links"]["B"]["gap_ms"] >= 400, stall
        assert stall["movement"]["waiting_ms"] >= 400 and stall["movement"]["capped"], stall
        assert stall["movement"]["stops"] == baseline + 1, stall
        assert meter()["movement"]["queue"]["epoch"] == meter()["epoch"]
        capture("a", "input-stall")
    finally:
        source.resume()
    game.wait(lambda: not local()["movement"]["capped"] and local()["links"]["B"]["hz"] >= 10,
              "prediction resumed", 8)
    trace.append({"loaded": loaded, "walk_seconds": elapsed, "stall": stall})
    for path in game.folder.glob("*/runtime.log"):
        log = path.read_text(errors="replace")
        for error in ("ERROR:", "REMOTE_SESSION_CHANGED_WITHOUT_EPOCH", "above the MTU"):
            assert error not in log, (path, error)
    trace.append({"drop": first, "before": before, "after": after})
    print("EARTH_REGIONAL_ITEMS PASS", flush=True)
