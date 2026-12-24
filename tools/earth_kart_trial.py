import time
import math


def exercise(game, call, command, status, capture, walk, look, pos, trace):
    def view(role):
        return command(role, "earth.kart")["details"]

    def pair():
        return {r: view(r) for r in "ab"}

    def key(role, name, down):
        call(role, "input.key", key=name, pressed=down)

    def tap(role, name):
        try:
            key(role, name, True)
        finally:
            key(role, name, False)

    def mark(name):
        data = pair()
        positions = {r: pos(r) for r in "ab"}
        trace.append(dict(stage=name, views=data, positions=positions))
        print(name, [(r,v["driver"],v["epoch"],v["ack"],v["shown"]["z"],v["region"],v["note"]) for r,v in data.items()],positions,flush=True)
        for r in "ab":
            capture(r, name)

    def seat(r, enter):
        target = r if enter else ""
        tap(r,"E")
        time.sleep(.6)
        mark(r+("enter" if enter else "leave"))
        game.wait(lambda: all(v["driver"]==target and v["rider"]==enter for v in pair().values()),"seat "+target,6)

    def drive(role, name, target):
        reverse = name=="S"
        start = view(role)
        peer = "b" if role=="a" else "a"
        records = []
        try:
            key(role,name,True)
            deadline = time.monotonic()+12
            while time.monotonic()<deadline:
                data = pair()
                records.append(data)
                row = data[role]
                if len(records)%8==1:
                    print("motion",role, row["seq"],row["ack"],row["region"],row["shown"]["z"],data[peer]["shown"]["z"],pos(role),flush=True)
                if (row["shown"]["z"]<=target if reverse else row["shown"]["z"]>=target):
                    break
                time.sleep(.08)
            else:
                raise AssertionError(records[-1])
        finally:
            key(role,name,False)
            key(role,"SPACE",True)
        game.wait(lambda: abs(view(role)["shown"]["s"])<.01,"brake")
        key(role,"SPACE",False)
        time.sleep(.7)
        mark(role+"stopped")
        trace.append(dict(drive=role,samples=records))
        assert all(v[role]["epoch"]==start["epoch"] and v[peer]["driver"]==role for v in records)
        stopped = pair()
        driver = stopped[role]
        assert 0 <= driver["local_us"] <= driver["visual_us"] < driver["ack_us"]
        assert all(row["builds"]==row["bodies"]==1 and row["crossings"]==start["crossings"]+1 for row in stopped.values())
        assert max(abs(driver["shown"][k]-stopped[peer]["shown"][k]) for k in ["x","z","s","h","q"])<.001
        assert abs(records[-1][peer]["shown"]["z"]-start["shown"]["z"])>5

    game.wait(lambda: all(v["serial"]>0 for v in pair().values()),"kart ready")
    mark("initial")
    start = view("a")["shown"]
    walk("a",start["x"]+1.6,start["z"])
    walk("b",start["x"]-1.6,start["z"])
    look("b",-1.5708,-.35)
    mark("near")
    seat("a",True)
    tap("b","E")
    time.sleep(.5)
    game.wait(lambda: view("b")["note"]=="Кресло занято","occupied notice",5)
    mark("occupied")
    assert view("a")["mine"] and not view("b")["mine"]
    tap("a","C")
    game.wait(lambda: view("a")["cabin"], "cabin")
    capture("a","cabin")
    tap("a","C")
    key("a","A",True)
    game.wait(lambda: view("b")["shown"]["r"]>.9, "steering")
    key("a","A",False)
    game.wait(lambda: abs(view("a")["shown"]["r"])<.001, "steering release")
    drive("a","W",21)
    assert status("a")["region_id"]=="region/user1/b"
    seat("a",False)
    z = view("b")["shown"]["z"]
    walk("b",view("b")["shown"]["x"]-1.6,z)
    seat("b",True)
    drive("b","S",17)
    assert status("b")["region_id"]=="region/user1/a"
    seat("b",False)
    z = view("b")["shown"]["z"]
    x = view("b")["shown"]["x"]
    wheel_x = x+.88
    walk("a",x+4.4,z+.87)
    tap("a","F4")
    def probe():
        return command("a","earth.houses")["details"]
    def click(button):
        try:
            call("a","input.pointer_button",x=472,y=265,button=button,pressed=True)
        finally:
            call("a","input.pointer_button",x=472,y=265,button=button,pressed=False)
    game.wait(lambda: probe()["probe"]==2,"probe")
    click("wheel_up")
    game.wait(lambda: probe()["probe"]==3,"heavy")
    p = pos("a")
    look("a",math.atan2(p["x"]-wheel_x,p["z"]-z-.87),-math.atan2(1.65-.435,p["x"]-wheel_x))
    capture("a","aim")
    click("left")
    time.sleep(1.3)
    print("impact",probe()["impact"],flush=True)
    game.wait(lambda: all(v["damage"]==1 for v in pair().values()),"damage sync",8)
    mark("damage")
    a,b = pair().values()
    assert a["damage"]==b["damage"]==1 and a["broken"]==b["broken"] and a["wheels"]==b["wheels"]<4
    # One original compilation plus the two new groups produced by the split.
    assert a["builds"]==b["builds"]==3 and a["bodies"]==b["bodies"]==2
    tap("b","E")
    game.wait(lambda: all(v["driver"]=="b" for v in pair().values()),"drive with three wheels")
    look("a",math.atan2(p["x"]-wheel_x,p["z"]-z+.87),-math.atan2(1.65-.435,math.hypot(p["x"]-wheel_x,p["z"]-z+.87)))
    click("left")
    game.wait(lambda: all(v["damage"]==2 and not v["driver"] for v in pair().values()),"disabled by rear wheel hit",8)
    time.sleep(.7)
    mark("destroyed")
    if game.regional:
        def two_wheels():
            meter = command("a", "fps status")["details"]["server"]
            return sum(side.get("items", {}).get("dynamic_fragments", 0)
                       for side in (meter, meter.get("outside", {}))) == 2
        game.wait(two_wheels, "two physical wheel groups", 6)
    for v in pair().values():
        assert not v["usable"] and not v["rider"] and v["wheels"]==2 and v["bodies"]==3 and v["builds"]==5
    for role in "ab":
        rows = [e for e in game.earth.events if e["event"]=="vehicle" and e["driver"]==role]
        assert {e["role"] for e in rows}=={"A","B"}
        assert len({e["epoch"] for e in rows if e["revision"]==0})==1
    for log in list(game.folder.glob("*/runtime.log")) + list((game.folder/"spatial").glob("*.log")):
        content = log.read_text(encoding="utf-8",errors="replace")
        assert not any(err in content for err in ("SCRIPT ERROR:","ERROR:","base not sent")), log
    print("KART_PAIR PASS",flush=True)
