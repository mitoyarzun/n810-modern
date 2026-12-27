# n810-modern

Modern software for the Nokia N800 and N810 with Maemo 4.1.2 (Diablo): current
TLS, SSH and a small web browser. The repository also has the cross-compiler
setup, and an emulator that runs the real firmware.

The tablet cannot connect to modern HTTPS servers, because its OpenSSL 0.9.8e
stops at TLS 1.0. These packages add OpenSSL 3.5 in `/opt/n810-modern`. They do
not replace the libraries of the tablet.

![The Diablo desktop under QEMU](docs/desktop.png)

## Install

The package repository is **http://maemo.72.cl**. It has Tocata, SSH, NetSurf,
the [maemo-react](https://github.com/mitoyarzun/maemo-react) runtime, TLS and
the kernel. The Application manager lists Tocata, SSH and NetSurf. To install
from a terminal, as root on the tablet:

```sh
echo 'deb http://maemo.72.cl diablo user' > /etc/apt/sources.list.d/maemo-72-cl.list
apt-get update
apt-get install n810-modern-tls n810-modern-ssh
```

The repository uses plain HTTP and has no signature, because a stock tablet
cannot use modern HTTPS. Thus `apt` cannot prove who made a package. If you do
not trust the network, download the package on a computer from the
[releases](https://github.com/mitoyarzun/n810-modern/releases). Copy it to the
tablet and run `dpkg -i n810-modern-tls_1.1_armel.deb`.

After `n810-modern-tls`, you can also get the n810-modern packages over
verified HTTPS:

```sh
n810-modern-update                           # show what is available
n810-modern-update install n810-modern-ssh
```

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

[INSTALL.md](INSTALL.md) has the SSH setup, NetSurf and the kernel.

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

TLS, SSH, NetSurf and the Diablo-Turbo kernel run on one real N810. Charging
and power management with the new kernel have no test on hardware.
[BUILDING.md](BUILDING.md#status) has the details.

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
