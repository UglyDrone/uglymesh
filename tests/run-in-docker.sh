#!/bin/sh
# Run the UglyMesh tests in an OpenWrt 25.12 rootfs container (real uci,
# ucode and busybox; services are stubbed). Usage: tests/run-in-docker.sh
set -e
cd "$(dirname "$0")/.."
IMAGE="${UGLYMESH_TEST_IMAGE:-openwrt/rootfs:x86-64-openwrt-25.12}"
exec docker run --rm --platform linux/amd64 -v "$PWD:/src:ro" "$IMAGE" sh /src/tests/run.sh
