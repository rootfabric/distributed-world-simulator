"""Measure apparent motion after a 20 cm spectator out-and-back (OpenCV, NumPy)."""
import argparse
import json
from pathlib import Path

import cv2
import numpy as np


def measure(folder, site):
    def crop(suffix):
        path = folder / "a" / (site + "_spec" + suffix + ".png")
        frame = cv2.imread(str(path), cv2.IMREAD_GRAYSCALE)
        if frame is None or frame.shape[0] < 390 or frame.shape[1] < 685:
            raise ValueError(f"Missing or undersized frame: {path}")
        # Fixed window size of earth_mvp.Session. Exclude HUD and action prompts.
        return frame[100:390, 40:685]

    start, step, back = (crop(tag) for tag in ("", "_step", "_back"))
    features = cv2.goodFeaturesToTrack(start, 500, .004, 5)
    if features is None:
        raise ValueError(f"No visible detail in {site}")
    matched, ok, _ = cv2.calcOpticalFlowPyrLK(start, back, features, None, winSize=(21, 21))
    delta = (matched - features)[ok == 1]
    if not len(delta):
        raise ValueError(f"No tracks in {site}")
    median, p95 = np.quantile(np.linalg.norm(delta, axis=1), [.5, .95])
    return dict(site=site, tracks=len(delta), median_px=round(float(median), 4),
                p95_px=round(float(p95), 4), step_mae=round(float(cv2.absdiff(start, step).mean()), 4),
                return_mae=round(float(cv2.absdiff(start, back).mean()), 4))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    folder = parser.parse_args().folder
    report = json.loads((folder / "planet.json").read_text())
    sites = [row["site"] for row in report["trace"]]
    if len(set(sites)) != 6:
        raise ValueError("Expected six completed landings")
    print(json.dumps(dict(head=report["head"], results=[measure(folder, s) for s in sites]), indent=2))


if __name__ == "__main__":
    main()
