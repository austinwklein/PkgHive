#!/usr/bin/env python3
"""
PkgHive upgrade
---------------
1. Ask dnf which packages have upgrades (dnf stays the source of truth).
2. Read the expected SHA-256 for each from the repo metadata dnf already
   downloaded (primary.xml), never from a peer.
3. Ask PkgHive nodes on the LAN whether they hold a file with that hash.
4. Download from a donor, verify the hash while streaming, and drop the RPM
   into dnf's package cache so `dnf upgrade` reuses it instead of the mirror.

Anything missing or failing verification is simply left for dnf to fetch.
"""

import argparse
import bz2
import glob
import gzip
import hashlib
import lzma
import os
import shutil
import subprocess
import sys
import tempfile
import urllib.request
import xml.etree.ElementTree as ET

import pkghive_cache
import pkghive_config
import pkghive_node_info
import pkghive_stats
import pkghive_tls
from pkghive_node_search import discover

NS = {"c": "http://linux.duke.edu/metadata/common",
      "r": "http://linux.duke.edu/metadata/rpm"}
CACHE_ROOTS = ["/var/cache/libdnf5", "/var/cache/dnf"]
# Reasons metadata could not be read (e.g. unzck missing); shown by the node and the dashboard
WARNINGS = []


def dnf_bin():
    for name in ("dnf5", "dnf"):
        if shutil.which(name):
            return name
    sys.exit("dnf not found")


def list_upgrades():
    """Return [(name, epoch, version, release, arch, repoid)] from dnf.

    dnf5 calls the repo tag %{repoid}; dnf4 calls it %{reponame}. Try the first, fall back to the
    second. The line ending is a real newline so it works whether or not dnf expands "\\n".
    """
    last_err = ""
    for repo_tag in ("repoid", "reponame"):
        qf = "%{name}|%{epoch}|%{version}|%{release}|%{arch}|%{" + repo_tag + "}\n"
        out = subprocess.run([dnf_bin(), "repoquery", "--upgrades", "-q", "--queryformat", qf],
                             capture_output=True, text=True)
        if out.returncode != 0:
            last_err = out.stderr or out.stdout
            continue
        rows = []
        for line in out.stdout.splitlines():
            parts = line.strip().split("|")
            if len(parts) == 6:
                rows.append(tuple(parts))
        return rows
    sys.exit(f"dnf repoquery failed:\n{last_err}")


