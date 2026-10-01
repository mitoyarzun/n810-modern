#!/usr/bin/env bash
# Cross-build NetSurf 3.11 for Maemo Diablo: the framebuffer frontend, drawing
# through SDL 1.2.
#
#   tools/build-openssl.sh, tools/build-zlib.sh, tools/build-curl.sh   # first
#   tools/build-netsurf.sh
#
# WHY SDL. The tablet ships libSDL 1.2.8, and on Maemo SDL draws into an X11
# window. So NetSurf runs next to Hildon like any other application. The raw
# /dev/fb0 backend would fight the X server for the screen, and the N810 panel
# (Blizzard, manual update mode) shows nothing until a client asks for an
# update. GTK is not an option: the tablet has GTK 2.10, and the tablet has no
# libxcb for the X backend of libnsfb.
#
# The NetSurf libraries, libpng, libjpeg and FreeType link in statically, so the
# package is one binary plus its resources. Only libSDL, libX11 (the tablet's)
# and libcurl, libssl, libcrypto, libz (ours, in /opt/n810-modern/lib) are
# shared.
#
# Host needs: pkg-config, bison, flex, gperf, perl, zlib1g-dev, libpng-dev
# and imagemagick (for the menu icon). NetSurf builds host tools that compress its messages and
# convert its images at build time.
set -euo pipefail

NS_VERSION="3.11"
NS_SHA256="4dea880ff3c2f698bfd62c982b259340f9abcd7f67e6c8eb2b32c61f71644b7b"
PNG_VERSION="1.6.50"
PNG_SHA256="4df396518620a7aa3651443e87d1b2862e4e88cad135a8b93423e01706232307"
JPEG_VERSION="9f"
JPEG_SHA256="04705c110cb2469caa79fb71fba3d7bf834914706e9641a4589485c1f832565b"
FT_VERSION="2.13.3"
FT_SHA256="0550350666d427c74daeb85d5ac7bb353acba5f76956395995311a9c6f063289"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK="${WORK:-$PWD/build}"
OUT="${OUT:-$PWD/out}"
JOBS="${JOBS:-$(nproc)}"
STAGE="$OUT/opt/n810-modern"
DEP="$WORK/netsurf-deps"            # static libraries; not shipped
SYSROOT="${DIABLO_SYSROOT:-$PWD/sysroot-diablo}"

# shellcheck source=env.sh
. "$HERE/env.sh" "$SYSROOT"

[ -f "$STAGE/lib/libcurl.so" ] || { echo "no curl at $STAGE -- run tools/build-curl.sh first"; exit 1; }
[ -f "$SYSROOT/usr/include/SDL/SDL.h" ] || {
  echo "no SDL in the sysroot -- run tools/mk-sysroot.sh again (the manifest has libsdl1.2-dev)"; exit 1; }

mkdir -p "$WORK" "$DEP/lib/pkgconfig" "$DEP/include"
cd "$WORK"

fetch() {  # url sha256
  local f; f=$(basename "$1")
  [ -f "$f" ] || curl -fsSL --retry 3 -o "$f" "$1"
  [ "$(sha256sum < "$f" | cut -d' ' -f1)" = "$2" ] || { echo "SHA256 MISMATCH: $f"; exit 1; }
}

echo "==> Fetching sources"
fetch "https://download.netsurf-browser.org/netsurf/releases/source-full/netsurf-all-$NS_VERSION.tar.gz" "$NS_SHA256"
fetch "https://download.sourceforge.net/libpng/libpng-$PNG_VERSION.tar.xz" "$PNG_SHA256"
fetch "https://www.ijg.org/files/jpegsrc.v$JPEG_VERSION.tar.gz" "$JPEG_SHA256"
fetch "https://download.sourceforge.net/freetype/freetype-$FT_VERSION.tar.xz" "$FT_SHA256"
echo "    sha256 ok"

# Autotools libraries: static, into $DEP. env.sh already points CC at the
# sysroot and puts our staged headers (zlib) first.
autotools() {  # dir configure-args...
  local d="$1"; shift
  ( cd "$d" && ./configure --host=arm-linux-gnueabi --prefix="$DEP" \
      --disable-shared --enable-static "$@" > ../"$d".configure.log 2>&1 \
    && make -j"$JOBS" > ../"$d".build.log 2>&1 && make install >> ../"$d".build.log 2>&1 ) \
    || { echo "    $d FAILED -- see $WORK/$d.*.log"; tail -15 "$WORK/$d".*.log; exit 1; }
  echo "    $d"
}

echo "==> Building libpng, libjpeg, FreeType (static)"
[ -f "$DEP/lib/libpng16.a" ] || {
  rm -rf "libpng-$PNG_VERSION"; tar xf "libpng-$PNG_VERSION.tar.xz"
  CPPFLAGS="-I$STAGE/include" autotools "libpng-$PNG_VERSION" --disable-tools; }
