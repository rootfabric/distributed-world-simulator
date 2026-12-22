"""End-to-end audit of the two-player workshop, ferry and load clients."""

import json
import re
from RUN_PLANET_CLUSTER import validate_migrations
from tools.live2.planet_duo_audit import require, stats


def workshop_receipts(works):
    """Count committed changes only, checking every retry against its original."""
    receipts = {}
    for who, action, item, srv, ok, duplicate, layout, op in works:
        if duplicate == "true":
            require(receipts.get(op) == (who, action, item), "invalid receipt")
        else:
            require(op not in receipts, "duplicate transaction")
            receipts[op] = (who, action, item)
    return receipts


def audit(logs, args):
    n = args.bots or 2
    trips = 1 if args.sandbox else args.rounds
    result = validate_migrations(logs, n, "ABC")
    gw = logs["gateway"]
    players = {f"P{i + 1}" for i in range(n)}
    require(
        f"CONSERVED {n * args.items} {6 * n + 8} {0 if args.bots else 2} 8\n" in gw,
        "resources",
    )
    free = str(args.sandbox).lower()
    travel = re.findall(r"^(LAUNCH|DOCK) (\d+) (\d+) (\w+)$", gw, re.M)
    require(
        travel
        == [
            (event, str(r + 1), str(r * 182 + offset), free)
            for r in range(trips)
            for event, offset in [("LAUNCH", 1), ("DOCK", 181)]
        ],
        "incomplete sailing",
    )
    works = re.findall(
        r"^WORK (P\d+) (\w+) (\d+) (.) (\w+) (\w+) (\d+) (\S+)$", gw, re.M
    )
    require(
        len(works) == gw.count("WORK ")
        and all(
            r[0] in players and r[4] == "true" and r[5] in ("true", "false")
            for r in works
        ),
        "unrecognized workshop command",
    )
    receipts = workshop_receipts(works)
    last = {}
    expected_positions = {}
    for server in "ABC":
        for actor, epoch, xy in re.findall(
            r"^POSITION (P\d+) (\d+) (.+)$", logs[server], re.M
        ):
            require((actor, epoch) not in expected_positions, "duplicate position")
            expected_positions[actor, epoch] = xy
    require(
        sum(logs[k].count("CARRY ") for k in "ABC") == n * 4 * trips, "manifest census"
    )
    stages = ["HELD", "SECURED", "HELD", "DELIVERED"]
    routes = ["B", "C", "B", "A"] * trips
    for p in players:
        pivots = re.findall(rf"^PIVOT {p} (.) (\d+) (\d+) ", gw, re.M)
        require([d for d, e, s in pivots] == routes, ("route", p, pivots))
        last[p] = int(pivots[-1][2])
        cid = int(p[1:]) * args.items
        cells = re.findall(rf"^CELL {p} (\d+) (\w+) (\d+) (.) (\d+) ", gw, re.M)
        expected = (
            []
            if args.sandbox
            else [
                (str(r + 1), cargo, str(cid), "ACCA"[i], str(r * 5 + i + 1))
                for r in range(trips)
                for i, cargo in enumerate(stages)
            ]
        )
        require(cells == expected, ("cell route", p, cells))
        for dest, e, s in pivots:
            rows = re.findall(
                rf"^CARRY {p} {e} (\d+) (\w+) (\d+) (\d+) (\d+) (\d+)$",
                logs[dest],
                re.M,
            )
            require(len(rows) == 1, ("carrier", p, e))
            item, cargo, total, changes, scrap, kits = rows[0]
            require(
                int(item) == cid
                and cargo == ("SOURCE" if args.sandbox else "HELD")
                and int(total) == args.items - int(args.sandbox),
                ("lost in transit", p, e),
            )
            if args.bots:
                expected = (1, 4, 1)
            elif int(e) > 5:
                expected = (8, 2, 0) if p == "P1" else (4, 6, 0)
            elif p == "P1":
                expected = (5, 2, 1) if int(e) <= 3 else (8, 2, 0)
            elif args.sandbox and int(e) == 2:
                expected = (0, 6, 0)
            else:
                expected = (1 if int(e) <= 3 else 3, 6, 1)
            require(
                tuple(map(int, (changes, scrap, kits))) == expected,
                ("workshop contents", p, e),
            )
    wins = re.findall(r"^WIN (\d+) (\d+) (\d+)$", gw, re.M)
    require(len(wins) == (0 if args.sandbox else trips), "win count")
    if args.bots:
        require(
            len(receipts) == n
            and {row[0] for row in receipts.values()} == players
            and all(row[1] == "craft" for row in receipts.values()),
            "each bot crafted",
        )
        done = re.findall(
            r"^COMPLETE (P\d+) (\d+) (\d+) (\d+) (\d+)$",
            "\n".join(v for k, v in logs.items() if k.startswith("bots")),
            re.M,
        )
        require(len(done) == n and {r[0] for r in done} == players, "bot census")
        require(
            all(
                int(row[3]) == int(row[0][1:]) * args.items
                and int(row[2]) == 5
                and int(row[1]) > last[row[0]]
                for row in done
            ),
            "bot cargo",
        )
        result["snapshot_maxima_ms"] = stats(int(r[4]) for r in done)
    else:
        require(len(expected_positions) == n * 4 * trips, "activation coordinates")
        gaps = []
        for p in players:
            log = logs[p] + "\n" + logs.get("resume", "") if p == "P2" else logs[p]
            require(
                re.findall(r"^VICTORY (\d+) (\d+) (\d+)$", log, re.M) == wins,
                ("client score", p),
            )
            finished = re.findall(
                rf"^FINISHED {p} (\d+) (\d+) (\d+) (\d+) (\d+)$", log, re.M
            )
            require(
                len(finished) == 1
                and int(finished[0][0]) > last[p]
                and tuple(map(int, finished[0][1:]))
                == (1 + 4 * trips, 2 if p == "P1" else 6, 0, 2),
                ("client finish", p),
            )
            cid = int(p[1:]) * args.items
            expected_bags = [
                (str(r + 1), c, str(cid), str(r * 5 + i))
                for r in range(trips)
                for i, c in enumerate(["SOURCE"] + ([] if args.sandbox else stages))
            ]
            expected_phases = [
                (str(r + 1), s)
                for r in range(trips)
                for s in (
                    ["LOAD", "FLIGHT", "LOAD"]
                    if args.sandbox
                    else ["LOAD", "FLIGHT", "UNLOAD", "WON"]
                )
            ]
            if args.disconnect and p == "P2":
                k = 0 if args.sandbox else 2
                expected_bags.insert(k, expected_bags[k])
                expected_phases.insert(1, ("1", "FLIGHT"))
            require(
                re.findall(r"^BAG (\d+) (\w+) (\d+) (\d+)$", log, re.M)
                == expected_bags,
                ("inventory", p),
            )
            require(
                re.findall(r"^PHASE (\d+) (\w+) ", log, re.M) == expected_phases,
                ("phase", p),
            )
            for actor in players:
                expected_gaps = re.findall(rf"^GAP {actor} (\d+) (\d+)$", log, re.M)
                require(
                    [int(e) for e, g in expected_gaps] == list(range(2, 2 + 4 * trips)),
                    ("gap coverage", p, actor),
                )
                gaps.extend(int(g) for e, g in expected_gaps)
                viewed = re.findall(rf"^SEEN {actor} (.) (\d+) (\d+) ", log, re.M)
                for d, e, s in re.findall(
                    rf"^PIVOT {actor} (.) (\d+) (\d+) ", gw, re.M
                ):
                    require(
                        (d, e, s) in viewed
                        and f"SEEN {actor} {d} {e} {s} {expected_positions[actor, e]}\n"
                        in log,
                        ("missed pivot", p, actor, e),
                    )
        if args.disconnect:
            events = re.findall(r"^(OFFLINE|ONLINE) P2 (\d+) (\d+)$", gw, re.M)
            require([e[0] for e in events] == ["OFFLINE", "ONLINE"], "reconnect")
            for i, actor in enumerate(("P2", "P1"), 1):
                before, after = (int(e[i]) for e in events)
                first = re.search(rf"^SEEN {actor} C 3 (\d+) ", logs["resume"], re.M)
                require(
                    "LEFT" in logs["P2"]
                    and 0 < before <= after <= before + 1
                    and first is not None
                    and int(first[1]) == after,
                    ("position after rejoining", actor, events),
                )
        lists = [
            re.findall(r"^PANELS (.+)$", logs[p], re.M)
            for p in ("P1", "resume" if args.disconnect else "P2")
        ]
        require(
            len(lists[0]) == 1 and lists[0] == lists[1], "different client structures"
        )
        panels = json.loads(lists[0][0])
        if args.sandbox:
            require(
                gw.index("PIVOT P2 B 2")
                < gw.index("WORK P1 give ")
                < gw.index("PIVOT P1 B 2"),
                "gift not across seam",
            )
        work = re.findall(r"^WORK (P\d+) (\w+) (\d+) (.) (\w+) (\w+) (\d+) ", gw, re.M)
        require(all(row[4] == "true" for row in work), work)
        require(len([row for row in work if row[5] == "true"]) == 1, "one replay")

        def operations(p):
            return [
                (op, int(i), srv)
                for who, op, i, srv, ok, dup, layout in work
                if who == p and dup == "false"
            ]

        a, b = operations("P1"), operations("P2")
        require(
            [v[0] for v in a]
            == [
                "handle",
                "handle",
                "craft",
                "give",
                "craft",
                "build",
                "remove",
                "build",
            ],
            a,
        )
        require([v[0] for v in b] == ["handle", "handle", "build"], b)
        require(
            a[0][1] == a[1][1]
            and a[2][1] == a[3][1] == b[0][1] == b[1][1] == b[2][1]
            and len(set(i for _, i, _ in a[4:])) == 1
            and a[2][1] != a[4][1],
            "material identity",
        )
        require(
            [r[2] for r in a[5:]] == ["C"] * 3 and [r[2] for r in b] == ["C", "C", "A"],
            "building frames",
        )
        require(
            {(x[0], x[1]) for x in panels} == {(a[4][1], True), (b[0][1], False)},
            "lost structure",
        )
        require(max(gaps) <= 150, ("stalled handoff", max(gaps)))
        result["client_gap_ms"] = stats(gaps)
    return dict(
        result,
        players=n,
        stock=n * args.items,
        materials=6 * n + 8,
        trips=trips,
        wins=len(wins),
        reconnect=args.disconnect,
        sandbox=args.sandbox,
    )
