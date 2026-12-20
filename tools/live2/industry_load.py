"""Durable, fixed-size shelf pages. Exercise the page boundary on real workers."""
import array
import json
import sys
from .industry_audit import require


def populate(out):
    with (out / "stock.bin").open("wb") as writer:
        for page in range(1000):
            items = array.array("q",range(page*1000+1,page*1000+1001))
            if sys.byteorder!="little":
                items.byteswap()
            items.tofile(writer)


def audit(logs,out,args):
    workers = set("ABCDEF")
    players = {f"P{i}" for i in range(1, 101)}
    routes = {p: [] for p in players}
    epochs, gaps, visits = {}, [], set()
    peaks = dict.fromkeys(workers, 0)
    opened = {role: {} for role in workers}
    page_count = cold_count = 0
    for role, log in logs.items():
        for line in log.splitlines():
            if line.startswith("PAGE "):
                _, p, index, total, resident = line.split()
                i = int(index)
                require(role in workers and p in players and int(p[1:]) == i//10+1
                        and int(total) == 1_000_000*i+500500, "page checksum", line)
                require(p not in opened[role], "page overwrite", role, line)
                opened[role][p] = i
                require(len(opened[role]) == int(resident), "residency", role, line)
                peaks[role] = max(peaks[role], int(resident))
                visits.add(i)
                page_count += 1
            elif line.startswith("COLD "):
                _, p = line.split()
                require(role in workers and p in opened[role], "unexpected eviction", role, p)
                del opened[role][p]
                cold_count += 1
            elif line.startswith("PIVOT "):
                _, p, owner, epoch, seq, delay = line.split()
                require(role == "gateway" and p in players and owner in workers, "pivot", line)
                route = routes[p]
                require(int(epoch) == len(route)+2 and (not route or int(seq) > route[-1][1]),
                        "epoch or step gap", line)
                route.append((owner, int(seq)))
            elif line.startswith("BOT_COMPLETE "):
                _, p, epoch, count, delay = line.split()
                require(p in players and p not in epochs and int(count) == 10, "trip", line)
                epochs[p] = int(epoch)
                gaps.append(int(delay))
    require(visits == set(range(1000)) and epochs.keys() == players and all(peaks[k] for k in "CDEF"),
            "coverage", len(epochs), len(visits), peaks)
    for p, route in routes.items():
        owners = "".join(owner for owner, _ in route)
        pool = "".join("CDEF"[(int(p[1:])-1+j) % 4] for j in range(10))
        require(epochs[p] == len(route)+1 and owners == "B"+pool+"BA", "route", p, epochs[p], owners)
    require("SPLIT " in logs["gateway"] and "MERGE 100" in logs["gateway"], "balance")
    require((out/"stock.bin").stat().st_size == 8000000, "store")
    snapshot = json.loads((out/"world.json").read_bytes())
    require(snapshot["layout"] == 2 and snapshot["completed"] == 100 and snapshot["active"] == 0
            and workers == snapshot["servers"].keys(), "final census", snapshot)
    resident = sum(map(len, opened.values()))
    require(resident == 0 and page_count == cold_count, "eviction", opened)
    for role, rec in snapshot["servers"].items():
        require(rec["resident"] == len(opened[role]) and rec["peak"] == peaks[role], "worker census", role)
    return dict(buildings=100, rooms=len(visits), items=1000000, clients=len(epochs),
                pivots=sum(map(len, routes.values())), peak_pages_by_process=peaks,
                opened_pages=page_count, evictions=cold_count, end_resident_pages=resident,
                max_sample_gap_ms=max(gaps))