[ -f "$DEP/lib/libjpeg.a" ] || {
  rm -rf "jpeg-$JPEG_VERSION"; tar xf "jpegsrc.v$JPEG_VERSION.tar.gz"
  autotools "jpeg-$JPEG_VERSION"; }
[ -f "$DEP/lib/libfreetype.a" ] || {
  rm -rf "freetype-$FT_VERSION"; tar xf "freetype-$FT_VERSION.tar.xz"
  ZLIB_CFLAGS="-I$STAGE/include" ZLIB_LIBS="-L$STAGE/lib -lz" \
  autotools "freetype-$FT_VERSION" --with-zlib=yes --with-png=no --with-bzip2=no \
    --with-harfbuzz=no --with-brotli=no; }

# pkg-config files for what the NetSurf build looks up. Our staged .pc files
# say prefix=/opt/n810-modern, which is right on the tablet but not here.
echo "==> Writing pkg-config files"
for pc in libcurl openssl libssl libcrypto zlib; do
  [ -f "$STAGE/lib/pkgconfig/$pc.pc" ] || continue
  sed "s|^prefix=.*|prefix=$STAGE|" "$STAGE/lib/pkgconfig/$pc.pc" > "$DEP/lib/pkgconfig/$pc.pc"
done
cat > "$DEP/lib/pkgconfig/sdl.pc" <<EOF
prefix=$SYSROOT/usr
Name: sdl
Description: the tablet's own SDL 1.2.8
Version: 1.2.8
Cflags: -I\${prefix}/include/SDL -D_GNU_SOURCE=1 -D_REENTRANT
Libs: -L\${prefix}/lib -lSDL -Wl,-rpath-link,\${prefix}/lib
EOF
# libjpeg 9 installs no .pc file.
cat > "$DEP/lib/pkgconfig/libjpeg.pc" <<EOF
prefix=$DEP
Name: libjpeg
Description: IJG libjpeg $JPEG_VERSION
Version: $JPEG_VERSION
Cflags: -I\${prefix}/include
Libs: -L\${prefix}/lib -ljpeg
EOF
export PKG_CONFIG_LIBDIR="$DEP/lib/pkgconfig"
unset PKG_CONFIG_PATH

# The NetSurf build system finds the compiler by name and derives ar, ranlib
# and the rest from its directory. A wrapper with the target's name carries
# the sysroot flags from env.sh, so its makefiles need no changes.
echo "==> Writing the cross-compiler wrapper"
WRAP="$WORK/netsurf-cc"
mkdir -p "$WRAP"
REAL_GCC=$(command -v arm-linux-gnueabi-gcc)
cat > "$WRAP/arm-linux-gnueabi-gcc" <<EOF
#!/bin/sh
exec $CC "\$@"
EOF
sed -i "s|^exec arm-linux-gnueabi-gcc|exec $REAL_GCC|" "$WRAP/arm-linux-gnueabi-gcc"
chmod 755 "$WRAP/arm-linux-gnueabi-gcc"
for t in ar ranlib strip nm objcopy ld; do
  ln -sf "$(command -v arm-linux-gnueabi-$t)" "$WRAP/arm-linux-gnueabi-$t"
done

rm -rf "netsurf-all-$NS_VERSION" && tar xzf "netsurf-all-$NS_VERSION.tar.gz"
cd "netsurf-all-$NS_VERSION"

echo "==> Fixing the Enter key for the N810 keyboard"
python3 "$HERE/fix-netsurf-keys.py"

# Every library includes $(NSSHARED)/makefiles/Makefile.top.
NSSHARED="$PWD/buildsystem"
NSMAKE=(HOST=arm-linux-gnueabi PREFIX="$DEP" Q= WARNFLAGS='-Wall -Wno-error'
        NSSHARED="$NSSHARED" PKGCONFIG="PKG_CONFIG_LIBDIR=$DEP/lib/pkgconfig pkg-config")
make -C buildsystem install PREFIX="$DEP" Q= > ../buildsystem.log 2>&1

echo "==> Building nsgenbind (a host tool)"
env -u CC -u CFLAGS -u LDFLAGS make -C nsgenbind install HOST="$(gcc -dumpmachine)" \
  PREFIX="$DEP" NSSHARED="$NSSHARED" Q= > ../nsgenbind.log 2>&1 \
  || { echo "    FAILED -- see $WORK/nsgenbind.log"; tail -15 ../nsgenbind.log; exit 1; }
export PATH="$WRAP:$DEP/bin:$PATH"

