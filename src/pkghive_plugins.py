#!/usr/bin/env python3
"""
PkgHive plugins
---------------
Core is always on. Optional plugins (today: vault) run inside the same node
process, so they require a co-located core by construction.

A plugin is a class with:
    name                      short id, e.g. "vault"
    start(ctx)                begin background work (must not block)
    stop()                    stop it
    status() -> dict          shown under /status and by the dashboard
    handle_get(path) -> obj|None   JSON for GET <path>, or None if not ours

`ctx` is a dict: {"id", "name", "tags", "peers": callable -> list of peer dicts}.
Plugins never touch the HTTP server directly.
"""

import os

import pkghive_config


def enabled_names():
    """Plugins to run: [vault] enabled = true in the config, or PKGHIVE_PLUGINS=vault,..."""
    names = []
    if pkghive_config.get("vault", "enabled"):
        names.append("vault")
    for n in os.environ.get("PKGHIVE_PLUGINS", "").split(","):
        n = n.strip()
        if n and n not in names:
            names.append(n)
    return names


def load(names=None):
    """Instantiate the enabled plugins. Unknown names are reported and skipped."""
    plugins = []
    for name in enabled_names() if names is None else names:
        if name == "vault":
            try:
                import pkghive_vault
            except ImportError:
                print("[plugins] vault is enabled but not installed "
                      "(dnf install pkghive-plugin-vault), skipping", flush=True)
                continue
            plugins.append(pkghive_vault.VaultPlugin())
        else:
            print(f"[plugins] unknown plugin '{name}', skipping", flush=True)
    return plugins
