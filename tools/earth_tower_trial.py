"""Live Earth controls only. Observe the same M3 collapse on both clients."""


def exercise(game, call, command, capture, walk, look, pos, trace):
    def state(role):
        return command(role, "earth.houses")["details"]

    def ready():
        for role in "ab":
            row = state(role)["buildings"][3:]
            if [s.get("material") for s in row] != ["stone", "concrete", "steel"]:
                return False
        return True

    def fire(number):
        try:
            call("a", "input.pointer_button", x=472, y=265, button="left", pressed=True)
        finally:
            call("a", "input.pointer_button", x=472, y=265, button="left", pressed=False)
        game.wait(lambda: all(state(r)["impact"].get("id")==number for r in "ab"), "impact", 25)
        impacts = [state(r)["impact"] for r in "ab"]
        print(impacts, flush=True)
        trace.append(dict(impacts=impacts))
        assert all(i["site"]==3 and i["joules"]==43008 for i in impacts)

    def same(n):
        rows = [state(r)["buildings"][3] for r in "ab"]
        if rows[0]!=rows[1] or rows[0]["hits"]!=n or rows[0]["phase"]:
            return False
        assert rows[0]["packed"]>0 and rows[0]["lost"]==5
        trace.append(dict(verified=rows))
        print("SAME", rows[0], flush=True)
        return True

    game.wait(ready, "new houses", 30)
    assert state("a")["buildings"]==state("b")["buildings"]
    for r in "ab":
        look(r,-1.41,.16)
        capture(r,"row")
    walk("b",15,10)
    look("b",-1.29,.19)
    walk("a",32,16)
    look("a",0,-.13)
    for pressed in (True,False):
        call("a","input.key",key="F4",pressed=pressed)
    game.wait(lambda: all(state(r)["probe"]==2 for r in "ab"), "probe", 12)
    for r in "ab":
        capture(r,"aim")
    fire(1)
    for r in "ab":
        capture(r,"fall")
    game.wait(lambda: same(1), "settled on both peers", 85)
    for r in "ab":
        capture(r,"rubble")
    look("a",0,-.04)
    fire(2)
    assert state("a")["impact"]["target"]=="debris"
    game.wait(lambda: same(2),"second hit on both peers",85)
    assert state("a")["buildings"]==state("b")["buildings"]
    for r in "ab":
        capture(r,"second")
    for log in list(game.folder.glob("*/runtime.log")) + list((game.folder/"spatial").glob("*.log")):
        assert "ERROR:" not in log.read_text(encoding="utf8",errors="replace"), log
    print("EARTH_TOWER_PAIR PASS",flush=True)
