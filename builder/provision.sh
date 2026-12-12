#!/usr/bin/env bash
# loraham-images — provisioning, runs INSIDE the booted nspawn container as root
# (as the lhpc-provision.service oneshot). Full systemd is PID 1 here, so lingering +
# `systemctl --user` work. Writes /var/lib/lhpc/.provisioned on success; the host build
# treats that MARKER (not the container exit code) as the pass criterion.
#
# Inputs via /etc/lhpc/image.env (written by the host): VARIANT, BOOTSTRAP_GUI,
# OPERATOR_USER, OPERATOR_PASSWORD, LHPC_RESOLVED_SHA, WORKFLOW_RUN_ID, BASE_URL, BASE_SHA256.
# shellcheck shell=bash
set -o errexit -o nounset -o pipefail

LOG=/var/log/lhpc-provision.log
exec > >(tee -a "$LOG") 2>&1
ts() { date -u +'%Y-%m-%dT%H:%M:%SZ'; }
say() { printf '[%s] provision: %s\n' "$(ts)" "$*"; }
die() { printf '[%s] provision FATAL: %s\n' "$(ts)" "$*"; exit 1; }

# ---- headless gates (tests/provision-gates.sh sources this block) ---------
# Headless = no GUI requested: BOOTSTRAP_GUI empty (lite, pc-headless). Only a GUI variant (desktop) may meet
# bootstrap-deps' exit 6 (graphical packages), and only a headless one is held to "no GUI package installed".
is_headless() { [ -z "${BOOTSTRAP_GUI:-}" ]; }
# dryrun_gate RC: the verdict on `bootstrap-deps.sh --dry-run`'s exit code.
dryrun_gate() {
  local rc="$1"
  [ "$rc" -eq 0 ] && return 0
  if is_headless; then
    die "bootstrap-deps --dry-run failed (rc=$rc) on headless $VARIANT"
  elif [ "$rc" -eq 6 ]; then
    say "dry-run rc=6 on $VARIANT (graphical packages expected with --with-gui) — continuing"
  else
    die "bootstrap-deps --dry-run failed (rc=$rc) on $VARIANT — only exit 6 (GUI) is tolerated"
  fi
}
# gui_leak_gate: a broader GUI/display/toolkit denylist over the installed packages (the dry-run's exit-6 gate is
# the PRIMARY guard; this catches anything that leaked despite it). Any present on a headless variant = GUI leak.
gui_leak_gate() {
  is_headless || return 0
  local leaked
  leaked="$(dpkg -l | awk '$1=="ii"{print $2}' | grep -E '^(libgtk-3-0|libgtk-4-1|libwayland-client0|libwayland-server0|x11-common|xserver-xorg-core|libqt5gui5|libqt6gui6|python3-tk|lightdm)(:|$)' | tr '\n' ' ' || true)"
  say "headless GUI leak check ($VARIANT): ${leaked:-none}"
  [ -z "$leaked" ] || die "GUI packages present on headless $VARIANT: $leaked — GUI leaked into the closure"
}
# ---- end headless gates ---------------------------------------------------

# ---- load host-supplied image.env (KEY=VALUE, no sourcing) -----------------
IMG_ENV=/etc/lhpc/image.env
[ -f "$IMG_ENV" ] || die "missing $IMG_ENV"
while IFS= read -r line || [ -n "$line" ]; do
  line="${line%$'\r'}"; case "$line" in ''|'#'*) continue ;; esac
  key="${line%%=*}"; val="${line#*=}"
  case "$key" in [A-Z_][A-Z0-9_]*) printf -v "$key" '%s' "$val"; export "${key?}" ;; esac
done < "$IMG_ENV"

: "${VARIANT:?}"; : "${OPERATOR_USER:?}"; : "${OPERATOR_PASSWORD:?}"; : "${LHPC_RESOLVED_SHA:?}"
BOOTSTRAP_GUI="${BOOTSTRAP_GUI:-}"

# ---- 1. wait for DNS, then apt update + full-upgrade ------------------------
say "waiting for DNS"
for _ in $(seq 1 30); do getent hosts deb.debian.org >/dev/null 2>&1 && break; sleep 2; done
getent hosts deb.debian.org >/dev/null 2>&1 || die "no DNS/network in container"

export DEBIAN_FRONTEND=noninteractive

