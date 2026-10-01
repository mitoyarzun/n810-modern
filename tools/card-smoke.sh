#!/usr/bin/env bash
# Install a package FROM THE SD CARD, on the real Diablo userland, under
# emulation.
#
#   tools/mk-debs.sh
#   tools/mk-sdcard.sh
#   tools/card-smoke.sh
#
# tools/deb-smoke.sh stages the packages inside the rootfs, which proves dpkg
# accepts them but says nothing about how they arrive. This is the path a real
# device takes: a FAT card, Diablo's own fstab entry, and dpkg reading from
# /media/mmc1.
#
# It runs on a THROWAWAY COPY of the stock tree, so flash-stock.img is never
# booted and stays pristine.
set -euo pipefail

WORK="${1:-$PWD/emulator}"
TREE="${TREE:-rootfs.clean}"
SD="${SD:-sd.img}"

[ -d "$WORK/$TREE" ] || { echo "no $TREE -- run STOCK=1 tools/emulator-gui-build.sh"; exit 1; }
[ -f "$WORK/$SD" ]   || { echo "no $SD -- run tools/mk-sdcard.sh"; exit 1; }
command -v qemu-system-arm >/dev/null || { echo "qemu-system-arm not found"; exit 1; }
command -v mkfs.jffs2 >/dev/null      || { echo "mkfs.jffs2 not found"; exit 1; }

cd "$WORK"
KERNEL="${KERNEL_OVERRIDE:-$(ls unpacked/kernel_* | head -1)}"
INITFS=$(ls unpacked/initfs_* | head -1)

echo "==> Copying the stock tree, so the delivered image is never booted"
rm -rf rootfs.cardtest && cp -a "$TREE" rootfs.cardtest

cat > rootfs.cardtest/root/card-test.sh <<'TEST'
#!/bin/sh
exec >/dev/console 2>&1
mount -t proc proc /proc 2>/dev/null
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
export HOME=/root
echo "================ CARD SMOKE ================"

# THE MMC BLOCK MAJOR IS 254 ON THIS KERNEL, not the 179 that MMC_BLOCK_MAJOR
# is on most builds -- 2.6.21 allocates it dynamically from the top of the
# range. So read it rather than assume it; a hardcoded mknod produces a node
# that points at nothing, and mount fails with no useful message.
#
# A normal boot never does this: udev runs from rcS and takes the major from
# sysfs. We are running as init, so rcS never ran and /dev has only the 39
# static nodes the firmware ships.
if [ ! -e /dev/mmcblk0p1 ]; then
	maj=$(awk '$4=="mmcblk0p1"{print $1}' /proc/partitions)
	min=$(awk '$4=="mmcblk0p1"{print $2}' /proc/partitions)
	echo "creating /dev/mmcblk0p1 as $maj:$min (from /proc/partitions)"
	mknod /dev/mmcblk0p1 b "$maj" "$min" || echo "    mknod FAILED"
fi

echo
echo "--- the card, through Diablo's own fstab entry ---"
# vfat and msdos are built into this kernel; /proc/filesystems lists both, and
# the firmware ships no fat modules at all.
mount /media/mmc1 && echo "    mounted" || echo "    MOUNT FAILED"
ls /media/mmc1 | sed 's/^/    /'

echo
echo "--- installing from the card, as you would by hand ---"
dpkg -i /media/mmc1/n810-modern-tls_1.1_armel.deb 2>&1 | sed 's/^/    /'

echo
echo "--- and it runs ---"
export LD_LIBRARY_PATH=/opt/n810-modern/lib
/opt/n810-modern/bin/openssl version 2>&1 | sed 's/^/    /'
/opt/n810-modern/bin/curl --version 2>&1 | head -1 | sed 's/^/    /'

echo
echo "--- root has the password the build documented ---"
# Proof that su works on the tablet screen, without leaking the plaintext.
grep '^root:' /etc/passwd | cut -d: -f1,2 | sed 's/^/    /'

echo "================ CARD DONE ================"
sync; poweroff -f 2>/dev/null || halt -f 2>/dev/null || exec /bin/sh
TEST
chmod +x rootfs.cardtest/root/card-test.sh

echo "==> Building the image"
mkfs.jffs2 -r rootfs.cardtest -o cardtest.jffs2 -e 0x20000 -l -n -p
MAIN=$((256 * 1024 * 1024)); TOTAL=$((MAIN + MAIN / 32))
rm -f cardtest.img
head -c "$TOTAL" /dev/zero | tr '\000' '\377' > cardtest.img
for spec in "$KERNEL:$((0x80000))" "$INITFS:$((0x2a0000))" "cardtest.jffs2:$((0x6a0000))"; do
  f=${spec%:*}; off=${spec##*:}
  dd if="$f" of=cardtest.img bs=1M oflag=seek_bytes seek="$off" conv=notrunc status=none
done

echo "==> Booting with the card attached"
timeout "${BOOT_TIMEOUT:-600}" qemu-system-arm -M n810 -m 128 \
  -kernel "$KERNEL" \
  -drive file=cardtest.img,format=raw,if=mtd \
  -drive "file=$SD,format=raw,if=sd" \
  -append "console=ttyS0,115200n8 root=/dev/mtdblock4 rootfstype=jffs2 rw init=/root/card-test.sh" \
  -serial mon:stdio -display none -no-reboot < /dev/null > cardtest.log 2>&1 || true

sed -n '/CARD SMOKE/,/================ CARD DONE/p' cardtest.log
rm -rf rootfs.cardtest

grep -q "OpenSSL 3" cardtest.log && grep -q "curl 8" cardtest.log &&
  echo "Card smoke test passed." || { echo "FAILURES ABOVE."; exit 1; }
