"""Bake a seamless field of angular clasts, fractures and pits for stone shading."""
from pathlib import Path

import numpy as np
from scipy.ndimage import gaussian_filter, zoom
from scipy.spatial import cKDTree


def bake(n=512):
    rng = np.random.default_rng(47383)

    def noise(step):
        grid = rng.normal(size=(n // step, n // step))
        a = zoom(grid, step, mode="grid-wrap", grid_mode=True) if step > 1 else grid
        return (a-a.mean())/a.std()

    # Distort the mineral boundaries at two scales, preserving periodicity.
    y, x = np.mgrid[:n, :n]
    uv = np.stack([u + 1.6*noise(16) + .42*noise(4) for u in (x, y)], axis=-1)
    h = .57*noise(16) + .36*noise(8) + .22*noise(4) + .15*noise(2)
    albedo = .51 + .038*noise(32) + .041*noise(4) + .069*noise(1)
    for count, amplitude in [(52, 1.), (730, .46), (5900, .23)]:
        tree = cKDTree(rng.random((count, 2))*n, boxsize=n)
        d, cells = tree.query(uv % n, k=2)
        margin = d[..., 1] - d[..., 0]
        material = rng.uniform(-1, 1, count)[cells[..., 0]]
        seam = np.exp(-margin/(.7+amplitude))
        broken = np.clip(noise(32)+.26, 0, 1)
        h += amplitude*(.44*material - 1.6*seam*broken)
        albedo += (.11*material - .39*seam*broken)*amplitude
    pits = np.clip((noise(2)-1.65)*1.4, 0, 1)
    h -= 1.35*pits
    h = gaussian_filter(h, .48, mode="wrap")
    albedo += .15*(h-gaussian_filter(h, 2.5, mode="wrap")) - .18*pits
    dx, dz = [(np.roll(h, -1, i)-np.roll(h, 1, i))*.5 for i in (1, 0)]
    data = np.stack([.5+dx*.59, .5+dz*.59, .5+h*.14, albedo], axis=-1)
    return np.rint(data.clip(0, 1)*255).astype("u1")


if __name__ == "__main__":
    bake().tofile(Path(__file__).resolve().parents[3] / "assets/lunar_flight/breccia.bin")
