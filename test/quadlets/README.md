# PkgHive test hive (Podman quadlets)

Works with quadrunner (drop the files in its quadlet directory) or plain systemd:
copy to `~/.config/containers/systemd/` and `systemctl --user daemon-reload`.

Images come from a small registry that runs as part of the hive, so no user has to build
images into another user's storage.

1. Put this repo at `/opt/pkghive` on the server (or edit the `Volume=` lines).
2. Create these quadlets first: `hive.network`, `pkghive-registry.container`. Start the registry.
3. Publish it in quadrunner's reverse proxy (hostname `registry`, container `pkghive-registry`) so it is reachable as
   `https://registry.quadrunner-dev.ajklein`. Caddy has no upload size limit by default, so image layers are fine.
   The proxy's certificates come from quadrunner's private CA, so trust that CA on the server once:
   download it (Reverse proxy page → "Download the CA certificate", or `/api/proxy/ca.crt`), then
   `sudo cp quadrunner-local-ca.crt /etc/pki/ca-trust/source/anchors/ && sudo update-ca-trust`.
   Check: `curl -i https://registry.quadrunner-dev.ajklein/v2/` returns 200 and `{}` with no certificate warning.
   (Only if the proxy served plain HTTP would you need quadrunner's Registries HTTP option and `INSECURE=1` below.)
4. Build and push the node image: `/opt/pkghive/test/push-image.sh` (any user; add `INSECURE=1` if the proxy is plain HTTP).
5. Create and start the rest: `pkghive-node1`, `pkghive-node2`, `pkghive-vault`, `pkghive-dashboard`.
   Node 1 and the vault pre-download real Fedora upgrades into their dnf caches (first start is slow).
6. In node 2: `podman exec -it pkghive-node2 python3 /opt/pkghive/src/pkghive_upgrade.py --dry-run`
   should report packages available from node 1 / the vault.
7. Dashboard: http://SERVER:4000 (mock data until the node endpoints exist).


Reset: stop the `pkghive-*` units and `podman rm -f` the nodes. Nothing touches the host's dnf.
Unknowns to verify: multicast between containers on a rootless network, and that dnf reuses files
placed in its cache.
