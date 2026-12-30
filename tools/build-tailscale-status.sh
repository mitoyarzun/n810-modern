#!/usr/bin/env bash
# Build the Tailscale indicator for the status bar, and its .deb package.
#
#   tools/mk-sysroot.sh sysroot-diablo
#   MANIFEST=tools/tailscale-status/headers.manifest tools/mk-sysroot.sh sysroot-diablo
#   tools/build-tailscale-status.sh         # default ./dist/*.deb
#
# The second line adds the GTK and Hildon headers. This needs rsvg-convert.
# tools/tailscale-status/tailscale-status.c says how the indicator works.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$HERE/tailscale-status"
DIST="${DIST:-$PWD/dist}"
VERSION="${VERSION:-1.0}"
MAINTAINER="${MAINTAINER:-Jaime Oyarzun Knittel <mito.oyarzun@gmail.com>}"

command -v rsvg-convert >/dev/null || { echo "rsvg-convert not found -- apt install librsvg2-bin"; exit 1; }
. "$HERE/env.sh" "${DIABLO_SYSROOT:-$PWD/sysroot-diablo}" >/dev/null
I="$DIABLO_SYSROOT/usr/include"
[ -d "$I/libhildondesktop" ] || { echo "no Hildon headers -- see the top of this script"; exit 1; }

mkdir -p "$DIST"
R="$(mktemp -d)"
trap 'rm -rf "$R"' EXIT
P="$R/opt/n810-modern/share/tailscale-status"
mkdir -p "$P" "$R/DEBIAN" "$R/usr/lib/hildon-desktop" \
  "$R/usr/share/applications/hildon-status-bar" "$R/usr/share/icons/hicolor/26x26/hildon"

# The libraries stay undefined on purpose: hildon-desktop has them loaded.
$CC -std=gnu99 -Os -Wall -Wextra -Werror -shared -fPIC -s -Wl,-z,noexecstack -o "$R/usr/lib/hildon-desktop/libtailscale-status.so" \
  -DG_DISABLE_DEPRECATED ${EXTRA_CFLAGS:-} \
  -isystem "$I/glib-2.0" -isystem "$DIABLO_SYSROOT/usr/lib/glib-2.0/include" \
  -isystem "$I/gtk-2.0" -isystem "$DIABLO_SYSROOT/usr/lib/gtk-2.0/include" \
  -isystem "$I/pango-1.0" -isystem "$I/atk-1.0" -isystem "$I/cairo" -isystem "$I/libhildondesktop" \
  "$SRC/tailscale-status.c"

rsvg-convert -w 40 -h 40 "$SRC/connected.svg" -o "$P/connected.png"
rsvg-convert -w 40 -h 40 "$SRC/disconnected.svg" -o "$P/disconnected.png"
rsvg-convert -w 26 -h 26 "$SRC/connected.svg" \
  -o "$R/usr/share/icons/hicolor/26x26/hildon/n810-modern-tailscale.png"
cp "$SRC/tailscale-status.desktop" "$R/usr/share/applications/hildon-status-bar/"

cat > "$R/DEBIAN/control" <<CONTROL
Package: n810-modern-tailscale-status
Version: $VERSION
Architecture: armel
Maintainer: $MAINTAINER
Section: user/network
Priority: optional
Depends: libhildondesktop0
Installed-Size: $(du -sk --exclude=DEBIAN "$R" | cut -f1)
Description: Tailscale indicator for the status bar
 Shows if the tablet is connected to its tailnet. Tap it for the address, or
 for the reason that there is no connection.
 .
 It asks the tailscaled of the socket /home/user/tailscale/sock. It does not
 start or stop Tailscale, and it does not contain Tailscale. This is not a
 program of Tailscale Inc.
CONTROL
for s in postinst postrm; do
  cat > "$R/DEBIAN/$s" <<'SCRIPT'
#!/bin/sh
[ -x /usr/bin/gtk-update-icon-cache ] && \
	/usr/bin/gtk-update-icon-cache -f /usr/share/icons/hicolor >/dev/null 2>&1
exit 0
SCRIPT
done
find "$R" -type d -exec chmod 755 {} +
find "$R" -type f -exec chmod 644 {} +
chmod 755 "$R/DEBIAN/postinst" "$R/DEBIAN/postrm"
# -Zgzip: Diablo's dpkg reads nothing else.
DEB="$DIST/n810-modern-tailscale-status_${VERSION}_armel.deb"
dpkg-deb --root-owner-group -Zgzip --build "$R" "$DEB" >/dev/null
ls -l "$DEB" | sed 's/^/    /'
