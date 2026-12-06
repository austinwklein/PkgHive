# PkgHive test hive (Podman quadlets)

Works with quadrunner (drop the files in its quadlet directory) or plain systemd:
copy to `~/.config/containers/systemd/` and `systemctl --user daemon-reload`.

1. Put this repo at `/opt/pkghive` on the server (or edit the `Volume=` lines).
2. Build the node image once: `podman build -t localhost/pkghive-node:dev -f /opt/pkghive/test/Containerfile /opt/pkghive`
3. Start: `systemctl --user start pkghive-node1 pkghive-node2 pkghive-vault pkghive-dashboard`
4. Node 1 and the vault pre-download real Fedora upgrades into their dnf caches (first start is slow).
5. In node 2: `podman exec -it pkghive-node2 python3 /opt/pkghive/src/pkghive_upgrade.py --dry-run`
   should report packages available from node 1 / the vault.
6. Dashboard: http://SERVER:4000 (mock data until the node endpoints exist).

Reset: `systemctl --user stop pkghive-*` then `podman rm -f pkghive-node2` etc. Nothing touches the host's dnf.
Unknowns to verify: multicast between containers on a rootless network, and that dnf reuses files placed in its cache.
