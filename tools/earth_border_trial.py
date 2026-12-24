"""LIVE.2 checks at the south edge of the range, using normal player actions."""
import math
import time


def _aim(status, command, look, point):
    x, y, z = point
    p = status("a")["local_player"]["position"]
    yaw = math.atan2(p["x"]-x, p["z"]-z)
    pitch = -.4
    for _ in range(4):
        look("a", yaw, pitch)
        eye = command("a", "earth.spectator")["details"]["camera"]
        pitch = math.atan2(y-eye[1], math.hypot(eye[0]-x, eye[2]-z))


def cut_ribbon(game, status, command, look, capture):
    key = "tape/102"
    _aim(status, command, look, (-6, 1.01, 20))
    capture("a", "ribbon")
    result = command("a", "player.primary")
    assert result["success"], result
    time.sleep(.9)
    print("swing", command("a", "earth.houses")["details"]["swing"], flush=True)
    game.wait(lambda: all(command(r, "earth.spectator")["details"]["fixture_damage"].get(key) == 1
                          for r in "ab"), "cut "+key, 5)


def exercise(game, call, command, status, capture, walk, look, trace):
    def cmd(line, role="a"):
        result = command(role, line)
        assert result["success"], (role, line, result)
        return result.get("details", {})

    def grip(role="a"):
        return cmd("character.grip", role)

    def region(role, side, crossings):
        s = status(role)
        assert s["region_id"] == "region/user1/" + side and s["seam_crossings"] == crossings
        point = s["local_player"]["position"]
        print(role, side, crossings, point, flush=True)
        trace.append(dict(actor=role, region=side, crossings=crossings, position=point))

    def act(line, role="a"):
        revision = grip(role)["revision"]
        cmd(line, role)
        game.wait(lambda: all(grip(r)["revision"] == revision+1 for r in "ab"), role+" "+line, 8)

    def isolated(line, owner):
        if not game.regional:
            return act(line)
        import psutil
        peer = psutil.Process(game.processes["server" if owner=="A" else "server-A"].pid)
        folder = game.folder / ("server-A" if owner=="A" else "server") / "world" / ("regional-"+owner)
        def saved():
            return max((p.stat().st_mtime_ns for p in folder.glob("state-*.bin")), default=0)
        game.wait(lambda: cmd("fps status")["server"]["region"] == owner, "inventory owner "+owner)
        peer.suspend()
        try:
            before = saved()
            act(line)
            assert saved() > before, owner
            print("LOCAL M4", owner, line, flush=True)
        finally:
            peer.resume()

    crate = "item/grip/crate/1"
    lamp = "item/grip/lamp/1"
    shovel = "item/grip/shovel/1"

    def check_item(item, owner, damage=0, lit=False):
        def matches():
            for r in "ab":
                row = grip(r)["items"][item]
                if (row["owner"], row["world"], row["damage_hits"], row["lit"]) != (owner, not owner, damage, lit):
                    return False
            return True
        game.wait(matches, f"{item} owner={owner} damage={damage} lit={lit}", 7)
        trace.append(dict(item=item, owner=owner, damage=damage, lit=lit))

    def target(item, after_hit=False):
        # A struck crate can keep rocking without entering physics sleep.
        # For pickup require two consistent positions across both clients.
        previous = None

        def ready():
            nonlocal previous
            rows = [grip(r)["items"][item] for r in "ab"]
            if not all(row.get("mm") for row in rows):
                return False
            if not after_hit:
                return all(row.get("rest") for row in rows) and rows[0]["mm"] == rows[1]["mm"]
            points = [row["mm"] for row in rows]
            still = (previous is not None and math.dist(*points) <= 20
                     and all(math.dist(a,b) <= 20 for a,b in zip(points,previous))
                     and all(row["strikes"] == 1 and row["speed_mm"] <= 50 for row in rows))
            previous = points
            return still

        game.wait(ready, "position "+item, 18)
        point = [v/1000 for v in grip()["items"][item]["mm"]]
        print(item, "target", point, flush=True)
        _aim(status, command, look, point)
        return point

    def gone(item):
        assert all(item not in grip(r)["items"] for r in "ab"), item

    def dig(number):
        look("a", -math.pi/2, -.72)
        cmd("player.primary")
        game.wait(lambda: all(cmd("earth.dig", r)["revision"] == number for r in "ab"), "dig "+str(number))
        a, b = [cmd("earth.dig", r) for r in "ab"]
        assert a["geometry"] and a["geometry"] == b["geometry"] and a["last"] == b["last"]
        trace.append(dict(dig=number, geometry=a["geometry"], last=a["last"]))

    def key(name):
        for pressed in (True, False):
            call("a", "input.key", key=name, pressed=pressed)

    act("inventory.hotbar.select 3")
    act("inventory.hotbar.select 4", "b")
    # Cut the ribbon from outside the range. Before the fix M3 ignored
    # the swing here, even though the same actor could cut it from inside.
    walk("a", -6, 21.75)
    region("a", "b", 1)
    cut_ribbon(game, status, command, look, capture)

    walk("a", -5, 0)
    region("a", "a", 2)
    look("a", 0, -.55)
    act("character.grip pickup "+lamp)
    isolated("character.grip toggle","B")
    act("character.grip pickup "+shovel)
    act("inventory.hotbar.select 3")
    target(crate)
    act("player.primary")
    check_item(crate, "", 1)
    point = target(crate, after_hit=True)
    if math.hypot(point[0]+5, point[2]) > 2.7:
        walk("a", point[0], point[2]+1.7)
        _aim(status, command, look, point)
    act("character.grip pickup "+crate)
    check_item(crate, "a", 1)

    # Carry damage across the seam, then pass the same item back and forth
    # between two players standing on opposite sides.
    walk("a", -6, 21)
    walk("b", -6, 19)
    region("a", "b", 3)
    region("b", "a", 0)
    check_item(shovel, "a")
    check_item(lamp, "a", lit=True)
    check_item(crate, "a", 1)
    look("a", 0, -.15)
    look("b", math.pi, -.15)
    act("character.grip give b")
    check_item(crate, "b", 1)
    act("character.grip give a", "b")
    check_item(crate, "a", 1)
    walk("a", -6, 24)
    look("a", math.pi, -.5)
    act("character.grip drop")
    check_item(crate, "", 1)
    isolated("inventory.hotbar.select 3","A")
    point = target(crate)
    assert point[2] > 20
    capture("a", "damaged")
    act("player.primary")
    gone(crate)
    capture("a", "destroyed")

    # The shovel edits matter on both servers. The burning lamp survives
    # a round trip, then crosses the seam independently in free flight.
    act("inventory.hotbar.select 5")
    if game.regional:
        import psutil
        other = psutil.Process(game.processes["server"].pid)
        other.suspend()
        try:
            dig(1)
            assert sum(p.stat().st_size for p in (game.folder / "excavation-region-A").glob("*.v1")) == 6
            assert not list((game.folder / "excavation").glob("*.v1"))
        finally:
            other.resume()
    else:
        dig(1)
    walk("b", 2, 16)
    walk("a", -6, 16)
    region("a", "a", 4)
    check_item(lamp, "a", lit=True)
    check_item(shovel, "a")
    gone(crate)
    dig(2)
    act("inventory.hotbar.select 4")
    walk("a", -6, 19.1)
    look("a", math.pi, -.18)
    act("character.grip throw")
    check_item(lamp, "", lit=True)
    point = target(lamp)
    assert point[2] > 20.25, point
    region("a", "a", 4)
    walk("a", -6, point[2]+1.8)
    region("a", "b", 5)
    key("F4")
    game.wait(lambda: all(cmd("earth.houses", r)["probe"] == 2 for r in "ab"), "F4 outside")
    target(lamp)
    capture("a", "lamp")
    act("player.primary")
    gone(lamp)
    assert all(cmd("earth.houses", r)["impact"]["object_id"] == lamp for r in "ab")
    key("F4")
    walk("a", -6, 16)
    region("a", "a", 6)
    gone(crate)
    gone(lamp)
    check_item(shovel, "a")

    if game.regional:
        for folder in ("excavation", "excavation-region-A"):
            assert sum(p.stat().st_size for p in (game.folder / folder).glob("*.v1")) == 6, folder
    else:
        assert [e["role"] for e in game.earth.events if e["event"] == "earth_cut"] == ["A", "B"]
    hits = [e for e in game.earth.events if e["event"] == "region_item" and
            e["operation"].startswith(("operation/earth/strike/", "operation/earth/probe/"))]
    if game.regional:
        for role, commands in (("server", ["strike"]), ("server-A", ["strike", "probe"])):
            log = (game.folder / role / "runtime.log").read_text(errors="replace")
            actual = [line.split("operation/earth/")[1].split("/")[0] for line in log.splitlines()
                      if line.startswith("[region-graph] commit ") and "operation/earth/" in line]
            assert actual == commands, (role, actual)
    else:
        assert [e["role"] for e in hits if e["success"]] == ["B", "A", "A"], hits
    for side in "AB":
        assert any(e["event"] == "presence" and e["actor"] == "a" and e["role"] == side
                   and set(e["carried"]) == {crate, shovel, lamp, "item/player/a/shovel"} for e in game.earth.events)
    digest = status("a")["item_graph_checksum"]
    assert digest and digest == status("b")["item_graph_checksum"]
    game.check()
    print("EARTH_BORDER_PASS", game.head, digest, flush=True)
