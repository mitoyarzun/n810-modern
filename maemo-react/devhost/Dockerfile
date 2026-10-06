# The maemo-react dev image: the desktop toolchain (GTK 2.24, curl), the Diablo
# cross toolchain, qemu-user and qemu-system-arm, and a virtual X server.
# Ubuntu 24.04 is pinned: it still ships libgtk2.0-dev, and qemu 8.2 still
# has the n810 machine (removed in qemu 9.2).
FROM ubuntu:24.04
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update -qq && apt-get install -y -qq --no-install-recommends \
      build-essential pkg-config libgtk2.0-dev libcurl4-openssl-dev \
      gcc-arm-linux-gnueabi binutils-arm-linux-gnueabi \
      qemu-user qemu-system-arm mtd-utils socat \
      xvfb x11vnc xauth procps \
      dpkg-dev python3 openssl curl ca-certificates file perl \
    && rm -rf /var/lib/apt/lists/*
