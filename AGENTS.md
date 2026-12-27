# Instructions for agents: n810-modern

Current TLS, SSH, a small browser and a cross-compiler for the Nokia N800 and
N810 (Maemo 4.1.2, Diablo). Find what your user wants:

| Goal | Do this |
| --- | --- |
| Use the packages on a tablet | No build. [Install on a tablet](#install-on-a-tablet) |
| Write an application for the tablet | Use [maemo-react](https://github.com/mitoyarzun/maemo-react). Its AGENTS.md starts without this repository |
| Install the Spotify remote | Use [tocata](https://github.com/mitoyarzun/tocata). Its AGENTS.md has all the steps |
| Change or build this repository | [Build and test](#build-and-test) |

## Rules

- Ask your user before you flash a tablet or change its kernel. A wrong kernel
  stops Wi-Fi and USB. Diablo-Turbo needs
  [a different one](INSTALL.md#diablo-turbo-needs-a-different-kernel).
- Do not remove `n810-modern-tls` from a tablet: SSH and the applications use it.
- Everything goes in `/opt/n810-modern`. Never replace a library of the tablet.
- Say what you tested on the emulator and what on a real tablet. The emulator
  has no sound and is much faster than the tablet.
- Do not commit firmware from Nokia. The scripts download it.

## Install on a tablet

Your user does this on the tablet; you cannot. The steps are in
[README.md](README.md#install): add `http://maemo.72.cl` to the Application
manager and install `n810-modern-ssh`, which brings TLS with it.

Then get SSH access. The server takes keys only, and a new tablet has none, so
let the tablet fetch the public key of your user from the computer:

1. Find the key (`~/.ssh/id_ed25519.pub`). If there is none, ask before you
   make one. Copy only the `.pub` file, as `k`, to a new empty folder. Serve
   that folder:

   ```sh
   python3 -m http.server 8090 --directory <folder>
   ```

2. Ask your user to open X Terminal on the tablet and type this, with the
   address of the computer on the home network:

   ```sh
   mkdir -p ~/.ssh
   /opt/n810-modern/bin/curl -f http://<computer>:8090/k >> ~/.ssh/authorized_keys
   chmod 700 ~/.ssh
   chmod 600 ~/.ssh/authorized_keys
   ```

3. The log of the web server shows the address of the tablet. Stop the server.
4. Connect once, and accept the new host key. The other tools cannot ask for it:

   ```sh
   ssh -o StrictHostKeyChecking=accept-new -p 22 user@<tablet> true
   ```

The port is 22, or 2222 if the tablet also has Diablo's own `openssh-server`.
For root, `sudo gainroot` needs R&D mode. More: [INSTALL.md](INSTALL.md).

## Build and test

You need Docker, and network access to the Maemo mirrors. Do not build on the
host: the tree must stay in the Docker volume `n810-build`
([why](CAVEATS.md#build)).

```sh
tools/build-in-docker.sh     # sysroot, OpenSSL, stunnel, zlib, curl, tests
```

The result is `dist/n810-modern-diablo-armel.tar.gz`. The first run downloads
packages from 2008 from a slow mirror, so let it run for many minutes. The
downloads stay in the volume.

The other scripts run in the same volume. Copy the tools first, because the
volume keeps old copies. For example, the real firmware and kernel in QEMU:

```sh
docker run --rm -v n810-build:/work -v "$PWD/tools:/src/tools:ro" -w /work ubuntu:24.04 bash -c '
  cp -a /src/tools/. /work/tools/
  apt-get update -qq
  apt-get install -y -qq --no-install-recommends ca-certificates curl 0xffff python3-venv \
    mtd-utils qemu-system-arm socat
  tools/mk-diablo-emulator.sh && tools/emulator-smoke.sh'
```

Run one emulator at a time. The desktop, the memory card and the packages are
in [BUILDING.md](BUILDING.md), with a list of all tools.

## When something fails

Read [CAVEATS.md](CAVEATS.md) before you debug: many failures here are silent
or name the wrong cause. [DECISIONS.md](DECISIONS.md) explains the choices.
In a new script, source `tools/env.sh`; it has the compiler flags for glibc 2.5.
