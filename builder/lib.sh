#!/usr/bin/env bash
# loraham-images — shared builder helpers. Sourced by the other builder/*.sh scripts.
# No side effects on source beyond defining functions and a couple of readonly markers.
# shellcheck shell=bash

set -o errexit -o nounset -o pipefail

# ---- logging ---------------------------------------------------------------
_ts() { date -u +'%Y-%m-%dT%H:%M:%SZ'; }
log()  { printf '[%s] %s\n' "$(_ts)" "$*" >&2; }
warn() { printf '[%s] WARN: %s\n' "$(_ts)" "$*" >&2; }
die()  { printf '[%s] FATAL: %s\n' "$(_ts)" "$*" >&2; exit 1; }
group_begin() { printf '::group::%s\n' "$*" >&2 2>/dev/null || true; log "$*"; }
group_end()   { printf '::endgroup::\n' >&2 2>/dev/null || true; }

require_root() { [ "$(id -u)" -eq 0 ] || die "must run as root"; }

# e2fsck, fail-closed. Exit 0=clean, 1=errors corrected, 2=corrected (reboot advised) -> OK.
# >=4 means uncorrected/operational error: attempt one non-interactive full repair, else die.
fsck_checked() {
  local dev="$1" rc=0
  e2fsck -pf "$dev" || rc=$?
  case "$rc" in
    0|1|2) return 0 ;;
    *) rc=0; e2fsck -y "$dev" || rc=$?
       case "$rc" in 0|1|2) return 0 ;; *) die "e2fsck could not correct $dev (exit $rc)" ;; esac ;;
  esac
}

# ---- disk budget -----------------------------------------------------------
# Print free bytes on the filesystem holding $1 (default: cwd).
free_bytes() { df -PB1 "${1:-.}" | awk 'NR==2{print $4}'; }
disk_report() {
  local where="${1:-.}"
  log "disk @ ${where}: $(df -h "$where" | awk 'NR==2{print $4" free / "$2" total ("$5" used)"}')"
}
# Fail early if free space on $1 is below $2 bytes.
require_free() {
  local where="$1" need="$2" have
  have="$(free_bytes "$where")"
  log "disk-budget @ ${where}: need $(numfmt --to=iec "$need" 2>/dev/null || echo "$need"), have $(numfmt --to=iec "$have" 2>/dev/null || echo "$have")"
  [ "$have" -ge "$need" ] || die "insufficient disk on ${where}: need ${need}, have ${have}"
}

# ---- safe env loading (trusted in-repo KEY=VALUE files) --------------------
# Loads KEY=VALUE lines into the current shell as exported vars WITHOUT sourcing
# (no command substitution / expansion executes). Rejects malformed lines.
load_env() {
  local file="$1" line key val
  [ -f "$file" ] || die "env file not found: $file"
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"
    case "$line" in ''|'#'*) continue ;; esac
    case "$line" in *'='*) : ;; *) die "malformed env line in $file: $line" ;; esac
    key="${line%%=*}"; val="${line#*=}"
    case "$key" in
      [A-Z_][A-Z0-9_]*) : ;;
      *) die "invalid env key in $file: $key" ;;
    esac
    case "$val" in *" #"*) val="${val%% #*}" ;; esac   # strip inline comment (space + #)
    val="${val%"${val##*[![:space:]]}"}"               # rtrim
    printf -v "$key" '%s' "$val"
    export "${key?}"
  done < "$file"
}

# ---- loop device + mount lifecycle (trap-based cleanup) --------------------
# Callers set LOOPDEV / MNT_ROOT / MNT_BOOT; cleanup_image() tears everything down
# on every exit path. Register it with:  trap cleanup_image EXIT INT TERM
LOOPDEV=""; MNT_ROOT=""; MNT_BOOT=""
cleanup_image() {
  local rc=$?
  set +e
  [ -n "$MNT_BOOT" ] && mountpoint -q "$MNT_BOOT" && umount -R "$MNT_BOOT" 2>/dev/null
  [ -n "$MNT_ROOT" ] && mountpoint -q "$MNT_ROOT" && umount -R "$MNT_ROOT" 2>/dev/null
  [ -n "$LOOPDEV" ] && losetup "$LOOPDEV" >/dev/null 2>&1 && losetup -d "$LOOPDEV" 2>/dev/null
  return $rc
}

