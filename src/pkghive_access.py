#!/usr/bin/env python3
"""
PkgHive access control
----------------------
A dashboard proves who it is with an ed25519 key instead of a shared password.

  * Each dashboard makes its own keypair. The public key (64 hex characters) is its identity.
  * A core node keeps a list of public keys it trusts (`authorized`) and a list of keys that asked
    for access and wait for a decision (`pending`). Both live in <state>/access.json.
  * A request to /control/... carries four headers: the key, a timestamp, a random nonce and a
    signature over "pkghive-v1 / METHOD / path / timestamp / nonce / sha256(body)".
    The node accepts it only when the key is authorized, the clock is within a minute, the nonce
    was not seen before and the signature checks out.
  * A key reaches `authorized` when someone with access approves it (TUI, `pkghive access`, or a
    dashboard that already has access), or at once when the request that asked for access also
    carried the local control token (a dashboard on the same machine).

The file is the source of truth, so the TUI and the CLI can change it while the node is running:
the node re-reads it when its modification time changes.
"""

import base64
import hashlib
import json
import os
import re
import tempfile
import threading
import time

import pkghive_tls

VERSION = "pkghive-v1"
MAX_SKEW = 60          # seconds a signed request stays valid, either side of the node's clock
MAX_PENDING = 20
MAX_KEYS = 50
_HEX64 = re.compile(r"^[0-9a-f]{64}$")


class AccessError(ValueError):
    """The request is not acceptable (bad key, list full, unknown key...)."""


def valid_key(key):
    return isinstance(key, str) and bool(_HEX64.match(key))


def clean_name(name):
    """A short printable label for a key. Never trusted for anything but display."""
    text = "".join(c for c in str(name or "") if c.isprintable()).strip()
    return text[:40] or "unnamed"


def fingerprint(key):
    """What people compare by eye: 'SHA256:' and the unpadded base64 of the key's hash, like ssh."""
    digest = hashlib.sha256(bytes.fromhex(key)).digest()
    return "SHA256:" + base64.b64encode(digest).decode().rstrip("=")


def signing_message(method, path, timestamp, nonce, body):
    """The exact bytes a dashboard signs. Both sides build this the same way."""
    return "\n".join([VERSION, method.upper(), path, str(timestamp), nonce,
                      hashlib.sha256(body).hexdigest()]).encode("utf-8")


def verify_signature(key, signature_hex, message):
    """True when `signature_hex` is a valid ed25519 signature of `message` by `key`."""
    from cryptography.exceptions import InvalidSignature
    from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey
    try:
        Ed25519PublicKey.from_public_bytes(bytes.fromhex(key)).verify(bytes.fromhex(signature_hex), message)
        return True
    except (InvalidSignature, ValueError):
        return False


def default_path():
    return os.path.join(pkghive_tls.state_dir(), "access.json")


