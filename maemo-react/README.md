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

## Make an application

```sh
npm run build:cli
npx maemo-react create ../my-app --id my-app --name "My App"
cd ../my-app && npm install
npm run typecheck
npm run deploy -- --host <tablet address>
```

The tablet needs `maemo-react-runtime` once:
`npx maemo-react deploy <path>/maemo-react-runtime_0.1.0_armel.deb --host <tablet address>`.
Deploy uses SSH on port 2222 and `sudo gainroot`, so the tablet must be in
R&D mode. The application appears in the Extras menu.

See `examples/hello` (fetch over HTTPS) and `examples/bench` (the frame
benchmark). `docs/benchmarks.md` has the results from a real N810.