# In an nspawn container '/' is not a block device, so mkinitramfs cannot determine the
# root device and kernel/initramfs configuration fails. Keep the base's tested, consistent
# kernel+initrd+bootloader (the base is the latest official image) and neutralise
# update-initramfs during the upgrade; everything else still upgrades.
say "hold base kernel/bootloader/firmware; neutralise update-initramfs (container-safe upgrade)"
hold_pkgs="$(dpkg-query -W -f='${Package}\n' 2>/dev/null \
  | grep -E '^(linux-image|linux-headers|raspberrypi-kernel|raspberrypi-bootloader|raspi-firmware)' || true)"
if [ -n "$hold_pkgs" ]; then
  # shellcheck disable=SC2086
  apt-mark hold $hold_pkgs >/dev/null || die "apt-mark hold failed"
fi
if [ ! -e /usr/sbin/update-initramfs.distrib ]; then
  dpkg-divert --add --rename --divert /usr/sbin/update-initramfs.distrib /usr/sbin/update-initramfs >/dev/null \
    || die "dpkg-divert --add for update-initramfs failed"
  ln -sf /bin/true /usr/sbin/update-initramfs
fi

say "apt-get update"
apt-get update -y
say "apt-get full-upgrade (kernel held; update-initramfs neutralised)"
apt-get -y -o Dpkg::Options::=--force-confold full-upgrade
# finish configuring anything the earlier state left pending (fail-closed: the update-initramfs
# stub makes any initramfs trigger a no-op, so this must succeed).
dpkg --configure -a

# Restore the real update-initramfs WITHOUT regenerating (base initrd stays) — FAIL CLOSED: a
# botched restore that shipped /bin/true as update-initramfs would silently break the device's
# future kernel updates.
if [ -e /usr/sbin/update-initramfs.distrib ]; then
  rm -f /usr/sbin/update-initramfs
  dpkg-divert --remove --rename /usr/sbin/update-initramfs >/dev/null || die "dpkg-divert --remove failed"
fi
if dpkg-divert --list /usr/sbin/update-initramfs 2>/dev/null | grep -q .; then die "update-initramfs diversion not removed"; fi
if [ -L /usr/sbin/update-initramfs ]; then die "update-initramfs is still the /bin/true stub"; fi
[ -x /usr/sbin/update-initramfs ] || die "update-initramfs missing/not executable after restore"

# ---- 2. base tools + AP DHCP/NAT dependency + rootfs-grow tool -------------
# git/curl/ca-certificates are needed before bootstrap-deps installs them (we clone the
# repo to obtain bootstrap-deps.sh itself). NM ipv4.method shared needs dnsmasq + a NAT backend.
# cloud-guest-utils provides growpart, REQUIRED by lhpc-growroot.service (the base does not ship
# it reliably); seal fails closed if it is missing, so ensure it here.
# dbus-user-session gives the operator's user manager its bus (/run/user/<uid>/bus, waited for below):
# Pi OS ships it, the Debian cloud image (pc) does not.
say "installing base tools (git curl ca-certificates python3-dev) + NM shared deps (dnsmasq-base + NAT) + growpart + user bus"
# python3-dev: non-GUI, lets the reticulum venv compile spidev/gpiod C extensions (arm64 wheels
# are not always published). GUI-only optional deps stay out (headless variants).
apt-get install -y --no-install-recommends git curl ca-certificates python3-dev dnsmasq-base cloud-guest-utils dbus-user-session
# NAT backend: prefer nftables (Trixie default); iptables as the compatibility shim.
apt-get install -y --no-install-recommends nftables iptables || true
# Operator convenience on a box that is usually reached over SSH: a multiplexer so a long build
# survives a dropped link, and a system monitor. Deliberately NOT in the README — nothing depends
# on them and they are not part of the documented contract. `|| true`: a missing convenience
# package must never fail an image build.
apt-get install -y --no-install-recommends tmux btop || true
# Fail early (clearer than the seal) if growpart is still absent — the expansion mechanism needs it.
command -v growpart >/dev/null 2>&1 || die "growpart missing after installing cloud-guest-utils — rootfs expansion tool unavailable"

# ---- 3. operator account + groups ------------------------------------------
say "creating operator user '$OPERATOR_USER'"
if ! id "$OPERATOR_USER" >/dev/null 2>&1; then
  useradd --create-home --shell /bin/bash "$OPERATOR_USER"
