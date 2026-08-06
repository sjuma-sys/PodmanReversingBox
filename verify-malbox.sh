#!/usr/bin/env bash
# verify-malbox.sh - prove the isolation and ephemerality properties still hold.
# Run this after any rebuild, or on a new host after importing the image.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MALBOX="$HERE/malbox"
IMAGE="${1:-localhost/malbox:latest}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/samples" "$TMP/work"
echo "PAYLOAD" > "$TMP/samples/test.bin"
cp /bin/echo "$TMP/samples/fake-sample" 2>/dev/null && chmod +x "$TMP/samples/fake-sample"

pass=0; fail=0
check() {  # check <name> <expected-substring> <command...>
    local name="$1" want="$2"; shift 2
    local got; got="$("$@" 2>&1)"
    if printf '%s' "$got" | grep -q -- "$want"; then
        printf '  \033[32m[PASS]\033[0m %s\n' "$name"; pass=$((pass+1))
    else
        printf '  \033[31m[FAIL]\033[0m %s\n         wanted %q in: %s\n' "$name" "$want" "${got:0:200}"
        fail=$((fail+1))
    fi
}

m() { "$MALBOX" --image "$IMAGE" "$@"; }

echo "verifying $IMAGE"
echo
echo "Isolation"
check "image rootfs is read-only"  "Read-only file system" \
      m -- sh -c 'touch /usr/local/bin/persist'
check "no network interface by default" "1" \
      m -- sh -c 'ip -o link show | wc -l'
check "network available with --net" "2" \
      m -n -- sh -c 'ip -o link show | wc -l'
check "samples mount is read-only" "Read-only file system" \
      m -s "$TMP/samples" -- sh -c 'touch /samples/x'
check "samples mount is noexec" "Permission denied" \
      m -s "$TMP/samples" -- sh -c '/samples/fake-sample hi'
check "all capabilities dropped" "0000000000000000" \
      m -- sh -c 'grep CapEff /proc/self/status'
check "wine is absent (PE cannot execute)" "NOWINE" \
      m -- sh -c 'command -v wine wine64 >/dev/null || echo NOWINE'

echo
echo "Ephemerality"
m -- sh -c 'echo dirty > /tmp/marker' >/dev/null 2>&1
check "tmp does not survive a run"  "gone" \
      m -- sh -c 'test -f /tmp/marker && echo LEAKED || echo gone'
m -- sh -c 'echo dirty > /home/remnux/.marker' >/dev/null 2>&1
check "home does not survive a run" "gone" \
      m -- sh -c 'test -f /home/remnux/.marker && echo LEAKED || echo gone'
check "/work does persist"          "kept" \
      sh -c "$MALBOX --image '$IMAGE' -w '$TMP/work' -- sh -c 'echo kept > /work/o' >/dev/null 2>&1; cat '$TMP/work/o'"
# Files written inside must come back owned by the invoking host user, not by
# an unmapped subuid that would need root to delete.
check "/work files owned by host user" "$(id -un)" \
      sh -c "stat -c %U '$TMP/work/o' 2>/dev/null"

echo
echo "Tooling"
check "malbox-help present"   "malbox"  m -- malbox-help
check "audit runs"            "present" m -- malbox-audit --quiet
check "capa present"          "capa"    m -- sh -c 'capa --version 2>&1 | head -1'
check "refinery present"      "usage"   m -- sh -c 'xtp --help 2>&1 | head -3'

echo
printf '\033[1m%d passed, %d failed\033[0m\n' "$pass" "$fail"
[ "$fail" -eq 0 ] || exit 1
