#!/usr/bin/env python3
"""
PkgHive prune
-------------
Rolling storage for the dnf package cache, driven by the TUI settings:
  1. keep only the newest `max_versions` files per package name
  2. while the cache is over `max_cache_gb`, or free disk is under
     `min_free_gb`, evict files using the `eviction` policy
"""

import argparse
import os
import re
import shutil

import pkghive_cache
import pkghive_config

GB = 1024 ** 3
NAME_RE = re.compile(r"^(?P<name>.+)-[^-]+-[^-]+\.[^.]+\.rpm$")


def scan():
    files = []
    for d in pkghive_cache.cache_dirs():
        for root, _dirs, names in os.walk(d):
            for fn in names:
                m = NAME_RE.match(fn)
                if not m:
                    continue
                p = os.path.join(root, fn)
                try:
                    st = os.stat(p)
                except OSError:
                    continue
                files.append({"path": p, "name": m.group("name"), "size": st.st_size,
                              "mtime": st.st_mtime, "atime": max(st.st_atime, st.st_mtime)})
    return files


def plan(files, cfg, free_bytes):
    """Return the list of files to delete."""
    doomed = []
    by_name = {}
    for f in files:
        by_name.setdefault(f["name"], []).append(f)
    for group in by_name.values():
        group.sort(key=lambda f: f["mtime"], reverse=True)
        doomed.extend(group[cfg["storage"]["max_versions"]:])

    gone = {f["path"] for f in doomed}
    remaining = [f for f in files if f["path"] not in gone]
    total = sum(f["size"] for f in remaining)
    limit = cfg["storage"]["max_cache_gb"] * GB
    min_free = cfg["storage"]["min_free_gb"] * GB
    free = free_bytes + sum(f["size"] for f in doomed)

    policy = cfg["storage"]["eviction"]
    key = {"oldest": lambda f: f["mtime"],
           "lru": lambda f: f["atime"],
           "largest": lambda f: -f["size"]}[policy]
    remaining.sort(key=key)
    while remaining and (total > limit or free < min_free):
        f = remaining.pop(0)
        doomed.append(f)
        total -= f["size"]
        free += f["size"]
    return doomed


def run(dry_run=False, log=print):
    """Prune the cache once. Returns {"files": n, "bytes": freed}."""
    cfg = pkghive_config.load()
    dirs = pkghive_cache.cache_dirs()
    if not dirs:
        log("No dnf package cache found. Nothing to prune.")
        return {"files": 0, "bytes": 0}
    files = scan()
    doomed = plan(files, cfg, shutil.disk_usage(dirs[0]).free)
    removed = freed = 0
    for f in doomed:
        log(f"{'would remove' if dry_run else 'removing'} {f['path']} "
            f"({f['size'] / 1024 ** 2:.1f} MB)")
        if dry_run:
            continue
        try:
            os.unlink(f["path"])
            removed += 1
            freed += f["size"]
        except OSError as e:
            log(f"  ! {e}")
    if dry_run:
        removed, freed = len(doomed), sum(f["size"] for f in doomed)
    return {"files": removed, "bytes": freed}


def main():
    ap = argparse.ArgumentParser(description="pkghive prune")
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()
    res = run(args.dry_run)
    print(f"{res['files']} file(s), {res['bytes'] / GB:.2f} GB {'would be ' if args.dry_run else ''}freed.")


if __name__ == "__main__":
    main()
