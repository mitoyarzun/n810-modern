#!/usr/bin/env bash
# Run a command in the maemo-react dev container.
#
#   devhost/run.sh 'runtime/build.sh desktop'
#
# The container sees the repository at /repo and the n810-build volume at
# /work (the Diablo sysroot, the n810-modern curl build, the emulator). It
# starts in /repo/maemo-react. The image is built once from devhost/Dockerfile.
# Set PORTS, for example PORTS='-p 127.0.0.1:5902:5902', to publish a port.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
IMAGE="${IMAGE:-maemo-react-dev}"
VOLUME="${VOLUME:-n810-build}"
PORTS="${PORTS:-}"

command -v docker >/dev/null || { echo "docker not found"; exit 1; }
docker volume inspect "$VOLUME" >/dev/null 2>&1 ||
  { echo "no '$VOLUME' volume -- run tools/build-in-docker.sh first"; exit 1; }
docker image inspect "$IMAGE" >/dev/null 2>&1 ||
  docker build -q -t "$IMAGE" "$HERE" >/dev/null

TTY=""
[ -t 0 ] && [ -t 1 ] && TTY="-t"
# shellcheck disable=SC2086  # PORTS and TTY are empty or whole options
exec docker run --rm -i $TTY $PORTS \
  -v "$VOLUME:/work" -v "$REPO:/repo" -w /repo/maemo-react \
  "$IMAGE" bash -c "$*"
