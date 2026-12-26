"""Bake NASA POWER MERRA-2 climatology into an offline body-fixed grid."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import hashlib
import json
import tempfile

import numcodecs
import numpy as np
import requests

URL = "https://nasa-power.s3.us-west-2.amazonaws.com/merra2/spatial/power_merra2_climatology_spatial_utc.zarr/"
OUT = Path(__file__).resolve().parents[2] / "assets/planetary/earth_power_v1.bin"
CACHE = Path(tempfile.gettempdir()) / "planet-power-v1"


def fetch(key):
    path = CACHE / key
    if not path.exists():
        data = requests.get(URL + key, timeout=45)
        data.raise_for_status()
        path.parent.mkdir(parents=True, exist_ok=True)
        partial = path.with_name(path.name + ".part")
        partial.write_bytes(data.content)
        partial.replace(path)
    return path.read_bytes()


def read(key):
    name = key.split("/")[0]
    spec = metadata[name + "/.zarray"]
    raw = numcodecs.get_codec(spec["compressor"]).decode(fetch(key))
    for codec in reversed(spec["filters"] or []):
        raw = numcodecs.get_codec(codec).decode(raw)
    return np.frombuffer(raw, dtype=spec["dtype"]).reshape(spec["chunks"]).squeeze()


if __name__ == "__main__":
    metadata = json.loads(fetch(".zmetadata"))["metadata"]
    keys = ["lat/0", "lon/0", "time/0"]
    keys += [f"{k}/12.0.0" for k in ("T2M", "RH2M", "PRECTOTCORR", "GWETROOT")]
    keys += [f"T2M/{i}.0.0" for i in range(12)]
    with ThreadPoolExecutor(6) as pool:
        lat, lon, time, temp, rh, precip, root, *months = pool.map(read, keys)
    np.testing.assert_allclose(lat, np.arange(-90, 90.5, 0.5), atol=1e-9)
    np.testing.assert_allclose(lon, np.arange(-180, 180, 0.625), atol=1e-9)
    np.testing.assert_array_equal(time, np.arange(1, 14))
    attrs = metadata[".zattrs"]
    if (attrs["time_coverage_start"][:4], attrs["time_coverage_end"][:4]) != ("2001", "2020"):
        raise ValueError("Climate baseline changed")
    for k, unit in zip(("T2M", "RH2M", "PRECTOTCORR", "GWETROOT"), ("C", "%", "mm/day", "1")):
        if metadata[k + "/.zattrs"]["units"] != unit:
            raise ValueError(k)
    channels = [temp, rh, precip, np.nan_to_num(root, nan=-1.0),
                np.min(months, axis=0), np.max(months, axis=0)]
    grid = np.rint(np.stack(channels, axis=-1).astype("float64") * 100)
    if not np.isfinite(grid).all() or np.abs(grid).max() > 32767:
        raise ValueError("Unexpected range or missing data")
    data = grid.astype("<i2").tobytes()
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_bytes(data)
    print(OUT.name, len(data), hashlib.sha256(data).hexdigest())
