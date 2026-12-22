"""Regression tests for grouped Earth district transfer and command recovery."""
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import Mock

from tools.spatial_lab.directory import Directory, Rejected, instance
from tools.spatial_lab.districts import Districts, KEYS, PAGES, commit, digest, read_pages


class DistrictTests(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        seed = self.root / "pages.json"
        self.pages = {k: {p: k + "/" + p for p in PAGES} for k in KEYS}
        seed.write_text(json.dumps(self.pages))
        self.now = 1
        self.db = Directory(self.root / "world.sqlite", clock=lambda: self.now)
        self.addCleanup(self.db.close)
        self.domain = Districts(seed)
        self.domain.bootstrap(self.db)
        self.worker = Mock(token=instance())
        self.states = {k: dict(id=k, tick=0, players={}, district=self.domain.refs[k]) for k in KEYS}
        self.db.seed(self.states, dict.fromkeys(KEYS, "A"), {"A": self.worker.token})
        self.earth = Mock(directory=self.db, workers={"A": self.worker})
        self.key, self.page = KEYS[0], PAGES[0]
        self.routes = self.db.routes()
        self.msg = dict(key=self.key, page=self.page, action="repair", index=1,
                        actor="a", operation="operation/district/r1")
        self.base = self.domain.refs[self.key][self.page]

    def test_last_cell_mismatch_rolls_back_group(self):
        wrong = self.db.snapshot()
        wrong[KEYS[-1]]["district"]["7"] = "stale"
        with self.assertRaisesRegex(Rejected, "SHADOW_MISMATCH"):
            self.db.decide("plan", self.routes, "C", instance(), 0, wrong)
        self.assertEqual(self.db.routes(), self.routes)
        self.assertFalse(self.db.has_decision("plan"))
        self.assertEqual(read_pages(self.db.db, self.db.snapshot()), self.pages)

    def test_old_lease_cannot_write_any_cell_or_receipt(self):
        epochs = self.db.decide("plan", self.routes, "C", instance(), 0, self.states)
        self.assertEqual(epochs, dict.fromkeys(KEYS, 2))
        for k in KEYS:
            with self.assertRaisesRegex(Rejected, "STALE_DISTRICT_WRITER"):
                commit(self.db, k, self.routes[k], "0", self.domain.refs[k]["0"], "new", "op", {})
        self.assertIsNone(self.db.receipt("op", {}))
        self.assertEqual(read_pages(self.db.db, self.db.snapshot()), self.pages)

    def test_expired_route_and_old_base(self):
        bad = (self.db, self.key, self.routes[self.key], self.page, "bad", "new", "op", {})
        with self.assertRaisesRegex(Rejected, "STALE_DISTRICT_PAGE"):
            commit(*bad)
        self.now = self.routes[self.key]["expires_at_ms"]
        with self.assertRaisesRegex(Rejected, "STALE_DISTRICT_WRITER"):
            commit(*bad)
        self.assertEqual(self.db.snapshot(), self.states)

    def test_corrupt_or_missing_blob_cannot_be_staged(self):
        self.db.db.execute("UPDATE district_pages SET blob='damaged' WHERE page='7'")
        with self.assertRaisesRegex(Rejected, "DISTRICT_DIGEST_MISMATCH"):
            read_pages(self.db.db, self.states)
        self.db.db.execute("DELETE FROM district_pages WHERE page='7'")
        with self.assertRaisesRegex(Rejected, "INCOMPLETE_DISTRICT"):
            read_pages(self.db.db, self.states)

    def test_committed_page_and_receipt_survive_lost_install_ack_and_cold_restart(self):
        self.worker.request.side_effect = [dict(generation=1, base=self.base, blob="updated"), ConnectionError()]
        reply = self.domain.handle(self.earth, self.msg)
        self.earth.recover.assert_called_once_with("A")
        self.assertEqual(reply["digest"], digest("updated"))
        replica = Districts(self.root / "world.sqlite")
        restored = Directory(self.root / "restored.sqlite")
        self.addCleanup(restored.close)
        pages = replica.bootstrap(restored)
        self.assertEqual(pages[self.key][self.page], "updated")
        self.assertEqual(replica.refs, self.domain.refs)
        restored.seed(self.states, dict.fromkeys(KEYS, "A"), {"A": self.worker.token})
        self.earth.directory = restored
        self.assertEqual(replica.handle(self.earth, self.msg), dict(reply, replay=True))
        for changed in (dict(page="1"), dict(actor="b"), dict(index=0), dict(key=KEYS[1])):
            self.assertEqual(replica.handle(self.earth, dict(self.msg, **changed)),
                             {"reject": "COMMAND_REPLAY_CONFLICT"})
        self.assertEqual(self.worker.request.call_count, 2)

    def test_forged_reply_rejected_without_committing(self):
        self.worker.request.return_value = dict(generation=0, base=self.base, blob="new")
        with self.assertRaisesRegex(Rejected, "STALE_DISTRICT_REPLY"):
            self.domain.handle(self.earth, self.msg)
        self.assertEqual(self.db.snapshot(), self.states)

    def test_invalid_address_does_not_reach_worker(self):
        for bad in (dict(key="0-1"), dict(page="8"), dict(index=10), dict(index=True), dict(actor="guest"),
                    dict(action="install"), dict(operation="operation/not-a-district")):
            self.assertEqual(self.domain.handle(self.earth, dict(self.msg, **bad)),
                             {"reject": "INVALID_DISTRICT_COMMAND"})
        self.worker.request.assert_not_called()