fi
printf '%s:%s\n' "$OPERATOR_USER" "$OPERATOR_PASSWORD" | chpasswd
# sudo + hardware groups that exist on the base.
for g in sudo gpio spi i2c dialout plugdev audio video netdev render kmem; do
  getent group "$g" >/dev/null 2>&1 && usermod -aG "$g" "$OPERATOR_USER" || true
done
OP_UID="$(id -u "$OPERATOR_USER")"
say "operator uid=$OP_UID"

# `ssh lhpc@box lhpc status` must find lhpc. install.sh links it into ~/.local/bin, which only
# ~/.profile puts on PATH — a login shell. For a command over ssh, bash reads ~/.bashrc instead
# (Debian builds bash with SSH_SOURCE_BASHRC), and Debian's .bashrc returns at once when not
# interactive — so the line goes ABOVE that return. Deliberately not a /usr/local/bin link: that
# would put the operator's controller on root's PATH too, and `sudo lhpc` is not a supported way
# to run it. Rewritten in place (cat >) so the file keeps its owner and mode.
BRC="/home/$OPERATOR_USER/.bashrc"
if [ -f "$BRC" ] && ! grep -q '^# lhpc: ~/.local/bin for non-interactive ssh' "$BRC"; then
  # shellcheck disable=SC2016  # written literally: $PATH/$HOME expand in the operator's shell
  { printf '%s\n' '# lhpc: ~/.local/bin for non-interactive ssh (ssh box lhpc status); must stay above the return below' \
                  'case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) [ -d "$HOME/.local/bin" ] && PATH="$HOME/.local/bin:$PATH" ;; esac' \
                  ''
    cat "$BRC"; } > "$BRC.lhpc-new"
  cat "$BRC.lhpc-new" > "$BRC"; rm -f "$BRC.lhpc-new"
  say "operator .bashrc: .local/bin on PATH for non-interactive ssh"
fi

# Use the base's SUPPORTED first-user mechanism to mark the operator configured and
# suppress the first-run wizard (userconf-pi userconfig.service / desktop piwiz), instead
# of hardcoding a mask list. cancel-rename is what raspi-config itself calls.
say "first-user state before: $(getent passwd | awk -F: '$3>=1000 && $3<65534{print $1"("$3")"}' | tr '\n' ' ')"
if command -v cancel-rename >/dev/null 2>&1; then
  cancel-rename "$OPERATOR_USER" && say "cancel-rename ok (wizard suppressed)" || say "cancel-rename returned nonzero (continuing)"
else
  say "cancel-rename not present; disabling userconfig.service if it exists"
  systemctl disable userconfig.service 2>/dev/null || true
fi
# Remove the base's unconfigured placeholder user so the operator is the SOLE user.
if id pi >/dev/null 2>&1 && [ "$OPERATOR_USER" != pi ]; then
  say "removing base placeholder user 'pi'"
  loginctl terminate-user pi 2>/dev/null || true
  pkill -KILL -u pi 2>/dev/null || true
  userdel -rf pi 2>/dev/null || say "userdel pi returned nonzero (continuing)"
fi

# ---- 4. lingering BEFORE install.sh, wait for the user bus -----------------
say "enable-linger + wait for user bus"
loginctl enable-linger "$OPERATOR_USER"
XRD="/run/user/$OP_UID"
for _ in $(seq 1 30); do [ -S "$XRD/bus" ] && break; sleep 1; done
[ -S "$XRD/bus" ] || die "user bus $XRD/bus did not appear (user-systemd/lingering failed)"

# Helper: run a command as the operator with the full user-bus env, INVOCATION_ID unset
# (operator path, not the managed-unit path), via a login-ish session (positive sid).
as_op() {
  runuser -u "$OPERATOR_USER" -- env -u INVOCATION_ID \
    HOME="/home/$OPERATOR_USER" USER="$OPERATOR_USER" LOGNAME="$OPERATOR_USER" \
    XDG_RUNTIME_DIR="$XRD" DBUS_SESSION_BUS_ADDRESS="unix:path=$XRD/bus" \
    PATH="/home/$OPERATOR_USER/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
    "$@"
}

