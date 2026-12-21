"""Build numeric elevation fields offline from GMT and Terrarium elevation tiles."""
from pathlib import Path
import zlib
import numpy as np
from PIL import Image
from scipy.ndimage import map_coordinates, gaussian_filter

ROOT = Path(__file__).resolve().parents[3]
SRC = ROOT / "artifacts/runtime/earth-flight"
DST = ROOT / "assets/earth_flight"


def save(name, field):
    raw = field.astype("<f2").tobytes()
    (DST / (name + ".bin")).write_bytes(zlib.compress(raw, 6))


def global_dem():
    # JPEG2000 signed samples are offset by Pillow. GMT quantizes at 0.5 m.
    data = np.block([[np.asarray(Image.open(SRC / f"{y}{x}.earth_relief_02m_p.jp2"))
                      for x in ("W180", "W120", "W060", "E000", "E060", "E120")]
                     for y in ("N30", "S30", "S90")])
    assert data.shape == (5400, 10800)
    data = (data.astype("f") - 32768) * 0.5
    out = np.empty((4096, 8192), dtype="f")
    for row in range(0, 4096, 128):
        ij = (np.mgrid[row:row+128, :8192] + .5) * (5400 / 4096) - .5
        out[row:row+128] = map_coordinates(data, ij, order=1)
    for pole in [0, -1]:
        out[pole] = np.mean(out[pole])
    save("earth", out)


def alps():
    def heights(x, y):
        rgb = np.asarray(Image.open(SRC / f"{x}_{y}.png"), dtype="f")
        return rgb[:, :, 0]*256 + rgb[:, :, 1] + rgb[:, :, 2]/256 - 32768
    data = np.block([[heights(x, y) for x in range(1067, 1071)] for y in range(722, 726)])
    # Orthographic east/south metres around the centre of the four-by-four tiles.
    lat = np.arctan(np.sinh(np.pi * (1 - 724/1024)))
    lon = np.pi * (1069/1024 - 1)
    south, east = (np.mgrid[:1024, :1024] + .5 - 512) * (49000 / 1024 / 6371000)
    up = np.sqrt(1 - east**2 - south**2)
    phi = np.arcsin(np.sin(lat)*up - np.cos(lat)*south)
    lam = lon + np.arctan2(east, np.cos(lat)*up + np.sin(lat)*south)
    x = (1024*(1 + lam/np.pi) - 1067)*256 - .5
    y = (1024*(1 - np.arcsinh(np.tan(phi))/np.pi) - 722)*256 - .5
    assert min(x.min(), y.min()) > 0 and max(x.max(), y.max()) < 1023
    save("alps", map_coordinates(data, [y, x], order=1))


def detail():
    rng = np.random.default_rng(101)
    field = np.zeros((512, 512))
    for i, scale in enumerate([32., 16., 8., 4., 2., 1.]):
        wave = gaussian_filter(rng.standard_normal(field.shape), scale, mode="wrap")
        field += wave / wave.std() * .51**i
    save("detail", field / field.std())


if __name__ == "__main__":
    alps()
    detail()
    global_dem()
