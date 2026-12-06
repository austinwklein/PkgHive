#!/bin/sh
# Build the PkgHive node image and push it to the test registry. Run from anywhere; any user works,
# because the nodes pull from the registry instead of using this user's local image storage.
set -e
REPO="$(cd "$(dirname "$0")/.." && pwd)"
REG="${REGISTRY:-localhost:5050}"
podman build -t "$REG/pkghive-node:dev" -f "$REPO/test/Containerfile" "$REPO"
podman push --tls-verify=false "$REG/pkghive-node:dev"
echo "Pushed $REG/pkghive-node:dev"
