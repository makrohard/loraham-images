#!/usr/bin/env bash
# The seal's account, platform, network and secrets checks (builder/lib.sh root_locked, cloud_init_off,
# root_by_uuid, net_default_on, ssh_password_on, wait_online_ok, strip_device_secrets, strip_console_boot_state) on fixture
# roots, plus which of them seal.sh calls per PLATFORM. A check that passes the wrong state ships a root login,
# a stalled cloud-init boot, a root= that breaks on another disk bus, a PC without network or SSH login, a 2-minute boot
# wait, one device secret or the console records of the build boot on every card. The real functions are
# sourced from lib.sh in a child shell; the seal.sh dispatch block is extracted from seal.sh (not a copy).
# shellcheck disable=SC2016  # the extracted block expands its own variables
set -o errexit -o nounset -o pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

SRC="$PWD/builder/pc/wait-online-any.conf"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fails=0
ok(){ echo "  ok: $1"; }
bad(){ echo "  FAIL: $1"; fails=1; }

# check NAME WANT FN ARGS...: WANT = pass (the function returns and logs "assert OK") or a substring of
# the die message it must stop with. A fresh shell, so lib.sh's errexit + pipefail hold as in the build
# (inside `if ( ... )` bash ignores errexit, and a silent stop would pass as a return).
check(){
  local name="$1" want="$2" got; shift 2
  if bash -c '. builder/lib.sh; "$@"' _ "$@" >"$T/out" 2>&1; then got=pass; else got=died; fi
  case "$want:$got" in
    pass:pass) grep -q 'assert OK' "$T/out" && { ok "$name -> passes"; return; } ;;
    pass:*) ;;
    *:died) grep -qF "$want" "$T/out" && { ok "$name -> dies ($want)"; return; } ;;
  esac
  bad "$name: want '$want', got $got"; sed 's/^/    /' "$T/out"
}
# root NAME: a new empty fixture root; prints its path.
root(){ mkdir -p "$T/$1/etc"; echo "$T/$1"; }

echo "== root_locked: root has no password login on every variant =="
op='op:$y$j9T$salt$hash:20000:0:99999:7:::'
r="$(root rl-empty)"; printf 'root::20000:0:99999:7:::\n%s\n' "$op" > "$r/etc/shadow"; chmod 0640 "$r/etc/shadow"
check "empty root field" pass root_locked "$r"
[ "$(cat "$r/etc/shadow")" = "$(printf 'root:!:20000:0:99999:7:::\n%s' "$op")" ] \
  && ok "empty root field locked to '!', other lines unchanged" || bad "empty field not locked to '!': $(head -1 "$r/etc/shadow")"
[ "$(stat -c %a "$r/etc/shadow")" = 640 ] && ok "/etc/shadow mode kept" || bad "/etc/shadow mode changed"
[ ! -e "$r/etc/shadow.lhpc-new" ] && ok "no temp file left" || bad "temp file left"
n=0
for f in '*' '!' '!$y$j9T$salt$hash'; do
  n=$((n+1)); r="$(root "rl-kept$n")"; printf 'root:%s:20000:0:99999:7:::\n%s\n' "$f" "$op" > "$r/etc/shadow"; cp "$r/etc/shadow" "$T/before"
  check "root field '$f'" pass root_locked "$r"
  cmp -s "$T/before" "$r/etc/shadow" && ok "root field '$f' untouched" || bad "root field '$f' was rewritten"
done
r="$(root rl-hash)"; printf 'root:$y$j9T$salt$hash:20000:0:99999:7:::\n' > "$r/etc/shadow"
check "root with a password hash" "must start with ! or *" root_locked "$r"
r="$(root rl-none)"; printf '%s\n' "$op" > "$r/etc/shadow"
check "no root line" "must start with ! or *" root_locked "$r"

echo "== cloud_init_off (pc): disabled, no instance state =="
ci(){ local r; r="$(root "ci-$1")"; mkdir -p "$r/etc/cloud" "$r/var/lib/cloud"; echo "$r"; }
r="$(ci on)"; : > "$r/etc/cloud/cloud-init.disabled"
check "disabled, no instance" pass cloud_init_off "$r"
r="$(ci nofile)"
check "/etc/cloud without cloud-init.disabled" "cloud-init.disabled missing" cloud_init_off "$r"
r="$(ci inst)"; : > "$r/etc/cloud/cloud-init.disabled"; ln -s /var/lib/cloud/instances/i-1 "$r/var/lib/cloud/instance"
check "disabled + /var/lib/cloud/instance (dangling link)" "state present at /var/lib/cloud/instance" cloud_init_off "$r"
r="$(ci insts)"; : > "$r/etc/cloud/cloud-init.disabled"; mkdir -p "$r/var/lib/cloud/instances/i-1"
check "disabled + /var/lib/cloud/instances" "state present at /var/lib/cloud/instances" cloud_init_off "$r"

