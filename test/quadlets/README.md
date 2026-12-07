# PkgHive test hive (Podman quadlets)

Everything below is done in the quadrunner GUI. Nothing needs a terminal.

The repo is checked out to `/home/quadrunner/opt/pkghive` (a folder the quadrunner user owns, so no root is needed)
and mounted into the containers at `/opt/pkghive`.

1. **Registry:** Settings → Registries → Create a local registry. Name it `pkghive-registry`, publish it through the
   proxy as `registry` (reachable as `https://registry.<host>.<suffix>`).
2. **Trust:** Reverse proxy → trusting quadrunner's certificate authority → install for Podman (no root) and check
   that the registry shows as trusted.
3. **Image:** Images → Build from a Containerfile → Git:
   address `https://github.com/austinwklein/PkgHive.git`, branch `hive-prototype`, Containerfile `test/Containerfile`,
   name `pkghive-node`, tag `dev`, push to the registry when done.
4. **Hive:** Import quadlets → Git: same address and branch, folder `test/quadlets`, also clone to
   `/home/quadrunner/opt/pkghive`. Untick `pkghive-registry.container` (you already created it in step 1). Apply.
   Node 1 and the vault pre-download real Fedora upgrades into their dnf caches, so their first start is slow.
5. **Try it:** run `python3 /opt/pkghive/src/pkghive_upgrade.py --dry-run` in `pkghive-node2` (its terminal or the
   container's exec in quadrunner, once that exists). It should report packages available from node 1 / the vault.
6. Dashboard: `http://<host>:4000`. It reads node 1 (`PKGHIVE_CORE_URL`) and shows its peers, stats, upgrades and
   config. If node 1 is down it says so and shows demo data. Run `pkghive upgrade` on a node (step 5, without `--dry-run`)
   and the transfer shows up in Overview within a few seconds. Each node keeps its id and counters in a named volume.

Unknowns to verify: multicast between containers on a rootless network, and that dnf reuses files placed in its cache.

`push-image.sh` is only a fallback for building and pushing from a terminal.
