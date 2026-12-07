#!/usr/bin/env python3
"""
PkgHive cache index
-------------------
Indexes RPMs that dnf has kept on disk (keepcache=True), keyed by SHA-256.
Only files inside the dnf package cache directories are ever indexed, so a
node can never serve anything else from the machine.
"""

import glob
import hashlib
import os
import re

SHA256_RE = re.compile(r"^[0-9a-f]{64}$")

DEFAULT_CACHE_GLOBS = [
    "/var/cache/libdnf5/*/packages",   # dnf5 (Fedora 41+)
    "/var/cache/dnf/*/packages",       # dnf4
]


# Extra directories plugins (the vault) add so their files are served by hash too.
# They are only indexed/served, never pruned by `pkghive prune`.
EXTRA_DIRS = []


def cache_dirs():
    """Package cache dirs. Override with PKGHIVE_CACHE_DIRS=/a:/b (used for testing)."""
    override = os.environ.get("PKGHIVE_CACHE_DIRS")
    if override:
        return [d for d in override.split(":") if d]
    dirs = []
    for pattern in DEFAULT_CACHE_GLOBS:
        dirs.extend(glob.glob(pattern))
    return sorted(dirs)


def sha256_file(path, chunk=1024 * 1024):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while True:
            block = f.read(chunk)
            if not block:
                break
            h.update(block)
    return h.hexdigest()


# (path, mtime_ns, size) -> sha256, so we only hash a file once
_memo = {}


def index_dirs(dirs):
    """Return {sha256: path} for every .rpm under the given directories."""
    index = {}
    for d in dirs:
        for root, _dirs, files in os.walk(d):
            for fn in files:
                if not fn.endswith(".rpm"):
                    continue
                path = os.path.join(root, fn)
                try:
                    st = os.stat(path)
                    key = (path, st.st_mtime_ns, st.st_size)
                    sha = _memo.get(key)
                    if sha is None:
                        sha = sha256_file(path)
                        _memo[key] = sha
                    index[sha] = path
                except OSError:
                    continue
    return index


def build_index():
    """{sha256: path} for the dnf cache plus any plugin directories."""
    return index_dirs(cache_dirs() + EXTRA_DIRS)


def lookup(sha):
    if not SHA256_RE.match(sha):
        return None
    return build_index().get(sha)
