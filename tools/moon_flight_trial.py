"""Follow an uninterrupted flight from a fresh Earth spawn to the lunar pad."""
import json
import math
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

    def capture(name):
        call("screenshot.capture", filename=name+".png")
        print(name, flush=True)

    game.wait(lambda: call("state.get", kind="automation")["automation"]["local_player"].get("connected"),
              "joined", 180)
    game.wait(lambda: status()["player_world"] == "earth", "Earth ready", 45)
    command("spec on")
    time.sleep(.7)
    capture("direction")
    assert command("spec speed 149597870700")["speed_mps"] == 149597870700
    command("spec speed 9")
    command("spec fly sun")
    took_corona = False
    took_disc = False
    started = time.monotonic()
    while True:
        time.sleep(.25)
        sample = status()
        assert time.monotonic()-started < 80, sample
        if sample["solar"].get("layer") == "corona" and not took_corona:
            capture("corona")
            took_corona = True
        if sample["solar"].get("altitude_m", 1e12) < 8e8 and not took_disc:
            capture("solar-disc")
            took_disc = True
        if not sample["cruising"]:
            break
    capture("chromosphere")
    assert took_corona and sample["solar"]["layer"] == "chromosphere", sample
    assert sample["thermal_probe"]["overheated"], sample
    assert abs(sample["solar"]["altitude_m"]-1500000) < 1, sample
    (game.folder/"solar.json").write_text(json.dumps(sample,indent=2))
    command("spec earth")
    time.sleep(1)
    command("spec aim moon")
    time.sleep(1)
    start = status()
    angle = math.degrees(2*math.asin(1737400/start["moon_center_m"]))
    assert .47 < angle < .57 and 362e6 < start["moon_orbit_m"] < 406e6, start
    assert abs(start["moon_center_m"]-start["moon_orbit_m"]) < 6.5e6, start
    print("diameter", angle, "degrees", start["moon_distance_m"], flush=True)
    capture("earth")
    command("spec zoom 12")
    time.sleep(.5)
    capture("telescope")
    command("spec zoom 1")
    command("spec timing start")
    command("spec fly moon")
    launch = time.monotonic()
    samples = []
    milestones = [(340000000,"space"),(198000000,"outbound"),(184000000,"inbound"),
                  (30000000,"approach"),(4000000,"orbit"),(20000,"terrain"),(120,"landing")]
    while True:
        time.sleep(.19)
        s = status()
        t = time.monotonic()-launch
        dist = s["moon_distance_m"]
        samples.append([round(t,3),s["view_world"],dist,s["speed_mps"]])
        assert s["player_world"] == "earth" and math.dist(s["body"], start["body"]) < .01, s
        assert t < 210, s
        if milestones and dist <= milestones[0][0]:
            capture(milestones.pop(0)[1])
            print(samples[-1], flush=True)
        if not s["cruising"]:
            break
    metrics = command("spec timing stop")
    time.sleep(.5)
    capture("surface")
    end = status()
    result = dict(head=game.head, session=game.folder.name, start=start, diameter_deg=angle,
                  finish=end, frames=metrics, samples=samples)
    (game.folder/"flight.json").write_text(json.dumps(result,indent=2))
    assert not milestones and end["view_world"] == "moon" and abs(end["moon_distance_m"]-2.5)<.01, end
    assert sum(a[1] != b[1] for a,b in zip(samples,samples[1:])) == 2
    assert any(s[1] == "space" for s in samples)
    for a,b in zip(samples,samples[1:]):
        assert abs(a[2]-b[2]) < 9000000*(b[0]-a[0]+.35), (a,b)
    print("flight", t, end["camera"], metrics, flush=True)
    # Transfer the body only after recording the full camera flight.
    command("tp")
    game.wait(lambda: status()["player_world"] == "moon", "body arrived", 15)
    game.wait(lambda: abs(command("earth.dig")["local_y"]) < .02, "feet on regolith", 12)
    capture("on-foot")
    result["landed"] = status()
    assert result["landed"]["teleport"]["worker"] == "C"
    time.sleep(1.5)
    later = status()
    assert math.dist(later["body"], result["landed"]["body"]) < .05
    assert math.dist(later["body_from_earth_m"], result["landed"]["body_from_earth_m"]) > 1e5
    assert 1.70e6 < math.dist(later["body_root_m"], later["moon_root_m"]) < 1.77e6
    result["orbit_after_landing"] = later
    assert not any("ERROR:" in path.read_text(errors="replace") for path in game.folder.glob("*/runtime.log"))
    (game.folder/"flight.json").write_text(json.dumps(result,indent=2))
    print("MOON FLIGHT PASS", flush=True)


if __name__ == "__main__":
    import os
    os.environ.pop("DWS_EARTH_TEST_START", None)
    os.environ["DWS_EARTH_MVP"] = "1"
    preflight(GODOT)
    game = Session(GODOT, True)
    game.day_cycle = True
    try:
        fly(game)
    finally:
        game.close()