echo "==> Building the NetSurf libraries (static)"
for lib in libnslog libwapcaplet libparserutils libcss libhubbub libdom \
           libnsbmp libnsgif libnsutils libutf8proc libnspsl libsvgtiny libnsfb; do
  env -u CC -u CFLAGS -u LDFLAGS make -C "$lib" install "${NSMAKE[@]}" \
    > "../$lib.log" 2>&1 \
    || { echo "    $lib FAILED -- see $WORK/$lib.log"; grep -E 'error|Error' "../$lib.log" | head -15; exit 1; }
  echo "    $lib"
done

# The tablet ships Nokia's own TrueType fonts in /usr/share/fonts: Swa* is a
# sans, Ntm* a serif and Ncr* a monospace face, each in four styles (RR
# regular, BR bold, RI italic, BI bold italic). Use them; ship none.
echo "==> Building NetSurf $NS_VERSION (framebuffer frontend, SDL surface)"
cat > netsurf/Makefile.config <<'CFG'
override NETSURF_FB_FRONTEND := sdl
override NETSURF_FB_FONTLIB := freetype
override NETSURF_FB_FONTPATH := /usr/share/fonts
override NETSURF_FB_FONT_SANS_SERIF := SwaRR4nh.ttf
override NETSURF_FB_FONT_SANS_SERIF_BOLD := SwaBR4nh.ttf
override NETSURF_FB_FONT_SANS_SERIF_ITALIC := SwaRI4nh.ttf
override NETSURF_FB_FONT_SANS_SERIF_ITALIC_BOLD := SwaBI4nh.ttf
override NETSURF_FB_FONT_SERIF := NtmRR4nh.ttf
override NETSURF_FB_FONT_SERIF_BOLD := NtmBR4nh.ttf
override NETSURF_FB_FONT_MONOSPACE := NcrRR4nh.ttf
override NETSURF_FB_FONT_MONOSPACE_BOLD := NcrBR4nh.ttf
override NETSURF_FB_FONT_CURSIVE := SwaRI4nh.ttf
override NETSURF_FB_FONT_FANTASY := SwaBR4nh.ttf
override NETSURF_FRAMEBUFFER_RESOURCES := /opt/n810-modern/share/netsurf/
override NETSURF_FRAMEBUFFER_BIN := /opt/n810-modern/bin/
override NETSURF_USE_WEBP := NO
override NETSURF_USE_JPEGXL := NO
override NETSURF_USE_ROSPRITE := NO
CFG
# LDFLAGS stays in the environment: the makefiles append to it, and it carries
# the rpath to /opt/n810-modern/lib. libcurl pulls in libssl and libcrypto, so
# the linker also needs to find those. glibc 2.5 keeps clock_gettime in librt,
# and -lrt comes before libnsutils on the link line, so --as-needed drops it.
env -u CC LDFLAGS="$LDFLAGS -Wl,-rpath-link,$STAGE/lib -Wl,--no-as-needed -lrt -Wl,--as-needed" \
  make -C netsurf TARGET=framebuffer -j"$JOBS" "${NSMAKE[@]}" PREFIX=/opt/n810-modern \
  CC=arm-linux-gnueabi-gcc \
  > ../netsurf.log 2>&1 \
  || { echo "    FAILED -- see $WORK/netsurf.log"; grep -E 'error:|Error [0-9]|undefined reference' ../netsurf.log | head -20; exit 1; }

echo "==> Staging into $OUT"
env -u CC make -C netsurf TARGET=framebuffer install "${NSMAKE[@]}" PREFIX=/opt/n810-modern \
  CC=arm-linux-gnueabi-gcc DESTDIR="$OUT" > ../netsurf-install.log 2>&1 \
  || { echo "    FAILED -- see $WORK/netsurf-install.log"; tail -10 ../netsurf-install.log; exit 1; }
"$STRIP" --strip-unneeded "$STAGE/bin/netsurf-fb"
ls -l "$STAGE/bin/netsurf-fb" | sed 's/^/    /'
echo "    resources: $(ls "$STAGE/share/netsurf" | wc -l) files in $STAGE/share/netsurf"

# Hildon shows menu icons at 26x26 and 40x40, and NetSurf ships neither size.
# Scale its 132x135 logo; mk-debs.sh puts these in the icon theme.
mkdir -p "$STAGE/share/netsurf/icons"
for n in 26 40 64; do
  convert netsurf/frontends/gtk/res/netsurf.xpm -background none -gravity center \
    -resize ${n}x${n} -extent ${n}x${n} "PNG32:$STAGE/share/netsurf/icons/$n.png"
done

echo "==> Verifying"
EXTRA_LIBDIR="$STAGE/lib" "$HERE/check-artifact.sh" "$STAGE/bin/netsurf-fb"
