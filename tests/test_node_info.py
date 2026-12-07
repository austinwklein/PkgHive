"""Run with: python3 -m unittest discover -s tests   (from the repo root)"""
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "src"))

import pkghive_node_info as ni  # noqa: E402
try:
    from pkghive_node_search import decode_props  # noqa: E402
except ImportError:  # zeroconf not installed on this machine
    decode_props = None


class NodeId(unittest.TestCase):
    def test_stable_across_calls(self):
        with tempfile.TemporaryDirectory() as d:
            a = ni.node_id(d)
            self.assertRegex(a, r"^[0-9a-f]{32}$")
            self.assertEqual(a, ni.node_id(d))

    def test_unwritable_state_dir_still_gives_an_id(self):
        self.assertRegex(ni.node_id("/proc/nope/never"), r"^[0-9a-f]{32}$")


class Tags(unittest.TestCase):
    def test_config_and_env_override_and_validation(self):
        with tempfile.TemporaryDirectory() as d:
            cfg = os.path.join(d, "c.toml")
            with open(cfg, "w") as f:
                f.write('[tags]\nrole = "server"\narch = "aarch64"\n"Bad Key" = "x"\n')
            os.environ["PKGHIVE_TAGS"] = "site=lab,empty="
            try:
                t = ni.tags(cfg)
            finally:
                del os.environ["PKGHIVE_TAGS"]
        self.assertEqual(t["role"], "server")
        self.assertEqual(t["arch"], "aarch64")   # config overrides detection
        self.assertEqual(t["site"], "lab")
        self.assertNotIn("Bad Key", t)
        self.assertNotIn("empty", t)


class StaticPeers(unittest.TestCase):
    def test_parse(self):
        with tempfile.TemporaryDirectory() as d:
            cfg = os.path.join(d, "c.toml")
            with open(cfg, "w") as f:
                f.write('[peers]\nstatic = ["10.0.0.5:6000", "vault.lan"]\n')
            peers = ni.static_peers(cfg)
        self.assertEqual([(p["addresses"][0], p["port"]) for p in peers],
                         [("10.0.0.5", 6000), ("vault.lan", 5000)])


class Rpm(unittest.TestCase):
    def test_parse(self):
        p = ni.parse_rpm_filename("htop-3.5.3-1.fc45.x86_64.rpm")
        self.assertEqual((p["name"], p["version"], p["release"], p["arch"], p["dist"]),
                         ("htop", "3.5.3", "1.fc45", "x86_64", "fc45"))

    def test_dashes_in_name(self):
        p = ni.parse_rpm_filename("python3-pip-25.1-2.fc45.noarch.rpm")
        self.assertEqual((p["name"], p["arch"]), ("python3-pip", "noarch"))

    def test_garbage(self):
        self.assertIsNone(ni.parse_rpm_filename("notanrpm.txt"))
        self.assertIsNone(ni.parse_rpm_filename("weird.rpm"))

    def test_inventory_and_repo(self):
        with tempfile.TemporaryDirectory() as d:
            pk = os.path.join(d, "fedora-abc123", "packages")
            os.makedirs(pk)
            path = os.path.join(pk, "htop-3.5.3-1.fc45.x86_64.rpm")
            with open(path, "wb") as f:
                f.write(b"x" * 10)
            items = ni.inventory({"a" * 64: path})
        self.assertEqual(items[0]["repo"], "fedora")
        self.assertEqual(items[0]["size"], 10)
        self.assertEqual(items[0]["name"], "htop")


@unittest.skipIf(decode_props is None, "zeroconf not installed")
class Mdns(unittest.TestCase):
    def test_all_digit_id_stays_a_string_and_tags_decode(self):
        props = decode_props({b"id": b"1" * 32, b"tags": b'{"os":"fedora"}',
                              b"version": b"0.1.0-dev"})
        self.assertEqual(props["id"], "1" * 32)
        self.assertEqual(props["tags"], {"os": "fedora"})
        self.assertEqual(props["version"], "0.1.0-dev")


if __name__ == "__main__":
    unittest.main()
