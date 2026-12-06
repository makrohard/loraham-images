#!/usr/bin/env bash
# loraham-images — host-side build orchestrator (root, native runner of the image's arch).
# grow -> stage -> provision (nspawn --boot) -> verify marker -> disarm -> seal ->
# shrink -> Gate A2 (throwaway copy) -> compress -> size report.
#
# Usage: build.sh <variant>            (variant = lite | desktop | pc-headless)
# Env:   WORK=<dir> (default ./work), OUT=<dir> (default ./out), WORKFLOW_RUN_ID
# shellcheck shell=bash
set -o errexit -o nounset -o pipefail
_here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_repo="$(cd "$_here/.." && pwd)"
# shellcheck source=lib.sh
. "$_here/lib.sh"
require_root
trap cleanup_image EXIT INT TERM   # tear down any loop/mount left by a failed phase

VARIANT="${1:?usage: build.sh <lite|desktop|pc-headless>}"
WORK="${WORK:-$_repo/work}"; OUT="${OUT:-$_repo/out}"
mkdir -p "$WORK" "$OUT"

# ---- load config -----------------------------------------------------------
load_env "$_repo/config/onboarding-defaults.env"
load_env "$_repo/config/$VARIANT.env"
platform_load          # ARCH, partitions, BOOT_DIR, CAP from the variant's PLATFORM (lib.sh)
assert_host_arch
# pc: the boot test after Gate A2 boots the image under KVM; refuse before any download without it.
if [ "${PLATFORM:-pi}" = pc ]; then
  [ -c /dev/kvm ] && [ -w /dev/kvm ] || die "pc: /dev/kvm is missing or not writable (the pc boot test needs KVM)"
fi
: "${GROW_MB:?}"; : "${OPERATOR_USER:?}"; : "${OPERATOR_PASSWORD:?}"

disk_report "$WORK"

# ---- resolve base + lhpc ---------------------------------------------------
group_begin "resolve lhpc"
LHPC_SHA="$("$_here/resolve-lhpc.sh" resolve)"
log "resolved lhpc main: $LHPC_SHA"
# An automated release names the controller commit its image MUST carry (the `lhpc-commit:` line
# in its tag annotation). Refuse rather than build a differently-labelled image: the tag says
# which release this is, and main may have advanced since that release was cut.
if [ -n "${EXPECTED_LHPC_SHA:-}" ]; then
  [ "${#EXPECTED_LHPC_SHA}" -eq 40 ] || die "EXPECTED_LHPC_SHA is not a full commit sha: $EXPECTED_LHPC_SHA"
  [ "$LHPC_SHA" = "$EXPECTED_LHPC_SHA" ] || die "this build is pinned to loraham-pi-control $EXPECTED_LHPC_SHA but main is now $LHPC_SHA — refusing to publish a different controller under that tag"
  log "expected lhpc commit confirmed: $EXPECTED_LHPC_SHA"
fi
group_end

# ---- fetch + verify + raw (base_fetch: resolve + sha256 on pi, pinned sha512 on pc) ------------
group_begin "fetch + verify base"
IMG="$WORK/$VARIANT.img"
require_free "$WORK" $(( 12 * 1024*1024*1024 ))
base_fetch "$IMG"
group_end

# ---- build-time growth -----------------------------------------------------
group_begin "grow"
log "grow: append ${GROW_MB} MiB sparse"
truncate -s "+${GROW_MB}M" "$IMG"
gpt_fix "$IMG"         # pc: the backup GPT moves to the new end, or parted cannot grow p$ROOT_PART
attach_loop "$IMG"
parted -s "$IMG" resizepart "$ROOT_PART" 100% || parted -s "$IMG" unit '%' resizepart "$ROOT_PART" 100
detach_image
attach_loop "$IMG"
fsck_checked "${LOOPDEV}p${ROOT_PART}"
resize2fs "${LOOPDEV}p${ROOT_PART}"
# verify geometry + free space
gsz="$(blockdev --getsize64 "${LOOPDEV}p${ROOT_PART}")"
log "grown p${ROOT_PART} size: $gsz bytes"
detach_image
group_end

