#!/usr/bin/env bash
# Run the REAL first-boot SSH and callsign decisions of lhpc-firstboot: step_hostkeys and
# step_callsign cut out by sed (the tests/stackweb.sh way), and the line that runs step_sshd taken
# whole by grep -xF. ssh-keygen, systemctl, lhpc and run_step are stubs that record each call.
# Expected calls come from this file, never from the script.
set -o errexit -o nounset -o pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

FB=overlay/usr/local/sbin/lhpc-firstboot
fails=0
ok(){ echo "  ok: $1"; }
bad(){ echo "  FAIL: $1"; fails=1; }
same(){ if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 — want '${2//$'\n'/; }', got '${3//$'\n'/; }'"; fi; }

calls=""
rec(){ calls+="$*"$'\n'; }
ssh-keygen(){ rec "ssh-keygen $*"; }
systemctl(){ rec "systemctl $*"; }
lhpc(){ rec "lhpc $*"; return "${LHPC_RC:-0}"; }
run_step(){ rec "run_step $*"; }
say(){ :; }
fail(){ echo "fail: $*"; exit 1; }
for f in step_hostkeys step_callsign; do
  eval "$(sed -n "/^$f(){/,/^}/p" "$FB")"
  declare -F "$f" >/dev/null || { echo "  $f not found in $FB"; exit 1; }
done
# shellcheck disable=SC2016  # the line is matched as literal text
SSHD_LINE='if [ "${SSH_ENABLE:-off}" = "on" ]; then run_step sshd step_sshd; fi'
grep -qxF "$SSHD_LINE" "$FB" || { echo "  the step_sshd line is not in $FB"; exit 1; }

echo "== firstboot: SSH_ENABLE decides the host keys step and the sshd step =="
calls=""; SSH_ENABLE=on step_hostkeys
same "SSH on: host keys only, sshd left running" "ssh-keygen -A"$'\n' "$calls"
calls=""; SSH_ENABLE=off step_hostkeys
same "SSH off: host keys, then sshd disabled" \
  $'ssh-keygen -A\nsystemctl disable --now ssh.socket\nsystemctl disable --now ssh.service\n' "$calls"
calls=""; SSH_ENABLE=on eval "$SSHD_LINE"
same "SSH on: the sshd step runs" "run_step sshd step_sshd"$'\n' "$calls"
calls=""; SSH_ENABLE=off eval "$SSHD_LINE"
same "SSH off: no sshd step" "" "$calls"

echo "== firstboot: a configured callsign is set, a refused one stops first boot =="
calls=""; CALL_FINAL=N0ABC step_callsign
same "the callsign is set" "lhpc config operator --callsign N0ABC"$'\n' "$calls"
out="$(CALL_FINAL=N0ABC LHPC_RC=1 step_callsign)" && rc=0 || rc=$?
same "a refused callsign stops first boot" "1 fail: callsign set failed" "$rc $out"

[ "$fails" -eq 0 ] || { echo "firstboot settings tests FAILED"; exit 1; }
echo "firstboot settings tests passed"
