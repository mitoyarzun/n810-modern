#!/usr/bin/env bash
# Start Go programs and tailscaled on the backport kernel, in the emulator.
#
#   tools/mk-diablo-emulator.sh                       # once
#   PREEMPT=1 tools/mk-kernel-2621-backport.sh
#   tools/build-tailscale.sh
#   KERNEL_OVERRIDE=.../zImage tools/tailscale-smoke.sh [bin-dir] [work-dir]
#
# WHAT IT CANNOT SHOW. The emulator has no network, so this proves that
# tailscaled starts and answers its command line. It does not prove that it can
# join a tailnet, and the memory figures are for a daemon that is logged out.
#
# TAILSCALED_LIMIT sets GOMEMLIMIT for tailscaled, for example 24MiB.
set -euo pipefail

BIN="${1:-$PWD/out/tailscale}"
WORK="${2:-$PWD/emulator}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SYSROOT="${DIABLO_SYSROOT:-$PWD/sysroot-diablo}"

: "${KERNEL_OVERRIDE:?set it to the zImage of tools/mk-kernel-2621-backport.sh}"
KERNEL="$(cd "$(dirname "$KERNEL_OVERRIDE")" && pwd)/$(basename "$KERNEL_OVERRIDE")"
[ -x "$BIN/tailscaled" ] || { echo "no $BIN/tailscaled -- run tools/build-tailscale.sh"; exit 1; }
[ -d "$WORK/rootfs" ]    || { echo "no rootfs -- run tools/mk-diablo-emulator.sh"; exit 1; }
BIN="$(cd "$BIN" && pwd)"
command -v mkfs.jffs2 >/dev/null || { echo "mkfs.jffs2 not found -- apt install mtd-utils"; exit 1; }
qemu-system-arm -M help | grep -q '^n810' || {
  echo "this qemu has no n810 machine -- it was removed in 9.2; use 9.1 or earlier"; exit 1; }

cd "$WORK"
INITFS=$(ls unpacked/initfs_* | head -1)

# tailscaled binds its sockets to the interface of the default route. There is
# no WiFi here, so a TUN device with the name wlan0 takes its place. It must
# stay open, or the interface disappears.
cat > /tmp/fake-wlan.c <<'C'
#include <stdio.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <linux/if.h>
#include <linux/if_tun.h>
int main(void) {
    struct ifreq ifr;
    int fd = open("/dev/net/tun", O_RDWR);
    memset(&ifr, 0, sizeof ifr);
    ifr.ifr_flags = IFF_TUN | IFF_NO_PI;
    strcpy(ifr.ifr_name, "wlan0");
    if (fd < 0 || ioctl(fd, TUNSETIFF, &ifr) < 0) { perror("fake-wlan"); return 1; }
    for (;;) pause();
}
C
# shellcheck source=env.sh
. "$HERE/env.sh" "$SYSROOT"
rm -rf rootfs/opt/ts-smoke && mkdir -p rootfs/opt/ts-smoke
$CC /tmp/fake-wlan.c -o rootfs/opt/ts-smoke/fake-wlan
cp "$BIN/go-probe" "$BIN/tailscaled" rootfs/opt/ts-smoke/
ln -s tailscaled rootfs/opt/ts-smoke/tailscale

cat > rootfs/root/ts-smoke.sh <<TEST
#!/bin/sh
exec >/dev/console 2>&1
LIMIT="${TAILSCALED_LIMIT:-}"
TEST
cat >> rootfs/root/ts-smoke.sh <<'TEST'
export PATH=/opt/ts-smoke:/usr/sbin:/usr/bin:/sbin:/bin HOME=/tmp
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t tmpfs tmpfs /tmp
mkdir -p /dev/net /tmp/ts
[ -c /dev/net/tun ] || mknod /dev/net/tun c 10 200
echo "================ SMOKE ================"
cat /proc/version

echo; echo "=== 1. Go runtime ==="
ifconfig lo 127.0.0.1 up
go-probe

fake-wlan &
sleep 1
ifconfig wlan0 192.168.1.50 netmask 255.255.255.0 up
route add default gw 192.168.1.1
[ -n "$LIMIT" ] && export GOMEMLIMIT="$LIMIT"

# TS_NO_LOGS_NO_SUPPORT: do not send logs to Tailscale from a test.
try() {
  echo; echo "=== $1 ==="; shift
  grep MemFree /proc/meminfo
  TS_NO_LOGS_NO_SUPPORT=true tailscaled --state=/tmp/ts/state \
    --socket=/tmp/ts/sock "$@" > /tmp/ts/log 2>&1 &
  pid=$!
  sleep 15
  tail -n 60 /tmp/ts/log | cut -c1-300
  if [ -d /proc/$pid ]; then
    echo "--- running, pid $pid"
    tailscale --socket=/tmp/ts/sock status
    grep -E '^(VmHWM|VmRSS|VmData|Threads)' /proc/$pid/status
    grep -E '^(MemFree|Cached)' /proc/meminfo
    ip addr show tailscale0 2>/dev/null
    kill $pid; sleep 2
    echo "RESULT: started"
  else
    echo "RESULT: exited"
  fi
}
try "2. tailscaled, userspace networking" --tun=userspace-networking --socks5-server=127.0.0.1:1055
try "3. tailscaled, TUN"
# With POLICY_ROUTING=1, tailscaled 1.72.1 still cannot bring the interface up
# through netlink on 2.6.21. Through the ip command of the device it can.
export TS_DEBUG_USE_IP_COMMAND=true
try "4. tailscaled, TUN, with the ip command"
echo "================ DONE ================"
sync; poweroff -f 2>/dev/null || halt -f
TEST
chmod +x rootfs/root/ts-smoke.sh

# Image layout: see the long comment in tools/emulator-smoke.sh.
echo "==> Building the image"
mkfs.jffs2 -r rootfs -o rootfs.jffs2 -e 0x20000 -l -n -p
rm -rf rootfs/opt/ts-smoke rootfs/root/ts-smoke.sh
MAIN=$((256 * 1024 * 1024)); TOTAL=$((MAIN + MAIN / 32))
rm -f ts.img
head -c "$TOTAL" /dev/zero | tr '\000' '\377' > ts.img
for spec in "$KERNEL:$((0x80000))" "$INITFS:$((0x2a0000))" "rootfs.jffs2:$((0x6a0000))"; do
  f=${spec%:*}; off=${spec##*:}
  dd if="$f" of=ts.img bs=1M oflag=seek_bytes seek="$off" conv=notrunc status=none
done

echo "==> Booting"
timeout "${BOOT_TIMEOUT:-300}" qemu-system-arm -M n810 -m 128 \
  -kernel "$KERNEL" \
  -drive file=ts.img,format=raw,if=mtd \
  -append "console=ttyS0,115200n8 root=/dev/mtdblock4 rootfstype=jffs2 rw init=/root/ts-smoke.sh" \
  -serial mon:stdio -display none -no-reboot < /dev/null > ts.log 2>&1 || true

sed -n '/================ SMOKE/,/================ DONE/p' ts.log
fail=0
grep -q 'go-probe: all .* passed' ts.log || { echo "   FAIL  go-probe"; fail=1; }
sed -n '/=== 2\. /,/=== 3\. /p' ts.log | grep -q 'RESULT: started' || {
  echo "   FAIL  tailscaled in userspace mode"; fail=1; }
sed -n '/=== 4\. /,$p' ts.log | grep -q 'RESULT: started' ||
  echo "   note  tailscaled does not start with a TUN device"
exit $fail