# ---- stage -----------------------------------------------------------------
group_begin "stage overlay + provisioning payload"
ROOT="$WORK/mnt"
attach_loop "$IMG"
mount_image "$ROOT"
"$_here/resolve-base.sh" --verify-mounted "$ROOT"
assert_guest_arch "$ROOT"
# pc (Debian generic cloud base): cloud-init off (no datasource on a PC; it would stall the boot), Debian's
# own nocloud DHCP default for netplan/networkd (mode 0600, as netplan requires), and wait-online for ANY
# one link instead of all (a 2-NIC PC with one cable would wait 2 min on every boot), and password login
# over SSH as on the Pi images (the base turns it off). seal.sh asserts all four (cloud_init_off,
# net_default_on, wait_online_ok, ssh_password_on).
if [ "${PLATFORM:-pi}" = pc ]; then
  mkdir -p "$ROOT/etc/cloud" && : > "$ROOT/etc/cloud/cloud-init.disabled"
  install -D -m 0600 "$_here/pc/90-lhpc-default.yaml" "$ROOT/etc/netplan/90-lhpc-default.yaml"
  install -D -m 0644 "$_here/pc/wait-online-any.conf" \
    "$ROOT/etc/systemd/system/systemd-networkd-wait-online.service.d/lhpc-any.conf"
  install -D -m 0644 "$_here/pc/sshd-password.conf" "$ROOT/etc/ssh/sshd_config.d/50-lhpc-password.conf"
  log "pc: cloud-init disabled, netplan DHCP default, wait-online --any, SSH password login"
fi

# overlay (firstboot + growroot programs + units + generated boot README later)
# TWO --no-preserve attributes, for TWO reasons. Do not "restore" either:
#   ownership — a GitHub-hosted runner checks the repo out as uid/gid 1001, and inside the image
#     uid 1001 is the OPERATOR (allocated 1001 because the base's `pi` still held 1000 when
#     provision.sh created it). `cp -a` handed /, /etc, /etc/systemd{,/system}, /usr/local{,/sbin}
#     — every directory this copy traverses — to the operator account, who could then replace
#     anything in /etc without sudo. seal.sh asserts the result; see its ownership block.
#   mode — the same mechanism one attribute over: the source directory's mode is stamped onto the
#     EXISTING /, /etc and /usr (measured: a 0700 /etc came back 0755). Dropping it leaves every
#     existing directory alone, which is the point.
cp -a --no-preserve=ownership,mode "$_repo/overlay/." "$ROOT/"
# ...but dropping mode also means every copied FILE lands 0644 (cp uses 0666 & ~umask, NOT the
# source mode), so the programs must have their executable bit put back. Derived from the source
# tree, not a list of names: a fifth program must not ship non-executable. seal.sh asserts the
# four it knows about, and would fail the build if this ever stopped working.
while IFS= read -r -d '' _rel; do
  chmod 0755 "$ROOT/$_rel"
done < <(find "$_repo/overlay" -mindepth 1 -type f -perm -u+x -printf '%P\0')

# Desktop-only static assets. Installed EXPLICITLY root:root rather than copied into a second
# overlay tree: `install` has no preserve semantics to get wrong, which is the whole failure mode
# the overlay copy above exists to avoid. They live here (not provision.sh) because provision.sh
# is staged INTO the image as a single file and runs inside nspawn, where $_repo does not exist.
if [ "$VARIANT" = "desktop" ]; then
  install -D -m0755 -o root -g root "$_repo/assets/desktop/mdview" "$ROOT/usr/local/bin/mdview"
  install -D -m0644 -o root -g root "$_repo/assets/desktop/mdview.desktop" \
          "$ROOT/usr/share/applications/mdview.desktop"
