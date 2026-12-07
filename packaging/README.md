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

The private repository is an nginx container plus a one-shot builder, imported in one step:

1. **Quadlets:** Import quadlets → Git, address `https://github.com/austinwklein/PkgHive.git`, branch `hive-prototype`,
   folder `packaging/quadlets`, clone also to `/home/quadrunner/opt/pkghive`. Apply. (Needs Podman 5.2 or newer: the
   builder image is built by `pkghive-rpmbuild.build`, no registry or manual image step.)
2. **Build:** start `pkghive-rpmrepo`, then `pkghive-rpmbuild`. The image is built on the first start; it then clones the
   branch, builds, signs and publishes, then idles so its log stays readable (Restart = build again). The first run also creates the signing key in the `pkghive-gpg` volume.
   After changing `packaging/builder/*`, restart `pkghive-rpmbuild-build.service` to rebuild the image.
3. **Use it on a Fedora machine:**
   `sudo dnf config-manager addrepo --from-repofile=http://quadrunner-dev.ajklein:8090/pkghive.repo`
   then `sudo dnf install pkghive-full` (or `pkghive-core`, `pkghive-server`, `pkghive-dashboard`).

Repository layout: `/f<release>/<arch>/` plus `RPM-GPG-KEY-pkghive` and `pkghive.repo` at the top. Clients on a
Fedora release that has no directory get a 404; build on that release to add it.
