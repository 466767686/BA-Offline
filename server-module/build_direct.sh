#!/bin/sh
# Build a one-file direct module containing the clean runtime payload.
# Usage: ./build_direct.sh /path/to/rootfs-clean.tar.gz [output.zip]
set -eu
HERE=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
ROOT=$(CDPATH= cd -- "$HERE/.." && pwd)
ROOTFS=${1:?usage: build_direct.sh rootfs.tar.gz [output.zip]}
OUT=${2:-$ROOT/ba_offline-direct-v1.6.zip}
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
cp -a "$HERE/module.prop" "$HERE/action.sh" "$HERE/service.sh" "$HERE/uninstall.sh" "$HERE/README.md" "$HERE/patch_metadata.sh" "$TMP/"
cp -a "$HERE/webroot" "$HERE/system" "$HERE/metadata" "$TMP/"
[ -d "$HERE/rootfs_update" ] && cp -a "$HERE/rootfs_update" "$TMP/"
mkdir -p "$TMP/runtime"
cp -a "$ROOT/standalone/ctl" "$TMP/runtime/ctl"
cp -a "$ROOT/standalone/device" "$TMP/runtime/device"
cp -a "$ROOTFS" "$TMP/rootfs.tar.gz"
( cd "$TMP" && zip -qr -0 "$OUT" . )
echo "built $OUT"
