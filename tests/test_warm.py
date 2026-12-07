import datetime as dt
import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "src"))
import pkghive_warm as w  # noqa: E402

D = dt.datetime


class CronTests(unittest.TestCase):
    def test_daily(self):
        self.assertEqual(w.next_run("0 3 * * *", D(2026, 12, 7, 12, 0)), D(2026, 12, 8, 3, 0))
        self.assertEqual(w.next_run("0 3 * * *", D(2026, 12, 7, 2, 59)), D(2026, 12, 7, 3, 0))

    def test_strictly_after(self):
        self.assertEqual(w.next_run("0 3 * * *", D(2026, 12, 7, 3, 0)), D(2026, 12, 8, 3, 0))

    def test_step_and_list(self):
        self.assertEqual(w.next_run("*/15 * * * *", D(2026, 1, 1, 10, 7)), D(2026, 1, 1, 10, 15))
        self.assertEqual(w.next_run("5,35 9 * * *", D(2026, 1, 1, 9, 6)), D(2026, 1, 1, 9, 35))

    def test_weekday_sunday_is_zero_or_seven(self):
        # 2026-12-07 is a Monday; next Sunday is the 13th
        self.assertEqual(w.next_run("0 4 * * 0", D(2026, 12, 7, 0, 0)), D(2026, 12, 13, 4, 0))
        self.assertEqual(w.next_run("0 4 * * 7", D(2026, 12, 7, 0, 0)), D(2026, 12, 13, 4, 0))
        self.assertEqual(w.next_run("0 4 * * 1-5", D(2026, 12, 12, 0, 0)), D(2026, 12, 14, 4, 0))

    def test_month_and_year_rollover(self):
        self.assertEqual(w.next_run("30 2 1 1 *", D(2026, 12, 7, 0, 0)), D(2027, 1, 1, 2, 30))

    def test_bad_input(self):
        for bad in ("", "* * * *", "61 * * * *", "* 24 * * *", "a * * * *", "*/0 * * * *", "5-1 * * * *"):
            with self.assertRaises(ValueError, msg=bad):
                w.parse(bad)


if __name__ == "__main__":
    unittest.main()
