#!/usr/bin/env bash
# Load malbox on a new host and install the launcher.
#   ./install-malbox.sh [/usr/local/bin]
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEST="${1:-$HOME/.local/bin}"

ARCHIVE="$(ls "$HERE"/malbox-*.tar.zst 2>/dev/null | head -1)"
[ -n "$ARCHIVE" ] || { echo "no malbox-*.tar.zst next to this script" >&2; exit 1; }

if [ -f "${ARCHIVE}.sha256" ]; then
    echo "[*] verifying checksum ..."
    ( cd "$HERE" && sha256sum -c "$(basename "${ARCHIVE}.sha256")" )
fi

RUNTIME=podman; command -v podman >/dev/null || RUNTIME=docker
command -v "$RUNTIME" >/dev/null || { echo "need podman or docker" >&2; exit 1; }

echo "[*] loading image with $RUNTIME (this unpacks ~15GB, be patient) ..."
zstd -dc "$ARCHIVE" | "$RUNTIME" load

mkdir -p "$DEST"
install -m 0755 "$HERE/malbox" "$DEST/malbox"

cat <<EOF

malbox installed.

  launcher : $DEST/malbox
  image    : localhost/malbox:latest

If $DEST is not on your PATH, add it. Then:

  malbox --help
  malbox -s ~/samples -w ~/cases/today

This host has no /games/vmdir/malbox/storage, so the launcher will use your
default $RUNTIME storage. If that store uses the vfs driver, expect the image to
consume several times its nominal size; switch to overlay if so.
EOF
