#!/usr/bin/env python3
"""
PkgHive configuration
---------------------
Settings live in /etc/pkghive/config.toml (override with PKGHIVE_CONFIG).
SETTINGS is the single source of truth: the TUI renders from it and the
other tools read values through get().
"""

import json
import os
import tempfile
import tomllib

CONFIG_PATH = os.environ.get("PKGHIVE_CONFIG", "/etc/pkghive/config.toml")

# kind: int | float | bool | choice | text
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
    {"section": "sharing", "key": "serve", "kind": "bool", "default": True,
     "label": "Serve my cache to peers",
     "help": "Off = this node still fetches from peers but never lets others download from it."},
    {"section": "sharing", "key": "use_peers", "kind": "bool", "default": True,
     "label": "Fetch from LAN peers",
     "help": "Off = `pkghive upgrade` never looks for donors; dnf uses the mirror."},
    {"section": "sharing", "key": "discovery_timeout", "kind": "float", "default": 3.0,
     "min": 0.5, "label": "Discovery time (seconds)",
     "help": "How long to listen for nodes over mDNS."},
    {"section": "security", "key": "tls", "kind": "bool", "default": True,
     "label": "Encrypt node traffic (TLS)",
     "help": "Each node makes its own certificate. Off = plain HTTP; all nodes in a hive should match. Restart to apply."},
    {"section": "warming", "key": "enabled", "kind": "bool", "default": False,
     "label": "Warm the cache on a schedule",
     "help": "Pre-download pending upgrades so `dnf upgrade` finds them locally."},
    {"section": "warming", "key": "schedule", "kind": "text", "default": "0 3 * * *",
     "label": "Schedule (cron)",
     "help": "Five fields: minute hour day-of-month month weekday. Default: 03:00 daily."},
    {"section": "warming", "key": "use_mirror", "kind": "bool", "default": True,
     "label": "Download the rest from the mirror",
     "help": "Peers are asked first. Off = only copy what peers already hold."},
    {"section": "vault", "key": "enabled", "kind": "bool", "default": False,
     "label": "Run the Vault plugin",
     "help": "Keep older package versions for the whole hive. Use on an always-on server."},
    {"section": "vault", "key": "versions", "kind": "int", "default": 8, "min": 1,
     "label": "Versions kept per package",
     "help": "The vault keeps this many versions back, not just the latest."},
    {"section": "vault", "key": "max_gb", "kind": "float", "default": 1000.0, "min": 1.0,
     "label": "Vault storage limit (GB)",
     "help": "Oldest versions roll off first once this is full."},
    {"section": "vault", "key": "fill_peers", "kind": "bool", "default": True,
     "label": "Fill from peers",
     "help": "Copy verified packages that other nodes hold."},
    {"section": "vault", "key": "interval_s", "kind": "int", "default": 300, "min": 30,
     "label": "Check peers every (seconds)",
     "help": "How often the vault asks peers for new packages."},
    {"section": "vault", "key": "verify", "kind": "choice", "default": "rpm",
     "choices": [("RPM signature", "rpm"), ("Hash only", "none")],
     "label": "Verify before storing",
     "help": "rpm = reject files whose GPG signature is not trusted by this machine."},
]

SECTION_TITLES = {"storage": "Storage", "sharing": "Sharing & Discovery",
                  "security": "Security",
                  "warming": "Cache warming",
                  "vault": "Vault (archive plugin)"}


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
        elif s["kind"] == "text" and isinstance(val, str) and val.strip():
            cfg[s["section"]][s["key"]] = val.strip()
        elif s["kind"] == "choice" and val in [c[1] for c in s["choices"]]:
            cfg[s["section"]][s["key"]] = val
    return cfg


def get(section, key, path=None):
    return load(path)[section][key]


def _fmt(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, str):
        return json.dumps(v)  # JSON string escapes are valid TOML
    return repr(v)


def _toml_value(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return repr(v)
    if isinstance(v, list):
        return "[" + ", ".join(_toml_value(x) for x in v) + "]"
    return json.dumps(str(v))  # JSON string escapes are valid TOML


def _extras(path):
    """Tables the TUI does not manage ([tags], [peers], [vault_keep]...), as TOML
    lines, so saving settings never deletes them."""
    try:
        with open(path, "rb") as f:
            data = tomllib.load(f)
    except (OSError, tomllib.TOMLDecodeError):
        return []
    lines = []
    for section, table in data.items():
        if section in SECTION_TITLES or not isinstance(table, dict):
            continue
        rows = [(k, v) for k, v in table.items() if not isinstance(v, dict)]
        if rows:
            lines.append(f"\n[{json.dumps(section)}]\n")
            lines.extend(f"{json.dumps(k)} = {_toml_value(v)}\n" for k, v in rows)
    return lines


def save(cfg, path=None):
    path = path or CONFIG_PATH
    os.makedirs(os.path.dirname(path), exist_ok=True)
    lines = ["# Managed by `pkghive settings`\n"]
    for section in SECTION_TITLES:
        lines.append(f"\n[{section}]\n")
        for s in SETTINGS:
            if s["section"] == section:
                lines.append(f"{s['key']} = {_fmt(cfg[section][s['key']])}\n")
    lines.extend(_extras(path))
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path))
    with os.fdopen(fd, "w") as f:
        f.writelines(lines)
    os.chmod(tmp, 0o644)
    os.replace(tmp, path)