fi

# baked config for firstboot + provision
install -d -m0755 "$ROOT/etc/lhpc"
cp "$_repo/config/onboarding-defaults.env" "$ROOT/etc/lhpc/onboarding-defaults.env"
image_env_write "$ROOT"   # lib.sh: the Pi text unchanged; pc adds BOOT_DIR + PLATFORM

# boot-partition README + MOTD, rendered from the SINGLE source (no drift).
_doc="$_repo/docs/first-steps.$VARIANT.src.md"
[ -f "$_doc" ] || die "no docs/first-steps.$VARIANT.src.md: every variant has its own first-steps text"
render_doc(){
  sed -e "s#@AP_SSID@#${AP_SSID_BASE:-lhpc}-<device-suffix>#g" \
      -e "s#@AP_PSK@#${AP_PSK:-lorahampi}#g" \
      -e "s#@AP_ADDR@#${AP_ADDR:-10.42.0.1}#g" \
      -e "s#@CONSOLE_PORT@#${CONSOLE_PORT:-8443}#g" \
      -e "s#@OPERATOR_USER@#${OPERATOR_USER}#g" \
      -e "s#@OPERATOR_PASSWORD@#${OPERATOR_PASSWORD}#g" \
      -e "s#@WIFI_COUNTRY@#${WIFI_COUNTRY:-DE}#g" \
      -e "s#@TIMEZONE@#${TIMEZONE:-Europe/Berlin}#g" \
      -e "s#@KEYBOARD@#${KEYBOARD:-gb}#g" \
      "$_doc"
}
render_doc > "$ROOT$BOOT_DIR/README.txt"
render_doc > "$ROOT/etc/motd"

# Wi-Fi power-save disable drop-in (§2.9) — Lite only (container never detects wifi).
if [ "${WIFI_POWERSAVE_DISABLE:-0}" = "1" ]; then
  install -d -m0755 "$ROOT/etc/NetworkManager/conf.d"
  cat > "$ROOT/etc/NetworkManager/conf.d/wifi-nopowersave.conf" <<'EOF'
# loraham-images: keep the Zero 2 W Wi-Fi AP alive under sustained load.
# Undo: remove this file and `systemctl restart NetworkManager`.
[connection]
wifi.powersave = 2
EOF
fi

# provisioning payload + build-only oneshot
install -m0755 "$_here/provision.sh" "$ROOT/usr/local/sbin/lhpc-provision"
# The composition check runs INSIDE the image, against the lhpc the image installed — it reads
# LHPC's own GUI-availability predicate and its own identity verifiers, so this builder never
# re-derives which components a Lite image is allowed to omit.
install -m0755 "$_here/check-composition.py" "$ROOT/usr/local/sbin/lhpc-check-composition"
# Desktop-only, BUILD-ONLY image slimming: the script and its list are staged here and removed
# again in the disarm step below, so nothing of this machinery ships. Lite is never slimmed — it
# sits far below the cap and has no problem worth solving.
if [ "$VARIANT" = "desktop" ]; then
  install -m0755 "$_here/slim.sh"            "$ROOT/usr/local/sbin/lhpc-slim"
  install -D -m0644 "$_here/slim-packages.list" "$ROOT/usr/local/share/lhpc-slim.list"
fi
cat > "$ROOT/etc/systemd/system/lhpc-provision.service" <<'EOF'
[Unit]
Description=loraham-images provisioning (BUILD-ONLY)
After=network-online.target systemd-user-sessions.target
Wants=network-online.target
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/lhpc-provision
ExecStopPost=/bin/systemctl --no-block poweroff
StandardOutput=journal+console
TimeoutStartSec=0
[Install]
WantedBy=multi-user.target
EOF
ln -sf ../lhpc-provision.service "$ROOT/etc/systemd/system/multi-user.target.wants/lhpc-provision.service"