echo "== root_by_uuid (pc): every linux line's root= and the fstab / line by UUID=/PARTUUID= =="
# rb NAME GRUB_LINES FSTAB_LINE: grub.cfg + fstab fixture (lines as printf %b text).
rb(){ local r; r="$(root "rb-$1")"; mkdir -p "$r/boot/grub"; printf '%b' "$2" > "$r/boot/grub/grub.cfg"; printf '%b' "$3" > "$r/etc/fstab"; echo "$r"; }
L='\tlinux\t/boot/vmlinuz-6.12.0-amd64'
U='root=UUID=0a1b2c3d-1111-2222-3333-444455556666'; P='root=PARTUUID=9f8e7d6c-aaaa-bbbb-cccc-ddddeeeeffff'
FU='# <file system> <mount point>\nUUID=0a1b2c3d-1111-2222-3333-444455556666 / ext4 rw,discard,errors=remount-ro 0 1\n'
FP='PARTUUID=9f8e7d6c-aaaa-bbbb-cccc-ddddeeeeffff / ext4 rw 0 1\nPARTUUID=1234-15 /boot/efi vfat defaults 0 0\n'
check "UUID= in both" pass root_by_uuid "$(rb uu "menuentry 'Debian' {\n$L $U ro quiet\n}\n" "$FU")"
check "PARTUUID= in both, three linux lines" pass root_by_uuid \
  "$(rb pp "$L $P ro quiet\n$L $P ro single\n$L $P ro console=ttyS0\n" "$FP")"
check "grub root=/dev/vda1" "grub.cfg must name" root_by_uuid "$(rb dev "$L root=/dev/vda1 ro\n" "$FU")"
check "fstab / on /dev/vda1" "fstab must name" root_by_uuid "$(rb fdev "$L $U ro\n" '/dev/vda1 / ext4 rw 0 1\n')"
check "linux line without root=" "grub.cfg must name" root_by_uuid "$(rb noroot "$L ro quiet\n" "$FU")"
check "no linux line (empty grub.cfg)" "grub.cfg must name" root_by_uuid "$(rb empty '' "$FU")"
check "no / line in fstab" "fstab must name" root_by_uuid "$(rb nofs "$L $U ro\n" 'UUID=1234 /home ext4 rw 0 2\n')"
check "LABEL= in grub" "grub.cfg must name" root_by_uuid "$(rb lab "$L root=LABEL=root ro\n" "$FU")"
check "LABEL= in fstab" "fstab must name" root_by_uuid "$(rb flab "$L $U ro\n" 'LABEL=root / ext4 rw 0 1\n')"
check "several linux lines, the second root=/dev/vda1" "grub.cfg must name" root_by_uuid \
  "$(rb multi "$L $U ro quiet\n$L root=/dev/vda1 ro single\n$L $U ro\n" "$FU")"

echo "== net_default_on (pc): netplan DHCP default, mode 0600 =="
nd(){ local r; r="$(root "nd-$1")"; mkdir -p "$r/etc/netplan"; echo "$r"; }
r="$(nd on)"; install -m 0600 builder/pc/90-lhpc-default.yaml "$r/etc/netplan/90-lhpc-default.yaml"
check "the real file, 0600" pass net_default_on "$r"
check "absent" "90-lhpc-default.yaml missing" net_default_on "$(nd absent)"
r="$(nd mode)"; install -m 0644 builder/pc/90-lhpc-default.yaml "$r/etc/netplan/90-lhpc-default.yaml"
check "mode 0644" "must be mode 0600" net_default_on "$r"
r="$(nd nodhcp)"; sed 's/dhcp4: true/dhcp4: false/' builder/pc/90-lhpc-default.yaml > "$r/etc/netplan/90-lhpc-default.yaml"
chmod 0600 "$r/etc/netplan/90-lhpc-default.yaml"
check "without 'dhcp4: true'" "names no 'dhcp4: true'" net_default_on "$r"

