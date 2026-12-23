"""Run the stock Earth integration trial and compare LIVE2 climate samples."""
import json
import os
from pathlib import Path
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))
import earth_mvp as mvp
from earth_mvp_trial import run
from live2.live2_automation_client import request


def compare(game):
    def command(role, line):
        reply = request(game.ports[role], game.token, "command.execute", {"line": line}, 15)
        result = reply["result"]["result"]
        assert result["success"], result
        return result["details"]

    data = {}
    for name, view in [("earth", "spec earth"), ("day", "spec moon 0 0 50"),
                       ("night", "spec moon 0 180 50"), ("return", "spec earth")]:
        for role in "ab":
            command(role, view)
        time.sleep(1.5)
        rows = [command(r, "earth.dig")["environment"] for r in "ab"]
        print(name, rows, flush=True)
        data[name] = rows
        a, b = rows
        assert abs(a["temperature_c"] - b["temperature_c"]) < 0.05
        assert a["weather"] == b["weather"] and a["snow_mask"] == b["snow_mask"]
        if name in ("day", "night"):
            assert a["weather"] == "none" and a["snow_mask"] == 0
    assert data["day"][0]["temperature_c"] > 40 and data["night"][0]["temperature_c"] < -150
    assert data["return"][0]["seconds"] > data["earth"][0]["seconds"] > 0
    for log in game.folder.glob("*/runtime.log"):
        assert "ERROR:" not in log.read_text(errors="replace"), log
    (game.folder / "climate.json").write_text(json.dumps(dict(head=game.head, samples=data), indent=2))


if __name__ == "__main__":
    mvp.preflight(mvp.GODOT)
    os.environ.update(DWS_DUEL="1", DWS_EARTH_KART="1", DWS_EARTH_MVP="1")
    game = mvp.Session(mvp.GODOT, True)
    try:
        game.boot()
        run(game)
        compare(game)
    finally:
        game.close()
