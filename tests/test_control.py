import os
import sys
import tempfile
import threading
import time
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "src"))
import pkghive_config as config  # noqa: E402
import pkghive_control as c  # noqa: E402


class Token(unittest.TestCase):
    def test_check(self):
        self.assertTrue(c.check("Bearer abc123", "abc123"))
        self.assertTrue(c.check("bearer   abc123", "abc123"))
        for bad in ("", "abc123", "Bearer ", "Bearer wrong", "Basic abc123", None):
            self.assertFalse(c.check(bad, "abc123"), bad)
        self.assertFalse(c.check("Bearer anything", ""))

    def test_token_is_created_once_and_reused(self):
        with tempfile.TemporaryDirectory() as d:
            old = (c.TOKEN_FILE, os.environ.get("PKGHIVE_STATE_DIR"), os.environ.pop("PKGHIVE_CONTROL_TOKEN", None))
            try:
                c.TOKEN_FILE = os.path.join(d, "missing")
                os.environ["PKGHIVE_STATE_DIR"] = d
                first = c.load_token()
                self.assertEqual(len(first), 64)
                self.assertEqual(c.load_token(), first)
                self.assertEqual(oct(os.stat(os.path.join(d, "control-token")).st_mode & 0o777), "0o600")
                os.environ["PKGHIVE_CONTROL_TOKEN"] = "from-env"
                self.assertEqual(c.load_token(), "from-env")
            finally:
                c.TOKEN_FILE = old[0]
                os.environ.pop("PKGHIVE_CONTROL_TOKEN", None)
                if old[1] is None:
                    os.environ.pop("PKGHIVE_STATE_DIR", None)
                else:
                    os.environ["PKGHIVE_STATE_DIR"] = old[1]


class Limit(unittest.TestCase):
    def test_blocks_after_limit_and_recovers(self):
        now = [0.0]
        r = c.RateLimit(limit=3, window=60, clock=lambda: now[0])
        for _ in range(3):
            self.assertTrue(r.allowed("a"))
            r.fail("a")
        self.assertFalse(r.allowed("a"))
        self.assertTrue(r.allowed("b"))
        now[0] = 61
        self.assertTrue(r.allowed("a"))


class Settings(unittest.TestCase):
    def test_valid(self):
        clean, errors = c.validate_settings({"storage": {"max_versions": 5, "max_cache_gb": 30},
                                             "warming": {"enabled": True, "schedule": " 30 2 * * 1-5 "}})
        self.assertEqual(errors, [])
        self.assertEqual(clean["storage"], {"max_versions": 5, "max_cache_gb": 30.0})
        self.assertEqual(clean["warming"]["schedule"], "30 2 * * 1-5")

    def test_rejected(self):
        cases = [{"storage": {"nope": 1}}, {"nope": {"x": 1}}, {"storage": {"max_versions": "3"}},
                 {"storage": {"max_versions": True}}, {"storage": {"max_versions": 0}},
                 {"storage": {"eviction": "newest"}}, {"warming": {"schedule": "every day"}},
                 {"sharing": {"serve": "yes"}}, {"storage": 5}, ["storage"]]
        for case in cases:
            _clean, errors = c.validate_settings(case)
            self.assertTrue(errors, case)

    def test_nothing_applied_when_any_error(self):
        clean, errors = c.validate_settings({"storage": {"max_versions": 5}, "sharing": {"serve": "x"}})
        self.assertTrue(errors)
        self.assertNotIn("sharing", clean)

    def test_apply_keeps_other_tables(self):
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, "config.toml")
            with open(path, "w") as f:
                f.write('[tags]\nrack = "a1"\n\n[storage]\nmax_versions = 2\n')
            clean, _ = c.validate_settings({"storage": {"max_versions": 6}})
            cfg = c.apply_settings(clean, path)
            self.assertEqual(cfg["storage"]["max_versions"], 6)
            self.assertEqual(config.load(path)["storage"]["max_versions"], 6)
            with open(path) as f:
                self.assertIn('rack', f.read())


class JobsTest(unittest.TestCase):
    def wait(self, jobs, name):
        for _ in range(100):
            if jobs.snapshot()[name]["state"] != "running":
                return jobs.snapshot()[name]
            time.sleep(0.02)
        self.fail("job did not finish")

    def test_done_failed_and_single_flight(self):
        jobs = c.Jobs()
        gate = threading.Event()
        self.assertTrue(jobs.start("a", lambda: (gate.wait(2), {"n": 1})[1]))
        self.assertFalse(jobs.start("a", lambda: None))  # already running
        gate.set()
        self.assertEqual(self.wait(jobs, "a")["result"], {"n": 1})
        self.assertTrue(jobs.start("a", lambda: None))  # can run again
        self.wait(jobs, "a")

        def boom():
            raise RuntimeError("no dnf")
        jobs.start("b", boom)
        done = self.wait(jobs, "b")
        self.assertEqual(done["state"], "failed")
        self.assertIn("no dnf", done["error"])


if __name__ == "__main__":
    unittest.main()