# ---- 5. bootstrap-deps dry-run HARD GATE -----------------------------------
CLONE="/home/$OPERATOR_USER/loraham-pi-control-src"
say "clone loraham-pi-control (install.sh clones main itself; this copy is only for --dry-run/tooling)"
as_op git clone --quiet --depth 1 https://github.com/makrohard/loraham-pi-control.git "$CLONE"
BOOT="$CLONE/bootstrap-deps.sh"
[ -f "$BOOT" ] || die "bootstrap-deps.sh not found in clone"

# The console's Wi-Fi Network panel is a Lite/AP feature: desktop (its session owns Wi-Fi, no AP) and pc-headless
# (WIFI_MODE=off, no AP) skip its polkit rule. Lite keeps the default (install).
NETFLAG=""
[ "$VARIANT" = "lite" ] || NETFLAG="--no-network-controls"

say "bootstrap-deps.sh --dry-run (hard gate; headless: any nonzero fails, exit 6 = GUI leaked)"
dry_rc=0
# shellcheck disable=SC2086
bash "$BOOT" --dry-run $NETFLAG > /var/log/bootstrap-dryrun.log 2>&1 || dry_rc=$?
[ "$dry_rc" -eq 0 ] || cat /var/log/bootstrap-dryrun.log
dryrun_gate "$dry_rc"

# ---- 6. real bootstrap-deps ------------------------------------------------
say "bootstrap-deps.sh (real) --spi-mode soft-cs --operator-user $OPERATOR_USER --no-swapfile $BOOTSTRAP_GUI $NETFLAG"
# shellcheck disable=SC2086
bash "$BOOT" --spi-mode soft-cs --operator-user "$OPERATOR_USER" --no-swapfile $BOOTSTRAP_GUI $NETFLAG

# ---- 7. install.sh as the operator; assert resolved SHA --------------------
say "install.sh (documented path) as $OPERATOR_USER"
as_op bash "$CLONE/install.sh"
# Locate the installed controller checkout dynamically and read HEAD AS THE OWNER
# (git refuses "dubious ownership" if root reads another user's repo).
# shellcheck disable=SC2016  # $HOME must expand in the operator's shell, not here
INSTALLED_ROOT="$(as_op bash -lc 'find "$HOME/loraham-pi-control" -maxdepth 4 -type d -name .git -printf "%h\n" 2>/dev/null | grep -E "/loraham-pi-control$" | head -1')"
[ -n "$INSTALLED_ROOT" ] || die "could not locate the installed loraham-pi-control git checkout"
say "installed checkout: $INSTALLED_ROOT"
INSTALLED_SHA="$(as_op git -C "$INSTALLED_ROOT" rev-parse HEAD 2>/dev/null || true)"
say "installed HEAD=$INSTALLED_SHA resolved=$LHPC_RESOLVED_SHA"
# Assert installed == job-start resolved (or a freshly-resolved main, if main advanced mid-job);
# die on an unexplained mismatch. Kept INLINE — deliberately NOT shared with builder/resolve-lhpc.sh
# — because provision runs in the container as /usr/local/sbin/lhpc-provision, where that host-side
# script is never staged (build.sh installs only this file).
if [ -n "${EXPECTED_LHPC_SHA:-}" ]; then
  # A release build names the controller commit its tag stands for. There is no "main advanced"
  # tolerance here: an image published under vX.Y.Z must carry vX.Y.Z's controller, or nothing.
  [ "$INSTALLED_SHA" = "$EXPECTED_LHPC_SHA" ] \
    || die "installed LHPC $INSTALLED_SHA != the expected release commit $EXPECTED_LHPC_SHA"
  say "installed LHPC matches the expected release commit"
elif [ "$INSTALLED_SHA" != "$LHPC_RESOLVED_SHA" ]; then
  FRESH="$(git ls-remote https://github.com/makrohard/loraham-pi-control.git refs/heads/main | awk '{print $1}')"
  [ "$INSTALLED_SHA" = "$FRESH" ] || die "unexplained LHPC SHA mismatch: installed=$INSTALLED_SHA resolved=$LHPC_RESOLVED_SHA current=$FRESH"
  say "main advanced mid-job; installed matches current main"
fi

LHPC_BIN="/home/$OPERATOR_USER/.local/bin/lhpc"
[ -x "$LHPC_BIN" ] || LHPC_BIN="lhpc"

