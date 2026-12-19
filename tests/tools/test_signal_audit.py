import unittest

from tools.live2.signal_audit import workshop_receipts


class WorkshopReceipts(unittest.TestCase):
    def setUp(self):
        self.work = ("P42", "craft", "705", "A", "true", "false", "0", "P42/craft")
        self.retry = (*self.work[:5], "true", *self.work[6:])

    def test_retry_counts_once_even_after_transfer(self):
        retry = (*self.retry[:3], "B", *self.retry[4:])
        self.assertEqual(
            workshop_receipts([self.work, retry]),
            {"P42/craft": ("P42", "craft", "705")},
        )

    def test_reject_invalid_receipts(self):
        for rows in (
            [self.retry],
            [self.work, self.work],
            [self.work, (*self.retry[:2], "706", *self.retry[3:])],
            [self.work, ("P43", *self.retry[1:])],
        ):
            with self.subTest(rows=rows), self.assertRaises(ValueError):
                workshop_receipts(rows)
