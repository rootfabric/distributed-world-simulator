"""LIVE2 visual regression for the Earth Flight sky and parked player."""
import os
import sys
import time
from pathlib import Path

import cv2
import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))
from earth_mvp import GODOT, Session, preflight
from live2.live2_automation_client import request


def exercise(game):
    def call(method, role="a", **data):
        response = request(game.ports[role], game.token, method, data, 45)
        assert response["ok"], response.get("error_code")
        return response["result"]

    def command(line):
        result = call("command.execute", line=line)["result"]
        assert result.get("success", True), result
        return result.get("details", result)

    def capture(name):
        time.sleep(.42)
        call("screenshot.capture", filename=name + ".png")

    def player(role="a"):
        return call("state.get", role, kind="automation")["automation"]["local_player"]

    for role in "ab":
        game.start(role)
        game.wait(lambda: player(role)["connected"], role + " joined", 130)
    time.sleep(2)
    command("spec earth 46 8 13000000")
    capture("space")
    command("spec earth 46 8 3")
    time.sleep(1)
    command("tp")
    game.wait(lambda: not command("spec status")["active"], "land", 15)
    time.sleep(2)
    command("spec on")
    time.sleep(1)
    for i in range(32):
        dx = .045 if i % 8 < 4 else -.045
        state = command(f"spec move {dx} 0 0")
        time.sleep(.08)
        call("screenshot.capture", filename=f"body{i:02}.png")
        assert state["body_visible"] and 5.8 < state["distance_m"] < 6.1, state
    verify(game.folder / "a")


def verify(folder):
    # This fixed heading faces empty sky above the limb. Exclude both HUD panels.
    sky = cv2.imread(str(folder / "space.png"))
    sky_pixels = np.count_nonzero(sky[:80, 400:690].max(axis=2) > 12)
    # At this snowy site the default avatar is the only warm foreground object
    # inside the central strip. Lateral travel should not change its row.
    rows = []
    for i in range(32):
        frame = cv2.imread(str(folder / f"body{i:02}.png"))
        strip = frame[:, 390:550].astype(float)
        y, _ = np.where((strip[:, :, 2] - strip[:, :, 0] > 50) & (strip[:, :, 0] < 140))
        assert len(y) > 300, (i, len(y))
        rows.append(float(np.median(y)))
    print("Sky pixels", sky_pixels, "avatar rows", rows, flush=True)
    assert sky_pixels == 0
    assert min(rows) > 180 and max(rows) < 340 and np.ptp(rows) < 10
    print("SPECTATOR PASS")


if __name__ == "__main__":
    os.environ.update(DWS_EARTH_MVP="1", DWS_DUEL="0", DWS_EARTH_KART="0")
    preflight(GODOT)
    session = Session(GODOT, test=True, regional=True)
    try:
        session.boot()
        exercise(session)
    finally:
        session.close()
