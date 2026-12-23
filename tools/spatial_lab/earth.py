"""Local Earth simulation workers behind the normal M3 ENet dedicated server.

M3 publishes player rows and owns M6. The leased outpost worker executes
item, mining and building commands on a single transferable cut.
"""
from collections import Counter
from contextlib import suppress
from pathlib import Path
import json
import secrets
import socket
import struct
from threading import Event, Thread
import time
import traceback

from . import districts
from .directory import Directory, Rejected, encode, now_ms, require
from .outpost import OUTPOST, Outpost, identity, install, load_cut
from .placement import Placement, Policy
from .processes import Process
from .world import WEST, owner

# One connected pair of bins around the outpost, a western approach and the
# original SM1 secondary. SM1 hysteresis (10m out, 0m back) precedes partitioning.
EAST = "6-1"
MOON = "7-1"
INITIAL = {"1-1": "A", OUTPOST: "A", "3-1": "A", EAST: "B"}


def cell_for(actor):
    if actor.get("body") == "moon":
        return MOON
    require(actor["region"] in ("A", "B"), "UNBOUND_ACTOR")
    if actor["region"] == "B":
        return EAST
    x = actor["x"]
    return "1-1" if x < -5 else OUTPOST if x < 6 else "3-1"


def read_message(stream):
    head = stream.read(4)
    if not head:
        return None
    require(len(head) == 4, "TRUNCATED_HEADER")
    size, = struct.unpack(">I", head)
    require(0 < size <= 16_777_216, "BAD_SIZE")
    data = stream.read(size)
    require(len(data) == size, "TRUNCATED_FRAME")
    return json.loads(data)


class Worker(Process):
    worker_script = "earth_worker.gd"
    preview_sent = ""
    preview_ready = ""

    def prepare_outpost(self, directory, ref):
        if not ref or self.preview_ready == ref:
            return True
        fields = {} if self.preview_sent == ref else {"blob": load_cut(directory, ref)}
        reply = self.request("outpost_prepare", digest=ref, **fields)
        self.preview_sent = "" if reply.get("required") else ref
        if reply["ready"]:
            require(reply["digest"] == ref, "OUTPOST_PREVIEW_MISMATCH")
            self.preview_ready = ref
        return reply["ready"]

    def request(self, op, **fields):
        return self.call(op, instance=self.token, **fields)


