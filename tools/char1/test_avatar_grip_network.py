"""Real M4 transfers through the Earth LIVE.2 bridge with two renderer processes."""
import math
import time
from test_avatar_motion_network import (
    call, capture, command, connect, events, execute, player, wait_for,
)


def state(role):
    return command(role, "character.grip")["details"]


def action(role, text, rejection=""):
    sent = command(role, "player.interact" if text == "interact" else "character.grip " + text)
    assert sent["success"], sent

    def finished():
        last = state(role)["last"]
        if last.get("operation_id") != sent["operation_id"] or last["status"] == "PENDING":
            return False
        events.append(dict(actor=role, action=text, result=last))
        assert (last["error_code"] == rejection and last["status"] != "SUCCEEDED"
                if rejection else last["status"] == "SUCCEEDED"), last
        return True
    wait_for(finished, role + " " + text + " " + rejection)


def look(role, yaw, pitch=-0.28):
    call(role, "movement.set", look_yaw=yaw, look_pitch=pitch, ttl_ms=9000)
    time.sleep(0.45)


def body(viewer, actor):
    if actor == viewer:
        return command(viewer, "character.pose")["details"]["engine"]["body"]
    return command(viewer, "character.remote.status")["details"]["remote_players"][actor]["engine"]["body"]


def observe(key, owner="", lit=False, flying=False):
    item_id = "item/grip/" + key + "/1"

    def matches():
        rows = {}
        for role in "ab":
            snapshot = state(role)
            item = snapshot["items"][item_id]
            if (item["owner"] != owner or item["world"] != (not owner)
                    or item["lit"] != lit or (item["flight_frames"] < 1 if flying else item["flight"] < 1)):
                return False
            rows[role] = {"item": item, "revision": snapshot["revision"]}
            if flying:
                continue
            for actor in "ab":
                pose = body(role, actor)
                held = actor == owner
                if (pose["held"] != held or pose["grip"] != (key if held else "")
                        or pose["light"] != (lit and held)):
                    return False
                if held:
                    if pose["fingers"] != (5 if key == "lamp" else 10) or max(pose["wrist_error_m"].values()) > 0.015:
                        return False
                rows[role][actor] = pose
        if rows["a"]["item"]["transform"] != rows["b"]["item"]["transform"]:
            return False
        events.append(dict(key=key, observations=rows))
        return True
    wait_for(matches, key + " " + (owner or ("flight" if flying else "world")))


def run():
    connect()
    print("initial", state("a"), flush=True)
    look("a", 0, -0.74)
    capture("a", "tools")
    action("a", "interact")
    observe("lamp", "a")
    action("a", "give b", "GRIP_RECIPIENT_TOO_FAR")
    action("a", "pickup crate", "GRIP_HANDS_BUSY")
    action("b", "pickup lamp", "ITEM_ALREADY_CLAIMED")
    observe("lamp", "a")
    for _ in range(5):
        a, b = [player(r)["position"] for r in "ab"]
        gap = b["x"] - a["x"]
        print("gap", gap, flush=True)
        if 1.55 < gap < 2.42:
            break
        seconds = min(1.8, max(0.25, abs(gap - 2.1) / 4.7))
        call("b", "movement.set", move_x=(2.1-gap)/seconds/6, ttl_ms=int(seconds*1000), look_yaw=0)
        time.sleep(seconds + 0.75)
    assert 1.55 < gap < 2.42
    look("b", math.pi/2)
    for key in ["lamp", "shovel", "crate"]:
        lit = key == "lamp"
        if lit:
            action("a", "toggle")
        else:
            look("a", 0, -0.85)
            action("a", "pickup " + key)
        observe(key, "a", lit)
        capture("a", key)
        look("a", -math.pi/2, -0.22)
        time.sleep(1.1)
        capture("b", key+"-observer")
        action("a", "give")
        observe(key, "b", lit)
        capture("a", key+"-given")
        action("b", "throw")
        observe(key, lit=lit, flying=True)
        capture("a", key+"-flight")
        observe(key, lit=lit)
        action("b", "pickup "+key)
        observe(key, "b", lit)
        action("b", "give a")
        observe(key, "a", lit)
        if lit:
            action("a", "toggle")
        action("a", "drop")
        observe(key)


if __name__ == "__main__":
    execute(run)
