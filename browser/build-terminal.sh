#!/usr/bin/env bash
# Compile Maemo's X Terminal, which the package archive has only as source.
#   browser/build-terminal.sh        # writes browser/build/osso-xterm.deb
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOLS="$HERE/../tools"
SOURCE=https://maemo.wunderwungiel.pl/repository.maemo.org/pool/maemo4.1.2/free/o/osso-xterm/osso-xterm_0.14.mh12.tar.gz
MD5=dadb84bbea954dfc1b38bc9760209fbc

mkdir -p "$HERE/build/terminal"
cd "$HERE/build/terminal"
export CACHE="${CACHE:-$HERE/../.deb-cache}"
if [ ! -d sysroot ]; then
  cat "$HERE/system.manifest" "$HERE/terminal.manifest" > manifest
  MANIFEST="$PWD/manifest" "$TOOLS/mk-sysroot.sh" "$PWD/sysroot"
  # Some versions of tar save an absolute link as a small file with its path.
  find sysroot/lib sysroot/usr/lib -type f -size -90c | while read -r file; do
    to="$(tr -d '\0' < "$file")"
    case "$to" in /*) ln -sfn "$(realpath -m --relative-to="$(dirname "$file")" "sysroot$to")" "$file" ;; esac
  done
fi
[ -f source.tar.gz ] || curl -fsSL -o source.tar.gz "$SOURCE"
echo "$MD5  source.tar.gz" | md5sum -c --quiet
mkdir -p source package/DEBIAN
tar -xzf source.tar.gz -C source --strip-components=1

. "$TOOLS/env.sh" "$PWD/sysroot"
export PKG_CONFIG_LIBDIR="$PWD/sysroot/usr/lib/pkgconfig" PKG_CONFIG_SYSROOT_DIR="$PWD/sysroot" PKG_CONFIG_PATH=
packages="vte dbus-glib-1 gconf-2.0 libosso hildon-1 tablet-browser-interface"
install -d package/usr/bin
# shellcheck disable=SC2046,SC2086 # the options are words
$CC -O2 -std=gnu99 -w -s -DHILDON=1 -DDBUS_API_SUBJECT_TO_CHANGE -D_GNU_SOURCE \
  -DG_LOG_DOMAIN='"osso-xterm"' -DPACKAGE='"osso-xterm"' -DVERSION='"0.14.mh12"' -DLOCALEDIR='"/usr/share/locale"' \
  $(pkg-config --cflags $packages) source/src/*.c -o package/usr/bin/osso-xterm \
  -Wl,-rpath-link,"$PWD/sysroot/usr/lib:$PWD/sysroot/lib" -Wl,--allow-shlib-undefined $(pkg-config --libs $packages)

install -D -m 644 source/etc/osso-xterm.schemas package/etc/gconf/schemas/osso-xterm.schemas
for size in 26x26 64x64; do
  install -D -m 644 "source/icons/$size/terminal.png" "package/usr/share/icons/hicolor/$size/hildon/terminal.png"
done
mkdir -p package/usr/share/{applications/hildon,dbus-1/services}
cat > package/usr/share/applications/hildon/osso-xterm.desktop <<'D'
[Desktop Entry]
Encoding=UTF-8
Version=1.0
Name=X Terminal
Comment=Terminal Emulator
Exec=/usr/bin/osso-xterm
Icon=terminal
Terminal=false
Type=Application
Categories=System;TerminalEmulator;
X-HildonDesk-ShowInToolbar=true
X-Osso-Service=xterm
X-Osso-Type=application/x-executable
D
cat > package/usr/share/dbus-1/services/osso-xterm.service <<'D'
[D-BUS Service]
Name=com.nokia.xterm
Exec=/usr/bin/osso-xterm
D
cat > package/DEBIAN/control <<'D'
Package: osso-xterm
Version: 0.14.mh12-n810web1
Architecture: armel
Maintainer: n810-modern <https://github.com/mitoyarzun/n810-modern>
Description: X Terminal, for the emulator in the browser
D
dpkg-deb --root-owner-group -b package ../osso-xterm.deb
