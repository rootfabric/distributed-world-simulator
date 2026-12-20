"""Collect snapshots from the gateway and each region on separate loopback sockets."""

from collections import deque
import json
import math
from pathlib import Path
import re
import secrets
import socket
import time

try:
    import psutil
except ImportError:
    psutil = None

ROLES = ("gateway", "A", "B", "C")
LOOPBACK = "127.0.0.1"
STALE = 2.5
RETENTION = 30
LABELS = {
    "tour": "Переправа",
    "builder": "Стройка",
    "relay": "Мастерская",
    "test": "Тестовый мир",
}


def discover(root: Path):
    for path in (root / "worlds").glob("signal-*.json"):
        if not re.fullmatch(r"signal-\d+-\d+", path.stem):
            continue
        try:
            raw = json.loads(path.read_text(encoding="utf8"))
            mode = raw["mode"]
            name = str(raw["name"])[:48].strip() or LABELS[mode]
            token = raw["token"]
            if mode not in LABELS or not re.fullmatch("[0-9a-f]{32}", token):
                continue
            info = dict(
                id=path.stem,
                name=name,
                mode=mode,
                port=int(raw["port"]),
                started=int(raw["started"]),
            )
        except (OSError, ValueError, TypeError, KeyError):
            continue
        ports = {}
        for role in ROLES:
            try:
                port = int((root / path.stem / f"{role}.port").read_text())
                if 1024 <= port <= 65535:
                    ports[role] = port
            except (OSError, ValueError):
                continue
        yield info, token, ports


def count(value):
    return type(value) is int and 0 <= value < 2**53


def coordinate(value):
    if type(value) is int:
        return count(abs(value))
    return type(value) is float and math.isfinite(value)


def counters(record, keys):
    return isinstance(record, dict) and all(count(record.get(k)) for k in keys)


def valid_player(p):
    return (
        counters(p, ("bag", "moves", "kits", "scrap"))
        and isinstance(p.get("id"), str)
        and bool(p["id"])
        and isinstance(p.get("online"), bool)
        and isinstance(p.get("cargo"), str)
        and p.get("server") in ROLES[1:]
        and coordinate(p.get("x"))
        and coordinate(p.get("z"))
    )


def valid_object(row):
    return (
        isinstance(row, list)
        and len(row) == 6
        and count(row[0])
        and isinstance(row[1], str)
        and coordinate(row[2])
        and coordinate(row[3])
        and row[4] in ROLES[1:]
        and count(row[5])
    )


def valid_event(row):
    return (
        isinstance(row, list)
        and len(row) == 7
        and count(row[0])
        and count(row[1])
        and all(isinstance(field, str) for field in row[2:6])
        and count(row[6])
    )


def valid_region(packet):
    phases = ("active", "shadow", "frozen")
    if not counters(packet, (*phases, "carried")):
        return False
    if "actors" not in packet:
        return True  # An existing R7 process supplies aggregate counts only.
    actors = packet["actors"]
    if not isinstance(actors, list) or not counters(packet, ("received", "commands")):
        return False
    seen = set()
    totals = dict.fromkeys(phases, 0)
    carried = 0
    for actor in actors:
        if not (
            counters(actor, ("epoch", "bag"))
            and isinstance(actor.get("id"), str)
            and actor["id"]
            and actor["id"] not in seen
            and actor.get("phase") in phases
            and coordinate(actor.get("x"))
            and coordinate(actor.get("z"))
        ):
            return False
        seen.add(actor["id"])
        totals[actor["phase"]] += 1
        if actor["phase"] == "active":
            carried += actor["bag"]
    return carried == packet["carried"] and all(packet[k] == totals[k] for k in phases)


