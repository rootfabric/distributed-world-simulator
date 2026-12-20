"""Offline reconstruction of both personal streams, movement and production."""
import json
import math


def require(value, *what):
    if not value:
        raise AssertionError(what)


def records(log, key):
    return [json.loads(line[len(key)+1:]) for line in log.splitlines()
            if line.startswith(key+" ") and line.endswith(("]", "}"))]


def sight(a, b, closed):
    ax, az, bx, bz = *a, *b
    for z in (-2.4, -5.9, -9.8):
        if (az < z) == (bz < z):
            continue
        x = ax+(bx-ax)*(z-az)/(bz-az)
        if not 24 <= x <= 29:
            continue
        if z == -9.8 or not (26.65 <= x <= 28.55 or (abs(x-25)<.84 and (z != -2.4 or not closed))):
            return False
    for x in (24,29):
        if (ax < x) != (bx < x) and -9.8 <= az+(bz-az)*(x-ax)/(bx-ax) <= -2.4:
            return False
    return True


def audit(logs, out, args):
    gw = logs["gateway"]
    cuts = {r[0]:r for r in records(gw,"CUT")}
    events = records(gw,"DOMAIN")
    active = [r["domain"]+":"+r["detail"] for r in events if r["event"]=="active"]
    if args.one:
        require(set(active)=={"hall:A","shop:A","grid:A"},"one",active)
    else:
        for target in ("hall:D","shop:E","grid:F"):
            require(target in active and target.split(":")[0]+":A" in active[active.index(target):],"split/merge",target,active)
    if args.fault in ("prepare", "active", "collect"):
        role = "F" if args.fault == "active" else "E"
        event = "aborted" if args.fault == "prepare" else "restore"
        require("FAULT " in logs[role] and "REJOIN_SERVER "+role in gw and
                any(e["event"] == event and e["detail"] == role for e in events), "fault recovery")
        if args.fault == "collect":
            require(logs[role].count("FAULT COLLECT P1 8") == 1 and gw.count("ACTION P1 8 collect OK ") == 1,
                    "unacknowledged pickup replay")
    if args.fault=="slow":
        mark=next(e["ms"] for e in events if e["event"]=="prepare" and e["detail"]=="F")
        done=next(e["ms"] for e in events if e["event"]=="active" and e["detail"]=="F")
        require(done-mark>=850,"no delay")
    p1,p2=({f[0]:f for f in records(logs[p],"VIEW")} for p in ("P1","P2"))
    common=sorted(p1.keys() & p2.keys() & cuts.keys())
    require(len(common)>900 and common==list(range(min(cuts),common[-1]+1)),"missing views")
    previous = {}
    require(min(p1)==min(p2)==min(cuts), "initial cut")
    hidden = watched = max_gap = copied = background = 0
    before=0
    for tick in common:
        c,a,b=cuts[tick],p1[tick],p2[tick]
        require(before<=c[4]<=16 and c[5]==c[4]*3,"production",tick)
        if c[8]=="BACKGROUND":
            background += c[4]-before
        before=c[4]
        if c[7]:
            hidden+=1
            require(a[7]==b[7]==-1 and "plant/generator" not in b[8],"closed door",tick)
        if "plant/hall" in a[8]:
            visible = sight(a[5:7], b[5:7], c[7])
            require(a[7]==(b[1] if visible else -1) and b[7]==(a[1] if visible else -1),"portal",tick,a,b)
        if c[2] and a[4]=="shop" and a[5]<26 and a[6]<-7:
            require("plant/machine" in a[8] and "plant/lamp" in a[8] and "plant/bin" in a[8], "lost fixture",tick)
        if "plant/machine" in b[8] and a[3]!=b[3]:
            watched+=1
        copied+=sum(c[9].values())
        for who,f in enumerate((a,b)):
            require(len(set(f[8]))==len(f[8]),"duplicate")
            require(f[16] or f[4] != "ship", "passenger lost ferry", tick, f)
            if f[16]:
                require(abs(f[14]-min(180, f[15])/10) < .000001, "misaligned ferry", tick, f)
            old=previous.get(who,f)
            delta=f[1]-old[1]
            require(delta in (0,1) and math.dist(old[5:7],f[5:7])<=.150001*delta,"jump",tick,f,old)
            require(f[2]-old[2]==int(f[3]!=old[3]),"epoch",tick)
            max_gap=max(max_gap,f[13]-old[13])
            previous[who]=f
    actions = [line.split() for line in gw.splitlines() if line.startswith("ACTION ")]
    require(all(e[4]=="OK" for e in actions) and [e[3] for e in actions]==
            "build generator lamp door door machine load collect drop drop collect".split(),"commands",actions)
    require(hidden>10 and copied>0 and background>0 and (args.one or watched>0),"visibility or idle",hidden,copied,background,watched)
    require(any(c[8]=="SLEEP" and c[4]==16 for c in cuts.values()),"sleep")
    require(any(f[4]=="shop" for f in p1.values()) and any(f[9]==1 for f in p1.values()),"shop pickup")
    require(a[9:12]==[0,16,16] and b[9:12]==[0,48,0] and c[2:7]==[0,0,16,48,20] and any(row[6]==110 for row in cuts.values()),"balance",a,b,c)
    require("DOCK " in gw and all("TOUR_COMPLETE" in logs[p] for p in ("P1","P2")),"arrival")
    if args.graphics:
        for p in ("P1","P2"):
            require("MODEL P1 QUATERNIUS_" in logs[p] and "MODEL P2 QUATERNIUS_" in logs[p],"models")
        for image in ("P1-workshop.png", "P2-observer.png"):
            if not args.one:
                require((out/image).stat().st_size>4096, "viewport", image)
    result=dict(ticks=len(common),pivots=gw.count("PIVOT "),max_receive_gap_ms=max_gap,closed_ticks=hidden,
                observed_machine=watched,background_kits=background,produced=c[4],activations=active)
    if args.fault=="slow":
        first_tick=next(e["tick"] for e in events if e["event"]=="prepare" and e["detail"]=="F")
        last_tick=next(e["tick"] for e in events if e["event"]=="active" and e["detail"]=="F")
        progressing=[f for f in p1.values() if first_tick < f[0] < last_tick]
        require(len({f[1] for f in progressing})>=10,"other actors stalled")
        positions = {tuple(f[5:7]) for f in p2.values() if first_tick < f[0] < last_tick}
        require(len(positions) >= 5, "other player did not move", len(positions))
        result.update(delay_ms=done-mark, player_steps=len({f[1] for f in progressing}),
                      observer_positions=len(positions))
    return result
