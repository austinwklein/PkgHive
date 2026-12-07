# PkgHive RPM packaging and private repository

Packages (one spec, `packaging/pkghive.spec`):

| Package | What it is |
| --- | --- |
| `pkghive-core` | the node and the `pkghive` command |
| `pkghive-plugin-vault` | Vault archive (needs core) |
| `pkghive-plugin-dashboard` | web UI, an Elixir release using the system Erlang (needs core) |
| `pkghive-server` | core + vault, vault switched on |
| `pkghive-dashboard` | core + dashboard |
| `pkghive-full` | everything |

The private repository is two containers plus one image, all driven from the quadrunner GUI:

1. **Image:** Images → Build from a Containerfile → Git. Address `https://github.com/austinwklein/PkgHive.git`,
   branch `hive-prototype`, Containerfile `packaging/builder/Containerfile`, name `pkghive-rpmbuild`, tag `dev`,
   push to your registry.
2. **Quadlets:** Import quadlets → Git, same address and branch, folder `packaging/quadlets`. Apply.
   This creates `pkghive-rpmrepo` (nginx, port 8090) and `pkghive-rpmbuild` (does nothing until started).
3. **Build:** start `pkghive-rpmbuild`. It clones the branch, builds, signs, publishes and exits. Read its log.
   The first run also creates the signing key in the `pkghive-gpg` volume.
4. **Use it on a Fedora machine:**
   `sudo dnf config-manager addrepo --from-repofile=http://quadrunner-dev.ajklein:8090/pkghive.repo`
   then `sudo dnf install pkghive-full` (or `pkghive-core`, `pkghive-server`, `pkghive-dashboard`).

Repository layout: `/f<release>/<arch>/` plus `RPM-GPG-KEY-pkghive` and `pkghive.repo` at the top. Clients on a
Fedora release that has no directory get a 404; build on that release to add it.
