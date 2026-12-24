"""Two rendered clients, real typed commands, authoritative edits, isolated save."""
import time
from live2.live2_automation_client import request


def exercise(game, call, command, capture, walk, look, pos, act, trace):
    def houses(role):
        return command(role, "earth.houses")["details"]

    def soil(role):
        return command(role, "earth.dig")["details"]

    def key(role, name, shift=False):
        try:
            call(role, "input.key", key=name, pressed=True, shift=shift)
        finally:
            call(role, "input.key", key=name, pressed=False, shift=shift)

    def click(role):
        for pressed in (True, False):
            call(role, "input.pointer_button", x=472, y=265, button="left", pressed=pressed)

    def changed():
        a, b = (houses(r)["buildings"][0] for r in "ab")
        return a == b and a["hits"] and a["removed"] and not a["moving"] and not a["phase"]

    def strike():
        look("b", 0, -.2)
        click("b")
        game.wait(changed, "both see damaged house", 38)
        return houses("a")["buildings"][0]

    def dig():
        look("a", 0, -1.41)
        click("a")
        game.wait(lambda: all(soil(r)["revision"] == 1 for r in "ab"), "new cut on both")
        game.wait(lambda: pos("a")["y"] < -.2, "player below grade")
        a, b = (soil(r) for r in "ab")
        assert a["geometry"] and a["geometry"] == b["geometry"]
        return a["geometry"]

    def reset(scope, opener):
        previous = houses("a")["reset"]
        key("a", opener)
        time.sleep(.25)
        # Use the real LineEdit. No command should run before Enter.
        prefix, directions = {
            "buildings": ("rese", [False, False, False]),
            "voxels": ("reset v", [False]),
            "all": ("reset ", [True, False]),
        }[scope]
        for letter in prefix:
            key("a", "SPACE" if letter == " " else letter.upper())
        for reverse in directions:
            key("a", "TAB", shift=reverse)
        assert all(houses(r)["reset"] == previous for r in "ab")
        capture("a", scope+"-input")
        key("a", "ENTER")
        game.wait(lambda: all(houses(r)["reset"].get("scope") == scope and
                              houses(r)["reset"] != previous for r in "ab"), "reset "+scope, 10)
        capture("a", scope+"-reply")
        key("a", "ESC")
        time.sleep(.5)
        a, b = (houses(r) for r in "ab")
        assert a["reset"] == b["reset"] and a["buildings"] == b["buildings"]
        if scope != "voxels":
            assert all(not any(h[k] for k in ("hits","removed","broken_joints","moving","packed","lost"))
                       for h in a["buildings"])
        if scope != "buildings":
            game.wait(lambda: abs(pos("a")["y"]) < .02, "player returned to ground")
            for role in "ab":
                s = soil(role)
                assert not any(s[k] for k in ("revision","geometry","cuts","tiles","pages","last")), s
            assert not list(game.terrain_folder().glob("*.v1"))
        for role in "ab":
            assert command(role, "character.grip")["details"]["items"]["item/grip/shovel/1"]["owner"] == "a"
            capture(role, scope)
        trace.append(dict(reset=a["reset"], buildings=a["buildings"], soil=soil("a"), player=pos("a")))

    for r, line, error in (("b","reset all","RESET_DENIED"),("a","reset invalid","RESET_BAD_SCOPE")):
        reply = request(game.ports[r], game.token, "command.execute", {"line":line}, 8)
        assert not reply["ok"] and reply["error_code"] == error, reply
    key("b", "F1")
    for letter in "RESE":
        key("b", letter)
    key("b", "TAB")
    key("b", "TAB", shift=True)
    capture("b", "reverse-choice")
    key("b", "ENTER")
    capture("b", "denied")
    key("b", "ESC")
    assert not houses("a")["reset"] and not houses("b")["reset"]
    act("a", "pickup shovel", "a")
    walk("a", -5, 6)
    cut = dig()
    walk("b", -5, -6.1)
    strike()
    reset("buildings", "F1")
    assert all(soil(r)["geometry"] == cut for r in "ab")
    damaged = strike()
    reset("voxels", "BACKQUOTE")
    assert all(houses(r)["buildings"][0] == damaged for r in "ab")
    dig()
    key("a", "F3")
    time.sleep(.5)
    before = command("a", "earth.spectator status")["details"]
    assert before["active"]
    reset("all", "F1")
    after = command("a", "earth.spectator status")["details"]
    assert after["active"] and before["camera"] == after["camera"], (before, after)
    key("a", "F3")
    time.sleep(.5)
    assert len(list(game.folder.glob(game.terrain_folder().name + ".backup-*"))) == 2
    dig()
    strike()
    game.check()
    for log in list(game.folder.glob("*/runtime.log")) + list((game.folder/"spatial").glob("*.log")):
        assert "ERROR:" not in log.read_text(encoding="utf-8", errors="replace"), log
    print("EARTH_RESET PASS", flush=True)