class _Zck:
    """Decompress a zchunk file with `unzck` (from the zchunk package)."""
    def __init__(self, path):
        if not shutil.which("unzck"):
            raise RuntimeError("unzck not found (install the zchunk package)")
        self.tmp = tempfile.TemporaryDirectory()
        link = os.path.join(self.tmp.name, "primary.xml.zck")
        os.symlink(path, link)
        subprocess.run(["unzck", link], check=True, cwd=self.tmp.name,
                       stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        self.f = open(os.path.join(self.tmp.name, "primary.xml"), "rb")

    def read(self, n=-1):
        return self.f.read(n)

    def __enter__(self):
        return self

    def __exit__(self, *a):
        self.f.close()
        self.tmp.cleanup()


def open_metadata(path):
    if path.endswith(".zck"):
        return _Zck(path)
    if path.endswith(".gz"):
        return gzip.open(path, "rb")
    if path.endswith(".bz2"):
        return bz2.open(path, "rb")
    if path.endswith(".xz"):
        return lzma.open(path, "rb")
    if path.endswith(".zst"):
        proc = subprocess.Popen(["zstd", "-dc", path], stdout=subprocess.PIPE)
        return proc.stdout
    if path.endswith(".xml"):
        return open(path, "rb")
    return None  # unknown format: skip rather than crash


def repo_dirs(repoid):
    dirs = []
    for root in CACHE_ROOTS:
        dirs.extend(glob.glob(os.path.join(root, f"{repoid}-*")))
    return sorted(dirs, key=os.path.getmtime, reverse=True)


def load_checksums(repoid, wanted=None):
    """{(name, epoch, ver, rel, arch): (sha256, rpm_basename, packages_dir)}

    `wanted` (a set of keys) lets us stop reading once all are found."""
    result = {}
    for d in repo_dirs(repoid):
        for primary in glob.glob(os.path.join(d, "repodata", "*primary.xml*")):
            try:
                f = open_metadata(primary)
                if f is None:
                    continue
                with f:
                    for _ev, el in ET.iterparse(f):
                        if el.tag != "{%s}package" % NS["c"]:
                            continue
                        ver = el.find("c:version", NS)
                        csum = el.find("c:checksum", NS)
                        loc = el.find("c:location", NS)
                        if ver is not None and csum is not None and loc is not None \
                                and csum.get("type") == "sha256":
                            key = (el.findtext("c:name", namespaces=NS),
                                   ver.get("epoch", "0"), ver.get("ver"), ver.get("rel"),
                                   el.findtext("c:arch", namespaces=NS))
                            result[key] = (csum.text.strip(),
                                           os.path.basename(loc.get("href")),
                                           os.path.join(d, "packages"))
                        el.clear()
                        if wanted and wanted <= result.keys():
                            return result
            except (OSError, RuntimeError, subprocess.CalledProcessError,
                    ET.ParseError) as e:
                msg = f"cannot read {os.path.basename(primary)}: {e}"
                WARNINGS.append(msg)
                print(f"  ({msg})", file=sys.stderr)
    return result


def find_donor(sha, nodes):
    """First node that holds the file: (url, fingerprint_to_pin) or (None, None)."""
    for n in nodes:
        for addr in n["addresses"]:
            base, fp = pkghive_tls.node_target(n, addr)
            url = f"{base}/blob/{sha}"
            try:
                with pkghive_tls.open_url(url, fp, method="HEAD", timeout=2) as r:
                    if r.status == 200:
                        return url, fp
            except Exception:
                continue
    return None, None


def download_verified(url, sha, dest_dir, filename, fp=None):
    # returns "ok", "mismatch" (hash did not match) or "failed" (network/disk)
    """Stream to a temp file, verify SHA-256, then atomically move into place."""
    os.makedirs(dest_dir, exist_ok=True)
    final = os.path.join(dest_dir, filename)
    tmp = final + ".pkghive-part"
    h = hashlib.sha256()
    try:
        with pkghive_tls.open_url(url, fp, timeout=10) as r, open(tmp, "wb") as f:
            while True:
                block = r.read(1024 * 1024)
                if not block:
                    break
                h.update(block)
                f.write(block)
        if h.hexdigest() != sha:
            print(f"    ! hash mismatch from donor, discarding")
            os.unlink(tmp)
            return "mismatch"
        os.chmod(tmp, 0o644)
        os.replace(tmp, final)
        return "ok"
    except Exception as e:
        print(f"    ! download failed: {e}")
        if os.path.exists(tmp):
            os.unlink(tmp)
        return "failed"


def plan(nodes, local=None):
    """Pending upgrades and where each could come from. Downloads nothing.

    state: "cached" (already in the dnf cache), "peer" (a donor holds the hash),
    "mirror" (no donor, or no checksum known: dnf will fetch it)."""
    del WARNINGS[:]
    upgrades = list_upgrades()
    checksums = {}
    for repoid in {u[5] for u in upgrades}:
        wanted = {(n, e or "0", v, r, a) for n, e, v, r, a, rid in upgrades if rid == repoid}
        checksums.update(load_checksums(repoid, wanted))
    local = pkghive_cache.build_index() if local is None else local
    rows = []
    for name, epoch, ver, rel, arch, repoid in upgrades:
        row = {"name": name, "version": ver, "release": rel, "arch": arch, "repo": repoid,
               "sha256": None, "state": "mirror", "donor": None}
        entry = checksums.get((name, epoch or "0", ver, rel, arch))
        if entry:
            sha = entry[0]
            row["sha256"] = sha
            row["_file"], row["_dir"] = entry[1], entry[2]  # internal; stripped before serving
            if sha in local:
                row["state"] = "cached"
            else:
                url, fp = find_donor(sha, nodes)
                if url:
                    row["state"], row["donor"] = "peer", url.split("/blob/")[0]
                    row["_fp"] = fp
        rows.append(row)
    return rows


def _donor_label(url):
    return url.split("//", 1)[-1].split("/", 1)[0]


def main():
    ap = argparse.ArgumentParser(description="pkghive upgrade")
    ap.add_argument("--timeout", type=float, default=pkghive_config.get("sharing", "discovery_timeout"), help="mDNS discovery seconds")
    ap.add_argument("--dry-run", action="store_true", help="report only, download nothing")
    args = ap.parse_args()

    print("Asking dnf for available upgrades...")
    upgrades = list_upgrades()
    if not upgrades:
        print("✓ Nothing to upgrade.")
        return

    checksums = {}
    for repoid in {u[5] for u in upgrades}:
        wanted = {(n, e or "0", v, r, a) for n, e, v, r, a, rid in upgrades if rid == repoid}
        checksums.update(load_checksums(repoid, wanted))

    print(f"Searching for PkgHive nodes ({args.timeout:.0f}s)...")
    nodes = []
    if pkghive_config.get("sharing", "use_peers"):
        nodes = discover(timeout=args.timeout) + pkghive_node_info.static_peers()
    print(f"Found {len(nodes)} node(s).\n")

    local = pkghive_cache.build_index()
    from_peers = already = fallback = 0
    for name, epoch, ver, rel, arch, repoid in upgrades:
        label = f"{name}-{ver}-{rel}.{arch}"
        tag = f"{repoid}"
        # dnf may print epoch as "" or "0" for none
        entry = checksums.get((name, epoch or "0", ver, rel, arch))
        if not entry:
            print(f"  ? {label}: no checksum in repo metadata -> dnf will fetch")
            fallback += 1
            if not args.dry_run:
                pkghive_stats.record("fallback", pkg=label, route="mirror", tag=tag)
            continue
        sha, filename, dest_dir = entry
        if sha in local:
            print(f"  = {label}: already cached")
            already += 1
            continue
        url, fp = find_donor(sha, nodes)
        if not url:
            print(f"  - {label}: no donor -> dnf will fetch from mirror")
            fallback += 1
            if not args.dry_run:
                pkghive_stats.record("fallback", pkg=label, route="mirror", sha=sha, tag=tag)
        elif args.dry_run:
            print(f"  + {label}: available from {url}")
            from_peers += 1
        else:
            print(f"  + {label}: downloading from {url}")
            result = download_verified(url, sha, dest_dir, filename, fp)
            route = f"{_donor_label(url)} → this node"
            if result == "ok":
                from_peers += 1
                try:
                    size = os.path.getsize(os.path.join(dest_dir, filename))
                except OSError:
                    size = 0
                pkghive_stats.record("peer", pkg=label, route=route, sha=sha, size=size, tag=tag)
            else:
                fallback += 1
                if result == "mismatch":
                    pkghive_stats.record("rejected", pkg=label,
                                         route=f"{_donor_label(url)} · hash mismatch, discarded",
                                         sha=sha, tag=tag)
                else:
                    pkghive_stats.record("fallback", pkg=label, route="mirror (donor failed)",
                                         sha=sha, tag=tag)

    print(f"\n{from_peers} from peers, {already} already cached, {fallback} left for dnf.")
    if not args.dry_run:
        print("Now run: sudo dnf upgrade   (cached, verified packages will be reused)")


if __name__ == "__main__":
    main()
