"""Bake a seamless unit rock height field. Runtime seed and scale live in EarthRelief."""
from pathlib import Path
import zlib

import numpy as np


def bake(size=512, count=16):
    rng = np.random.default_rng(73164)
    y, x = (np.indices((size, size)) + .5) / size
    # A small periodic warp keeps the joints from looking like paving stones.
    u = x * count + .115 * np.sin(2*np.pi*(4*x+7*y)) + .045 * np.sin(2*np.pi*(12*x-21*y))
    v = y * count + .133 * np.sin(2*np.pi*(6*x-3*y)) + .035 * np.sin(2*np.pi*(26*x+13*y))
    i, j = np.floor(u).astype(int), np.floor(v).astype(int)
    centers = rng.uniform(.06, .94, (2, count, count))
    planes = rng.uniform(-1, 1, (3, count, count))
    first = np.full_like(u, np.inf)
    second = first.copy()
    face = np.zeros_like(u)
    for dv in range(-2, 3):
        for du in range(-2, 3):
            ix, iy = (i+du) % count, (j+dv) % count
            dx = u - (i+du) - centers[0, iy, ix]
            dy = v - (j+dv) - centers[1, iy, ix]
            r = np.hypot(dx, dy)
            tilt = .44 * (dx*planes[0, iy, ix] + dy*planes[1, iy, ix])
            face = np.where(r < first, .66*planes[2, iy, ix]+tilt, face)
            second = np.minimum(second, np.maximum(r, first))
            first = np.minimum(first, r)
    # Bevel different joint widths into the same underlying bed.
    edge = np.clip((second-first)/.29, 0., 1.)
    cap = np.minimum(1.0, .12 + (second-first)*1.6)
    rock = (face+.55) * (edge*edge*(3.-2.*edge)) * cap
    rock += .33*np.cos(2*np.pi*(x*3+y*2)) + .19*np.sin(2*np.pi*(y*6-x))
    return ((rock-rock.mean())/rock.std()).astype("<f2")


if __name__ == "__main__":
    out = Path(__file__).resolve().parents[1] / "assets/earth_flight/joints.bin"
    out.write_bytes(zlib.compress(bake().tobytes(), 9))