def valid_projections(world):
    if "projections" not in world:
        return True
    view = world["projections"]
    if not isinstance(view, dict) or not isinstance(view.get("links"), dict):
        return False
    links = view["links"]
    if any(
        len(key) != 2
        or key[0] == key[1]
        or key[0] not in ROLES[1:]
        or key[1] not in ROLES[1:]
        or not count(value)
        for key, value in links.items()
    ):
        return False
    for key in ("current", "recent"):
        if not isinstance(view.get(key), list):
            return False
        for row in view[key]:
            if not (
                counters(row, ("epoch", "bag", "ts"))
                and isinstance(row.get("id"), str)
                and row["id"]
                and row.get("source") in ROLES[1:]
                and row.get("target") in ROLES[1:]
                and links.get(row["source"] + row["target"], 0) > 0
                and (key == "current" or count(row.get("ms")))
            ):
                return False
    return sum(links.values()) == world["moves"] + len(view["current"])


def valid_depot(world, data):
    if (set(data) != {"profile", "generation", "parts", "status"}
            or data["status"] != "ready" or data["generation"] != world.get("tick")
            or not isinstance(data["parts"], list)):
        return False
    floors = {o[0] for o in world["objects"] if o[1] == "floor"}
    counts = {"id", "units", "supports", "damage", "breaks", "repairs", "revision"}
    masses = {"dead_kg", "stored_kg", "people_kg", "loose_kg"}
    numbers = masses | {"load_n", "ground_n", "limit_n", "link_n", "settlement_m"}
    for row in data["parts"]:
        if (not isinstance(row, dict) or set(row) != counts | numbers | {"container", "state"}
                or not all(count(row[k]) for k in counts)
                or not all(coordinate(row[k]) and 0 <= row[k] <= 1e7 for k in numbers)
                or row["id"] not in floors or row["container"] not in ("box", "barrel")
                or row["damage"] > 30 or row["supports"] not in (2, 4)):
            return False
        floors.remove(row["id"])
        box = row["container"] == "box"
        units = row["units"]
        if (units > (80 if box else 200) or (not box and units % 10)
                or row["stored_kg"] != units * (2 if box else 1)
                or row["dead_kg"] != row["supports"] * 2):
            return False
        demand = sum(row[k] for k in masses) * 9.81
        broken = row["damage"] == 30
        load = 0 if broken else demand
        limit = 850 * row["supports"]
        state = ("broken" if broken else "overload" if demand > limit else
                 "damaged" if row["damage"] else "warning" if demand >= 0.85 * limit else "ok")
        if (row["state"] != state or row["limit_n"] != limit
                or abs(row["load_n"] - load) > 1e-5 or abs(row["ground_n"] - demand) > 1e-5
                or abs(row["link_n"] * row["supports"] - load) > 1e-5
                or (row["settlement_m"] == 0) != broken):
            return False
    return not floors


def valid_fabric(world):
    """Check the optional observation against the same cut of the placement registry."""
    data = world.get("fabric")
    if not isinstance(data, dict):
        return False
    if data.get("status") == "off":
        return set(data) == {"status"}
    if not count(data.get("generation")):
        return False
    if data.get("profile") == "depot-v1":
        return valid_depot(world, data)
    if data.get("status") == "pending":
        return set(data) == {"status", "generation"}
    if data.get("status") == "error":
        return (set(data) == {"status", "reason", "generation"}
                and isinstance(data["reason"], str)
                and bool(re.fullmatch(r"[A-Z0-9_]{1,80}", data["reason"])))
    if (data.get("status") != "ready" or data.get("profile") != "steel-frame-1pct-v1"
            or set(data) != {"status", "profile", "generation", "mass_kg", "reaction_n", "parts"}
            or not isinstance(data["parts"], list) or len(data["parts"]) > 128
            or not coordinate(data["mass_kg"]) or not coordinate(data["reaction_n"])):
        return False
    kinds = {"wall", "window", "door", "floor", "roof"}
    objects = {o[0]: o[1] for o in world["objects"] if o[1] in kinds}
    rows = {}
    for row in data["parts"]:
        if (not isinstance(row, dict)
                or set(row) != {"id", "kg", "links", "load_n", "settlement_m"}
                or not count(row["id"]) or row["id"] not in objects or row["id"] in rows
                or not all(coordinate(row[k]) and row[k] > 0 for k in ("kg", "load_n"))
                or not coordinate(row["settlement_m"]) or row["settlement_m"] < 0
                or not isinstance(row["links"], list) or len(row["links"]) > 4
                or not all(map(count, row["links"])) or len(set(row["links"])) != len(row["links"])):
            return False
        rows[row["id"]] = row
    if rows.keys() != objects.keys():
        return False
    for key, row in rows.items():
        roof = objects[key] == "roof"
        if (roof and not row["links"]) or (objects[key] == "floor" and row["links"]):
            return False
        weight = row["kg"] * 9.81
        if (roof and (row["settlement_m"] <= 0 or abs(row["load_n"] - weight) > 1e-5)
                or not roof and row["settlement_m"] != 0
                or not row["links"] and abs(row["load_n"] - weight) > 1e-5
                or not roof and row["links"] and row["load_n"] <= weight):
            return False
        for other in row["links"]:
            if (other not in rows or key not in rows[other]["links"]
                    or (objects[other] == "roof") == roof):
                return False
    mass = sum(r["kg"] for r in rows.values())
    reaction = sum(r["load_n"] for k, r in rows.items() if objects[k] != "roof")
    return (abs(mass - data["mass_kg"]) < 1e-5 and abs(reaction - data["reaction_n"]) < 1e-5
            and abs(reaction - mass * 9.81) < 1e-5)