# plain resolv.conf for the container (save original)
if [ -e "$ROOT/etc/resolv.conf" ] || [ -L "$ROOT/etc/resolv.conf" ]; then
  cp -a "$ROOT/etc/resolv.conf" "$ROOT/etc/resolv.conf.lhpc-orig" 2>/dev/null || true
  rm -f "$ROOT/etc/resolv.conf"
fi
printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > "$ROOT/etc/resolv.conf"

# masks (build-only). NB: do NOT mask lhpc-firstboot here — its unit lives in /etc (our overlay),
# so a /dev/null mask would OVERWRITE the real unit and disarm's rm would delete it. Instead it is
# simply left un-enabled during provisioning (no wants symlink yet) and armed in disarm.
for u in NetworkManager.service wpa_supplicant.service systemd-networkd.service ssh.service \
         systemd-timesyncd.service dphys-swapfile.service; do
  ln -sf /dev/null "$ROOT/etc/systemd/system/$u"
done

detach_image
group_end

# ---- provision (nspawn --boot, host netns) ---------------------------------
group_begin "provision (systemd-nspawn --boot)"
attach_loop "$IMG"
mount_image "$ROOT"
set +e
# --capability=all: the guest runs the upstream install path (apt, dpkg maintainer scripts,
# systemd inside the container) and a non-root user manager that needs bounding-set
# capabilities it cannot otherwise obtain here (218/CAPABILITIES). Narrowing this was tried
# and is not worth the fragility: the input is trusted — our own overlay plus a pinned,
# SHA-verified base — and the container is thrown away at the end of the job.
SYSTEMD_NSPAWN_LOCK=0 timeout 9000 systemd-nspawn --directory="$ROOT" --boot --register=no \
    --capability=all --machine=lhpcbuild --resolv-conf=off --timezone=off </dev/null
nspawn_rc=$?
set -e
log "nspawn exited rc=$nspawn_rc"
# copy provision log out (artifact) — even on failure
mkdir -p "$OUT/logs-$VARIANT"
cp -a "$ROOT/var/log/lhpc-provision.log" "$OUT/logs-$VARIANT/" 2>/dev/null || true
cp -a "$ROOT/var/log/lhpc-composition.json" "$OUT/logs-$VARIANT/" 2>/dev/null || true
cp -a "$ROOT/var/log/"*.log "$OUT/logs-$VARIANT/" 2>/dev/null || true
cp -a "$ROOT/etc/lhpc-image.json" "$OUT/logs-$VARIANT/" 2>/dev/null || true
# marker is the pass criterion, NOT the exit code
[ -f "$ROOT/var/lib/lhpc/.provisioned" ] || { detach_image; die "provisioning marker absent — build failed"; }
log "provisioning marker present"
pc_binaries_held "$ROOT/var/log/lhpc-versions.log"   # lib.sh: pc only
group_end

# ---- build-time assertion: AP DHCP/NAT deps present ------------------------
group_begin "assert AP DHCP/NAT deps present in sealed image"
chroot "$ROOT" dpkg -s dnsmasq-base >/dev/null 2>&1 || die "dnsmasq-base missing — AP client DHCP would fail"
if chroot "$ROOT" dpkg -s nftables >/dev/null 2>&1 || chroot "$ROOT" dpkg -s iptables >/dev/null 2>&1; then
  log "NAT backend present"
else
  die "no NAT backend (nftables/iptables) — NM shared NAT would fail"
fi
group_end

# ---- disarm (remove build payload/masks, restore resolv.conf, arm firstboot)
group_begin "disarm build scaffolding"
rm -f "$ROOT/etc/systemd/system/multi-user.target.wants/lhpc-provision.service"
rm -f "$ROOT/etc/systemd/system/lhpc-provision.service"
rm -f "$ROOT/usr/local/sbin/lhpc-provision"
rm -f "$ROOT/usr/local/sbin/lhpc-check-composition"
rm -f "$ROOT/usr/local/sbin/lhpc-slim"
rm -f "$ROOT/usr/local/share/lhpc-slim.list"
BUILD_MASKS="NetworkManager.service wpa_supplicant.service systemd-networkd.service ssh.service \
             systemd-timesyncd.service dphys-swapfile.service"
