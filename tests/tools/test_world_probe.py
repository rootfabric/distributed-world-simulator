"""Local telemetry transport, server health, discovery and read-only HTTP surface."""

import json
from http.client import HTTPConnection
from http.server import ThreadingHTTPServer
from pathlib import Path
import socket
import tempfile
from threading import Thread
import unittest
from unittest.mock import patch

from RUN_DASHBOARD import Handler
from tools.live2.world_probe import LOOPBACK, Monitor, query, valid_reply


def hit(role="gateway", session="signal-1-1", tick=30):
    info = dict(id=session, name="Запад", mode="builder", started=1, port=5510)
    packet = dict(role=role, ready=True, pid=15, uptime=tick * 33)
    if role == "gateway":
        packet["world"] = dict(
            tick=tick,
            round=1,
            ship=0.0,
            heading=1,
            phase="LOAD",
            moves=0,
            objects=[],
            players=[],
            events=[],
            durations=[],
            regions={
                r: dict(players=0, bags=0, cells=0, loose=0, parts=0) for r in "ABC"
            },
        )
    else:
        packet.update(active=1, shadow=0, frozen=0, carried=4)
    return info, role, packet, 1.5


class ProbeTest(unittest.TestCase):
    def test_gateway_gap_and_recovery(self):
        m = Monitor()
        m.update([hit(), hit("A")], 0)
        delayed = m.update([hit("A")], 1.1)[0]
        self.assertEqual(delayed["servers"]["gateway"]["status"], "delayed")
        self.assertIsNotNone(delayed["world"])
        offline = m.update([hit("A")], 2.6)[0]
        self.assertIsNone(offline["world"])
        self.assertEqual(offline["servers"]["A"]["active"], 1)
        self.assertNotIn("pid", offline["servers"]["gateway"])
        online = m.update([hit(tick=120)], 3)[0]
        self.assertEqual(online["world"]["tick"], 120)
        self.assertEqual(online["history"], [30.3])
        self.assertEqual(m.update([], 34), [])

    def test_independent_worlds_and_region_loss(self):
        m = Monitor()
        m.update([hit(), hit("C"), hit(session="signal-1-2")], 0)
        worlds = m.update([hit(tick=109), hit(session="signal-1-2", tick=200)], 3)
        a, b = sorted(worlds, key=lambda w: w["id"])
        self.assertEqual(a["servers"]["C"]["status"], "offline")
        self.assertEqual(b["servers"]["C"]["status"], "unknown")
        self.assertEqual([a["world"]["tick"], b["world"]["tick"]], [109, 200])
        self.assertNotIn("active", a["servers"]["C"])

    def test_ignore_incomplete_packets(self):
        packet = hit()[2]
        self.assertTrue(valid_reply(packet, "gateway"))
        del packet["world"]["regions"]["B"]
        self.assertFalse(valid_reply(packet, "gateway"))
        worker = hit("A")[2]
        self.assertFalse(valid_reply(dict(worker, ready=False), "A"))
        self.assertFalse(valid_reply(dict(worker, active=-1), "A"))
        self.assertFalse(valid_reply(dict(worker, uptime=None), "A"))

    def test_incompatible_world_rows(self):
        packet = hit()[2]
        player = dict(
            server="A",
            x=1.0,
            z=-2,
            id="P1",
            online=True,
            bag=8,
            kits=0,
            scrap=6,
            moves=1,
            cargo="SOURCE",
        )
        world = packet["world"]
        world.update(
            players=[player],
            objects=[[1, "wall", 3.5, 2, "C", 1]],
            events=[[1, 10, "move", "P1", "A", "B", 36]],
            durations=[36],
        )
        self.assertTrue(valid_reply(packet, "gateway"))
        for key, row in [
            ("players", dict(server="A", x=1, z=0)),
            ("players", dict(player, online="true")),
            ("players", dict(player, x=float("nan"))),
            ("players", dict(player, bag=True)),
            ("objects", [1, "wall", 1, 2, "X", 0]),
            ("events", [1, 10, "move", "P1", "A", "B", "36"]),
            ("durations", -1),
        ]:
            with self.subTest(key=key, row=row):
                bad = dict(world, **{key: [row]})
                self.assertFalse(valid_reply(dict(packet, world=bad), "gateway"))

    def test_loopback_correlation_and_missing_peer(self):
        with (
            tempfile.TemporaryDirectory() as directory,
            socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as peer,
            socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as other,
        ):
            root = Path(directory)
            registry = root / "worlds"
            registry.mkdir()
            info, role, packet, _ = hit("A")
            (root / info["id"]).mkdir()
            key = "a" * 32
            (registry / (info["id"] + ".json")).write_text(
                json.dumps(dict(info, token=key))
            )
            (registry / "signal-2-1.json").write_text("{")
            for name, sock in [(role, peer), ("B", other)]:
                sock.bind((LOOPBACK, 0))
                sock.settimeout(2)
                (root / info["id"] / (name + ".port")).write_text(
                    str(sock.getsockname()[1])
                )

            def reply():
                data, dest = peer.recvfrom(1024)
                proto, token, nonce = data.decode().split()
                if proto != "DWS1" or token != key:
                    return
                good = dict(packet, nonce=nonce)
                other.sendto(json.dumps(dict(good, active=91)).encode(), dest)
                peer.sendto(b"{", dest)
                for wrong in [
                    dict(good, nonce="old"),
                    dict(good, role="B"),
                    dict(good, uptime=None),
                ]:
                    peer.sendto(json.dumps(dict(wrong, active=92)).encode(), dest)
                peer.sendto(json.dumps(good).encode(), dest)

            thread = Thread(target=reply)
            thread.start()
            worlds = Monitor().update(query(root), 1)
            thread.join()
            self.assertEqual(len(worlds), 1)
            self.assertEqual(worlds[0]["servers"]["A"]["active"], 1)
            self.assertEqual(worlds[0]["servers"]["B"]["status"], "unknown")
            self.assertNotIn(key, json.dumps(worlds))

    @patch("tools.live2.world_probe.process_sample")
    def test_load_rate_cpu_and_stale_samples(self, sample):
        def observation(tick, commands):
            info, role, packet, rtt = hit("A", tick=tick)
            packet.update(commands=commands, received=0, actors=[])
            return info, role, packet, rtt

        sample.side_effect = [
            (1, 2.0, 1048576),
            (1, 2.25, 2097152),
            (1, 3.0, 2097152),
            None,
        ]
        m = Monitor()
        first = m.update([observation(0, 0)], 0)[0]["servers"]["A"]["load"]
        self.assertIsNone(first["cpu_pct"])
        second = m.update([observation(30, 60)], 1)[0]["servers"]["A"]["load"]
        self.assertEqual(
            second, dict(cpu_pct=25.0, rss_mib=2.0, rate=60.6, cpu_history=[25.0])
        )
        self.assertNotIn("load", m.update([], 4)[0]["servers"]["A"])
        third = m.update([observation(150, 90)], 5)[0]["servers"]["A"]["load"]
        self.assertEqual(third["cpu_history"], [])
        self.assertIsNone(third["rate"])
        fourth = m.update([observation(180, 90)], 6)[0]["servers"]["A"]["load"]
        self.assertEqual(fourth["rate"], 0)
        self.assertIsNone(fourth["rss_mib"])

    def test_shadows_do_not_inflate_inventory(self):
        worker = hit("A")[2]
        actor = dict(id="P1", epoch=2, phase="active", x=0, z=1.0, bag=4)
        worker.update(
            commands=99,
            received=1,
            shadow=1,
            frozen=1,
            actors=[
                actor,
                dict(actor, id="P2", phase="shadow"),
                dict(actor, id="P3", phase="frozen"),
            ],
        )
        self.assertTrue(valid_reply(worker, "A"))
        self.assertFalse(valid_reply(dict(worker, carried=12), "A"))
        self.assertFalse(valid_reply(dict(worker, shadow=0), "A"))
        worker["actors"][1]["id"] = "P1"
        self.assertFalse(valid_reply(worker, "A"))

    def test_projection_lifecycle(self):
        packet = hit()[2]
        world = packet["world"]
        copy = dict(id="P1", source="A", target="B", epoch=1, ts=1234, bag=9)
        projections = dict(current=[copy], recent=[], links={"AB": 1})
        world["projections"] = projections
        self.assertTrue(valid_reply(packet, "gateway"))
        projections["current"] = []
        self.assertFalse(valid_reply(packet, "gateway"))
        world["moves"] = 1
        projections["recent"] = [copy]
        self.assertFalse(valid_reply(packet, "gateway"))
        copy["ms"] = 31
        self.assertTrue(valid_reply(packet, "gateway"))
        copy["target"] = "A"
        self.assertFalse(valid_reply(packet, "gateway"))

    def test_http_only_serves_assets_and_snapshot(self):
        with ThreadingHTTPServer((LOOPBACK, 0), Handler) as api:
            api.latest = b'{"sample":1,"worlds":[]}'
            thread = Thread(target=api.serve_forever)
            thread.start()
            try:
                client = HTTPConnection(LOOPBACK, api.server_port, timeout=2)
                self.addCleanup(client.close)
                for path in [
                    "/",
                    "/map.svg",
                    "/app.js",
                    "/servers.js",
                    "/style.css",
                    "/api/worlds",
                ]:
                    client.request("GET", path)
                    response = client.getresponse()
                    self.assertEqual(response.status, 200)
                    self.assertTrue(response.read())
                    self.assertEqual(response.getheader("Cache-Control"), "no-store")
                for method, path, headers, status in [
                    ("GET", "/../RUN_SIGNAL.py", {}, 404),
                    ("GET", "/api/worlds", {"Host": "external.test"}, 403),
                    ("POST", "/api/worlds", {}, 501),
                ]:
                    client.request(method, path, headers=headers)
                    self.assertEqual(client.getresponse().status, status)
            finally:
                api.shutdown()
                thread.join()