# Attach a raw image with partition scanning; sets LOOPDEV and waits for partitions.
attach_loop() {
  local img="$1"
  LOOPDEV="$(losetup --find --show --partscan "$img")" || die "losetup failed for $img"
  udevadm settle 2>/dev/null || sleep 1
  [ -b "${LOOPDEV}p${ROOT_PART}" ] || die "partition ${LOOPDEV}p${ROOT_PART} did not appear"
  log "attached $img -> $LOOPDEV (p${BOOT_PART}=${LOOPDEV}p${BOOT_PART} p${ROOT_PART}=${LOOPDEV}p${ROOT_PART})"
}

# Mount the root partition at <root> and the boot partition at <root>$BOOT_DIR (kept for maintainer scripts).
mount_image() {
  local root="$1"
  MNT_ROOT="$root"
  mkdir -p "$root"
  mount "${LOOPDEV}p${ROOT_PART}" "$root" || die "mount p${ROOT_PART} failed"
  MNT_BOOT="$root$BOOT_DIR"
  mkdir -p "$MNT_BOOT"
  mount "${LOOPDEV}p${BOOT_PART}" "$MNT_BOOT" || die "mount p${BOOT_PART} (boot) failed"
  log "mounted p${ROOT_PART} -> $root , p${BOOT_PART} -> $MNT_BOOT"
}

# Detach explicitly (in addition to the EXIT trap) so a phase can re-attach cleanly.
# STRICT phase-boundary detach. Every call site is followed by something destructive on the
# SAME backing file — shrink.sh runs sfdisk over the partition table and then truncates the
# raw image; gate-a2 fsck/resize2fs's it. The old version ran under `set +e`, ignored a failed
# umount or `losetup -d`, and cleared the tracking variables anyway, so a busy unmount let the
# build re-attach a SECOND loop device and rewrite a filesystem that was still mounted through
# the first. Corruption there is timing-dependent and would surface as a bad published image,
# not as a build failure. So: sync, unmount child before parent, verify neither path is still a
# mountpoint, verify the loop device is really gone, and only then clear state.
# The EXIT trap keeps using cleanup_image(), which stays best-effort on purpose.
detach_image() {
  sync
  if [ -n "$MNT_BOOT" ] && mountpoint -q "$MNT_BOOT"; then
    umount -R "$MNT_BOOT" || die "detach: umount failed for boot mount $MNT_BOOT"
  fi
  if [ -n "$MNT_ROOT" ] && mountpoint -q "$MNT_ROOT"; then
    umount -R "$MNT_ROOT" || die "detach: umount failed for root mount $MNT_ROOT"
  fi
  [ -n "$MNT_BOOT" ] && mountpoint -q "$MNT_BOOT" && die "detach: $MNT_BOOT still a mountpoint after umount"
  [ -n "$MNT_ROOT" ] && mountpoint -q "$MNT_ROOT" && die "detach: $MNT_ROOT still a mountpoint after umount"
  if [ -n "$LOOPDEV" ]; then
    losetup -d "$LOOPDEV" || die "detach: losetup -d failed for $LOOPDEV"
    # `losetup -d` only REQUESTS the detach: the kernel frees the device once the last
    # reference drops, and udev re-probes a loop device after every sfdisk/resize2fs, so the
    # node routinely lingers for a moment. Asserting instantly turned that ordinary delay into
    # a failed build (v0.1.6 lite, gate-a2, ~1s after a resize2fs). Wait for the detach to
    # finish; one still attached after the wait is the genuinely-busy case this check is for.
    for _ in $(seq 1 50); do
      losetup "$LOOPDEV" >/dev/null 2>&1 || break
      sleep 0.2
    done
    losetup "$LOOPDEV" >/dev/null 2>&1 \
      && die "detach: $LOOPDEV still attached 10s after losetup -d"
  fi
  MNT_BOOT=""; MNT_ROOT=""; LOOPDEV=""
}