echo "== ssh_password_on (pc): the drop-in byte for byte, read before the base's PasswordAuthentication no =="
SP="$PWD/builder/pc/sshd-password.conf"; INC='Include /etc/ssh/sshd_config.d/*.conf'
[ "$(grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' "$SP")" = "PasswordAuthentication yes" ] \
  && ok "the drop-in source sets exactly 'PasswordAuthentication yes' (as on the Pi images, nothing wider)" \
  || bad "builder/pc/sshd-password.conf must set exactly 'PasswordAuthentication yes'"
# sp NAME CONFIG(text) DROPIN(file, '-' = none): a root with the base's sshd_config and our drop-in
sp(){ local r; r="$(root "sp-$1")"; mkdir -p "$r/etc/ssh/sshd_config.d"; printf '%b' "$2" > "$r/etc/ssh/sshd_config"
  [ "$3" = - ] || cp "$3" "$r/etc/ssh/sshd_config.d/50-lhpc-password.conf"; echo "$r"; }
check "the base form (Include first, then PasswordAuthentication no) + the drop-in" pass ssh_password_on "$(sp base "$INC\nPasswordAuthentication no\n" "$SP")" "$SP"
check "an sshd_config without a PasswordAuthentication line" pass ssh_password_on "$(sp nopa "$INC\n" "$SP")" "$SP"
check "no drop-in" "differs from builder/pc/sshd-password.conf" ssh_password_on "$(sp none "$INC\nPasswordAuthentication no\n" -)" "$SP"
printf 'PasswordAuthentication no\n' > "$T/sp-no.conf"
check "a drop-in that says no" "differs from builder/pc/sshd-password.conf" ssh_password_on "$(sp dno "$INC\nPasswordAuthentication no\n" "$T/sp-no.conf")" "$SP"
check "PasswordAuthentication no before the Include" "before its PasswordAuthentication line" ssh_password_on "$(sp late "PasswordAuthentication no\n$INC\n" "$SP")" "$SP"
check "no Include of sshd_config.d" "before its PasswordAuthentication line" ssh_password_on "$(sp noinc "PasswordAuthentication no\n" "$SP")" "$SP"
check "neither an Include nor a PasswordAuthentication line" "before its PasswordAuthentication line" ssh_password_on "$(sp empty "Port 22\n" "$SP")" "$SP"
r="$(sp other "$INC\nPasswordAuthentication no\n" "$SP")"; printf 'PasswordAuthentication no\n' > "$r/etc/ssh/sshd_config.d/10-other.conf"
check "another drop-in naming PasswordAuthentication (read first)" "another sshd_config.d drop-in" ssh_password_on "$r" "$SP"

echo "== wait_online_ok: pi masked, pc unmasked with the --any drop-in byte for byte =="
# wo NAME MASK(y|n) DROPIN(text, '-' = none)
wo(){ local r s; r="$(root "wo-$1")"; s="$r/etc/systemd/system/systemd-networkd-wait-online.service"; mkdir -p "${s%/*}"
  [ "$2" = y ] && ln -s /dev/null "$s"
  [ "$3" = - ] || { mkdir -p "$s.d"; printf '%b' "$3" > "$s.d/lhpc-any.conf"; }; echo "$r"; }
W=/usr/lib/systemd/systemd-networkd-wait-online
check "pi + /dev/null link" pass wait_online_ok "$(wo pim y -)" pi "$SRC"
check "pi without the link" "is not masked" wait_online_ok "$(wo pin n -)" pi "$SRC"
check "pc + /dev/null link" "is masked on pc" wait_online_ok "$(wo pcm y "$(cat "$SRC")\n")" pc "$SRC"
check "pc unmasked, no drop-in" "differs from builder/pc/wait-online-any.conf" wait_online_ok "$(wo pcn n -)" pc "$SRC"
check "pc drop-in without --any" "differs from" wait_online_ok "$(wo pcw n "[Service]\nExecStart=\nExecStart=$W\n")" pc "$SRC"
check "pc drop-in --any, no ExecStart= reset" "differs from" wait_online_ok "$(wo pcr n "[Service]\nExecStart=$W --any\n")" pc "$SRC"
r="$(wo pcok n -)"; d="$r/etc/systemd/system/systemd-networkd-wait-online.service.d"; mkdir -p "$d"; cp "$SRC" "$d/lhpc-any.conf"
check "pc unmasked + drop-in = the real source" pass wait_online_ok "$r" pc "$SRC"
want="$(printf 'ExecStart=\nExecStart=%s --any' "$W")"
[ "$(grep '^ExecStart' "$SRC")" = "$want" ] \
  && ok "source: ExecStart lines are exactly the reset, then --any" || bad "builder/pc/wait-online-any.conf ExecStart lines: $(grep -c '^ExecStart' "$SRC") lines, want the reset then --any"

