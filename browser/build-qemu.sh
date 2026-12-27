#!/usr/bin/env bash
# Build QEMU's N810 machine for the browser, into web/, and for this computer,
# for save-state.py.
#
#   browser/build-qemu.sh [work-dir]     # default build/browser-qemu
#
# The base is qemu-wasm, a fork of QEMU 8.2 whose JIT makes WebAssembly. QEMU
# itself removed the n810 machine in version 9.2. qemu-n810.patch adds the
# fixes that a 32-bit ARM guest needs, and a display for a web page.
#
# Needs Emscripten 3.1.50 (EMSDK=its folder, for example copied out of the
# Docker image emscripten/emsdk:3.1.50), and on Debian or Ubuntu:
#   apt-get install git curl python3-venv ninja-build pkg-config autoconf \
#     automake libtool libltdl-dev texinfo libglib2.0-dev libpixman-1-dev flex bison
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK="${1:-$HERE/../build/browser-qemu}"
mkdir -p "$WORK" && cd "$WORK" && WORK="$PWD"
JOBS="${JOBS:-$(getconf _NPROCESSORS_ONLN)}"
: "${EMSDK:?set EMSDK to the folder of Emscripten 3.1.50}"

export EM_CONFIG="$EMSDK/.emscripten" TARGET="$WORK/target"
export PATH="$WORK/venv/bin:$EMSDK/upstream/emscripten:$EMSDK/upstream/bin:$PATH"
emcc --version | head -1 | grep -q ' 3\.1\.50 ' || { echo "Emscripten must be 3.1.50"; exit 1; }
export CPATH="$TARGET/include" PKG_CONFIG_LIBDIR="$TARGET/lib/pkgconfig"
export PKG_CONFIG_PATH="$PKG_CONFIG_LIBDIR" EM_PKG_CONFIG_PATH="$PKG_CONFIG_LIBDIR"
FLAGS="-O2 -matomics -mbulk-memory -DNDEBUG -sWASM_BIGINT -DWASM_BIGINT -pthread -sMALLOC=mimalloc -sASYNCIFY=1"
mkdir -p "$TARGET/lib" src logs
[ -x venv/bin/meson ] || { python3 -m venv venv && venv/bin/pip -q install meson==1.5.0 distlib 'setuptools<80'; }

checkout() { # folder, commit, URLs to try in order
  local folder="$1" commit="$2" url; shift 2
  [ "$(git -C "$folder" rev-parse HEAD 2>/dev/null)" = "$commit" ] && return
  rm -rf "$folder" && git init -q "$folder"
  for url in "$@"; do
    git -C "$folder" fetch -q --depth 1 "$url" "$commit" && git -C "$folder" checkout -q FETCH_HEAD && return
  done
  echo "cannot fetch $folder"; exit 1
}
tarball() { # folder, sha256, URL
  [ -d "$1" ] && return
  curl -fsSL --retry 3 -o "$1.tar" "$3"
  echo "$2  $1.tar" | sha256sum -c --quiet
  mkdir "$1" && tar xf "$1.tar" -C "$1" --strip-components=1
}
logged() { # the function of a step; a finished library is not built again
  [ -f "$WORK/logs/$1.done" ] && return
  echo "==> $1"
  # Not "$1 || ...": that would switch off set -e inside the function.
  set +e
  ( set -e; "$1" ) > "$WORK/logs/$1.log" 2>&1
  local status=$?
  set -e
  [ $status = 0 ] || { tail -30 "$WORK/logs/$1.log"; echo "$1 failed"; exit 1; }
  [ "$1" = qemu ] || [ "$1" = native ] || touch "$WORK/logs/$1.done"
}

echo "==> Fetching the sources"
cd "$WORK/src"
checkout zlib 51b7f2abdade71cd9bb0e7a373ef2610ec6f9daf https://github.com/madler/zlib
checkout libffi adbcf2b247696dde2667ab552cb93e0c79455c84 https://github.com/libffi/libffi
checkout glib 069fd1d8cf3983f3d824ccb4aa6af4028570b9ab https://github.com/GNOME/glib
checkout glib/subprojects/gvdb 0854af0fdb6d527a8d1999835ac2c5059976c210 https://github.com/GNOME/gvdb https://gitlab.gnome.org/GNOME/gvdb.git
tarball pcre2 14e4b83c4783933dc17e964318e6324f7cae1bc75d8f3c79bc6969f00c159d68 \
  https://github.com/PCRE2Project/pcre2/releases/download/pcre2-10.40/pcre2-10.40.tar.bz2
tarball pixman ea1480efada2fd948bc75366f7c349e1c96d3297d09a3fe62626e38e234a625e \
  http://archive.ubuntu.com/ubuntu/pool/main/p/pixman/pixman_0.42.2.orig.tar.gz
checkout qemu 0ef7b4e2814b231705d8371dd7997f5b72e70baf https://github.com/ktock/qemu-wasm
checkout qemu/subprojects/dtc b6910bec11614980a21e46fbccc35934b671bd81 https://gitlab.com/qemu-project/dtc.git
checkout qemu/subprojects/keycodemapdb f5772a62ec52591ff6870b7e8ef32482371f22c6 https://gitlab.com/qemu-project/keycodemapdb.git
git -C qemu checkout -q . && git -C qemu clean -qf ui configs system include
git -C qemu apply "$HERE/qemu-n810.patch"

