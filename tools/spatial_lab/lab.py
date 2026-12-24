"""Local SM-D1 / SM-D2 experiment with manual, scripted and measured placement."""
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from copy import deepcopy
import hashlib
from time import perf_counter, sleep

from .directory import Directory, Rejected, encode, require
from .processes import Process
from .placement import Placement
from .workload import active
from .world import CLIENTS, actors, initial, locate, owner, region, verify, views


def ms(start):
    return round((perf_counter() - start) * 1000, 3)


def membership(states):
    return {k: v["players"] for k, v in states.items() if v["players"]}


def digest(states):
    return hashlib.sha256(encode(states).encode()).hexdigest()


class Lab:
    def __init__(self, args, folder):
        self.args = args
        self.folder = folder
        self.hotspot = region(args.cells)
        self.placement = Placement(args.hz, args.policy) if args.mode == "auto" else None
        self.keys = [] if self.placement else region(",".join(getattr(args, "static_cells", self.hotspot)))
        self.live_load = False
        self.retired = None
        self.path = folder / "catalog.sqlite"
        self.directory = Directory(self.path)
        self.workers = {}
        self.serial = Counter()
        self.pool = ThreadPoolExecutor(1)
        self.frames = []
        self.moves = []
        self.history = []
        self.events = (folder / "events.jsonl").open("w", encoding="utf-8", buffering=1)
        self.origin = perf_counter()
        self.phase = "AB"
        self.tick = 0
        self.costs = {}
        self.job = None
        self.cycles = 0
        self.fault = args.fault
        self.ready_c = None
        self.transfers = Counter()
        self.cut_ms = 0.0

    def event(self, name, **data):
        event = dict(tick=self.tick, elapsed_ms=ms(self.origin), event=name, **data)
        self.events.write(encode(event) + "\n")
        self.history.append(event)
        print(encode(event), flush=True)

    def spawn(self, role):
        self.serial[role] += 1
        self.workers[role] = Process(self.args.godot, role, self.folder,
                                     self.args.graphics, self.serial[role])
        return self.workers[role]

    def close(self):
        self.pool.shutdown()
        for worker in self.workers.values():
            worker.close()
        self.events.close()
        self.directory.close()

    def boot(self):
        static = self.args.mode == "static"
        owners, specs, self.home = initial(self.hotspot, self.args.items, False)
        if static:
            owners.update(dict.fromkeys(self.keys, "C"))
        self.counts = {k: v["count"] for k, v in specs.items()}
        for role in sorted(set(owners.values())) + list(CLIENTS):
            self.spawn(role)
        for proc in self.workers.values():
            proc.wait()
        self.build = self.workers["A"].build
        require(self.build.startswith("a13da4feb") and all(p.build == self.build
                for p in self.workers.values()), "BUILD_MISMATCH")
        self.states = {}
        for name in sorted(set(owners.values())):
            reply = self.workers[name].call("seed", cells={k: v for k, v in specs.items() if owners[k] == name})
            self.states.update(reply["states"])
        verify(self.states, 0, self.counts)
        self.directory.seed(self.states, owners, {k: p.token for k, p in self.workers.items()})
        if static:
            self.phase = "ABC"
        self.initial_digest = digest(self.states)
        self.event("READY", pids={k: p.proc.pid for k, p in self.workers.items()},
                   build=self.build, cells=self.keys, items=self.args.items, phase=self.phase,
                   scenario=self.args.scenario, ore_cells=self.hotspot, substeps=self.args.substeps)

    def warm(self, who, player, source, target, job):
        key = f"{job}/{who}"
        returned = self.workers[target].call("warm_player", id=key, player=player, source=source)
        require(returned["player"] == player, "CARRY_CONTENT")
        return target, key, player["authority_epoch"] + 1

    def activate_players(self, transfers):
        for target, key, epoch in transfers:
            reply = self.workers[target].call("commit_player", id=key, epoch=epoch)
            require(reply["epoch"] == epoch, "PLAYER_NOT_ACTIVATED")

    def inputs(self, routes):
        frames, ghosts = views(self.states, routes, self.costs, self.keys, self.home,
                               self.phase, self.args.items, self.args.radius)
        for role in CLIENTS:
            if self.placement:
                frames[role].update(placement=self.placement.status, live=self.args.scenario == "live",
                                    hot=active(self.args, self.tick, self.live_load))
            self.workers[role].send("view", mode=self.args.mode, **frames[role])
        commands = {}
        control = ""
        for role in CLIENTS:
            reply = self.workers[role].receive()
            require(reply["tick"] == self.tick and reply["seq"] == self.tick + 1 and
                    reply["owner"] == frames[role]["players"][role]["owner"] and
                    sorted(reply["seen"]) == sorted(frames[role]["players"]), "CLIENT_VIEW")
            commands[role] = {k: reply[k] for k in ("seq", "dx", "dy", "action")}
            if role == "P1":
                control = reply["plan"]
                if self.args.mode == "manual" and reply["selection"] and self.phase == "AB":
                    try:
                        self.keys = region(reply["selection"])
                        self.event("selected", cells=self.keys)
                    except Rejected as exc:
                        self.event("selection_refused", reason=str(exc))
        return commands, control, ghosts

    def advance(self):
        start = perf_counter()
        routes = self.directory.routes()
        commands, control, ghosts = self.inputs(routes)
        next_tick = self.tick + 1
        if control in ("heat", "cool"):
            self.live_load = control == "heat"
        hot = active(self.args, next_tick, self.live_load)
        substeps = dict.fromkeys(self.hotspot, self.args.substeps) if hot else {}
        groups = {}
        for key, route in routes.items():
            groups.setdefault(owner(route), {})[key] = route
        if self.job and self.job["staged"]:
            groups.setdefault(self.job["target"], {})
        members = membership(self.states)
        for name, subset in groups.items():
            relevant = set(subset)
            if self.job and name == self.job["target"]:
                relevant.update(self.job["staged"])
            local = {k: v for k, v in members.items() if k in relevant}
            inputs = {who: commands[who] for group in local.values() for who in group}
            self.workers[name].send("tick", tick=next_tick, routes=subset, players=local,
                                    inputs=inputs, ghosts=ghosts[name], substeps=substeps)
        states, costs, results, shadows, proofs, work = {}, {}, {}, {}, {}, {}
        for name, subset in groups.items():
            packet = self.workers[name].receive()
            require(packet["proofs"] == subset and packet["states"].keys() == subset.keys()
                    and packet["ghost_count"] == len(ghosts[name]), "SENDER_MISMATCH")
            require(not results.keys() & packet["results"].keys(), "TWO_WRITERS")
            states.update(packet["states"])
            proofs.update(packet["proofs"])
            costs.update(packet["costs"])
            results.update(packet["results"])
            shadows.update(packet["shadow"])
            work[name] = packet["us"]
        require(results.keys() == commands.keys() and not {"INVALID", "SEQUENCE_ERROR"} & set(results.values()),
                "LOST_INPUT")
        if self.job:
            require(set(shadows) == set(self.job["staged"]), "MISSING_SHADOW")
            for key, shadow in shadows.items():
                require(shadow == states[key], "DIVERGENT_REPLAY")
        transfers = []
        crossings = []
        for key, cell in states.items():
            for who, player in list(cell["players"].items()):
                dest = locate(player)
                if dest == key:
                    continue
                src, dst = owner(routes[key]), owner(routes[dest])
                if src != dst:
                    transfers.append(self.warm(who, player, src, dst, f"walk/{next_tick}"))
                    player["authority_epoch"] += 1
                    crossings.append((who, src, dst, player["box"]))
                states[dest]["players"][who] = cell["players"].pop(who)
        self.balance = verify(states, next_tick, self.counts)
        operations = [(f"{who}/{next_tick}", commands[who], results[who]) for who in CLIENTS]
        self.directory.advance(next_tick, {k: (proofs[k], state) for k, state in states.items()}, operations)
        self.activate_players(transfers)
        self.states, self.tick, self.costs = states, next_tick, costs
        for who, src, dst, box in crossings:
            self.transfers[src + dst] += 1
            self.events.write(encode(dict(tick=self.tick, event="walk", who=who, src=src, dst=dst, box=box)) + "\n")
        self.frames.append(dict(tick=self.tick, phase=self.phase, work_us=work, cells_us=costs, hot=hot,
                                elapsed_ms=ms(self.origin),
                                selection=list(self.keys), positions={p: [v["x"], v["y"]] for p, v in actors(states).items()},
                                players={who: owner(routes[locate(p)]) for who, p in actors(states).items()},
                                projections={name: len(ghosts[name]) for name in groups},
                                selected_us=sum(costs[k] for k in self.keys), ack_ms=ms(start)))
        return control

    def begin(self, split):
        source, target = ("A", "C") if split else ("C", "A")
        if self.job or self.phase != ("AB" if split else "ABC"):
            return
        self.phase = "START_C" if split else "RETURN"
        pid = f"{source}-{target}-{len(self.history)}"
        self.job = dict(source=source, target=target, id=pid, staged=[], start=perf_counter(), bytes=0)
        try:
            proc = self.spawn("C") if split else self.workers["A"]
        except OSError:
            if not self.placement or not split:
                raise
            self.cancel("spawn_failed")
            return
        self.event("begin", plan=pid, target_pid=proc.proc.pid, cells=self.keys)

    def cancel(self, reason):
        job = self.job
        require(not self.directory.has_decision(job["id"]), "CANNOT_CANCEL_COMMITTED")
        if job["target"] == "C":
            proc = self.workers.pop("C", None)
            if proc:
                self.retired = self.pool.submit(proc.close, kill=True)
            self.phase = "AB"
        else:
            self.workers["A"].call("discard")
            self.phase = "ABC"
        self.event("abort_before_commit", plan=job["id"], reason=reason)
        self.job = None
        if self.placement and self.phase == "AB":
            self.keys = []
        if self.placement:
            self.placement.settled(perf_counter(), False)

    def rebalance(self):
        row = self.frames[-1]
        retiring = self.retired is not None and not self.retired.done()
        if not self.job:
            info = self.placement.observe(perf_counter(), row,
                                          available=self.args.max_servers == 3 and not retiring)
            if info:
                self.event("placement", **info)
                if info["action"] == "split":
                    self.keys = region(",".join(info["cells"]))
                    self.begin(True)
                elif info["action"] == "merge":
                    self.begin(False)
        row["placement"] = self.placement.status

    def progress(self):
        if not self.job:
            return
        job = self.job
        target = self.workers[job["target"]]
        try:
            if not target.ready():
                return
        except (OSError, RuntimeError):
            if not self.placement or job["target"] != "C":
                raise
            self.cancel("target_unavailable")
            return
        require(target.build == self.build, "INCOMPATIBLE_WORKER")
        if self.phase == "START_C":
            self.phase = "COPY_C"
            self.event("C_ready", startup_ms=target.start_ms, pid=target.proc.pid)
        offset = len(job["staged"])
        if offset < len(self.keys):
            # Subsequent steps replay the live command stream on the staged subset.
            batch = {key: self.states[key] for key in self.keys[offset:offset + self.args.batch]}
            try:
                got = target.call("stage", cells=batch)["states"]
            except OSError:
                if job["target"] != "C":
                    raise
                self.cancel("target_lost")
                return
            require(all(got[k] == state for k, state in batch.items()), "BAD_BASE")
            job["bytes"] += len(encode(batch))
            job["staged"].extend(batch)
            return
        if self.placement and not self.placement.still_needed(job["target"] == "C", self.keys, self.frames):
            self.cancel("pressure_changed")
            return
        if self.fault == "before" and job["target"] == "C":
            self.fault = ""
            target.proc.kill()
            target.proc.wait()
        try:
            self.cut(job)
        except OSError:
            # The durable decision, not a local failure flag, determines
            # whether returning to the source is legal.
            if job["target"] != "C" or self.directory.has_decision(job["id"]):
                raise
            self.cancel("target_lost")

    def cut(self, job):
        start = perf_counter()
        src, dst = job["source"], job["target"]
        proc = self.workers[dst]
        current = self.directory.routes()
        expected = {k: current[k] for k in self.keys}
        require(all(owner(t) == src for t in expected.values()), "BAD_SOURCE")
        group = {k: self.states[k] for k in self.keys}
        shadow = proc.call("seal", players=membership(group))["states"]
        require(shadow == group, "FINAL_CUT_MISMATCH")
        cut_players = actors(group)
        transfers = [self.warm(who, p, src, dst, job["id"]) for who, p in cut_players.items()]
        decision = self.directory.decide(job["id"], expected, dst, proc.token, self.tick, shadow)
        self.workers[src].call("retire", keys_to_move=self.keys)
        if self.fault == "after" and dst == "C":
            self.fault = ""
            proc.proc.kill()
            proc.proc.wait()
        crashed = False
        try:
            proc.call("activate", keys_to_move=self.keys)
            self.activate_players(transfers)
        except OSError:
            # The source is already fenced. Reopen the directory and prove that
            # replaying this exact decision cannot increment the epoch twice.
            crashed = True
            proc.close(kill=True)
            self.directory.close()
            self.directory = Directory(self.path)
            require(self.directory.decide(job["id"], expected, dst, proc.token, self.tick, shadow)
                    == decision, "LOST_DECISION")
            self.recover(dst)
        self.states = self.directory.snapshot()
        for who, player in cut_players.items():
            restored = actors(self.states)[who]
            require(restored == dict(player, authority_epoch=player["authority_epoch"] + 1 + int(crashed)),
                    "PLAYER_CUT_MISMATCH")
        verify(self.states, self.tick, self.counts)
        self.cut_ms = ms(start)
        # Submit a real stale write at the exact next sequence, including the
        # case where A owns the cells again after C. No transaction may leak.
        stale = dict(self.directory.routes())
        stale.update(expected)
        try:
            self.directory.advance(self.tick + 1, {k: (stale[k], dict(v, tick=self.tick + 1))
                                                  for k, v in self.states.items()}, [])
        except Rejected as exc:
            require(str(exc) == "STALE_WRITER", "WRONG_FENCE")
        else:
            raise Rejected("OLD_WRITER_ACCEPTED")
        self.phase = "ABC" if dst == "C" else "AB"
        if dst == "A":
            self.cycles += 1
            self.retired = self.pool.submit(self.workers.pop("C").close)
        else:
            self.ready_c = self.tick
        self.job = None
        if self.placement:
            self.placement.settled(perf_counter(), True)
        rec = dict(plan=job["id"], cells=self.keys, source=src, target=dst, epochs=decision, barrier_ms=self.cut_ms,
                   total_ms=ms(job["start"]), bytes=job["bytes"], players=sorted(cut_players),
                   cut_hash=digest(shadow), stale_rejected=True, recovered=crashed)
        self.frames[-1]["plan"] = job["id"]
        self.moves.append(rec)
        self.event("commit", **rec)
        if self.placement and dst == "A":
            self.keys = []

    def recover(self, dst):
        replacement = self.spawn(dst)
        replacement.wait()
        require(replacement.build == self.build, "RECOVERY_BUILD")
        tokens = {k: v for k, v in self.directory.routes().items() if owner(v) == dst}
        saved = self.directory.snapshot()
        staged = replacement.call("stage", cells={k: saved[k] for k in tokens})["states"]
        decision = self.directory.decide("restart/" + replacement.token, tokens, dst,
                                         replacement.token, self.tick, staged, restart=True)
        replacement.call("activate", keys_to_move=list(tokens))
        self.event("recovered", role=dst, pid=replacement.proc.pid, epochs=decision)

    def run(self):
        self.boot()
        args = self.args
        next_split = args.pre
        until = None
        interval = 1.0 / args.hz
        deadline = perf_counter()
        while True:
            started = perf_counter()
            control = self.advance()
            if self.placement:
                self.rebalance()
            elif args.mode == "manual":
                if control in ("split", "merge"):
                    self.begin(control == "split")
            elif args.mode == "dynamic" and not self.job:
                if self.phase == "AB" and self.cycles < args.cycles and self.tick >= next_split:
                    self.begin(True)
                elif self.phase == "ABC" and self.tick - self.ready_c >= args.hold:
                    self.begin(False)
            prior_cycles = self.cycles
            self.progress()
            if self.cycles != prior_cycles:
                next_split = self.tick + args.pre
                if self.cycles == args.cycles:
                    until = self.tick + args.pre
            self.frames[-1]["frame_ms"] = ms(started)
            if self.placement and not self.job:
                stopped = (self.folder / "stop").exists()
                if stopped or (args.scenario != "live" and self.tick >= args.ticks):
                    if self.retired:
                        self.retired.result()
                    break
            if args.mode in ("static", "baseline") and self.tick >= args.ticks:
                break
            if args.mode == "dynamic" and until is not None and self.tick >= until:
                self.retired.result()
                break
            if args.mode == "manual" and (self.folder / "stop").exists() and not self.job:
                break
            deadline = max(started, deadline) + interval
            if deadline > perf_counter():
                sleep(deadline - perf_counter())
        self.directory.close()
        self.directory = Directory(self.path)
        require(self.directory.snapshot() == self.states, "REOPEN_INCONSISTENT")
        require(self.directory.db.execute("SELECT count(*) FROM receipts").fetchone()[0] == self.tick * 2,
                "RECEIPTS_MISSING")
        ledger = hashlib.sha256()
        for row in self.directory.db.execute("SELECT id, command, result, tick FROM receipts ORDER BY id"):
            ledger.update(encode(tuple(row)).encode())
        self.receipt_digest = ledger.hexdigest()
        require(not self.fault, "FAULT_NOT_TRIGGERED")
        if self.placement:
            expected = set(self.keys) if self.phase == "ABC" else set()
            require(len(self.moves) == 2 * self.cycles + int(self.phase == "ABC"), "AUTO_TRANSFER_ORDER")
            require({k for k, t in self.directory.routes().items() if owner(t) == "C"} == expected
                    and ("C" in self.workers) == bool(expected), "AUTO_COVERAGE")
            require(not self.job and self.phase in ("AB", "ABC"), "UNFINISHED_AUTO_PLAN")
        if args.mode == "dynamic":
            require(len(self.moves) == 2 * args.cycles and self.phase == "AB"
                    and "C" not in self.workers, "INCOMPLETE_CYCLE")
            require(all("P1" in move["players"] for move in self.moves) or args.graphics,
                    "STATIONARY_PLAYER_LOST")
        for frame in self.frames:
            self.events.write(encode(frame) + "\n")
        result = deepcopy(self.states)
        for p in actors(result).values():
            del p["authority_epoch"]
        return digest(result)
