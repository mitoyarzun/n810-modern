# The N810 in a web page

`web/` is a page that starts an emulated Nokia N810 and one
[maemo-react](https://github.com/mitoyarzun/maemo-react) app. It is a real
emulator: QEMU, compiled to WebAssembly, runs the 2.6.21 kernel, the X server,
GTK and the app from their ARM files. Nothing runs on a server.

## Build and run

```sh
EMSDK=/path/to/emsdk browser/build-qemu.sh        # Emscripten 3.1.50
sudo browser/build-system.py --firmware ROOTFS --kernel ZIMAGE PACKAGE.deb...
node browser/serve.mjs                            # http://127.0.0.1:8090/
node browser/smoke.mjs                            # the test, with Playwright
```

- `ROOTFS`: the unpacked firmware, from `tools/mk-diablo-emulator.sh`. Only the
  X server and BusyBox come from it, and both are free software.
- `ZIMAGE`: `boot/zImage` in the package `n810-modern-kernel`.
- `PACKAGE.deb`: `n810-modern-tls`, `maemo-react-runtime`, and the app.
- `build-system.py` uses `chroot`, so it needs root, and also
  `qemu-user-static` and `gcc-arm-linux-gnueabi`.

Any static web host can serve `web/`. QEMU needs shared memory, which needs two
HTTP headers. If the host does not send them, `isolation.js` adds them.

`?append=app=<name>` starts another app of the image, and
`?append=app=tocata+args=--demo,--other` gives it arguments.

## Measured

On 2026-12-26, in headless Chromium on a cloud machine with 4 virtual CPUs, and
with the files on the same machine, so without the time of the download:

| | |
|---|---|
| Download | 14.3 MB |
| First window of the app | 31 to 37 s after the page opened |
| App complete | 35 to 41 s |
| Memory of the browser tab | 750 MB |
| Change of screen in the app | 0.3 to 4 s |

Not tested: Firefox, Safari, a real phone, and other computers. These times say
nothing about the speed of a real N810.

## Different from a tablet

- There is no sound, no network and no saved data.
- The text is in DejaVu Sans, because Nokia's font is not free.
- A plain strip is in the place of the task navigator, so that the app has the
  720 pixels that it has on a tablet.
- `system/init` starts only the X server, the window manager and the app.

## What the patch for QEMU does

`qemu-n810.patch` is for [qemu-wasm](https://github.com/ktock/qemu-wasm), a fork
of QEMU 8.2. (QEMU removed the N810 in version 9.2.)

- `tcg/wasm32`: the JIT kept the upper half of 64-bit registers in the addresses
  and bit fields of 32-bit guests. The kernel stopped early.
- `tsc2005`: the touch chip now signals each new measurement. Before, the
  kernel's driver could miss one and wait for ever.
- `lm832x`: the keyboard no longer loses the first key.
- `nseries`: no flash chip without a file for it. This saves 264 MB of memory
  and the kernel's search for bad blocks.
- `ui/browser.c`: a display that shares its pixels with the page.