for u in $BUILD_MASKS; do
  if [ -L "$ROOT/etc/systemd/system/$u" ] && [ "$(readlink "$ROOT/etc/systemd/system/$u")" = /dev/null ]; then
    rm -f "$ROOT/etc/systemd/system/$u"
  fi
done
# assert none of OUR masks remain (do not touch masks the base ships)
for u in $BUILD_MASKS; do
  if [ -L "$ROOT/etc/systemd/system/$u" ] && [ "$(readlink "$ROOT/etc/systemd/system/$u")" = /dev/null ]; then
    die "build-created mask still present: $u"
  fi
done
# restore resolv.conf
rm -f "$ROOT/etc/resolv.conf"
if [ -e "$ROOT/etc/resolv.conf.lhpc-orig" ] || [ -L "$ROOT/etc/resolv.conf.lhpc-orig" ]; then
  mv "$ROOT/etc/resolv.conf.lhpc-orig" "$ROOT/etc/resolv.conf"
fi
# arm firstboot for the real image (ensure the real unit is present, then enable it)
[ -f "$ROOT/etc/systemd/system/lhpc-firstboot.service" ] || die "lhpc-firstboot.service unit missing before arming"
mkdir -p "$ROOT/etc/systemd/system/multi-user.target.wants"
ln -sf ../lhpc-firstboot.service "$ROOT/etc/systemd/system/multi-user.target.wants/lhpc-firstboot.service"

# arm the early rootfs-grow oneshot (runs before firstboot; fail-closed, owns expansion)
[ -f "$ROOT/etc/systemd/system/lhpc-growroot.service" ] || die "lhpc-growroot.service unit missing before arming"
mkdir -p "$ROOT/etc/systemd/system/sysinit.target.wants"
ln -sf ../lhpc-growroot.service "$ROOT/etc/systemd/system/sysinit.target.wants/lhpc-growroot.service"
# Recovery access is armed alongside it but ordered BEFORE it and gated on nothing, so a
# fail-closed expansion cannot take SSH down with it (firstboot keeps its Requires=).
ln -sf ../lhpc-recovery.service "$ROOT/etc/systemd/system/sysinit.target.wants/lhpc-recovery.service"
# Fallback AP: after NM, gated on nothing, self-removing once firstboot completes.
ln -sf ../lhpc-recovery-ap.service "$ROOT/etc/systemd/system/multi-user.target.wants/lhpc-recovery-ap.service"

# SINGLE expansion owner: lhpc-growroot.service (above) does growpart+resize2fs itself and is
# ordered before the base swap setup. We deliberately DO NOT re-arm the base rpi-resize.service —
# it pulls systemd-growfs-root, and an unordered second resizer racing lhpc-growroot on the same
# live partition is a real hazard. Our nspawn build boot consumes+disables rpi-resize
# (ConditionFirstBoot self-disable), but make it DETERMINISTIC: explicitly unlink any enable
# symlink so it can never ship armed alongside lhpc-growroot (seal.sh also fails closed on it).
rm -f "$ROOT/etc/systemd/system/sysinit.target.wants/rpi-resize.service"
# Debian's nftables.service loads /etc/nftables.conf at boot: `flush ruleset` plus an empty
# accept-all `table inet filter`. The image's firewall is LHPC's own lhpc-firewall.service, which
# needs nothing from it (it only orders itself after it), so the stock table did one thing on a
# fresh box: the dashboard reported "foreign rules present" about rules nobody wrote. The package
# enables the unit when LHPC's bootstrap installs nftables, so this undoes that on both variants.
if [ -e "$ROOT/usr/lib/systemd/system/nftables.service" ]; then
  systemctl --root="$ROOT" --quiet disable nftables.service || die "could not disable nftables.service"
  log "disabled Debian's nftables.service (lhpc-firewall.service owns the ruleset)"
