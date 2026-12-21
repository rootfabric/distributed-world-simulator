"""Single-machine durable N3 admission point for the spatial lab.

Only the trusted supervisor can open this file. Simulation processes return
proposals over their bound connection. They have no path to the database.
"""
from contextlib import contextmanager
import hashlib
import json
import sqlite3
import time
from uuid import uuid4

WORLD = "world/mine"
LEASE_MS = 15_000


def encode(obj):
    return json.dumps(obj, sort_keys=True, separators=(",", ":"), allow_nan=False)


def now_ms():
    return time.time_ns() // 1_000_000


class Rejected(RuntimeError):
    pass


def require(ok, message):
    if not ok:
        raise Rejected(message)


def instance():
    return "server-instance/" + uuid4().hex


class Directory:
    def __init__(self, path, clock=now_ms, *, world_id=WORLD):
        self.world_id = world_id
        self.clock = clock
        self.db = sqlite3.connect(path, isolation_level=None, timeout=3)
        self.db.row_factory = sqlite3.Row
        self.db.executescript("""
            PRAGMA journal_mode=WAL;
            PRAGMA synchronous=FULL;
            CREATE TABLE IF NOT EXISTS cells(
                id TEXT PRIMARY KEY, owner TEXT, instance TEXT, generation INTEGER,
                revision INTEGER, expires INTEGER, tick INTEGER, state TEXT);
            CREATE TABLE IF NOT EXISTS plans(
                id TEXT PRIMARY KEY, request TEXT, decision TEXT, tick INTEGER);
            CREATE TABLE IF NOT EXISTS identities(instance TEXT PRIMARY KEY, owner TEXT);
            CREATE TABLE IF NOT EXISTS receipts(
                id TEXT PRIMARY KEY, command TEXT, result TEXT, tick INTEGER);
            CREATE TABLE IF NOT EXISTS meta(
                id INTEGER PRIMARY KEY CHECK(id=1), clock INTEGER, tick INTEGER);
            INSERT OR IGNORE INTO meta VALUES(1,0,0);
        """)

    @contextmanager
    def write(self):
        self.db.execute("BEGIN IMMEDIATE")
        try:
            now = self.clock()
            last, tick = self.db.execute("SELECT clock,tick FROM meta").fetchone()
            require(now >= last, "CLOCK_REGRESSION")
            self.db.execute("UPDATE meta SET clock=?", (now,))
            yield now, tick
            self.db.execute("COMMIT")
        except BaseException:
            self.db.execute("ROLLBACK")
            raise

    def close(self):
        self.db.close()

    def seed(self, states, owners, instances):
        with self.write() as (now, tick):
            require(not self.routes() and tick == 0 and states.keys() == owners.keys(), "SEED_CONFLICT")
            for role in set(owners.values()):
                self.db.execute("INSERT INTO identities VALUES(?,?)", (instances[role], role))
            for key, state in states.items():
                owner = owners[key]
                self.db.execute("INSERT INTO cells VALUES(?,?,?,1,1,?,0,?)",
                                (key, owner, instances[owner], now + LEASE_MS, encode(state)))

    def routes(self):
        rows = self.db.execute("SELECT id,owner,instance,generation,revision,expires FROM cells")
        return {r[0]: dict(world_id=self.world_id, region_id="region/" + r[0],
                           authority_id="authority/" + r[1].lower(), server_instance_id=r[2],
                           lease_generation=r[3], route_revision=r[4], expires_at_ms=r[5])
                for r in rows}

    def snapshot(self):
        return {key: json.loads(data) for key, data in self.db.execute("SELECT id,state FROM cells")}

    def has_decision(self, plan_id):
        return self.db.execute("SELECT 1 FROM plans WHERE id=?", (plan_id,)).fetchone() is not None

    def receipt(self, operation, command):
        row = self.db.execute("SELECT command,result FROM receipts WHERE id=?", (operation,)).fetchone()
        if row:
            require(row[0] == encode(command), "COMMAND_REPLAY_CONFLICT")
            return json.loads(row[1])
        return None

    def advance(self, tick, proposals, operations):
        """Commit the complete lab tick, including player membership and receipts."""
        with self.write() as (now, last):
            routes = self.routes()
            require(tick == last + 1 and routes.keys() == proposals.keys(), "INCOMPLETE_TICK")
            for key, (fence, state) in proposals.items():
                require(routes[key] == fence and now < fence["expires_at_ms"], "STALE_WRITER")
                require(state["tick"] == tick and state["id"] == key, "BAD_SEQUENCE")
                self.db.execute("UPDATE cells SET state=?,tick=?,revision=revision+1,expires=? WHERE id=?",
                                (encode(state), tick, now + LEASE_MS, key))
            for op, command, result in operations:
                require(self.receipt(op, command) is None, "DUPLICATE_COMMAND")
                self.db.execute("INSERT INTO receipts VALUES(?,?,?,?)",
                                (op, encode(command), encode(result), tick))
            self.db.execute("UPDATE meta SET tick=?", (tick,))

    def decide(self, plan_id, expected, target, new_instance, tick, shadows, *, restart=False):
        """Compare-and-swap all selected cells and player epochs at one durable cut."""
        request = encode([expected, target, new_instance, tick, restart,
                          hashlib.sha256(encode(shadows).encode()).hexdigest()])
        with self.write() as (now, last):
            old = self.db.execute("SELECT request,decision FROM plans WHERE id=?", (plan_id,)).fetchone()
            if old:
                require(old[0] == request, "PLAN_REPLAY_CONFLICT")
                return json.loads(old[1])
            require(expected and expected.keys() == shadows.keys() and last == tick, "BAD_CUT")
            routes = self.routes()
            require(len({r["authority_id"] for r in expected.values()}) == 1, "MIXED_SOURCE")
            require(target in {"A", "B", "C"} and new_instance.startswith("server-instance/"),
                    "BAD_IDENTITY")
            known = self.db.execute("SELECT owner FROM identities WHERE instance=?", (new_instance,)).fetchone()
            if known:
                require(not restart and known[0] == target and
                        any(r["server_instance_id"] == new_instance for r in routes.values()),
                        "RETIRED_INSTANCE")
            else:
                self.db.execute("INSERT INTO identities VALUES(?,?)", (new_instance, target))
            if restart:
                affected = {k for k, route in routes.items()
                            if route["authority_id"] == "authority/" + target.lower()}
                require(affected == expected.keys(), "PARTIAL_RESTART")
            epochs = {}
            for key, token in expected.items():
                require(routes.get(key) == token, "STALE_PLAN")
                same = token["authority_id"] == "authority/" + target.lower()
                require(same == restart and new_instance != token["server_instance_id"], "BAD_TARGET")
                require(restart or now < token["expires_at_ms"], "EXPIRED_LEASE")
                state = json.loads(self.db.execute("SELECT state FROM cells WHERE id=?", (key,)).fetchone()[0])
                require(state == shadows[key] and state["tick"] == tick, "SHADOW_MISMATCH")
                for player in state["players"].values():
                    player["authority_epoch"] += 1
                self.db.execute("""UPDATE cells SET owner=?,instance=?,generation=generation+1,
                    revision=revision+1,expires=?,state=? WHERE id=?""",
                    (target, new_instance, now + LEASE_MS, encode(state), key))
                epochs[key] = token["lease_generation"] + 1
            self.db.execute("INSERT INTO plans VALUES(?,?,?,?)", (plan_id, request, encode(epochs), tick))
            return epochs
