# maemo-react

React applications for Maemo 4.1 (Diablo) on the Nokia N800 and N810. The
applications draw native GTK 2 and Hildon widgets. See
`docs/specs/2026-10-06-maemo-react-design.md` for the design.

## Prerequisites

- Docker, and the `n810-build` volume from `tools/build-in-docker.sh`, with
  the emulator from `tools/mk-diablo-emulator.sh` and
  `STOCK=1 tools/emulator-gui-build.sh`.
- Node.js 22 or later on the development computer.

## Build and test

```sh
devhost/run.sh devhost/check-env.sh        # the environment is ready
npm install
npm run build:prelude
devhost/run.sh 'runtime/build.sh desktop && runtime/build.sh diablo'
npm test                                    # JavaScript tests (Node)
devhost/run.sh 'runtime/test/run.sh desktop && runtime/test/run.sh diablo'
```

`devhost/run.sh` runs a command in the dev container. `diablo` builds for the
tablet and runs the tests under qemu-user with the Diablo libraries.
