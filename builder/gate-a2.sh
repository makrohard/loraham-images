#!/usr/bin/env bash
# loraham-images — Gate A2 + cold-reboot gate.
# Boots a THROWAWAY copy of the sealed image under systemd-nspawn --private-network,
# runs first boot in CI mode against genuine (namespaced) addresses, asserts the out-of-box
# journey, then reboots the completed image and asserts steady state. Never mutates the
# runner's host network namespace; the sealed published image is untouched.
#
# Usage: gate-a2.sh <sealed_raw_image> <variant>
# shellcheck shell=bash
set -o errexit -o nounset -o pipefail
_here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_repo="$(cd "$_here/.." && pwd)"
# shellcheck source=lib.sh
. "$_here/lib.sh"
require_root

SEALED="${1:?sealed image}"; VARIANT="${2:?variant}"
platform_load          # ROOT_PART / BOOT_PART / BOOT_DIR from the variant's PLATFORM (absent = pi)
WORK="${WORK:-$_repo/work}"; OUT="${OUT:-$_repo/out}"
mkdir -p "$WORK" "$OUT/logs-$VARIANT"
COPY="$WORK/$VARIANT.gatea2.img"
ROOT="$WORK/mnt-a2"; mkdir -p "$ROOT"

# snapshot host netns to prove it is unchanged afterward
host_net_fp(){ ip -o addr show 2>/dev/null | awk '{print $2,$4}'; ip -o route show 2>/dev/null; }
HOST_BEFORE="$(host_net_fp)"

mount_copy(){ attach_loop "$COPY"; mount_image "$ROOT"; }
group_begin "Gate A2: prepare throwaway copy + inject CI-only harness"
# Peak disk lands HERE, not at the one require_free before decompression: --reflink=auto gets
# no reflink on ext4, so this is a full second copy, and the throwaway is then grown by 2G.
# Report the budget early instead of failing as a late ENOSPC mid-boot.
sealed_bytes=$(stat -c%s "$SEALED")
require_free "$(dirname "$COPY")" $(( sealed_bytes + 2 * 1024*1024*1024 ))
cp --reflink=auto "$SEALED" "$COPY"
# Teardown on the way out uses lib.sh's best-effort cleanup_image (it must not mask the real
# failure); phase boundaries use the STRICT detach_image.
trap 'set +e; cleanup_image; rm -f "$COPY"' EXIT

# Simulate the Pi's first-boot root expansion. On real hardware lhpc-growroot.service does this
# (growpart + resize2fs on a real block device); nspawn has no block device, so lhpc-growroot
# CI-skips (Gate B) and we grow the throwaway copy here instead, giving firstboot realistic room
# for device PKI and the rest of first boot.
log "growing throwaway copy (+2G) to simulate first-boot root expansion"
truncate -s +2G "$COPY"
gpt_fix "$COPY"        # pc: the backup GPT moves to the new end, or parted cannot grow p$ROOT_PART
attach_loop "$COPY"; parted -s "$COPY" resizepart "$ROOT_PART" 100%; detach_image
attach_loop "$COPY"; fsck_checked "${LOOPDEV}p${ROOT_PART}"; resize2fs "${LOOPDEV}p${ROOT_PART}"; detach_image

mount_copy

# CI-only: no real upstream in the private netns — don't let network-online wait-online hang the boot.
for wu in NetworkManager-wait-online.service systemd-networkd-wait-online.service; do
  ln -sf /dev/null "$ROOT/etc/systemd/system/$wu"
done

# CI substitute: nspawn cannot apply capability-bounding-set drops for NON-ROOT user services,
# so the hardened lhpc-web/lhpc-nginx units fail with 218/CAPABILITIES here (they start fine on
# real hardware). Relax ONLY those container-incompatible directives in the THROWAWAY copy — the
# released image keeps full hardening; real-boot hardening is verified on hardware (Gate B).
OP="$(sed -n 's/^OPERATOR_USER=//p' "$ROOT/etc/lhpc/image.env" | head -1)"; OP="${OP:-lhpc}"
for u in lhpc-web lhpc-nginx; do
  d="$ROOT/home/$OP/.config/systemd/user/$u.service.d"
  mkdir -p "$d"
  printf '[Service]\nProtectKernelModules=no\nProtectKernelTunables=no\nProtectControlGroups=no\n' \
    > "$d/10-ci-caps.conf"
done
chown -R --reference="$ROOT/home/$OP" "$ROOT/home/$OP/.config" 2>/dev/null || true

# CI env marker + firstboot drop-in to load it
printf 'LHPC_FIRSTBOOT_CI=1\n' > "$ROOT/etc/lhpc/ci.env"
mkdir -p "$ROOT/etc/systemd/system/lhpc-firstboot.service.d"
printf '[Service]\nEnvironmentFile=/etc/lhpc/ci.env\n' \
  > "$ROOT/etc/systemd/system/lhpc-firstboot.service.d/10-ci.conf"