class Earth:
    """One serialized admission loop. Only the load driver changes demand."""
    exterior = EAST

    def __init__(self, godot, folder, items, steps, fast=False, district_source=None):
        require(100 <= items <= 100000 and 1 <= steps <= 256, "LOAD_RANGE")
        self.godot, self.folder = str(godot), Path(folder)
        self.folder.mkdir(parents=True, exist_ok=False)
        self.items, self.steps = items, steps
        # Ore runs every sixth M3 tick. Reserve 1/3 of its 100 ms period for a worker.
        self.policy = Placement(30, Policy.fast() if fast else Policy())
        self.demand = Event()
        self.load_on_presence = False
        self.expect_disconnect = Event()
        self.stop = Event()
        self.bound = Event()
        self.listener = socket.socket()
        self.listener.bind(("127.0.0.1", 0))
        self.listener.listen(1)
        self.listener.settimeout(.25)
        self.key = secrets.token_hex(32)
        self.thread = Thread(target=self._serve, name="earth-spatial")
        self.error = None
        self.workers = {}
        self.serial = Counter()
        self.pending = None
        self.spare = None
        self.retiring = None
        self.moves = Counter()
        self.view = {}
        self.tick = 0
        self.scheduled_steps = 1
        self.last_frame = -1
        self.last_route = {}
        self.patch = []
        self.history = []
        self.latest_tick = {}
        self.events = []
        self.directory = None
        self.outpost = Outpost()
        self.faults = set()
        self.districts = districts.Districts(district_source) if district_source else None
        self.initial = {**INITIAL, "0-1": "A"} if self.districts else INITIAL

    def start(self):
        self.thread.start()
        return {"DWS_SPATIAL_PORT": str(self.listener.getsockname()[1]), "DWS_SPATIAL_KEY": self.key,
                "DWS_EARTH_DISTRICTS": "1" if self.districts else "0"}

    def bind(self, process):
        self.server = process
        self.bound.set()

    def close(self):
        self.stop.set()
        self.thread.join(45)
        require(not self.thread.is_alive(), "SUPERVISOR_STUCK")
        require(self.error is None, self.error)

    def event(self, name, **fields):
        row = dict(event=name, tick=self.tick, time_ms=now_ms(), **fields)
        self.events.append(row)
        if len(self.events) > 2048:
            del self.events[:1024]
        with (self.folder / "events.jsonl").open("a", encoding="utf8") as log:
            print(encode(row), file=log)

    def _serve(self):
        try:
            while not self.stop.is_set():
                try:
                    conn, _ = self.listener.accept()
                except socket.timeout:
                    continue
                with conn, conn.makefile("rb") as stream:
                    conn.settimeout(5)
                    conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                    hello = read_message(stream)
                    require(self.bound.wait(3) and hello["op"] == "hello" and
                            secrets.compare_digest(hello["key"], self.key) and
                            hello["pid"] == self.server.pid and hello["serial"] == 1, "M3_IDENTITY")
                    self.build = hello["build"]
                    seed = self.boot()
                    # Earth can spend tens of seconds loading terrain and avatars
                    # after M3 setup. Never issue a lease before the first real tick.
                    conn.settimeout(90)
                    serial, response = 1, {"ready": True}
                    while not self.stop.is_set():
                        data = encode(dict(response, serial=serial)).encode()
                        conn.sendall(struct.pack(">I", len(data)) + data)
                        msg = read_message(stream)
                        if msg is None:
                            break
                        serial += 1
                        require(msg["serial"] == serial, "M3_SEQUENCE")
                        if seed is not None:
                            self.seed_world(seed)
                            seed = None
                            conn.settimeout(30)
                        if msg["op"] == "move":
                            response = self.move(msg)
                        elif msg["op"] == "earth_cut":
                            response = self.earth_cut(msg)
                        elif msg["op"] == "district" and self.districts:
                            response = self.districts.handle(self, msg)
                        elif msg["op"].startswith("outpost_"):
                            response = self.outpost.handle(self, msg)
                        else:
                            require(msg["op"] == "frame", "UNKNOWN_REQUEST")
                            self.frame(msg)
                            response = {"committed": True}
                break
        except Exception as exc:
            expected = self.expect_disconnect.is_set() and isinstance(
                exc, (ConnectionResetError, BrokenPipeError, ConnectionAbortedError))
            if not expected:
                self.error = traceback.format_exc()
                self.event("error", reason=str(exc))
        finally:
            self.listener.close()
            self.finish_retirement()
            if self.directory:
                self.directory.close()
            if self.pending:
                self.pending.close(kill=True)
            self.drop_spare()
            for proc in self.workers.values():
                proc.close()

    def spawn(self, role):
        self.serial[role] += 1
        return Worker(self.godot, role, self.folder, serial=self.serial[role])

    def boot(self):
        self.directory = Directory(self.folder / "spatial.sqlite", world_id="world/earth")
        hot = (self.items - 2) * 3 // 5
        self.counts = {"1-1": 1, OUTPOST: hot, "3-1": self.items - 2 - hot, EAST: 1}
        states = {}
        pages = {}
        if self.districts:
            self.counts["0-1"] = 1  # A keeps the western approach lease.
            self.counts[OUTPOST] -= 1
            pages = self.districts.bootstrap(self.directory)
        if self.initial.get(MOON) == "C":
            self.counts[MOON] = 1
            self.counts[OUTPOST] -= 1
        for role in sorted(set(self.initial.values())):
            self.workers[role] = self.spawn(role)
        for role, proc in self.workers.items():
            proc.wait()
            require(proc.build == self.build, "ENGINE_MISMATCH")
            counts = {k: self.counts[k] for k, r in self.initial.items() if r == role}
            states.update(proc.request("seed", counts=counts, planet="moon" if MOON in counts else "earth", districts=pages if role == "A" else {})["cells"])
        return states

    def seed_world(self, states):
        if self.districts:
            require(districts.selected(states) == self.districts.refs, "DISTRICT_SEED")
        self.directory.seed(states, self.initial, {r: p.token for r, p in self.workers.items()})
        self.event("ready", m3=self.server.pid, items=self.items,
                   workers={r: p.proc.pid for r, p in self.workers.items()})

    def earth_cut(self, msg):
        key = cell_for(msg)
        route = self.directory.routes()[key]
        role, generation = owner(route), route["lease_generation"]
        proc = self.workers[role]
        require(route["server_instance_id"] == proc.token and now_ms() < route["expires_at_ms"],
                "EXCAVATION_FENCED")
        proposal = proc.request("earth_cut", key=key, generation=generation,
                                base=msg["base"], input=msg["input"])
        require(proposal["generation"] == generation and proposal["base"] == msg["base"]
                and self.directory.routes()[key] == route and now_ms() < route["expires_at_ms"],
                "STALE_EXCAVATION")
        self.event("earth_cut", actor=msg["actor"], base=msg["base"], role=role,
                   pid=proc.proc.pid, removed=proposal["removed"])
        return {"removed": proposal["removed"]}

    def move(self, msg):
        key = cell_for(msg)
        actor = msg["player"]
        if msg["tick"] <= self.latest_tick.get(actor, -1):
            raise Rejected("STALE_MOVEMENT_TICK")
        for attempt in range(2):
            route = self.directory.routes()[key]
            role, generation = owner(route), route["lease_generation"]
            proc = self.workers[role]
            require(route["server_instance_id"] == proc.token and now_ms() < route["expires_at_ms"],
                    "MOVEMENT_FENCED")
            try:
                response = proc.request("move", key=key, generation=generation, player=msg["player"],
                                        seq=msg["seq"], tick=msg["tick"], input=msg["input"])
            except OSError:
                if attempt:
                    raise
                self.recover(role)
                continue
            require(self.directory.routes()[key] == route and now_ms() < route["expires_at_ms"]
                    and response["generation"] == generation and
                    all(response[k] == msg[k] for k in ("tick", "seq", "player")), "STALE_MOVEMENT_REPLY")
            self.latest_tick[actor] = msg["tick"]
            self.moves[actor + "/" + role] += 1
            binding = (role, proc.proc.pid, generation)
            if self.last_route.get(actor) != binding:
                self.event("movement", actor=actor, role=role, pid=proc.proc.pid, generation=generation,
                           key=key, server_tick=msg["tick"], seq=msg["seq"])
                self.last_route[actor] = binding
            return {"result": response["result"]}

    def _batch(self, role, msg, steps):
        routes = self.directory.routes()
        epochs = {k: v["lease_generation"] for k, v in routes.items() if owner(v) == role}
        players = {k: {} for k in epochs}
        for actor, row in msg["actors"].items():
            key = cell_for(row)
            if key in epochs:
                players[key][actor] = dict(entity=row["entity"], seq=row["seq"],
                                           x_mm=round(row["x"] * 1000), z_mm=round(row["z"] * 1000),
                                           session_epoch=row["session_epoch"], authority_epoch=epochs[key])
                if "carried" in row:
                    players[key][actor].update(carried=row["carried"], crossings=row["crossings"])
        batch = dict(generations=epochs, players=players, steps=steps, tick=self.tick + 1,
                     view=msg.get("view", self.view))
        if "vehicle" in msg or "vehicles" in msg:
            batch["vehicles"] = {}
        for vehicle in msg.get("vehicles", [msg["vehicle"]] if "vehicle" in msg else []):
            key = cell_for(vehicle)
            # Quantise before the worker JSON round trip, as for player coordinates.
            pose = {k: v for k, v in vehicle.items() if k not in ("x","z","speed","charge","heading")}
            pose.update(x_mm=round(vehicle["x"]*1000), z_mm=round(vehicle["z"]*1000),
                        speed_mm_s=round(vehicle["speed"]*1000), charge_mj=round(vehicle["charge"]*1000),
                        heading_urad=round(vehicle["heading"]*1e6))
            if key in epochs:
                batch["vehicles"].setdefault(key, {})[vehicle["id"]] = pose
        return batch

    def frame(self, msg):
        require(msg["tick"] > self.last_frame, "FRAME_ORDER")
        self.last_frame = msg["tick"]
        occupied = self.load_on_presence and any(cell_for(row) == OUTPOST for row in msg["actors"].values())
        steps = self.scheduled_steps
        next_steps = self.steps if occupied or self.demand.is_set() else 1
        started = time.perf_counter()
        packets = {r: self._batch(r, msg, steps) for r in self.workers}
        # Each owner advances a disjoint set in parallel. Retry only the dead
        # owner against the last SQLite cut. A partial frame never commits.
        for role, proc in self.workers.items():
            try:
                proc.send("frame", instance=proc.token, **packets[role])
            except OSError:
                packets[role] = None
        costs, work, cells = dict.fromkeys(WEST, 0), {}, {}
        for role in list(self.workers):
            try:
                if packets[role] is None:
                    raise ConnectionError()
                reply = self.workers[role].receive()
            except OSError:
                self.recover(role)
                packets[role] = self._batch(role, msg, steps)
                reply = self.workers[role].request("frame", **packets[role])
            batch = packets[role]
            require(reply["generations"] == batch["generations"] and
                    reply["cells"].keys() == batch["players"].keys() == reply["us"].keys(),
                    "PARTIAL_FRAME")
            for key, state in reply["cells"].items():
                if "vehicles" in batch:
                    require(state.get("vehicles") == batch["vehicles"].get(key, {}), "VEHICLE_FRAME")
                require(key not in cells and state["players"] == batch["players"][key] and
                        state["view"] == batch["view"] and len(state["bodies"]) == 4 * ((8 * self.counts[key]+2)//3),
                        "DIVERGENT_FRAME")
            work[role] = sum(reply["us"].values())
            costs.update(reply["us"])
            cells.update(reply["cells"])
        if self.districts:
            require(districts.selected(cells) == self.districts.refs, "DISTRICT_FRAME")
        require(cells[OUTPOST].get("domain", "") == self.outpost.ref, "OUTPOST_FRAME")
        routes = self.directory.routes()
        self.directory.advance(self.tick+1, {k: (routes[k], state) for k, state in cells.items()}, [])
        self.tick += 1
        # Never publish pending checksums to observers or fault injection.
        self.view = msg.get("view", self.view)
        # Charge actual worker CPU time plus collection cost for placement.
        # Record the foreground wait separately so overlapping work is visible.
        collect_ms = round((time.perf_counter()-started)*1000, 3)
        row = dict(phase="ABC" if self.patch else "AB", work_us=work, cells_us=costs,
                   ack_ms=collect_ms + max(work.values())/1000, collect_ms=collect_ms)
        self.history = (self.history + [row])[-3:]
        if not self.outpost.pending:
            self.rebalance(row)
        self.scheduled_steps = next_steps
        for role in list(self.workers):
            try:
                prepared = self.workers[role].request("prepare", tick=self.tick+1, steps=next_steps)
                require(prepared.get("preparing") == self.tick+1, "STALE_PREPARE")
            except OSError:
                self.recover(role)  # next frame will compute the missing step inline
        row["foreground_ms"] = round((time.perf_counter()-started)*1000, 3)
        with (self.folder / "frames.jsonl").open("a", encoding="utf8") as log:
            print(encode(dict(row, tick=self.tick, steps=steps, server_tick=msg["tick"], view=self.view,
                              moves=dict(self.moves), reason=self.policy.status["reason"])), file=log)

    def finish_retirement(self):
        if self.retiring:
            self.retiring.join()
            self.retiring = None

    def drop_spare(self):
        if self.spare:
            self.spare.close(kill=True)
            self.spare = None

    def prepare_spare(self):
        # The spare can validate the latest committed cut, but cannot execute
        # commands. The decision never waits for a slow spare.
        if self.spare:
            try:
                if self.spare.ready() and OUTPOST in self.keys:
                    self.spare.prepare_outpost(self.directory, self.outpost.ref)
            except (OSError, RuntimeError):
                self.drop_spare()

    def rebalance(self, row):
        self.prepare_spare()
        now = time.monotonic()
        if self.districts:
            # Exercise exactly one multi-cell CAS, independent of CPU speed.
            decision = None
            if self.demand.is_set() and not self.patch:
                decision = dict(action="split", cells=list(districts.KEYS), load_pct=None)
            elif self.patch and not self.demand.is_set():
                decision = dict(action="merge")
            self.policy.status = {"reason": "district_scenario"}
        else:
            decision = self.policy.observe(now, row)
        if OUTPOST in self.patch and self.policy.status["reason"] in ("cooling", "cooldown"):
            try:
                self.workers["A"].prepare_outpost(self.directory, self.outpost.ref)
            except OSError:
                self.recover("A")
                return
        if self.pending:
            try:
                if not self.pending.ready():
                    return
                if OUTPOST in self.keys and not self.pending.prepare_outpost(self.directory, self.outpost.ref):
                    # Don't starve a hot cell if commands continuously change its
                    # digest. Fall back to validating the latest cut at staging.
                    if now - self.pending.started < 4.0:
                        return
            except (OSError, RuntimeError):
                self.pending.close(kill=True)
                self.pending = None
                self.drop_spare()
                self.policy.settled(now, False)
                self.event("startup_lost")
                return
            if not self.districts and not self.policy.still_needed(True, self.keys, self.history):
                self.pending.close()
                self.drop_spare()
                self.pending = None
                self.policy.settled(now, False)
                self.event("cancelled")
                return
            self.workers["C"], self.pending = self.pending, None
            if not self.transfer(self.keys, "C"):
                self.drop_spare()
                self.policy.settled(time.monotonic(), False)
                return
            self.patch = self.keys
        elif decision and decision["action"] == "split":
            self.keys = decision["cells"]
            require(set(self.keys) <= INITIAL.keys(), "UNMAPPED_CELL")
            self.finish_retirement()
            self.pending = self.spawn("C")
            self.spare = self.spawn("C")
            self.event("starting", keys=self.keys, load=decision["load_pct"])
            return
        elif decision and decision["action"] == "merge":
            if not self.transfer(self.patch, "A"):
                self.policy.settled(time.monotonic(), False)
                return
            self.drop_spare()
            retired = self.workers.pop("C")
            self.retiring = Thread(target=retired.close, name="retired-C")
            self.retiring.start()
            self.patch = []
        else:
            return
        self.policy.settled(time.monotonic(), True)

    def recover(self, role):
        started = time.monotonic()
        old = self.workers[role]
        old.close(kill=True)
        self.directory.close()
        self.directory = Directory(self.folder / "spatial.sqlite", world_id="world/earth")
        keys = [k for k, t in self.directory.routes().items() if owner(t) == role]
        warm = role == "C" and self.spare is not None and self.spare.proc.poll() is None
        if warm:
            replacement, self.spare = self.spare, None
        else:
            replacement = self.spawn(role)
        self.workers[role] = replacement
        replacement.wait()
        self.transfer(keys, role, restart=True)
        self.outpost.revalidate(self, old.token)
        self.event("recovered", role=role, old_pid=old.proc.pid, pid=replacement.proc.pid, warm=warm,
                   ms=round(1000*(time.monotonic()-started), 3))
        self.policy.settled(time.monotonic(), True)

    def cancel_undecided(self, dst, plan, routes, states, ref, blob, summary, prevalidated=False):
        require(not self.directory.has_decision(plan) and self.directory.routes() == routes
                and self.directory.snapshot() == states and load_cut(self.directory, ref) == blob,
                "UNDECIDED_OWNER_CHANGED")
        self.event("pre_decision_loss", pid=self.workers[dst].proc.pid,
                   owner=owner(routes[OUTPOST]), digest=ref, summary=summary, prevalidated=prevalidated,
                   districts=districts.selected(states))
        if dst == "C":
            self.workers.pop(dst).close(kill=True)
        else:
            self.recover(dst)  # A still owns the approach cells during a failed merge.
        return False

    def transfer(self, keys, dst, restart=False):
        proc = self.workers[dst]
        require(proc.build == self.build, "ENGINE_MISMATCH")
        states, routes = self.directory.snapshot(), self.directory.routes()
        src = owner(routes[keys[0]])
        expected = {k: routes[k] for k in keys}
        group = {k: states[k] for k in keys}
        ref = group.get(OUTPOST, {}).get("domain", "")
        blob = load_cut(self.directory, ref)
        plan = f"earth/{self.tick}/{src}/{dst}/{proc.token}"
        try:
            pages = districts.read_pages(self.directory.db, group)
            reply = proc.request("stage", cells=group, blob=blob, districts=pages)
        except OSError:
            if restart:
                raise
            return self.cancel_undecided(dst, plan, routes, states, ref, blob, {})
        require(reply["digest"] == ref, "OUTPOST_STAGE")
        staged = reply["cells"]
        require(staged == group, "BAD_COPY")
        restored_view = staged[keys[0]].get("view", {})
        require(all(x.get("view", {}) == restored_view for x in staged.values())
                and restored_view == self.view, "RECOVERY_VIEW_MISMATCH")
        proc.preview_sent = proc.preview_ready = ""
        proof = dict(digest=ref, summary=reply["summary"], prevalidated=reply.get("warmed", False))
        if pages:
            proof["districts"] = districts.refs(pages)
        split = dst == "C" and not restart and OUTPOST in keys
        if split and "before" in self.faults:
            self.faults.remove("before")
            proc.proc.kill()
            proc.proc.wait(timeout=5)
        if not restart and proc.proc.poll() is not None:
            return self.cancel_undecided(dst, plan, routes, states, ref, blob, reply["summary"], proof["prevalidated"])
        epochs = self.directory.decide(plan, expected, dst, proc.token, self.tick, staged, restart=restart)
        if split and "after" in self.faults:
            self.faults.remove("after")
            proc.proc.kill()
            proc.proc.wait(timeout=5)
            require(self.directory.has_decision(plan) and owner(self.directory.routes()[OUTPOST]) == dst
                    and load_cut(self.directory, ref) == blob, "DECIDED_OWNER_LOST")
            require(all(self.directory.routes()[k]["server_instance_id"] == proc.token for k in keys),
                    "PARTIAL_DECISION")
            self.event("post_decision_loss", pid=proc.proc.pid, owner=dst, **proof)
        if pages:
            districts.assert_fenced(self.directory, expected, pages)
            proof["district_fences"] = sorted(pages)
        if ref:
            try:
                install(self.directory, identity(expected[OUTPOST]), ref, blob)
            except Rejected as exc:
                require(str(exc) == "STALE_OUTPOST_WRITER", "OUTPOST_FENCE")
            else:
                raise Rejected("OUTPOST_OLD_OWNER_ACCEPTED")
        if not restart:
            with suppress(OSError):  # already fenced, no mutation can be published by the old process
                self.workers[src].request("retire", generations={k: t["lease_generation"] for k,t in expected.items()})
        try:
            proc.request("activate", generations=epochs)
        except OSError:
            if restart:
                raise
            self.recover(dst)
        try:
            self.directory.advance(self.tick + 1,
                                   {k: (routes[k], dict(v, tick=self.tick+1)) for k, v in states.items()}, [])
        except Rejected as exc:
            require(str(exc) == "STALE_WRITER", "BAD_FENCE")
        else:
            raise Rejected("STALE_LEASE_ACCEPTED")
        self.event("restart" if restart else "transfer", src=src, dst=dst,
                   pid=proc.proc.pid, generations=epochs, stale_rejected=True,
                   players=sorted(a for state in group.values() for a in state["players"]),
                   view=restored_view, **proof)
        return True
