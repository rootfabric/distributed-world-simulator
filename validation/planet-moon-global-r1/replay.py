"""Replay an isolated --test-moon save through the real server and LIVE2 client."""
import os
import sys
import json
import shutil
import time
from pathlib import Path
from PIL import Image
root = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(root/"tools"))
from earth_mvp import Session, GODOT, preflight
from moon_trial import recover, request


def black(path):
    # 944 x 530 render. Exclude text and the player's own hands.
    with Image.open(path) as picture:
        return sum(1 for y in range(255,435) for x in range(345,620)
                   if max(picture.getpixel((x,y))[:3]) < 2)


def replay(saved):
    preflight(GODOT)
    os.environ.pop("DWS_EARTH_TEST_START", None)
    os.environ["DWS_EARTH_MVP"] = "1"
    game = Session(GODOT, True)
    try:
        for name in ["excavation.moon.hill-v1", "trial.json"]:
            shutil.copyfile(saved/name, game.folder/name)
        shutil.copytree(saved/"excavation.moon.strokes-v1",game.folder/"excavation.moon.strokes-v1")
        game.boot()
        recover(game, game.folder)
        def call(method, **params):
            msg = request(game.ports["a"], game.token, method, params, 10)
            assert msg["ok"], msg
            return msg["result"]

        def command(line):
            reply = call("command.execute", line=line)["result"]
            assert reply.get("success"), reply
            return reply.get("details", {})

        results = {}
        for place, dest in (("local", None), ("meridian", "moon 0 180"), ("earth", "earth"), ("return", "moon 32.5 151")):
            if dest:
                command("tp " + dest)
                time.sleep(2.4)
                assert not command("spec status")["teleport"].get("error")
            command("spec moon 32.5 151 500000")
            time.sleep(.8)
            command("spec timing start")
            for height in (200000,40000,12000,2000,600,300,150,120,90,60,40,25,14,8,4):
                command(f"spec moon 32.5 151 {height}")
                time.sleep(.2)
            metrics = command("spec timing stop")
            assert 3.9 <= metrics["peak_altitude_m"] <= 500000.1, metrics
            time.sleep(.6)
            call("screenshot.capture",filename=place+".png")
            count = black(game.folder/"a"/(place+".png"))
            distance = command("spec status")["distance_m"]
            assert distance > {"local": 1, "meridian": 1200000, "earth": 300000000, "return": 1}[place]
            results[place] = dict(black=count, approach=metrics, distance=distance)
            print(place, count, metrics,flush=True)
            command("spec off")
            time.sleep(.7)
        report = dict(head=game.head, saved=saved.name, session=game.folder.name, results=results)
        (game.folder/"rim.json").write_text(json.dumps(report,indent=2))
        assert all(item["black"] < 5 for item in results.values()), results
        print("LUNAR RIM PASS",flush=True)
    finally:
        game.close()


if __name__ == "__main__":
    replay(root/"artifacts"/sys.argv[1])
