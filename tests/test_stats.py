"""Run with: python3 -m unittest discover -s tests   (from the repo root)"""
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "src"))

import pkghive_config  # noqa: E402
import pkghive_stats as st  # noqa: E402


class Stats(unittest.TestCase):
    def test_counters_days_and_events(self):
        with tempfile.TemporaryDirectory() as d:
            day = 1796615310  # 2026-12-07 (UTC)
            st.record("peer", pkg="htop-3.5.3-1.fc45.x86_64", route="a → b", sha="a" * 64,
                      size=1000, state_dir=d, now=day)
            st.record("peer", pkg="curl", size=500, state_dir=d, now=day + 60)
            st.record("fallback", pkg="gcc", state_dir=d, now=day + 120)
            st.record("rejected", pkg="bad", state_dir=d, now=day + 180)
            st.record("served", size=42, sha="b" * 64, state_dir=d, now=day + 200)
            s = st.summary(d)
        t = s["totals"]
        self.assertEqual((t["peer_bytes"], t["peer_count"]), (1500, 2))
        self.assertEqual((t["fallback_count"], t["rejected_count"]), (1, 1))
        self.assertEqual((t["served_bytes"], t["served_count"]), (42, 1))
        self.assertEqual(s["days"], {"2026-12-07": 1500})
        # newest first, and routine "served" is not in the feed
        self.assertEqual([e["kind"] for e in s["events"]], ["rejected", "fallback", "peer", "peer"])
        self.assertEqual(s["events"][-1]["sha"], "a" * 12)

    def test_unwritable_dir_never_raises(self):
        st.record("peer", size=1, state_dir="/proc/nope/never")
        self.assertEqual(st.summary("/proc/nope/never")["totals"]["peer_count"], 0)

    def test_event_list_is_capped(self):
        with tempfile.TemporaryDirectory() as d:
            for i in range(st.EVENT_LIMIT + 10):
                st.record("fallback", pkg=f"p{i}", state_dir=d, now=1000 + i)
            self.assertEqual(len(st.load(d)["events"]), st.EVENT_LIMIT)


class ConfigKeepsExtras(unittest.TestCase):
    def test_save_does_not_drop_unmanaged_tables(self):
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, "c.toml")
            with open(path, "w") as f:
                f.write('[tags]\nrole = "server"\n\n[vault_keep]\narches = ["x86_64", "aarch64"]\n')
            cfg = pkghive_config.load(path)
            cfg["storage"]["max_versions"] = 5
            pkghive_config.save(cfg, path)
            with open(path, "rb") as f:
                import tomllib
                data = tomllib.load(f)
        self.assertEqual(data["tags"], {"role": "server"})
        self.assertEqual(data["vault_keep"]["arches"], ["x86_64", "aarch64"])
        self.assertEqual(data["storage"]["max_versions"], 5)
        self.assertIs(data["sharing"]["serve"], True)


if __name__ == "__main__":
    unittest.main()