def valid_reply(packet, role):
    if packet.get("role") != role or packet.get("ready") is not True:
        return False
    if not counters(packet, ("pid", "uptime")):
        return False
    if role != "gateway":
        return valid_region(packet)
    world = packet.get("world")
    return (
        counters(world, ("tick", "moves", "round"))
        and coordinate(world.get("ship"))
        and isinstance(world.get("phase"), str)
        and world.get("heading") in (-1, 1)
        and isinstance(world.get("regions"), dict)
        and all(
            counters(
                world["regions"].get(k), ("players", "bags", "loose", "cells", "parts")
            )
            for k in ROLES[1:]
        )
        and all(
            isinstance(world.get(k), list)
            for k in ("objects", "players", "events", "durations")
        )
        and all(map(valid_player, world["players"]))
        and all(map(valid_object, world["objects"]))
        and all(map(valid_event, world["events"]))
        and all(map(count, world["durations"]))
        and valid_projections(world)
    )


def query(root: Path, timeout=0.22):
    """Send a batch, then respect one timeout across all missing servers."""
    pending = {}
    hits = []
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.bind((LOOPBACK, 0))
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 1024 * 1024)
        for info, token, ports in discover(root):
            for role, port in ports.items():
                nonce = secrets.token_hex(8)
                addr = (LOOPBACK, port)
                try:
                    sock.sendto(f"DWS1 {token} {nonce}".encode(), addr)
                except OSError:
                    continue
                pending[addr, nonce] = info, role, time.perf_counter()
        deadline = time.perf_counter() + timeout
        while pending:
            left = deadline - time.perf_counter()
            if left <= 0:
                break
            sock.settimeout(left)
            try:
                data, addr = sock.recvfrom(65535)
                elapsed = time.perf_counter()
                packet = json.loads(data)
                if not isinstance(packet, dict):
                    continue
                info, role, sent = pending[addr, packet["nonce"]]
                if not valid_reply(packet, role):
                    continue
                if role == "gateway" and "fabric" in packet["world"] and not valid_fabric(packet["world"]):
                    # A broken optional observer must not take the live server monitor down.
                    packet["world"]["fabric"] = {"status": "error", "reason": "INVALID_SAMPLE"}
                json.dumps(packet, allow_nan=False)
                del pending[addr, packet["nonce"]]
                hits.append((info, role, packet, round(1000 * (elapsed - sent), 1)))
            except TimeoutError:
                break
            except (OSError, KeyError, TypeError, ValueError, RecursionError):
                continue
    return hits


