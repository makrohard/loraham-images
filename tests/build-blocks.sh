#!/usr/bin/env bash
# The shared per-variant harness: REAL blocks cut out of the image scripts (builder/build.sh, and
# the other builder and overlay scripts the variant gates live in) run against a scratch ROOT, once
# per config/<v>.env (loaded with lib.sh's load_env, as build.sh does), with stubs that record
# their calls; each case compares what ran (files made, recorded calls) per variant with a table.
# A block is cut in one of three ways: an `if` block = the column-0 `if` above its anchor line, up to
# the next column-0 `fi` (picked by the anchor, not by the condition, so a changed condition is
# still run, and build.sh has two equal desktop `if` lines); a function = `name(){` to the next
# column-0 `}`; plain lines = from a named first line up to the line before a named next one. The cut's
# line count is checked against the table first, so a cut that took a nested fi stops the test instead
# of testing half a block.
# Expected values come from the tables below, never from the scripts or the env files.
# shellcheck disable=SC2016  # the cut scripts' text and the cases' code expand in run's subshell, not here
set -o errexit -o nounset -o pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
fails=0
ok(){ echo "  ok: $1"; }
bad(){ echo "  FAIL: $1"; fails=1; }
t(){ local what="$1"; shift; if "$@"; then ok "$what"; else bad "$what"; fi; }

# cut_len <name> <lines>: the cut is as long as the table says.
cut_len(){
  [ "$(wc -l < "$TMP/$1.sh")" = "$2" ] || { echo "  FAIL: block $1 is $(wc -l < "$TMP/$1.sh") lines, want $2 (moved or edited?)"; exit 1; }
}
# cut_block <name> <file> <anchor text> <lines>: the column-0 `if` the line holding the anchor (fixed
# string) sits in, from that `if` up to the next column-0 `fi`, length checked.
cut_block(){
  awk -v b="$3" 'on { print; if ($0 == "fi") exit; next }
       /^if / { buf = $0; open = 1; next }
       open { buf = buf "\n" $0; if ($0 == "fi") open = 0; else if (index($0, b)) { print buf; on = 1 } }' "$2" > "$TMP/$1.sh"
  cut_len "$1" "$4"
}
# cut_func <name> <file> <lines>: the function `name(){` up to the next column-0 `}`, length checked.
cut_func(){
  awk -v f="$1(){" 'on { print; if ($0 == "}") exit; next }
       index($0, f) == 1 { print; on = 1 }' "$2" > "$TMP/$1.sh"
  cut_len "$1" "$3"
}
# cut_lines <name> <file> <first line> <end text> <lines>: from the line that is exactly <first line> up to the
# line before the next one that starts with <end text>, length checked.
cut_lines(){
  [ "$(grep -cxF -- "$3" "$2")" = 1 ] || { echo "  FAIL: block $1: '$3' is not one line of $2"; exit 1; }
  awk -v f="$3" -v e="$4" '$0 == f { on = 1 } on && index($0, e) == 1 { exit } on { print }' "$2" > "$TMP/$1.sh"
  cut_len "$1" "$5"
}
# shellcheck disable=SC2016  # build.sh text, literally
cut_block powersave builder/build.sh 'install -d -m0755 "$ROOT/etc/NetworkManager/conf.d"' 9
# shellcheck disable=SC2016
cut_block slimstage builder/build.sh 'install -m0755 "$_here/slim.sh"' 4
# shellcheck disable=SC2016
cut_block report    builder/build.sh 'head_room=$(( CAP - sz ))' 22
# shellcheck disable=SC2016
cut_block kvm       builder/build.sh '[ -c /dev/kvm ] && [ -w /dev/kvm ] || die' 3
# shellcheck disable=SC2016
cut_block pcroot    builder/build.sh 'mkdir -p "$ROOT/etc/cloud" && : > "$ROOT/etc/cloud/cloud-init.disabled"' 8
cut_block mdview    builder/build.sh 'install -D -m0755 -o root -g root "$_repo/assets/desktop/mdview"' 5
P=builder/provision.sh
cut_lines netflag   $P 'NETFLAG=""' 'say "bootstrap-deps.sh --dry-run' 3
cut_lines compcheck $P 'comp_rc=0' '# ---- 9b.' 10
cut_func  ini_set   $P 20
cut_block desktop   $P 'say "desktop conveniences: markdown viewer, launchers, CA-trust tooling"' 79
FB=overlay/usr/local/sbin/lhpc-firstboot
cut_func  run_step        $FB 7
cut_func  step_keyboard   $FB 53
cut_func  step_ap         $FB 26
cut_func  step_device_pki $FB 21
cut_func  step_expose     $FB 13
cut_func  step_browser_ca $FB 34
cut_block apblock         $FB 'say "step ap";' 8
# The one seam: the kvm block reads the device named by $KVM, so a case can name one that is there or not.
# shellcheck disable=SC2016
sed -i 's#^  \[ -c /dev/kvm \] && \[ -w /dev/kvm \] ||#  [ -c "$KVM" ] \&\& [ -w "$KVM" ] ||#' "$TMP/kvm.sh"
# shellcheck disable=SC2016
grep -qF '[ -c "$KVM" ] && [ -w "$KVM" ] || die' "$TMP/kvm.sh" || { echo "  FAIL: the kvm test line moved or changed"; exit 1; }

