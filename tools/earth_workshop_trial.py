"""Exercise the same workshop commands a user can issue in the Earth console."""
import json
import os
import time

from earth_mvp import GODOT, Session, preflight
from live2.live2_automation_client import request


def run(game):
    def call(role, method, **params):
        reply = request(game.ports[role], game.token, method, params, 15)
        assert reply.get("ok"), reply.get("error_code")
        return reply["result"]

    def cmd(role, action="status"):
        result = call(role, "command.execute", line="workshop "+action)["result"]
        assert result["success"], (role, action, result)
        return result.get("details", {})

    def action(role, line, change=1, denied=False):
        before = cmd(role)
        cmd(role, line)
        game.wait(lambda: not cmd(role)["pending"], line+" ack")
        after = cmd(role)
        assert bool(after["reason"]) == denied, (line, after["reason"])
        version = before["rev"] + change
        assert after["rev"] == version
        other = "b" if role == "a" else "a"
        game.wait(lambda: cmd(other)["rev"] == version, "both rev "+str(version))
        assert cmd(other)["rows"] == after["rows"]
        steps.append([role, line, version, after["reason"]])
        return after

    for role in "ab":
        game.start(role)
        game.wait(lambda: call(role, "state.get", kind="automation")["automation"]
                  ["local_player"].get("connected"), role+" joined", 160)
    steps = []
    initial = cmd("a")
    assert initial["rows"] == cmd("b")["rows"] and len(initial["rows"]) >= 25
    call("a", "movement.set", look_yaw=0, look_pitch=-.18, ttl_ms=4000)
    time.sleep(1)
    call("a", "screenshot.capture", filename="workshop.png")
    # Keep the entire 1 m plate clear of the half wall in front of the room.
    call("a", "movement.set", look_yaw=-.75, look_pitch=-.70, ttl_ms=6000)
    time.sleep(.7)
    cmd("a", "select plate")
    selection = cmd("a")
    print("preview", selection["preview"], selection["blocked"], flush=True)
    game.wait(lambda: not cmd("a")["blocked"], "green ghost")
    time.sleep(.5)
    call("a", "screenshot.capture", filename="preview.png")
    placed = action("a", "place")
    assert placed["rows"][-1]["k"] == "plate"
    action("a", "undo")
    desk = action("a", "put table 1200 0 0 0 0")["serial"]
    action("b", "put cube 1272 0 32 0 0", 0, True)  # right front leg
    action("b", "put cube 1200 0 0 0 0")  # free space below tabletop
    action("b", "undo")
    action("a", "put cube 1200 0 300 0 0", 0, True)
    lit = action("b", f"put light 1200 90 0 0 {desk}")
    call("a", "movement.set", look_yaw=0, look_pitch=-.12, ttl_ms=4000)
    time.sleep(.8)
    call("a", "screenshot.capture", filename="stand.png")
    board = lit["serial"] - 3
    action("a", f"remove {desk}", 0, True)
    action("a", f"copy {board}", 0)
    action("b", f"take {board}")
    moved = action("b", "put held 1400 0 0 1 0")
    assert [part["id"] for part in moved["rows"][-4:]] == list(range(board, board+4))
    copied = action("a", f"put copy 1200 90 0 0 {desk}")
    assert len(set(p["id"] for p in copied["rows"])) == len(copied["rows"])
    action("a", "undo")
    action("a", f"remove {desk}")
    action("a", f"remove {board+2}")
    call("b", "screenshot.capture", filename="assembly.png")
    game.check()
    (game.folder / "workshop.json").write_text(json.dumps(
        dict(head=game.head, steps=steps, initial=len(initial["rows"])), ensure_ascii=False, indent=2), encoding="utf-8")
    print("WORKSHOP_PASS", game.head, game.folder, flush=True)


if __name__ == "__main__":
    preflight(GODOT)
    os.environ.update(DWS_EARTH_MVP="1", DWS_EARTH_WORKSHOP="1", DWS_EARTH_TEST_START="12,0,3",
                      DWS_DUEL="0", DWS_EARTH_KART="0")
    session = Session(GODOT, True)
    try:
        session.boot()
        run(session)
    finally:
        session.close()
