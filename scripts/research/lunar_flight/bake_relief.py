"""Offline periodic impact terrain. Run with numpy and scipy, no runtime dependencies."""
from pathlib import Path

import numpy as np
from scipy.ndimage import gaussian_filter


def bake(seed=20260724, n=1024):
    rng = np.random.default_rng(seed)
    terrain = np.zeros((n, n))
    for sigma, amplitude in [(85, .042), (31, .022), (11, .010), (4, .004), (1, .0015)]:
        bed = gaussian_filter(rng.standard_normal((n, n)), sigma, mode="wrap")
        terrain += bed * amplitude / bed.std()
    for radius, count in [(149, 3), (70, 9), (34, 29), (17, 110), (8, 420), (4, 1200)]:
        for _ in range(count):
            cx, cy = rng.integers(n, size=2)
            r = radius * rng.uniform(.64, 1.27)
            age = rng.uniform(.0, .9)
            k = int(2 * r + 2)
            y, x = np.mgrid[-k:k+1, -k:k+1]
            a = np.arctan2(y, x) + rng.uniform(0, 6.28)
            d = np.hypot(x, y) / r * (1 + .027*np.sin(5*a) + .015*np.sin(13*a))
            bowl = np.maximum(1 - d*d, 0)**1.25
            rim = np.exp(-((d-1)/(.13 + age*.14))**2)
            rays = np.maximum(1 - np.abs(d-1.1)/.64, 0)**2 * np.sin(17*a)**4
            depth = r * .0029 * (1 - .57*age)
            terrain[(cy+y) % n, (cx+x) % n] += depth * (-bowl + .245*rim + .085*rays)
    return terrain.astype("<f2")


if __name__ == "__main__":
    target = Path(__file__).resolve().parents[3] / "assets/lunar_flight/relief.bin"
    bake().tofile(target)
