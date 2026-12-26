#!/usr/bin/env bash
# Cross-compile Tailscale, and the Go runtime test, for the N810.
#
#   tools/build-tailscale.sh [out-dir]      # default ./out/tailscale
#
# Needs any Go from 1.21 on: it downloads the 1.22.12 toolchain by itself.
#
# The versions are pinned for a reason. Go 1.23 needs eventfd2, which the
# 2.6.21 backport does not have, and Tailscale 1.72.1 is the last release
# whose go.mod accepts Go 1.22. Both are out of support and get no security
# fixes. See APPS.md before you run this on a network.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT="${1:-$PWD/out/tailscale}"
TS_VERSION=1.72.1
export GOTOOLCHAIN=go1.22.12

command -v go >/dev/null || { echo "go not found"; exit 1; }
mkdir -p "$OUT" && OUT="$(cd "$OUT" && pwd)"

echo "==> Fetching tailscale.com v$TS_VERSION"
# go.sum in the module, and the Go checksum database, verify the download.
SRC=$(cd "$HERE/go-probe" && go mod download -json "tailscale.com@v$TS_VERSION" \
      | sed -n 's/^\t"Dir": "\(.*\)",*$/\1/p')
[ -d "$SRC" ] || { echo "download failed"; exit 1; }

# ARMv6 with VFP, and no cgo, so nothing depends on the glibc of the device.
export GOOS=linux GOARCH=arm GOARM=6 CGO_ENABLED=0

echo "==> Building go-probe"
( cd "$HERE/go-probe" && go build -trimpath -ldflags '-s -w' -o "$OUT/go-probe" . )

echo "==> Building tailscaled, with the tailscale command inside it"
# One binary that acts on its own name is 10 MB smaller than two. The omit tags
# are those of Tailscale's own build_dist.sh --extra-small.
( cd "$SRC" && go build -trimpath \
    -tags ts_include_cli,ts_omit_aws,ts_omit_bird,ts_omit_tap,ts_omit_kube,ts_omit_completion \
    -ldflags "-s -w -X tailscale.com/version.shortStamp=$TS_VERSION -X tailscale.com/version.longStamp=$TS_VERSION-n810" \
    -o "$OUT/tailscaled" ./cmd/tailscaled )
ln -sf tailscaled "$OUT/tailscale"

ls -l "$OUT" | sed 's/^/    /'