# ---- 7a. root-owned firewall renderer for first boot -----------------------
# lhpc-firstboot renders the firewall apply script as root with fw-render.py (overlay) and this
# copy of LHPC's own renderer, so root never runs what the operator's lhpc prints. The two files
# must be exactly the installed commit's (a changed working tree is refused).
FWLIB=/usr/local/lib/lhpc-firstboot/lhpc_fw
as_op git -C "$INSTALLED_ROOT" diff --quiet HEAD -- lhpc/core/firewall.py lhpc/core/firewall_helper.py \
  || die "LHPC firewall code differs from the installed commit $INSTALLED_SHA; not copying it for first boot"
install -d -o root -g root -m 0755 "$FWLIB"
for f in firewall.py firewall_helper.py; do
  install -o root -g root -m 0644 "$INSTALLED_ROOT/lhpc/core/$f" "$FWLIB/$f" \
    || die "cannot copy lhpc/core/$f for the first-boot firewall renderer"
done
install -o root -g root -m 0644 /dev/null "$FWLIB/__init__.py"
say "first-boot firewall renderer: LHPC firewall code at $INSTALLED_SHA in $FWLIB (root-owned)"

# ---- 7b. headless GUI closure assertion ------------------------------------
gui_leak_gate

# ---- 8. auto-install (no --source/--tests/--tx) ----------------------------
# SPI/GPIO device-node substitutes for the BUILD only. Some source stacks gate a MANDATORY
# dep on a device node (reticulum: check_file=/dev/spidev0.0) that nspawn has no device tree
# to create. The venv build/test only IMPORTS spidev/gpiod, it never opens the device, so a
# placeholder lets the stack install+build. /dev is runtime devtmpfs — these never enter the
# sealed image; real SPI/GPIO operation is hardware Gate B.
say "creating SPI/GPIO device-node substitutes for the build (ephemeral /dev)"
for dev in /dev/spidev0.0 /dev/spidev0.1 /dev/gpiochip0; do
  [ -e "$dev" ] || mknod "$dev" c 153 0 2>/dev/null || touch "$dev" 2>/dev/null || true
done

say "lhpc auto-install --yes"
# Exit status is the durable signal: auto-install returns non-zero if a mandatory stack
# failed/blocked (GUI/optional skips are success). Record --status for diagnostics only.
as_op "$LHPC_BIN" auto-install --yes || die "auto-install failed (mandatory stack failed/blocked)"
as_op "$LHPC_BIN" auto-install --status > /var/log/auto-install-status.log 2>&1 || true

# ---- 9. record status / versions / doctor ----------------------------------
say "recording status/versions/doctor"
as_op "$LHPC_BIN" status            > /var/log/lhpc-status.log 2>&1 || true
as_op "$LHPC_BIN" doctor            > /var/log/lhpc-doctor.log 2>&1 || true
# The component/version report is REQUIRED release evidence — fail closed if it can't be produced.
as_op "$LHPC_BIN" status --versions > /var/log/lhpc-versions.log 2>&1 || die "lhpc status --versions failed"
[ -s /var/log/lhpc-versions.log ] || die "component report (status --versions) is empty"
# The MACHINE check beside that readable report: every managed source re-proved against its pin
# through LHPC's own verifiers, every artifact against its receipt, and only the components
# LHPC's own GUI predicate calls unavailable here allowed to be absent.
say "composition check (LHPC's own identity verifiers and GUI predicate)"
# lhpc lives in its OWN venv (install.sh: <target>/venv/lhpc), and `lhpc` in ~/.local/bin is a
# symlink into it — so the check has to run on that interpreter. A bare `python3` would not
# import lhpc at all.
# Resolved through the OPERATOR's own shell: `lhpc` in ~/.local/bin is a symlink into that
# venv, and root's PATH does not contain that directory.
# shellcheck disable=SC2016  # the command substitution must run in the operator's shell
LHPC_PY="$(as_op bash -lc 'p=$(command -v lhpc) && dirname "$(readlink -f "$p")"')/python"
[ -x "$LHPC_PY" ] || die "cannot find the lhpc venv interpreter (looked for $LHPC_PY)"
# The check runs as the OPERATOR, who cannot write into /var/log — every other report here is
# redirected by root's shell, this one is written by the process itself. So it writes into the
# operator's home and root files it, whether the check passed or failed: a failed composition is
# exactly the report worth keeping.
COMP_JSON="/home/$OPERATOR_USER/lhpc-composition.json"
comp_rc=0
as_op env VARIANT="$VARIANT" EXPECTED_LHPC_SHA="${EXPECTED_LHPC_SHA:-}" \
  COMPOSITION_REPORT="$COMP_JSON" \
  "$LHPC_PY" /usr/local/sbin/lhpc-check-composition || comp_rc=$?
