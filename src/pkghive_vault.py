#!/usr/bin/env python3
"""
PkgHive Vault plugin
--------------------
Keeps older package versions for the whole hive. It is optional and runs inside
the node server, so it always has a co-located core.

How it fills up (continuously, because nodes drop old RPMs after upgrading and
mirrors drop old builds):
  1. every `interval_s`, ask each peer's /inventory what it holds
  2. take what we do not have and that matches the keep filter (release x arch)
  3. download /blob/<sha256>, verify the hash while streaming, then verify the
     RPM signature (`rpmkeys --checksig`) unless verify = "none"
  4. store it, then prune to `versions` per package and `max_gb` total

A peer's inventory is only a claim. The hash proves the file is the one it
named; the signature is what proves it is a genuine, unmodified package.
Files are stored as <store>/<repo>-vault/packages/<file>.rpm so the normal
cache index serves them by hash like any other RPM.
"""

import functools
import hashlib
import json
import os
import re
import shutil
import subprocess
import tempfile
import threading
import time
import pkghive_tls

import pkghive_cache
import pkghive_config
import pkghive_node_info as info_mod

GB = 1024 ** 3
MAX_RPM_BYTES = 4 * GB
SAFE_FILE_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._+~^-]*\.rpm$")
SAFE_REPO_RE = re.compile(r"^[a-z0-9][a-z0-9._-]{0,63}$")


# ------------------- version ordering (port of rpmvercmp) -------------------

def _at(s, i):
    return s[i] if i < len(s) else ""


def rpmvercmp(a, b):
    if a == b:
        return 0
    i = j = 0
    while i < len(a) or j < len(b):
        while _at(a, i) and not _at(a, i).isalnum() and _at(a, i) not in "~^":
            i += 1
        while _at(b, j) and not _at(b, j).isalnum() and _at(b, j) not in "~^":
            j += 1
        ca, cb = _at(a, i), _at(b, j)
        if ca == "~" or cb == "~":
            if ca != "~":
                return 1
            if cb != "~":
                return -1
            i += 1
            j += 1
            continue
        if ca == "^" or cb == "^":
            if not ca:
                return -1
            if not cb:
                return 1
            if ca != "^":
                return 1
            if cb != "^":
                return -1
            i += 1
            j += 1
            continue
        if not (ca and cb):
            break
        si, sj = i, j
        if ca.isdigit():
            while _at(a, i).isdigit():
                i += 1
            while _at(b, j).isdigit():
                j += 1
            isnum = True
        else:
            while _at(a, i).isalpha():
                i += 1
            while _at(b, j).isalpha():
                j += 1
            isnum = False
        seg_a, seg_b = a[si:i], b[sj:j]
        if not seg_b:
            return 1 if isnum else -1
        if isnum:
            seg_a, seg_b = seg_a.lstrip("0"), seg_b.lstrip("0")
            if len(seg_a) != len(seg_b):
                return 1 if len(seg_a) > len(seg_b) else -1
        if seg_a != seg_b:
            return 1 if seg_a > seg_b else -1
    if i >= len(a) and j >= len(b):
        return 0
    return 1 if i < len(a) else -1


def _pkg_cmp(x, y):
    return rpmvercmp(x["version"], y["version"]) or rpmvercmp(x["release"], y["release"])


# ------------------- keep filter -------------------

def _digits(value):
    return "".join(ch for ch in str(value) if ch.isdigit())


def matches(item, releases, arches):
    """Does an inventory item fall inside what this vault is told to keep?

    releases: e.g. ["44", "F43", "fc42"] (digits are compared); empty = any.
    arches:   e.g. ["x86_64", "aarch64"]; empty = any. noarch always matches."""
    if arches and item.get("arch") not in arches and item.get("arch") != "noarch":
        return False
    if releases:
        wanted = {_digits(r) for r in releases}
        return _digits(item.get("dist", "")) in wanted and bool(_digits(item.get("dist", "")))
    return True


