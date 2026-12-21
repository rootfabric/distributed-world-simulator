"""Topology and scenario shared by the graphical and console clients."""
from base64 import b64decode
from math import dist

from .directory import require

CELLS = tuple(f"{x}-{y}" for y in range(4) for x in range(8))
CLIENTS = ("P1", "P2")
WEST = {c for c in CELLS if int(c[0]) < 6}


def region(text):
    cells = set(text.split(","))
    require(cells and cells < WEST, "SELECT_PROPER_WEST_SUBSET")
    seen = set()
    todo = [min(cells)]
    while todo:
        key = todo.pop()
        seen.add(key)
        x, y = map(int, key.split("-"))
        for i, j in ((1, 0), (0, 1), (-1, 0), (0, -1)):
            other = f"{x+i}-{y+j}"
            if other in cells - seen:
                todo.append(other)
    require(seen == cells, "DISCONNECTED_REGION")
    return sorted(cells)


def locate(p):
    return f"{int(p['x']) // 100}-{int(p['y']) // 100}"


def owner(route):
    return route["authority_id"].split("/")[1].upper()


def initial(keys, items, static):
    x, y = (int(n) * 100 + 50 for n in keys[0].split("-"))
    owners = {c: ("C" if static and c in keys else "A" if c in WEST else "B") for c in CELLS}
    specs = {c: {"players": {}, "count": 0} for c in CELLS}
    # A fixed number of particles. Half the work stays outside the chosen area.
    for subset, count in [(keys, items - items // 2), (sorted(WEST - set(keys)), items // 3),
                          (sorted(set(CELLS) - WEST), items // 2 - items // 3)]:
        for index, key in enumerate(subset):
            specs[key]["count"] = count // len(subset) + int(index < count % len(subset))
    for who, px, py in (("P1", x, y - 13), ("P2", 650, y + 13)):
        p = dict(logical_player_id=who, player_entity_id="player/" + who, authority_epoch=1,
                 last_input_sequence=0, last_operation_id="", x=px, y=py,
                 ore=0, kits=0, timer=0, crafted=0, box="box/1" if who == "P2" else "")
        specs[locate(p)]["players"][who] = p
    return owners, specs, x


def actors(states):
    return {name: player for cell in states.values() for name, player in cell["players"].items()}


def verify(states, tick, counts):
    require(set(states) == set(CELLS), "COVERAGE")
    boxes = []
    players = {}
    dug = walls = 0
    for key, cell in states.items():
        require(cell["tick"] == tick and cell["id"] == key, "BAD_CELL")
        require(len(b64decode(cell["bodies"], validate=True)) == counts[key] * 8, "OBJECT_COUNT")
        boxes += cell["boxes"]
        dug += cell["dug"]
        walls += cell["walls"]
        for who, p in cell["players"].items():
            require(who not in players and locate(p) == key and p["last_input_sequence"] == tick
                    and p["player_entity_id"] == "player/" + who, "PLAYER_CONTINUITY")
            players[who] = p
            if p["box"]:
                boxes.append(p["box"])
    require(set(players) == set(CLIENTS) and boxes == ["box/1"], "PLAYER_OR_BOX_LOST")
    spent = sum(p["ore"] + 2 * (p["crafted"] + bool(p["timer"])) for p in players.values())
    require(dug == spent and walls == sum(p["crafted"] - p["kits"] for p in players.values()),
            "MATERIAL_BALANCE")
    return dict(dug=dug, walls=walls, box=boxes[0], items=sum(counts.values()))


def views(states, routes, costs, selected, home, phase, count, radius):
    visible = {}
    people = actors(states)
    ghosts = {name: {} for name in ("A", "B", "C")}
    for who, p in people.items():
        visible[who] = dict(x=p["x"], y=p["y"], carry=bool(p["box"]),
                            owner=owner(routes[locate(p)]), last_input_sequence=p["last_input_sequence"])
    cells = {k: dict(owner=owner(routes[k]), selected=k in selected, us=costs.get(k, 0),
                     epoch=routes[k]["lease_generation"], walls=v["walls"], boxes=len(v["boxes"]))
             for k, v in states.items()}
    frames = {}
    for who, p in people.items():
        own = visible[who]["owner"]
        nearby = {}
        for other, info in visible.items():
            if dist((p["x"], p["y"]), (info["x"], info["y"])) <= radius:
                nearby[other] = info
                if info["owner"] != own:
                    ghosts[own][other] = info
        frames[who] = dict(tick=p["last_input_sequence"], players=nearby, me=who, cells=cells,
                           ore=p["ore"], kits=p["kits"], timer=p["timer"], home_x=home,
                           walls=sum(c["walls"] for c in cells.values()), phase=phase, count=count)
    return frames, ghosts
