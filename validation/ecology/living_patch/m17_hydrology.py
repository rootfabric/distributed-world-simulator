"""Independent M17 audit of water, soil, connectivity and forest persistence (Python 3, numpy)."""
import csv
from pathlib import Path
import sys

import numpy as np

ROOT = Path("artifacts/living")
DATES = (100000, 250000, 500000, 750000, 1000000)


def read(path, tick):
    data = np.memmap(path, dtype="<i4", mode="r")
    assert data[0] == 1701 and data[2] == tick
    soil = np.empty((10000, 25, 52), dtype=np.int32)
    trees = np.zeros((10000, 25), dtype=np.int32)
    bushes = trees.copy()
    off = 36
    for b in range(10000):
        ident, count = map(int, data[off:off+2])
        assert ident == b and 0 <= count <= 1024
        off += 2
        soil[b] = data[off:off+1300].reshape(25, 52)
        off += 1300
        if count:
            plants = np.asarray(data[off:off+count*38]).reshape(count, 38)
            kind, x, z = plants[:, :3].T
            assert (x//4000 + z//4000*100 == b).all()
            cells = x//800 % 5 + z//800 % 5 * 5
            high = (kind <= 6) & (plants[:, 5] >= 16) & (plants[:, 6] >= 500)
            trees[b] = np.bincount(cells[high], minlength=25)
            bushes[b] = np.bincount(cells[kind > 6], minlength=25)
        off += count*38
    assert off+1 == len(data) and data[-1] == -1

    def grid(arr):
        return arr.reshape(100, 100, 5, 5).transpose(0, 2, 1, 3).reshape(-1)
    return [grid(soil[:, :, i]) for i in range(52)], grid(trees), grid(bushes)


def network(land):
    downstream = land[36]
    ids = np.arange(250000)
    assert ((0 <= downstream) & (downstream < len(ids))).all()
    assert max(abs(ids % 500 - downstream % 500)) <= 1
    assert max(abs(ids // 500 - downstream // 500)) <= 1
    # 2^18 links suffice even on a path spanning the entire domain.
    sink = downstream.copy()
    for _ in range(18):
        sink = sink[sink]
    assert np.array_equal(downstream[sink], sink)
    assert ((sink % 500 == 0) | (sink % 500 == 499) |
            (sink // 500 == 0) | (sink // 500 == 499)).all()
    outlets = ids == downstream
    assert np.array_equal(np.bincount(sink, minlength=len(ids))[outlets], land[38][outlets])
    print("D8 PASS, outlets", outlets.sum(), "largest catchment ha", land[38].max()*.0256)


def audit(name):
    prefix = ROOT / ("m17-" + name)
    with prefix.with_suffix(".csv").open(encoding="utf-8-sig") as source:
        rows = {int(r["tick"]): {k: int(v) for k, v in r.items()
                               if k not in ("effectiveTrees", "effectiveBush")} for r in csv.DictReader(source)}
    assert len(rows) >= 100 and max(rows) == 1000000
    for r in rows.values():
        assert r["initial"] + r["rain"] == r["stored"] + r["exported"] + r["evaporation"]
        if name == "fixed":
            assert r["cut"] == r["fill"] == r["rerouted"] == 0
    series = []
    for tick in DATES:
        land, trees, shrubs = read(Path(f"{prefix}-{tick}.bin"), tick)
        if tick == DATES[0]:
            baseline = land[36].copy()
        network(land)
        delta = land[34] - land[44]
        print(tick, "changed links", (baseline != land[36]).sum(), "range cm", delta.min(), delta.max())
        assert (delta < 0).sum() == rows[tick]["cut"]
        assert (delta > 0).sum() == rows[tick]["fill"]
        assert (land[46] > 0).sum() == rows[tick]["springs"]
        for index, key in [(45,"groundwater"), (48,"reeds"), (49,"steppe"), (50,"aquatic")]:
            assert land[index].sum() == rows[tick][key]
        r = rows[tick]
        assert sum(land[i].sum() for i in (1, 37, 40, 45)) == r["stored"]
        assert land[43].sum() == 0
        meadow = (trees == 0) & (shrubs == 0) & (land[40] < 55) & (land[49] + sum(land[7:11]) >= 5)
        lakes = (land[39] >= 200) & (land[40] >= 200)
        rivers = (land[39] < 200) & (land[41] >= 850)
        flooded = land[40] >= 55
        riparian = (land[42] > 12) & (trees+shrubs > 0)
        for label, cells in zip(("meadow", "lakes", "channels", "flooded", "riparian"),
                                (meadow, lakes, rivers, flooded, riparian)):
            assert cells.sum() == r[label]
        series.append([meadow, lakes, rivers, flooded, riparian, trees > 0])
    for label, cells in zip(("meadow", "lakes", "rivers", "flooded", "riparian", "trees"), zip(*series)):
        print(name, label, "first", cells[0].sum(), "last", cells[-1].sum(),
              "all_five", np.logical_and.reduce(cells).sum(), "any", np.logical_or.reduce(cells).sum())
    print(name, "PASS", len(rows), "water balances, sediment and spatial checks")


if __name__ == "__main__":
    for experiment in sys.argv[1:] or ("main", "fixed", "unbound"):
        audit(experiment)
