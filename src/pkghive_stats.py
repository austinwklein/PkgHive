#!/usr/bin/env python3
"""
PkgHive stats
-------------
Small persistent counters the dashboard reads through /status:

  totals   served_bytes/served_count   what this node sent to peers
           peer_bytes/peer_count       what this node got from peers (downloads saved)
           fallback_count              upgrades left for the mirror
           rejected_count              files discarded (bad hash/signature)
  days     {"YYYY-MM-DD": bytes} of peer downloads, for the savings chart
  events   the last EVENT_LIMIT things that happened

Stored as JSON in the state dir. The node server (serving) and `pkghive
upgrade` (fetching) both write it, so writes are atomic (temp file + rename);
a lost update between the two processes only costs a counter tick.
"""

import json
import os
import tempfile
import threading
import time

import pkghive_node_info as info_mod

EVENT_LIMIT = 50
DAY_LIMIT = 400
_lock = threading.Lock()

EMPTY_TOTALS = {"served_bytes": 0, "served_count": 0, "peer_bytes": 0,
                "peer_count": 0, "fallback_count": 0, "rejected_count": 0}


def _path(state_dir=None):
    return os.path.join(state_dir or info_mod.STATE_DIR, "stats.json")


def load(state_dir=None):
    try:
        with open(_path(state_dir), "r", encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError):
        data = {}
    totals = dict(EMPTY_TOTALS)
    if isinstance(data.get("totals"), dict):
        totals.update({k: v for k, v in data["totals"].items()
                       if k in totals and isinstance(v, (int, float))})
    days = data.get("days") if isinstance(data.get("days"), dict) else {}
    events = data.get("events") if isinstance(data.get("events"), list) else []
    return {"totals": totals, "days": days, "events": events}


def _save(data, state_dir=None):
    path = _path(state_dir)
    try:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path))
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(data, f, separators=(",", ":"))
        os.replace(tmp, path)
    except OSError:
        pass  # stats are best effort, never break a transfer over them


def record(kind, pkg="", route="", sha="", size=0, tag="", state_dir=None, now=None):
    """kind: served | peer | fallback | rejected"""
    now = now or time.time()
    with _lock:
        data = load(state_dir)
        t = data["totals"]
        if kind == "served":
            t["served_bytes"] += size
            t["served_count"] += 1
        elif kind == "peer":
            t["peer_bytes"] += size
            t["peer_count"] += 1
            day = time.strftime("%Y-%m-%d", time.gmtime(now))
            data["days"][day] = data["days"].get(day, 0) + size
            if len(data["days"]) > DAY_LIMIT:
                for old in sorted(data["days"])[:len(data["days"]) - DAY_LIMIT]:
                    del data["days"][old]
        elif kind == "fallback":
            t["fallback_count"] += 1
        elif kind == "rejected":
            t["rejected_count"] += 1
        else:
            return
        # Serving a package is routine; keep the event feed to things a person cares about
        if kind != "served":
            data["events"].append({"t": int(now), "kind": kind, "pkg": pkg, "route": route,
                                   "sha": sha[:12], "size": size, "tag": tag})
            data["events"] = data["events"][-EVENT_LIMIT:]
        _save(data, state_dir)


def summary(state_dir=None, event_limit=20):
    data = load(state_dir)
    return {"totals": data["totals"], "days": data["days"],
            "events": data["events"][-event_limit:][::-1]}
