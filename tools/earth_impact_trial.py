"""Exercise the Earth probe and pickaxe through the rendered LIVE.2 clients."""
import json
import math
import os
import time

from earth_mvp import GODOT, Session, preflight
from live2.live2_automation_client import request


def run(game):
    def call(role, method, **params):
        reply = request(game.ports[role], game.token, method, params, 10)
        assert reply.get("ok"), (role, method, reply.get("error_code"))
        return reply["result"]

    def command(line, role="a"):
        result = call(role, "command.execute", line=line)["result"]
        assert result["success"], (role, line, result)
        return result

    def player(role):
        return call(role, "state.get", kind="automation")["automation"]["local_player"]

    def grip(role="a"):
        return command("character.grip", role)["details"]

    def aim(target):
        pos = player("a")["position"]
        x,y,z = target
        yaw = math.atan2(pos["x"]-x,pos["z"]-z)
        pitch = -.35
        for _ in range(4):
            call("a","movement.set",look_yaw=yaw,look_pitch=pitch,ttl_ms=6000)
            time.sleep(.45)
            c = command("earth.spectator")["details"]["camera"]
            pitch = math.atan2(y-c[1],math.hypot(c[0]-x,c[2]-z))
        print("aim", target, "camera", c, "pitch", pitch, flush=True)

    def state(r="a"):
        return command("earth.houses",r)["details"]

    def revision():
        return grip()["revision"]

    def committed(before):
        game.wait(lambda: all(grip(r)["revision"] == before+1 for r in "ab"), "one M4 revision")

    shots = []

    def shoot(target, object_id, durable=True):
        before = revision()
        n = len(shots)+1
        command("player.primary")
        game.wait(lambda: all(state(r)["impact"].get("id") == n for r in "ab"), "shot " + str(n))
        impacts = [state(r)["impact"] for r in "ab"]
        for packet in impacts:
            packet.pop("server_sent_at_ms", None)
        shot = impacts[0]
        print(shot, flush=True)
        assert impacts[0] == impacts[1] and shot["target"] == target and shot["object_id"] == object_id
        shots.append(shot)
        if durable:
            committed(before)
        else:
            game.wait(lambda: all(command("earth.spectator",r)["details"]["fixture_damage"].get(object_id) == 2
                                  for r in "ab"), "fixture destroyed")
            assert revision() == before
        time.sleep(.3)

    def aim_item(item):
        game.wait(lambda: grip()["items"][item].get("rest"), item)
        aim([v/1000 for v in grip()["items"][item]["mm"]])

    for r in "ab":
        game.start(r)
        game.wait(lambda: player(r).get("connected"), r + " joined", 130)
    lamp = "item/grip/lamp/1"
    aim_item(lamp)
    call("a","screenshot.capture",filename="lamp.png")
    before = revision()
    command("player.primary")
    committed(before)
    assert state()["swing"].get("item") == lamp
    assert all(lamp not in grip(r)["items"] for r in "ab")
    print("pick lamp destroyed", flush=True)
    before = revision()
    command("inventory.hotbar.select 3")
    committed(before)
    for down in [True,False]:
        call("a","input.key",key="F4",pressed=down)
    game.wait(lambda: all(state(r)["probe"] == 2 for r in "ab"),"pistol with empty hands")
    aim([-2.45,.4,-1.6])
    call("a","screenshot.capture",filename="before.png")
    shoot("chest","container/earth/station/1")
    for item in ("item/grip/lamp/4","item/grip/crate/4"):
        game.wait(lambda: all(grip(r)["items"][item].get("rest") for r in "ab"),"spill " + item)
    call("a","screenshot.capture",filename="spill.png")
    aim([-1.87,1.84,-5.1])
    shoot("sign","sign/1",False)
    assert all(state(r)["buildings"][1]["hits"] == 0 for r in "ab")
    lamp = "item/grip/lamp/2"
    aim_item(lamp)
    shoot("item",lamp)
    assert all(lamp not in grip(r)["items"] for r in "ab")
    aim([-2.91,.795,-4.32])
    shoot("table","table/0",False)
    game.wait(lambda: all(grip(r)["items"]["item/grip/shovel/2"]["height_m"] < .2 for r in "ab"),"tools fell")
    for mode in (3,0):
        for down in [True,False]:
            call("a","input.pointer_button",x=472,y=265,button="wheel_up",pressed=down)
        game.wait(lambda: all(state(r)["probe"] == mode for r in "ab"),"mode " + str(mode))
    aim([-1.1,.4,-1.6])
    keys = set(grip()["items"])
    for _ in range(2):
        shoot("chest","container/earth/station/2")
    assert all(set(grip(r)["items"]) == keys for r in "ab")
    assert [s["joules"] for s in shots] == [43008]*4+[216]*2
    game.check()
    (game.folder / "impact.json").write_text(json.dumps({"head":game.head,"shots":shots},indent=2))
    print("EARTH_IMPACT_PASS",game.head,flush=True)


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
