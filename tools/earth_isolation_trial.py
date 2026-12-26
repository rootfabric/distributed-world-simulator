"""LIVE2 regression. Stop only this session's B building solver during a collapse."""
import json
import math
import time


def exercise(game, call, command, capture, walk, look, pos, trace):
    import psutil

    def view(role):
        return command(role, "earth.houses")["details"]

    def house(role):
        return view(role)["buildings"][3]

    def status():
        return call("b", "state.get", kind="automation")["automation"]

    def input_event(method, **kwargs):
        try:
            call("a", method, pressed=True, **kwargs)
        finally:
            call("a", method, pressed=False, **kwargs)

    game.wait(lambda: all(len(view(r)["buildings"]) == 6 and not view(r)["pending_meshes"]
                          for r in "ab"), "houses", 45)
    walk("b", -3, 0)
    walk("b", -3, 18)
    walk("b", 16, 18)
    walk("a", 32, 16)
    look("a", 0, -.13)
    walk("b", 18, 18)  # cross halfway between the x=16 and x=20 posts
    look("b", -.52, -.12)
    capture("b", "towers-inside")
    walk("b", 18, 32)
    look("b", -.52, -.12)
    game.wait(lambda: status()["region_id"].endswith("/b") and view("b")["previews"] == 0,
              "near towers stay detailed on A", 15)
    assert view("a")["previews"] == 0
    capture("b", "towers-outside")
    input_event("input.key", key="F4")
    game.wait(lambda: all(view(r)["probe"] == 2 for r in "ab"), "probe")
    if game.regional:
        return regional(game, call, command, pos, walk, status, input_event, house, view, trace)
    solver = psutil.Process(game.buildings.pid)
    pids = {r: w.proc.pid for r, w in game.earth.workers.items()}
    pids.update(M3=game.processes["server"].pid, physics_B=solver.pid)
    assert len(set(pids.values())) == 4
    processes = {k: psutil.Process(v) for k, v in pids.items()}
    samples = []
    original = game.earth.move

    def timed(msg):
        start = time.perf_counter()
        result = original(msg)
        if msg["player"] == "b":
            samples.append((start, time.perf_counter(), game.earth.last_route["b"][0], msg["tick"]))
        return result

    def cpu():
        times = {k: p.cpu_times() for k, p in processes.items()}
        return {k: (v.user+v.system)*1000 for k, v in times.items()}

    def measure(direction):
        before = pos("b")
        call("b", "movement.set", move_x=direction, move_z=0, sprint=False, ttl_ms=2100,
             look_yaw=0, look_pitch=-.1)
        initial = cpu()
        start = time.perf_counter()
        time.sleep(2)
        end = time.perf_counter()
        spent = {k: round((v-initial[k])/(end-start), 2) for k, v in cpu().items()}
        rows = [r for r in samples if start <= r[0] < end]
        assert len(rows) >= 2 and all(r[2] == "A" for r in rows)
        gaps = sorted(1000*(b[0]-a[0]) for a, b in zip(rows, rows[1:]))
        after = pos("b")
        return dict(count=len(rows), seconds=end-start, cpu_ms_per_s=spent, p95_ms=gaps[math.ceil(.95*len(gaps))-1],
                    max_ms=gaps[-1], dx=(after["x"]-before["x"])*direction/abs(direction),
                    meter=command("b", "fps status")["details"])

    game.earth.move = timed
    try:
        baseline = measure(.4)
        time.sleep(.5)
        input_event("input.pointer_button", x=472, y=265, button="left")
        game.wait(lambda: house("b")["moving"] > 0 and house("b")["lost"] == 5,
                  "observed active collapse on A", 25)
        assert game.buildings.poll() is None
        solver.suspend()
        try:
            time.sleep(.35)  # drain the single update already in flight
            frozen = house("b")
            stalled = measure(-.4)
            assert frozen["moving"] > 0 and house("b") == frozen
            assert view("b")["previews"] == 0 and view("b")["pending_meshes"] == 0
        finally:
            solver.resume()
        recovered = measure(.4)
        assert house("b")["digest"] != frozen["digest"]
        assert recovered["count"] >= baseline["count"]*.85 and recovered["dx"] > 2
    finally:
        game.earth.move = original
    evidence = dict(pids=pids, source=game.head, baseline=baseline, paused=stalled,
                    active=recovered, moving=frozen["moving"], samples=samples)
    (game.folder/"isolation.json").write_text(json.dumps(evidence, indent=2))
    print("ISOLATION", pids, baseline, stalled, recovered, flush=True)
    # A synchronous wait would stop admission for the entire suspension.
    assert stalled["count"] >= baseline["count"]*.85 and stalled["dx"] > 2
    assert stalled["max_ms"] < 200 and recovered["max_ms"] < 200
    game.wait(lambda: house("a") == house("b") and house("b")["phase"] == 0 and
              not view("a")["pending_meshes"], "final state on A and B", 90)
    final = house("b")
    assert final["hits"] == 1 and final["lost"] == 5 and final["packed"] > 0
    walk("b", 18, 32)
    walk("b", 18, 18)
    game.wait(lambda: status()["region_id"].endswith("/a") and view("b")["previews"] == 0
              and not view("b")["pending_meshes"] and house("b") == final, "still detailed after returning to B", 40)
    assert game.earth.last_route["b"][0] == "B"
    trace.append(dict(isolation=stalled, final=final))
    for path in game.folder.glob("*/runtime.log"):
        assert "ERROR:" not in path.read_text(errors="replace"), path
    print("EARTH_ISOLATION PASS", final, flush=True)