if [ -f "$COMP_JSON" ]; then
  cp "$COMP_JSON" /var/log/lhpc-composition.json
  rm -f "$COMP_JSON"
fi
[ "$comp_rc" -eq 0 ] || die "composition check failed (rc $comp_rc)"

# ---- 9b. Desktop conveniences (Desktop variant only) -----------------------
# None of this exists on Lite: no lightdm, no pcmanfm, no chromium. The static assets (mdview and
# its desktop entry) were already installed root-owned by build.sh; everything here either needs
# apt or writes into the operator's home, neither of which build.sh can do.
#
# Set KEY=VALUE inside [SECTION] of a desktop-style ini file, creating file and section when
# absent. Convergent: an existing key is REPLACED, so re-running provisioning never doubles it.
ini_set(){ # $1 file ; $2 section ; $3 key ; $4 value
  local f="$1" sec="$2" k="$3" v="$4"
  mkdir -p "$(dirname "$f")"
  [ -f "$f" ] || printf '[%s]\n' "$sec" > "$f"
  grep -q "^\[$sec\]" "$f" || printf '\n[%s]\n' "$sec" >> "$f"
  # Probe and rewrite WITHIN the section only. A file-wide `grep ^key=` would match the same key
  # under a different heading — mimeapps.list carries text/* keys under both [Default Applications]
  # and [Added Associations] — and would then edit that unrelated line while the section we were
  # asked about silently never gets the key. The range runs from the heading to the next one (or
  # EOF for a trailing section); a `[...]` line can never match `^key=`, so the end address is safe.
  # Keys here are mimetypes, so they contain `/` — which would terminate a sed ADDRESS regex
  # (`/^text/markdown=/` is a syntax error). Escape it for address use; the s/// below already
  # uses `|` as its delimiter and needs no escaping.
  local ka="${k//\//\\/}"
  if sed -n "/^\[$sec\]/,/^\[/{/^$ka=/p}" "$f" | grep -q .; then
    sed -i "/^\[$sec\]/,/^\[/{s|^$k=.*|$k=$v|}" "$f"
  else
    sed -i "/^\[$sec\]/a $k=$v" "$f"
  fi
}
if [ "$VARIANT" = "desktop" ]; then
  say "desktop conveniences: markdown viewer, launchers, CA-trust tooling"
  # python3-markdown is all mdview needs; libnss3-tools provides certutil for the first-boot
  # Chromium CA-trust step. --no-install-recommends: the recommends are not wanted for either.
  apt-get install -y --no-install-recommends python3-markdown libnss3-tools \
    || die "desktop packages (python3-markdown libnss3-tools) failed to install"
  # The Raspberry Pi OS desktop base no longer pre-installs a browser (browser-choice offers one at first use).
  # The image keeps Chromium as before: the console, the first-boot CA import and mdview rely on it. upower and
  # notification-daemon are chromium-common's Recommends that the base no longer brings.
  apt-get install -y --no-install-recommends chromium chromium-l10n rpi-chromium-mods upower notification-daemon \
    || die "desktop browser (chromium chromium-l10n rpi-chromium-mods upower notification-daemon) failed to install"
  command -v update-desktop-database >/dev/null 2>&1 && \
    update-desktop-database /usr/share/applications >/dev/null 2>&1 || true

  # Launcher clicks otherwise raise an Execute/Open/Cancel chooser on every .desktop file.
  # `quick_exec` is a LIBFM option, and the operator's own libfm.conf is what the session reads —
  # a system-wide default under /etc/xdg is silently overridden by it, which is exactly how an
  # earlier attempt in pcmanfm.conf (a file libfm does not read this key from) achieved nothing.
  # One supported operator account, so the effective config is the only config worth setting.
  ini_set "/home/$OPERATOR_USER/.config/libfm/libfm.conf" config quick_exec 1

  # Desktop background. The per-monitor user file is named for the connector
  # (desktop-items-HDMI-A-1.conf) and cannot be known at build time, so the system-wide default is
  # the only deterministic place — MEASURED: with no user file present, this is what pcmanfm uses.
  WP=/etc/xdg/pcmanfm/default/desktop-items-0.conf
  WALL=/usr/share/rpd-wallpaper/fjord.jpg
  # Check the IMAGE, not just the config line: a grep that only confirms the string we just wrote
  # proves nothing about whether the desktop can render it, and a missing file yields a blank
  # background on a build that reported success. Both misses are logged rather than fatal —
  # cosmetics must not fail an image build.
  if [ ! -f "$WALL" ]; then
    say "wallpaper SKIPPED: $WALL not present in this base"
  elif [ ! -f "$WP" ]; then
    say "wallpaper SKIPPED: $WP not present in this base (pcmanfm defaults moved?)"
  else
    sed -i "s#^wallpaper=.*#wallpaper=$WALL#" "$WP"
    grep -q "^wallpaper=$WALL\$" "$WP" || die "wallpaper line not applied to $WP"
    say "wallpaper default set to $WALL"
  fi

  # Desktop launchers. The README target is the SELF-HOSTED source LHPC maintains and self-update
  # keeps current — not the build-time clone, which is removed below and would go stale anyway.
  # INSTALLED_ROOT is the real checkout provisioning already located (and took the provenance SHA
  # from) — reuse it rather than restating the layout, so the launcher cannot drift from it.
  README="$INSTALLED_ROOT/README.md"
  [ -f "$README" ] || die "self-hosted README not found at $README — refusing to ship a launcher that opens nothing"
  DESK="/home/$OPERATOR_USER/Desktop"; mkdir -p "$DESK"
  cat > "$DESK/lhpc-webgui.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=LHPC WebGUI
