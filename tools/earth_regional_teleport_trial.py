"""Exercise F2 and tp across the two regional servers and the Moon."""
import time

from earth_mvp import GODOT, Session, preflight
from live2.live2_automation_client import request


def fly(game):
    game.boot()
    game.start("a")

    def call(method, **params):
        msg = request(game.ports["a"], game.token, method, params, 15)
        assert msg["ok"], msg
        return msg["result"]

    def command(line):
        result = call("command.execute", line=line)["result"]
        assert result["success"], result
        return result.get("details", {})

    def status():
        return command("spec status")

    game.wait(lambda: call("state.get", kind="automation")["automation"]["local_player"].get("connected"),
              "joined", 180)
    game.wait(lambda: status()["player_world"] == "earth", "Earth ready", 45)
    log = game.folder / "a" / "runtime.log"
    for action, worker, epoch in [
        ("F2", "A", 1), ("tp", "A", 3), ("tp earth", "B", 4),
        ("F2", "A", 5), ("tp moon", "C", 6), ("tp earth", "B", None),
    ]:
        time.sleep(1.5)
        if action in ("F2","tp"):
            command("spec on")
            command("spec move 500 60 0" if action == "F2" else "spec move 0 25 0")
        before = status()["teleport"]
        if action == "F2":
            for pressed in (True, False):
                call("input.key", key="F2", pressed=pressed)
        else:
            command(action)
        game.wait(lambda: status()["teleport"] != before, "reply "+action, 15)
        reply = status()["teleport"]
        print(action,reply,flush=True)
        assert reply.get("worker") == worker and "position" in reply, reply
        if epoch:
            owner = "A" if epoch % 2 else "B"
            marker = f"[regions] client a on {owner} epoch={epoch}\n"
            game.wait(lambda: marker in log.read_text(errors="replace"), marker.strip(), 10)
    print("REGIONAL TELEPORT PASS")


if __name__ == "__main__":
    import os
    os.environ.pop("DWS_EARTH_TEST_START", None)
    os.environ["DWS_EARTH_MVP"] = "1"
    preflight(GODOT)
    game = Session(GODOT, True, regional=True)
    game.day_cycle = True
    try:
        fly(game)
    finally:
        game.close()
