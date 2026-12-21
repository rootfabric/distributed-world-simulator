"""Measure persistence on actual M15 snapshots. Run from the project root."""
import csv
import struct
from pathlib import Path

ROOT = Path("artifacts/living")
DATES = (100000, 250000, 500000, 750000, 1000000)
PLANT = struct.Struct("<38i")
SOIL = struct.Struct("<38i")


def inspect(path, tick):
    blob = path.read_bytes()
    schema, _, current = struct.unpack_from("<3i", blob)
    assert schema == 1501 and current == tick
    offset = 80
    trees, bushes, grass = set(), set(), set()
    for tile in range(2500):
        index, count = struct.unpack_from("<ii", blob, offset)
        assert tile == index and 0 <= count <= 1024
        offset += 8
        for j in range(25):
            land = SOIL.unpack_from(blob, offset)
            if sum(land[7:11]) >= 5:
                grass.add(25 * tile + j)
            offset += SOIL.size
        for _ in range(count):
            plant = PLANT.unpack_from(blob, offset)
            kind, x, z = plant[:3]
            assert x // 4000 + z // 4000 * 50 == tile
            cell = 25 * tile + x // 800 % 5 + z // 800 % 5 * 5
            if kind > 6:
                bushes.add(cell)
            elif plant[5] >= 16 and plant[6] >= 500:
                trees.add(cell)
            offset += PLANT.size
    assert blob[offset:] == struct.pack("<i", -1)
    return grass - trees - bushes, bushes - trees, trees


def run(name):
    prefix = ROOT / ("m15-" + name)
    with prefix.with_suffix(".csv").open(encoding="utf-8-sig") as source:
        rows = {int(r["tick"]): r for r in csv.DictReader(source)}
    groups = []
    for tick in DATES:
        habitats = inspect(Path(f"{prefix}-{tick}.bin"), tick)
        assert [len(h) for h in habitats[:2]] == [int(rows[tick][key]) for key in ("meadow", "scrub")]
        groups.append(habitats)
    for label, patches in zip(("meadow", "scrub", "tall"), zip(*groups)):
        print(name, label, "first", len(patches[0]), "last", len(patches[-1]),
              "all_five", len(set.intersection(*patches)), "any", len(set.union(*patches)))


if __name__ == "__main__":
    for experiment in ("main", "healthy", "closed", "second"):
        run(experiment)
