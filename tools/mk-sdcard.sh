#!/usr/bin/env bash
# Build an SD card image holding the .deb packages, for the emulated tablet.
#
#   tools/mk-debs.sh        # once, builds the packages
#   tools/mk-sdcard.sh      # this
#   IMG=flash-stock.img SD=sd.img tools/emulator-gui.sh
#
# This is how the packages reach a real device: you copy them to a card on a
# PC and put the card in the tablet. A stock device cannot download them,
# because it cannot complete a modern TLS handshake -- which is the whole
# reason the first package has to arrive by hand.
#
# The layout matches what Diablo expects, so no guest change is needed:
#
#     /etc/fstab:  /dev/mmcblk0p1  /media/mmc1  vfat  rw,noauto,...,uid=29999
#
# So: an MBR, one FAT16 partition, and nothing else. The partition starts at
# sector 2048 because that is what every card formatted this century does.
#
# NO LOOP DEVICE AND NO PRIVILEGED CONTAINER. mkfs.vfat formats a plain file,
# mcopy writes into that file without mounting it, and dd places it inside the
# image. `docker run --privileged` would be needed for the mount route, and is
# not needed here.
#
# Needs: dosfstools (mkfs.vfat), mtools (mcopy), fdisk (sfdisk).
set -euo pipefail

WORK="${1:-$PWD/emulator}"
DIST="${DIST:-$PWD/dist}"
OUT="$WORK/${SD_NAME:-sd.img}"
SIZE_MB="${SIZE_MB:-64}"
START=2048                       # sectors, 512 bytes each -- 1 MiB in

for t in mkfs.vfat mcopy sfdisk; do
  command -v "$t" >/dev/null || { echo "$t not found -- apt install dosfstools mtools fdisk"; exit 1; }
done
ls "$DIST"/n810-modern-*.deb >/dev/null 2>&1 || { echo "no packages -- run tools/mk-debs.sh"; exit 1; }
mkdir -p "$WORK"

PART="$WORK/.sd-part.tmp"
trap 'rm -f "$PART"' EXIT

echo "==> Formatting a ${SIZE_MB} MB FAT16 partition"
PART_BYTES=$(( SIZE_MB * 1024 * 1024 - START * 512 ))
rm -f "$PART"
head -c "$PART_BYTES" /dev/zero > "$PART"
mkfs.vfat -F 16 -n N810MODERN "$PART" >/dev/null

echo "==> Copying the packages in"
for f in "$DIST"/n810-modern-*.deb; do
  mcopy -i "$PART" "$f" ::
  echo "    $(basename "$f")  $(du -h "$f" | cut -f1)"
done

# A card someone finds in a drawer in five years should say what it is for.
INSTALL="$WORK/.sd-install.tmp"
trap 'rm -f "$PART" "$INSTALL"' EXIT
cat > "$INSTALL" <<'TXT'
n810-modern -- modern TLS for Maemo 4.1.2 (Diablo)

Install ONE package by hand. Everything else follows over TLS 1.3.

On the tablet, open X Terminal and become root:

    sudo gainroot             (a real tablet needs R&D mode for this)

Then:

    dpkg -i /media/mmc1/n810-modern-tls_1.1_armel.deb

If /media/mmc1 is empty, mount the card first:

    mount /media/mmc1

Check that it works:

    export LD_LIBRARY_PATH=/opt/n810-modern/lib
    /opt/n810-modern/bin/openssl version
    /opt/n810-modern/bin/curl https://example.org/

After that, the device fetches the rest itself:

    n810-modern-update
    n810-modern-update install n810-modern-ssh

Everything lives in /opt/n810-modern, beside the stock libraries rather than
over them. Nothing already on the device changes. `dpkg -r` removes it.

n810-modern-kernel is a flash. Installing it does NOT flash anything; you run
n810-modern-flash-kernel deliberately, and it backs up the running kernel
first. Do not flash it on Diablo-Turbo. This version has run only in the
emulator; version 1.0 ran on one N810 with Diablo-Turbo, but USB mass storage
did not start.
TXT
mcopy -i "$PART" "$INSTALL" ::INSTALL.TXT

echo "==> Writing the partition table"
rm -f "$OUT"
head -c $(( SIZE_MB * 1024 * 1024 )) /dev/zero > "$OUT"
# type 6 is FAT16, which is what Diablo's vfat driver and every card reader
# expect at this size. sfdisk on a regular file writes sector 0 and stops.
printf 'label: dos\nstart=%s, type=6, bootable\n' "$START" |
  sfdisk --quiet "$OUT" >/dev/null
dd if="$PART" of="$OUT" bs=1M oflag=seek_bytes seek=$(( START * 512 )) \
   conv=notrunc status=none

echo
echo "    $OUT  $(du -h "$OUT" | cut -f1)"
sfdisk -l "$OUT" 2>/dev/null | sed -n '/Device/,$p' | sed 's/^/    /'
echo
echo "==> Ready. It appears in the guest as /dev/mmcblk0p1, mounted at /media/mmc1."
