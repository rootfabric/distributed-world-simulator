"""Fast regression cases for the M3 spatial port and crash fencing."""
from io import BytesIO
import struct
from unittest.mock import Mock
import unittest

from tools.spatial_lab.directory import Rejected
from tools.spatial_lab.earth import Earth, EAST, OUTPOST, cell_for, read_message


class EarthTests(unittest.TestCase):
    def test_sm1_wins_over_position_during_return(self):
        self.assertEqual(cell_for(dict(region="B", x=2)), EAST)
        self.assertEqual(cell_for(dict(region="A", x=2)), OUTPOST)
        self.assertEqual(cell_for(dict(region="A", x=6)), "3-1")
        self.assertEqual(cell_for(dict(region="A", x=-6)), "1-1")
        with self.assertRaises(Rejected):
            cell_for(dict(region="?", x=0))

    def test_wire_rejects_short_and_oversize_payloads(self):
        for data in (b"\x00", struct.pack(">I", 0), struct.pack(">I", 1234567), struct.pack(">I", 3)+b"{}"):
            with self.assertRaises(Rejected):
                read_message(BytesIO(data))

    def setUp(self):
        self.world = Earth.__new__(Earth)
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
