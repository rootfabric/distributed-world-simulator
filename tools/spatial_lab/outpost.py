"""Lease-fenced Earth aggregate. M6 is the save, this is its live worker cut."""
import hashlib
from .directory import encode, require
from .world import owner

OUTPOST = "2-1"


def digest(blob):
    return hashlib.sha256(blob.encode("ascii")).hexdigest()


def identity(route):
    # Tick renewals change route revision and expiry while M6 is running.
    return route["server_instance_id"], route["lease_generation"]


def install(directory, fence, base, blob):
    """Update the cut and the cell's reference with one SQLite commit."""
    ref = digest(blob)
    with directory.write() as (now, _):
        route = directory.routes()[OUTPOST]
        require(identity(route) == fence and now < route["expires_at_ms"], "STALE_OUTPOST_WRITER")
        cell = directory.snapshot()[OUTPOST]
        require(cell.get("domain", "") == base, "STALE_OUTPOST_BASE")
        cell["domain"] = ref
        directory.db.execute("CREATE TABLE IF NOT EXISTS outpost(id INTEGER PRIMARY KEY, ref TEXT, blob TEXT)")
        directory.db.execute("INSERT OR REPLACE INTO outpost VALUES(1,?,?)", (ref, blob))
        directory.db.execute("UPDATE cells SET state=?,revision=revision+1 WHERE id=?", (encode(cell), OUTPOST))
    return ref


def load_cut(directory, ref):
    if not ref:
        return ""
    row = directory.db.execute("SELECT blob FROM outpost WHERE id=1 AND ref=?", (ref,)).fetchone()
    require(row and digest(row[0]) == ref, "CORRUPT_OUTPOST")
    return row[0]


class Outpost:
    def __init__(self):
        self.ref = ""
        self.pending = None

    def handle(self, earth, msg):
        require(msg["base"] == self.ref, "OUTPOST_BASE")
        if msg["op"] == "outpost_commit":
            pending = self.pending
            require(pending and pending["operation"] == msg["operation"]
                    and msg["digest"] == digest(pending["blob"]), "OUTPOST_OPERATION")
            result = self.publish(earth, **pending)
            self.pending = None
            return result
        require(not self.pending, "OUTPOST_IN_FLIGHT")
        if msg["op"] == "outpost_bind":
            return self.publish(earth, identity(earth.directory.routes()[OUTPOST]), msg["blob"])
        require(msg["op"] == "outpost_execute" and self.ref, "OUTPOST_NOT_BOUND")
        for attempt in range(2):
            route = earth.directory.routes()[OUTPOST]
            role = owner(route)
            proc = earth.workers[role]
            token, generation = identity(route)
            require(proc.token == token and earth.directory.clock() < route["expires_at_ms"], "OUTPOST_LEASE")
            try:
                reply = proc.request("outpost_execute", key=OUTPOST, generation=generation,
                                     base=self.ref, command=msg["command"])
            except OSError:
                if attempt:
                    raise
                earth.recover(role)
                continue
            require(reply["generation"] == generation and reply["base"] == self.ref
                    and all(msg[k] == reply[k] for k in ("operation", "kind", "actor"))
                    and earth.directory.routes()[OUTPOST] == route
                    and earth.directory.clock() < route["expires_at_ms"], "OUTPOST_RESPONSE")
            if reply["proposal"]:
                self.pending = dict(fence=identity(route), blob=reply["proposal"], kind=msg["kind"],
                                    operation=msg["operation"], actor=msg["actor"], success=reply["success"])
            return reply

    def publish(self, earth, fence, blob, **fields):
        base = self.ref
        self.ref = install(earth.directory, fence, base, blob)
        role = owner(earth.directory.routes()[OUTPOST])
        proc = earth.workers[role]
        try:
            installed = proc.request("outpost_install", key=OUTPOST, generation=fence[1],
                                     base=base, digest=self.ref, blob=blob)
            require(installed["digest"] == self.ref, "OUTPOST_INSTALL")
        except OSError:
            # M6 and SQLite have committed. Restart from that cut, never re-execute.
            earth.recover(role)
        earth.event("outpost_commit" if fields else "outpost_bind", role=role,
                    generation=fence[1], pid=proc.proc.pid, digest=self.ref, **fields)
        return {"digest": self.ref}
