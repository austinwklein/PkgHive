import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "src"))
import pkghive_access as a  # noqa: E402

try:
    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
except ImportError:  # pragma: no cover
    Ed25519PrivateKey = None

# Made with `openssl pkeyutl -sign -rawin`, and checked by the dashboard's Elixir tests too, so both
# sides agree on the exact bytes that are signed.
SEED = bytes(range(32)).hex()
PUB = "03a107bff3ce10be1d70dd18e74bc09967e4d6309ba50d5f1ddc8664125531b8"
SIG = ("e12fe569cae48fa2fe926abea676a4260a3b4dd415883cf2e0ab3e4a9a9441befe1ac40a10d8c8e040ff66240b885d64"
       "1b70bbf2be10cb95fd46533a5ac07e0b")
NONCE = "00112233445566778899aabbccddeeff"
T0 = 1796700000


class Clock:
    def __init__(self, now=T0):
        self.now = now

    def __call__(self):
        return self.now


@unittest.skipIf(Ed25519PrivateKey is None, "python3-cryptography is not installed")
class Signatures(unittest.TestCase):
    def test_known_vector(self):
        msg = a.signing_message("POST", "/control/prune", T0, NONCE, b'{"a":1}')
        self.assertEqual(msg, b"pkghive-v1\nPOST\n/control/prune\n1796700000\n" + NONCE.encode() +
                         b"\n015abd7f5cc57a2dd94b7590f04ad8084273905ee33ec5cebeae62276a97f862")
        self.assertTrue(a.verify_signature(PUB, SIG, msg))
        self.assertFalse(a.verify_signature(PUB, SIG, msg + b"x"))
        self.assertFalse(a.verify_signature(PUB, "00" * 64, msg))
        self.assertFalse(a.verify_signature(PUB, "not hex", msg))


@unittest.skipIf(Ed25519PrivateKey is None, "python3-cryptography is not installed")
class Flow(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.clock = Clock()
        self.acc = a.Access(os.path.join(self.tmp.name, "access.json"), clock=self.clock)

    def keypair(self):
        priv = Ed25519PrivateKey.generate()
        pub = priv.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw).hex()
        return priv, pub

    def signed(self, priv, pub, body=b"{}", path="/control/prune", ts=None, nonce=NONCE):
        ts = self.clock() if ts is None else ts
        sig = priv.sign(a.signing_message("POST", path, ts, nonce, body)).hex()
        return ("POST", path, pub, str(ts), nonce, sig, body)

    def test_request_waits_until_approved(self):
        priv, pub = self.keypair()
        self.assertEqual(self.acc.request(pub, "laptop", "10.0.0.5"), "pending")
        self.assertEqual(self.acc.state(pub), "pending")
        self.assertEqual(self.acc.verify(*self.signed(priv, pub))[1], "unknown key")
        self.acc.approve(pub, by="tui")
        self.assertEqual(self.acc.state(pub), "approved")
        entry, why = self.acc.verify(*self.signed(priv, pub))
        self.assertIsNone(why)
        self.assertEqual(entry["name"], "laptop")

    def test_the_local_token_approves_at_once(self):
        _, pub = self.keypair()
        self.assertEqual(self.acc.request(pub, "same machine", "127.0.0.1", trusted=True), "approved")
        self.assertEqual(self.acc.listing()["pending"], [])

    def test_deny_and_revoke(self):
        priv, pub = self.keypair()
        self.acc.request(pub, "x")
        self.acc.deny(pub)
        self.assertEqual(self.acc.state(pub), "unknown")
        self.acc.request(pub, "x")
        self.acc.approve(pub)
        self.acc.revoke(pub)
        self.assertEqual(self.acc.verify(*self.signed(priv, pub))[1], "unknown key")
        with self.assertRaises(a.AccessError):
            self.acc.revoke(pub)

    def test_bad_requests_are_refused(self):
        priv, pub = self.keypair()
        self.acc.request(pub, "x", trusted=True)
        good = self.signed(priv, pub)
        self.assertEqual(self.acc.verify(*good)[1], None)
        # the same request again is a replay
        self.assertEqual(self.acc.verify(*good)[1], "replayed request")
        # a changed body, path or key breaks the signature
        other, other_pub = self.keypair()
        self.acc.request(other_pub, "o", trusted=True)
        n2 = "11" * 16
        tampered = list(self.signed(priv, pub, nonce=n2))
        tampered[6] = b'{"evil":1}'
        self.assertEqual(self.acc.verify(*tampered)[1], "bad signature")
        wrong_path = list(self.signed(priv, pub, nonce="22" * 16))
        wrong_path[1] = "/control/config"
        self.assertEqual(self.acc.verify(*wrong_path)[1], "bad signature")
        theirs = list(self.signed(other, other_pub, nonce="33" * 16))
        theirs[2] = pub
        self.assertEqual(self.acc.verify(*theirs)[1], "bad signature")
        # too old, too far ahead, malformed nonce
        self.assertEqual(self.acc.verify(*self.signed(priv, pub, ts=T0 - 120, nonce="44" * 16))[1], "clock too far off")
        self.assertEqual(self.acc.verify(*self.signed(priv, pub, ts=T0 + 120, nonce="55" * 16))[1], "clock too far off")
        self.assertEqual(self.acc.verify(*self.signed(priv, pub, nonce="zz"))[1], "bad nonce")

    def test_limits_and_validation(self):
        with self.assertRaises(a.AccessError):
            self.acc.request("short", "x")
        with self.assertRaises(a.AccessError):
            self.acc.request("A" * 64, "x")  # upper case is not the canonical form
        for i in range(a.MAX_PENDING):
            self.acc.request(f"{i:064x}", "n")
        with self.assertRaises(a.AccessError):
            self.acc.request("f" * 64, "n")
        # asking again with a key that is already waiting is fine
        self.assertEqual(self.acc.request(f"{0:064x}", "n"), "pending")

    def test_names_are_cleaned(self):
        self.assertEqual(a.clean_name("  a\nb\x00c  "), "abc")
        self.assertEqual(a.clean_name(""), "unnamed")
        self.assertEqual(len(a.clean_name("x" * 200)), 40)

    def test_file_is_private_and_shared_with_other_processes(self):
        _, pub = self.keypair()
        self.acc.request(pub, "x")
        path = self.acc.path
        self.assertEqual(oct(os.stat(path).st_mode & 0o777), "0o600")
        other = a.Access(path, clock=self.clock)       # like the TUI or the CLI
        other.approve(pub)
        self.assertEqual(self.acc.state(pub), "approved")  # the node sees it without a restart

    def test_broken_file_trusts_nobody(self):
        _, pub = self.keypair()
        self.acc.request(pub, "x", trusted=True)
        with open(self.acc.path, "w") as f:
            f.write("{not json")
        os.utime(self.acc.path, ns=(1, 2))
        self.assertEqual(self.acc.state(pub), "unknown")

    def test_find_key_by_prefix(self):
        rows = [{"key": "ab" * 32}, {"key": "ac" * 32}]
        self.assertEqual(a.find_key(rows, "abababab"), "ab" * 32)
        for bad in ("ab", "abababac", "ffffffff"):
            with self.assertRaises(a.AccessError):
                a.find_key(rows, bad)

    def test_fingerprint_looks_like_ssh(self):
        fp = a.fingerprint(PUB)
        self.assertTrue(fp.startswith("SHA256:") and "=" not in fp and len(fp) == 7 + 43)


if __name__ == "__main__":
    unittest.main()
