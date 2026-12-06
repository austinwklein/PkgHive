#!/bin/sh
# Entrypoint for test nodes. ROLE=peer|vault, WARM=1 pre-downloads upgrades into the dnf cache.
set -e
mkdir -p /etc/pkghive
printf '[storage]\nmax_versions = %s\nmax_cache_gb = %s\n' "${MAX_VERSIONS:-3}" "${MAX_CACHE_GB:-20}" > /etc/pkghive/config.toml
grep -q '^keepcache' /etc/dnf/dnf.conf 2>/dev/null || echo 'keepcache=True' >> /etc/dnf/dnf.conf
if [ "${WARM:-0}" = "1" ]; then
  echo "[test] warming dnf cache (downloadonly)..."
  (dnf5 upgrade -y --downloadonly 2>/dev/null || dnf upgrade -y --downloadonly 2>/dev/null || true)
fi
cd /opt/pkghive/src
exec python3 pkghive_node_server.py
