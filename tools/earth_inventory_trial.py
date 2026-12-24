"""Rendered Earth inventory regression through LIVE.2 and the dedicated M4 owner."""
import json
import math
import os
import time

from earth_mvp import GODOT, Session, preflight
from live2.live2_automation_client import request


def run(game):
    evidence = {"head": game.head, "steps": [], "passed": False}
    trace = game.folder / "backpack.json"

    def call(role, method, **params):
        reply = request(game.ports[role], game.token, method, params, 10)
        if not reply.get("ok"):
            raise RuntimeError((role, method, reply.get("error_code")))
        return reply["result"]

    def command(role, line):
        result = call(role, "command.execute", line=line)["result"]
        assert result["success"], (role, line, result)
        return result

    def pack(role="a"):
        return command(role, "inventory.pack")["details"]

    def grip(role):
        return command(role, "character.grip")["details"]

    def player(role):
        return call(role, "state.get", kind="automation")["automation"]["local_player"]

    def same_view():
        views = {}
        for role, peer in (("a", "b"), ("b", "a")):
            view = grip(role)
            if role == "b" and view["revision"] != views["a"]["revision"]:
                return False
            local = command(role, "character.pose")["details"]["engine"]["body"]
            remote = command(role, "character.remote.status")["details"]["remote_players"][peer]["engine"]["body"]
            for actor, pose in ((role, local), (peer, remote)):
                if bool(hands[actor]) != pose["held"] or (pose["held"] and hands[actor] != pose["grip"]):
                    return False
            for kind, owner in owners.items():
                row = view["items"][ids[kind]]
                if row["owner"] != owner or row["world"] != (not owner):
                    return False
            views[role] = dict(revision=view["revision"], local=local, remote=remote,
                               items=view["items"], pack=pack(role))
        evidence["steps"].append(dict(action=action, views=views))
        trace.write_text(json.dumps(evidence, indent=2))
        return True

    def act(line, held, role="a"):
        nonlocal action
        action = role + " " + line
        sent = command(role, line)

        def done():
            last = grip(role)["last"]
            if last.get("operation_id") != sent["operation_id"] or last["status"] == "PENDING":
                return False
            assert last["status"] == "SUCCEEDED", (action, last)
            return True
        game.wait(done, action)
        hands[role] = held
        game.wait(same_view, "both clients agree")

    def look(role, yaw):
        call(role, "movement.set", look_yaw=yaw, look_pitch=-.55, ttl_ms=6000)
        time.sleep(.55)

    action = "spawn"
    hands = {"a": "shovel", "b": "shovel"}
    owners = dict(lamp="", shovel="", crate="")
    ids = {kind: "item/grip/" + kind + "/1" for kind in owners}
    for role in "ab":
        game.start(role)
        game.wait(lambda: player(role).get("connected"), role + " joined", 130)
    game.wait(same_view, "initial scene", 40)
    act("inventory.hotbar.select 4", "", "b")
    look("a", 0)
    print(pack(), flush=True)
    assert len(pack()["player"]) == 32 and len(pack()["hotbar"]) == 10
    for kind in owners:
        owners[kind] = "a"
        act("character.grip pickup " + ids[kind], kind)
    command("a", "inventory.toggle")
    assert pack()["visible"]
    act("inventory.pack move hotbar 6 player 11", "")
    act("inventory.pack move hotbar 4 hotbar 5", "")
    act("inventory.pack move player 11 hotbar 10", "")
    assert pack()["hotbar"] == ["item/player/a/shovel", "item/player/a/axe", "item/player/a/p5-mining-tool",
                                ids["shovel"], ids["lamp"]] + [""] * 4 + [ids["crate"]]
    act("inventory.hotbar.select 10", "crate")
    call("a", "screenshot.capture", filename="pack.png")
    owners["lamp"] = ""
    act("inventory.pack drop hotbar 5", "crate")
    command("a", "inventory.toggle")
    assert not pack()["visible"]
    act("inventory.hotbar.select 4", "shovel")
    for _ in range(8):
        p = player("b")["position"]
        dx, dz = -3 - p["x"], -p["z"]
        distance = math.hypot(dx, dz)
        if distance < .24:
            break
        seconds = max(.28, distance/10)
        call("b", "movement.set", move_x=dx/seconds/12, move_z=-dz/seconds/12,
             sprint=True, ttl_ms=round(1000*seconds), look_yaw=0, look_pitch=-.14)
        time.sleep(seconds + .6)
    look("a", -math.pi/2)
    look("b", math.pi/2)
    call("b", "screenshot.capture", filename="observer.png")
    hands["b"] = "shovel"
    owners["shovel"] = "b"
    act("character.grip give b", "")
    assert pack("b")["hotbar"][3] == ids["shovel"]
    act("inventory.hotbar.select 10", "crate")
    call("a", "screenshot.capture", filename="crate.png")
    owners["shovel"] = ""
    act("character.grip drop", "", "b")
    owners["crate"] = ""
    act("character.grip throw", "")
    before = grip("a")["revision"]
    command("a", "tool.mining.equip")
    game.wait(lambda: all(grip(r)["revision"] == before + 1 for r in "ab"), "P5 equip replicated")
    command("a", "inventory.toggle")
    act("inventory.pack drop hotbar 3", "")
    assert not pack()["hotbar"][2] and grip("b")["revision"] == before + 2
    game.check()
    evidence["passed"] = True
    trace.write_text(json.dumps(evidence, indent=2))
    print("EARTH_INVENTORY_PASS", game.head, flush=True)


if __name__ == "__main__":
    os.environ.pop("DWS_EARTH_TEST_START", None)
    preflight(GODOT)
    os.environ["DWS_EARTH_MVP"] = "1"
    session = Session(GODOT, True)
    try:
        session.boot()
        run(session)
    finally:
        session.close()
