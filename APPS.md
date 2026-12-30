# What can realistically run on this device

A backlog, with reasons. Everything here is checked against the actual
firmware — `var/lib/dpkg/status` and the shipped libraries — not guessed from
the spec sheet.

## The two gates

**CPU.** 400 MHz ARM11 (ARMv6), no NEON, 128 MB RAM. Roughly a hundredth of a
modern phone, with no SIMD to soften it. Anything that encodes video or does
heavy DSP work in software is out.

**C++ ABI.** The device has `libstdc++.so.6.0.3` — GCC 3.4, `GLIBCXX_3.4`
only. Anything needing C++11 or later means shipping our own runtime: possible,
but it turns an afternoon into a risk. **Pure C predicts feasibility better
than any other single factor.**

There is a third, softer gate: a stock device has **no `openssl` CLI, no
`wget`, no `curl`, no Python** — only `libssl0.9.8`. Assume nothing is present.

## What the device already has

Worth knowing before porting anything, because several "hard" problems are
already solved in hardware:

| | |
| --- | --- |
| `libgsthantrocodec.so` | MPEG-4/H.263 codecs **in software, on the ARM** — see below |
| `libgstdspg711/g729/ilbc/amr/mp3/aac` | **DSP audio codecs** — a real TMS320C55x |
| `libsofia-sip-ua`, `telepathy-sofiasip` | a complete **SIP stack** |
| `osso-voip-ui`, `osso-accounts-plugin-sip` | SIP account UI and calling UI |
| `farsight`, `telepathy-stream-engine` | media/call framework |
| `libgstvideo4linux2.so` | camera capture |
| `mediaplayer-ui`, `osso-media-server` | a real media player |
| `libgupnp0` | UPnP library — **but nothing links against it** |
| gstreamer `rtsp`, `tcp`, `udp` | streaming sources; **no HTTP source plugin** |
| `/dev/net/tun` | **TUN/TAP is in the kernel** — verified, see below |
| `iptables`, `ip`, `pppd` | routing tools are already installed |
| kernel `cbc(aes)`, `sha256`, xfrm | crypto API and IPsec — named in the kernel image; `/proc/crypto` is empty until something registers |
| `gst_dsppcmsrc` in `libgstdsppcm.so` | **DSP audio capture**, not raw ALSA |

## Done

OpenSSL 3.5.8 · stunnel 5.80 · zlib 1.3.2 · curl 8.22.0 · OpenSSH 10.5p1 ·
NetSurf 3.11 (runs on a real N810)

On the backport kernel: Go 1.22 · Tailscale 1.72.1

## Realistic — pure C, mostly things TLS unlocks

| | Notes |
| --- | --- |
| **git** | needs curl, which is done |
| **irssi / weechat** | IRC over TLS; C + glib |
| **profanity** | XMPP over TLS; C + libstrophe |
| **mutt / msmtp / fetchmail** | email over TLS |
| **rsync, tmux, vim, sqlite, tcpdump** | small, plain C |
| **Python 3** | pure C; RAM-hungry but makes the device scriptable |

## Plausible, with caveats

**SIP audio calls — possibly zero porting.** The device has sofia-sip, a
calling UI, and DSP-accelerated G.711. SIP has barely changed since 2008, so a
self-hosted server (Asterisk, FreeSWITCH, Kamailio) may work by configuration
alone. Untested.

**SIP video calls.** Unlike WebRTC, SIP lets you *negotiate* the codec, and
both ends are yours. `/etc/farsight/gstcodecs.conf` says exactly what the
device will offer:

```
[video/H263]       QCIF=2          176x144
[video/H263-1998]  QCIF=2
[audio/PCMA] [audio/PCMU]          G.711 A-law / mu-law
[audio/iLBC] mode=30
[audio/G729]

disabled (id=-1): SPEEX, GSM, AMR, VORBIS, THEORA
```

So a bridge must transcode **VP8/H.264 -> H.263 QCIF** and **Opus -> G.711**.
FreeSWITCH and Janus both do this already. Audio needs no transcoding at all:
G.711 is universal on modern SIP servers.

