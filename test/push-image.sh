#!/bin/sh
# Build the PkgHive node image and push it to the test registry. Any user can run this, because the
# nodes pull from the registry instead of using one user's local image storage.
#   REGISTRY=host[:port]   default registry.quadrunner-dev.ajklein (through the reverse proxy)
#   INSECURE=1             skip TLS verification (registry on plain HTTP or a certificate this host doesn't trust)
set -e
REPO="$(cd "$(dirname "$0")/.." && pwd)"
REG="${REGISTRY:-registry.quadrunner-dev.ajklein}"
TLS=""; [ "${INSECURE:-0}" = "1" ] && TLS="--tls-verify=false"
podman build -t "$REG/pkghive-node:dev" -f "$REPO/test/Containerfile" "$REPO"
podman push $TLS "$REG/pkghive-node:dev"
echo "Pushed $REG/pkghive-node:dev"
