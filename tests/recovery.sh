#!/usr/bin/env bash
# Run the REAL lhpc-recovery (the boot-time SSH fallback) with stubbed ssh-keygen, install and
# systemctl first on PATH; each stub records its argv. Its image.env path is moved into the scratch
# dir (the tests/recovery-ap.sh way), so SSH_ENABLE comes from the case, never from the host;
# so is /var/lib/lhpc, where the first setup leaves its marker.
# Expected calls come from the table below, never from the script.
set -o errexit -o nounset -o pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

SRC=overlay/usr/local/sbin/lhpc-recovery
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
fails=0
ok(){ echo "  ok: $1"; }
bad(){ echo "  FAIL: $1"; fails=1; }
t(){ local what="$1"; shift; if "$@"; then ok "$what"; else bad "$what"; fi; }

mkdir -p "$TMP/bin" "$TMP/etc/lhpc" "$TMP/var/lib/lhpc"
for c in ssh-keygen install systemctl; do
  # shellcheck disable=SC2016  # the stub expands its own $* and $CALLS
  printf '#!/bin/sh\necho "%s $*" >> "$CALLS"\n' "$c" > "$TMP/bin/$c"; chmod +x "$TMP/bin/$c"
done
sed -e "s#/etc/lhpc/#$TMP/etc/lhpc/#g" -e "s#/var/lib/lhpc/#$TMP/var/lib/lhpc/#g" "$SRC" > "$TMP/recovery.sh"
export CALLS="$TMP/calls"

# run <SSH_ENABLE value>: a fresh call log; the script's output in $TMP/out.
run(){
  : > "$CALLS"
  printf 'SSH_ENABLE=%s\n' "$1" > "$TMP/etc/lhpc/image.env"
  PATH="$TMP/bin:$PATH" sh "$TMP/recovery.sh" > "$TMP/out" 2>&1
}

echo "== lhpc-recovery: SSH off stays off =="
if run off; then ok "SSH_ENABLE=off exits 0"; else bad "SSH_ENABLE=off exit $?"; fi
t "the 'stays off' line is logged" grep -qxF 'lhpc-recovery: SSH_ENABLE!=on — SSH stays off for this image' "$TMP/out"
t "no ssh-keygen/install/systemctl call" [ ! -s "$CALLS" ]

echo "== lhpc-recovery: SSH on starts sshd without waiting =="
want='ssh-keygen -A
install -d -m0755 /run/sshd
systemctl enable ssh.socket
systemctl start --no-block ssh.socket'
if run on; then ok "SSH_ENABLE=on exits 0"; else bad "SSH_ENABLE=on exit $?"; fi
got="$(cat "$CALLS")"
t "exactly the 4 calls, in order (got: ${got//$'\n'/; })" [ "$got" = "$want" ]
t "the 'enabled and starting' line is logged" \
  grep -qxF 'lhpc-recovery: recovery sshd enabled and starting on all interfaces' "$TMP/out"

echo "== lhpc-recovery: after the first setup SSH stays as it is set =="
touch "$TMP/var/lib/lhpc/.firstboot-done"
if run on; then ok "first setup done exits 0"; else bad "first setup done exit $?"; fi
t "no ssh-keygen/install/systemctl call" [ ! -s "$CALLS" ]
t "the 'stays as it is set' line is logged" \
  grep -qxF 'lhpc-recovery: first setup complete — SSH stays as it is set' "$TMP/out"

[ "$fails" -eq 0 ] || { echo "recovery tests FAILED"; exit 1; }
echo "recovery tests passed"