# ------------------- the plugin -------------------

class VaultPlugin:
    name = "vault"

    def __init__(self, store=None):
        self.store = store or os.environ.get("PKGHIVE_VAULT_DIR", "/var/lib/pkghive/vault")
        self.stop_event = threading.Event()
        self.thread = None
        self.run_lock = threading.Lock()
        self.ctx = {}
        self.last = {"at": None, "fetched": 0, "rejected": 0, "pruned": 0, "errors": []}

    # -- config --
    def settings(self):
        cfg = dict(pkghive_config.load()["vault"])
        keep = info_mod._config_table("vault_keep")
        keep = keep if isinstance(keep, dict) else {}
        cfg["releases"] = [str(x) for x in keep.get("releases", [])]
        cfg["arches"] = [str(x) for x in keep.get("arches", [])]
        return cfg

    # -- lifecycle --
    def start(self, ctx):
        self.ctx = ctx
        os.makedirs(self.store, exist_ok=True)
        if self.store not in pkghive_cache.EXTRA_DIRS:
            pkghive_cache.EXTRA_DIRS.append(self.store)
        self.thread = threading.Thread(target=self._loop, daemon=True, name="vault")
        self.thread.start()
        print(f"[vault] started, storing in {self.store}", flush=True)

    def stop(self):
        self.stop_event.set()

    def _loop(self):
        if self.stop_event.wait(10):  # let mDNS settle before the first pass
            return
        while True:
            try:
                self.run_once()
            except Exception as e:  # never let the loop die
                self._error(f"run failed: {e}")
            interval = max(30, int(self.settings()["interval_s"]))
            if self.stop_event.wait(interval):
                return

    def _error(self, msg):
        print(f"[vault] {msg}", flush=True)
        self.last["errors"] = (self.last["errors"] + [msg])[-10:]

    # -- storage --
    def _index(self):
        return pkghive_cache.index_dirs([self.store])

    def _dest(self, item):
        repo = item.get("repo") or "unknown"
        repo = repo if SAFE_REPO_RE.match(repo) else "unknown"
        d = os.path.join(self.store, f"{repo}-vault", "packages")
        os.makedirs(d, exist_ok=True)
        return os.path.join(d, item["file"])

    def _verify(self, path, mode):
        if mode != "rpm":
            return True
        if not shutil.which("rpmkeys"):
            self._error("verify=rpm but rpmkeys is not installed; refusing to store")
            return False
        out = subprocess.run(["rpmkeys", "--checksig", path], capture_output=True, text=True)
        if out.returncode != 0:
            self._error(f"signature check failed for {os.path.basename(path)}: "
                        f"{(out.stdout + out.stderr).strip()[:200]}")
            return False
        return True

    def _fetch(self, url, sha, claimed_size, mode, fp=None):
        """Download to a temp file, verify hash (+ signature), return its path or None."""
        tmpdir = os.path.join(self.store, ".tmp")
        os.makedirs(tmpdir, exist_ok=True)
        fd, tmp = tempfile.mkstemp(dir=tmpdir, suffix=".part")
        try:
            h = hashlib.sha256()
            total = 0
            limit = min(MAX_RPM_BYTES, claimed_size) if claimed_size else MAX_RPM_BYTES
            with os.fdopen(fd, "wb") as f, pkghive_tls.open_url(url, fp, timeout=30) as r:
                while True:
                    block = r.read(1024 * 1024)
                    if not block:
                        break
                    total += len(block)
                    if total > limit:
                        raise ValueError("larger than the size the peer announced")
                    h.update(block)
                    f.write(block)
            if h.hexdigest() != sha:
                raise ValueError("sha256 mismatch")
            if not self._verify(tmp, mode):
                raise ValueError("signature not trusted")
            return tmp
        except Exception as e:
            try:
                os.unlink(tmp)
            except OSError:
                pass
            self.last["rejected"] += 1
            self._error(f"rejected {sha[:12]}: {e}")
            return None

    # -- one ingest pass --
    def run_once(self):
        if not self.run_lock.acquire(blocking=False):
            return
        try:
            cfg = self.settings()
            self.last.update(at=time.time(), fetched=0, rejected=0, pruned=0)
            if cfg["fill_peers"]:
                have = set(self._index())
                for peer in self.ctx.get("peers", lambda: [])():
                    self._ingest_peer(peer, cfg, have)
            self.last["pruned"] = self.prune(cfg)
        finally:
            self.run_lock.release()

    def _ingest_peer(self, peer, cfg, have):
        for addr in peer.get("addresses", []):
            base, fp = pkghive_tls.node_base(addr, peer["port"], peer.get("tls"), peer.get("fp"))
            try:
                with pkghive_tls.open_url(base + "/inventory", fp, timeout=10) as r:
                    inv = json.loads(r.read(64 * 1024 * 1024))
                break
            except Exception as e:
                self._error(f"inventory from {addr}:{peer.get('port')} failed: {e}")
        else:
            return
        for item in inv.get("items", []):
            sha = str(item.get("sha256", ""))
            fn = str(item.get("file", ""))
            if sha in have or not pkghive_cache.SHA256_RE.match(sha) or not SAFE_FILE_RE.match(fn):
                continue
            if not info_mod.parse_rpm_filename(fn) or not matches(item, cfg["releases"], cfg["arches"]):
                continue
            size = item.get("size") if isinstance(item.get("size"), int) else 0
            tmp = self._fetch(f"{base}/blob/{sha}", sha, size, cfg["verify"], fp)
            if not tmp:
                continue
            dest = self._dest(item)
            os.replace(tmp, dest)
            os.chmod(dest, 0o644)
            have.add(sha)
            self.last["fetched"] += 1
            print(f"[vault] stored {fn}", flush=True)

    # -- retention --
    def _files(self):
        files = []
        for path in self._index().values():
            parsed = info_mod.parse_rpm_filename(os.path.basename(path))
            try:
                st = os.stat(path)
            except OSError:
                continue
            files.append({"path": path, "size": st.st_size, "mtime": st.st_mtime,
                          **(parsed or {})})
        return files

    def prune(self, cfg):
        files = self._files()
        doomed = []
        groups = {}
        for f in files:
            if "name" in f:  # never touch files we cannot parse
                groups.setdefault((f["name"], f["arch"], f["dist"]), []).append(f)
        for group in groups.values():
            group.sort(key=functools.cmp_to_key(_pkg_cmp), reverse=True)
            doomed.extend(group[max(1, int(cfg["versions"])):])
        gone = {f["path"] for f in doomed}
        remaining = sorted((f for f in files if f["path"] not in gone and "name" in f),
                           key=lambda f: f["mtime"])
        total = sum(f["size"] for f in files if f["path"] not in gone)
        limit = cfg["max_gb"] * GB
        while remaining and total > limit:
            f = remaining.pop(0)
            doomed.append(f)
            total -= f["size"]
        removed = 0
        for f in doomed:
            try:
                os.unlink(f["path"])
                removed += 1
            except OSError:
                pass
        return removed

    # -- reporting --
    def status(self):
        cfg = self.settings()
        files = self._files()
        return {"enabled": True, "store": self.store, "packages": len(files),
                "bytes": sum(f["size"] for f in files),
                "versions": cfg["versions"], "max_gb": cfg["max_gb"],
                "fill_peers": cfg["fill_peers"], "verify": cfg["verify"],
                "keep": {"releases": cfg["releases"], "arches": cfg["arches"]},
                "last_run": self.last}

    def handle_get(self, path):
        if path == "/vault/status":
            return self.status()
        if path == "/vault/inventory":
            items = info_mod.inventory(self._index())
            return {"count": len(items), "bytes": sum(i["size"] for i in items), "items": items}
        return None
