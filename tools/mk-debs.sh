#!/usr/bin/env bash
# Package the build as .deb files a stock Diablo device can install.
#
#   tools/build-in-docker.sh                  # produces out/opt/n810-modern
#   tools/mk-kernel-2621-backport.sh          # produces the kernel (optional)
#   tools/mk-debs.sh
#
# Result: dist/*.deb, installable with `dpkg -i` on the tablet. No compiler, no
# cross-toolchain, no 4 GB of kernel source.
#
# THE ONE THING THAT WILL BITE YOU: compression. Modern dpkg-deb defaults to
# xz or zstd. Diablo ships dpkg 1.13, which understands gzip and nothing else,
# and the failure is not obvious -- the package simply refuses to install on
# the device while working fine on your desktop. Hence -Zgzip everywhere.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT="${OUT:-$PWD/out}"
DIST="${DIST:-$PWD/dist}"
STAGE="$OUT/opt/n810-modern"
KERNEL="${KERNEL:-}"
VERSION="${VERSION:-1.1}"
MAINTAINER="${MAINTAINER:-Jaime Oyarzun Knittel <mito.oyarzun@gmail.com>}"

[ -d "$STAGE" ] || { echo "no build at $STAGE -- run tools/build-in-docker.sh first"; exit 1; }
command -v dpkg-deb >/dev/null || { echo "dpkg-deb not found -- apt install dpkg"; exit 1; }

mkdir -p "$DIST"
BUILD="$DIST/.deb-build"
rm -rf "$BUILD"; mkdir -p "$BUILD"

# The install prefix is NOT arbitrary. Every binary here has
# -Wl,-rpath,/opt/n810-modern/lib baked in, so the libraries must land exactly
# there or nothing runs. See CAVEATS.md.
PREFIX=opt/n810-modern

# ---------------------------------------------------------------- helpers ---

# Copy a list of paths (relative to $STAGE) into a package root, preserving
# symlinks and modes.
stage_into() {
  local root="$1"; shift
  local p
  for p in "$@"; do
    [ -e "$STAGE/$p" ] || continue
    mkdir -p "$root/$PREFIX/$(dirname "$p")"
    cp -a "$STAGE/$p" "$root/$PREFIX/$(dirname "$p")/"
  done
}

build_deb() {
  local root="$1" name="$2"
  chmod -R go-w "$root"
  find "$root" -type d -exec chmod 755 {} +
  # The Application manager shows this as the memory that the package needs.
  sed -i "s/^Architecture: .*/&\nInstalled-Size: $(du -sk --exclude=DEBIAN "$root" | cut -f1)/" "$root/DEBIAN/control"
  # -Zgzip: see the note at the top. Diablo's dpkg cannot read anything else.
  dpkg-deb -Zgzip --build "$root" "$DIST" > /dev/null
  local f
  f=$(ls -t "$DIST"/${name}_*.deb 2>/dev/null | head -1)
  printf "    %-34s %s\n" "$(basename "$f")" "$(du -h "$f" | cut -f1)"
}

control() {
  local root="$1" name="$2" depends="$3" desc="$4" long="$5"
  # The Application manager lists only packages with a "user/..." section.
  # The others are installed as dependencies, or with apt and dpkg.
  local section=net
  case "$name" in
    n810-modern-ssh) section=user/tools ;;
    n810-modern-netsurf) section=user/communication ;;
  esac
  mkdir -p "$root/DEBIAN"
  {
    echo "Package: $name"
    echo "Version: $VERSION"
    echo "Architecture: armel"
    echo "Maintainer: $MAINTAINER"
    echo "Section: $section"
    echo "Priority: optional"
    [ -n "$depends" ] && echo "Depends: $depends"
    echo "Description: $desc"
    echo "$long" | sed 's/^/ /'
  } > "$root/DEBIAN/control"
}

echo "==> Packaging $STAGE"

# ------------------------------------------------------------ tls runtime ---
R="$BUILD/n810-modern-tls"
stage_into "$R" \
  lib/libcrypto.so.3 lib/libssl.so.3 lib/libz.so.1 lib/libz.so.1.3.2 \
  lib/libcurl.so.4 lib/libcurl.so.4.8.0 lib/ossl-modules lib/engines-3 \
  bin/openssl bin/curl bin/wcurl bin/c_rehash bin/stunnel bin/stunnel3 \
  lib/stunnel/libstunnel.so \
  etc/stunnel ssl var/lib
# Library sonames are symlinks; carry whatever variants exist.
for so in libcrypto libssl libz libcurl; do
  for f in "$STAGE"/lib/$so.so*; do
    [ -e "$f" ] || continue
    mkdir -p "$R/$PREFIX/lib"; cp -a "$f" "$R/$PREFIX/lib/"
  done
