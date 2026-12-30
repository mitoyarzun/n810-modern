#!/usr/bin/env bash
# Package Tailscale for the N810: tailscaled, the tailscale command, and an
# icon for the status bar that starts it, stops it and logs in.
#
#   tools/build-tailscale.sh                # out/tailscale
#   tools/mk-sysroot.sh sysroot-diablo
#   MANIFEST=tools/tailscale-status/headers.manifest tools/mk-sysroot.sh sysroot-diablo
#   tools/mk-tailscale-deb.sh               # dist/n810-modern-tailscale_*.deb
#
# The third line adds the GTK and Hildon headers. This needs rsvg-convert.
# tools/tailscale-status/tailscale-status.c says how the icon works.
#
# The package needs a kernel that runs Go (tools/mk-kernel-2621-backport.sh). It
# cannot test that during the install, so the icon tests it at each start.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$HERE/tailscale-status"
OUT="${OUT:-$PWD/out/tailscale}"
DIST="${DIST:-$PWD/dist}"
VERSION="${VERSION:-1.72.1-1}"
MAINTAINER="${MAINTAINER:-Jaime Oyarzun Knittel <mito.oyarzun@gmail.com>}"

for t in rsvg-convert dpkg-deb; do
  command -v $t >/dev/null || { echo "$t not found"; exit 1; }
done
for f in tailscaled LICENSES.gz; do
  [ -f "$OUT/$f" ] || { echo "no $OUT/$f -- run tools/build-tailscale.sh"; exit 1; }
done
. "$HERE/env.sh" "${DIABLO_SYSROOT:-$PWD/sysroot-diablo}" >/dev/null
I="$DIABLO_SYSROOT/usr/include"
[ -d "$I/libhildondesktop" ] || { echo "no Hildon headers -- see the top of this script"; exit 1; }

mkdir -p "$DIST"
R="$(mktemp -d)"
trap 'rm -rf "$R"' EXIT
PREFIX="$R/opt/n810-modern"
P="$PREFIX/share/tailscale-status"
ICON="$R/usr/share/icons/hicolor/26x26/hildon/n810-modern-tailscale.png"
mkdir -p "$P" "$PREFIX/bin" "$PREFIX/share/tailscale" "$R/DEBIAN" "$R/usr/lib/hildon-desktop" \
  "$R/usr/share/applications/hildon-status-bar" "$(dirname "$ICON")"

cp "$OUT/tailscaled" "$PREFIX/bin/"
ln -s tailscaled "$PREFIX/bin/tailscale"
cp "$OUT/LICENSES.gz" "$PREFIX/share/tailscale/"

# The libraries stay undefined on purpose: hildon-desktop has them loaded.
$CC -std=gnu99 -Os -Wall -Wextra -Werror -shared -fPIC -s -Wl,-z,noexecstack \
  -o "$R/usr/lib/hildon-desktop/libtailscale-status.so" \
  -DG_DISABLE_DEPRECATED \
  -isystem "$I/glib-2.0" -isystem "$DIABLO_SYSROOT/usr/lib/glib-2.0/include" \
  -isystem "$I/gtk-2.0" -isystem "$DIABLO_SYSROOT/usr/lib/gtk-2.0/include" \
  -isystem "$I/pango-1.0" -isystem "$I/atk-1.0" -isystem "$I/cairo" -isystem "$I/libhildondesktop" \
  "$SRC/tailscale-status.c"

for i in connected busy disconnected; do
  rsvg-convert -w 40 -h 40 "$SRC/$i.svg" -o "$P/$i.png"
done
rsvg-convert -w 26 -h 26 "$SRC/connected.svg" -o "$ICON"
cp "$SRC/tailscale-status.desktop" "$R/usr/share/applications/hildon-status-bar/"

cat > "$R/DEBIAN/control" <<CONTROL
Package: n810-modern-tailscale
Version: $VERSION
Architecture: armel
Maintainer: $MAINTAINER
Section: user/network
Priority: optional
Depends: libhildondesktop0
Conflicts: n810-modern-tailscale-status
Replaces: n810-modern-tailscale-status
Installed-Size: $(du -sk --exclude=DEBIAN "$R" | cut -f1)
Description: Tailscale client, with an icon in the status bar
 Connects the tablet to your Tailscale network. Tap the icon in the status bar
 to start it, to log in, and to stop it.
 .
 It needs the kernel of n810-modern with support for Go, and 14 MB of free
 memory in the tablet. It uses about 21 MB of RAM while it runs.
 .
 Programs reach your network only through the SOCKS5 proxy at 127.0.0.1:1055.
 Other machines cannot open a connection to the tablet.
 .
 This is version 1.72.1 from 2024, the last one that this kernel can run. It
 gets no security updates. Do not use "tailscale update".
 .
 An unofficial build. It is not a product of Tailscale Inc.
Maemo-Icon-26:
$(base64 -w 76 "$ICON" | sed 's/^/ /')
CONTROL
cat > "$R/DEBIAN/postrm" <<'SCRIPT'
#!/bin/sh
[ -x /usr/bin/gtk-update-icon-cache ] && \
	/usr/bin/gtk-update-icon-cache -f /usr/share/icons/hicolor >/dev/null 2>&1
exit 0
SCRIPT
# After an update, the desktop still runs the old icon: dpkg replaces the files
# too fast for it. It loads the new one when the .desktop file goes and returns.
cat > "$R/DEBIAN/postinst" <<'SCRIPT'
#!/bin/sh
[ -x /usr/bin/gtk-update-icon-cache ] && \
	/usr/bin/gtk-update-icon-cache -f /usr/share/icons/hicolor >/dev/null 2>&1
D=/usr/share/applications/hildon-status-bar/tailscale-status.desktop
K=/opt/n810-modern/share/tailscale-status/tailscale-status.desktop
sleep 3
LIB=/usr/lib/hildon-desktop/libtailscale-status.so
NEW=$(ls -i $LIB | awk '{print $1}')
if grep -h $LIB /proc/[0-9]*/maps 2>/dev/null | grep -qv " $NEW  *$LIB"; then
	mv $D $K && sleep 8
	mv $K $D
fi
exit 0
SCRIPT
# The login in /home/user/tailscale stays after a removal.
cat > "$R/DEBIAN/prerm" <<'SCRIPT'
#!/bin/sh
if [ "$1" = remove ]; then
	for p in $(pidof tailscaled tailscale); do
		case "$(readlink /proc/$p/exe)" in
			/opt/n810-modern/bin/*) kill $p ;;
		esac
	done
fi
exit 0
SCRIPT
find "$R" -type d -exec chmod 755 {} +
find "$R" -type f -exec chmod 644 {} +
chmod 755 "$R"/DEBIAN/{postinst,prerm,postrm} "$PREFIX/bin/tailscaled"
# -Zgzip: Diablo's dpkg reads nothing else.
DEB="$DIST/n810-modern-tailscale_${VERSION}_armel.deb"
dpkg-deb --root-owner-group -Zgzip -z9 --build "$R" "$DEB" >/dev/null
ls -l "$DEB" | sed 's/^/    /'