# ---- platform (pi | pc) ----------------------------------------------------
# PLATFORM comes from config/<variant>.env; absent or empty = pi. This case is the only place the
# per-platform values live: architecture, partition numbers, boot mount, the boot file the base must
# carry under it, the hard size cap in bytes (pi: 2 GiB, GitHub's release-asset limit; pc: 1.9 GB =
# 1900000000, GB = 10^9 bytes) and the partition table (mbr | gpt: gpt_fix, shrink.sh's tail).
# Every script that touches partitions, arch or size calls it after the variant env is loaded.
platform_load() {
  local p="${1:-${PLATFORM:-pi}}"
  # shellcheck disable=SC2034  # BOOT_FILE is read by resolve-base.sh (verify_mounted)
  case "$p" in
    pi) ARCH=arm64 UNAME_M=aarch64 ROOT_PART=2 BOOT_PART=1 BOOT_DIR=/boot/firmware BOOT_FILE=cmdline.txt CAP=2147483648 PTABLE=mbr ;;
    pc) ARCH=amd64 UNAME_M=x86_64 ROOT_PART=1 BOOT_PART=15 BOOT_DIR=/boot/efi BOOT_FILE=EFI/debian/grubx64.efi CAP=1900000000 PTABLE=gpt ;;
    *) die "unknown PLATFORM '$p' (expected pi or pc)" ;;
  esac
}

# Hard size gate (fail-closed): the compressed asset ($1 bytes) must not exceed the platform's CAP.
size_gate() {
  local sz="$1"
  [ "$sz" -le "$CAP" ] \
    || die "final ${VARIANT:-image} asset $sz bytes EXCEEDS the cap of $CAP bytes — reduce transient data / improve build"
}

# base_fetch IMG: the platform's base as a raw disk image at IMG, verified before use. Sets BASE_URL and
# BASE_SHA256 (image.env + the provenance manifest record them). pi: the newest image of BASE_STREAM
# (resolve-base.sh) + its official sha256, then xz -dc. pc: the pinned BASE_URL + BASE_SHA512 of the variant's
# env (Debian publishes SHA512SUMS), then qemu-img convert to raw; BASE_SHA256 = the sha256 of that verified file.
base_fetch() {
  local img="$1" dl
  case "${PLATFORM:-pi}" in
    pi)
      : "${BASE_STREAM:?}"
      read -r BASE_URL BASE_SHA256 < <("${BASH_SOURCE[0]%/*}/resolve-base.sh" "$BASE_STREAM")
      [ "${#BASE_SHA256}" -eq 64 ] || die "base sha256 looks like a placeholder: $BASE_SHA256"
      log "resolved base: $BASE_URL"
      dl="$img.xz"
      curl -fL --retry 3 --retry-delay 5 -o "$dl" "$BASE_URL"
      echo "$BASE_SHA256  $dl" | sha256sum -c - || die "base sha256 verification failed"
      xz -dc "$dl" > "$img" ;;
    pc)
      : "${BASE_URL:?}"
      [[ "${BASE_SHA512:-}" =~ ^[0-9a-f]{128}$ ]] || die "BASE_SHA512 is not 128 hex digits: '${BASE_SHA512:-}'"
      log "pinned base: $BASE_URL"
      dl="$img.qcow2"
      curl -fL --retry 3 --retry-delay 5 -o "$dl" "$BASE_URL"
      echo "$BASE_SHA512  $dl" | sha512sum -c - || die "base sha512 verification failed"
      BASE_SHA256="$(sha256sum "$dl" | cut -d' ' -f1)"
      qemu-img convert -O raw "$dl" "$img" ;;
    *) die "unknown PLATFORM '${PLATFORM:-}'" ;;
  esac
  rm -f "$dl"
  log "base verified (sha256 $BASE_SHA256) -> $img"
}

# gpt_fix IMG: after a truncate grow or shrink, move a GPT's backup header to the file's new end (sgdisk -e
# keeps every partition and its PARTUUID). An MBR (pi) has no backup header: a no-op.
gpt_fix() {
  [ "$PTABLE" = gpt ] || return 0
  sgdisk -e "$1" >/dev/null || die "sgdisk -e failed on $1"
}

