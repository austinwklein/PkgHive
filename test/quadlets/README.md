# PkgHive test hive (Podman quadlets)

Works with quadrunner (drop the files in its quadlet directory) or plain systemd:
copy to `~/.config/containers/systemd/` and `systemctl --user daemon-reload`.

Images come from a small registry that runs as part of the hive, so no user has to build
images into another user's storage.

1. Put this repo at `/opt/pkghive` on the server (or edit the `Volume=` lines).
2. Create these quadlets first: `hive.network`, `pkghive-registry.container`. Start the registry.
3. Allow plain HTTP to it, once, for the user that runs the containers (the `quadrunner` user under
   quadrunner). Save as `~/.config/containers/registries.conf.d/pkghive.conf`:
   ```
   [[registry]]
   location = "localhost:5050"
   insecure = true
   ```
4. Build and push the node image: `/opt/pkghive/test/push-image.sh` (any user; uses `--tls-verify=false`).
5. Create and start the rest: `pkghive-node1`, `pkghive-node2`, `pkghive-vault`, `pkghive-dashboard`.
   Node 1 and the vault pre-download real Fedora upgrades into their dnf caches (first start is slow).
6. In node 2: `podman exec -it pkghive-node2 python3 /opt/pkghive/src/pkghive_upgrade.py --dry-run`
   should report packages available from node 1 / the vault.
7. Dashboard: http://SERVER:4000 (mock data until the node endpoints exist).

Quadrunner's Registries… setting (host `localhost:5050`, type v2, "http") lets its New page search this
registry. It does not change how Podman pulls; step 3 is what lets Podman pull over HTTP.

Reset: stop the `pkghive-*` units and `podman rm -f` the nodes. Nothing touches the host's dnf.
Unknowns to verify: multicast between containers on a rootless network, and that dnf reuses files
placed in its cache.
