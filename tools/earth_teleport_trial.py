"""Two Earth clients using real F2, Q/E and console input through LIVE2."""
import math
import time

from live2.live2_automation_client import request


def exercise(game, call, command, status, capture, look, pos, act, check_grip, trace):
    def key(role, name):
        for pressed in (True, False):
            call(role, "input.key", key=name, pressed=pressed)

    def camera(role):
        return command(role, "earth.spectator status")["details"]

    def bank(role, letter):
        initial = camera(role)
        # Right = forward cross up. A left bank tips the up vector left.
        x, y, z = initial["forward"]
        u, v, w = initial["up"]
        right = (y*w-z*v, z*u-x*w, x*v-y*u)

        def tilt():
            return sum(a*b for a,b in zip(camera(role)["up"], right))

        sign = -1 if letter == "Q" else 1
        try:
            call(role, "input.key", key=letter, pressed=True)
            game.wait(lambda: sign*tilt() > .28, role+" bank "+letter, 6)
        finally:
            call(role, "input.key", key=letter, pressed=False)
        time.sleep(.15)
        rolled = camera(role)
        capture(role, "bank-"+letter)
        time.sleep(.12)
        assert sign*tilt() > .25
        assert math.dist(rolled["up"], camera(role)["up"]) < 1e-6
        for vector in ("camera", "body", "forward"):
            assert math.dist(rolled[vector], initial[vector]) < 1e-6, vector
        trace.append(dict(bank=letter, actor=role, forward=rolled["forward"], up=rolled["up"],
                          original_up=initial["up"], tilt=tilt()))

    def jump(role, move, index):
        other = "b" if role == "a" else "a"
        before = pos(role)
        observer = pos(other)
        look(role, 0)
        key(role, "F3")
        game.wait(lambda: camera(role)["active"], "enter flight")
        flight = command(role, "earth.spectator move "+move)["details"]
        target = flight["camera"]
        print("target", role, index, target, flush=True)
        hotkey = index <= 2
        if hotkey:
            if index > 0:
                bank(role, "Q" if index == 1 else "E")
            assert pos(role) == before and pos(other) == observer
            key(role, "F2")
        else:
            key(role, "F1")
            time.sleep(.25)
            key(role, "F2")
            for letter in ("T", "P", "TAB"):
                key(role, letter)
            assert camera(role)["teleport"] == flight["teleport"]
            capture(role, "tp-input-"+str(index))
            key(role, "ENTER")
        game.wait(lambda: camera(role)["teleport"] != flight["teleport"], "teleport reply", 14)
        result = camera(role)
        reply = result["teleport"]
        print("reply", reply, flush=True)
        if index <= 0:
            reason = "TERRAIN" if index == 0 else "WALL"
            assert reply["error"] == reason and result["active"] and pos(role) == before
            trace.append(dict(blocked=role, target=target, reply=reply, via="F2"))
            capture(role, "blocked-"+reason)
            key(role, "F3")
            game.wait(lambda: not camera(role)["active"], "leave flight")
            return
        assert not result["active"] and "position" in reply, result
        assert math.dist(target, [reply["position"][c] for c in "xyz"]) < .01
        region = "region/user1/" + ("b" if index % 2 else "a")
        assert reply["region_id"] == region, reply
        game.wait(lambda: status(role)["region_id"] == region and abs(pos(role)["y"]) < .01,
                  "landed "+region)

        def remote():
            return command(other, "character.remote.visual")["details"]["players"][role]

        def observed():
            view = remote()
            return view["visible_in_tree"] and math.dist(view["planar_presented"], [target[0], target[2]]) < .05

        game.wait(observed, "remote teleport")
        game.wait(lambda: check_grip("a"), "both see held shovel")
        after = pos(role)
        assert math.dist([after["x"], after["z"]], [target[0], target[2]]) < .02
        assert pos(other) == observer
        assert status(role)["seam_crossings"] == index
        trace.append(dict(teleport=role, index=index, via="F2" if hotkey else "console",
                          target=target, reply=reply, region=region,
                          local=after, remote=remote()["planar_presented"], observer=observer))
        for client in "ab":
            capture(client, "tp-"+role+str(index))

    for line, error in [("tp", "TP_SPECTATOR_REQUIRED"), ("tp b", "TP_USAGE")]:
        reply = request(game.ports["b"], game.token, "command.execute", {"line":line}, 8)
        assert not reply["ok"] and reply["error_code"] == error, reply
        trace.append(dict(command=line, rejected=error))
    before = pos("b")
    key("b", "F2")
    time.sleep(.25)
    assert not camera("b")["teleport"] and pos("b") == before
    act("a", "pickup shovel", "a")
    jump("a", "0 0 18", 0)
    # At the tower centre the upper slab at 8.88 m intersects the body.
    c, s = math.cos(.41), math.sin(.41)
    jump("a", f"23 {5*c+23*s:.7f} {23*c-5*s:.7f}", -1)
    for role in "ab":
        jump(role, "0 -8 -23", 1)
        jump(role, "0 11 25", 2)
        assert status(role)["seam_roundtrips"] == 1
        jump(role, "0 -8 -23", 3)
        jump(role, "0 11 25", 4)
        assert status(role)["seam_roundtrips"] == 2
        assert {e["role"] for e in game.earth.events if e.get("actor")==role and
                e["event"]=="movement"} == {"A","B"}
    for log in list(game.folder.glob("*/runtime.log")) + list((game.folder/"spatial").glob("*.log")):
        assert "ERROR:" not in log.read_text(encoding="utf-8", errors="replace"), log
    print("EARTH_TELEPORT PASS", flush=True)
