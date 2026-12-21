"""Pressure-only tests with a fake clock. No schedule or ore hints enter Placement."""
import unittest

from tools.spatial_lab.placement import Placement, Policy
from tools.spatial_lab.world import WEST, region


def sample(a, c=None, b=1000, overhead=400, hot=("1-1", "1-2", "2-1", "2-2")):
    cells = dict.fromkeys(WEST, 0)
    for key in hot:
        cells[key] = (a + (c or 0)) / len(hot)
    work = {"A": a, "B": b}
    if c is not None:
        work["C"] = c
    return dict(phase="AB" if c is None else "ABC", cells_us=cells, work_us=work,
                ack_ms=(max(work.values()) + overhead) / 1000)


class PlacementTests(unittest.TestCase):
    def setUp(self):
        self.plan = Placement(100, Policy())
        self.now = 0

    def observe(self, frames, row, available=True):
        result = []
        for _ in range(frames):
            event = self.plan.observe(self.now / 100, row, available)
            self.now += 1
            if event:
                result.append(event)
        return result

    def test_full_windows_and_connected_patch(self):
        heat = sample(9800, hot=("4-1", "5-1", "5-2", "4-2"))
        events = self.observe(501, heat)
        self.assertFalse(any(e["action"] for e in events[:-1]))
        decision = events[-1]
        self.assertEqual(decision["action"], "split")
        self.assertEqual(decision["sustained_s"], 5.0)
        self.assertEqual(len(decision["cells"]), 2)
        self.assertTrue(set(decision["cells"]) <= {"4-1", "5-1", "5-2", "4-2"})
        self.assertEqual(decision["cells"], region(",".join(decision["cells"])))

    def test_missing_observations_do_not_extend_pressure(self):
        self.observe(401, sample(9800))
        self.now += 2000
        events = self.observe(201, sample(9800))
        self.assertFalse(any(e["action"] for e in events))
        self.assertEqual(events[-1]["sustained_s"], 2.0)

    def test_outliers_do_not_accumulate_into_a_split(self):
        events = []
        for _ in range(8):
            events += self.observe(20, sample(18000))
            events += self.observe(80, sample(4000))
        self.assertFalse(any(e["action"] for e in events))

    def test_slow_gateway_b_overload_and_single_indivisible_cell(self):
        for row, reason in [(sample(9200, overhead=9200), "gateway"),
                            (sample(9300, b=9500), "no_gain"),
                            (sample(9100, hot=("2-2",)), "no_gain")]:
            self.plan.reset()
            event = self.observe(501, row)[-1]
            self.assertEqual((event["action"], event["reason"]), ("", reason))

    def test_no_capacity(self):
        result = self.observe(601, sample(9800), available=False)
        self.assertEqual(result[-1]["reason"], "capacity")
        self.assertFalse(any(r["action"] for r in result))
        self.assertEqual(self.observe(100, sample(9800))[-1]["action"], "split")

    def test_cooldown_after_split_and_after_return(self):
        self.plan.settled(0, True)
        events = self.observe(12001, sample(2000, 1000))
        self.assertTrue(any(e["reason"] == "cooldown" for e in events))
        self.assertFalse(any(e["action"] for e in events[:-1]))
        self.assertEqual(events[-1]["action"], "merge")
        self.plan.settled(120, True)
        self.assertEqual(self.observe(601, sample(11000))[-1]["reason"], "cooldown")

    def test_hot_return_cancels_low_streak_and_checks_combined_cost(self):
        events = self.observe(5901, sample(1500, 1500))
        events += self.observe(100, sample(2800, 2900))
        events += self.observe(5900, sample(1200, 1200))
        self.assertFalse(any(e["action"] for e in events))
        self.assertEqual(self.observe(100, sample(1200, 1200))[-1]["action"], "merge")

    def test_merge_would_overload_gateway(self):
        events = self.observe(6101, sample(1200, 1500, overhead=8200))
        self.assertFalse(any(e["action"] for e in events))

    def test_cancel_if_demand_reverses_during_copy(self):
        selected = ["1-1", "1-2"]
        cold = [sample(2100)] * 3
        busy = [sample(11000)] * 3
        self.assertFalse(self.plan.still_needed(True, selected, busy + cold))
        self.assertFalse(self.plan.still_needed(False, selected, cold + busy))
        self.assertFalse(self.plan.still_needed(True, ["4-1"], busy))
        self.assertTrue(self.plan.still_needed(True, selected, busy))
        self.assertTrue(self.plan.still_needed(False, selected, cold))