# ---- seal checks (called by seal.sh on the mounted ROOT; tests/seal-asserts.sh drives them on fixtures) ----
# root_locked ROOT (every platform): an EMPTY root password field is locked to "!" (what `passwd -l`
# writes; awk + cat keep /etc/shadow's mode and owner, no chroot); then root's field must start with ! or *.
root_locked() {
  local sh="$1/etc/shadow" f
  f="$(awk -F: '$1=="root"{print $2}' "$sh")"
  if [ -z "$f" ]; then
    awk -F: -v OFS=: '$1=="root" && $2==""{$2="!"} {print}' "$sh" > "$sh.lhpc-new" \
      && cat "$sh.lhpc-new" > "$sh" && rm -f "$sh.lhpc-new" || die "seal failed: could not lock root in /etc/shadow"
    f="$(awk -F: '$1=="root"{print $2}' "$sh")"
  fi
  case "$f" in
    '!'*|'*'*) log "assert OK: root has no password login (shadow field starts with ${f:0:1})" ;;
    *) die "seal failed: root's /etc/shadow field must start with ! or * (no password login)" ;;
  esac
}

# strip_device_secrets RUNTIME (every platform): every file under config/secrets/ and config/secrets.toml is
# per device and created on demand (web console session key, MeshCom xr_pw, MeshCore identities, ...); one
# written during the build would ship on every card. The directory stays as the installer made it (owner,
# mode); the check uses ls, not find, so a deletion that silently does nothing cannot also blind it.
strip_device_secrets() {
  local d="$1/config/secrets" t="$1/config/secrets.toml"
  rm -f "$t"
  [ -d "$d" ] && find "$d" -mindepth 1 -delete
  [ ! -e "$t" ] || die "seal failed: device secrets still present: $t"
  [ ! -d "$d" ] || [ -z "$(ls -A "$d")" ] || die "seal failed: device secrets still present: $d/ not empty"
  log "assert OK: device secrets absent (config/secrets/ empty, no config/secrets.toml)"
}

# strip_console_boot_state RUNTIME (every platform): since LHPC 983d4c77 the console starts in the build boot and
# leaves its own records there: update checks, maintenance tasks, webserver evidence, its socket and locks, and a
# staged nginx conf that names the stripped certs. Each is per device and written again at first boot, so state/
# ships at the v0.14.6 baseline with run/ 0700 (desktop adds sideband/, the Sideband stack's state root that
# its install makes). The top level of state/ is checked against that set, name for
# name, from a listing that must succeed: an unexpected top-level record fails the build instead of shipping. locks/ is checked by name only (its source and job lock
# names follow the manifest). The absent check is its own, so a deletion that does nothing dies with its own text.
strip_console_boot_state() {
  local r="$1" p e names
  local strip="state/maintenance.json state/selfupdate.json state/stackupdates.json state/webserver.json
    state/run/lhpc-web.sock state/locks/controller-runtime state/locks/selfupdate.lock
    state/locks/start-log-cap.lock config/nginx/lhpc.conf.staged"
  for p in $strip; do rm -f "$r/$p"; done
  [ ! -d "$r/state/run" ] || chmod 0700 "$r/state/run"
  for p in $strip; do
    [ ! -e "$r/$p" ] || die "seal failed: console build-boot state still present: $p"
  done
  [ ! -d "$r/state/run" ] || [ "$(stat -c %a "$r/state/run")" = 700 ] || die "seal failed: state/run is not 0700"
  if [ -d "$r/state" ]; then
    names="$(ls -A "$r/state")" || die "seal failed: cannot list state/"
    while IFS= read -r e; do
      case "$e" in
        ''|auto-install.json|binary|jobs|locks|reticulum|run|sideband|source-registry|source-txn|stable-history-v2) ;;
        *) die "seal failed: state/ entry outside the baseline: $e" ;;
      esac
    done <<< "$names"
  fi
  log "assert OK: no console build-boot state (state/ at the baseline set, run/ 0700, no staged nginx conf)"
}

# cloud_init_off ROOT (pc): build.sh's stage writes /etc/cloud/cloud-init.disabled; no instance of the
# build boot ships.
cloud_init_off() {
  [ -e "$1/etc/cloud/cloud-init.disabled" ] || die "seal failed: /etc/cloud/cloud-init.disabled missing"
  local d
  for d in "$1/var/lib/cloud/instance" "$1/var/lib/cloud/instances"; do
    [ ! -e "$d" ] && [ ! -L "$d" ] || die "seal failed: cloud-init state present at ${d#"$1"}"
  done
  log "assert OK: cloud-init disabled, no cloud-init instance state"
}

