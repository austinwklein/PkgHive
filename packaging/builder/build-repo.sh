#!/bin/bash
# Build the PkgHive RPMs from git, sign them and publish them into a repo directory.
#   /repo   volume served by the nginx container (written here)
#   /gpg    volume holding the signing key (created on first run)
# Settings (environment): REPO_URL, BRANCH, KEY_NAME, KEY_EMAIL, BASEURL
set -euo pipefail
umask 022

REPO_URL=${REPO_URL:-https://github.com/austinwklein/PkgHive.git}
BRANCH=${BRANCH:-main}
KEY_NAME=${KEY_NAME:-PkgHive Repo}
KEY_EMAIL=${KEY_EMAIL:-pkghive@localhost}
BASEURL=${BASEURL:-http://quadrunner-dev.ajklein:8090}
VERSION=0.1.0

export GNUPGHOME=/gpg
mkdir -p -m 700 "$GNUPGHOME"
if ! gpg --list-secret-keys "$KEY_NAME" >/dev/null 2>&1; then
    echo "[build] creating signing key '$KEY_NAME' (no passphrase, stored in the /gpg volume)"
    gpg --batch --passphrase '' --quick-generate-key "$KEY_NAME <$KEY_EMAIL>" rsa4096 sign never
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
snap=$(date +%Y%m%d%H%M)
echo "[build] cloning $REPO_URL ($BRANCH)"
git clone --quiet --depth 1 --branch "$BRANCH" "$REPO_URL" "$work/pkghive-$VERSION"
echo "[build] commit $(git -C "$work/pkghive-$VERSION" rev-parse --short HEAD), snapshot $snap"
mkdir -p "$work/rpmbuild/SOURCES"
tar --exclude=.git --exclude=_build --exclude=deps -czf "$work/rpmbuild/SOURCES/pkghive-$VERSION.tar.gz" \
    -C "$work" "pkghive-$VERSION"

rpmbuild -ba --define "_topdir $work/rpmbuild" --define "snap $snap" \
    "$work/pkghive-$VERSION/packaging/pkghive.spec"

echo "[build] signing"
rpmsign --define "_gpg_name $KEY_NAME" --define "_gpg_path $GNUPGHOME" \
    --addsign "$work"/rpmbuild/RPMS/*/*.rpm

rel=$(rpm -E %fedora)
arch=$(uname -m)
dest=/repo/f$rel/$arch
mkdir -p "$dest"
cp "$work"/rpmbuild/RPMS/*/*.rpm "$dest/"

gpg --export --armor "$KEY_NAME" > /repo/RPM-GPG-KEY-pkghive
rpmkeys --import /repo/RPM-GPG-KEY-pkghive
rpmkeys --checksig "$dest"/*.rpm | grep -v "digests signatures OK" && { echo "[build] signature check failed"; exit 1; } || true

echo "[build] updating repository metadata"
createrepo_c --update --quiet "$dest"
gpg --batch --yes --armor --detach-sign -u "$KEY_NAME" -o "$dest/repodata/repomd.xml.asc" "$dest/repodata/repomd.xml"

cat > /repo/pkghive.repo <<REPO
[pkghive]
name=PkgHive (private)
baseurl=$BASEURL/f\$releasever/\$basearch/
enabled=1
gpgcheck=1
repo_gpgcheck=1
gpgkey=$BASEURL/RPM-GPG-KEY-pkghive
REPO
touch /tmp/build-ok
commit=$(git -C "$work/pkghive-$VERSION" rev-parse --short HEAD)
echo "[build] ================ build summary ================"
echo "[build] source       $REPO_URL ($BRANCH) at commit $commit, snapshot $snap"
echo "[build] published    $dest ( $(ls "$dest"/*.rpm | wc -l) RPMs, all signed )"
for f in "$dest"/*${snap}*.rpm; do echo "[build]   $(rpm -qp --qf "%{NAME} %{VERSION}-%{RELEASE}" "$f")"; done
echo "[build] signing key  $(gpg --fingerprint "$KEY_NAME" 2>/dev/null | sed -n "2p" | tr -s " ")"
echo "[build] repo file    $BASEURL/pkghive.repo"
echo "[build] clients      sudo dnf config-manager addrepo --from-repofile=$BASEURL/pkghive.repo  then  sudo dnf upgrade --refresh 'pkghive*'"
echo "[build] ================================================"