done
mkdir -p "$R/usr/sbin"
cp -a "$HERE/deb/n810-modern-update" "$R/usr/sbin/"
chmod 755 "$R/usr/sbin/n810-modern-update"
control "$R" n810-modern-tls "" \
  "modern TLS for Maemo Diablo (OpenSSL 3.5, curl, stunnel)" \
"Diablo ships OpenSSL 0.9.8e, which tops out at TLS 1.0 with no ECDHE, no
AES-GCM and no SNI. Modern servers require TLS 1.2/1.3 with ECDHE and an AEAD
cipher, so there is no overlap and the connection dies at ClientHello.
.
This installs OpenSSL 3.5, zlib, curl and stunnel under /opt/n810-modern,
alongside the stock libraries rather than over them. Nothing already on the
device changes.
.
  export LD_LIBRARY_PATH=/opt/n810-modern/lib
  /opt/n810-modern/bin/curl https://example.org/
.
stunnel lets applications that cannot be rebuilt reach modern TLS: they speak
plain HTTP to localhost and stunnel does the handshake.
.
Also installs n810-modern-update, which fetches the other packages over HTTPS
once this one is in place. apt cannot do that itself: its transport methods
link against the system OpenSSL 0.9.8, not the copy under /opt/n810-modern."
build_deb "$R" n810-modern-tls

# -------------------------------------------------------------------- ssh ---
R="$BUILD/n810-modern-ssh"
stage_into "$R" \
  bin/ssh bin/scp bin/sftp bin/ssh-add bin/ssh-agent bin/ssh-keygen \
  bin/ssh-keyscan sbin/sshd libexec etc/ssh var/empty
# 1.0 put etc/ssh and var/empty in n810-modern-tls, where an upgrade would
# collide with this package. Our sshd_config replaces OpenSSH's default one.
mkdir -p "$R/$PREFIX/var/empty" "$R/etc/init.d"
cp "$HERE/deb/sshd_config" "$R/$PREFIX/etc/ssh/sshd_config"
cp "$HERE/deb/n810-modern-sshd.init" "$R/etc/init.d/n810-modern-sshd"
chmod 755 "$R/etc/init.d/n810-modern-sshd"
control "$R" n810-modern-ssh "n810-modern-tls (>= $VERSION)" \
  "OpenSSH 10.5 for Maemo Diablo" \
"A stock Diablo install has no ssh at all. With no ssh, no curl and no wget
there is no way onto the device except the on-screen keyboard and USB mass
storage, so this is the package that changes how you work with the tablet.
.
Installing it generates the host keys, adds an sshd user if there is none,
and starts sshd at boot from /etc/init.d/n810-modern-sshd. Logins are by key
only: put your public key in /home/user/.ssh/authorized_keys.
.
The port is 22, or 2222 when Diablo's openssh-server is enabled. Change it
in /etc/default/n810-modern-sshd.
.
Diablo ships the \"user\" account with the password field \"!\". OpenSSH
built without PAM treats that as a locked account and refuses even keys, so
the install changes it to \"*\", which still refuses every password.
.
Built with --with-sandbox=no: modern OpenSSH sandboxes its privilege-separated
child with seccomp-bpf, which arrived in Linux 3.5. This kernel is 2.6.21."
echo "Replaces: n810-modern-tls (<< 1.1)" >> "$R/DEBIAN/control"
printf '%s\n' /etc/init.d/n810-modern-sshd "/$PREFIX/etc/ssh/sshd_config" \
  > "$R/DEBIAN/conffiles"
for s in postinst prerm postrm; do
  cp "$HERE/deb/ssh.$s" "$R/DEBIAN/$s"; chmod 755 "$R/DEBIAN/$s"
done
build_deb "$R" n810-modern-ssh

# ---------------------------------------------------------------- netsurf ---
if [ -f "$STAGE/bin/netsurf-fb" ]; then
  R="$BUILD/n810-modern-netsurf"
  stage_into "$R" bin/netsurf-fb share/netsurf
  # The icons only go to the Hildon icon theme, not to share/netsurf.
  rm -rf "$R/$PREFIX/share/netsurf/icons"
  cp -a "$HERE/deb/netsurf" "$R/$PREFIX/bin/netsurf"
  chmod 755 "$R/$PREFIX/bin/netsurf"
  mkdir -p "$R/usr/share/applications/hildon"
  cp "$HERE/deb/n810-modern-netsurf.desktop" "$R/usr/share/applications/hildon/"
  for n in 26 40 64; do
    mkdir -p "$R/usr/share/icons/hicolor/${n}x${n}/hildon"
    cp "$STAGE/share/netsurf/icons/$n.png" \
       "$R/usr/share/icons/hicolor/${n}x${n}/hildon/n810-modern-netsurf.png"
  done
  control "$R" n810-modern-netsurf "n810-modern-tls (>= $VERSION), libsdl1.2, libexpat1" \
    "NetSurf 3.11 web browser with TLS 1.3" \