echo "== strip_device_secrets: config/secrets/ emptied (dir kept), secrets.toml gone =="
# sec NAME: a fixture runtime with build-written secrets (a dotfile and a subdir too) beside local.toml.
sec(){
  local r; r="$(root "$1")"; mkdir -p "$r/config/secrets/r1"; chmod 0700 "$r/config/secrets"
  echo k > "$r/config/secrets/web_session.key"; echo k > "$r/config/secrets/r1/id.key"
  echo k > "$r/config/secrets/.hidden"; echo 's=1' > "$r/config/secrets.toml"; echo 'callsign="N0CALL"' > "$r/config/local.toml"
  echo "$r"
}
r="$(sec sd-full)"
check "build-written secrets" pass strip_device_secrets "$r"
[ -d "$r/config/secrets" ] && [ "$(stat -c %a "$r/config/secrets")" = 700 ] && ok "config/secrets/ kept, mode kept" \
  || bad "config/secrets/ removed or its mode changed"
[ -z "$(ls -A "$r/config/secrets" 2>/dev/null)" ] && ok "config/secrets/ empty" || bad "left in config/secrets/: $(ls -A "$r/config/secrets")"
[ ! -e "$r/config/secrets.toml" ] && ok "secrets.toml gone" || bad "secrets.toml kept"
[ "$(cat "$r/config/local.toml")" = 'callsign="N0CALL"' ] && ok "local.toml unchanged" || bad "local.toml changed"
# a deletion that silently does nothing (mocked only in the child shell) must die, each path on its own
r="$(sec sd-nofind)"
check "config/secrets/ not emptied" "still present: $r/config/secrets/" bash -c 'find(){ :; }; . builder/lib.sh; strip_device_secrets "$1"' _ "$r"
r="$(sec sd-norm)"
check "secrets.toml not removed" "still present: $r/config/secrets.toml" bash -c 'rm(){ :; }; . builder/lib.sh; strip_device_secrets "$1"' _ "$r"
r="$(root sd-empty)"; mkdir -p "$r/config/secrets"
check "empty config/secrets/" pass strip_device_secrets "$r"
[ -d "$r/config/secrets" ] && ok "empty config/secrets/ kept" || bad "empty config/secrets/ removed"
r="$(root sd-none)"; mkdir -p "$r/config"
check "no config/secrets/" pass strip_device_secrets "$r"
[ "$(grep -c '^strip_device_secrets "\$RUNTIME"$' builder/seal.sh)" = 1 ] && ok "seal.sh calls strip_device_secrets once" \
  || bad "seal.sh must call strip_device_secrets \"\$RUNTIME\" exactly once"

echo "== strip_console_boot_state: the console's build-boot records gone, state/ at the baseline =="
# con NAME: a fixture runtime as the build boot leaves it: the console's records, socket, locks and staged conf
# beside what provisioning made (kept).
con(){
  local r s; r="$(root "$1")"; s="$r/state"
  mkdir -p "$s/run/nginx" "$s/locks" "$s/jobs" "$s/binary" "$s/reticulum" "$s/source-registry" "$s/source-txn" \
    "$s/stable-history-v2" "$r/config/nginx"
  chmod 0755 "$s/run"
  for f in maintenance selfupdate stackupdates webserver; do echo '{}' > "$s/$f.json"; done
  python3 -c 'import socket,sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$s/run/lhpc-web.sock"
  : > "$s/locks/controller-runtime"; : > "$s/locks/selfupdate.lock"; : > "$s/locks/start-log-cap.lock"
  : > "$s/locks/source.src-x.lock"; echo n > "$s/run/nginx/x"; echo a > "$s/auto-install.json"
  echo j > "$s/jobs/a.job"; echo staged > "$r/config/nginx/lhpc.conf.staged"
  echo u > "$r/config/nginx/_lhpc_updating.html"
  [ -S "$s/run/lhpc-web.sock" ] || { echo "FIXTURE BROKEN: no socket at $s/run/lhpc-web.sock" >&2; return 1; }
  echo "$r"
}
r="$(con cb-full)"
check "build-boot console records" pass strip_console_boot_state "$r"
left=""
for p in state/maintenance.json state/selfupdate.json state/stackupdates.json state/webserver.json \
  state/run/lhpc-web.sock state/locks/controller-runtime state/locks/selfupdate.lock state/locks/start-log-cap.lock \
  config/nginx/lhpc.conf.staged; do [ ! -e "$r/$p" ] || left="$left $p"; done
