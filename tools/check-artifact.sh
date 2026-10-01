#!/usr/bin/env bash
# Verify a cross-built binary will actually run on Maemo Diablo (N800/N810).
#
# Every check here corresponds to a way the build can succeed on the host and
# then fail on the device. Run this on everything before it is packaged.
#
# Usage: check-artifact.sh <file> [file...]
set -uo pipefail

T=arm-linux-gnueabi
# glibc 2.5 exports symbol versions up to GLIBC_2.4 on arm (plus GLIBC_PRIVATE).
MAX_GLIBC="2.4"
rc=0

ver_gt() { [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -1)" = "$1" ] && [ "$1" != "$2" ]; }

for f in "$@"; do
  echo "== $f"
  bad=0

  # Capture readelf's output rather than piping it into grep. `set -o pipefail`
  # plus `grep -q` is a trap: grep exits at the first match, the producer dies
  # of SIGPIPE, and the pipeline reports 141. Both "match" and "no match" are
  # then non-zero, so the `if` always takes the else branch and the check can
  # never fire. It only shows up when the output exceeds the pipe buffer, which
  # is why the short `readelf -h` checks worked and the symbol-table ones did
  # not. Check 4 was silently vacuous from the day it was written.
  dynsyms=$($T-readelf --dyn-syms -W "$f" 2>/dev/null || true)

  # 1. Right machine and ABI.
  hdr=$($T-readelf -h "$f" 2>/dev/null) || { echo "   NOT AN ELF FILE"; rc=1; continue; }
  grep -q 'Machine:.*ARM' <<<"$hdr" || { echo "   FAIL  not an ARM binary"; bad=1; }

  # 2. The kernel ABI note. The host toolchain's crt1.o stamps 3.2.0, which the
  #    device's 2.6.21 loader rejects outright with "FATAL: kernel too old".
  #    Shared libraries carry no note; that is expected, not a failure.
  if grep -qE 'Type:.*(EXEC|DYN)' <<<"$hdr"; then
    note=$($T-readelf -n "$f" 2>/dev/null | grep -oE 'ABI: [0-9.]+' | head -1 | cut -d' ' -f2)
    if [ -n "$note" ]; then
      if ver_gt "$note" "2.6.21"; then
        echo "   FAIL  ABI note says Linux $note; device runs 2.6.21 (missing -B?)"; bad=1
      else
        echo "   ok    ABI note $note"
      fi
    fi
  fi

  # 3. No symbol newer than the device's glibc.
  syms=$($T-readelf -V "$f" 2>/dev/null | grep -oE 'GLIBC_[0-9.]+' | sort -uV)
  worst=""
  for s in $syms; do
    v=${s#GLIBC_}
    ver_gt "$v" "$MAX_GLIBC" && worst="$v"
  done
  if [ -n "$worst" ]; then
    echo "   FAIL  needs GLIBC_$worst; device has 2.5 (max GLIBC_$MAX_GLIBC)"; bad=1
  else
    echo "   ok    glibc symbols <= GLIBC_$MAX_GLIBC"
  fi

  # 4. The 64-bit time_t transition symbols do not exist in glibc 2.5. Their
  #    presence means host headers leaked into the compile (see env.sh).
  if grep -qE '_time64|_TIME_BITS' <<<"$dynsyms"; then
    echo "   FAIL  references *_time64 symbols -- host glibc headers leaked in"; bad=1
  else
    echo "   ok    no 64-bit time_t symbols"
  fi

  # 5. No IFUNC symbols, defined or referenced. GNU indirect functions arrived
  #    in glibc 2.11 (2009) and on arm later still; glibc 2.5 has no idea what
  #    symbol type 10 is, so its loader reports the symbol as undefined:
  #        symbol __atomic_fetch_add_8, version LIBATOMIC_1.0 not defined
  #    This is how GCC's libatomic.so.1 got through check 6 -- it shipped with
  #    us, it was present, and not one of its 64-bit atomics could be resolved.
  #    libatomic.a is IFUNC-based too, so static linking does not escape it.
  if grep -q ' IFUNC ' <<<"$dynsyms"; then
    echo "   FAIL  exports or imports IFUNC symbols; glibc 2.5 cannot resolve them"; bad=1
  else
    echo "   ok    no IFUNC symbols"
  fi

  # 6. Interpreter must be the armel one. armhf would be ld-linux-armhf.so.3.
  interp=$($T-readelf -l "$f" 2>/dev/null | grep -oE '/lib/ld-linux[^]]*\.so\.[0-9]+' | head -1)
  if [ -n "$interp" ]; then
    if [ "$interp" = "/lib/ld-linux.so.3" ]; then
      echo "   ok    interpreter $interp"
    else
      echo "   FAIL  interpreter $interp (expected /lib/ld-linux.so.3)"; bad=1
    fi
  fi

  # 7. Every NEEDED library must either exist on a stock Diablo device or
  #    travel with us. This is the check that catches libatomic.so.1: GCC 4.7+
  #    emits calls to it for 64-bit atomics on ARMv6, and Diablo -- whose
  #    newest compiler is GCC 4.2 -- has never heard of it. The build succeeds,
  #    the checker used to pass it, and the device says:
  #        libatomic.so.1: cannot open shared object file
  needed=$($T-readelf -d "$f" 2>/dev/null | grep -oE 'Shared library: \[[^]]+\]' | sed 's/.*\[\(.*\)\]/\1/')
  for lib in $needed; do
    case "$lib" in
      # Shipped by glibc 2.5 / the stock Diablo rootfs.
      libc.so.6|libm.so.6|libpthread.so.0|libdl.so.2|librt.so.1|libcrypt.so.1|\
      libnsl.so.1|libresolv.so.2|libutil.so.1|ld-linux.so.3|libgcc_s.so.1|libz.so.1)
        ;;
      # Also in the stock rootfs (libexpat1, libsdl1.2, libx11-6, libxext6 in
      # var/lib/dpkg/status of the RX-44 5.2008.43-7 image).
      libexpat.so.1|libSDL-1.2.so.0|libX11.so.6|libXext.so.6)
        echo "   ok    $lib is in the stock Diablo rootfs"
        ;;
      *)
        # Otherwise it must sit next to the artefact, or in $EXTRA_LIBDIR.
        d=$(dirname "$f")
        # Look beside it, one level up (lib/ossl-modules -> lib), and in a
        # sibling lib/ (bin -> ../lib).
        if [ -e "$d/$lib" ] || [ -e "$d/../$lib" ] || [ -e "$d/../lib/$lib" ] ||
           { [ -n "${EXTRA_LIBDIR:-}" ] && [ -e "$EXTRA_LIBDIR/$lib" ]; }; then
          echo "   ok    $lib ships with us"
        else
          echo "   FAIL  needs $lib, which Diablo does not have and we do not ship"; bad=1
        fi
        ;;
    esac
  done
  # 8. Anything that depends on a library we ship must carry an RPATH or
  #    RUNPATH pointing at the on-device prefix. Otherwise it will not start
  #    without LD_LIBRARY_PATH set by hand:
  #        ./curl: error while loading shared libraries: libssl.so.3
  #    We deliberately do not touch the device's /etc/ld.so.conf, so the path
  #    has to be baked into the binary instead.
  ours=0
  for lib in $needed; do
    case "$lib" in
      libssl.so.*|libcrypto.so.*|libz.so.*|libcurl.so.*) ours=1 ;;
    esac
  done
  if [ "$ours" = 1 ]; then
    rpath=$($T-readelf -d "$f" 2>/dev/null | grep -oE '\(R(UN)?PATH\).*\[[^]]*\]' | grep -oE '\[[^]]*\]' | tr -d '[]')
    case "$rpath" in
      */opt/n810-modern/lib*) echo "   ok    rpath $rpath" ;;
      "")  echo "   FAIL  needs our libraries but has no RPATH; will not start without LD_LIBRARY_PATH"; bad=1 ;;
      *)   echo "   FAIL  rpath is '$rpath', expected /opt/n810-modern/lib"; bad=1 ;;
    esac
  fi

  [ -n "$needed" ] && echo "   note  NEEDED: $(echo $needed | tr '\n' ' ')"

  [ $bad -eq 0 ] || rc=1
done

echo
[ $rc -eq 0 ] && echo "All artefacts look device-safe." || echo "FAILURES ABOVE -- do not ship."
exit $rc
