# Build n810-modern and run the emulator

## Quickstart

**Docker is required, not a convenience.** The build unpacks 2008 Debian
packages containing hardlinked files, which fails on macOS shared filesystems;
the build tree lives in a Docker volume. See [CAVEATS.md](CAVEATS.md).

On Linux, Docker alone should be enough — untested, see [Tested on](#tested-on).
macOS, which is what this has actually been run on:

```sh
brew install colima docker
colima start --cpu 4 --memory 8 --disk 60
```

Do **not** use Homebrew's QEMU — the `n810` machine was removed in QEMU 9.2,
and `qemu-arm` user-mode does not run on macOS at all. The container has the
right versions.

```sh
tools/build-in-docker.sh
```

Fetches a Diablo sysroot from the community mirrors, cross-compiles OpenSSL
3.5.8, stunnel 5.80, zlib and curl, installs a current CA store, and runs the test suites
against the device's own glibc 2.5 under QEMU — including a real TLS 1.3
handshake. Result: `dist/n810-modern-diablo-armel.tar.gz`, about 7 MB, unpacks to
`/opt/n810-modern` on the device.

| Host | Clean build |
| --- | --- |
| Apple M4, native arm64 container | 1m 30s |
| x86-64, 4 cores, Debian 13 | ~15m (earlier tree, see below) |

Runs native by default; `PLATFORM=linux/amd64` to match a specific build host.

### Tested on

**macOS 26.6.1, Apple M4, colima + Docker.** Specifically:

| | macOS 26.6.1 / M4 | Debian 13 / x86-64 |
| --- | --- | --- |
| `build-in-docker.sh` (cold, empty volume) | ✅ | earlier tree |
| `qemu-smoke.sh`, `qemu-stunnel-test.sh` | ✅ | earlier tree |
| `build-zlib.sh`, `build-curl.sh`, `qemu-curl-test.sh` | ✅ | not run |
| `mk-diablo-emulator.sh`, `emulator-smoke.sh` | ✅ | ✅ |
| `emulator-gui-build.sh` + native window | ✅ | — |
| `emulator-gui.sh` (VNC) | not run | ✅ |

macOS has run everything except the VNC frontend, which is the same image
served differently. "Earlier tree" means it passed on Linux before the zlib,
curl and header-precedence changes, and has not been re-run since.

The one host-specific problem we know about — hardlink extraction failing on
shared filesystems — is macOS-only, and is already worked around. Everything
else ought to be portable. That is an expectation, not a test result.

Windows and WSL: entirely untried.

**PRs welcome for other operating systems.** If you run it somewhere new,
the useful thing to report is the output of `tools/build-in-docker.sh` and your
host, container runtime and architecture — most failures here are silent or
name the wrong cause, so raw output beats a summary.

### Running it in a native window (macOS)

The emulator scripts use VNC because they are written to run anywhere,
including headless. For a real window on macOS you need your own QEMU: the
`n810` machine was removed in **9.2**, and Homebrew ships 11.x, so no packaged
build can run this.

QEMU 9.1.3 is the last release with the machine, and one target builds in
well under a minute:

```sh
curl -O https://download.qemu.org/qemu-9.1.3.tar.xz
tar xf qemu-9.1.3.tar.xz && cd qemu-9.1.3
python3 -m venv /tmp/qemu-py && /tmp/qemu-py/bin/pip install distlib
./configure --target-list=arm-softmmu --enable-cocoa --disable-docs \
            --disable-tools --disable-guest-agent --python=/tmp/qemu-py/bin/python3
make -j$(sysctl -n hw.ncpu)
```

The `distlib` venv is needed because QEMU's build bootstraps its own virtualenv
and current Homebrew Python does not ship it.

The image still has to be built in the container -- `mkfs.jffs2` and `0xFFFF`
are Linux-only -- so copy it out and run it natively:

```sh
docker run --rm -v n810-build:/work -v "$PWD/dist/emulator:/out" ubuntu:24.04 \
  sh -c 'cp /work/emulator/flash-gui.img /work/emulator/unpacked/kernel_* /out/'

./build/qemu-system-arm -M n810 -m 128 \
  -kernel dist/emulator/kernel_* \
  -drive file=dist/emulator/flash-gui.img,format=raw,if=mtd \
  -append "console=ttyS0,115200n8 root=/dev/mtdblock3 rootfstype=jffs2 rw init=/linuxrc" \
  -display cocoa
```

Mouse is the touchscreen, keyboard is the tablet's. Use `flash.img` and
`init=/bin/sh` instead for a shell rather than the desktop.

### The real firmware, no hardware needed

![The Diablo desktop under QEMU](docs/desktop.png)

Nokia's final N810 release, on the emulated device: the Hildon desktop at
800x480, the tablet's own resolution. No hardware. This is a `screendump` from
the QEMU monitor, taken about ten minutes after the boot starts.

```sh
tools/mk-diablo-emulator.sh     # fetch and unpack Nokia's final N810 release
tools/emulator-smoke.sh         # run our binaries on the real 2.6.21 kernel
tools/emulator-gui-build.sh     # and, if you want it, the desktop
tools/emulator-gui.sh           # over VNC, loopback, password printed at start
```

`emulator-smoke.sh` answers what static checks and user-mode QEMU cannot:
whether the real kernel serves every syscall the binaries make. It does.

### A stock tablet, and the package on a card

`STOCK=1` builds the firmware as Nokia shipped it, plus only the patches that
make it boot under QEMU: no `/opt/n810-modern` inside the image, and the task
navigator keeps its contacts button. `mk-sdcard.sh` then puts the `.deb` files
on an SD card image, which is how they reach a real device. Together they let
you run the install yourself, on a device that has never seen the packages:

```sh
STOCK=1 tools/emulator-gui-build.sh    # flash-stock.img, no /opt inside
tools/mk-sdcard.sh                     # sd.img, the .deb files on FAT16
tools/emulator-in-docker.sh            # boot it, VNC on 127.0.0.1:5901
```

The card is an MBR with one FAT16 partition, which is what Diablo's own
`/etc/fstab` expects:

```
/dev/mmcblk0p1  /media/mmc1  vfat  rw,noauto,nodev,noexec,nosuid,utf8,uid=29999
```

The stock 2.6.21 kernel enumerates it under QEMU -- `mmcblk0: mmc0:4567 QEMU!
65536KiB` -- and `udev`, which Diablo starts from `rcS`, creates the node.

Stock Diablo gives you no way to become root: `sudo gainroot` refuses unless
R&D mode is on, and nobody has the plaintext for the root hash Nokia shipped.
So `STOCK=1` makes `sudo gainroot` work without R&D mode, and writes a root
password you know, `n810`. You would not find these two changes on a real tablet.
On the tablet screen, open X Terminal:

```sh
sudo gainroot
mount /media/mmc1
dpkg -i /media/mmc1/n810-modern-tls_1.1_armel.deb
```

`tools/emulator-in-docker.sh` exists because the `n810` machine was removed in
QEMU 9.2 and Homebrew ships 11.x, so no packaged build on macOS can run this.
Ubuntu 24.04 still ships 8.2, which can. The VNC port is published to the
host's loopback only.

**Run one emulator at a time.** With several QEMU instances competing for the
host's cores, the emulated OMAP DMA controller raises interrupts the kernel
cannot account for, and the guest drowns in them:

```
Spurious DMA IRQ for lch 9
printk: 2391421 messages suppressed.
```

A boot that stormed like this had not reached the desktop after ten minutes,
and `dpkg -i` stalled part-way. The same image alone on the host reaches the
desktop and reads the card at about 1 MB/s. Nothing is wrong with the card or
the image; the emulator is simply starved. Boots without a card attached never
showed the message at all, which is what makes it look like a card problem.

The guest mounts its root read-write, so **every boot writes to
`flash-stock.img`** and the image stops being stock the first time you use it.
To get a fresh one, run `STOCK=1 tools/emulator-gui-build.sh` again; it rebuilds
from the untouched extraction, so it costs a few minutes and no download. The
card image is separate, and installing a package does not change it.

### On the device

```sh
tar xzf n810-modern-diablo-armel.tar.gz -C /opt
export LD_LIBRARY_PATH=/opt/n810-modern/lib
/opt/n810-modern/bin/openssl version -a
```

A stock device has no `openssl` CLI, no `wget`, no `curl` and no Python — only
the `libssl0.9.8` library. Plan how you will get files onto it; USB mass
storage needs nothing installed.

## Status

All of this goes in `/opt/n810-modern`, alongside the stock libraries rather
than over them:

| | |
| --- | --- |
| OpenSSL | 3.5.8 |
| stunnel | 5.80 |
| zlib | 1.3.2 |
| curl | 8.22.0 |
| OpenSSH | 10.5p1 |
| NetSurf | 3.11 |

Both OpenSSL providers load, RSA and EC keygen work, TLS 1.3 to `example.org`
verifies, and an expired certificate is correctly refused. stunnel turns a
plain-HTTP client into a verified TLS 1.3 connection, which is how stock
applications get modern TLS without being rebuilt. curl reports:

```
curl 8.22.0 (arm-unknown-linux-gnueabi) libcurl/8.22.0 OpenSSL/3.5.8 zlib/1.3.2
```

The real firmware and kernel run OpenSSL, stunnel and curl under emulation. The TLS
connections above are from user-mode QEMU, because the emulated tablet has no
network.

**On one real N810 (Diablo-Turbo):** the `PREEMPT=1` kernel boots from flash,
WiFi and USB mass storage work, `curl` and OpenSSH 10.5 run, and the SSH
server starts at boot. A newer build of that kernel, started from RAM, runs
Go 1.22 and Tailscale 1.72.1: [BUILDLOG.md](BUILDLOG.md), section 15, has the
times and the memory. Still open on hardware: the speed of TLS, the RTC battery,
charging and flash wear.

NetSurf 3.11 runs on the real N810 as a browser with TLS 1.3 (see
[NetSurf](INSTALL.md#netsurf)).

[APPS.md](APPS.md) is the backlog: what can realistically run on this device
and why, checked against the actual firmware rather than the spec sheet.

## Tools

```
build-in-docker.sh      everything below, in a container
setup-host.sh           cross-compiler and prerequisites
mk-sysroot.sh           30 MB Diablo sysroot, checksummed
env.sh                  cross-env: modern GCC -> glibc 2.5
build-openssl.sh        OpenSSL 3.5 LTS for armv6
mk-truststore.sh        current CA store, checksum-verified
build-stunnel.sh        stunnel 5.80 against the above
build-zlib.sh           zlib 1.3.2 (the device's 1.2.3 is too old, and CVE-ridden)
build-curl.sh           curl 8.22.0 against our OpenSSL and zlib
build-openssh.sh        OpenSSH 10.5p1 -- a shell and scp on the device
build-netsurf.sh        NetSurf 3.11, framebuffer frontend on SDL 1.2
fix-netsurf-keys.py     the N810 keyboard in NetSurf: Enter, Fn, full screen
check-artifact.sh       static checks: will this run on the device
qemu-smoke.sh           run it on the device's own glibc 2.5
qemu-stunnel-test.sh    plain HTTP in, verified TLS 1.3 out
qemu-curl-test.sh       fetch a page; confirm a bad certificate is refused
mk-diablo-emulator.sh   fetch and unpack the real firmware
emulator-smoke.sh       run it on the real 2.6.21 kernel
probe-kernel.sh         ask that kernel what it supports (TUN, audio, iptables)
mk-kernel-2621-backport.sh  Nokia's own kernel, plus the syscalls it lacks (PREEMPT=1 for Diablo-Turbo)
backport-syscalls.py    the futex, epoll, pipe2, accept4, ppoll, socket-flag and signal patches
go-probe/               does the Go runtime work on this kernel: 13 checks
build-tailscale.sh      Tailscale 1.72.1 and go-probe for armv6, with Go 1.22
tailscale-smoke.sh      start both on the backport kernel, in the emulator
mk-tailscale-deb.sh     Tailscale and its status bar icon, as one .deb
mk-kernel-2628.sh       rebase Nokia's Diablo patches onto vanilla 2.6.28
mk-debs.sh              package the build as installable .deb files
deb-smoke.sh            install those packages on the device's own dpkg
mk-pages-repo.sh        build the static tree GitHub Pages serves
mk-apt-repo.sh          an apt repository and a memory card for the Application manager
upload-apt-repo.sh      put that repository in a Cloudflare R2 bucket
update-smoke.sh         fetch and verify a package with the device's own curl
emulator-gui-build.sh   build an image that reaches the desktop
emulator-gui.sh         boot that, over VNC
mk-sdcard.sh            an SD card holding the .deb files, as /media/mmc1
card-smoke.sh           install one of them from that card, not from the rootfs
emulator-in-docker.sh   boot the emulator where the host has no usable QEMU
fb-autoupdate.c         forces the panel to refresh; built for the guest
device-smoke-test.sh    run this on the tablet itself
```

Three test levels, each catching what the one above cannot:

| | Runs on | Catches |
| --- | --- | --- |
| `check-artifact.sh` | nothing — static | symbol versions, ABI note, IFUNC, NEEDED |
| `qemu-smoke.sh` | device's glibc 2.5, host kernel and network | loading, crypto, real TLS handshakes |
| `emulator-smoke.sh` | real 2.6.21 kernel and userland | whether the kernel serves the syscalls |

`browser/` runs the emulated tablet in a web page, with QEMU compiled to
WebAssembly: see [browser/README.md](browser/README.md).

## The flags that matter

Cross-compiling for a 2008 device from a 2026 host fails in ways that are
silent on the host and fatal on the device. Handled in `tools/env.sh` and
`tools/build-openssl.sh`.

| Flag | Without it |
| --- | --- |
| `-B$SYSROOT/usr/lib` | Links the host's `crt1.o`, whose ABI note demands Linux 3.2. Device loader refuses: `FATAL: kernel too old`. |
| `-nostdinc -isystem …` | Compiles against the host's glibc headers, which sit ahead of the sysroot even with `--sysroot`. |
| `-U_FILE_OFFSET_BITS -U_TIME_BITS` | Ubuntu enables 64-bit time_t and LFS by default on 32-bit targets. glibc 2.5 predates both. |
| `-fgnu89-inline` | glibc 2.5's `string2.h` uses GNU89 `extern __inline`; GCC's C99 rules emit it everywhere. |
| `-DBROKEN_CLANG_ATOMICS` | GCC calls into `libatomic`, whose entry points are all `IFUNC`. glibc 2.5 predates IFUNC. |

Four of the five exist because the **host** is modern, not because the target
is old.