class Access:
    def __init__(self, path=None, clock=time.time):
        self._path = path
        self.clock = clock
        self.lock = threading.RLock()
        self.nonces = {}                  # nonce -> time it stops mattering
        self._mtime = None
        self._data = {"keys": {}, "pending": {}}

    @property
    def path(self):
        return self._path or default_path()

    # ----- the file -----

    def _refresh(self):
        try:
            mtime = os.stat(self.path).st_mtime_ns
        except OSError:
            self._data, self._mtime = {"keys": {}, "pending": {}}, None
            return
        if mtime == self._mtime:
            return
        try:
            with open(self.path, "r", encoding="utf-8") as f:
                data = json.load(f)
            keys, pending = data.get("keys", {}), data.get("pending", {})
            if not isinstance(keys, dict) or not isinstance(pending, dict):
                raise ValueError("bad shape")
            self._data = {"keys": {k: v for k, v in keys.items() if valid_key(k) and isinstance(v, dict)},
                          "pending": {k: v for k, v in pending.items() if valid_key(k) and isinstance(v, dict)}}
        except (OSError, ValueError):
            # unreadable: trust nobody rather than guess
            self._data = {"keys": {}, "pending": {}}
        self._mtime = mtime

    def _save(self):
        directory = os.path.dirname(self.path) or "."
        os.makedirs(directory, exist_ok=True)
        fd, tmp = tempfile.mkstemp(dir=directory, prefix=".access-")
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                json.dump(self._data, f, indent=2, sort_keys=True)
            os.chmod(tmp, 0o600)
            os.replace(tmp, self.path)
        except BaseException:
            try:
                os.unlink(tmp)
            except OSError:
                pass
            raise
        self._mtime = os.stat(self.path).st_mtime_ns

    # ----- decisions -----

    def request(self, key, name, addr="", trusted=False):
        """Ask for access. Returns 'approved' or 'pending'.

        `trusted` means the caller already proved it controls this machine (it sent the control token)."""
        if not valid_key(key):
            raise AccessError("the key must be 64 lowercase hex characters (an ed25519 public key)")
        name = clean_name(name)
        with self.lock:
            self._refresh()
            if key in self._data["keys"]:
                return "approved"
            if trusted:
                self._approve(key, name, "local token")
                return "approved"
            if key not in self._data["pending"] and len(self._data["pending"]) >= MAX_PENDING:
                raise AccessError("too many requests are waiting; ask the owner to clear them")
            self._data["pending"][key] = {"name": name, "requested": int(self.clock()), "addr": str(addr)[:64]}
            self._save()
            return "pending"

    def _approve(self, key, name, by):
        if len(self._data["keys"]) >= MAX_KEYS:
            raise AccessError("too many dashboards already have access")
        self._data["pending"].pop(key, None)
        self._data["keys"][key] = {"name": name, "added": int(self.clock()), "by": str(by)[:40]}
        self._save()

    def approve(self, key, by="owner"):
        with self.lock:
            self._refresh()
            entry = self._data["pending"].get(key)
            if not entry:
                raise AccessError("no such request")
            self._approve(key, entry.get("name", "unnamed"), by)

    def deny(self, key):
        with self.lock:
            self._refresh()
            if self._data["pending"].pop(key, None) is None:
                raise AccessError("no such request")
            self._save()

    def revoke(self, key):
        with self.lock:
            self._refresh()
            if self._data["keys"].pop(key, None) is None:
                raise AccessError("that key has no access")
            self._save()

    # ----- questions -----

    def authorized(self, key):
        with self.lock:
            self._refresh()
            return self._data["keys"].get(key) if valid_key(key) else None

    def listing(self):
        with self.lock:
            self._refresh()
            keys = [{"key": k, "fingerprint": fingerprint(k), **v} for k, v in self._data["keys"].items()]
            pending = [{"key": k, "fingerprint": fingerprint(k), **v} for k, v in self._data["pending"].items()]
        keys.sort(key=lambda e: e.get("added", 0))
        pending.sort(key=lambda e: e.get("requested", 0))
        return {"keys": keys, "pending": pending}

    def state(self, key):
        """approved, pending or unknown."""
        with self.lock:
            self._refresh()
            if self.authorized(key):
                return "approved"
            return "pending" if key in self._data["pending"] else "unknown"

    def pending_count(self):
        with self.lock:
            self._refresh()
            return len(self._data["pending"])

    def verify(self, method, path, key, timestamp, nonce, signature, body):
        """Check one signed request. Returns (entry, None) when it is good, else (None, reason)."""
        entry = self.authorized(key)
        if not entry:
            return None, "unknown key"
        try:
            ts = int(timestamp)
        except (TypeError, ValueError):
            return None, "bad timestamp"
        now = self.clock()
        if abs(now - ts) > MAX_SKEW:
            return None, "clock too far off"
        if not isinstance(nonce, str) or not re.fullmatch(r"[0-9a-f]{16,64}", nonce):
            return None, "bad nonce"
        if not verify_signature(key, str(signature or ""), signing_message(method, path, ts, nonce, body)):
            return None, "bad signature"
        with self.lock:
            self.nonces = {n: t for n, t in self.nonces.items() if t > now}
            if (key, nonce) in self.nonces:
                return None, "replayed request"
            self.nonces[(key, nonce)] = now + 2 * MAX_SKEW
        return entry, None


def find_key(listing_rows, prefix):
    """The one key starting with `prefix` (at least 8 characters), or an AccessError."""
    prefix = (prefix or "").lower().strip()
    if len(prefix) < 8:
        raise AccessError("give at least the first 8 characters of the key")
    hits = [r["key"] for r in listing_rows if r["key"].startswith(prefix)]
    if len(hits) != 1:
        raise AccessError("no key matches that" if not hits else "that matches more than one key; give more characters")
    return hits[0]


def main(argv=None):
    """pkghive access [list | approve KEY | deny KEY | revoke KEY]  (run on the node's machine)."""
    import argparse
    parser = argparse.ArgumentParser(prog="pkghive access", description="Who may control this node")
    parser.add_argument("action", nargs="?", default="list", choices=["list", "approve", "deny", "revoke"])
    parser.add_argument("key", nargs="?", help="the start of a key shown by `pkghive access list`")
    args = parser.parse_args(argv)
    access = Access()
    try:
        if args.action != "list":
            rows = access.listing()["pending" if args.action in ("approve", "deny") else "keys"]
            key = find_key(rows, args.key)
            {"approve": lambda: access.approve(key, by="pkghive access"), "deny": lambda: access.deny(key),
             "revoke": lambda: access.revoke(key)}[args.action]()
            print(f"{args.action}: {key[:16]}…")
        listing = access.listing()
    except AccessError as e:
        print(f"error: {e}")
        return 1
    except PermissionError:
        print(f"error: cannot write {access.path}; run this as the user the node runs as (usually root)")
        return 1
    for title, rows in (("Pending requests", listing["pending"]), ("Allowed", listing["keys"])):
        print(f"{title}:" + ("" if rows else " none"))
        for r in rows:
            print(f"  {r['key'][:16]}…  {r['name']:<24} {r['fingerprint']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