**Video playback from Plex/Jellyfin.** The tablet already has a media player and
codecs, but [it decodes video in software](#first-a-correction). So the crux is
the transcode profile, not the client. This one is a first guess, not tested:

```
-c:v libx264 -profile:v baseline -level 3.0 -vf scale=800:-2
-b:v 700k -c:a aac -b:a 96k -movflags +faststart
```

Jellyfin fits better than Plex because you can define a custom device profile.
Note gstreamer has no HTTP source plugin, so RTSP or fetch-then-play is safer
than HTTP streaming. Cheapest first step: transcode one file server-side,
fetch it with curl, play it locally — proving the profile before writing an app.

**baresip** — pure C, modular SIP, if the device's own stack proves unusable.

## Not realistic

**Modern video chat (WebRTC).** C++17, VP8/VP9/H.264, DTLS-SRTP, ICE. Even
with a shipped libstdc++, software video encode has no CPU headroom, and the
DSP, which is for audio, has no open toolchain and is not emulated.

**Signal, WhatsApp, Matrix clients.** Proprietary or modern C++/Rust, with
protocols that change faster than a port could track.

**Modern browser engines.** Blink, Gecko and WebKit all need C++17 and
hundreds of MB of RAM.

## VPN, AI harnesses, push-to-talk

Three questions asked together. The answers are not the same, so here is the
evidence for each.

### The kernel has TUN/TAP

This decides every VPN option, so it is a test, not a guess. The 2.6.21
kernel contains `drivers/net/tun.c`. A 40-line C probe on the real kernel
under emulation opens the device and creates an interface:

```
200 tun                                    <- /proc/misc
crw-r--r--  1 root root  10, 200 /dev/net/tun
  open /dev/net/tun: ok (fd 3)
  TUNSETIFF: ok -- interface 'wg0' created
```

So a userspace VPN can move packets. That was the only hard blocker.

### WireGuard

**Kernel WireGuard: no.** `wireguard-linux-compat` reaches back to Linux 3.10.
This kernel is 2.6.21, which is not close.

**wireguard-go and boringtun: not on the stock kernel,** and the reason is sharper than "the
kernel is too old". `tools/probe-kernel.sh` asks the kernel for the syscalls
these runtimes make:

```
futex WAIT         present, errno=Resource temporarily unavailable
futex WAIT_PRIVATE ABSENT  (ENOSYS)   (Go runtime locks)
eventfd2           ABSENT  (ENOSYS)   (Go 1.23+ netpoll)
epoll_create1      ABSENT  (ENOSYS)   (Go + Node netpoll)
epoll_pwait NULL   ABSENT  (ENOSYS)   (Go netpoll)
pipe2              ABSENT  (ENOSYS)   (Node, libuv)
accept4            ABSENT  (ENOSYS)   (Go, libuv)
getrandom          ABSENT  (ENOSYS)   (Go, Rust, Node)
```

Plain `futex` works. `FUTEX_WAIT_PRIVATE`, which the Go runtime uses for every
mutex, does not exist -- it arrived in 2.6.22. **Go cannot take a lock on the
stock kernel**, so no Go program runs, whatever you compile it with. Static
linking does not help, because the gap is the kernel, not glibc. The backport
kernel removes this gate for Go 1.22 -- see
[The kernel](#the-kernel-backport-dont-upgrade).

**A userspace WireGuard in C: yes, and nothing blocks it.** WireGuard needs
three primitives, and the OpenSSL 3.5.8 we already ship has all three. Asked
of the real binary, on the device's own glibc:

```
X25519             { 1.3.101.110, X25519 } @ default
ChaCha20-Poly1305  ChaCha20-Poly1305
BLAKE2s256         { 1.3.6.1.4.1.1722.12.2.2.8, BLAKE2S-256 } @ default
```

TUN moves the packets, OpenSSL does the crypto, `ip` and `iptables` do the
routing. The missing piece is the Noise IK handshake and a data-plane loop.

Be clear about what this is: **writing code, not porting it.** It is the only
item in this document where the device needs no bridge at all.

### Tailscale

**On the stock kernel: no. On the backport kernel: yes.** On 2026-12-30 an N810
joined a tailnet with it, in userspace mode, and reached a Mac on a direct path.
That kernel ran from RAM and was not flashed. Transfer speed, traffic through
the proxy, sleep, WiFi reconnects, battery life and long use are not tested.

Go 1.22 is the last Go that runs on this kernel, and Tailscale 1.72.1 is the
last release that builds with it (1.74 needs Go 1.23).
`tools/build-tailscale.sh` builds it and `tools/tailscale-smoke.sh` starts it in
the emulator:

| | Backport kernel | With `POLICY_ROUTING=1` too |
| --- | --- | --- |
| `--tun=userspace-networking` | **starts** | **starts** |
| TUN device | exits: `adding IP rules: invalid argument` | starts, with `TS_DEBUG_USE_IP_COMMAND=true` |

| Size and memory | |
| --- | --- |
| `tailscaled`, with the `tailscale` command inside it | 21.5 MB, 13.3 MB of flash on the tablet |
| Resident memory, logged out and idle | 14 MB of 128 MB |
| Resident memory on the tablet, 10 minutes after login, idle, 18 peers | 21 MB |
| CPU on the tablet, idle | about 1.2% |

The memory still grew slowly after 10 minutes, so a leak is not excluded. The
memory with traffic is not measured.

**Do not run `tailscale update` on the tablet.** It offers a newer version, and
that needs a newer Go than this kernel can run.

**Use userspace networking.** Programs on the tablet reach the tailnet through
the SOCKS5 or HTTP proxy of `tailscaled` on 127.0.0.1. By design, tailnet
machines can also reach servers on the tablet, such as SSH. The TUN mode needs a kernel option
that has had no test on a tablet. It must also run with
`--netfilter-mode=off`, because the kernel has no NAT, no `mangle` table and no
`MARK` target. It also exits if WiFi is off when it starts: without a default
route it binds to `lo`, and 2.6.21 refuses an interface name of less than four
bytes.

**The package.** `tools/mk-tailscale-deb.sh` makes `n810-modern-tailscale`, 8.5 MB,
with Tailscale and an icon for the status bar. It needs about 14 MB of free
flash, and a kernel from `tools/mk-kernel-2621-backport.sh` that has
`epoll_pwait`. The kernel package of release 1.2 is older and does not have it.

| Icon | |
| --- | --- |
| Green link | connected |
| Amber dotted link | it starts, stops, or waits for a login |
| Broken link, red cross | not connected |

A tap opens a menu with the address, or the reason, and with **Start**, **Stop**
and **Log in**. The browser of the tablet cannot open the login page, so the menu
shows an address to open on a phone or a computer.

- `tailscaled` runs as the normal user, in userspace mode, without a log. It does
  not start at boot.
- A login from the icon blocks connections to the tablet (`--shields-up`).
- The login is in `/home/user/tailscale/state`. An update or a removal of the
  package does not touch it.
- On a kernel that cannot run Go, **Start** says so and starts nothing.
- The icon is not the logo of Tailscale, which is a trademark.
- The icon asks `tailscaled` over its socket every 10 seconds, and every 2 seconds
  during a start. It runs inside the desktop process, so a fault in it can restart
  the desktop. Diablo then starts without the plugins that are not from Nokia.

On 2026-12-30 an earlier version of the icon ran on an N810: it appeared without
a restart, and Start and Stop worked with the saved login. The package is tested
in the emulator only: install, update, start, stop and removal with the real
Tailscale, and the login with a simulated one, because the emulator has no
network.

**The security cost.** Tailscale 1.72.1 is from 2024 and Go 1.22 had its last
release in February 2025. Neither gets fixes.
[Tailscale's bulletins](https://tailscale.com/security-bulletins) list many
problems with a fix in a later version. Most are in Tailscale SSH and
`tailscale serve`, so do not turn those on. Give the tablet a tag, and an ACL
that lets it reach only what it needs. Tailscale can also stop accepting old
clients.

The tablet can also reach the tailnet with nothing new on it, in three ways.

**1. A SOCKS5 proxy. Works today, no code.** Run `tailscaled` in userspace
mode on any machine on the LAN:

```
tailscaled --tun=userspace-networking --socks5-server=<lan-ip>:1055
```

Our curl already speaks it, and `--socks5-hostname` resolves at the proxy, so
MagicDNS names work:

```
curl --socks5-hostname <lan-ip>:1055 http://host.tailnet-name.ts.net/
```

Both flags are in tailscaled 1.98.9. Only proxy-aware programs benefit.

**Warning: tailscaled's SOCKS5 server has no authentication.** Anything that
reaches that port gets your whole tailnet. Bind it to one interface and
firewall it to the tablet's address. Never bind it to `0.0.0.0`.

**2. A static route through a tailnet machine. Not tested.** Every program
benefits, and at home it needs no Tailscale on the tablet. An earlier version of
this file told you to run `tailscale up --advertise-routes=100.64.0.0/10`. **Do
not.** That flag offers a LAN to the tailnet, which is the other direction, and
a machine on the tailnet already has a route to 100.64.0.0/10.

The machine must forward packets, and it must also masquerade them:

```
# on the tailnet machine
sysctl -w net.ipv4.ip_forward=1
iptables -t nat -A POSTROUTING -s <tablet-lan-ip>/32 -o tailscale0 -j MASQUERADE

# on the tablet
ip route add 100.64.0.0/10 via <machine-lan-ip>
```

Tailscale does not add that rule. Its own masquerade rule
(`util/linuxfw/iptables_runner.go`) covers only packets that came in from
`tailscale0`, on their way to the LAN. Without the rule, the packets leave with
the tablet's LAN address, and the other tailnet machines drop them, because that
address does not belong to the machine that sent them. The alternative is to
advertise and approve the LAN subnet, and to accept it on each tailnet machine,
which opens the whole LAN.

With the rule, the tablet acts as that machine for the whole tailnet, so keep
the `/32`. If the `FORWARD` policy is `DROP`, as Docker sets it, check that
traffic from the LAN to `tailscale0` is accepted. The tablet has no Tailscale
identity, and MagicDNS names need a resolver on that machine.

**3. A WireGuard bridge. Needs the C client above written first.** A plain
WireGuard endpoint that is itself on the tailnet gives the tablet an encrypted
tunnel that also works away from home, on untrusted WiFi, which neither option
above does. [TailGuard](https://github.com/juhovh/tailguard) is an existing
container for exactly this case: a WireGuard host that cannot run Tailscale
binaries.

**A tailnet client in C: no.** That means reimplementing the control plane,
DERP relays, MagicDNS and NAT traversal. Whether Tailscale still accepts
WireGuard-only peers directly is worth checking before building option 3; we
did not confirm it either way.

### Claude Code and other AI harnesses

**Claude Code itself: no.** It is Node.js, and on the stock kernel the syscall
probe above shows `epoll_create1`, `pipe2` and `accept4` all missing, so libuv has
no event loop to build on. The backport kernel adds these three, but Node also
needs glibc 2.28 and C++17 against the device's glibc 2.5 and `GLIBCXX_3.4`. No
bridge argument saves this.

Two things do work:

**Use the tablet as a terminal.** We built OpenSSH 10.5p1. Run `ssh`, and the
harness runs on a real machine. An 800x480 screen and a hardware keyboard make
a good terminal. This works now and needs no new code.

**Write a small client.** The Messages API is HTTPS and JSON, and curl 8.22.0
already does TLS 1.3 on the device. A few hundred lines of C, plus a
header-only JSON parser, give an on-device client with no Node at all.

### Push-to-talk AI

The best fit of the three, and the same bridge pattern as SIP and Plex.

The shape: hold a hardware key, capture PCM, POST it over TLS, play the reply.
Every modern part — speech to text, the model, text to speech — runs on the
server. The tablet records and plays.

Two facts help. The device has a DSP capture element, `gst_dsppcmsrc`, so
audio capture needs no ALSA porting. And 16 kHz mono PCM is 32 KB/s, which
WiFi carries easily, so **send raw audio and encode nothing**. That avoids the
CPU gate completely.

**The emulator cannot test it.** QEMU's `n810` machine models no audio codec:

```
=== 2. Audio ===
--- no soundcards ---
  no /dev/snd
  no OSS nodes
```

That is a limit of the emulator, not of the device. Audio needs a real
tablet, and this idea has not been tried on one.

## The kernel: backport, don't upgrade

Two routes were built and measured. **The backport wins**, and the 2.6.28 work
is kept for what it taught rather than what it produced.

`tools/mk-kernel-2621-backport.sh` takes Nokia's own Diablo kernel and adds the
syscalls modern userspace needs. Measured on the real kernel under emulation,
before and after:

| | stock 2.6.21 | backported |
| --- | --- | --- |
| `futex WAIT_PRIVATE` | ENOSYS | **present** |
| `epoll_create1` | ENOSYS | **present** |
| `pipe2` | ENOSYS | **present** |
| `accept4` | ENOSYS | **present** |
| `epoll_pwait`, `ppoll` with a NULL mask | ENOSYS | **present** |
| `SOCK_CLOEXEC`, `SOCK_NONBLOCK` | EINVAL | **present** |
| `TUNGETIFF` | EINVAL | **present** |
| `eventfd2` | ENOSYS | still absent — needs `anon_inodes` |
| `getrandom` | ENOSYS | absent (3.17; callers use `/dev/urandom`) |

And it keeps everything, which is the point:

```
omap_dsp_init() done
dsp dsp: OMAP DSP driver initialization
Menelaus rev 2.2
Tahvo/Betty driver initialising
Retu/Vilma driver initialising
omapfb: Framebuffer initialized
```

It boots to the Hildon desktop with `CONFIG_OMAP_DSP`, `CONFIG_MMC_OMAP`,
`CONFIG_MACH_OMAP2420_DVFS` and `CONFIG_CBUS` all enabled — the four things the
2.6.28 route had to give up.

**Why the backport is small.** Private futexes are an optimisation, not a
semantic: 2.6.22's whole mechanism is skipping `mmap_sem` for a
process-local futex. 2.6.21 always takes it, which is correct for both cases,
so masking the flag off and running the existing path works. The mask belongs
in `sys_futex()`, which compares the raw op in three places, not in
`do_futex()`. The other four syscalls are the flag-taking forms of calls that
already exist. See `tools/backport-syscalls.py`, including the caveat that the
wrappers reintroduce the `O_CLOEXEC` race those syscalls were invented to
close.

The rows from `epoll_pwait` to `TUNGETIFF`, and a fix for signal return, are
newer than the kernel in release 1.2. A kernel with all of them ran on a real
N810 on 2026-12-30, from RAM. `TUNGETIFF` is only for the TUN mode of Tailscale,
which ran only in the emulator.

**Go 1.22 runs on it.** `tools/go-probe` tests goroutines, mutexes, timers,
garbage collection, signals, TCP and UDP on loopback, files and child
processes, and all 13 checks pass in the emulator and on a real N810.
Officially Go 1.22 needs 2.6.32. The syscalls were not enough by themselves: Nokia's kernel also had a
bug in signal return that stopped a Go program at its first signal. See
[BUILDLOG.md](BUILDLOG.md), section 15.

**What it still does not buy.** Go 1.23 and later. From 1.23 the runtime calls
`eventfd2` when it starts its network poller, where 1.22 uses a pipe. `eventfd2`
needs `anon_inodes`, which is a real port. Go 1.24 also asks for Linux 3.2.

## Upgrading the kernel

Most limits above trace back to Linux 2.6.21. The backport removes some of them.
A newer kernel removes more, so it is worth knowing the price.

**It has been done, several times.** [ssvb/linux-n810](https://github.com/ssvb/linux-n810)
is mainline 2.6.38.8 with the OpenWrt patches. OpenWrt itself ran 3.3.8 on the
N810. There was a Debian port on post-2.6.30 kernels.

**Mainline still carries the board.** `arch/arm/mach-omap2/board-n8x0.c` is in
Linus's tree today and someone still works on it:

```
2026-05-07  p54spi: convert to devicetree
2025-07-18  arm: omap2: use string choices helper
2024-02-23  ARM: OMAP2+: fix USB regression on Nokia N8x0
```

WiFi (`p54spi`), MMC, USB and the Menelaus PMIC are all mainline. So is the
N810 audio machine driver, `sound/soc/ti/n810.c`.

### What a newer kernel buys

Measured against the syscall probe above:

| Syscall | Arrived in |
| --- | --- |
| `FUTEX_WAIT_PRIVATE` | 2.6.22 |
| `eventfd2`, `epoll_create1`, `pipe2` | 2.6.27 |
| `accept4` | 2.6.28 |
| `getrandom` | 3.17 — Go falls back to `/dev/urandom`, so not fatal |

Go needs 2.6.32 up to Go 1.23, and **3.2 from Go 1.24**. So the 3.3.8 kernel
clears Go 1.24, and with it **newer releases of Tailscale** than the 1.72.1 that
runs on the backport. Kernel WireGuard is separate: `wireguard-linux-compat`
wants 3.10, so that needs a mainline build, not a community one.

### Keeping Diablo, on a newer kernel

This is a different goal from the ports above, which all replaced the
userspace. It is also the most tractable, because the question is narrow: what
does Diablo need from 2.6.21 that a newer kernel would not give it?

The kernel image answers most of it. It embeds its own source paths, so the
out-of-tree surface can be listed rather than guessed:

| Piece | Path in Nokia's tree | On a newer kernel |
| --- | --- | --- |
| DSP Gateway | `arch/arm/plat-omap/dsp/{dsp_core,dsp_ctl,task}.c` | GPL, never mainlined — forward-port it |
| Power, PMIC, power button | `drivers/cbus/{retu,tahvo,retu-pwrbutton}.c` | GPL; retu and tahvo later reached mainline |
| Display | `drivers/video/omap/{blizzard,dispc,rfbi}.c` | GPL; **gone from current mainline** — only `hwa742.c` survives |
| Board glue | `arch/arm/mach-omap2/board-n800-{audio,bt,camera,mmc}.c` | superseded by mainline `board-n8x0.c` |
| Keypad | `drivers/input/keyboard/tsc2301_kp.c` | GPL |
| WiFi | `cx3110x.ko`, `umac.ko` | **closed, and you do not need them** |

**WiFi is the happy surprise.** The one piece with no source is the one to
throw away. Mainline's `p54spi` says so itself:

```
config P54_SPI
	tristate "Prism54 SPI (stlc45xx) support"
	  This driver is for stlc4550 or stlc4560 based wireless chips
	  such as Nokia's N800/N810 Portable Internet Tablet.
```

and it loads `3826.arm` -- the same firmware blob already sitting in the
device's own initfs. Diablo's `wlancond` drives WiFi through Wireless
Extensions (`SIOCGIWAP`), which `CONFIG_CFG80211_WEXT` still provides. So an
open driver can sit under an unmodified Maemo.

### How far to go

| Target | Gains | Risk to Diablo |
| --- | --- | --- |
| **2.6.28-2.6.31** | every syscall that blocks modern C: `FUTEX_WAIT_PRIVATE` (2.6.22), `epoll_create1`, `eventfd2`, `pipe2` (2.6.27), `accept4` (2.6.28) | low — omapfb v1 still has `blizzard.c`, and the Nokia drivers still fit the era's APIs |
| **2.6.38** | as above; [ssvb/linux-n810](https://github.com/ssvb/linux-n810) proves the hardware runs here | medium — omapfb gives way to DSS2, and platform code churns |
| **3.2+** | Go 1.24, so newer releases of Tailscale | high — this is where keeping Diablo starts to fight you |

**This is now started, not theory.** `tools/mk-kernel-2628.sh` fetches Nokia's
GPL kernel source, computes their delta against vanilla 2.6.21, applies it to
2.6.28, and generates their board config on the result:

```
Computing the Nokia delta      638 files, 5.0M
Applying it to 2.6.28          patched: 508 files   rejects: 173 files

  arch/arm/plat-omap/dsp       10 .c files, 0 rejects
  drivers/cbus                 10 .c files, 0 rejects
  drivers/video/omap           21 .c files, 0 rejects
  sound/arm/omap               12 .c files, 0 rejects

.config written: 1804 lines
  CONFIG_OMAP_DSP=y
  CONFIG_ARCH_OMAP2420=y
```

**Every Nokia subsystem applies with zero rejects**, because they are new
files rather than edits. The 173 rejects are all in shared core files, and
most need no work at all -- Nokia was a large OMAP contributor, so 2.6.28
already has their change:

```
file                       van-2.6.21  NOKIA  van-2.6.28
fs/jffs2/readinode.c       1019        1435   1438
arch/arm/plat-omap/fb.c    79          344    342
```

Check each reject against vanilla 2.6.28 **before** porting it. The usual
right answer is to drop it.

**It builds.** `tools/mk-kernel-2628.sh` produces a working ARM zImage from
Nokia's own board config:

```
Linux version 2.6.28 (gcc version 4.9.4)
arch/arm/boot/zImage: Linux kernel ARM boot executable zImage (little-endian)

Nokia N800
Nokia RX-44        <- the N810
Nokia RX-48        <- N810 WiMAX

stock 2.6.21: 1,536,640 bytes
ours  2.6.28: 1,563,044 bytes
```

Within 2% of Nokia's own kernel, with the Blizzard framebuffer, the cbus retu
and tahvo drivers, menelaus, tsc2301 and the TUSB6010 all compiled in.

**It boots, and it reaches the desktop.** The rebased kernel runs the real
Diablo userspace under QEMU -- Matchbox, Hildon Desktop, the lot -- on the
N810 machine:

```
Linux version 2.6.28 (gcc version 4.9.4)
Machine: Nokia RX-44
omapfb: ls041y3 rev 8f LCD detected
omapfb: s1d13745 LCD controller rev 1 initialized (CNF pins 3)
VFS: Mounted root (jffs2 filesystem).
Starting Matchbox window manager
Starting Hildon Desktop
```

### The bug that kept the screen black

Worth writing down, because the window it depends on is invisible on real
hardware. `rfbi_transfer_area()` stored its completion callback *after*
enabling the clocks and programming DISPC:

```c
BUG_ON(callback == NULL);
rfbi_enable_clocks(1);                  /* can deliver a pending FRAMEDONE */
omap_dispc_set_lcd_size(width, height); /* so can this */
rfbi.lcdc_callback = callback;          /* only stored HERE */
```

On hardware a 384000-pixel transfer takes milliseconds, so the interrupt
cannot beat the assignment. QEMU copies the whole frame and raises FRAMEDONE
**synchronously, inside the MMIO write**. The completion arrived first,
`rfbi_dma_callback()` found NULL, dropped it, and the blizzard request queue
stalled permanently. Exactly one transfer ever ran, pushing the framebuffer as
it looked at boot: black. Userspace was fine the whole time and never knew.

Storing the callback before any register access fixes it. Measured over one
boot:

```
                    transfers   completions        blizzard_sync
before                      1   1 with NULL cb     2 ok, 9 timed out
after                    1934   1934 delivered    11 ok, 0 timed out
```

Found by instrumenting QEMU's `omap_rfbi_transfer_start()` rather than the
kernel -- the emulator was the cheaper place to ask, and it named the
condition directly.

Left out of this first kernel, and each one is a deliberate choice rather than
an oversight:

| | Why |
| --- | --- |
| `CONFIG_OMAP_DSP` | reaches into the 2.6.21 PRCM layout that 2.6.28 replaced. `WITH_DSP=1` keeps it in for whoever ports it |
| `CONFIG_MACH_OMAP2420_DVFS` | needs `scale_freq.c`, which is not in Nokia's published delta |
| USB sleep gating | `omap2_block_sleep()` was Nokia's, in the `pm.c` this rebase replaces. **Stubbed** -- the SoC may sleep during USB transfers |
| Menelaus late-init | 2.6.28 passes platform data through the i2c client; this board code predates `I2C_BOARD_INFO`. **Stubbed** |

Getting there needed a period compiler. GCC 13 cannot build a 2008 kernel: it
dies on GNU89 inline semantics, then a cast-as-lvalue that GCC 4.0 removed,
then assembler syntax. kernel.org publishes prebuilt crosstools for exactly
this job, and 4.9.4 is the oldest for an arm64 host, so it runs natively on
Apple silicon.

### The trap worth knowing

**2.6.28 moved the ARM headers.**

```
include/asm-arm/           -> arch/arm/include/asm/
include/asm-arm/arch-omap/ -> arch/arm/plat-omap/include/mach/
```

56 of the 638 files in Nokia's delta live under the old paths, and 50 of those
are the OMAP headers -- `blizzard.h`, `board-nokia.h`, `aic23.h`. Patching them
at the old path **succeeds and then does nothing**, because the build never
reads that directory. No error, no reject. The failure surfaces much later as
a missing `ATAG_BOARD` in a different file.

Four more are pure 2026-host problems: GNU Make 4.3 rejects the old mixed
implicit rules; `kernel/timeconst.pl` uses `defined(@array)`, which Perl 5.22
removed; and empty `built-in.o` files are empty `ar` archives, which binutils
2.29 cannot derive a machine from -- it says `no machine record defined` and
names no file.

### The failure that repeats

One shape accounted for most of the work, and it is worth stating on its own:

> Nokia's **source files** all apply cleanly, because they are new files.
> What rejects, every time, is the line that **wires** a file into the build --
> an `obj-y` in a Makefile, a `source` in a Kconfig -- because 2.6.28 rewrote
> those files around them.

The result is a tree that looks complete and a kernel that is missing the
driver, with no error until much later. The worst instance: all twelve board
sources applied, but the `mach-omap2/Kconfig` and `Makefile` hunks rejected, so
`CONFIG_MACH_NOKIA_*` named symbols no Kconfig declared. kconfig drops unknown
options silently, nothing built the board files, and the kernel ended up with
**no `MACHINE_START` at all**. The final link then said:

```
arm-linux-gnueabi-ld: no machine record defined
```

which is, read literally, exactly right -- and names nothing. It cost a config
bisect over 911 options to find, and the answer was
`# CONFIG_MACH_OMAP_GENERIC is not set`.

A related one: ARM does not source `drivers/Kconfig`. `arch/arm/Kconfig`
sources 48 driver Kconfigs itself. Adding `drivers/cbus` to `drivers/Kconfig`
looks right, changes nothing, and surfaces as an undefined symbol.

### The rule that made it converge

Fixing files one at a time was slow. Stating the rule once was not:

> Keep Nokia's changes where the hardware lives -- `plat-omap`, `mach-omap2`,
> `cbus`, `video/omap`, `sound/arm/omap`, their configs. Take vanilla 2.6.28
> everywhere else.

Nokia was a large upstream contributor, so their core-kernel edits are usually
already in 2.6.28, and keeping them only duplicates definitions. That one rule
took the build from 270 files to 752.

The flashing mechanism is known to work and to keep Maemo -- Diablo-Turbo did
it in 2011 with `fiasco-flasher -f -k zImage`.

**Aim at 2.6.28 first.** It is about 18 months of kernel churn, not eighteen
years. It keeps the display, keeps the DSP for a short forward-port, swaps
closed WiFi for open, and unblocks most modern C software.

One concrete check that this repository already depends on: `fb-autoupdate.c`
uses `OMAPFB_SET_UPDATE_MODE`, an omapfb v1 ioctl. It survives at 2.6.28 and
breaks at DSS2. That single ioctl is a good early warning for the whole
display path.

What 2.6.28 does **not** buy is a newer Go than the backport already runs:
officially, Go 1.23 needs 2.6.32 and Go 1.24 needs 3.2. That is the trade: a
short hop keeps the tablet, a long hop gets newer Go.

### What it costs

**Maemo goes.** Every port above replaced the userspace — OpenWrt, Debian,
Android. Diablo's closed Nokia modules are built against 2.6.21 and will not
rebuild. You get a Linux box in a tablet case, not a tablet.

**The DSP goes.** It was never mainlined. That throws away the DSP audio codecs,
which the SIP calls above need.

**On mainline, the N810 screen goes too.** `drivers/video/fbdev/omap/` offers
the Epson HWA742, which is the N800's controller. The N810 uses the Blizzard,
and there is no driver for it in the current tree. The older community kernels
still have one.

### So which way

The two strategies pull against each other, and that is the real decision:

- **Keep 2.6.21.** Keep Maemo, the DSP and the screen. Reach the modern world
  through bridges — stunnel, a SOCKS5 proxy, a transcode shim — and through the
  backport, which runs Go 1.22. Nothing here needs new hardware support.
- **Upgrade.** Get newer Go, newer Tailscale, current everything. Lose the tablet.

This repository takes the first path (DECISIONS #1). The second is a real
option, not a fantasy, and someone should try it. It is a different project.

## The DSP, and why it is the wrong thing to reverse engineer

### First, a correction

An earlier version of this file called `libgsthantrocodec.so` "hardware video
decode". **That is wrong.** The library reports itself as `HantroSwMpeg4v3.4`
-- *Sw*. It has no `ioctl`, no `dlopen`, no device node, no firmware file, and
there is no Hantro kernel driver anywhere in the firmware. It is Hantro's
software MPEG-4/H.263 codec, running on the ARM.

**This device has no hardware video decode.** That is why its own SIP profile
offers H.263 at QCIF, 176x144.

### What the DSP is

Audio only. `/lib/dsp/modules` holds one task per codec: `g711`, `g729`,
`ilbc`, `amrnb`, `amrwb`, `mp2`, `mp3`, `aac`, `aep`.

The core is a **TI TMS320C55x**: COFF magic `0x00c2`, and the runtime is built
from `c55_c.s55` with `_C55_INTC_*` symbols.

### The interface is not a black box

This is the good news. The ARM talks to the DSP through **Nokia's DSP
Gateway**: `/dev/dsptask/<name>`, `/dev/dspctl/ctl`, `/dev/dspctl/mem`, with a
version handshake in `/sys/devices/platform/dsp.0/ifver`.

The task ABI is small and legible. Symbols in an 8 KB task object:

```
.text:create  .text:init  .text:delete  .text:exit     <- lifecycle
_bksnd  _ipbuf_d                                       <- buffer transfer
```

The `.cmd` linker files are plain text and ship on the device:

```
SECTIONS {
	g711_enc_mmap_buffer: align=0x10000 {}	> EXTMEM4
	g711_enc_eap_bufs: align=0x04 {}	> EXTMEM4
}
```

So the protocol needs little reverse engineering. The parts that are closed
are the task objects (~8-13 KB each) and `avs_kernel.out` (962 KB).

### Why reverse engineering it is still the wrong target

**1. The blocker is the toolchain, not the secrets.** No GCC or LLVM backend
for C55x exists; TI's `cl55` is proprietary. You could understand every task
perfectly and still not be able to build a replacement. Writing a C55x backend
is a multi-year project *before* any DSP code gets written.

**2. The payoff is battery life, not capability.** Every codec the DSP
provides already has a mature open implementation that runs on ARM: G.711 is a
table lookup, and there are bcg729, libilbc, opencore-amr, libmad and faad2 for
the rest. One audio stream fits comfortably in 400 MHz. The DSP does it at a
fraction of the power, which matters on a handheld -- but it unlocks nothing.

### The cheaper target, which nobody has taken

**You do not need to replace the blobs.** They run on the DSP. They do not
care which kernel the ARM runs. What is missing on a modern kernel is the
*ARM-side driver* -- and that is GPL source, not a blob.

Nobody has done it. The 2.6.38 N810 kernel has no `arch/arm/plat-omap/dsp`,
and `dsptask` appears nowhere in the tree. Every community port simply dropped
the DSP.

So the highest-value work is **forward-porting the DSP Gateway driver**, which
keeps every codec across a kernel upgrade with no reverse engineering at all.
It also removes the sharpest trade-off in the section above: upgrade the
kernel *and* keep the audio hardware.

Reverse engineering is the right tool when the interface is secret. Here the
interface is published and the compiler is the wall.

## The pattern worth reusing

Three separate problems — TLS, video calls, media streaming — have the same
shape of answer: **put the modern protocol work on hardware that can afford
it, and let the tablet speak something old and cheap.**

That is exactly what stunnel already does: a stock app talks plain HTTP to
localhost and reaches a TLS 1.3 site. A SIP bridge transcoding WebRTC to
H.263, or a shim transcoding Plex to baseline H.264, is the same idea applied
again.

Porting the modern thing is usually the harder and worse option.
