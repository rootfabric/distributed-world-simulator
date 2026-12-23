"""Fast offline checks. RUN_SPATIAL_LAB.py --mode dynamic --compare exercises native processes."""
from concurrent.futures import ThreadPoolExecutor
from copy import deepcopy
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Barrier
import sys
import unittest

from RUN_SPATIAL_LAB import engine_path, parse
from tools.spatial_lab.directory import Directory, LEASE_MS, Rejected, instance
from tools.spatial_lab.world import initial, region, views


class EnginePathTests(unittest.TestCase):
    def test_wrapper_selects_matching_direct_engine(self):
        with TemporaryDirectory() as root:
            engine = Path(root) / "godot.windows.editor.double.x86_64.exe"
            wrapper = engine.with_suffix(".console.exe")
            wrapper.touch()
            with self.assertRaises(FileNotFoundError):
                engine_path(str(wrapper))
            engine.touch()
            self.assertEqual(engine_path(str(wrapper)), str(engine))
            self.assertEqual(engine_path(str(engine)), str(engine))

    def test_linux_engine_is_unchanged(self):
        binary = "/opt/godot.linuxbsd.editor.double.x86_64"
        self.assertEqual(engine_path(binary), binary)


class LaunchModeTests(unittest.TestCase):
    def test_no_implicit_third_server(self):
        for flags in ([], ["--graphics"], ["--scenario", "wave", "--fast"]):
            with self.subTest(flags=flags):
                args = parse(["--godot", sys.executable, *flags])
                self.assertEqual((args.mode, args.max_servers), ("baseline", 2))

    def test_explicit_third_server_modes(self):
        for mode in ("auto", "dynamic", "static", "manual"):
            with self.subTest(mode=mode):
                args = parse(["--godot", sys.executable, "--graphics", "--mode", mode])
                self.assertEqual((args.mode, args.max_servers), (mode, 3))

    def test_explicit_auto_can_still_be_capacity_limited(self):
        args = parse(["--godot", sys.executable, "--mode", "auto", "--max-servers", "2"])
        self.assertEqual(args.max_servers, 2)


