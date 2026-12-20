"""Collect snapshots from the gateway and each region on separate loopback sockets."""

from collections import deque
import json
import math
from pathlib import Path
import re
import secrets
import socket
import time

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


def valid_reply(packet, role):
    if packet.get("role") != role or packet.get("ready") is not True:
        return False
    if not counters(packet, ("pid", "uptime")):
        return False
    if role != "gateway":
        return counters(packet, ("active", "shadow", "frozen", "carried"))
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
                json.dumps(packet, allow_nan=False)
                del pending[addr, packet["nonce"]]
                hits.append((info, role, packet, round(1000 * (elapsed - sent), 1)))
            except TimeoutError:
                break
            except (OSError, KeyError, TypeError, ValueError, RecursionError):
                continue
    return hits


class Monitor:
    def __init__(self):
        self.sessions = {}

    def update(self, hits, now):
        for info, role, packet, rtt in hits:
            session = self.sessions.setdefault(
                info["id"], dict(info=info, servers={}, history=deque(maxlen=120))
            )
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
                    entry.update(rtt=rtt, pid=packet["pid"], uptime=packet["uptime"])
                    if role == "gateway":
                        summary["world"] = packet["world"]
                    else:
                        entry.update(
                            {
                                k: packet[k]
                                for k in ("active", "shadow", "frozen", "carried")
                            }
                        )
                summary["servers"][role] = entry
            worlds.append(summary)
        return sorted(
            worlds,
            key=lambda w: (w["world"] is None, w["mode"] == "test", -w["started"]),
        )
