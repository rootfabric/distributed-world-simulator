"""Exercise the optional planet flight stream through Earth MVP's LIVE2 adapter."""
import json
import math
import time

from live2.live2_automation_client import request


def run(game):
    def call(role, method, **params):
        reply = request(game.ports[role], game.token, method, params, 45)
        if not reply.get("ok"):
            raise RuntimeError((role, method, reply.get("error_code")))
        return reply["result"]

    def command(role, line):
        return call(role, "command.execute", line=line)["result"]

    def report(role):
        return command(role, "earth.spectator planet")["details"]

    def complete(role):
        return report(role)["full_ms"] >= 0

    results = []
    for role in "ab":
        game.start(role)
        game.wait(lambda: call(role, "state.get", kind="automation")["automation"]["local_player"].get("connected"),
                  role + " joined", 150)
        game.wait(lambda: (game.folder / role / "range-ready").exists(), role + " at range", 90)
        assert not command(role, "earth.spectator status")["details"]["active"]
        assert command(role, "earth.spectator earth 62.4 94.7 48")["success"]
        game.wait(lambda: complete(role), role + " taiga", 240)
        time.sleep(1)
        call(role, "screenshot.capture", filename="taiga.png")
        row = report(role)
        print(role, "taiga", row, flush=True)
        assert row["instances"] > 0 and row["pages"] == 98, row
        results.append([role, "taiga", row])
    for site, coords in [("desert", "23.00774 10.00871 52"), ("ravine", "62.40688 94.71541 38"),
                         ("return", "62.4 94.7 48")]:
        previous = report("a")["started_ms"]
        assert command("a", "earth.spectator earth " + coords)["success"]
        game.wait(lambda: report("a")["started_ms"] > previous and complete("a"), site, 240)
        time.sleep(.7)
        call("a", "screenshot.capture", filename=site+".png")
        row = report("a")
        print("a", site, row, flush=True)
        assert row["pages"] == row["wanted"] == 98 and row["full_ms"] > 0, row
        results.append(["a", site, row])
    def status():
        return command("a", "earth.spectator status")["details"]

    before = status()
    site = report("a")["camera_site"]
    for pressed in (True, False):
        call("a", "input.key", key="F2", pressed=pressed)
    game.wait(lambda: status()["teleport"] != before["teleport"], "teleport reply", 35)
    after = status()
    reply = after["teleport"]
    print("PLANET_TP", before["camera"], reply, flush=True)
    assert not after["active"] and "position" in reply
    target = before["camera"]
    assert math.dist(site, [reply["position"][k] for k in "xyz"]) < .01

    def landed():
        pos = call("a", "state.get", kind="automation")["automation"]["local_player"]["position"]
        return abs(pos["y"]) < .1 and math.dist([pos["x"], pos["z"]], site[::2]) < .1 and not status()["active"]

    game.wait(landed, "landed", 45)
    time.sleep(5)
    assert call("a", "state.get", kind="automation")["automation"]["local_player"]["connected"]
    body = status()["body"]
    call("a", "screenshot.capture", filename="landed.png")
    stream = report("a")
    print("PLANET_LANDED", body, stream, flush=True)
    assert stream["trunk_boxes"] > 0, stream
    assert stream["started_ms"] == results[-1][2]["started_ms"], "F2 restarted stream"
    assert stream["instances"] == results[-1][2]["instances"] and stream["pages"] == 98
    assert abs(math.dist(target, body) - 48) < 1.5
    assert math.dist(site[::2], stream["body_site"][::2]) < .1
    results.append(["a", "landed", {"target": target, "body": body}])
    (game.folder / "planet.json").write_text(json.dumps(results, indent=2))
    for log in game.folder.glob("*/runtime.log"):
        text = log.read_text(encoding="utf-8", errors="replace")
        if "ERROR:" in text or "Graphical game client server disconnected" in text:
            raise RuntimeError(str(log))
    print("PLANET_SIMULATOR_PASS", flush=True)