export CFLAGS="$FLAGS" CXXFLAGS="$FLAGS" LDFLAGS="-L$TARGET/lib -O2"
zlib() { cd zlib && emconfigure ./configure --prefix="$TARGET" --static && emmake make -j"$JOBS" install; }
libffi() {
  cd libffi && autoreconf -fi
  LDFLAGS="$LDFLAGS -sEXPORTED_RUNTIME_METHODS=getTempRet0,setTempRet0" emconfigure ./configure \
    --host=wasm32-unknown-linux --prefix="$TARGET" --enable-static --disable-shared --disable-dependency-tracking \
    --disable-builddir --disable-multi-os-directory --disable-raw-api --disable-structs --disable-docs
  emmake make install SUBDIRS=include
}
pcre2() {
  cd pcre2 && emconfigure ./configure --host=wasm32-unknown-linux --prefix="$TARGET" --enable-static --disable-shared
  emmake make -j"$JOBS" libpcre2-8.la libpcre2-posix.la
  emmake make install-libLTLIBRARIES install-nodist_includeHEADERS install-includeHEADERS install-pkgconfigDATA
}
pixman() {
  cd pixman && emconfigure ./configure --prefix="$TARGET" --enable-static --disable-shared --disable-gtk --disable-libpng
  emmake make -j"$JOBS" -C pixman install && emmake make install-pkgconfigDATA
}
libresolv() { # glib looks for it, and nothing calls it
  printf '%s\n' '#include <netdb.h>' \
    'int res_query(const char *n, int c, int t, unsigned char *d, int l) { h_errno = HOST_NOT_FOUND; return -1; }' > resolv.c
  emcc $CFLAGS -c resolv.c -o resolv.o && emar rcs "$TARGET/lib/libresolv.a" resolv.o
}
glib() {
  # Meson makes this warning an error, and Emscripten gives it for its own options.
  cat > emcc-for-meson.sh <<'W'
#!/usr/bin/env bash
command="$1"; shift
exec "$command" "${@//-Werror=unused-command-line-argument/-Wno-error=unused-command-line-argument}"
W
  cat > cross.meson <<M
[host_machine]
system = 'emscripten'
cpu_family = 'wasm32'
cpu = 'wasm32'
endian = 'little'
[binaries]
c = ['bash', '$PWD/emcc-for-meson.sh', 'emcc']
cpp = ['bash', '$PWD/emcc-for-meson.sh', 'em++']
ar = 'emar'
ranlib = 'emranlib'
pkgconfig = ['pkg-config', '--static']
M
  export CFLAGS="-Wno-error=incompatible-function-pointer-types $FLAGS" CXXFLAGS="$FLAGS"
  cd glib && rm -rf _build
  meson setup _build --prefix="$TARGET" --libdir=lib --cross-file=../cross.meson --default-library=static \
    --buildtype=release --force-fallback-for=gvdb --wrap-mode=nodownload -Dselinux=disabled -Dxattr=false \
    -Dlibmount=disabled -Dnls=disabled -Dtests=false -Dglib_assert=false -Dglib_checks=false
  # Emscripten has these functions, but they do not work.
  for name in CLOSE_RANGE EPOLL_CREATE KQUEUE POSIX_SPAWN FALLOCATE; do
    sed -i "/#define HAVE_$name 1/d" _build/config.h
  done
  meson install -C _build
}
qemu() {
  unset CFLAGS CXXFLAGS LDFLAGS
  rm -rf "$WORK/qemu" && mkdir "$WORK/qemu" && cd "$WORK/qemu"
  local flags="-O3 -Wno-error=unused-command-line-argument -matomics -mbulk-memory -DNDEBUG -DG_DISABLE_ASSERT -D_GNU_SOURCE
    -I$TARGET/include -L$TARGET/lib -sASYNCIFY=1 -pthread -sPROXY_TO_PTHREAD=1 -sFORCE_FILESYSTEM -sALLOW_TABLE_GROWTH
    -sTOTAL_MEMORY=512MB -sWASM_BIGINT -sMALLOC=mimalloc -sASYNCIFY_IMPORTS=ffi_call_js"
  flags="$(echo $flags)"
  emconfigure ../src/qemu/configure --static --target-list=arm-softmmu --cpu=wasm32 --cross-prefix= \
    --without-default-features --without-default-devices --with-devices-arm=n810 --enable-system \
    --with-coroutine=fiber --enable-pixman --disable-werror --python="$WORK/venv/bin/python3" \
    --extra-cflags="$flags" --extra-cxxflags="$flags" \
    --extra-ldflags="-sEXPORTED_RUNTIME_METHODS=getTempRet0,setTempRet0,addFunction,removeFunction,TTY,FS,ccall"
  ninja -j"$JOBS" qemu-system-arm
}
native() ( # the same source, for this computer
  unset CFLAGS CXXFLAGS LDFLAGS CPATH PKG_CONFIG_LIBDIR PKG_CONFIG_PATH
  rm -rf "$WORK/native" && mkdir "$WORK/native" && cd "$WORK/native"
  ../src/qemu/configure --target-list=arm-softmmu --without-default-features --without-default-devices \
    --with-devices-arm=n810 --enable-system --enable-tcg --enable-pixman --with-coroutine=ucontext \
    --disable-werror --python="$WORK/venv/bin/python3"
  ninja -j"$JOBS" qemu-system-arm
)
for step in zlib libffi pcre2 pixman libresolv glib qemu native; do
  ( cd "$WORK/src"; logged "$step" )
done

cd "$WORK/qemu"
install -m 644 qemu-system-arm "$HERE/web/qemu-system-arm.js"
install -m 644 qemu-system-arm.worker.js "$HERE/web/"
gzip -9 -n -c qemu-system-arm.wasm > "$HERE/web/qemu-system-arm.wasm.gz"
ls -l "$HERE"/web/qemu-system-arm*
