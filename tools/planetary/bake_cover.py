"""Aggregate ESA WorldCover 2020 fractions from geodata at 30 arcseconds."""
import hashlib
from pathlib import Path
import tempfile
import zlib

import numpy as np
import rasterio
import requests

BASE = "https://geodata.ucdavis.edu/geodata/landuse/"
OUT = Path(__file__).resolve().parents[2] / "assets/planetary/earth_cover_v1.bin"


def aggregate(name):
    path = Path(tempfile.gettempdir()) / f"WorldCover_{name}_30s.tif"
    if not path.exists():
        with requests.get(BASE + path.name, stream=True, timeout=90) as response:
            response.raise_for_status()
            partial = path.with_suffix(".part")
            with partial.open("wb") as dest:
                for block in response.iter_content(1024 * 1024):
                    dest.write(block)
            partial.replace(path)
    result = np.full((1440, 3600), 255, dtype=np.uint8)
    with rasterio.open(path) as src:
        np.testing.assert_allclose(src.bounds, [-180, -60, 180, 84])
        if src.shape != (17280, 43200) or src.crs.to_epsg() != 4326:
            raise ValueError("Unexpected WorldCover grid")
        for y in range(0, 1440, 10):
            tile = src.read(1, window=((y * 12, y * 12 + 120), (0, 43200)))
            cells = tile.reshape(10, 12, 3600, 12)
            count = np.isfinite(cells).sum(axis=(1, 3))
            total = np.nansum(cells, axis=(1, 3), dtype=np.float64)
            mean = total / np.maximum(count, 1)
            if mean.min() < 0 or mean.max() > 1.00001:
                raise ValueError("Unexpected land fraction")
            result[y:y + 10] = np.where(count, np.rint(mean * 100), 255)
    return result


if __name__ == "__main__":
    raw = np.stack([aggregate(name) for name in ("trees", "bare", "snow")], axis=-1).tobytes()
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_bytes(zlib.compress(raw, 9))
    print(OUT.name, OUT.stat().st_size, hashlib.sha256(raw).hexdigest())
