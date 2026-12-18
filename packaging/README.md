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

1. **Quadlets (nothing needs to exist on the machine first):** Import quadlets → Git, address
   `https://github.com/austinwklein/PkgHive.git`, branch `main`, folder `packaging/quadlets`. Leave "Also clone or
   update the repository at" empty. Apply. The folder holds the repo server, builder, test client, their volumes and
   `hive.network`. (Needs Podman 5.2 or newer: both images are built straight from GitHub by the `.build` units,
   no checkout, registry or manual image step.)
2. **Build:** start `pkghive-rpmrepo`, then `pkghive-rpmbuild`. The image is built on the first start; it then clones the
   branch, builds, signs and publishes, then idles so its log stays readable (Restart = build again). The first run also creates the signing key in the `pkghive-gpg` volume.
   After changing `packaging/builder/*`, restart `pkghive-rpmbuild-build.service` to rebuild the image.
   Everything follows the `main` branch. To try another branch, change `BRANCH=` in `pkghive-rpmbuild.container` and the
   `#main` at the end of `SetWorkingDirectory=` in both `.build` files, then restart the builder.
3. **Use it on a Fedora machine:**
   `sudo dnf config-manager addrepo --from-repofile=http://quadrunner.ajklein:8090/pkghive.repo`
. **Test client with the dashboard on the reverse proxy:** start `pkghive-client` (its image bakes in the repo, so build the
   repo first). In quadrunner add a route: host `pkghive.quadrunner.ajklein`, unit `pkghive-client.container`,
   port 4000, HTTPS on. The client joins `quadrunner-proxy.network` and sets `PHX_HOST`/`PHX_SCHEME`/`PHX_URL_PORT`.

Repository layout: `/f<release>/<arch>/` plus `RPM-GPG-KEY-pkghive` and `pkghive.repo` at the top. Clients on a
Fedora release that has no directory get a 404; build on that release to add it.

## TLS and the control channel

Nodes talk TLS by default (`[security] tls = true`). Each node makes its own self-signed certificate on first
start (`/var/lib/pkghive/tls/`, needs `openssl`) and advertises its fingerprint over mDNS. There is no certificate
authority: clients pin certificates.

- **Dashboard → core node:** the dashboard trusts exactly the certificate in `PKGHIVE_CORE_CERT`, and sends the
  control token only to that node. This is what protects the control actions.
- **Node → node:** transfers are encrypted and the fingerprint advertised over mDNS is pinned, but mDNS itself is
  unauthenticated, so this does not stop an active attacker on your LAN. Package safety comes from the SHA-256
  from repo metadata and the RPM signature, as before.
- **Control token:** `/etc/pkghive/control-token`, created on install (root only). `sudo pkghive identity` shows the
  certificate fingerprint and token. The packaged dashboard receives it as a systemd credential.
- **Control actions** (`POST /control/<upgrade|warm|prune|refresh|config>` with `Authorization: Bearer <token>`)
  are started from the dashboard's Overview and Settings pages. After 5 wrong tokens in a minute an address is
  blocked for a minute.
- `[security] tls = false` turns TLS off for the whole hive (all nodes must match). The dashboard then refuses to send
  the token unless `PKGHIVE_ALLOW_PLAIN_CONTROL=1`.

## Who may control a node

A dashboard proves who it is with its own ed25519 key. It makes the key on first start and keeps it in a file only
it can read (`/var/lib/pkghive-dashboard/dashboard-key` for the RPM).

- **Same machine:** the dashboard sends the node's local control token along with its first request, and the node
  adds its key at once. After that it signs its requests and the token is no longer used.
- **Another machine:** pick the core in the menu at the top right of the dashboard, confirm its certificate
  fingerprint (compare with `pkghive identity --fingerprint` on that machine) and press **Request access**. The
  request waits until someone with access approves it, in any of these:
  - the node's terminal screen: `pkghive settings`, the Dashboard access card (select a row, `a` approves, `x` denies or removes),
  - `pkghive access` (`list`, `approve KEY`, `deny KEY`, `revoke KEY`; give at least the first 8 characters of the key),
  - another dashboard that already has access (the Access page).
- Keys and requests are kept in `access.json` in the node's state directory (mode 0600). The node re-reads it
  when it changes, so no restart is needed.
- Signed requests carry a timestamp and a one-time number, so a copied request cannot be replayed.

## If the machine's name changes

The name the repository is served under appears in three quadlets; change it in all of them and re-import:
- `pkghive-rpmbuild.container`: `BASEURL=` (written into `pkghive.repo` and the published repo file),
- `pkghive-client.build`: `--build-arg=REPO_BASEURL=`. Inside containers this stays `http://host.containers.internal:8090`: a rootless container cannot reach its own host by the host's LAN name or address, only by that one,
- `pkghive-client.container`: `PHX_HOST=` (the dashboard's public name).
