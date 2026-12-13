#!/usr/bin/env bash
# loraham-images — pc boot test: boot a sparse COPY of the final raw pc image under KVM + OVMF (UEFI), the way a
# user's PC boots it from a disk bigger than the image, and check what Gate A2 (nspawn) cannot see:
#   C1 SSH login as the operator with the password from lhpc-config.txt on the ESP (boot, network, sshd and
#      firstboot's ESP config) within the bound,
#   C2 firstboot finished under a real boot (.firstboot-done),
#   C3 the root file system grew past the raw image: the copy grows by 2 GiB with the backup GPT left behind,
#      so lhpc-growroot's growpart must move it and grow root under a real kernel.
# Then the box powers off. Serial console -> <log dir>/boottest-serial.log; a failed C1 or C2 adds boottest-ssh.err
# (the final SSH attempt's stderr, possibly empty) and, when they can be read, boottest-firstboot.log and
# boottest-journal.log there. Every log is best effort: a log step only warns and never stops, skips or fails a
# check (a check's SSH stderr goes to a variable, not to a file). The image itself is not touched.
# Usage: boot-test.sh <raw pc image> [<log dir>]      (root; qemu-system-x86_64, OVMF, sshpass; /dev/kvm)
set -o errexit -o nounset -o pipefail
_here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
_repo="$(cd "$_here/.." && pwd)"
# shellcheck source=../lib.sh
. "$_here/lib.sh"
require_root

IMG="${1:?usage: boot-test.sh <raw pc image> [<log dir>]}"; LOGS="${2:-$PWD}"
load_env "$_repo/config/onboarding-defaults.env"   # OPERATOR_USER
platform_load pc
BOUND=600                                           # seconds to SSH and to .firstboot-done (measured: 17 s)
PORT="${BOOTTEST_PORT:-2222}"
COPY="$IMG.boottest"; D="$(mktemp -d "${TMPDIR:-/tmp}/boottest.XXXXXX")"
mkdir -p "$LOGS" || warn "boot test: no logs dir $LOGS"
raw=$(stat -c%s "$IMG")
require_free "$(dirname "$IMG")" $(( raw + 2 * 1024*1024*1024 ))
# on every exit path: stop qemu and wait for it to exit (a next run reuses the port), detach, remove the copy
trap 'set +e; q="$(cat "$D/qemu.pid" 2>/dev/null)"; [ -n "$q" ] && kill "$q" 2>/dev/null && timeout 10 tail --pid="$q" -f /dev/null; cleanup_image; rm -rf "$D" "$COPY"' EXIT

group_begin "pc boot test (KVM, OVMF)"
cp --sparse=always "$IMG" "$COPY"
pw="bt-$(head -c 9 /dev/urandom | od -An -tx1 | tr -d ' \n')"
esp_config_write "$COPY" "HOSTNAME=lhpc-boottest
PASSWORD=$pw
"
truncate -s +2G "$COPY"  # no gpt_fix: boot test proves growpart
cp /usr/share/OVMF/OVMF_VARS_4M.fd "$D/vars.fd"
ser="file:$LOGS/boottest-serial.log"  # made 0644 first: qemu -daemonize creates files with umask 027
install -T -m 0644 /dev/null "$LOGS/boottest-serial.log" || { warn "boot test: the serial log cannot be kept"; ser=null; }
qemu-system-x86_64 -enable-kvm -machine q35 -cpu host -m 2048 -smp 2 \
  -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd \
  -drive if=pflash,format=raw,file="$D/vars.fd" -drive file="$COPY",format=raw,if=virtio \
  -netdev user,id=n0,hostfwd=tcp:127.0.0.1:"$PORT"-:22 -device virtio-net-pci,netdev=n0 \
  -serial "$ser" -display none -daemonize -pidfile "$D/qemu.pid" \
  || die "boot test: qemu did not start"
t0=$SECONDS
# each SSH call is stopped after 60 s (killed 5 s later), so every wait below reaches its bound even when a
# connection stalls
op(){ timeout -k 5 60 sshpass -p "$pw" ssh -n -p "$PORT" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
        -o ConnectTimeout=5 -o LogLevel=ERROR "$OPERATOR_USER@127.0.0.1" "$@"; }

# A failed C1 or C2 keeps what explains it in the logs dir: the final SSH attempt's stderr (boottest-ssh.err) and, read from
# the copy once QEMU has exited, the box's own first-boot log and journal. Best effort: each step only warns, the
# failure and the exit code stay the check's.
guest_logs(){ printf '%s' "$err" > "$LOGS/boottest-ssh.err" || warn "boot test: the last SSH error was not kept"
  ( trap cleanup_image EXIT
  q="$(cat "$D/qemu.pid")" || exit 1
  kill "$q" 2>/dev/null; timeout 10 tail --pid="$q" -f /dev/null || exit 1   # never mount a copy QEMU may still write
  attach_loop "$COPY"; MNT_ROOT="$D/root"; mkdir -p "$MNT_ROOT"
  mount -o ro "${LOOPDEV}p${ROOT_PART}" "$MNT_ROOT" || exit 1   # stopped, not shut down: ext4 replays its journal
  install -m 0644 "$MNT_ROOT/var/log/lhpc-firstboot.log" "$LOGS/boottest-firstboot.log" \
    || warn "boot test: no first-boot log read from the box"   # 0644: readable for the upload
  journalctl -D "$MNT_ROOT/var/log/journal" --no-pager > "$LOGS/boottest-journal.log" \
    || warn "boot test: the box's journal was not read"
  ) || warn "boot test: the box's disk was not read (QEMU did not exit, or attach/mount failed)"; }

until err="$(op true 2>&1 >/dev/null)"; do
  [ $(( SECONDS - t0 )) -lt "$BOUND" ] || { guest_logs
    die "boot test C1: no SSH login as $OPERATOR_USER with the lhpc-config.txt password within ${BOUND}s (logs: $LOGS/boottest-*)"; }
  sleep 5
done
log "C1 OK: SSH login with the config password after $(( SECONDS - t0 ))s"
until err="$(op test -e /var/lib/lhpc/.firstboot-done 2>&1 >/dev/null)"; do
  [ $(( SECONDS - t0 )) -lt "$BOUND" ] || { guest_logs
    die "boot test C2: /var/lib/lhpc/.firstboot-done missing after ${BOUND}s (logs: $LOGS/boottest-*)"; }
  sleep 5
done
log "C2 OK: firstboot finished"
size="$(op df -B1 --output=size / | tail -1 | tr -d ' ')"
[[ "$size" =~ ^[0-9]+$ ]] && [ "$size" -gt "$raw" ] \
  || die "boot test C3: root file system is '$size' bytes, not more than the raw image's $raw (growroot did not grow GPT + fs)"
log "C3 OK: root file system $size bytes > raw image $raw bytes"

op "echo '$pw' | sudo -S -p '' systemctl poweroff" 2>/dev/null || true
for _ in $(seq 60); do kill -0 "$(cat "$D/qemu.pid")" 2>/dev/null || break; sleep 2; done
! kill -0 "$(cat "$D/qemu.pid")" 2>/dev/null || die "boot test: the box did not power off within 2 min"
log "pc boot test OK"
group_end
