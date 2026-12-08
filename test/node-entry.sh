#!/bin/sh
# Entrypoint for test nodes. ROLE=peer|vault, WARM=1 pre-downloads upgrades into the dnf cache.
set -e
mkdir -p /etc/pkghive
printf '[storage]\nmax_versions = %s\nmax_cache_gb = %s\n' "${MAX_VERSIONS:-3}" "${MAX_CACHE_GB:-20}" > /etc/pkghive/config.toml
if [ "${ROLE:-peer}" = "vault" ]; then
  # Test vault: plugin on, trust nothing it cannot hash; signatures are checked unless VAULT_VERIFY=none
  printf '\n[vault]\nenabled = true\nversions = %s\ninterval_s = 60\nverify = "%s"\n' "${MAX_VERSIONS:-8}" "${VAULT_VERIFY:-rpm}" >> /etc/pkghive/config.toml
fi
grep -q '^keepcache' /etc/dnf/dnf.conf 2>/dev/null || echo 'keepcache=True' >> /etc/dnf/dnf.conf
# The image may predate zchunk support; pkghive needs unzck to read repo metadata
command -v unzck >/dev/null 2>&1 || (dnf5 install -y zchunk || dnf install -y zchunk) >/dev/null 2>&1 || echo "[test] could not install zchunk"
command -v openssl >/dev/null 2>&1 || (dnf5 install -y openssl || dnf install -y openssl) >/dev/null 2>&1 || echo "[test] could not install openssl (TLS will be off)"
if [ "${WARM:-0}" = "1" ]; then
  echo "[test] warming dnf cache (downloadonly)..."
  (dnf5 upgrade -y --downloadonly 2>/dev/null || dnf upgrade -y --downloadonly 2>/dev/null || true)
fi
cd /opt/pkghive/src
exec python3 pkghive_node_server.py
