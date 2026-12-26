"""Exercise factory and hull parts via the two-client passenger trial."""
import time


def exercise(game, car, pack, grid, equip, tap, click, aim, call, trace):
    x, z = car()["shown"]["x"], car()["shown"]["z"]
    full_mass = car()["mass_kg"]

    def select(slot):
        tap("5")
        aim(x, 0.7, z - 0.86)
        for _ in range(20):
            if grid()["slot"] == slot:
                return
            for pressed in (True, False):
                call("a", "input.key", key="RIGHT", alt=True, pressed=pressed)
            time.sleep(0.09)
        raise AssertionError((slot, grid()))

    def edit():
        rev = car()["grid_revision"]
        click()
        print("edit", rev, grid(), flush=True)
        game.wait(lambda: all(car(r)["grid_revision"] == rev + 1 for r in "ab"),
                  "both clients received revision " + str(rev + 1))
        trace.append({r: car(r) for r in "ab"})

    def remove(key):
        select("stock_" + key)
        edit()
        item = "item/earth/buggy/1/stock_" + key
        assert item in pack()["player"], pack()["player"]
        if key in ("battery", "seat"):
            assert all(not car(r)["usable"] for r in "ab")
        if key.startswith("wheel"):
            assert all(car(r)["wheels"] == 3 for r in "ab")
        return item

    def restore(item):
        equip(item, 6)
        tap("6")
        aim(x, 0.7, z - 0.86)
        assert grid()["placement"].get("factory_slot") == item.split("/")[-1], grid()
        edit()
        assert item not in pack()["hotbar"] and item not in pack()["player"]

    for part in ("battery", "seat", "nose"):
        item = remove(part)
        assert car()["mass_kg"] < full_mass
        restore(item)
        assert abs(car()["mass_kg"] - full_mass) < 0.01 and car()["usable"]

    wheel = remove("wheel_front_l")
    motor = remove("motor_front_l")
    restore(motor)
    restore(wheel)
    assert all(car(r)["wheels"] == 4 and car(r)["usable"] for r in "ab")
    for kind in ("panel", "beam"):
        item = "item/player/a/hull-" + kind
        equip(item, 6)
        tap("6")
        aim(x, 0.8, z - 1.1)
        tap("R")
        assert grid()["placement"], grid()
        edit()
        assert car()["mass_kg"] > full_mass
        select(car()["sockets"][0])
        edit()
        assert item in pack()["player"]
    print("GRID MODULES PASS")
