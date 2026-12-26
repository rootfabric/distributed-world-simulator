"""Two rendered clients, using the repository LIVE2 adapter. No direct world writes."""
import json
import math
import time

from live2.live2_automation_client import request

SHOVEL = "item/grip/shovel/1"


def run(game, houses=False, dig=False, support=False, fabric=False, probe=False, reset=False, teleport=False):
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
        return [row[k] for k in ("player_entity_id", "transport_session_id", "ownership_epoch")]

    def pos(role):
        return status(role)["local_player"]["position"]

    def capture(role, name):
        call(role, "screenshot.capture", filename=name+".png")

    def grip(role):
        return command(role, "character.grip")["details"]

    def check_grip(holder):
        views = [grip(r) for r in "ab"]
        rows = [v["items"][SHOVEL] for v in views]
        if not all(s["owner"] == holder and s["world"] == (not holder) for s in rows):
            return False
        if rows[0]["transform"] != rows[1]["transform"]:
            return False
        for viewer, other in (("a","b"), ("b","a")):
            local = command(viewer, "character.pose")["details"]["engine"]["body"]
            remote = command(viewer, "character.remote.status")["details"]["remote_players"][other]["engine"]["body"]
            for actor, pose in ((viewer, local), (other, remote)):
                if pose["held"] != (holder == actor) or (pose["held"] and pose["grip"] != "shovel"):
                    return False
        trace.append(dict(holder=holder, views=rows, revisions=[v["revision"] for v in views]))
        return True

    def act(role, action, holder):
        sent = command(role, "character.grip "+action)
        assert sent["success"], sent

        def done():
            last = grip(role)["last"]
            if last.get("operation_id") != sent["operation_id"] or last["status"] == "PENDING":
                return False
            assert last["status"] == "SUCCEEDED", last
            trace.append(dict(role=role, action=action, result=last))
            return True
        game.wait(done, role+" "+action)
        game.wait(lambda: check_grip(holder), "both see "+(holder or "ground"))

    def look(role, yaw, pitch=-.35):
        call(role, "movement.set", look_yaw=yaw, look_pitch=pitch, ttl_ms=5500)
        time.sleep(.5)

    def walk(role, x, z, observe=False):
        for _ in range(7):
            p = pos(role)
            dx, dz = x-p["x"], z-p["z"]
            dist = math.hypot(dx,dz)
            if dist < .22:
                return
            seconds = min(7, max(.28, dist/10))
            call(role, "movement.set", move_x=round(dx/seconds/12,7), move_z=round(-dz/seconds/12,7),
                 sprint=True, ttl_ms=round(1000*seconds), look_yaw=0, look_pitch=-.14)
            if observe:
                observe = False
                peer = "a" if role=="b" else "b"
                started = time.monotonic()
                samples = []
                while time.monotonic() - started < seconds + .2:
                    time.sleep(.12)
                    view = command(peer, "character.remote.status")["details"]["remote_players"][role]
                    visual = command(peer, "character.remote.visual")["details"]["players"][role]
                    assert view["ready"] and not view["legacy_capsule_visible"] and visual["visible_in_tree"], view
                    samples.append([visual["planar_presented"][1], view["engine"]["semantic"], visual["anchors_in_frame"]])
                    if len(samples) == 4:
                        capture(peer, "moving")
                print(role, samples, flush=True)
                trace.append(dict(moving=role, observer=peer, samples=samples))
                assert sum(s[1] in ("walk", "run") and s[2] for s in samples) >= 2, samples
                assert max(s[0] for s in samples) - min(s[0] for s in samples) > 5, samples
                time.sleep(.45)
            else:
                time.sleep(seconds+.55)
        raise AssertionError((role, pos(role), x,z))

    def checkpoint(stage, regions):
        game.wait(lambda: all(status(r)["region_id"] == "region/user1/"+reg
                              for r,reg in zip("ab",regions)), stage)
        states = {r:status(r) for r in "ab"}
        trace.append(dict(stage=stage, states=states))
        for r in "ab":
            capture(r,stage)
        print([(s["region_id"],s["seam_crossings"],s["local_player"]["position"]) for s in states.values()],flush=True)

    def toggle(role):
        try:
            call(role, "input.key", key="F3", pressed=True)
        finally:
            call(role, "input.key", key="F3", pressed=False)

    def flight(role):
        def camera():
            return command(role, "earth.spectator status")["details"]

        def wheel(direction):
            for pressed in (True, False):
                call(role, "input.pointer_button", x=440, y=220, button="wheel_"+direction, pressed=pressed)

        def hold(key, condition, timeout):
            try:
                call(role, "input.key", key=key, pressed=True)
                game.wait(lambda: condition(camera()), role+" "+key, timeout)
            finally:
                call(role, "input.key", key=key, pressed=False)
            time.sleep(.25)
            return camera()

        assert camera()["speed_mps"] == 36
        wheel("down")
        game.wait(lambda: camera()["speed_mps"] == 18, role+" wheel down", 4)
        wheel("up")
        game.wait(lambda: camera()["speed_mps"] == 36, role+" wheel up", 4)
        if role != "a":
            return
        for _ in range(11):
            wheel("up")
        game.wait(lambda: camera()["speed_mps"] == 149597870700, "AU per second", 4)
        # Back off to 9,437 km/s for the atmosphere crossing.
        for _ in range(5):
            wheel("down")
        game.wait(lambda: camera()["speed_mps"] == 36 * 8**6, "planet speed", 4)
        start = camera()
        step = command(role, "earth.spectator move 0 0 100")["details"]
        top = hold("SPACE", lambda c: c["clearance_m"] > 10500000, 8)
        capture(role, "space")
        high = command(role, "earth.spectator move 0 0 100")["details"]
        # Earth tangent and inertial space use different coordinate axes.
        assert start["view_world"] == "earth" and top["view_world"] == "space"
        for before, after in [(start, step), (top, high)]:
            displacement = [x-y for x, y in zip(after["camera"], before["camera"])]
            assert math.dist(displacement, [100*v for v in before["forward"]]) < .01, after
        descent = hold("CTRL", lambda c: c["distance_m"] < high["distance_m"]-1000000, 6)
        assert descent["distance_m"] < high["distance_m"]-1000000, descent
        trace.append(dict(flight=role,top=top,high=high,descent=descent))

    def spectator(role):
        start = status(role)
        toggle(role)
        time.sleep(.4)
        initial = command(role, "earth.spectator status")["details"]
        assert initial["active"] and initial["body_visible"] and initial["posts"] >= 160, initial
        assert initial["speed_mps"] == 36 and initial["clearance_m"] < 5, initial
        capture(role,"detached")
        under = command(role, "earth.spectator move 0 0 40")["details"]
        assert under["clearance_m"] < -5 and math.isclose(math.dist(initial["camera"], under["camera"]), 40, abs_tol=.01)
        returned = command(role, "earth.spectator move 0 0 -40")["details"]
        assert math.dist(returned["camera"], initial["camera"]) < .01
        trace.append(dict(through_surface=role, under=under, returned=returned))
        moved = command(role, "earth.spectator move 0 5 -9")["details"]
        time.sleep(.4)
        capture(role,"above")
        assert moved["active"] and moved["distance_m"] > 12 and moved["body_visible"], moved
        for line, reason in [("character.grip drop", "GRIP_NOT_READY"),
                             ("player.interact", "SPECTATOR_ACTIVE"),
                             ("character.camera.toggle", "SPECTATOR_ACTIVE")]:
            rejected = request(game.ports[role], game.token, "command.execute", {"line":line}, 8)
            assert not rejected["ok"] and rejected["error_code"] == reason, rejected
        rejected = request(game.ports[role], game.token, "movement.set", {"move_z":1, "ttl_ms":500}, 8)
        assert rejected["error_code"] == "AUTOMATION_MOVEMENT_BLOCKED_BY_SPECTATOR", rejected
        far = command(role, "earth.spectator move 2 65 -190")["details"]
        assert far["active"] and far["distance_m"] > 180, far
        time.sleep(.6)
        capture(role,"range")
        flight(role)
        parked = status(role)
        assert parked["local_player"]["position"] == start["local_player"]["position"]
        assert parked["seam_crossings"] == start["seam_crossings"]
        assert check_grip("b")
        toggle(role)
        time.sleep(.4)
        back = command(role, "earth.spectator status")["details"]
        assert not back["active"] and back["distance_m"] < 5 and initial["third_person"] == back["third_person"], back
        trace.append(dict(spectator=role, initial=initial, moved=moved, far=far, back=back))
        print(role, "spectator ok", flush=True)

    passed = False
    try:
        for role in "ab":
            game.start(role)
            game.wait(lambda: status(role)["local_player"].get("connected"), role+" joined", 130)
            identities[role] = identity(status(role)["local_player"])
        if getattr(game, "moon", False):
            # Earth MVP R2 equips a personal shovel on join. The lunar trial
            # picks up a distinct, replicated world shovel with empty hands.
            for role in "ab":
                assert command(role, "inventory.hotbar.select 4")["success"]
                game.wait(lambda: not grip(role)["carriers"].get(role, {}).get("held"), role+" empty hands")
        game.wait(lambda: check_grip(""), "avatars and tools visible", 35)
        look("a",0,-.8)
        if getattr(game, "station", None):
            from earth_world_trial import exercise
            exercise(game, call, command, status, capture, walk, look, pos, act, trace)
            passed = True
            return
        if getattr(game, "duel", False):
            from earth_duel_trial import exercise
            exercise(game, call, command, status, capture, walk, look, pos, trace)
            passed = True
            return
        checkpoint("spawn","aa")
        if getattr(game, "moon", False):
            from moon_trial import exercise
            exercise(game, command, capture, walk, look, pos, trace, act, grip, SHOVEL)
            passed = True
            return
        if getattr(game, "border", False):
            from earth_border_trial import exercise
            exercise(game, call, command, status, capture, walk, look, trace)
            passed = True
            return
        if getattr(game, "kart", False):
            from earth_kart_trial import exercise
            exercise(game, call, command, status, capture, walk, look, pos, trace)
            passed = True
            return
        if getattr(game, "hill", False):
            from earth_hill_trial import exercise
            exercise(game, call, command, capture, walk, look, pos, act, trace)
            passed = True
            return
        if teleport:
            from earth_teleport_trial import exercise
            exercise(game, call, command, status, capture, look, pos, act, check_grip, trace)
            passed = True
            return
        if reset:
            from earth_reset_trial import exercise
            exercise(game, call, command, capture, walk, look, pos, act, trace)
            passed = True
            return
        if getattr(game, "item_trial", False):
            from earth_item_trial import exercise
            exercise(game, command, capture, walk, look, trace, call)
            passed = True
            return
        if getattr(game, "isolation", False):
            from earth_isolation_trial import exercise
            exercise(game, call, command, capture, walk, look, pos, trace)
            passed = True
            return
        if getattr(game, "towers", False):
            from earth_tower_trial import exercise
            exercise(game, call, command, capture, walk, look, pos, trace)
            passed = True
            return
        if probe:
            from earth_probe_trial import exercise
            exercise(game, call, command, capture, walk, look, pos, trace)
            passed = True
            return
        if fabric:
            from earth_fabric_trial import exercise
            exercise(game, call, command, capture, walk, look, pos, act, trace)
            passed = True
            return
        if support:
            from earth_support_trial import exercise
            exercise(game, call, command, capture, walk, look, pos, act, trace)
            passed = True
            return
        if dig:
            from earth_dig_trial import exercise
            exercise(game, call, command, status, capture, toggle, walk, look, pos, act, trace)
            passed = True
            return
        if houses:
            from earth_house_trial import exercise
            exercise(game, call, command, status, capture, toggle, walk, look, pos, act, trace)
            passed = True
            return
        for role in "ab":
            assert command(role, "inventory.hotbar.select 3")["success"]
        # Clear the actual transfer path before picking up the shovel.
        # Walking through flexible tape does not make it transparent to tools.
        from earth_border_trial import cut_ribbon
        walk("a", -6, 18.25)
        cut_ribbon(game, status, command, look, capture)
        walk("a", -5, 0)
        look("a", 0, -.8)
        act("a","pickup shovel","a")
        walk("b",-3,0)
        look("b",math.pi/2)
        capture("b","observer")
        look("b",math.pi-.24,-.09)
        walk("a",-5,24,observe=True)
        checkpoint("apart","ba")
        game.wait(lambda: check_grip("a"),"shovel across seam")
        look("a",0,-.75)
        act("a","drop","")
        look("a",-.25,-.09)
        walk("b",-3,24,observe=True)
        checkpoint("outside","bb")
        look("b",math.pi/4,-.68)
        act("b","pickup shovel","b")
        look("b",math.pi/2)
        act("b","give","a")
        look("a",-math.pi/2)
        act("a","give","b")
        walk("b",-3,16)
        checkpoint("return","ba")
        walk("a",-5,16)
        checkpoint("inside","aa")
        game.wait(lambda: check_grip("b"),"both see carried shovel inside")
        look("a",-math.pi/2)
        look("b", math.pi/2)
        spectator("a")
        assert command("b", "character.camera.toggle")["success"]
        spectator("b")
        assert command("b", "character.camera.toggle")["success"]
        walk("a",-5,24)
        # One player returns while the other leaves with the shovel.
        for actor, direction in (("a",1),("b",-1)):
            call(actor,"movement.set", move_z=direction, ttl_ms=1400, look_yaw=0)
        time.sleep(2.5)
        checkpoint("opposite","ab")
        game.wait(lambda: check_grip("b"), "shovel after simultaneous crossing")
        # Pass through the gap between posts. X = -4 is the solid post
        # tested separately by test_earth_border.gd.
        walk("b",-6,20.9)
        walk("a",-6,19.1)
        look("a",math.pi, -.15)
        look("b",0, -.15)
        checkpoint("straddling","ab")
        act("b","give","a")
        act("a","give","b")
        walk("b",-3,16)
        checkpoint("finish","aa")
        # Exercise repeated transfers with one held object and one empty hand.
        for lap in range(3,11):
            for target, expected in [(23, 2*lap-1), (17, 2*lap)]:
                for r in "ab":
                    dz = target - pos(r)["z"]
                    call(r, "movement.set", move_z=-dz/10, sprint=True, ttl_ms=835, look_yaw=0)
                time.sleep(1.13)
                for r in "ab":
                    if status(r)["seam_crossings"] < expected:
                        walk(r, pos(r)["x"], target)
                    assert status(r)["seam_crossings"] == expected
                assert check_grip("b")
            print("Round trip", lap, flush=True)
        checkpoint("repeated","aa")
        actions = [e for e in game.earth.events if e["event"] == "region_item" and e["success"]]
        assert [event["role"] for event in actions] == list("BAAAAAB"), actions
        for role in "ab":
            events = [e for e in game.earth.events if e.get("actor")==role]
            assert {e["role"] for e in events if e["event"] == "movement"} == {"A","B"}
            assert any(e["event"] == "presence" and e["role"] == "A" and e["carried"] == [SHOVEL] for e in events)
            assert status(role)["seam_crossings"] == 20
        for log in list(game.folder.glob("*/runtime.log")) + list((game.folder/"spatial").glob("*.log")):
            txt = log.read_text(encoding="utf-8",errors="replace")
            assert "SCRIPT ERROR:" not in txt and "ERROR:" not in txt, log
        for role in "ab":
            state = status(role)
            assert state["seam_roundtrips"] == 10, state
        checksum = status("a")["item_graph_checksum"]
        assert checksum and checksum == status("b")["item_graph_checksum"]
        passed = True
    finally:
        (game.folder/"trial.json").write_text(json.dumps(dict(head=game.head,passed=passed,
            identities=identities,trace=trace,events=game.earth.events),indent=2))