# rec <words>: a stub's call, one line in $TMP/calls (read back by `calls`).
rec(){ printf '%s\n' "$*" >> "$TMP/calls"; }
calls(){ cat "$TMP/calls"; }
same(){ if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 — want '${2//$'\n'/; }', got '${3//$'\n'/; }'"; fi; }
# run <variant> <block> [code]: a fresh scratch ROOT/OUT and call record, the variant's env loaded the way
# build.sh loads it, then the code (default `block`: source the cut block) in a subshell with errexit on,
# as the scripts run. The code sets the case's stubs and values before `block`, and calls a cut function after.
run(){
  local rc=0
  rm -rf "$TMP/root" "$TMP/out"; mkdir -p "$TMP/root/usr/local/sbin" "$TMP/out"; : > "$TMP/calls"
  set +o errexit
  ( set -o errexit
    # shellcheck source=builder/lib.sh
    . builder/lib.sh
    load_env config/onboarding-defaults.env
    load_env "config/$1.env"
    # shellcheck disable=SC2034  # read by the cut blocks
    ROOT="$TMP/root" _here="$PWD/builder" _repo="$PWD" sz=100 CAP=1000 FINAL="$TMP/out/x.img.xz" SLIM_REPORT="$TMP/report"
    # shellcheck disable=SC2317  # called by the cut blocks
    warn(){ :; }
    B="$2"
    # shellcheck disable=SC1090,SC2317
    block(){ . "$TMP/$B.sh"; }
    eval "${3:-block}" ) > "$TMP/run.log" 2>&1     # no `||` here: on its left bash ignores errexit in the subshell
  rc=$?
  set -o errexit
  [ "$rc" -eq 0 ] || { echo "  FAIL: block $2 on $1 exited $rc:"; sed 's/^/    /' "$TMP/run.log"; exit 1; }
}

echo "== build.sh: the Wi-Fi power-save drop-in follows the env =="
DROPIN="$TMP/root/etc/NetworkManager/conf.d/wifi-nopowersave.conf"
has_ps(){ [ -f "$DROPIN" ] && grep -qx 'wifi.powersave = 2' "$DROPIN"; }
no_ps(){ [ ! -e "$DROPIN" ]; }
for row in lite:yes desktop:no pc-headless:no; do
  v="${row%%:*}"; run "$v" powersave
  if [ "${row#*:}" = yes ]; then t "$v: drop-in with wifi.powersave = 2" has_ps; else t "$v: no drop-in" no_ps; fi
done

echo "== build.sh: slim staged on desktop only =="
STAGED=("$TMP/root/usr/local/sbin/lhpc-slim" "$TMP/root/usr/local/share/lhpc-slim.list")
staged(){ [ -x "${STAGED[0]}" ] && [ -s "${STAGED[1]}" ]; }
not_staged(){ [ ! -e "${STAGED[0]}" ] && [ ! -e "${STAGED[1]}" ]; }
for row in desktop:yes lite:no pc-headless:no; do
  v="${row%%:*}"; run "$v" slimstage
  if [ "${row#*:}" = yes ]; then t "$v: slim script + list staged" staged; else t "$v: nothing staged" not_staged; fi
done

echo "== build.sh: the final size is appended to a slim report only =="
FINAL_LINE='final x.img.xz: 100 bytes — cap 1000 bytes, headroom 900 bytes'
printf 'slim report\n' > "$TMP/report"; run desktop report
t "a non-empty report gets the final-size line" grep -qxF "$FINAL_LINE" "$TMP/report"
rm -f "$TMP/report"; run lite report
t "a missing report stays missing" [ ! -e "$TMP/report" ]

echo "== build.sh: the pc build refuses to start without KVM, a Pi build never asks =="
# shellcheck disable=SC2016  # the code runs in run's subshell
for row in "lite $TMP/none" "desktop $TMP/none" "pc-headless /dev/null" "pc-headless $TMP/none"; do
  read -r v dev <<<"$row"; run "$v" kvm 'KVM="$dev"; die(){ rec "die $*"; }; block'
  want=""
  [ "$v $dev" = "pc-headless $TMP/none" ] && want="die pc: /dev/kvm is missing or not writable (the pc boot test needs KVM)"
  same "$v, KVM device ${dev/#$TMP/<tmp>}: ${want:-no stop}" "$want" "$(calls)"
done

echo "== build.sh: the pc root gets cloud-init off, the netplan default, wait-online --any and SSH password login =="
PCFILES=(etc/cloud/cloud-init.disabled etc/netplan/90-lhpc-default.yaml
         etc/systemd/system/systemd-networkd-wait-online.service.d/lhpc-any.conf etc/ssh/sshd_config.d/50-lhpc-password.conf)
for row in pc-headless:yes lite:no desktop:no; do
  v="${row%%:*}"; run "$v" pcroot 'log(){ :; }; block'
  got=""; for f in "${PCFILES[@]}"; do [ ! -e "$TMP/root/$f" ] || got+="$f "; done
  if [ "${row#*:}" = yes ]; then
    same "$v: the four files written" "${PCFILES[*]} " "$got"
    same "$v: the netplan file is 0600" 600 "$(stat -c %a "$TMP/root/etc/netplan/90-lhpc-default.yaml" 2>/dev/null)"
  else same "$v: none of them" "" "$got"; fi
done

echo "== build.sh: the markdown viewer and its desktop entry are installed on desktop only =="
MDVIEW="install -D -m0755 -o root -g root $PWD/assets/desktop/mdview $TMP/root/usr/local/bin/mdview
install -D -m0644 -o root -g root $PWD/assets/desktop/mdview.desktop $TMP/root/usr/share/applications/mdview.desktop"
for row in desktop:yes lite:no pc-headless:no; do
  v="${row%%:*}"; run "$v" mdview 'install(){ rec "install $*"; }; block'
  if [ "${row#*:}" = yes ]; then same "$v: mdview + mdview.desktop installed root-owned" "$MDVIEW" "$(calls)"
  else same "$v: nothing installed" "" "$(calls)"; fi
done

echo "== provision.sh: the Wi-Fi Network panel's polkit rule is left out on desktop and pc-headless =="
for row in lite: desktop:--no-network-controls pc-headless:--no-network-controls; do
  v="${row%%:*}"; run "$v" netflag 'block; rec "NETFLAG=$NETFLAG"'
  same "$v: bootstrap-deps flag '${row#*:}'" "NETFLAG=${row#*:}" "$(calls)"
done

echo "== provision.sh: the desktop block installs its packages on desktop only =="
# The block runs up to its first apt-get: the stub records it and ends the run.
for row in desktop:yes lite:no pc-headless:no; do
  v="${row%%:*}"; run "$v" desktop 'say(){ :; }; die(){ rec "die $*"; }; apt-get(){ rec "apt-get $*"; exit 0; }; block'
  if [ "${row#*:}" = yes ]; then
    same "$v: python3-markdown + libnss3-tools installed first" \
      "apt-get install -y --no-install-recommends python3-markdown libnss3-tools" "$(calls)"
  else same "$v: the block is skipped" "" "$(calls)"; fi
done

echo "== provision.sh: the composition check gets the variant, and a failed check stops provisioning =="
printf '#!/bin/sh\nprintf "check VARIANT=%%s %%s\\n" "$VARIANT" "$*" >> "$CALLS"\nexit "$COMP_RC"\n' > "$TMP/check"
chmod +x "$TMP/check"
# shellcheck disable=SC2016  # the code runs in run's subshell
COMP='export CALLS="$TMP/calls" COMP_RC; as_op(){ "$@"; }; die(){ rec "die $*"; }
      LHPC_PY="$TMP/check" COMP_JSON="$TMP/comp.json"; block'
for v in lite desktop pc-headless; do
  run "$v" compcheck "COMP_RC=0; $COMP"
  same "$v: the check runs with VARIANT=$v and passes" "check VARIANT=$v /usr/local/sbin/lhpc-check-composition" "$(calls)"
done
run lite compcheck "COMP_RC=4; $COMP"
same "a failed check stops provisioning with its rc" \
  $'check VARIANT=lite /usr/local/sbin/lhpc-check-composition\ndie composition check failed (rc 4)' "$(calls)"

echo "== provision.sh: ini_set makes the file's directory and sets a key in its own section only =="
INI="$TMP/root/home/op/.config/mimeapps.list"
run desktop ini_set "block; ini_set '$TMP/root/new/dir/libfm.conf' config quick_exec 1"
same "a new file in a new directory" $'[config]\nquick_exec=1' "$(cat "$TMP/root/new/dir/libfm.conf" 2>/dev/null)"
run desktop ini_set "block; mkdir -p '${INI%/*}'
  printf '%s\n' '[Added Associations]' 'text/markdown=old.desktop' '[Default Applications]' 'text/markdown=old.desktop' > '$INI'
  ini_set '$INI' 'Default Applications' text/markdown mdview.desktop; ini_set '$INI' Extra k v"
same "the key is replaced in its section, the other section keeps its own, a missing section is added" \
  $'[Added Associations]\ntext/markdown=old.desktop\n[Default Applications]\ntext/markdown=mdview.desktop\n\n[Extra]\nk=v' \
  "$(cat "$INI" 2>/dev/null)"

FBSTUBS='say(){ :; }; fail(){ rec "fail $*"; }; lhpc(){ rec "lhpc $*"; }'
echo "== lhpc-firstboot: the console is exposed on the AP only on lite with EXPOSE_SCOPE=ap =="
EXPOSE_ON="lhpc webserver expose --cidr 10.42.0.0/24 --access-mode no-auth --confirm-phrase enable-remote-danger --replace-certificate"
for row in "lite ap on" "lite none off" "desktop ap off" "pc-headless ap off"; do
  read -r v ex want <<<"$row"; run "$v" step_expose "$FBSTUBS"'; EXPOSE=$ex AP_CIDR=10.42.0.0/24; block; step_expose'
  if [ "$want" = on ]; then same "$v, EXPOSE $ex: exposed on the AP" "$EXPOSE_ON" "$(calls)"
  else same "$v, EXPOSE $ex: loopback only" "lhpc webserver disable-remote" "$(calls)"; fi
done

echo "== lhpc-firstboot: the access point steps run on lite only =="
for row in lite:yes desktop:no pc-headless:no; do
  v="${row%%:*}"; run "$v" apblock 'say(){ :; }; step_ap(){ rec step_ap; }; step_confirm_ap(){ rec step_confirm_ap; }; block'
  if [ "${row#*:}" = yes ]; then same "$v: step_ap, then step_confirm_ap" $'step_ap\nstep_confirm_ap' "$(calls)"
  else same "$v: no AP step" "" "$(calls)"; fi
done

echo "== lhpc-firstboot: run_step skips a step that is done, and marks only a step that succeeded =="
run lite run_step 'STATE="$TMP/state"; mkdir -p "$STATE"; say(){ :; }; block
  run_step a rec ran a; run_step a rec ran a again; [ ! -f "$STATE/a.done" ] || rec "marker a"
  set +o errexit; ( set -o errexit; run_step b false ); rec "failed step rc $?"; set -o errexit
  [ -e "$STATE/b.done" ] || rec "no marker b"'
same "a done step is not run again; a failed step leaves no marker" \
  $'ran a\nmarker a\nfailed step rc 1\nno marker b' "$(calls)"

echo "== lhpc-firstboot: the browser CA step runs on desktop only =="
# The operator's home is a scratch dir holding a CA file (/home/../<scratch>), so on desktop the step gets
# past its gate and makes the NSS db there; the host's own /home is never read.
OPH="$TMP/op"; mkdir -p "$OPH/loraham-pi-control/config/tls/server-ca"
echo ca > "$OPH/loraham-pi-control/config/tls/server-ca/ca.crt"
for row in desktop:yes lite:no pc-headless:no; do
  v="${row%%:*}"; run "$v" step_browser_ca 'OP="..$TMP/op"; say(){ :; }; certutil(){ rec "certutil $*"; }; as_op(){ rec "as_op $*"; }
    block; step_browser_ca || rec "rc $?"'
  if [ "${row#*:}" = yes ]; then
    same "$v: past the gate, the NSS db made in the operator's home first" \
      "as_op mkdir -p /home/..$OPH/.local/share/pki/nssdb" "$(calls | head -1)"
    t "$v: the step returns 0" eval 'grep -q "^rc " "$TMP/calls"; [ $? = 1 ]'
  else same "$v: returns 0 and calls nothing" "" "$(calls)"; fi
done

echo "== lhpc-firstboot: the AP profile is made in AP mode with the AP address =="
MODIFY="nmcli connection modify lhpc-ap 802-11-wireless.mode ap 802-11-wireless.band bg ipv4.method shared ipv4.addresses 10.42.0.1/24 wifi-sec.key-mgmt wpa-psk wifi-sec.proto rsn wifi-sec.pairwise ccmp wifi-sec.group ccmp wifi-sec.pmf disable wifi-sec.psk pw345678 connection.autoconnect yes"
run lite step_ap "$FBSTUBS"'; nmcli(){ rec "nmcli $*"; }
  CI=1 AP_SSID_FINAL=lhpc-ab12 AP_ADDR=10.42.0.1 AP_PREFIX=24 AP_PSK_FINAL=pw345678; block; step_ap'
t "nmcli connection modify lhpc-ap: mode ap, band bg, shared 10.42.0.1/24, WPA2 only" grep -qxF "$MODIFY" "$TMP/calls"

echo "== lhpc-firstboot: the console certificate names the AP address on lite only =="
PKI="lhpc webserver init --confirm-recreate --dns localhost --dns box.local --ip 127.0.0.1"
for row in "lite $PKI --ip 10.42.0.1" "desktop $PKI" "pc-headless $PKI"; do
  v="${row%% *}"; run "$v" step_device_pki "$FBSTUBS"'; HOSTNAME_FINAL=box AP_ADDR=10.42.0.1; block; step_device_pki'
  same "$v: ${row#* }" "${row#* }" "$(calls)"
done

echo "== lhpc-firstboot: the keyboard step writes the labwc session files on desktop only =="
# The console part before the gate runs on stubs (no file outside the scratch); the first labwc write ends the run.
for row in desktop:yes lite:no pc-headless:no; do
  v="${row%%:*}"; run "$v" step_keyboard "$FBSTUBS"'; KB_FINAL=de OP=op; mktemp(){ echo "$TMP/kb"; }; mv(){ :; }
    chmod(){ :; }; grep(){ return 0; }; setupcon(){ :; }; systemctl(){ :; }
    set_env_kv(){ rec "set_env_kv $*"; exit 0; }; block; step_keyboard'
  if [ "${row#*:}" = yes ]; then same "$v: /etc/xdg/labwc/environment written first" \
      "set_env_kv /etc/xdg/labwc/environment XKB_DEFAULT_MODEL pc105" "$(calls)"
  else same "$v: returns after the console layout" "" "$(calls)"; fi
done

[ "$fails" -eq 0 ] || { echo "build-blocks tests FAILED"; exit 1; }
echo "build-blocks tests passed"
