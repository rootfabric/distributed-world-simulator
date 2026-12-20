"""Durable, fixed-size shelf pages. Exercise the page boundary on real workers."""
import array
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
    visits, peaks, bots, gaps = set(), {}, set(), []
    for role, log in logs.items():
        for line in log.splitlines():
            if line.startswith("PAGE "):
                _, p, index, total, resident = line.split()
                i=int(index)
                require(int(p[1:])==i//10+1 and int(total)==1_000_000*i+500500,"page checksum",line)
                visits.add(i)
                peaks[role]=max(peaks.get(role,0),int(resident))
            elif line.startswith("BOT_COMPLETE "):
                _, p, epoch, count, delay = line.split()
                require(p not in bots and int(epoch)>=11 and int(count)==10,"trip",line)
                bots.add(p)
                gaps.append(int(delay))
    require(visits==set(range(1000)) and len(bots)==100 and set("CDEF")<=set(peaks),"coverage",len(bots),len(visits),peaks)
    require("SPLIT " in logs["gateway"] and "MERGE 100" in logs["gateway"],"balance")
    require((out/"stock.bin").stat().st_size==8000000,"store")
    return dict(buildings=100,rooms=len(visits),items=1000000,clients=len(bots),
                pivots=logs["gateway"].count("PIVOT "),peak_pages_by_process=peaks,
                end_resident_pages=0,max_sample_gap_ms=max(gaps))