def process_sample(pid):
    # Only read the local Godot process. Never expose paths or command lines.
    if psutil is None:
        return None
    try:
        proc = psutil.Process(pid)
        with proc.oneshot():
            if not proc.name().lower().startswith("godot"):
                return None
            t = proc.cpu_times()
            return (proc.create_time(), t.user + t.system, proc.memory_info().rss)
    except (OSError, psutil.Error, ValueError, OverflowError):
        return None


class Load:
    def __init__(self):
        self.last = None
        self.history = deque(maxlen=60)
        self.values = {}

    def observe(self, packet, now):
        # Game counters use process uptime. CPU uses elapsed wall time between
        # process reads and reports 100% for one fully occupied logical core.
        counter = (
            packet["world"]["tick"]
            if packet["role"] == "gateway"
            else packet.get("commands")
        )
        sample = process_sample(packet["pid"])
        rate = cpu = memory = None
        if sample:
            started, used, rss = sample
            memory = round(rss / (1024 * 1024), 1)
        if self.last:
            pid, uptime, before, stamp, old = self.last
            if (
                pid != packet["pid"]
                or packet["uptime"] < uptime
                or now - stamp >= STALE
                or (sample and old and old[0] != started)
            ):
                self.history.clear()
            else:
                dt = packet["uptime"] - uptime
                if (
                    dt > 0
                    and before is not None
                    and counter is not None
                    and counter >= before
                ):
                    rate = round((counter - before) * 1000 / dt, 1)
                if sample and old and now > stamp and used >= old[1]:
                    cpu = round((used - old[1]) * 100 / (now - stamp), 1)
                    self.history.append(cpu)
        self.last = packet["pid"], packet["uptime"], counter, now, sample
        self.values = dict(
            cpu_pct=cpu, rss_mib=memory, rate=rate, cpu_history=list(self.history)
        )


class Monitor:
    def __init__(self):
        self.sessions = {}

    def update(self, hits, now):
        for info, role, packet, rtt in hits:
            session = self.sessions.setdefault(
                info["id"],
                dict(info=info, servers={}, history=deque(maxlen=120), loads={}),
            )
            if role not in session["loads"]:
                session["loads"][role] = Load()
            session["loads"][role].observe(packet, now)
            if role == "gateway":
                prior = session["servers"].get(role)
                if prior:
                    dt = (packet["uptime"] - prior[1]["uptime"]) / 1000
                    if dt > 0:
                        speed = (
                            packet["world"]["tick"] - prior[1]["world"]["tick"]
                        ) / dt
                        session["history"].append(round(speed, 1))
            session["servers"][role] = now, packet, rtt
        worlds = []
        for identity, session in list(self.sessions.items()):
            last = max(t for t, _, _ in session["servers"].values())
            if now - last > RETENTION:
                del self.sessions[identity]
                continue
            summary = dict(
                session["info"],
                servers={},
                world=None,
                history=list(session["history"]),
            )
            for role in ROLES:
                latest = session["servers"].get(role)
                if not latest:
                    summary["servers"][role] = {"status": "unknown"}
                    continue
                seen, packet, rtt = latest
                age = now - seen
                status = (
                    "online" if age < 1 else "delayed" if age < STALE else "offline"
                )
                entry = dict(status=status, age=round(age, 1))
                if status != "offline":
                    entry.update(
                        rtt=rtt,
                        pid=packet["pid"],
                        uptime=packet["uptime"],
                        load=session["loads"][role].values,
                    )
                    if role == "gateway":
                        summary["world"] = packet["world"]
                    else:
                        entry.update(
                            {
                                k: packet[k]
                                for k in (
                                    "active",
                                    "shadow",
                                    "frozen",
                                    "carried",
                                    "actors",
                                    "commands",
                                    "received",
                                    "visibility",
                                )
                                if k in packet
                            }
                        )
                summary["servers"][role] = entry
            worlds.append(summary)
        return sorted(
            worlds,
            key=lambda w: (w["world"] is None, w["mode"] == "test", -w["started"]),
        )