"NetSurf 3.11, the framebuffer frontend, drawing through the tablet's own
SDL 1.2 into an X11 window. It fetches over curl 8 and OpenSSL 3.5, so it
reaches sites that the stock browser cannot. It has its own layout engine
and Duktape JavaScript: simple sites work, and sites that need a modern
browser engine do not.
.
Start it from the menu (Extras), or run /opt/n810-modern/bin/netsurf URL.
It uses Nokia's fonts in /usr/share/fonts."
  cp "$HERE/deb/netsurf.postinst" "$R/DEBIAN/postinst"
  cp "$HERE/deb/netsurf.postrm" "$R/DEBIAN/postrm"
  chmod 755 "$R/DEBIAN/postinst" "$R/DEBIAN/postrm"
  build_deb "$R" n810-modern-netsurf
fi

# -------------------------------------------------------------------- dev ---
R="$BUILD/n810-modern-tls-dev"
stage_into "$R" include lib/pkgconfig lib/cmake bin/curl-config share/aclocal
for f in "$STAGE"/lib/*.a "$STAGE"/lib/libcrypto.so "$STAGE"/lib/libssl.so \
         "$STAGE"/lib/libz.so "$STAGE"/lib/libcurl.so; do
  [ -e "$f" ] || continue
  mkdir -p "$R/$PREFIX/lib"; cp -a "$f" "$R/$PREFIX/lib/"
done
control "$R" n810-modern-tls-dev "n810-modern-tls (= $VERSION)" \
  "headers and link libraries for n810-modern-tls" \
"Headers, .pc files and development symlinks. Only needed to compile against
these libraries; the runtime package is enough to use them."
build_deb "$R" n810-modern-tls-dev

# ----------------------------------------------------------------- kernel ---
if [ -n "$KERNEL" ] && [ -f "$KERNEL" ]; then
  R="$BUILD/n810-modern-kernel"
  mkdir -p "$R/opt/n810-modern/boot" "$R/usr/sbin"
  cp -a "$KERNEL" "$R/opt/n810-modern/boot/zImage"
  cp -a "$HERE/deb/n810-modern-flash-kernel" "$R/usr/sbin/"
  chmod 755 "$R/usr/sbin/n810-modern-flash-kernel"
  control "$R" n810-modern-kernel "" \
    "Diablo 2.6.21 kernel with backported syscalls" \
"Nokia's own 2.6.21 kernel with the syscalls modern userspace needs:
FUTEX_WAIT_PRIVATE, epoll_create1, pipe2 and accept4. Every driver Nokia
shipped is still enabled -- DSP, MMC, DVFS and the cbus power drivers.
.
INSTALLING THIS PACKAGE DOES NOT FLASH ANYTHING. The kernel is placed in
/opt/n810-modern/boot/zImage. To install it, run:
.
  n810-modern-flash-kernel
.
which backs up the running kernel first. Flashing is reversible, but it is
still a flash: read what the script prints before answering."
  build_deb "$R" n810-modern-kernel
else
  echo "    (no kernel given; set KERNEL=/path/to/zImage to package one)"
fi

# ----------------------------------------------------------------- verify ---
# A packaging script that silently drops files is the exact failure this
# repository keeps documenting, so check rather than assume.
#
# Some things are left out ON PURPOSE. The device has 256 MB of flash and 547
# man pages is 3.5 MB of it. Declaring them here is what lets the check below
# tell a decision apart from an accident. The NetSurf menu icons are packaged,
# but in /usr/share/icons, not under the prefix.
EXCLUDE='^share/man/|^share/doc/|\.la$|^share/netsurf/icons/'
echo "==> Checking that nothing was dropped by accident"
( cd "$STAGE" && find . -type f -o -type l ) | sed 's|^\./||' | sort > "$BUILD/.all"
( cd "$BUILD" && find . -path './*/opt/n810-modern/*' \( -type f -o -type l \) ) \
  | sed 's|^\./[^/]*/opt/n810-modern/||' | sort -u > "$BUILD/.packaged"
comm -23 "$BUILD/.all" "$BUILD/.packaged" > "$BUILD/.unpackaged" || true
grep -vE "$EXCLUDE" "$BUILD/.unpackaged" > "$BUILD/.unexplained" || true
skipped=$(grep -cE "$EXCLUDE" "$BUILD/.unpackaged" || true)
missing=$(wc -l < "$BUILD/.unexplained" | tr -d ' ')
echo "    $skipped file(s) left out on purpose (man pages, docs, libtool archives)"
if [ "$missing" != "0" ]; then
  echo "    $missing file(s) in NO package and NOT excluded:"
  sed 's/^/      /' "$BUILD/.unexplained"
  exit 1
else
  echo "    every other file is packaged"
fi

echo
echo "On the device, ONE package is installed by hand:"
echo "  dpkg -i n810-modern-tls_${VERSION}_armel.deb"
echo
echo "It ships n810-modern-update, which fetches the rest over HTTPS:"
echo "  n810-modern-update install n810-modern-ssh"
