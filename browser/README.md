# The N810 in a web page

`web/` is a page that starts an emulated Nokia N810 with the desktop of Maemo
4.1: the menu, the Application manager, the Control panel, a terminal,
[Tocata](https://github.com/mitoyarzun/tocata), and the games Zork I and 2048
from [maemo-react](https://github.com/mitoyarzun/maemo-react/tree/main/examples). It is a real emulator: QEMU, compiled to WebAssembly, runs the 2.6.21 kernel and
Maemo's own ARM programs. Nothing runs on a server.

The page does not wait for Linux to start. It loads the state of a tablet that
has the desktop ready: its memory, its CPU, and all that its chips received.
The system is on an emulated memory card.

## Build and run

```sh
EMSDK=/path/to/emsdk browser/build-qemu.sh        # Emscripten 3.1.50
browser/build-terminal.sh                         # X Terminal, from its source
sudo browser/build-system.py --firmware ROOTFS --modules MODULES --kernel ZIMAGE \
  PACKAGE.deb... browser/build/osso-xterm.deb
browser/save-state.py                             # starts it once, and saves it
browser/save-state.py --app tocata                # the same with Tocata open
browser/save-state.py --app maemo-react-zork1 --name zork1
browser/save-state.py --app maemo-react-2048 --name 2048
node browser/serve.mjs                            # http://127.0.0.1:8090/
node browser/smoke.mjs                            # the test, with Playwright
```

- `ROOTFS`: the unpacked firmware, from `tools/mk-diablo-emulator.sh`. Only the
  X server and BusyBox come from it, and both are free software.
- `MODULES`: the folder `lib/modules/2.6.21-omap1` of the firmware's initfs, for
  `ext2.ko` and `mbcache.ko`, which are free too. `jefferson` unpacks
  `unpacked/initfs_*` of the same script.
- `ZIMAGE`: `boot/zImage` in the package `n810-modern-kernel`.
- `PACKAGE.deb`: `n810-modern-tls`, `maemo-react-runtime`, `tocata`,
  `maemo-react-zork1` and `maemo-react-2048`.
- `build-system.py` uses `chroot`, so it needs root, and also
  `qemu-user-static`, `gcc-arm-linux-gnueabi`, `librsvg2-bin` and `e2fsprogs`.

## Show a program

The page opens the desktop. `?app=<name>` opens it with a program already
running: `?app=tocata`, `?app=zork1` or `?app=2048`. To add one, give its package to
`build-system.py`, add it to the menu there, and run `save-state.py --app
<program>`, where the program is the name of its file in
`/usr/share/applications/hildon`, without `.desktop`. `--name` gives it a shorter
name in the address.

Save all the states again after each build of the card, because they have
references to its blocks.

Any static web host can serve `web/`. QEMU needs shared memory, which needs two
HTTP headers. If the host does not send them, `isolation.js` adds them.
`wrangler.jsonc` puts it on Cloudflare, at https://n810.72.cl.

## Measured

On 2026-12-28, in headless Chromium on a cloud machine with 4 virtual CPUs, and
with the files on the same machine, so without the time of the download:

| | |
|---|---|
| Download | 27.8 MB, or 28.6 to 29.0 MB with a program open |
| The desktop, after the page opened | 2.8 s |
| Tocata on the desktop, with `?app=tocata`, after the page opened | 3.2 s |
| Memory of the browser tab | 695 MB |
| Next track, until its title shows | 2.2 s |
| Tap on the Search tab, until it is orange | 2.1 s |
| Minimize Tocata, and back | 0.7 s and 1.8 s |
| Open Tocata from the menu | 13.7 s |
| Open X Terminal from the menu | 17.4 s |
| Open Zork I or 2048 from the menu, with three tablets at once | 19.7 s and 16.1 s |

The page opened every time in 44 tries.

Not tested: Firefox, Safari, a real phone, and other computers. These times say
nothing about the speed of a real N810.

## Different from a tablet

- Only the free parts of Maemo are here. The browser, the media player, the file
  manager, the on-screen keyboard, the clock and the icons at the top right are
  closed, so they are missing.
- The icons are own drawings (`icons/`), because Nokia's are closed. The text is
  in DejaVu Sans, because Nokia's font is not free.
- There is no sound, no network and no saved data. The Application manager opens,
  but it has nothing to install.
- `keys.c` gives the keys to the X server, and repeats them. On a tablet, a closed
  program does the first.
- `system/sbin/n810-init` starts Maemo's own scripts, without the services that
  are closed or need hardware that QEMU does not have.

## What the patch for QEMU does

`qemu-n810.patch` is for [qemu-wasm](https://github.com/ktock/qemu-wasm), a fork
of QEMU 8.2. (QEMU removed the N810 in version 9.2.)

- `tcg/wasm32`: the JIT kept the upper half of 64-bit registers in the addresses
  and bit fields of 32-bit guests. The kernel stopped early.
- `tsc2005`: the touch chip now signals each new measurement. Before, the
  kernel's driver could miss one and wait for ever.
  A press also stays until the kernel has read it 8 times. Before, a tap was
  lost when the emulated CPU was busy all through it.
- `main-loop.c`: the main loop sleeps until there is work. Emscripten's `poll()`
  does not wait, so the loop ran 30,000 times per second.
- `lm832x`: the keyboard no longer loses the first key.
- `system/saved-state.c`: the saved state. The N810's chips have no support for
  saving in QEMU, so the file has the list of what reached them, and loading
  sends the same list to new chips. A page of memory that is also on the card
  is saved as a reference. With `SAVED_STATE_CHECK=1` it also compares
  each value that the chips gave.
- `omap_dma`, `soc_dma`: reading a memory card works. Before, Linux's second write
  of the enable bit started a finished transfer again, and an interrupt was lost
  when it came between two acknowledgements.
- `file-posix`, `qemu-coroutine`: files are read without a worker thread, and each
  thread keeps its own coroutines. Before, one thread could resume a coroutine
  of another, which Asyncify cannot do, and the page stayed black.
- `nseries`: no flash chip without a file for it. This saves 264 MB of memory
  and the kernel's search for bad blocks.
- `ui/browser.c`: a display that shares its pixels with the page.