Comment=LoRaHAM Pi Control web console
Exec=xdg-open https://127.0.0.1:${CONSOLE_PORT:-8443}
Icon=network-server
Terminal=false
Categories=Network;
EOF
  cat > "$DESK/lhpc-readme.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=README
Comment=LoRaHAM Pi Control README
Exec=mdview $README
Icon=text-x-generic
Terminal=false
Categories=Documentation;
EOF
  chmod 0755 "$DESK"/lhpc-webgui.desktop "$DESK"/lhpc-readme.desktop

  # Open .md files with mdview.
  ini_set "/home/$OPERATOR_USER/.config/mimeapps.list" "Default Applications" text/markdown   mdview.desktop
  ini_set "/home/$OPERATOR_USER/.config/mimeapps.list" "Default Applications" text/x-markdown mdview.desktop

  # Own exactly what this block created — ini_set/mkdir ran as root. A blanket `chown -R` over
  # the whole of .config would also sweep up lhpc's user units, which is breadth with no purpose.
  chown -R "$OPERATOR_USER:$OPERATOR_USER" "$DESK" "/home/$OPERATOR_USER/.config/libfm"
  chown "$OPERATOR_USER:$OPERATOR_USER" "/home/$OPERATOR_USER/.config" \
                                        "/home/$OPERATOR_USER/.config/mimeapps.list"
  say "desktop conveniences installed"
fi

# ---- 9c. drop the build-time LHPC clone ------------------------------------
# $CLONE existed only to run bootstrap-deps.sh and install.sh, both of which have succeeded by now
# (this script dies otherwise). Nothing reads it afterwards — LHPC self-hosts its own source under
# the runtime root, and every managed user unit's WorkingDirectory points there. Left in place it
# is ~8 MB of image plus a SECOND copy of the sources that goes stale the first time self-update
# runs, which is a trap for anyone who opens it expecting the installed version.
if [ -d "$CLONE" ]; then
  say "removing build-time clone $CLONE (LHPC self-hosts its source under the runtime root)"
  rm -rf "$CLONE"
fi

# ---- 9d. Desktop image slimming (BUILD-ONLY) -------------------------------
# Removes optional applications and unused localisation/wallpaper data so the released Desktop
# .img.xz keeps room under the 2 GiB release cap. Runs HERE — after every installation step and
# before the dpkg gate below. Fail-soft BEFORE it removes anything: a target that moved, vanished
# or grew a dependant is a warning and that group ships intact. Fail-CLOSED after: see below.
# Nothing persistent is installed; build.sh deletes the script and its list again at disarm.
# Lite is untouched by design.
if [ -x /usr/local/sbin/lhpc-slim ]; then
  say "image slimming (variant=$VARIANT)"
  # Non-zero is slimming's DELIBERATE answer to a failure past its mutation boundary: some of a
  # group may already be gone, so the image cannot be described and must not be published.
  /usr/local/sbin/lhpc-slim "$VARIANT" || die "image slimming failed after it began mutating — see /var/log/lhpc-slim.log"