fi
# pi: systemd-networkd-wait-online only ever fails on the NetworkManager image (networkd is unused);
# mask it (symlink to /dev/null) so it stops surfacing as a failed unit at boot. NM provides
# network-online.target readiness via NetworkManager-wait-online, so this is safe.
# pc: networkd IS the network stack and the unit gives network-online.target its meaning, so it stays
# (with the stage's --any drop-in). seal.sh asserts both (wait_online_ok).
if [ "${PLATFORM:-pi}" = pi ]; then
  ln -sf /dev/null "$ROOT/etc/systemd/system/systemd-networkd-wait-online.service"
  log "masked systemd-networkd-wait-online.service (unused on NM; only ever fails)"
fi
# Base services that listen on every interface as root and that nothing on this image uses:
# fio's job server (fio.service, pulled in by agnostics — it runs arbitrary I/O jobs a remote
# client sends, as root), rpcbind (NFS portmapper) and saned (network scanner sharing). Today only
# the managed firewall keeps them off the LAN; a box whose firewall is off would expose them.
# Disabled, not masked: an operator who wants one back runs `systemctl enable --now <unit>`, and a
# package upgrade keeps them disabled (deb-systemd-helper re-enables only units that are enabled).
for u in fio.service rpcbind.service rpcbind.socket saned.socket; do
  [ -e "$ROOT/usr/lib/systemd/system/$u" ] || continue
  systemctl --root="$ROOT" --quiet disable "$u" || die "could not disable $u"
  log "disabled $u (listens on all interfaces as root; unused here)"
done
# wayvnc (Desktop) listens on :: — every interface. Bind it to loopback; VNC from another machine
# goes through an SSH tunnel. /etc/wayvnc/config is a dpkg conffile: a future wayvnc that changes
# it upstream asks once during `apt full-upgrade`, and keeping the local version keeps this.
if [ -f "$ROOT/etc/wayvnc/config" ]; then
  sed -i 's/^address=.*/address=127.0.0.1/' "$ROOT/etc/wayvnc/config"
  grep -qx 'address=127.0.0.1' "$ROOT/etc/wayvnc/config" \
    || die "wayvnc config has no address line to bind to loopback — base changed, review"
  log "wayvnc bound to 127.0.0.1"
fi
group_end

# ---- cleanup, then seal ----------------------------------------------------
# Cleanup runs BEFORE seal.sh so that "sealed" means FINAL. It used to run after, which left
# the private-key scan and every other invariant asserted against a filesystem that then
# changed. These are all deletions, so nothing unsafe shipped — but the seal should be the last
# thing that touches the image, or it is not a seal.
# clear apt caches / logs / history to shrink
chroot "$ROOT" apt-get clean 2>/dev/null || true
rm -rf "$ROOT/var/lib/apt/lists/"* "$ROOT/var/cache/apt/archives/"*.deb 2>/dev/null || true
# pip's download/wheel cache from auto-install (operator) and any root-side pip run. Already
# compressed wheels, so it costs the .img.xz nearly its full size (173 MB on Desktop v0.9.2)
# and nothing on the box ever reads it again. seal.sh asserts it is gone.
rm -rf "$ROOT/home/$OPERATOR_USER/.cache/pip" "$ROOT/root/.cache/pip"
find "$ROOT/var/log" -type f -exec truncate -s0 {} + 2>/dev/null || true
rm -f "$ROOT/root/.bash_history" "$ROOT/home/$OPERATOR_USER/.bash_history" 2>/dev/null || true
# first-boot state must be clean so firstboot actually runs
rm -rf "$ROOT/var/lib/lhpc/firstboot.d" "$ROOT/var/lib/lhpc/.firstboot-done" \
       "$ROOT/var/lib/lhpc/.firstboot-finalizing" "$ROOT/var/lib/lhpc/.provisioned"

