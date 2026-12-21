"""Paged M4 + Construction snapshots. Only small page references enter the frame."""
import hashlib
import json
import sqlite3

from .directory import Rejected, encode, require
from .world import owner

KEYS = ("1-1", "2-1", "3-1")
PAGES = tuple(map(str, range(8)))


def digest(blob):
    return hashlib.sha256(blob.encode("ascii")).hexdigest()


def refs(pages):
    return {key: {index: digest(blob) for index, blob in rows.items()} for key, rows in pages.items()}


def selected(cells):
    return {k: c["district"] for k, c in cells.items() if "district" in c}


def commit(directory, key, route, page, base, blob, operation, command):
    """Serialize with decide() and advance(). No publication before the receipt."""
    with directory.write() as (now, tick):
        require(directory.routes()[key] == route and now < route["expires_at_ms"], "STALE_DISTRICT_WRITER")
        state = directory.snapshot()[key]
        require(state["district"][page] == base, "STALE_DISTRICT_PAGE")
        require(directory.receipt(operation, command) is None, "DUPLICATE_COMMAND")
        after = digest(blob)
        changed = directory.db.execute("UPDATE district_pages SET blob=? WHERE cell=? AND page=?",
                                       (blob, key, page))
        require(changed.rowcount == 1, "DISTRICT_ROW_MISSING")
        state["district"][page] = after
        directory.db.execute("UPDATE cells SET state=?, revision=revision+1 WHERE id=?", (encode(state), key))
        result = {"digest": after, "success": True}
        directory.db.execute("INSERT INTO receipts VALUES(?,?,?,?)",
                             (operation, encode(command), encode(result), tick))
    return result


def read_pages(db, cells):
    pages = {}
    for key in selected(cells):
        pages[key] = dict(db.execute("SELECT page,blob FROM district_pages WHERE cell=?", (key,)))
        require(pages[key].keys() == set(PAGES), "INCOMPLETE_DISTRICT")
    require(refs(pages) == selected(cells), "DISTRICT_DIGEST_MISMATCH")
    return pages


def assert_fenced(directory, expected, pages):
    for key in pages:
        blob = pages[key]["0"]
        try:
            commit(directory, key, expected[key], "0", digest(blob), blob, "fence-probe", {})
        except Rejected as exc:
            require(str(exc) == "STALE_DISTRICT_WRITER", "INVALID_DISTRICT_FENCE")
        else:
            raise Rejected("UNFENCED_DISTRICT")


class Districts:
    def __init__(self, source):
        self.source = source
        self.refs = {}

    def bootstrap(self, directory):
        receipts = []
        if self.source.suffix == ".json":
            pages = json.loads(self.source.read_bytes())
        else:
            db = sqlite3.connect(self.source.as_uri() + "?mode=ro", uri=True)
            try:
                cells = {k: json.loads(v) for k, v in db.execute("SELECT id,state FROM cells")}
                pages = read_pages(db, cells)
                receipts = db.execute("SELECT * FROM receipts WHERE id LIKE 'operation/district/%'").fetchall()
            finally:
                db.close()
        require(pages.keys() == set(KEYS) and all(p.keys() == set(PAGES) for p in pages.values()),
                "BAD_DISTRICT_SEED")
        with directory.write():
            directory.db.execute("CREATE TABLE district_pages(cell TEXT,page TEXT,blob TEXT,PRIMARY KEY(cell,page))")
            directory.db.executemany("INSERT INTO district_pages VALUES(?,?,?)",
                                     [(k, p, blob) for k, rows in pages.items() for p, blob in rows.items()])
            directory.db.executemany("INSERT INTO receipts VALUES(?,?,?,?)", receipts)
        self.refs = refs(pages)
        return pages

    def handle(self, earth, msg):
        key, page, action = msg["key"], msg["page"], msg["action"]
        actor, op, index = msg["actor"], msg["operation"], msg["index"]
        if (key not in KEYS or page not in PAGES or action not in ("read", "repair") or
                actor not in ("a", "b") or type(index) is not int or index not in range(10) or
                not op.startswith("operation/district/")):
            return {"reject": "INVALID_DISTRICT_COMMAND"}
        command = [key, page, actor, action, index]
        for attempt in range(2):
            directory = earth.directory
            route = directory.routes()[key]
            role = owner(route)
            worker = earth.workers[role]
            require(route["server_instance_id"] == worker.token and
                    directory.clock() < route["expires_at_ms"], "DISTRICT_FENCED")
            try:
                receipt = directory.receipt(op, command)
            except Rejected:
                return {"reject": "COMMAND_REPLAY_CONFLICT"}
            if receipt:
                return dict(receipt, replay=True)
            base = self.refs[key][page]
            fence = dict(key=key, page=page, generation=route["lease_generation"], base=base)
            try:
                reply = worker.request("district", **fence, actor=actor, operation=op, action=action, index=index)
            except OSError:
                if attempt:
                    raise
                earth.recover(role)
                continue
            require(directory.routes()[key] == route and directory.clock() < route["expires_at_ms"] and
                    reply["base"] == base and reply["generation"] == fence["generation"], "STALE_DISTRICT_REPLY")
            if "reject" in reply:
                return {"reject": reply["reject"]}
            blob = reply["blob"]
            if action == "read":
                require(digest(blob) == base, "DISTRICT_READ_CORRUPT")
                return dict(success=True, blob=blob, digest=base, owner=role, pid=worker.proc.pid)
            result = commit(directory, key, route, page, base, blob, op, command)
            self.refs[key][page] = result["digest"]
            earth.event("district_commit", key=key, page=page, actor=actor, pid=worker.proc.pid,
                        role=role, operation=op, digest=result["digest"])
            try:
                ack = worker.request("district_install", **fence, blob=blob, digest=result["digest"])
                require(ack["digest"] == result["digest"], "DISTRICT_INSTALL")
            except OSError:
                earth.recover(role)
            return result
