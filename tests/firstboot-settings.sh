#!/usr/bin/env bash
# Run the REAL first-boot SSH and callsign decisions of lhpc-firstboot: step_hostkeys and
# step_callsign cut out by sed (the tests/stackweb.sh way), and the line that runs step_sshd taken
# whole by grep -xF. ssh-keygen, systemctl, lhpc and run_step are stubs that record each call.
# The operator's labwc keyboard writer runs on a tmp HOME; step_keyboard is cut out and read as text.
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

echo "== firstboot: the operator's labwc keyboard file is written as the operator, never by root =="
for f in set_env_kv labwc_op_env; do eval "$(sed -n "/^$f(){/,/^}/p" "$FB")"; done
if declare -F set_env_kv labwc_op_env >/dev/null; then
  TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
  envf="$TMP/home/.config/labwc/environment"
  HOME="$TMP/home" labwc_op_env de "" || bad "the writer failed on a fresh home"
  same "a fresh home gets the four keys" \
    $'XKB_DEFAULT_MODEL=pc105\nXKB_DEFAULT_LAYOUT=de\nXKB_DEFAULT_VARIANT=\nXKB_DEFAULT_OPTIONS=' "$(cat "$envf")"
  echo "XCURSOR_SIZE=24" >> "$envf"
  HOME="$TMP/home" labwc_op_env de,us grp:alt_shift_toggle || bad "the re-run failed"
  same "a re-run converges and keeps the operator's own key" \
    $'XKB_DEFAULT_MODEL=pc105\nXKB_DEFAULT_LAYOUT=de,us\nXKB_DEFAULT_VARIANT=\nXKB_DEFAULT_OPTIONS=grp:alt_shift_toggle\nXCURSOR_SIZE=24' \
    "$(cat "$envf")"
  # The real two-line call from step_keyboard, with as_op running as this user on a chosen HOME and fail recorded.
  call="$(sed -n '/^  as_op bash -c/{N;p}' "$FB")"
  # shellcheck disable=SC2034,SC2317  # the eval'd call reads layout/opts/OP and calls the stubs
  opcall(){ ( H="$1" layout="$2" opts="$3" OP=op; as_op(){ env HOME="$H" "$@"; }; fail(){ echo "fail: $*"; }
              eval "$call" ) 2>/dev/null; }
  same "the as_op call writes the operator's file" "" "$(opcall "$TMP/op" de,us grp:alt_shift_toggle)"
  same "the as_op call passes layout and options" \
    $'XKB_DEFAULT_MODEL=pc105\nXKB_DEFAULT_LAYOUT=de,us\nXKB_DEFAULT_VARIANT=\nXKB_DEFAULT_OPTIONS=grp:alt_shift_toggle' \
    "$(cat "$TMP/op/.config/labwc/environment" 2>/dev/null)"
  : > "$TMP/notadir"
  same "an operator file it cannot write stops first boot" \
    "fail: keyboard layout not applied to /home/op/.config/labwc/environment" "$(opcall "$TMP/notadir/op" de "")"
else
  bad "set_env_kv and labwc_op_env (the operator's labwc writer) not both in $FB"
fi
kb="$(sed -n '/^step_keyboard(){/,/^}/p' "$FB" | grep -v '^ *#')"
# shellcheck disable=SC2016  # $OP, $(...) and $@ are matched as literal text
{
  case "$kb" in *"install -d -o"*|*chown*) bad "step_keyboard re-owns a path (install -d -o or chown)";;
                *) ok "step_keyboard re-owns nothing (no install -d -o, no chown)";; esac
  rest="${kb//'|| fail "keyboard layout not applied to /home/$OP/.config/labwc/environment"'/}"
  case "$rest" in *'/home/$OP'*) bad "root writes under /home/\$OP in step_keyboard";;
                  *) ok "root writes nothing under /home/\$OP (only the failure text names it)";; esac
  case "$kb" in *'as_op bash -c "set -e; $(declare -f set_env_kv labwc_op_env); labwc_op_env \"\$@\"" _ "$layout" "$opts"'*)
                  ok "the operator file is written through as_op";;
                *) bad "the operator file is not written through as_op";; esac
}

[ "$fails" -eq 0 ] || { echo "firstboot settings tests FAILED"; exit 1; }
echo "firstboot settings tests passed"
