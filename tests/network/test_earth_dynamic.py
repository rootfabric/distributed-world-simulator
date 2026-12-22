"""Fast regression cases for the M3 spatial port and crash fencing."""
from io import BytesIO
import struct
from collections import Counter
from unittest.mock import Mock
import unittest

from tools.spatial_lab.directory import Rejected
from tools.spatial_lab.outpost import Outpost
from tools.spatial_lab.earth import Earth, EAST, OUTPOST, Worker, cell_for, read_message


class EarthTests(unittest.TestCase):
    def test_sm1_wins_over_position_during_return(self):
        self.assertEqual(cell_for(dict(region="B", x=2)), EAST)
        self.assertEqual(cell_for(dict(region="A", x=2)), OUTPOST)
        self.assertEqual(cell_for(dict(region="A", x=6)), "3-1")
        self.assertEqual(cell_for(dict(region="A", x=-6)), "1-1")
        with self.assertRaises(Rejected):
            cell_for(dict(region="?", x=0))

    def test_wire_rejects_short_and_oversize_payloads(self):
        for data in (b"\x00", struct.pack(">I", 0), struct.pack(">I", 16_777_217), struct.pack(">I", 3)+b"{}"):
            with self.assertRaises(Rejected):
                read_message(BytesIO(data))

    def setUp(self):
        self.world = Earth.__new__(Earth)
        self.world.districts = None
        self.world.outpost = Outpost()
        self.world.directory = Mock()
        self.route = dict(server_instance_id="live", authority_id="authority/c",
                          lease_generation=3, expires_at_ms=10**14)
        self.world.directory.routes.return_value = {OUTPOST: self.route}
        self.worker = Mock(token="live")
        self.world.workers = {"C": self.worker}
        self.world.moves = {}
        self.world.latest_tick = {}
        self.command = dict(player="a", seq=75, tick=183, input="packed", region="A", x=2)
        self.reply = dict(player="a", seq=75, tick=183, result="encoded", generation=3)

    def test_invalid_worker_replies_never_reach_m3(self):
        for field, value in (("player", "b"), ("seq", 74), ("tick", 182), ("generation", 2)):
            self.worker.request.return_value = dict(self.reply, **{field: value})
            with self.assertRaisesRegex(Rejected, "STALE_MOVEMENT_REPLY"):
                self.world.move(self.command)
        self.assertFalse(self.world.moves)

    def test_new_owner_fences_in_flight_reply(self):
        self.world.directory.routes.side_effect = [{OUTPOST: self.route},
                                                   {OUTPOST: dict(self.route, lease_generation=4)}]
        self.worker.request.return_value = self.reply
        with self.assertRaisesRegex(Rejected, "STALE_MOVEMENT_REPLY"):
            self.world.move(self.command)

    def test_expired_lease_and_wrong_instance_block_before_dispatch(self):
        for route in (dict(self.route, expires_at_ms=1), dict(self.route, server_instance_id="retired")):
            self.world.directory.routes.return_value = {OUTPOST: route}
            with self.assertRaisesRegex(Rejected, "MOVEMENT_FENCED"):
                self.world.move(self.command)
        self.worker.request.assert_not_called()

    def test_repeated_tick_does_not_execute_twice(self):
        self.world.latest_tick["a"] = self.command["tick"]
        with self.assertRaisesRegex(Rejected, "STALE_MOVEMENT_TICK"):
            self.world.move(self.command)
        self.worker.request.assert_not_called()

    def test_interrupted_reply_after_header_retries_once_on_new_instance(self):
        old = Worker.__new__(Worker)
        old.role, old.token, old.log = "C", "live", "test.log"
        old.send = Mock()
        old.read = BytesIO(struct.pack(">I", 1024) + b'{"result":"partial')
        self.world.workers["C"] = old
        self.world.moves = Counter()
        self.world.last_route = {}
        self.world.event = Mock()
        replacement = Mock(token="new")
        replacement.request.return_value = dict(self.reply, generation=4)
        def restart(role):
            self.world.workers[role] = replacement
            self.world.directory.routes.return_value = {
                OUTPOST: dict(self.route, server_instance_id="new", lease_generation=4)}
        self.world.recover = Mock(side_effect=restart)
        self.assertEqual(self.world.move(self.command), {"result": "encoded"})
        self.world.recover.assert_called_once_with("C")
        self.assertEqual(self.world.moves, {"a/C": 1})
        for field in ("input", "tick", "seq", "player"):
            self.assertEqual(old.send.call_args.kwargs[field], replacement.request.call_args.kwargs[field])

    def test_wrong_payload_of_full_length_is_not_a_transport_retry(self):
        worker = Worker.__new__(Worker)
        worker.read = BytesIO(struct.pack(">I", 3) + b'bad')
        with self.assertRaises(ValueError):
            worker.receive()

    def test_pending_projection_is_hidden_until_sqlite_commit(self):
        world = self.world
        world.tick, world.last_frame = 9, 54
        world.history, world.view = [], {"items": "old", "construction": "foundation"}
        world.load_on_presence, world.demand = False, Mock()
        world.scheduled_steps = 1
        world.demand.is_set.return_value = False
        world.counts = {OUTPOST: 1}
        new_view = {"items": "new", "construction": "walls"}
        frame = dict(tick=60, actors={}, view=new_view)
        self.worker.receive.side_effect = ConnectionError("interrupted frame")
        observed = []
        def recover(role):
            observed.append(world.view.copy())
            self.worker.request.return_value = dict(
                generations={OUTPOST: 3}, us={OUTPOST: 1},
                cells={OUTPOST: dict(players={}, view=new_view, bodies="A"*12)})
        world.recover = recover
        world.directory.advance.side_effect = Rejected("DB_FAILURE")
        with self.assertRaisesRegex(Rejected, "DB_FAILURE"):
            world.frame(frame)
        self.assertEqual(observed, [{"items": "old", "construction": "foundation"}])
        self.assertEqual(world.view, observed[0])
        self.assertEqual(world.tick, 9)
