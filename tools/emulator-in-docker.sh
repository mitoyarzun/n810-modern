#!/usr/bin/env bash
# Boot the emulator in a container, for hosts with no usable QEMU.
#
#   tools/emulator-in-docker.sh                    # the stock image, with the card
#   IMG=flash-gui.img SD= tools/emulator-in-docker.sh
#
# The n810 machine was REMOVED IN QEMU 9.2 and Homebrew ships 11.x, so no
# packaged build on macOS can run this. Ubuntu 24.04 still ships 8.2, which
# can. See BUILDING.md for building QEMU 9.1.3 yourself if you want a native
# window instead of VNC.
#
# The VNC server binds to 0.0.0.0 INSIDE the container and is published only
# to the host's loopback. The container's network is already isolated, so the
# publish rule is the security boundary, and the result is what
# tools/emulator-gui.sh gives you directly: reachable from this machine only.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
VOLUME="${VOLUME:-n810-build}"
IMAGE="${IMAGE:-n810-emulator}"
PORT="${VNC_PORT:-5901}"

command -v docker >/dev/null || { echo "docker not found"; exit 1; }
docker volume inspect "$VOLUME" >/dev/null 2>&1 || { echo "no '$VOLUME' volume -- run tools/build-in-docker.sh"; exit 1; }

# Built once and cached. qemu-system-arm is the emulator; socat is here so you
# can take a screenshot through the monitor socket without a VNC client.
if ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
  echo "==> Building the $IMAGE image (once)"
  docker build -q -t "$IMAGE" - <<'DOCKERFILE' >/dev/null
FROM ubuntu:24.04
RUN apt-get update -qq && \
    apt-get install -y -qq --no-install-recommends qemu-system-arm socat && \
    rm -rf /var/lib/apt/lists/*
DOCKERFILE
fi

# -e VAR with no value forwards the host's value when it is set, and passes
# nothing when it is not -- so `SD= tools/emulator-in-docker.sh` reaches the
# guest as an empty SD and boots with no card, while an unset SD gets the
# default below.
exec docker run --rm -it \
  -p "127.0.0.1:$PORT:$PORT" \
  -e IMG -e SD -e VNC_PASSWORD \
  -v "$VOLUME:/work" \
  -v "$ROOT/tools:/src/tools:ro" \
  -w /work "$IMAGE" bash -c '
    cp -a /src/tools/. /work/tools/
    exec env VNC_BIND=0.0.0.0 \
             VNC_PORT='"$PORT"' \
             VNC_PASSWORD="${VNC_PASSWORD:-n810}" \
             IMG="${IMG:-flash-stock.img}" \
             SD="${SD-sd.img}" \
         tools/emulator-gui.sh
  '