# namespaced AP address + simulated upstream (created each boot, before firstboot)
cat > "$ROOT/usr/local/sbin/lhpc-ci-netsetup" <<'EOF'
#!/bin/sh
ip link add dummy-ap type dummy 2>/dev/null || true
ip addr add 10.42.0.1/24 dev dummy-ap 2>/dev/null || true
ip link set dummy-ap up 2>/dev/null || true
ip link add sim-up type dummy 2>/dev/null || true
ip addr add 192.168.50.10/24 dev sim-up 2>/dev/null || true
ip link set sim-up up 2>/dev/null || true
# The route makes 192.168.50.10 the LAN address LHPC finds, as with a network cable in: the first boot must finish then.
ip route add default via 192.168.50.1 dev sim-up 2>/dev/null || true
ip link set lo up 2>/dev/null || true
exit 0
EOF
chmod 0755 "$ROOT/usr/local/sbin/lhpc-ci-netsetup"
cat > "$ROOT/etc/systemd/system/lhpc-ci-netsetup.service" <<'EOF'
[Unit]
Description=CI-only namespaced AP/upstream addresses (Gate A2)
DefaultDependencies=no
Before=NetworkManager.service lhpc-firstboot.service network-pre.target sysinit.target
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/lhpc-ci-netsetup
[Install]
WantedBy=sysinit.target
EOF
mkdir -p "$ROOT/etc/systemd/system/sysinit.target.wants"
ln -sf ../lhpc-ci-netsetup.service "$ROOT/etc/systemd/system/sysinit.target.wants/lhpc-ci-netsetup.service"

# assertion program (mode from /etc/lhpc-gate-mode: firstboot | cold)
install -m0755 "$_here/ci-assert.sh" "$ROOT/usr/local/sbin/lhpc-ci-assert"
cat > "$ROOT/etc/systemd/system/lhpc-ci-assert.service" <<'EOF'
[Unit]
Description=CI-only Gate A2 assertions
After=lhpc-firstboot.service
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/lhpc-ci-assert
ExecStopPost=/bin/systemctl --no-block poweroff
TimeoutStartSec=900
StandardOutput=journal+console
[Install]
WantedBy=multi-user.target
EOF
ln -sf ../lhpc-ci-assert.service "$ROOT/etc/systemd/system/multi-user.target.wants/lhpc-ci-assert.service"

detach_image      # strict: the copy is booted next
group_end

boot_and_read(){ # $1 mode
  local mode="$1" res
  # Boot with --directory on the mounted copy (nspawn --image needs a GPT discoverable-partition
  # image; raspios is MBR). Keep it mounted so we read the result and logs directly afterwards.
  mount_copy
  printf '%s\n' "$mode" > "$ROOT/etc/lhpc-gate-mode"
  # ci-assert.sh appends to its log: clear it so assert-$mode.log holds only this boot's run
  rm -f "$ROOT/var/lib/lhpc/gate-a2.result" "$ROOT/var/log/lhpc-ci-assert.log"
  group_begin "Gate A2: boot ($mode) under --private-network"
  set +e
  # --capability=all: same reason as the provisioning boot in build.sh — the guest runs a full
  # systemd and a non-root user manager that needs bounding-set capabilities it cannot obtain
  # here (218/CAPABILITIES). Trusted input, throwaway container, and this boot is additionally
  # confined to a private network namespace.
  SYSTEMD_NSPAWN_LOCK=0 timeout 1500 systemd-nspawn --directory="$ROOT" --boot --private-network \
      --capability=all --register=no --machine="lhpcgate$mode" --resolv-conf=off --timezone=off </dev/null
  set -e
  group_end
  res="$(cat "$ROOT/var/lib/lhpc/gate-a2.result" 2>/dev/null || echo MISSING)"
  cp -a "$ROOT/var/log/lhpc-firstboot.log" "$OUT/logs-$VARIANT/firstboot-$mode.log" 2>/dev/null || true
  cp -a "$ROOT/var/log/lhpc-ci-assert.log" "$OUT/logs-$VARIANT/assert-$mode.log" 2>/dev/null || true
  detach_image      # strict: another boot of the same copy follows
  log "gate ($mode) result: $res"
  [ "$res" = "PASS" ] || die "Gate A2 ($mode) failed: $res"
  expect_ok "$mode" "$OUT/logs-$VARIANT/assert-$mode.log"
}

# A PASS alone does not show that the variant-gated checks of ci-assert.sh ran: every ok line that
# gate-a2-expect.txt lists for this variant and boot must be in the assert log, as a whole line.
expect_ok(){ # $1 boot (firstboot|cold) ; $2 assert log
  local boot="$1" alog="$2" want_v want_boot want_text missing=0
  [ -r "$alog" ] || die "Gate A2 ($boot): no assert log at $alog"
  while read -r want_v want_boot want_text; do
    case "$want_v" in ''|'#'*) continue ;; esac
    [ "$want_v" = "$VARIANT" ] || continue
    [ "$want_boot" = both ] || [ "$want_boot" = "$boot" ] || continue
    grep -qxF "  ok: $want_text" "$alog" || { log "Gate A2 ($boot): missing ok line: $want_text"; missing=1; }
  done < "$_here/gate-a2-expect.txt"
  [ "$missing" = 0 ] || die "Gate A2 ($boot): the assert log lacks expected ok lines (above)"
  log "Gate A2 ($boot): every expected ok line is in the assert log"
}

boot_and_read firstboot
boot_and_read cold

HOST_AFTER="$(host_net_fp)"
[ "$HOST_BEFORE" = "$HOST_AFTER" ] || die "runner host network namespace changed after Gate A2"
log "host netns unchanged after Gate A2"
log "GATE A2 + COLD-REBOOT: PASS"
