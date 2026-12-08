#!/usr/bin/env python3
"""
PkgHive node identity, tags and inventory
-----------------------------------------
Everything the node server needs to describe itself to the hive:

- a stable node id (survives restarts, stored in the state dir)
- open key/value tags (os, release, arch detected; anything else from config)
- the list of RPMs it holds, parsed from file names (no arch is hardcoded)
- statically configured peers for networks where mDNS does not reach
"""

import json
import os
import platform
import re
import tempfile
import tomllib
import uuid

import pkghive_config

VERSION = "0.1.0-dev"
STATE_DIR = os.environ.get("PKGHIVE_STATE_DIR", "/var/lib/pkghive")

TAG_KEY_RE = re.compile(r"^[a-z0-9][a-z0-9_.-]{0,31}$")
MAX_TAG_VALUE = 64
DIST_RE = re.compile(r"\.((?:fc|el|eln)\d+)")


# ------------------- identity -------------------

def node_id(state_dir=None):
    """Stable random id. Falls back to a per-process id if the state dir is read-only."""
    state_dir = state_dir or STATE_DIR
    path = os.path.join(state_dir, "node-id")
    try:
        with open(path, "r", encoding="ascii") as f:
            value = f.read().strip()
        if re.fullmatch(r"[0-9a-f]{32}", value):
            return value
    except OSError:
        pass
    value = uuid.uuid4().hex
    try:
        os.makedirs(state_dir, exist_ok=True)
        fd, tmp = tempfile.mkstemp(dir=state_dir)
        with os.fdopen(fd, "w", encoding="ascii") as f:
            f.write(value + "\n")
        os.replace(tmp, path)
    except OSError:
        pass
    return value


# ------------------- tags -------------------

def os_release(path="/etc/os-release"):
    out = {}
    try:
        with open(path, "r", encoding="utf-8") as f:
            for line in f:
                line = line.strip()
                if "=" in line and not line.startswith("#"):
                    k, v = line.split("=", 1)
                    out[k] = v.strip().strip('"')
    except OSError:
        pass
    return out


def _clean_tags(raw):
    tags = {}
    for k, v in raw.items():
        k = str(k).strip().lower()
        v = str(v).strip()
        if TAG_KEY_RE.match(k) and v and len(v) <= MAX_TAG_VALUE:
            tags[k] = v
    return tags


def _config_table(name, path=None):
    try:
        with open(path or pkghive_config.CONFIG_PATH, "rb") as f:
            return tomllib.load(f).get(name, {})
    except (OSError, tomllib.TOMLDecodeError):
        return {}


def tags(config_path=None):
    """Detected tags, overridden by [tags] in the config, then PKGHIVE_TAGS=k=v,k=v."""
    rel = os_release()
    found = {
        "os": rel.get("ID", platform.system().lower()),
        "release": rel.get("VERSION_ID", ""),
        "arch": platform.machine(),
    }
    table = _config_table("tags", config_path)
    if isinstance(table, dict):
        found.update({k: v for k, v in table.items() if isinstance(v, (str, int, float))})
    env = os.environ.get("PKGHIVE_TAGS", "")
    for pair in env.split(","):
        if "=" in pair:
            k, v = pair.split("=", 1)
            found[k] = v
    return _clean_tags(found)


# ------------------- static peers -------------------

def static_peers(config_path=None):
    """[peers] static = ["host:5000", "10.0.0.5"] -> node dicts like mDNS discovery."""
    table = _config_table("peers", config_path)
    entries = table.get("static", []) if isinstance(table, dict) else []
    default_port = pkghive_config.get("sharing", "port", config_path)
    tls = pkghive_config.get("security", "tls", config_path)
    nodes = []
    for entry in entries if isinstance(entries, list) else []:
        host, _, port = str(entry).rpartition(":")
        if not host or not port.isdigit():
            host, port = str(entry), str(default_port)
        nodes.append({"service_name": f"static:{host}:{port}", "node_name": host,
                      "addresses": [host], "port": int(port),
                      "properties": {"static": True, "tls": "1" if tls else ""}, "removed": False})
    return nodes


# ------------------- inventory -------------------

def parse_rpm_filename(filename):
    """name-version-release.arch.rpm -> dict, or None if it does not look like one."""
    if not filename.endswith(".rpm"):
        return None
    stem = filename[:-4]
    stem, _, arch = stem.rpartition(".")
    parts = stem.rsplit("-", 2)
    if len(parts) != 3 or not all(parts) or not arch:
        return None
    name, version, release = parts
    dist = DIST_RE.search(release)
    return {"name": name, "version": version, "release": release, "arch": arch,
            "dist": dist.group(1) if dist else ""}


def repo_of(path):
    """Repo id from .../<repoid>-<hash>/packages/<file>, or ''."""
    parent = os.path.basename(os.path.dirname(os.path.dirname(path)))
    return parent.rsplit("-", 1)[0] if "-" in parent else parent


def inventory(index):
    """index is {sha256: path} from pkghive_cache.build_index()."""
    items = []
    for sha, path in index.items():
        fn = os.path.basename(path)
        try:
            size = os.path.getsize(path)
        except OSError:
            continue
        item = {"sha256": sha, "file": fn, "size": size, "repo": repo_of(path)}
        item.update(parse_rpm_filename(fn) or {})
        items.append(item)
    items.sort(key=lambda i: (i.get("name", i["file"]), i.get("version", ""), i["sha256"]))
    return items


def to_json(obj):
    return json.dumps(obj, separators=(",", ":")).encode()
