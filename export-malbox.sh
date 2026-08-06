#!/usr/bin/env bash
# Export malbox as a portable archive plus everything needed to run it
# elsewhere. Produces dist/malbox-<date>.tar.zst, a checksum, and a self
# contained install script.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PM="$HERE/pm"
IMAGE="${1:-localhost/malbox:latest}"
DIST="$HERE/dist"
STAMP="$(date +%Y%m%d)"
BASE="malbox-${STAMP}"

mkdir -p "$DIST"
export TMPDIR="${TMPDIR:-$HERE/tmp}"
mkdir -p "$TMPDIR"

echo "[*] exporting $IMAGE ..."
"$PM" save --format oci-archive -o "$DIST/${BASE}.tar" "$IMAGE"

# Level 13 rather than 19: on a ~16 GB image the extra levels cost tens of
# minutes for a couple of percent, and this archive gets copied, not archived.
LEVEL="${MALBOX_ZSTD_LEVEL:-13}"
echo "[*] compressing (zstd -$LEVEL, all cores; this takes a while) ..."
zstd -T0 "-$LEVEL" --rm -f "$DIST/${BASE}.tar" -o "$DIST/${BASE}.tar.zst"

echo "[*] checksumming ..."
( cd "$DIST" && sha256sum "${BASE}.tar.zst" > "${BASE}.tar.zst.sha256" )

# Ship the launcher next to the archive so the bundle is self-sufficient.
cp "$HERE/malbox" "$DIST/malbox"

cat > "$DIST/install-malbox.sh" <<'INSTALL'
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
INSTALL
chmod +x "$DIST/install-malbox.sh"

cat > "$DIST/README.md" <<'EOF'
# malbox — portable malware RE container

Ephemeral REMnux-based reverse-engineering environment. Every run starts from
the pristine image; nothing survives except what you write to the `-w` work
directory.

## Install

```sh
./install-malbox.sh            # loads the image, installs the launcher
malbox --help
```

Needs podman (preferred) or docker, plus `zstd`.

## Use

```sh
malbox -s ~/samples -w ~/cases/today     # interactive
malbox -s ~/samples -- mal-triage /samples/evil.exe
malbox -g -s ~/samples ghidraRun         # GUI
```

Inside the container: `malbox-help` for the cheat sheet, `malbox-audit` to
verify tooling, `install-report` to see what installed at build time.

## Safety

Wine is deliberately absent, so Windows PE samples cannot execute here — that
is what makes a shared-kernel container acceptable for PE analysis. Do **not**
natively execute untrusted Linux ELF samples and expect containment; a
container shares the host kernel. Use emulation (`speakeasy`, `qiling`)
instead.

Full documentation is in the author's org-roam notes under the `malbox` tag.
EOF

echo
echo "[+] done:"
ls -lh "$DIST"