def regional(game, call, command, pos, walk, status, input_event, house, view, trace):
    """Only pause PIDs launched by this test. Server-side counters exclude prediction."""
    import psutil

    pids = {r: game.processes[d].pid for r, d in (("A", "server-A"), ("B", "server"))}
    assert len(set(pids.values())) == 2

    def health(region):
        root = game.folder / ("server-A" if region == "A" else "server")
        for line in reversed((root / "runtime.log").read_text(errors="replace").splitlines()):
            if line.startswith("[regions] health ") and line.endswith("}"):
                return json.loads(line.split(" ", 2)[2])
        raise KeyError(region)

    def meter(r):
        return command(r, "fps status")["details"]["server"]

    def suspend_neighbor(stalled, actor, direction):
        live = "A" if stalled == "B" else "B"
        proc = psutil.Process(pids[stalled])
        proc.suspend()
        try:
            time.sleep(.15)
            frozen = health(stalled)
            first = health(live)
            before = pos(actor)
            start_x = command(actor, "earth.spectator")["details"]["body"][0]
            call(actor, "movement.set", move_x=direction, move_z=0, sprint=False, ttl_ms=2500,
                 look_yaw=0, look_pitch=-.1)
            time.sleep(2.35)
            last = health(live)
            after = pos(actor)
            dx = (after["x"] - before["x"]) * (1 if direction > 0 else -1)
            shown = command(actor, "earth.spectator")["details"]["body"][0]
            visible_dx = (shown-start_x) * (1 if direction > 0 else -1)
            result = dict(frozen=stalled, live=live, dx=dx, visible_dx=visible_dx,
                          before=first, after=last, hud=meter(actor))
            print("M3 PAUSE", result, flush=True)
            assert frozen == health(stalled)
            assert last["simulated"][actor] - first["simulated"][actor] >= 90
            assert last["simulated"].get("a" if actor == "b" else "b", 0) == first["simulated"].get(
                "a" if actor == "b" else "b", 0)
            assert dx > 2 and visible_dx > 2 and abs(dx-visible_dx) < 1
            assert result["hud"]["region"] == live
            return result
        finally:
            proc.resume()

    game.wait(lambda: meter("b")["region"] == "A" and meter("b")["epoch"] == 1, "active M3 A")
    input_event("input.pointer_button", x=472, y=265, button="left")
    game.wait(lambda: house("b")["moving"] > 0 and house("b")["lost"] == 5,
              "observed collapse across M3 boundary", 25)
    rows = [suspend_neighbor("B", "b", .4)]
    game.wait(lambda: house("a") == house("b") and house("b")["phase"] == 0 and
              not view("a")["pending_meshes"], "projections converged", 90)
    rows.append(suspend_neighbor("A", "a", -.4))
    walk("b", 18, 32)
    walk("b", 18, 18)
    game.wait(lambda: status()["region_id"].endswith("/a") and meter("b")["region"] == "B"
              and meter("b")["epoch"] == 2 and view("b")["previews"] == 0
              and not view("b")["pending_meshes"] and house("b") == house("a"), "back on M3 B", 40)
    final = house("b")
    assert final["hits"] == 1 and final["lost"] == 5 and final["packed"] > 0
    for path in game.folder.glob("*/runtime.log"):
        assert "ERROR:" not in path.read_text(errors="replace"), path
    evidence = dict(pids=pids, source=game.head, pauses=rows, final=final)
    (game.folder/"regional.json").write_text(json.dumps(evidence, indent=2))
    trace.append(evidence)
    print("EARTH_REGIONAL PASS", pids, flush=True)
