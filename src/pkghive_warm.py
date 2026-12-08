#!/usr/bin/env python3
"""
PkgHive cache warming
---------------------
On a cron schedule, pre-download pending upgrades into dnf's package cache so a
later `dnf upgrade` finds everything locally. Peers are asked first (hash
checked against the repo metadata); what no peer holds is fetched from the
mirror by `dnf upgrade --downloadonly` (dnf checks signatures itself).

next_run() / parse() are pure so they can be tested without dnf or a network.
"""

import datetime as dt
import os
import shutil
import subprocess
import threading
import time

import pkghive_cache
import pkghive_config
import pkghive_stats

GB = 1024 ** 3
FIELDS = [("minute", 0, 59), ("hour", 0, 23), ("day", 1, 31), ("month", 1, 12), ("weekday", 0, 7)]

# Read by the node's /status
STATE = {"state": "idle", "last": None, "error": None}


def _field(text, name, lo, hi):
    out = set()
    for part in text.split(","):
        step = 1
        if "/" in part:
            part, s = part.split("/", 1)
            if not s.isdigit() or int(s) < 1:
                raise ValueError(f"{name}: bad step '{s}'")
            step = int(s)
        if part == "":
            raise ValueError(f"{name}: empty value")
        if part == "*":
            a, b = lo, hi
        elif "-" in part:
            x, y = part.split("-", 1)
            if not (x.isdigit() and y.isdigit()):
                raise ValueError(f"{name}: bad range '{part}'")
            a, b = int(x), int(y)
        elif part.isdigit():
            a = int(part)
            b = hi if step > 1 else a
        else:
            raise ValueError(f"{name}: unexpected '{part}'")
        if a < lo or b > hi or a > b:
            raise ValueError(f"{name}: {part} is outside {lo}-{hi}")
        out.update(range(a, b + 1, step))
    if name == "weekday":
        out = {0 if v == 7 else v for v in out}
    return out


def parse(cron):
    """Five-field cron -> dict of sets (+ whether day / weekday were restricted)."""
    parts = str(cron).split()
    if len(parts) != 5:
        raise ValueError("need 5 fields: minute hour day month weekday")
    sets = {name: _field(p, name, lo, hi) for p, (name, lo, hi) in zip(parts, FIELDS)}
    sets["day_any"] = parts[2].startswith("*")
    sets["wd_any"] = parts[4].startswith("*")
    return sets


def _day_ok(c, d):
    dom = d.day in c["day"]
    wd = (d.weekday() + 1) % 7 in c["weekday"]  # cron: Sunday = 0
    if c["day_any"] or c["wd_any"]:
        return dom and wd
    return dom or wd  # classic cron: both restricted means either may match


def next_run(cron, after):
    """First time strictly after `after` (a datetime) that matches the schedule."""
    c = parse(cron)
    t = after.replace(second=0, microsecond=0) + dt.timedelta(minutes=1)
    limit = t + dt.timedelta(days=366 * 5)
    while t < limit:
        if t.month not in c["month"] or not _day_ok(c, t):
            t = (t + dt.timedelta(days=1)).replace(hour=0, minute=0)
            continue
        if t.hour not in c["hour"]:
            t = (t + dt.timedelta(hours=1)).replace(minute=0)
            continue
        if t.minute not in c["minute"]:
            t += dt.timedelta(minutes=1)
            continue
        return t
    raise ValueError("schedule never matches")


def run_once(nodes, cfg=None):
    """One warming pass. Returns a summary dict; never raises for network problems."""
    import pkghive_upgrade  # imported late: it pulls in zeroconf discovery helpers
    cfg = cfg or pkghive_config.load()
    summary = {"at": int(time.time()), "cached": 0, "peer": 0, "mirror": 0, "failed": 0,
               "bytes": 0, "error": None}
    free = shutil.disk_usage((pkghive_cache.cache_dirs() or ["/"])[0]).free
    if free < cfg["storage"]["min_free_gb"] * GB:
        summary["error"] = "skipped: free disk space is below the configured minimum"
        return summary
    rows = pkghive_upgrade.plan(nodes if cfg["sharing"]["use_peers"] else [])
    left = 0
    for r in rows:
        label = f"{r['name']}-{r['version']}-{r['release']}.{r['arch']}"
        if r["state"] == "cached":
            summary["cached"] += 1
        elif r["state"] == "peer":
            url = f"{r['donor']}/blob/{r['sha256']}"
            res = pkghive_upgrade.download_verified(url, r["sha256"], r["_dir"], r["_file"], r.get("_fp"))
            if res == "ok":
                size = os.path.getsize(os.path.join(r["_dir"], r["_file"]))
                summary["peer"] += 1
                summary["bytes"] += size
                pkghive_stats.record("peer", pkg=label, route=f"{r['donor'].split('//')[-1]} → this node (warmed)",
                                     sha=r["sha256"], size=size, tag=r["repo"])
            else:
                left += 1
                if res == "mismatch":
                    pkghive_stats.record("rejected", pkg=label, route="hash mismatch, discarded",
                                         sha=r["sha256"], tag=r["repo"])
        else:
            left += 1
    if left and cfg["warming"]["use_mirror"]:
        dnf = pkghive_upgrade.dnf_bin()
        p = subprocess.run([dnf, "upgrade", "--downloadonly", "-y"], capture_output=True, text=True)
        if p.returncode == 0:
            summary["mirror"] = left
        else:
            summary["failed"] = left
            summary["error"] = (p.stderr or p.stdout).strip()[-300:]
    elif left:
        summary["failed"] = left
    return summary


def warm_loop(get_nodes, sleep=time.sleep, now=dt.datetime.now):
    """Thread body: re-reads the config every cycle so settings apply without a restart."""
    while True:
        cfg = pkghive_config.load()
        w = cfg["warming"]
        if not w["enabled"]:
            STATE.update(state="off", next=None)
            sleep(30)
            continue
        try:
            due = next_run(w["schedule"], now())
        except ValueError as e:
            STATE.update(state="error", error=f"schedule: {e}", next=None)
            sleep(60)
            continue
        STATE.update(state="waiting", error=None, next=int(due.timestamp()))
        while now() < due:
            sleep(min(30, max(1, (due - now()).total_seconds())))
            c = pkghive_config.load()["warming"]
            if not c["enabled"] or c["schedule"] != w["schedule"]:
                break
        else:
            STATE.update(state="running")
            try:
                STATE.update(last=run_once(get_nodes(), cfg), error=None)
            except (Exception, SystemExit) as e:
                STATE.update(error=str(e)[:300])
            STATE.update(state="waiting")


def status():
    return dict(STATE)


def start(get_nodes):
    threading.Thread(target=warm_loop, args=(get_nodes,), daemon=True, name="warming").start()
