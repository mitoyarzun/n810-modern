# n810-modern

Modern software for the Nokia N800 and N810 with Maemo 4.1.2 (Diablo): current
TLS, SSH and a small web browser. The repository also has the cross-compiler
setup, and an emulator that runs the real firmware.

The tablet cannot connect to modern HTTPS servers, because its OpenSSL 0.9.8e
stops at TLS 1.0. These packages add OpenSSL 3.5 in `/opt/n810-modern`. They do
not replace the libraries of the tablet.

![The Diablo desktop under QEMU](docs/desktop.png)

With an AI agent, point it at this repository: it finds the steps in
[AGENTS.md](AGENTS.md).

## Install

On the tablet, in the Application manager:

1. Open **Tools > Application catalogue** in the menu and tap **New**.
2. Type a name and the web address **http://maemo.72.cl**. Leave the other
   fields as they are.
3. Install SSH or NetSurf from **Browse installable applications**. TLS comes
   with them. The list also has applications made with
   [maemo-react](https://github.com/mitoyarzun/maemo-react): Tocata (a
   Spotify remote), HN Reader, Zork I and 2048.

A stock tablet cannot use modern HTTPS, so this address is plain HTTP, and the
packages have no signature. If you do not trust your network,
copy the packages from the
[releases](https://github.com/mitoyarzun/n810-modern/releases) with a computer.
[INSTALL.md](INSTALL.md) has that way, the terminal commands, the SSH setup and
the kernel.

| Package | Contents |
| --- | --- |
| `n810-modern-tls` | OpenSSL 3.5.8, curl 8.22.0, stunnel 5.80, zlib 1.3.2, current CA store |
| `n810-modern-ssh` | OpenSSH 10.5 server and client |
| `n810-modern-netsurf` | NetSurf 3.11 web browser with TLS 1.3 |
| `n810-modern-kernel` | 2.6.21 kernel with more system calls. The install does not flash it |

`n810-modern-tls-dev` has the headers for a compiler. It comes only from the
[GitHub release](https://github.com/mitoyarzun/n810-modern/releases/tag/v1.2).

**Do not flash `n810-modern-kernel` on Diablo-Turbo.** It needs
[a different kernel](INSTALL.md#diablo-turbo-needs-a-different-kernel).

## Use it

```sh
export LD_LIBRARY_PATH=/opt/n810-modern/lib
/opt/n810-modern/bin/curl https://example.org/
```

## Build

You need Docker. The result is `dist/n810-modern-diablo-armel.tar.gz`.

```sh
tools/build-in-docker.sh
```

[BUILDING.md](BUILDING.md) has the build, the emulator, the tests and the tools.

## Status

TLS, SSH, NetSurf and the Diablo-Turbo kernel run on one real N810. A newer
build of that kernel can also run Go 1.22 and [Tailscale](APPS.md#tailscale). It
ran on the same N810 from RAM only, and it is not in a release yet, so build it
from source. Charging and power management with the new kernel have no test on
hardware. [BUILDING.md](BUILDING.md#status) has the details.

## More

- [CAVEATS.md](CAVEATS.md): failures that give no clear error. Read it first when you debug.
- [APPS.md](APPS.md): what can run on this device.
- [DECISIONS.md](DECISIONS.md): why the build is the way it is.
- [BUILDLOG.md](BUILDLOG.md): the full log of the work.

Prior work: [Maemo In Qemu](https://www.slideshare.net/hrw/maemo-in-qemu-presentation),
[ssvb/linux-n810](https://github.com/ssvb/linux-n810),
[Diablo Community Project](https://wiki.maemo.org/Diablo_Community_Project).

MIT licensed. The build downloads Nokia's firmware from community mirrors. This
repository does not contain it.