# root_by_uuid ROOT (pc): the root file system is named by UUID= or PARTUUID= (bus independent) in every
# `linux` line of /boot/grub/grub.cfg (at least one line, every root= token) and in the fstab / line.
root_by_uuid() {
  awk '$1=="linux"{n++; r=0; for(i=2;i<=NF;i++) if($i ~ /^root=/){r++; if($i !~ /^root=(UUID|PARTUUID)=./) bad++}
       if(!r) bad++} END{exit !(n>0 && !bad)}' "$1/boot/grub/grub.cfg" \
    || die "seal failed: every linux line of /boot/grub/grub.cfg must name root=UUID= or root=PARTUUID="
  awk '$1 !~ /^#/ && $2=="/"{n++; if($1 !~ /^(UUID|PARTUUID)=./) bad++} END{exit !(n>0 && !bad)}' "$1/etc/fstab" \
    || die "seal failed: the / line of /etc/fstab must name UUID= or PARTUUID="
  log "assert OK: root named by UUID/PARTUUID in grub.cfg and fstab"
}

# net_default_on ROOT (pc): the DHCP default build.sh's stage installs (netplan requires mode 0600).
net_default_on() {
  local f="$1/etc/netplan/90-lhpc-default.yaml"
  [ -f "$f" ] || die "seal failed: /etc/netplan/90-lhpc-default.yaml missing"
  [ "$(stat -c %a "$f")" = 600 ] || die "seal failed: /etc/netplan/90-lhpc-default.yaml must be mode 0600"
  grep -q 'dhcp4: true' "$f" || die "seal failed: /etc/netplan/90-lhpc-default.yaml names no 'dhcp4: true'"
  log "assert OK: netplan DHCP default present"
}

# esp_config_write IMG TEXT: write TEXT as lhpc-config.txt onto IMG's boot partition (the ESP on pc, the FAT
# boot partition on the Pi), the way a user does before the first boot; firstboot reads it from there.
# The mount is MNT_BOOT, so cleanup_image() unmounts it on a failure in between.
esp_config_write() {
  local m; m="$(mktemp -d "${TMPDIR:-/tmp}/esp.XXXXXX")"
  attach_loop "$1"
  MNT_BOOT="$m"
  mount "${LOOPDEV}p${BOOT_PART}" "$m" || die "mount p${BOOT_PART} (boot) of $1 failed"
  printf '%s' "$2" > "$m/lhpc-config.txt"
  detach_image
  rmdir "$m"
}

