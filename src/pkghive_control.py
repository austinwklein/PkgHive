#!/usr/bin/env python3
"""
PkgHive control channel
-----------------------
POST /control/<action> lets the dashboard (or `curl`) start work on a node. Requests need
`Authorization: Bearer <token>`; the node serves them over TLS, and the dashboard pins its certificate.

This module holds the parts that do not need a running server: the token, the failed-attempt
limiter, settings validation and the job runner.
"""

import hmac
import os
import secrets
import threading
import time

import pkghive_config
import pkghive_tls
import pkghive_warm

TOKEN_FILE = os.environ.get("PKGHIVE_CONTROL_TOKEN_FILE", "/etc/pkghive/control-token")


def load_token():
    """PKGHIVE_CONTROL_TOKEN, else /etc/pkghive/control-token, else <state>/control-token (made on first use)."""
    env = os.environ.get("PKGHIVE_CONTROL_TOKEN", "").strip()
    if env:
        return env
    for path in (TOKEN_FILE, os.path.join(pkghive_tls.state_dir(), "control-token")):
        try:
            with open(path, "r", encoding="ascii") as f:
                tok = f.read().strip()
            if tok:
                return tok
        except OSError:
            continue
    path = os.path.join(pkghive_tls.state_dir(), "control-token")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tok = secrets.token_hex(32)
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "w") as f:
        f.write(tok + "\n")
    return tok


def check(header, token):
    """True when `header` is `Bearer <token>` (constant-time comparison)."""
    scheme, _, given = str(header or "").partition(" ")
    if scheme.lower() != "bearer" or not given.strip() or not token:
        return False
    return hmac.compare_digest(given.strip().encode(), token.encode())


class RateLimit:
    """Blocks an address after `limit` failed attempts within `window` seconds."""

    def __init__(self, limit=5, window=60, clock=time.monotonic):
        self.limit, self.window, self.clock = limit, window, clock
        self.fails = {}
        self.lock = threading.Lock()

    def _recent(self, who):
        now = self.clock()
        keep = [t for t in self.fails.get(who, []) if now - t < self.window]
        self.fails[who] = keep
        return keep

    def allowed(self, who):
        with self.lock:
            return len(self._recent(who)) < self.limit

    def fail(self, who):
        with self.lock:
            self._recent(who).append(self.clock())


# ---------- settings ----------

def validate_settings(changes):
    """Check {section: {key: value}} against pkghive_config.SETTINGS.

    Returns (clean, errors): `clean` has only known keys with correct types; any error means nothing is applied."""
    known = {(s["section"], s["key"]): s for s in pkghive_config.SETTINGS}
    clean, errors = {}, []
    if not isinstance(changes, dict):
        return {}, ["settings must be an object of sections"]
    for section, table in changes.items():
        if not isinstance(table, dict):
            errors.append(f"{section}: must be an object")
            continue
        for key, val in table.items():
            s = known.get((section, key))
            if not s:
                errors.append(f"{section}.{key}: unknown setting")
                continue
            kind = s["kind"]
            if kind == "bool":
                ok = isinstance(val, bool)
            elif kind == "int":
                ok = isinstance(val, int) and not isinstance(val, bool)
            elif kind == "float":
                ok = isinstance(val, (int, float)) and not isinstance(val, bool)
                val = float(val) if ok else val
            elif kind == "choice":
                ok = val in [c[1] for c in s["choices"]]
            else:  # text
                ok = isinstance(val, str) and bool(val.strip()) and len(val) <= 200
                val = val.strip() if ok else val
            if not ok:
                errors.append(f"{section}.{key}: wrong value")
                continue
            if kind in ("int", "float") and val < s["min"]:
                errors.append(f"{section}.{key}: minimum is {s['min']}")
                continue
            if (section, key) == ("warming", "schedule"):
                try:
                    pkghive_warm.parse(val)
                except ValueError as e:
                    errors.append(f"warming.schedule: {e}")
                    continue
            clean.setdefault(section, {})[key] = val
    return clean, errors


def apply_settings(clean, path=None):
    """Merge validated changes into the config file and return the new effective settings."""
    cfg = pkghive_config.load(path)
    for section, table in clean.items():
        cfg[section].update(table)
    pkghive_config.save(cfg, path)
    return cfg


# ---------- jobs ----------

class Jobs:
    """Runs named actions in background threads, one at a time per name, and remembers how they ended."""

    def __init__(self):
        self.state = {}
        self.lock = threading.Lock()

    def start(self, name, fn):
        """Returns True if started, False if that job is already running."""
        with self.lock:
            if self.state.get(name, {}).get("state") == "running":
                return False
            self.state[name] = {"state": "running", "at": int(time.time()), "result": None, "error": None}

        def run():
            try:
                result = fn()
                end = {"state": "done", "result": result, "error": None}
            except (Exception, SystemExit) as e:
                end = {"state": "failed", "result": None, "error": str(e)[:300]}
            with self.lock:
                self.state[name].update(end, finished=int(time.time()))

        threading.Thread(target=run, daemon=True, name="job-" + name).start()
        return True

    def snapshot(self):
        with self.lock:
            return {k: dict(v) for k, v in self.state.items()}