class DirectoryTests(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.file = Path(tmp.name) / "catalog.sqlite"
        self.clock = 100
        self.directory = Directory(self.file, lambda: self.clock)
        self.addCleanup(lambda: self.directory.close())
        self.a = instance()
        self.c = instance()
        self.keys = ["2-1", "2-2"]
        self.state = {k: dict(id=k, tick=0, players={}, walls=3) for k in self.keys}
        self.state["2-1"]["players"]["P1"] = {"authority_epoch": 7, "box": "box/1"}
        self.directory.seed(self.state, dict.fromkeys(self.keys, "A"), {"A": self.a})
        self.tokens = self.directory.routes()

    def move(self):
        return self.directory.decide("split", self.tokens, "C", self.c, 0, self.state)

    def tick(self, tokens, tick, operations=()):
        self.directory.advance(tick, {k: (tokens[k], dict(v, tick=tick)) for k, v in
                                      self.directory.snapshot().items()}, operations)

    def test_rollback_when_last_cell_diverges(self):
        damaged = deepcopy(self.state)
        damaged["2-2"]["walls"] = 4
        with self.assertRaisesRegex(Rejected, "SHADOW_MISMATCH"):
            self.directory.decide("split", self.tokens, "C", self.c, 0, damaged)
        self.assertEqual(self.tokens, self.directory.routes())
        self.assertEqual(self.state, self.directory.snapshot())
        self.assertFalse(self.directory.has_decision("split"))

    def test_ack_loss_and_replay_conflict(self):
        epochs = self.move()
        self.directory.close()
        self.directory = Directory(self.file, lambda: self.clock)
        self.assertEqual(self.move(), epochs)
        self.assertEqual(self.directory.snapshot()["2-1"]["players"]["P1"]["authority_epoch"], 8)
        self.state["2-1"]["walls"] = 0
        with self.assertRaisesRegex(Rejected, "PLAN_REPLAY_CONFLICT"):
            self.move()

    def test_stale_writer_after_return_to_same_process(self):
        outer = {"2-1": self.tokens["2-1"]}
        self.directory.decide("out", outer, "C", self.c, 0, {"2-1": self.state["2-1"]})
        middle = self.directory.routes()
        self.directory.decide("in", {"2-1": middle["2-1"]}, "A", self.a, 0,
                              {"2-1": self.directory.snapshot()["2-1"]})
        for stale in (self.tokens, middle):
            with self.assertRaisesRegex(Rejected, "STALE_WRITER"):
                self.tick(stale, 1)
        self.tick(self.directory.routes(), 1)

    def test_lease_and_restart_fence(self):
        self.clock += LEASE_MS
        with self.assertRaisesRegex(Rejected, "STALE_WRITER"):
            self.tick(self.tokens, 1)
        with self.assertRaisesRegex(Rejected, "EXPIRED_LEASE"):
            self.move()
        fresh = instance()
        self.directory.decide("restart", self.tokens, "A", fresh, 0, self.state, restart=True)
        with self.assertRaisesRegex(Rejected, "RETIRED_INSTANCE"):
            self.directory.decide("reuse", self.directory.routes(), "A", self.a, 0,
                                  self.directory.snapshot(), restart=True)
        with self.assertRaisesRegex(Rejected, "STALE_WRITER"):
            self.tick(self.tokens, 1)
        self.tick(self.directory.routes(), 1)

    def test_clock_regression(self):
        self.clock -= 1
        with self.assertRaisesRegex(Rejected, "CLOCK_REGRESSION"):
            self.move()

    def test_atomic_input_receipt(self):
        command = ("P1/1", {"action": "dig"}, "APPLIED")
        self.tick(self.tokens, 1, [command])
        self.assertEqual("APPLIED", self.directory.receipt(*command[:2]))
        with self.assertRaisesRegex(Rejected, "COMMAND_REPLAY_CONFLICT"):
            self.directory.receipt("P1/1", {"action": "build"})
        with self.assertRaisesRegex(Rejected, "DUPLICATE_COMMAND"):
            self.tick(self.directory.routes(), 2, [command])
        self.assertEqual(self.directory.snapshot()["2-1"]["tick"], 1)

    def test_simultaneous_claims(self):
        barrier = Barrier(2)

        def claim(role):
            db = Directory(self.file, lambda: self.clock)
            try:
                barrier.wait(timeout=5)
                db.decide(role, self.tokens, role, instance(), 0, self.state)
                return "COMMIT"
            except Rejected as exc:
                return str(exc)
            finally:
                db.close()

        with ThreadPoolExecutor(2) as pool:
            self.assertCountEqual(list(pool.map(claim, ("B", "C"))), ["COMMIT", "STALE_PLAN"])
        self.assertEqual(1, len({r["authority_id"] for r in self.directory.routes().values()}))

    def test_invalid_coverage(self):
        for bad in ("", "2-2,3-3", "3-4", "6-0", "3-2,6-3"):
            with self.assertRaises(Rejected):
                region(bad)
        self.assertEqual(len(region("2-1,2-2,3-2")), 3)

    def test_observer_range_and_privacy(self):
        owners, specs, home = initial(self.keys, 100, False)
        states = {k: dict(players=v["players"], walls=0, boxes=[]) for k, v in specs.items()}
        routes = {k: {"authority_id": "authority/" + v.lower(), "lease_generation": 1}
                  for k, v in owners.items()}
        frames, ghosts = views(states, routes, {}, self.keys, home, "AB", 100, 10)
        self.assertEqual(list(frames["P1"]["players"]), ["P1"])
        self.assertFalse(ghosts["A"])
        _, ghosts = views(states, routes, {}, self.keys, home, "AB", 100, 600)
        self.assertTrue(ghosts["A"]["P2"]["carry"])
        self.assertFalse({"ore", "kits", "box", "timer"} & ghosts["A"]["P2"].keys())
