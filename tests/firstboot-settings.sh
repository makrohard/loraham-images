#!/usr/bin/env bash
# Run the REAL first-boot SSH and callsign decisions of lhpc-firstboot: step_hostkeys and
# step_callsign cut out by sed (the tests/stackweb.sh way), and the line that runs step_sshd taken
# whole by grep -xF. ssh-keygen, systemctl, lhpc and run_step are stubs that record each call.
# The operator's labwc keyboard writer runs on a tmp HOME; step_keyboard is cut out and read as text.
# step_firewall is cut out too and runs with the real fw-render.py next to a fake LHPC renderer: root
# applies only what it rendered from the candidate, never the script the operator's lhpc printed, and
# asks for the AP's accepts only with WIFI_MODE=ap.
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

echo "== firstboot: the firewall step runs only what root rendered, never what the operator's lhpc printed =="
eval "$(sed -n '/^step_firewall(){/,/^}/p' "$FB")"
if declare -F step_firewall >/dev/null; then
  FWT="$(mktemp -d)"; trap 'rm -rf "${TMP:-}" "$FWT"' EXIT
  # The real fw-render.py next to a FAKE lhpc_fw: render_apply_script notes that root rendered
  # ($RENDERED), for which user id, and returns a script that writes the candidate it got to $OUT.
  # Like LHPC's, it takes the id of the user who runs it when it is given none.
  mkdir -p "$FWT/lib/lhpc_fw"; cp overlay/usr/local/lib/lhpc-firstboot/fw-render.py "$FWT/lib/"
  : > "$FWT/lib/lhpc_fw/__init__.py"
  cat > "$FWT/lib/lhpc_fw/firewall.py" <<'PY'
import os
def validate_candidate(cand):
    return ["bad"] if isinstance(cand, dict) and "bad" in cand else []
def render_apply_script(cj, uid=None):
    uid = os.getuid() if uid is None else uid
    with open(os.environ["RENDERED"], "w") as f:
        f.write(f"SocketUser={uid}\n")
    if '"unparsable"' in cj:
        return "(\n"
    if '"other_user"' in cj:
        uid += 1
    return f"SocketUser={uid}\n" + "printf '%s\\n' '" + cj + "' > \"$OUT\"\n"
PY
  # shellcheck disable=SC2034  # read by the eval'd step_firewall
  FW_RENDER="$FWT/lib/fw-render.py"; OP_UID=$(( $(id -u) + 4242 ))   # never the user who runs this test
  # lhpc's printed script in the real shape (helper heredoc, then the candidate heredoc, not in the
  # canonical form) plus one line outside any heredoc that only root running this file would run.
  # shellcheck disable=SC2016  # the printed lines are literal text
  printed(){ # $1 = candidate JSON, or "" for no candidate block
    printf '%s\n' '#!/usr/bin/env bash' "cat > /dev/null <<'LHPC_EOF_HELPER'" 'print("helper")' LHPC_EOF_HELPER
    [ -z "$1" ] || printf '%s\n' "cat > /dev/null <<'LHPC_EOF_CANDIDATE'" "$1" LHPC_EOF_CANDIDATE
    printf '%s\n' 'touch "$MARK"'
  }
  export OUT="$FWT/out" MARK="$FWT/mark" RENDERED="$FWT/rendered"
  # fw CI CANDIDATE [WIFI_MODE]: a fresh run of the real step_firewall (no file left from an earlier
  # case); prints "<rc> <fail line>"; $FWT/calls holds every other lhpc call.
  fw(){
    rm -f "$OUT" "$MARK" "$RENDERED" "$FWT/calls"; printed "$2" > "$FWT/printed"
    local rc=0
    # shellcheck disable=SC2034,SC2317  # the eval'd step_firewall reads these and calls the lhpc stub
    ( CI="$1" FIREWALL=on PROXY_MODE=none WIFI_MODE="${3:-}" AP_CIDR=10.42.0.0/24 OP=op
      lhpc(){ if [ "$*" = "firewall --script" ]; then cat "$FWT/printed"; else { printf '%q ' lhpc "$@"; echo; } >> "$FWT/calls"; fi; }
      step_firewall ) > "$FWT/log" 2>&1 || rc=$?
    echo "$rc $(grep -m1 '^fail:' "$FWT/log")"
  }
  GOOD='{"schema": 2,  "allow": [1,2], "a": "x"}'
  same "a valid candidate: first boot goes on" "0 " "$(fw 0 "$GOOD")"
  same "root applies its own rendering of the canonical candidate" '{"a": "x", "allow": [1, 2], "schema": 2}' \
    "$(cat "$OUT" 2>/dev/null)"
  same "the operator, not root, may ask the firewall for changes" "SocketUser=$OP_UID" "$(cat "$RENDERED" 2>/dev/null)"
  # Anchor: $OUT above was written in this same run, so the step did run.
  if [ ! -e "$MARK" ]; then ok "the operator's lines outside the candidate never run as root"
  else bad "root ran the operator's printed script"; fi
  same "an invalid candidate stops first boot" "1 fail: firewall render failed" "$(fw 0 '{"bad": 1}')"
  if [ ! -e "$OUT" ] && [ ! -e "$MARK" ]; then ok "an invalid candidate applies nothing"
  else bad "an invalid candidate applied something"; fi
  same "no candidate block stops first boot" "1 fail: firewall render failed" "$(fw 0 "")"
  if [ ! -e "$MARK" ]; then ok "no candidate block runs nothing"; else bad "no candidate block ran the printed script"; fi
  same "CI: a valid candidate renders and first boot goes on" "0 " "$(fw 1 "$GOOD")"
  if [ -e "$RENDERED" ] && [ ! -e "$OUT" ]; then ok "CI: root rendered the script and applied nothing"
  else bad "CI: root did not render the script, or it applied it"; fi
  same "CI: no candidate block stops first boot" "1 fail: firewall render failed" "$(fw 1 "")"
  same "CI: a rendered script that does not parse stops first boot" "1 fail: firewall apply script does not parse" \
    "$(fw 1 '{"unparsable": 1}')"
  same "CI: a rendered script that lets another user ask stops first boot" \
    "1 fail: firewall apply script does not let op ask for changes" "$(fw 1 '{"other_user": 1}')"
  same "WIFI_MODE=ap: first boot goes on" "0 " "$(fw 0 "$GOOD" ap)"
  same "WIFI_MODE=ap: the AP's DHCP/DNS accepts on wlan0 for the AP's network" \
    "lhpc firewall --mode secure-default --ap on --ap-interface wlan0 --ap-cidr 10.42.0.0/24 --allow-endpoints '' " \
    "$(cat "$FWT/calls" 2>/dev/null)"
  for mode in client off ""; do
    same "WIFI_MODE='$mode': first boot goes on" "0 " "$(fw 0 "$GOOD" "$mode")"
    same "WIFI_MODE='$mode': no AP accepts" "lhpc firewall --mode secure-default --ap off --allow-endpoints '' " \
      "$(cat "$FWT/calls" 2>/dev/null)"
  done
else
  bad "step_firewall not in $FB"
fi

[ "$fails" -eq 0 ] || { echo "firstboot settings tests FAILED"; exit 1; }
echo "firstboot settings tests passed"
