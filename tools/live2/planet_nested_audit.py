"""Independent replay of the Item Graph transactions and nested routes."""

import base64
import json
import re
import struct
from collections import defaultdict

from tools.live2.planet_duo_audit import require, stats


def ids(body):
    data = base64.b64decode(body, validate=True)
    return list(struct.unpack(f"<{len(data) // 4}i", data))


def lines(text, tag):
    return [line.split(" ") for line in text.splitlines() if line.startswith(tag + " ")]


def validate_nested(logs, count, items, walk, elastic, retire=False, turns=3):
    gw = logs["gateway"]
    require(f"STOCK {count} {items}\n" in gw and "DRAINED\n" in gw, "incomplete audit")
    players = [f"P{i + 1}" for i in range(count)]
    donors = set(players[::2])
    # Replay the actions in gateway order. At each pivot the receiving region
    # must have exactly the manifest that the old owner surrendered.
    history = {
        p: [list(range(i * items + 1, (i + 1) * items + 1))]
        for i, p in enumerate(players)
    }
    manifests = {}
    for server in "ABC":
        for _, p, ep, domain, rev, n, body in lines(logs[server], "MANIFEST"):
            key = p, int(ep)
            require(key not in manifests and p in history, ("manifest", key))
            manifests[key] = server, domain, int(rev), int(n), ids(body)
    owners = {p: ("A" if p in donors else "B" if elastic else "C") for p in players}
    routes = defaultdict(list)
    gifts, replay, wall, rejected, door, assignments = set(), 0, [], 0, [], []
    layout = 2 if elastic else 3
    door_replays = 0
    for line in gw.splitlines():
        if line.startswith("PIVOT "):
            _, p, dest, e, seq, ms = line.split()
            epoch = int(e)
            require((p, epoch) in manifests, ("missing cargo", p, e))
            server, domain, rev, n, bag = manifests.pop((p, epoch))
            expected_domain = {"A": "planet", "B": "zone", "C": "room"}[dest]
            if retire and owners[p] == "C" and dest == "B":
                expected_domain = "room"
            require(server == dest and domain == expected_domain, ("domain", p, domain))
            require(
                owners[p] + dest in ("AB", "BA", "BC", "CB"), ("skipped zone", p, dest)
            )
            require(
                rev == len(history[p]) - 1 and n == len(bag) and bag == history[p][-1],
                ("cargo", p, e, rev),
            )
            owners[p] = dest
            routes[p].append((dest, epoch, int(seq)))
        elif line.startswith("ASSIGN "):
            _, room, dest, occupants, version = line.split()
            layout = ((layout + 4) & ~1) | int(dest == "C")
            require(int(version) == layout, ("layout", version, layout))
            require(
                room == "room"
                and (
                    int(occupants) >= 2
                    if dest == "C" or retire
                    else int(occupants) == 0
                ),
                "delegation",
            )
            assignments.append(dest)
        elif line.startswith("ACTION "):
            _, p, kind, target, source, dest, ok, duplicate, item, op = line.split()
            item = int(item)
            require(
                ok in ("true", "false") and duplicate in ("true", "false"),
                "action flags",
            )
            require(source == owners[p], ("sender", p))
            if kind == "door":
                require(walk and ok == "true" and p == "P1", "door rejected")
                if duplicate == "true":
                    require(op == "P1/close" and door == [op], "door replay")
                    door_replays += 1
                else:
                    layout = (layout + 4) ^ 2
                    door.append(op)
            elif kind == "give":
                require(
                    p in donors
                    and target == f"P{int(p[1:]) + 1}"
                    and dest == owners[target],
                    ("pair", p),
                )
                require(
                    source == "B" and dest == ("B" if elastic else "C"),
                    "wrong side of door",
                )
                if ok == "false":
                    require(
                        walk
                        and door == ["P1/close"]
                        and op == "P1/denied"
                        and item == 0,
                        "unexpected denial",
                    )
                    rejected += 1
                else:
                    require(
                        op == p + "/gift" and item == int(p[1:]) * items,
                        "gift identity",
                    )
                    if duplicate == "true":
                        require(p in gifts, "replay without receipt")
                        replay += 1
                        continue
                    require(
                        p not in gifts and history[p][-1][-1] == item, "double spend"
                    )
                    gifts.add(p)
                    history[p].append(history[p][-1][:-1])
                    history[target].append(history[target][-1] + [item])
            else:
                require(
                    kind == "build" and ok == "true" and duplicate == "false" and walk,
                    "invalid action",
                )
                require(
                    item == history[p][-1][-1] and source in ("A", "B"),
                    ("panel", p, item),
                )
                history[p].append(history[p][-1][:-1])
                wall.append(item)
    require(not manifests and gifts == donors, "missing exchange or extra cargo")
    require(
        lines(gw, "WALL") == [["WALL", json.dumps(wall, separators=(",", ":"))]],
        "wall contents",
    )
    finals = lines(gw, "FINAL")
    require(
        len(finals) == count and {f[1] for f in finals} == set(players),
        "missing player",
    )
    combined = wall.copy()
    for _, p, rev, data in finals:
        bag = ids(data)
        require(
            int(rev) == len(history[p]) - 1 and bag == history[p][-1], ("final bag", p)
        )
        combined.extend(bag)
    require(
        sorted(combined) == list(range(1, count * items + 1)),
        "lost or duplicated items",
    )
    clients = [k for k in logs if k.startswith("bots") or k in ("P1", "P2")]
    observed = defaultdict(list)
    for client in clients:
        for _, p, rev, data in lines(logs[client], "BAG"):
            require(
                (p in history and int(rev) == len(observed[p]))
                and (not walk or p == client),
                ("bag sequence", p),
            )
            observed[p].append(ids(data))
    require(observed == history, "client item history")
    result = dict(
        items=count * items,
        gifts=len(gifts),
        attached=len(wall),
        replays=replay,
        assignments=assignments,
        elastic=elastic,
        retire=retire,
        bot_legs=turns if not walk else 0,
    )
    if walk:
        require(
            door == ["P1/close", "P1/open"]
            and door_replays == replay == rejected == 1
            and len(wall) == 4
            and items in wall,
            "door/build",
        )
        if retire:
            require(
                "VACATED C" in logs["C"] and len(lines(gw, "RELEASE")) == 1,
                "C not stopped",
            )
            require(
                "PIVOT P1 A" in gw.split("RELEASE C ")[1]
                and "PIVOT P2 A" in gw.split("RELEASE C ")[1],
                "no post-retirement movement",
            )
        require(
            assignments
            == (["C", "B", "C", "B"] if elastic else ["B"] if retire else []),
            ("split/merge", assignments),
        )
        gaps = []
        expected_positions = {}
        for server in "ABC":
            for p, e, pos in re.findall(
                r"^POSITION (P\d+) (\d+) (.+)$", logs[server], re.M
            ):
                key = p, int(e)
                require(key not in expected_positions, "duplicate activation position")
                expected_positions[key] = pos
        require(
            len(expected_positions) == sum(map(len, routes.values())),
            "activation coordinates",
        )
        for client in clients:
            log = logs[client]
            for tag in ("ARRIVED", "THROUGH", "OCCLUDED", "EXCHANGE"):
                require(len(lines(log, tag)) == 1, (client, tag))
            require(
                all(
                    lines(log, k)[0][1] == client
                    for k in ("ARRIVED", "THROUGH", "OCCLUDED", "EXCHANGE")
                ),
                "role",
            )
            sides = ["B", "B" if elastic else "C"]
            require(
                lines(log, "THROUGH")[0][2:]
                == (sides if client == "P1" else sides[::-1]),
                "sight",
            )
            exchange = lines(log, "EXCHANGE")[0]
            require(
                int(exchange[2]) == len(history[client][1]) and int(exchange[3]) > 0,
                "exchange",
            )
            arrived = lines(log, "ARRIVED")[0]
            require(
                int(arrived[2]) >= routes[client][-1][2] and int(arrived[5]) > 0,
                "client progress",
            )
            require(
                int(arrived[3]) == len(routes[client]) + 1
                and int(arrived[4]) == len(history[client][-1]),
                "finish",
            )
            positions = {
                (p, int(e)): pos
                for p, e, pos in re.findall(
                    r"^SEEN (P\d+) . (\d+) \d+ (.+)$", log, re.M
                )
                if int(e) > 1
            }
            require(positions == expected_positions, ("client coordinates", client))
            for p in players:
                seen = [
                    (d, int(e), int(seq))
                    for who, d, e, seq in re.findall(
                        r"^SEEN (P\d+) (.) (\d+) (\d+) ", log, re.M
                    )
                    if who == p
                ]
                require(
                    seen
                    and seen[0][0] == ("A" if p == "P1" else "B" if elastic else "C")
                    and seen[0][1] == 1
                    and seen[1:] == routes[p],
                    ("client handoff", client, p),
                )
                if retire:
                    expected = "BCBAB" if p == "P1" else "BAB"
                    require(
                        "".join(d for d, _, _ in routes[p]) == expected,
                        ("retired", p, routes[p]),
                    )
                elif not elastic:
                    expected = "BCBABCBCBC" if p == "P1" else "BABCBABCB"
                    require(
                        "".join(d for d, _, _ in routes[p]) == expected,
                        ("route", p, routes[p]),
                    )
                else:
                    require(
                        sum(d == "C" for d, _, _ in routes[p]) == 2,
                        ("no reallocation", p),
                    )
                samples = [
                    (int(e), int(ms)) for _, who, e, ms in lines(log, "GAP") if who == p
                ]
                require(
                    [e for e, _ in samples] == [e for d, e, s in routes[p]],
                    "gap coverage",
                )
                require(
                    all(0 <= g <= 150 for e, g in samples), ("snapshot stall", samples)
                )
                gaps.extend(g for e, g in samples)
        result.update(client_gap_ms=stats(gaps))
    else:
        bots = [row for c in clients for row in lines(logs[c], "BOT")]
        require(
            len(bots) == count and {r[1] for r in bots} == set(players), "bot census"
        )
        for _, p, seq, epoch, n, gap, motion, duration in bots:
            passed = [d for d, e, s in routes[p] if s <= int(seq)]
            require(
                int(epoch) == len(passed) + 1 and int(n) > 20 and float(motion) >= 25,
                ("bot progress", p),
            )
            require(
                "".join(passed[: 2 * turns])
                == (("BCBA" if p in donors else "BABC") * turns)[: 2 * turns],
                ("bot path", p, passed),
            )
        result.update(
            max_snapshot_gaps_ms=stats(int(r[5]) for r in bots),
            slowest_ms=max(int(r[7]) for r in bots),
        )
    return result


def validate_fault(logs):
    faults = lines(logs["C"], "FAULT")
    require(
        len(faults) == 1 and faults[0][1:3] == ["room_warm", "2"], "fault injection"
    )
    seq = int(faults[0][3])
    require(f"FREEZE P1 2 {seq}\n" in logs["B"], "not frozen")
    require(
        "ACTIVE P1 " not in logs["C"] and "PIVOT P1 C " not in logs["gateway"],
        "false activation",
    )
    for p in ("P1", "P2"):
        require(
            "SEEN P1 C " not in logs[p] and "ARRIVED " not in logs[p], "false publish"
        )
    require(all("SCRIPT ERROR:" not in text for text in logs.values()), "script error")
    error = re.findall(r"^DUO_FAIL gateway (.+)$", logs["gateway"], re.M)
    require(
        len(error) == 1
        and error[0] in ("disconnected C", "stalled P1", "stalled P2", "send C"),
        ("unexpected cause", error),
    )
    return dict(fault="room_warm", stopped=True, reason=error[0], frozen_seq=seq)
