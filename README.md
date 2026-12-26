# n810-modern

Modern software on the Nokia N800 and N810, running Maemo 4.1.2 (Diablo).

A cross-compilation environment targeting the device's glibc 2.5 from a current
host, and a full-system emulator running the real firmware so you can work
without hardware.

**Why:** the device still does DNS, sockets and bytes, but cannot complete a
TLS handshake with anything built after roughly 2013. OpenSSL 0.9.8e tops out
at TLS 1.0 with no ECDHE, no AES-GCM, no SNI; modern servers require TLS
1.2/1.3 with ECDHE and an AEAD cipher. No overlap, so the connection dies at
ClientHello. No certificate work fixes that.

This does not make the modern web work — nothing here renders a 2026 site. It
buys package repositories, `git`, mail, IRC, RSS, and anything networked you
write yourself.

> **One real N810 runs this now.** On 2026-09-30 we flashed the backport
> kernel to an N810 (RX-44, HW revision 801) and installed the TLS and SSH
> packages. The tablet boots to the desktop from flash. WiFi, USB mass storage
> and the OpenSSH 10.5 server work, and the server starts at boot. That tablet
> runs Diablo-Turbo, so it needs the `PREEMPT=1` kernel build (see
> [Diablo-Turbo](#diablo-turbo-needs-a-different-kernel)). Charging, power
> management and performance are still untested. All other results come from
> emulation. Flashing is reversible, but it is still a flash.

## Install it on the device

You do not need to build any of this, and you only install **one** package by
hand. Download it on a PC, copy it across by SD card or USB mass storage --
neither needs anything on the tablet -- then as root:

```sh
dpkg -i n810-modern-tls_1.1_armel.deb
```

That is the whole manual step. It has to be manual because a stock device
cannot complete a modern TLS handshake, so it cannot download anything. The
package brings OpenSSL 3.5, zlib, curl, stunnel and a current CA store:

```sh
export LD_LIBRARY_PATH=/opt/n810-modern/lib
/opt/n810-modern/bin/curl https://example.org/
```

Everything lands in `/opt/n810-modern`, alongside the stock libraries rather than
over them. Nothing already on the device changes, and `dpkg -r` removes it
cleanly.

| Package | Size | Contents |
| --- | --- | --- |
| `n810-modern-tls` | 3.2 MB | OpenSSL 3.5.8, zlib 1.3.2, curl 8.22.0, stunnel 5.80, current CA store |
| `n810-modern-ssh` | 3.2 MB | OpenSSH 10.5p1 (`Depends:` the above) |
| `n810-modern-tls-dev` | 3.8 MB | headers and link libraries, only needed to compile against them |
| `n810-modern-netsurf` | 1.8 MB | NetSurf 3.11 web browser with TLS 1.3, in the menu under Internet (`Depends:` `n810-modern-tls`) |
| `n810-modern-kernel` | 1.5 MB | 2.6.21 with backported syscalls. **Installing does not flash**; run `n810-modern-flash-kernel` deliberately. **Do not use it on Diablo-Turbo** (see below) |

Verified by installing them on the real Diablo userland under emulation, with
the device's own dpkg 1.14.7maemo5 (`tools/deb-smoke.sh`).

### After the first one, it updates itself

`n810-modern-tls` also installs `n810-modern-update`, which fetches everything
else over TLS 1.3:

```sh
n810-modern-update                          # what is available
n810-modern-update install n810-modern-ssh
n810-modern-update upgrade
```

Only the first package has to arrive by hand, because a stock device cannot
complete a modern handshake to download anything. Once it is installed the
device has curl with a current CA store, and the rest is one command.

**`apt` cannot do this**, which is worth knowing before you try: apt's
transport methods link against the system OpenSSL 0.9.8, not the copy under
`/opt/n810-modern`, so apt still cannot reach an HTTPS host after installing
this. Pointing apt at the repository would need an `/etc/hosts` hijack and a
hardcoded GitHub IP fronted by stunnel. The updater avoids all of that.

Authenticity comes from the TLS connection: certificates are verified against
the shipped CA store, so there is no GPG keyring to manage and no 2008-era
`gpgv` compatibility to worry about. The SHA-256 in the index catches
truncation and corruption, not a hostile server.

### The SSH server

From version 1.1, `n810-modern-ssh` sets up the OpenSSH 10.5 server and
starts it at boot from `/etc/init.d/n810-modern-sshd`. The install does these
steps:

- It makes the host keys in `/opt/n810-modern/etc/ssh`.
- It adds an `sshd` user if the device has none.
- It changes the password field of `user` from `!` to `*`. OpenSSH without
  PAM refuses all logins to an account with `!`, keys too. With `*`, the
  account still refuses all passwords.
- It selects the port: 22, or 2222 when Diablo's own `openssh-server` is
  enabled. The setting is in `/etc/default/n810-modern-sshd`.

Logins are by key only. Put your public key on the tablet, then connect:

```sh
mkdir -p /home/user/.ssh                               # on the tablet
cat id_ed25519.pub >> /home/user/.ssh/authorized_keys
chown -R user /home/user/.ssh
chmod 700 /home/user/.ssh
chmod 600 /home/user/.ssh/authorized_keys

ssh -p 2222 user@<tablet-ip>                           # on your computer
```

For root, run `sudo gainroot` in that session. This needs R&D mode.

To move the server to port 22, remove the old server with
`dpkg -r openssh-server`, set `SSHD_PORT=22` in
`/etc/default/n810-modern-sshd`, and run
`/etc/init.d/n810-modern-sshd restart`.

### NetSurf

`n810-modern-netsurf` is the NetSurf 3.11 web browser. It fetches with our
curl and OpenSSL, so it opens HTTPS sites that the stock browser cannot reach.
We found no earlier NetSurf build for the N800 or N810. The install puts it in
the menu under Internet:

```sh
n810-modern-update install n810-modern-netsurf
```

It uses NetSurf's framebuffer frontend, which draws through the tablet's own
SDL 1.2 into an X11 window. It also uses Nokia's fonts in `/usr/share/fonts`,
so the package ships no fonts. The full-screen key toggles full screen.

NetSurf has its own layout engine and Duktape JavaScript. Simple sites work,
for example Wikipedia's mobile pages. Sites that need a modern browser engine
do not work. On the tablet, a page uses about 33 MB of memory.

To build it, run `tools/build-netsurf.sh` after the curl build. The host also
needs `pkg-config`, `bison`, `flex`, `gperf`, `zlib1g-dev`, `libpng-dev` and
`imagemagick`.

### Diablo-Turbo needs a different kernel

Diablo-Turbo is a community update from 2011. It replaces the modules in the
initfs (`g_file_storage`, `g_ether`, `ipv6`, `jbd`, `ext3` and others) with
modules for a kernel with preemption. The kernel in the `n810-modern-kernel`
package has no preemption. On a Diablo-Turbo tablet it boots, but USB mass storage
does not work:

```
g_file_storage: Unknown symbol preempt_schedule
```

To find out if your tablet runs Diablo-Turbo, look for its packages:

```sh
dpkg -l | grep -E 'dt-init-scripts|kernel-dt'
```

For Diablo-Turbo, use `zImage-2.6.21-backport-preempt-diablo-turbo` from
the [v1.1 release](https://github.com/mitoyarzun/n810-modern/releases/tag/v1.1).
Flash it from a computer (see [Flashing from a Mac](#flashing-from-a-mac)).
To build it yourself, set `PREEMPT=1`:

```sh
PREEMPT=1 tools/mk-kernel-2621-backport.sh
```

This build sets `CONFIG_PREEMPT=y`. It also removes `preempt` from the module
version string, because the Diablo-Turbo modules do not have it. Without that
change, the kernel refuses all modules, WiFi too. Do not use this build on
stock Diablo: Nokia built its modules without preemption.

`ramzswap` (compressed swap) still does not load. It needs a Diablo-Turbo
kernel patch that this build does not have.

### Flashing from a Mac

Nokia's flasher does not run on Apple Silicon. Use
[0xFFFF](https://github.com/pali/0xFFFF) with Homebrew's `libusb-compat`.
0xFFFF refuses libusb-1.0, and macOS has no libusb 0.1, so remove that check
in `src/usb-device.c` before you build. USB enumeration on macOS is fast
enough for the NOLO window.

Boot the kernel from RAM first. This does not change the flash:

```sh
0xFFFF -m kernel:zImage -l -b    # then turn the tablet off, connect USB, turn it on
```

If the kernel works, flash it:

```sh
0xFFFF -m kernel:zImage -f -r
```

Do not use `-I` together with `-l` or `-f`. `-I` runs alone, and 0xFFFF does
not do the other operations.

0xFFFF cannot read the flash, so it cannot back up the kernel that is there.
On stock Diablo, the kernel in the Nokia firmware image is the backup. On
Diablo-Turbo, keep the Diablo-Turbo kernel image before you flash.

## Building it yourself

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
3.5.8 and stunnel 5.80, installs a current CA store, and runs both test suites
against the device's own glibc 2.5 under QEMU — including a real TLS 1.3
handshake. Result: `dist/n810-modern-diablo-armel.tar.gz`, 5.3 MB, unpacks to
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
tools/mk-sdcard.sh                     # sd.img, the four .deb files on FAT16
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
So `STOCK=1` writes a root password you know, `n810`, and that is the one
change to the image you would not find on a real tablet. On the tablet screen,
open X Terminal:

```sh
su -                                   # password: n810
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

Four packages in `/opt/n810-modern`, all alongside the stock libraries rather
than over them:

| | |
| --- | --- |
| OpenSSL | 3.5.8 |
| stunnel | 5.80 |
| zlib | 1.3.2 |
| curl | 8.22.0 |

Both OpenSSL providers load, RSA and EC keygen work, TLS 1.3 to `example.org`
verifies, and an expired certificate is correctly refused. stunnel turns a
plain-HTTP client into a verified TLS 1.3 connection, which is how stock
applications get modern TLS without being rebuilt. curl reports:

```
curl 8.22.0 (arm-unknown-linux-gnueabi) libcurl/8.22.0 OpenSSL/3.5.8 zlib/1.3.2
```

All verified on the real firmware and kernel under emulation.

**On one real N810 (Diablo-Turbo):** the `PREEMPT=1` kernel boots from flash,
WiFi and USB mass storage work, `curl` and OpenSSH 10.5 run, and the SSH
server starts at boot. Still untested on hardware: the TLS handshake numbers,
real timings, the RTC clock, charging and flash wear.

NetSurf 3.11 runs on the real N810 as a browser with TLS 1.3 (see
[NetSurf](#netsurf)). Next: `git`.

[APPS.md](APPS.md) is the backlog: what can realistically run on this device
and why, checked against the actual firmware rather than the spec sheet.

## Tools

```
build-in-docker.sh      everything below, in a container
setup-host.sh           cross-compiler and prerequisites
mk-sysroot.sh           27 MB Diablo sysroot, checksummed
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
mk-kernel-2628.sh       rebase Nokia's Diablo patches onto vanilla 2.6.28
mk-debs.sh              package the build as installable .deb files
deb-smoke.sh            install those packages on the device's own dpkg
mk-pages-repo.sh        build the static tree GitHub Pages serves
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

## Also

- [CAVEATS.md](CAVEATS.md) — failures that do not announce themselves. Read
  this before debugging anything.
- [APPS.md](APPS.md) — what is realistic to port, and what is not.
- [DECISIONS.md](DECISIONS.md) — what the device ships, and why this is built
  the way it is.
- [BUILDLOG.md](BUILDLOG.md) — the long form: every failure, with the logs.
- [maemo-react](https://github.com/mitoyarzun/maemo-react) — React applications
  on the tablet, built on this toolchain. It lived in `maemo-react/` here until
  2026-10-07.

Prior work: [Maemo In Qemu](https://www.slideshare.net/hrw/maemo-in-qemu-presentation),
[ssvb/linux-n810](https://github.com/ssvb/linux-n810),
[Diablo Community Project](https://wiki.maemo.org/Diablo_Community_Project).

MIT licensed. Nokia's firmware is downloaded from community mirrors at build
time, not redistributed here.