fi

# ---- 10. remove build-time holds; fail closed on a broken dpkg state -------
# The kernel/boot holds were only to survive in-container initramfs generation. Remove them so
# the released device can update those packages (the operator's `apt full-upgrade` must not be
# silently blocked). We keep the base kernel VERSION (we didn't upgrade it here), but unblock it.
if [ -n "${hold_pkgs:-}" ]; then
  # shellcheck disable=SC2086
  apt-mark unhold $hold_pkgs >/dev/null 2>&1 || true
fi
still="$(apt-mark showhold 2>/dev/null | tr '\n' ' ')"
for p in ${hold_pkgs:-}; do
  case " $still " in *" $p "*) die "build-time hold not removed: $p" ;; esac
done
dpkg --configure -a
audit="$(dpkg --audit 2>&1 || true)"; [ -z "$audit" ] || die "dpkg --audit reports unresolved package state: $audit"
say "no holds remain; dpkg audit clean"

# ---- 11. provenance --------------------------------------------------------
mkdir -p /etc /var/lib/lhpc
LHPC_VER="$(as_op "$LHPC_BIN" --version 2>/dev/null | head -1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' || echo unknown)"
PKG_MANIFEST=/var/lib/lhpc/packages.manifest
# `dpkg-query -W` lists every package dpkg KNOWS ABOUT, including `rc` — removed, config files
# kept. apt REMOVES rather than purges when it resolves a conflict, so a package it took out
# stays in the database and this file reported it as if it were installed. That made published
# release evidence overstate the image: v0.6.0's list showed BOTH chrony and systemd-timesyncd,
# which cannot be co-installed at all (both Provides/Conflicts/Replaces time-daemon).
# Measured 2026-09-15 in a debian:trixie container: installing chrony prints
# "Removing systemd-timesyncd", leaves it `rc`, and the old format string still listed it.
# Filter on the installed state. Purged packages were always absent, which is why slimming's own
# targets looked correct and hid this.
dpkg-query -W -f='${db:Status-Abbrev} ${binary:Package} ${Version}\n' \
  | awk '$1=="ii" {print $2, $3}' | sort > "$PKG_MANIFEST"
[ -s "$PKG_MANIFEST" ] || die "package manifest is empty"
PKG_COUNT="$(wc -l < "$PKG_MANIFEST")"
PKG_SHA="$(sha256sum "$PKG_MANIFEST" 2>/dev/null | awk '{print $1}')"
COMP_SHA="$(sha256sum /var/log/lhpc-versions.log 2>/dev/null | awk '{print $1}')"
BUILT_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
{
  printf '{\n'
  printf '  "variant": "%s",\n' "$VARIANT"
  printf '  "lhpc_commit": "%s",\n' "$INSTALLED_SHA"
  printf '  "lhpc_version": "%s",\n' "$LHPC_VER"
  printf '  "base_url": "%s",\n' "${BASE_URL:-}"
  printf '  "base_sha256": "%s",\n' "${BASE_SHA256:-}"
  printf '  "package_count": %s,\n' "${PKG_COUNT:-0}"
  printf '  "package_manifest_sha256": "%s",\n' "${PKG_SHA:-}"
  printf '  "component_report_sha256": "%s",\n' "${COMP_SHA:-}"
  printf '  "image_build_commit": "%s",\n' "${IMAGE_BUILD_COMMIT:-}"
  printf '  "built_at": "%s",\n' "$BUILT_AT"
  printf '  "workflow_run_id": "%s"\n' "${WORKFLOW_RUN_ID:-}"
  printf '}\n'
} > /etc/lhpc-image.json
# copy the full package manifest + component report where build.sh collects logs (so they reach
# the workflow artifact / release, not only inside the image).
cp "$PKG_MANIFEST" /var/log/lhpc-packages.log 2>/dev/null || true

# ---- 12. done --------------------------------------------------------------
touch /var/lib/lhpc/.provisioned
say "PROVISIONED OK (variant=$VARIANT lhpc=$INSTALLED_SHA pkgs=$PKG_COUNT)"
