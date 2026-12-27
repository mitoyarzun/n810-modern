#!/usr/bin/env bash
# Make an apt repository that the N810's own Application manager can use.
#
#   tools/mk-apt-repo.sh DEB...              # result: dist/apt and dist/card
#   SIGN_KEY=<fingerprint> tools/mk-apt-repo.sh DEB...
#
# dist/apt   upload this to a plain HTTP host (REPO_URL). A stock tablet cannot
#            open an HTTPS site, and its apt does not follow redirects, so the
#            packages must be on that host too, not in a GitHub release.
# dist/card  copy this to the root of a memory card. The Application manager
#            starts when the card goes in. This needs no network.
#
# The layout is the default of the "New catalogue" dialog, so a user types only
# the address: distribution "diablo", component "user".
#
# The Application manager lists only packages with a "user/..." section. The
# others are installed as dependencies and stay hidden.
set -euo pipefail

DIST="${DIST:-$PWD/dist}"
REPO_URL="${REPO_URL:-http://repo.example.invalid}"
REPO_NAME="${REPO_NAME:-n810-modern}"
APP="${APP:-tocata}"            # the package that the .install files offer
SIGN_KEY="${SIGN_KEY:-}"
APT="$DIST/apt"
CARD="$DIST/card"

[ $# -gt 0 ] || { echo "usage: tools/mk-apt-repo.sh DEB..." >&2; exit 2; }
case "$REPO_URL" in http://*) ;; *) echo "REPO_URL must be http://, see the top of this file" >&2; exit 1 ;; esac
for t in dpkg-deb apt-ftparchive; do
  command -v $t >/dev/null || { echo "$t not found -- apt install dpkg apt-utils" >&2; exit 1; }
done

rm -rf "$APT" "$CARD"
mkdir -p "$APT/pool" "$APT/dists/diablo/user/binary-armel" "$CARD"

for f in "$@"; do
  # Diablo's dpkg reads gzip only.
  members=$(ar t "$f")
  case "$members" in
    *control.tar.gz*data.tar.gz*) ;;
    *) echo "$f is not a gzip package: the tablet cannot install it" >&2; exit 1 ;;
  esac
  cp "$f" "$APT/pool/$(dpkg-deb -f "$f" Package)_$(dpkg-deb -f "$f" Version)_$(dpkg-deb -f "$f" Architecture).deb"
done

cd "$APT"
P=dists/diablo/user/binary-armel/Packages
# The released 1.1 packages have the section "net", which the Application manager
# hides. List the ones that a user installs, without a change to the files.
OVERRIDE=$(mktemp)
trap 'rm -f "$OVERRIDE"' EXIT
cat > "$OVERRIDE" <<'SECTIONS'
n810-modern-ssh optional user/tools
n810-modern-netsurf optional user/communication
SECTIONS
apt-ftparchive packages pool "$OVERRIDE" > "$P"
gzip -9nk "$P"
grep -qx "Package: $APP" "$P" || { echo "no package $APP in the repository" >&2; exit 1; }

# Every dependency on one of our own packages must be in the repository. The
# rest comes with the firmware.
for d in $(sed -n 's/^Depends: //p' "$P" | tr ',' '\n' | awk '{print $1}' | grep -E '^(n810-modern|maemo-react)' | sort -u); do
  grep -qx "Package: $d" "$P" || { echo "missing dependency: $d" >&2; exit 1; }
done

apt-ftparchive \
  -o APT::FTPArchive::Release::Origin="$REPO_NAME" \
  -o APT::FTPArchive::Release::Label="$REPO_NAME" \
  -o APT::FTPArchive::Release::Suite=diablo \
  -o APT::FTPArchive::Release::Codename=diablo \
  -o APT::FTPArchive::Release::Architectures=armel \
  -o APT::FTPArchive::Release::Components=user \
  release dists/diablo > "$DIST/.Release"
mv "$DIST/.Release" dists/diablo/Release

if [ -n "$SIGN_KEY" ]; then
  # gpg 1.4.6 on the tablet reads RSA with SHA-256, but not elliptic curves.
  gpg --batch --yes --local-user "$SIGN_KEY" --digest-algo SHA256 \
      --armor --detach-sign -o dists/diablo/Release.gpg dists/diablo/Release
  gpg --armor --export "$SIGN_KEY" > "$REPO_NAME.asc"
fi

# Open this in the tablet's browser: it adds the catalogue and installs $APP.
cat > "$APP.install" <<INSTALL
[install]
catalogues = repo
package = $APP

[repo]
name = $REPO_NAME
uri = $REPO_URL
components = user
INSTALL

mkdir "$CARD/.n810-modern"
cp -R dists pool "$CARD/.n810-modern/"
# No permanent catalogue here: a user who starts from the card may have no
# network, and the web .install file adds it.
cat > "$CARD/$APP.install" <<INSTALL
[card_install]
card_catalogues = card
packages = $APP

[card]
name = $REPO_NAME
file_uri = .n810-modern
dist = diablo
components = user
INSTALL
cp "$CARD/$APP.install" "$CARD/.auto.install"

awk -F': ' '/^Package:/{p=$2} /^Version:/{v=$2} /^Section:/{printf "    %-24s %-8s %s\n", p, v, ($2 ~ /^user\//) ? "listed" : "hidden"} ' "$P"
echo "==> $APT ($(du -sh "$APT" | cut -f1)), for $REPO_URL, $([ -n "$SIGN_KEY" ] && echo signed || echo unsigned)"
echo "==> $CARD"
