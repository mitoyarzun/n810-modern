# Install and use n810-modern on the tablet

[README.md](README.md) has the first install. This page has the details of
each package.

## In a terminal

As root on the tablet:

```sh
echo 'deb http://maemo.72.cl diablo user' > /etc/apt/sources.list.d/maemo-72-cl.list
apt-get update
apt-get install n810-modern-tls n810-modern-ssh
```

Or copy a package from the
[releases](https://github.com/mitoyarzun/n810-modern/releases) to the tablet,
by memory card or USB, and run `dpkg -i n810-modern-tls_1.1_armel.deb`.

## After the first one, it updates itself

`n810-modern-tls` also installs `n810-modern-update`, which fetches everything
else over TLS 1.3:

```sh
n810-modern-update                          # what is available
n810-modern-update install n810-modern-ssh
n810-modern-update upgrade
```

Once `n810-modern-tls` is installed, the device has curl with a current CA
store, and the rest is one command.

**`apt` cannot read this index.** The transport methods of apt link against
the system OpenSSL 0.9.8, so apt cannot reach an HTTPS host. The apt repository
at `http://maemo.72.cl` uses plain HTTP for that reason. It has
TLS, SSH, NetSurf, the kernel, and applications made with
[maemo-react](https://github.com/mitoyarzun/maemo-react), but no signature.
`n810-modern-tls-dev` comes only from the GitHub release.

Authenticity comes from the TLS connection: certificates are verified against
the shipped CA store, so there is no GPG keyring to manage and no 2008-era
`gpgv` compatibility to worry about. The SHA-256 in the index catches
truncation and corruption, not a hostile server.

## The SSH server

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

## NetSurf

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

## Diablo-Turbo needs a different kernel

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

## Flashing from a Mac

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
