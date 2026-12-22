"""Exercise the normal controls and compare both observers after each shot."""
import time


def exercise(game, call, command, capture, walk, look, pos, trace):
    def key(role, code):
        try:
            call(role, "input.key", key=code, pressed=True)
        finally:
            call(role, "input.key", key=code, pressed=False)

    def button(name):
        try:
            call("a", "input.pointer_button", x=472, y=265, button=name, pressed=True)
        finally:
            call("a", "input.pointer_button", x=472, y=265, button=name, pressed=False)

    def state(role):
        return command(role, "earth.houses")["details"]

    def mode(n):
        game.wait(lambda: all(state(role)["probe"] == n for role in "ab") and state("a")["first_probe"] == (n >= 0), f"mode {n}", 9)
        assert state("a")["first_probe"] == (n >= 0) and not state("b")["first_probe"]

    def shoot(n, target, joules):
        button("left")
        game.wait(lambda: all(state(r)["impact"].get("id") == n for r in "ab"), f"shot {n}", 12)
        a, b = [state(r)["impact"] for r in "ab"]
        print(a, flush=True)
        trace.append({"impact": [a, b]})
        # The control channel stamps each recipient separately.
        def contact(packet):
            return {k: v for k, v in packet.items() if k != "server_sent_at_ms"}
        assert contact(a) == contact(b) and a["target"] == target and a["joules"] == joules
        assert all(state(r)["rounds"] == 0 for r in "ab")

    assert state("a")["operator"] and not state("b")["operator"]
    key("b", "F4")
    time.sleep(.45)
    mode(-1)
    key("a", "F4")
    mode(2)
    look("a", 0, -1.18)
    capture("a", "pistol")
    shoot(1, "soil", 43008)
    button("wheel_up")
    mode(3)
    time.sleep(.3)
    shoot(2, "soil", 67600)
    button("wheel_up")
    mode(0)
    button("wheel_up")
    mode(1)
    walk("b", -2.5, 1.2)
    look("b", .58, -.11)
    walk("a", -5, -1)
    look("a", 0, -.14)
    capture("a", "aim")
    capture("b", "observer")
    button("wheel_up")
    mode(2)
    shoot(3, "house", 43008)
    game.wait(lambda: all(state(r)["buildings"][0]["removed"] > 0 for r in "ab"), "brick damage")
    for r in "ab":
        capture(r, "breach")
    game.wait(lambda: all(state(r)["buildings"][0]["phase"] == 0 for r in "ab"), "settled", 70)
    rows = [state(r)["buildings"][0] for r in "ab"]
    assert rows[0] == rows[1] and rows[0]["hits"] == 1
    trace.append({"house": rows})
    key("a", "F3")
    game.wait(lambda: not state("a")["first_probe"], "spectator")
    button("left")
    time.sleep(.45)
    assert all(state(r)["impact"]["id"] == 3 for r in "ab")
    key("a", "F3")
    mode(2)
    key("a", "F4")
    mode(-1)
    for log in list(game.folder.glob("*/runtime.log")) + list((game.folder/"spatial").glob("*.log")):
        assert "ERROR:" not in log.read_text(encoding="utf8", errors="replace"), log
    print("EARTH_PROBE_PAIR PASS", flush=True)
