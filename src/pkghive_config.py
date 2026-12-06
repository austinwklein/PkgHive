#!/usr/bin/env python3
"""
PkgHive configuration
---------------------
Settings live in /etc/pkghive/config.toml (override with PKGHIVE_CONFIG).
SETTINGS is the single source of truth: the TUI renders from it and the
other tools read values through get().
"""

import os
import tempfile
import tomllib

CONFIG_PATH = os.environ.get("PKGHIVE_CONFIG", "/etc/pkghive/config.toml")

# kind: int | float | bool | choice
SETTINGS = [
    {"section": "storage", "key": "max_versions", "kind": "int", "default": 3, "min": 1,
     "label": "Versions to keep per package",
     "help": "Older cached RPMs beyond this count are pruned first."},
    {"section": "storage", "key": "max_cache_gb", "kind": "float", "default": 20.0, "min": 0.5,
     "label": "Cache size limit (GB)",
     "help": "When the package cache grows past this, files are evicted (rolling storage)."},
    {"section": "storage", "key": "eviction", "kind": "choice", "default": "oldest",
     "choices": [("Oldest first", "oldest"), ("Largest first", "largest"),
                 ("Least recently used", "lru")],
     "label": "Eviction policy",
     "help": "Which files go first when the cache is over its size limit."},
    {"section": "storage", "key": "min_free_gb", "kind": "float", "default": 5.0, "min": 0.0,
     "label": "Keep disk free (GB)",
     "help": "Also evict when free space on the cache disk drops below this."},
    {"section": "sharing", "key": "port", "kind": "int", "default": 5000, "min": 1024,
     "label": "Node server port",
     "help": "First port to try; the next free one is used if it is busy."},
    {"section": "sharing", "key": "use_peers", "kind": "bool", "default": True,
     "label": "Fetch from LAN peers",
     "help": "Off = `pkghive upgrade` never looks for donors; dnf uses the mirror."},
    {"section": "sharing", "key": "discovery_timeout", "kind": "float", "default": 3.0,
     "min": 0.5, "label": "Discovery time (seconds)",
     "help": "How long to listen for nodes over mDNS."},
]

SECTION_TITLES = {"storage": "Storage", "sharing": "Sharing & Discovery"}


def defaults():
    out = {}
    for s in SETTINGS:
        out.setdefault(s["section"], {})[s["key"]] = s["default"]
    return out


def load(path=None):
    cfg = defaults()
    try:
        with open(path or CONFIG_PATH, "rb") as f:
            data = tomllib.load(f)
    except (OSError, tomllib.TOMLDecodeError):
        return cfg
    for s in SETTINGS:
        val = data.get(s["section"], {}).get(s["key"])
        if val is None:
            continue
        if s["kind"] == "bool" and isinstance(val, bool):
            cfg[s["section"]][s["key"]] = val
        elif s["kind"] in ("int", "float") and isinstance(val, (int, float)) \
                and not isinstance(val, bool):
            cfg[s["section"]][s["key"]] = int(val) if s["kind"] == "int" else float(val)
        elif s["kind"] == "choice" and val in [c[1] for c in s["choices"]]:
            cfg[s["section"]][s["key"]] = val
    return cfg


def get(section, key, path=None):
    return load(path)[section][key]


def _fmt(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, str):
        return '"%s"' % v
    return repr(v)


def save(cfg, path=None):
    path = path or CONFIG_PATH
    os.makedirs(os.path.dirname(path), exist_ok=True)
    lines = ["# Managed by `pkghive settings`\n"]
    for section in SECTION_TITLES:
        lines.append(f"\n[{section}]\n")
        for s in SETTINGS:
            if s["section"] == section:
                lines.append(f"{s['key']} = {_fmt(cfg[section][s['key']])}\n")
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path))
    with os.fdopen(fd, "w") as f:
        f.writelines(lines)
    os.chmod(tmp, 0o644)
    os.replace(tmp, path)