# ssh_password_on ROOT SRC (pc): password login over SSH as on the Pi images. The drop-in equals SRC byte
# for byte, sshd_config includes sshd_config.d/*.conf before its own PasswordAuthentication line (sshd keeps
# the first value), and no other drop-in names PasswordAuthentication.
ssh_password_on() {
  local d="$1/etc/ssh/sshd_config.d" c="$1/etc/ssh/sshd_config" inc pa
  cmp -s "$2" "$d/50-lhpc-password.conf" || die "seal failed: /etc/ssh/sshd_config.d/50-lhpc-password.conf differs from builder/pc/sshd-password.conf"
  # no matching line = empty (grep's no-match status must not end the build under errexit + pipefail)
  inc="$(grep -n -m1 -E '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/\*\.conf' "$c" | cut -d: -f1 || true)"
  pa="$(grep -n -m1 -iE '^[[:space:]]*PasswordAuthentication[[:space:]]' "$c" | cut -d: -f1 || true)"
  [ -n "$inc" ] && { [ -z "$pa" ] || [ "$inc" -lt "$pa" ]; } \
    || die "seal failed: /etc/ssh/sshd_config does not include sshd_config.d/*.conf before its PasswordAuthentication line"
  ! grep -l -iE '^[[:space:]]*PasswordAuthentication[[:space:]]' "$d"/*.conf | grep -v '/50-lhpc-password\.conf$' | grep -q . \
    || die "seal failed: another sshd_config.d drop-in names PasswordAuthentication"
  log "assert OK: SSH password login on (sshd_config.d/50-lhpc-password.conf)"
}

# wait_online_ok ROOT PLATFORM SRC (every platform): pi masks systemd-networkd-wait-online (networkd is
# unused under NetworkManager); pc keeps it (networkd is the network stack) with the --any drop-in
# equal to SRC byte for byte (the empty ExecStart= reset matters: the unit is Type=oneshot).
wait_online_ok() {
  local u="$1/etc/systemd/system/systemd-networkd-wait-online.service"
  local d="$u.d/lhpc-any.conf" l p="${2:-${PLATFORM:-pi}}"
  l="$(readlink "$u" 2>/dev/null || true)"
  case "$p" in
    pi) [ "$l" = /dev/null ] || die "seal failed: systemd-networkd-wait-online.service is not masked" ;;
    pc) [ "$l" != /dev/null ] || die "seal failed: systemd-networkd-wait-online.service is masked on pc"
        cmp -s "$3" "$d" || die "seal failed: ${d#"$1"} differs from builder/pc/wait-online-any.conf" ;;
    *) die "unknown PLATFORM '$p'" ;;
  esac
  log "assert OK: systemd-networkd-wait-online as the $p platform needs it"
}

# image_env_write ROOT: the baked config firstboot and ci-assert read (/etc/lhpc/image.env). The Pi text
# is today's, byte for byte (tests/platform.sh renders it against tests/golden/); a pc image adds its
# boot mount (firstboot reads lhpc-config.txt there) and PLATFORM (step_regdomain's pc branch).
image_env_write() {
  local f="$1/etc/lhpc/image.env"
  cat > "$f" <<EOF
VARIANT=$VARIANT
BOOTSTRAP_GUI=${BOOTSTRAP_GUI:-}
WIFI_MODE=${WIFI_MODE:-ap}
EXPOSE_SCOPE=${EXPOSE_SCOPE:-none}
PROXY_MODE=${PROXY_MODE:-none}
SSH_ENABLE=${SSH_ENABLE:-off}
OPERATOR_USER=$OPERATOR_USER
OPERATOR_PASSWORD=$OPERATOR_PASSWORD
LHPC_RESOLVED_SHA=$LHPC_SHA
EXPECTED_LHPC_SHA=${EXPECTED_LHPC_SHA:-}
WORKFLOW_RUN_ID=${WORKFLOW_RUN_ID:-}
IMAGE_BUILD_COMMIT=${IMAGE_BUILD_COMMIT:-}
BASE_URL=$BASE_URL
BASE_SHA256=$BASE_SHA256
CONSOLE_PORT=${CONSOLE_PORT:-8443}
EOF
  if [ "${PLATFORM:-pi}" = pc ]; then
    printf 'BOOT_DIR=%s\nPLATFORM=pc\n' "$BOOT_DIR" >> "$f"
  fi
}

# pc_binaries_held LOG: a pc image carries no binaries of its own; provision installs the daemon and
# MeshCom from lhpc-binaries' prebuilt x86 artifacts. LOG is provision's `lhpc status --versions`
# report. Each component's line is found by its id as the first word and must carry the binary
# channel's fields by name (` built_from=<sha12>` and ` pin=`), never by column: the state word
# before them is a padded field of one or two words. The Pi is not checked here (no change there).
pc_binaries_held() {
  local log="$1" id line
  [ "${PLATFORM:-pi}" = pc ] || return 0
  [ -s "$log" ] || die "pc: component report $log is missing or empty"
  for id in loraham-daemon meshcom-qemu; do
    line="$({ awk -v id="$id" '$1 == id' "$log" || true; } | head -1)"
    [ -n "$line" ] || die "pc: $id is missing from $log"
    [[ "$line " =~ \ built_from=[0-9a-f]{12}\  && "$line " =~ \ pin=[^\ ]+\  ]] \
      || die "pc: $id is not installed from a prebuilt binary: $line"
  done
  log "pc: daemon + MeshCom installed from prebuilt binaries"
}

# ---- arch assertions (§corr-net) ------------------------------------------
assert_host_arch() {
  local a; a="$(uname -m)"
  [ "$a" = "$UNAME_M" ] || die "host arch is $a, expected $UNAME_M (native $ARCH runner required)"
  log "host arch $UNAME_M OK"
}
# Assert the mounted guest root is the platform's arch (dpkg architecture).
assert_guest_arch() {
  local root="$1" arch
  arch="$(chroot "$root" dpkg --print-architecture 2>/dev/null || true)"
  [ "$arch" = "$ARCH" ] || die "guest dpkg arch is '$arch', expected $ARCH"
  log "guest arch $ARCH OK"
}
