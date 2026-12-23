"""Two active drivers. Only ordinary LIVE2 input, never inject poses or damage."""
import time


def exercise(game, call, command, status, capture, walk, look, pos, trace):
    def read(r):
        return command(r,"earth.kart")["details"]["fleet"]

    def both():
        return {r:read(r) for r in "ab"}

    def key(k,pressed):
        for r in "ab":
            call(r,"input.key",key=k,pressed=pressed)

    def mark(stage):
        rows = both()
        trace.append(dict(stage=stage, cars=rows,players={r:pos(r) for r in "ab"}))
        print(stage, [[(c["vehicle"],c["driver"],round(c["shown"]["x"],3),c["damage"],c["bodies"],c["ack"]) for c in cars] for cars in rows.values()],flush=True)
        for r in "ab":
            capture(r,stage)
        return rows

    def equal(rows):
        for a,b in zip(rows["a"],rows["b"]):
            for k in ("vehicle","driver","epoch","broken","groups","damage","wheels","bodies","builds","crash","landed"):
                assert a[k]==b[k],(k,a[k],b[k])
            for k in ("s","x","z","q","h","side"):
                assert abs(a["shown"][k]-b["shown"][k])<.001,k

    game.wait(lambda: all(v["serial"] for cars in both().values() for v in cars),"replicas ready",12)
    game.wait(lambda: all(command(r,"earth.kart")["details"]["avatars"] for r in "ab"), "avatars ready",30)
    time.sleep(1)
    initial = mark("spawn_duel")
    key("E",True)
    key("E",False)
    game.wait(lambda: all(v["driver"]==r and v["rider"] and v["ack"]>=12 for cars in both().values() for r,v in zip("ab",cars)), "drivers",20)
    start = mark("drivers")
    assert all(start[r][i]["mine"] and not start[r][1-i]["mine"] for i,r in enumerate("ab"))
    samples = []
    key("W",True)
    try:
        until = time.monotonic()+6
        while time.monotonic()<until:
            data = both()
            samples.append(data)
            if any(v["crash"] for cars in data.values() for v in cars):
                break
            time.sleep(.035)
    finally:
        key("W",False)
        key("SPACE",True)
    trace.append(dict(samples=samples))
    game.wait(lambda: all(c["crash"] and abs(c["shown"]["s"])<.001 for cars in both().values() for c in cars), "impact",16)
    time.sleep(.7)
    key("SPACE",False)
    after = mark("impact")
    equal(after)
    print("crash",after["a"][0]["crash"],flush=True)
    for i,r in enumerate("ab"):
        v = after[r][i]
        assert v["crash"]["drivers"]==["a","b"] and v["crash"]["id"]==1
        assert v["damage"]>0 and v["broken"]>0 and v["bodies"]>1 and v["driver"]==r
        assert 0<=v["visual_us"]<v["ack_us"] and v["rebases"]>=1
        assert any(abs(row[r][1-i]["shown"]["s"])>1 for row in samples)
    key("S",True)
    try:
        game.wait(lambda: all(read(r)[i]["travel_m"]>35 for i,r in enumerate("ab")), "outside strip",18)
    finally:
        key("S",False)
        key("SPACE",True)
    game.wait(lambda: all(abs(c["shown"]["s"])<.001 for cars in both().values() for c in cars),"stopped",8)
    key("SPACE",False)
    time.sleep(.7)
    end = mark("travel")
    equal(end)
    for i,r in enumerate("ab"):
        v = end[r][i]
        assert v["crash"]["id"]==1 and v["damage"]==after[r][i]["damage"]
        assert v["landed"]==v["bodies"]-1 and v["travel_m"]>=35
        assert abs(pos(r)["x"]-v["shown"]["x"])<.1
    key("E",True)
    key("E",False)
    game.wait(lambda: all(not c["driver"] and not c["rider"] for cars in both().values() for c in cars),"released",8)
    equal(mark("exit"))
    for log in list(game.folder.glob("*/runtime.log"))+list((game.folder/"spatial").glob("*.log")):
        content = log.read_text(encoding="utf8",errors="replace")
        assert "ERROR:" not in content and "SCRIPT ERROR" not in content and "above the MTU" not in content,log
    print("DUEL_PASS",flush=True)