[ -z "$left" ] && ok "records, socket, console locks, staged conf gone" || bad "left:$left"
kept="$(cat "$r/state/run/nginx/x" "$r/state/auto-install.json" "$r/state/jobs/a.job" \
  "$r/config/nginx/_lhpc_updating.html" 2>&1 || true)"
[ "$kept" = "$(printf 'n\na\nj\nu')" ] && [ -f "$r/state/locks/source.src-x.lock" ] \
  && ok "provisioning state kept byte for byte" || bad "provisioning state changed: $kept"
[ "$(stat -c %a "$r/state/run")" = 700 ] && ok "state/run 0700" || bad "state/run mode $(stat -c %a "$r/state/run")"
# a deletion that silently does nothing (mocked only in the child shell) dies with the absent check's own text
r="$(con cb-norm)"
check "records not removed" "console build-boot state still present: state/maintenance.json" \
  bash -c 'rm(){ :; }; . builder/lib.sh; strip_console_boot_state "$1"' _ "$r"
r="$(con cb-extra)"; echo '{}' > "$r/state/newrecord.json"
check "new state/ entry" "state/ entry outside the baseline: newrecord.json" strip_console_boot_state "$r"
r="$(con cb-glued)"; : > "$r/state/binary jobs"
check "entry named like two baseline names" "state/ entry outside the baseline: binary jobs" strip_console_boot_state "$r"
r="$(con cb-nols)"; echo '{}' > "$r/state/newrecord.json"
check "state/ listing fails" "cannot list state/" \
  bash -c 'ls(){ return 2; }; . builder/lib.sh; strip_console_boot_state "$1"' _ "$r"
r="$(root cb-base)"; mkdir -p "$r/state/run" "$r/state/locks"; chmod 0700 "$r/state/run"
for e in binary jobs reticulum sideband source-registry source-txn stable-history-v2; do mkdir -p "$r/state/$e"; done
echo a > "$r/state/auto-install.json"
check "baseline-only state/" pass strip_console_boot_state "$r"
r="$(root cb-none)"; mkdir -p "$r/config"
check "no state/" pass strip_console_boot_state "$r"
[ "$(grep -c '^strip_console_boot_state "\$RUNTIME"$' builder/seal.sh)" = 1 ] \
  && ok "seal.sh calls strip_console_boot_state once" \
  || bad "seal.sh must call strip_console_boot_state \"\$RUNTIME\" exactly once"

echo "== seal.sh: which checks run per PLATFORM =="
grep -qx 'root_locked "$ROOT"' builder/seal.sh && ok "seal.sh calls root_locked for every variant" || bad "seal.sh does not call root_locked"
blk="$(awk '/^# \(d4\)/{p=1} p{print} p && /^wait_online_ok /{exit}' builder/seal.sh)"
[ -n "$blk" ] || bad "could not extract the (d4) block from seal.sh"
w=/y/pc/wait-online-any.conf
for c in "pi|wait_online_ok:pi:$w" "-|wait_online_ok:pi:$w" "pc|cloud_init_off root_by_uuid net_default_on ssh_password_on:/y/pc/sshd-password.conf wait_online_ok:pc:$w"; do
  p="${c%%|*}"; want="${c#*|}"
  got="$(env -i PATH="$PATH" P="$p" B="$blk" bash -c '
    [ "$P" = - ] || PLATFORM="$P"
    ROOT=/x _here=/y; out=""
    cloud_init_off(){ out="$out cloud_init_off"; }; root_by_uuid(){ out="$out root_by_uuid"; }
    net_default_on(){ out="$out net_default_on"; }; wait_online_ok(){ out="$out wait_online_ok:$2:$3"; }
    ssh_password_on(){ out="$out ssh_password_on:$2"; }
    eval "$B"; echo "${out# }"')"
  [ "$got" = "$want" ] && ok "PLATFORM='$p' -> $got" || bad "PLATFORM='$p': want '$want', got '$got'"
done

[ "$fails" = 0 ] && echo "seal-asserts: all ok" || { echo "seal-asserts: FAILED"; exit 1; }
