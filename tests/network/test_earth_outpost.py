"""Negative tests for the aggregate carried by the outpost lease."""
import unittest
from unittest.mock import Mock

from tools.spatial_lab.earth import Worker
from tools.spatial_lab.directory import Directory, Rejected, instance
from tools.spatial_lab.outpost import OUTPOST, Outpost, digest, identity, install, load_cut


class OutpostTests(unittest.TestCase):
    def setUp(self):
        self.now = 100
        self.db = Directory(":memory:", clock=lambda: self.now)
        self.addCleanup(self.db.close)
        self.token = instance()
        self.db.seed({OUTPOST: dict(id=OUTPOST, players={}, tick=0)}, {OUTPOST: "A"}, {"A": self.token})
        self.fence = identity(self.route())
        self.ref = install(self.db, self.fence, "", "foundation")

    def route(self):
        return self.db.routes()[OUTPOST]

    def test_old_owner_cannot_overwrite_after_cut(self):
        old = self.db.routes()
        self.db.decide("split", old, "C", instance(), 0, self.db.snapshot())
        with self.assertRaisesRegex(Rejected, "STALE_OUTPOST_WRITER"):
            install(self.db, self.fence, self.ref, "late-build")
        self.assertEqual(load_cut(self.db, self.ref), "foundation")
        self.assertEqual(self.db.snapshot()[OUTPOST]["domain"], self.ref)

    def test_shadow_without_graph_cannot_acquire_lease(self):
        bad = self.db.snapshot()
        del bad[OUTPOST]["domain"]
        with self.assertRaisesRegex(Rejected, "SHADOW_MISMATCH"):
            self.db.decide("split", self.db.routes(), "C", instance(), 0, bad)
        self.assertFalse(self.db.has_decision("split"))
        self.assertEqual(identity(self.route()), self.fence)

    def test_wrong_base_or_expired_lease_is_rejected(self):
        with self.assertRaisesRegex(Rejected, "STALE_OUTPOST_BASE"):
            install(self.db, self.fence, "", "unexpected")
        self.now = self.route()["expires_at_ms"]
        with self.assertRaisesRegex(Rejected, "STALE_OUTPOST_WRITER"):
            install(self.db, self.fence, self.ref, "late-build")
        self.assertEqual(load_cut(self.db, self.ref), "foundation")

    def test_corrupt_payload_is_not_recovered(self):
        self.db.db.execute("UPDATE outpost SET blob='corrupt'")
        with self.assertRaisesRegex(Rejected, "CORRUPT_OUTPOST"):
            load_cut(self.db, self.ref)

    def test_worker_proposal_waits_for_exact_m6_receipt_across_tick(self):
        domain = Outpost()
        domain.ref = self.ref
        worker = Mock(token=self.token)
        earth = Mock(directory=self.db, workers={"A": worker})
        command = dict(base=self.ref, operation="op1", kind="build", actor="a")
        worker.request.return_value = dict(command, generation=1, proposal="walls", success=True)
        domain.handle(earth, dict(command, op="outpost_execute", command="encoded"))
        self.assertEqual(load_cut(self.db, self.ref), "foundation")
        self.db.advance(1, {OUTPOST: (self.route(), dict(self.db.snapshot()[OUTPOST], tick=1))}, [])
        with self.assertRaisesRegex(Rejected, "OUTPOST_IN_FLIGHT"):
            domain.handle(earth, dict(op="outpost_bind", base=self.ref, blob="stale"))
        commit = dict(op="outpost_commit", operation="op1", base=self.ref, digest=digest("walls"))
        for bad in (dict(operation="op2"), dict(digest="wrong")):
            with self.assertRaisesRegex(Rejected, "OUTPOST_OPERATION"):
                domain.handle(earth, dict(commit, **bad))
        worker.request.return_value = {"digest": commit["digest"]}
        domain.handle(earth, commit)
        self.assertNotIn("blob", worker.request.call_args.kwargs)
        self.assertEqual(worker.request.call_args.kwargs["digest"], digest("walls"))
        self.assertEqual(load_cut(self.db, domain.ref), "walls")
        self.assertEqual(self.db.snapshot()[OUTPOST]["tick"], 1)
        with self.assertRaisesRegex(Rejected, "OUTPOST_BASE"):
            domain.handle(earth, commit)

    def test_worker_loss_before_m6_completion_requires_identical_proposal(self):
        domain = Outpost()
        domain.ref = self.ref
        worker = Mock(token=self.token)
        earth = Mock(directory=self.db, workers={"A": worker})
        command = dict(base=self.ref, operation="op", kind="item", actor="a")
        worker.request.return_value = dict(command, generation=1, proposal="crate", success=True)
        domain.handle(earth, dict(command, op="outpost_execute", command="encoded"))
        worker.token = instance()
        self.db.decide("restart", self.db.routes(), "A", worker.token, 0, self.db.snapshot(), restart=True)
        worker.request.return_value = dict(command, generation=2, proposal="different", success=True)
        with self.assertRaisesRegex(Rejected, "OUTPOST_REEXECUTION"):
            domain.revalidate(earth, self.token)
        self.assertEqual(load_cut(self.db, domain.ref), "foundation")

    def test_preview_is_read_only_and_bound_to_exact_bytes(self):
        worker = Worker.__new__(Worker)
        worker.request = Mock(side_effect=[
            {"ready": False}, {"ready": True, "digest": self.ref},
            {"ready": True, "digest": self.ref}])
        before = self.route()
        self.assertFalse(worker.prepare_outpost(self.db, self.ref))
        self.assertEqual(worker.request.call_args.kwargs["blob"], "foundation")
        self.assertTrue(worker.prepare_outpost(self.db, self.ref))
        self.assertNotIn("blob", worker.request.call_args.kwargs)
        self.assertTrue(worker.prepare_outpost(self.db, self.ref))
        self.assertEqual(worker.request.call_count, 2)
        self.assertEqual(before, self.route())
        new = install(self.db, self.fence, self.ref, "walls")
        with self.assertRaisesRegex(Rejected, "OUTPOST_PREVIEW_MISMATCH"):
            worker.prepare_outpost(self.db, new)
        self.assertEqual(worker.request.call_args.kwargs["blob"], "walls")
