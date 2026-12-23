"""Capture consecutive first-person frames on the Earth range. Requires Pillow."""
import csv
import os

from PIL import Image

from earth_mvp import GODOT, Session, preflight
from live2.live2_automation_client import request


def chest_top(path):
    # At fixed pitch the torso spans the center strip. Ignore the thinner
    # swinging hand and the crosshair. This is specific to the default rig.
    with Image.open(path) as frame:
        if frame.size != (944, 530):
            raise ValueError(frame.size)
        pixels = frame.convert("RGB").load()
        for y in range(70, 445):
            count = 0
            for x in range(436, 508):
                r, g, b = pixels[x, y]
                if r > 140 and r > g * 1.15 and g > b * 1.14:
                    count += 1
            if count > 40:
                return y
    raise ValueError(f"Torso not found in {path}")


def measure(paths, output):
    heights = [chest_top(path) for path in paths]
    steps = sorted(abs(a - b) for a, b in zip(heights, heights[1:]))
    with output.open("w", newline="") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(["image", "top_px"])
        writer.writerows((path.name, y) for path, y in zip(paths, heights))
    print(f"{len(paths)} frames, p95={steps[int(.95 * (len(steps) - 1))]} px, max={max(steps)} px")
    return max(steps)


def main():
    preflight(GODOT)
    os.environ.pop("DWS_EARTH_TEST_START", None)
    os.environ.update(DWS_EARTH_MVP="1", DWS_EARTH_BODY_TRIAL="1")
    game = Session(GODOT, test=True)
    game.trace_motion = True
    folder = game.folder / "b"
    try:
        game.boot()
        game.start("b")
        game.wait(lambda: (folder / "range-ready").exists(), "range ready", 150)
        result = request(game.ports["b"], game.token, "movement.set", {
            "move_x": 0, "move_z": 1, "look_yaw": 3.14159, "look_pitch": -1.27, "ttl_ms": 6000,
        }, 20)
        if not result.get("ok"):
            raise RuntimeError(result.get("error_code"))
        game.wait(lambda: (folder / "body-ready").exists(), "frames saved", 45)
    finally:
        game.close()
    if "ERROR:" in (folder / "runtime.log").read_text(encoding="utf8", errors="replace"):
        raise RuntimeError(folder / "runtime.log")
    with (folder / "body.csv").open() as stream:
        row = next(csv.DictReader(stream))
    print(row)
    maximum = measure([folder / f"run-{i:04d}.png" for i in range(60)], folder / "top.csv")
    if row["body_interp"] != row["camera_interp"] or maximum > 12:
        raise RuntimeError("Check first-person body alignment", folder)


if __name__ == "__main__":
    main()
