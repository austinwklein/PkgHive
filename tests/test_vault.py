"""Run with: python3 -m unittest discover -s tests   (from the repo root)"""
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "src"))

import pkghive_vault as v  # noqa: E402


class VerCmp(unittest.TestCase):
    # (newer, older)
    PAIRS = [("1.1", "1.0"), ("1.10", "1.9"), ("2.0", "1.99"), ("1.0a", "1.0"),
             ("1.0", "1.0~rc1"), ("1.0^git1", "1.0"), ("3.5.3", "3.4.1"),
             ("1.fc45", "1.fc44"), ("10", "9"), ("1.0", "1.0~beta")]

    def test_ordering(self):
        for newer, older in self.PAIRS:
            self.assertEqual(v.rpmvercmp(newer, older), 1, (newer, older))
            self.assertEqual(v.rpmvercmp(older, newer), -1, (older, newer))
            self.assertEqual(v.rpmvercmp(newer, newer), 0)


class Keep(unittest.TestCase):
    def test_filters(self):
        item = {"arch": "x86_64", "dist": "fc45"}
        self.assertTrue(v.matches(item, [], []))
        self.assertTrue(v.matches(item, ["F45", "44"], ["x86_64"]))
        self.assertFalse(v.matches(item, ["44"], []))
        self.assertFalse(v.matches(item, [], ["aarch64"]))
        self.assertTrue(v.matches({"arch": "noarch", "dist": "fc45"}, ["45"], ["aarch64"]))
        self.assertFalse(v.matches({"arch": "x86_64", "dist": ""}, ["45"], []))


class Retention(unittest.TestCase):
    def _store(self, d, names, size=10):
        pk = os.path.join(d, "fedora-vault", "packages")
        os.makedirs(pk)
        for i, n in enumerate(names):
            p = os.path.join(pk, n)
            with open(p, "wb") as f:
                f.write(bytes([i]) * size)
            os.utime(p, (1000 + i, 1000 + i))

    def test_keeps_newest_versions_per_release_and_arch(self):
        with tempfile.TemporaryDirectory() as d:
            self._store(d, ["htop-3.4.1-1.fc45.x86_64.rpm", "htop-3.5.3-1.fc45.x86_64.rpm",
                            "htop-3.5.0-1.fc45.x86_64.rpm", "htop-3.4.1-1.fc44.x86_64.rpm",
                            "htop-3.4.1-1.fc45.aarch64.rpm", "readme.rpm"])
            vault = v.VaultPlugin(store=d)
            removed = vault.prune({"versions": 2, "max_gb": 1000})
            left = sorted(os.listdir(os.path.join(d, "fedora-vault", "packages")))
        self.assertEqual(removed, 1)
        self.assertNotIn("htop-3.4.1-1.fc45.x86_64.rpm", left)
        self.assertIn("htop-3.4.1-1.fc44.x86_64.rpm", left)   # other release untouched
        self.assertIn("htop-3.4.1-1.fc45.aarch64.rpm", left)  # other arch untouched
        self.assertIn("readme.rpm", left)                     # unparseable: never deleted

    def test_size_cap_evicts_oldest_first(self):
        with tempfile.TemporaryDirectory() as d:
            self._store(d, ["a-1-1.fc45.x86_64.rpm", "b-1-1.fc45.x86_64.rpm", "c-1-1.fc45.x86_64.rpm"],
                        size=10)
            vault = v.VaultPlugin(store=d)
            vault.prune({"versions": 8, "max_gb": 25 / v.GB})  # 25-byte cap, 3 files of 10 bytes
            left = sorted(os.listdir(os.path.join(d, "fedora-vault", "packages")))
        self.assertEqual(left, ["b-1-1.fc45.x86_64.rpm", "c-1-1.fc45.x86_64.rpm"])


if __name__ == "__main__":
    unittest.main()