"$_here/seal.sh" "$ROOT" "$OPERATOR_USER" "$OPERATOR_PASSWORD" "$_repo/overlay"
detach_image

# ---- shrink ----------------------------------------------------------------
"$_here/shrink.sh" "$IMG"

# ---- Gate A2 (throwaway copy of the sealed image) --------------------------
"$_here/gate-a2.sh" "$IMG" "$VARIANT"

# ---- pc: boot test (a copy under KVM + OVMF: UEFI boot, growroot on GPT, SSH with the config password) ----
if [ "${PLATFORM:-pi}" = pc ]; then
  "$_here/pc/boot-test.sh" "$IMG" "$OUT/logs-$VARIANT"
fi

# ---- compress + size report ------------------------------------------------
group_begin "compress + size report"
# File name = lhpc-<IMAGE_NAME>-<controller version>.img.xz (builder/image_names.py), the version read from
# this image's own provenance: no valid version, no image.
ver="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["lhpc_version"])' "$OUT/logs-$VARIANT/lhpc-image.json")" \
  || die "no lhpc_version in $OUT/logs-$VARIANT/lhpc-image.json"
name="$(python3 "$_here/image_names.py" "$VARIANT" "$ver")" || die "no image file name for $VARIANT $ver"
FINAL="$OUT/$name"
xz -9 -T0 -c "$IMG" > "$FINAL"
sz="$(stat -c%s "$FINAL")"
log "final compressed size: $sz bytes ($(numfmt --to=iec "$sz")) — cap $CAP ($(numfmt --to=iec "$CAP"))"
( cd "$OUT" && sha256sum "$name" > "$name.sha256" )
( cd "$OUT" && sha256sum -c "$name.sha256" ) || die "$name.sha256 does not verify"
log "assert OK: $name.sha256 names and verifies $name"
echo "$sz" > "$OUT/$VARIANT.size"
echo "$name" > "$OUT/$VARIANT.asset"
# Append the only numbers slim.sh cannot know — it measures raw filesystem bytes inside the guest,
# long before compression. The target is the EXTERNAL copy collected above; the image is sealed and
# Gate A2 has run against it, so nothing here may touch it.
SLIM_REPORT="$OUT/logs-$VARIANT/lhpc-slim.log"
if [ -s "$SLIM_REPORT" ]; then
  head_room=$(( CAP - sz ))
  {
    printf 'final %s: %s bytes — cap %s bytes, headroom %s bytes\n' \
           "$(basename "$FINAL")" "$sz" "$CAP" "$head_room"
  } >> "$SLIM_REPORT"
  # Surface the guest's warnings as real run annotations. slim.sh cannot do this itself: inside
  # the nspawn console every line carries a systemd prefix, and the runner only honours a workflow
  # command at the start of a line, so its own ::warning:: was literal text (measured on run
  # 34864391240). Here we are on the host and on stdout, where the rule holds. A clean build has
  # no such lines and this loop runs zero times.
  sed -n 's/^.*slim WARNING: //p' "$SLIM_REPORT" | while IFS= read -r _w; do
    printf '::warning::slim (%s): %s\n' "$VARIANT" "$_w"
  done
  # Soft gate: announce the squeeze while there is still room to act. The hard cap below stays
  # fail-closed; this one only warns.
  if [ "$head_room" -lt $((250 * 1024 * 1024)) ]; then
    warn "$VARIANT image headroom $head_room bytes (cap $CAP bytes) is under 250 MiB — review $SLIM_REPORT"
    printf '::warning::%s image headroom %s bytes (cap %s bytes) under 250 MiB — review slim-report-%s.txt\n' \
           "$VARIANT" "$head_room" "$CAP" "$VARIANT"
  fi
fi
size_gate "$sz"
group_end
log "BUILD OK: $FINAL ($sz bytes)"
