#!/usr/bin/env bash
# loraham-images — CI-only Gate A2 assertions, run INSIDE the throwaway container.
# Mode from /etc/lhpc-gate-mode: "firstboot" (after first boot) | "cold" (steady-state reboot).
# Writes PASS or "FAIL: <reason>" to /var/lib/lhpc/gate-a2.result, then the unit powers off.
set -o pipefail
LOG=/var/log/lhpc-ci-assert.log; exec > >(tee -a "$LOG") 2>&1
RESULT=/var/lib/lhpc/gate-a2.result; mkdir -p /var/lib/lhpc
MODE="$(cat /etc/lhpc-gate-mode 2>/dev/null || echo firstboot)"

# shellcheck disable=SC1091
. /etc/lhpc/image.env 2>/dev/null || true
. /etc/lhpc/onboarding-defaults.env 2>/dev/null || true
OP="${OPERATOR_USER:-lhpc}"; UID_OP="$(id -u "$OP" 2>/dev/null || echo 1000)"
XRD="/run/user/$UID_OP"; PORT="${CONSOLE_PORT:-8443}"
LHPC="/home/$OP/.local/bin/lhpc"; [ -x "$LHPC" ] || LHPC="$(command -v lhpc || echo lhpc)"
RUNTIME="/home/$OP/loraham-pi-control"   # assigned HERE, before any use (was used-before-assign)
as_op(){ runuser -u "$OP" -- env -u INVOCATION_ID HOME="/home/$OP" USER="$OP" LOGNAME="$OP" \
   XDG_RUNTIME_DIR="$XRD" DBUS_SESSION_BUS_ADDRESS="unix:path=$XRD/bus" \
   PATH="/home/$OP/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" "$@"; }

fail(){ echo "FAIL: $*"; echo "FAIL: $*" > "$RESULT"; exit 0; }
ok(){ echo "  ok: $*"; }
# row_bad ROW REASON: note a failed row; a block that checks every row fails once with the list.
ROWS=""; WHY=""
row_bad(){ case " $ROWS " in *" $1 "*) ;; *) ROWS="${ROWS:+$ROWS }$1" ;; esac; WHY="${WHY:+$WHY; }$1 $2"; }

echo "=== ci-assert mode=$MODE variant=${VARIANT:-?} ==="

# Wait for first boot to COMPLETE (its durable marker). We cannot gate on
# is-system-running==running: this unit is part of the boot transaction, so the target isn't
# "running" until this unit finishes.
for _ in $(seq 1 150); do [ -f /var/lib/lhpc/.firstboot-done ] && break; sleep 2; done
if [ ! -f /var/lib/lhpc/.firstboot-done ]; then
  echo "  firstboot did NOT complete; log tail:"; tail -25 /var/log/lhpc-firstboot.log 2>/dev/null
  fail "firstboot did not complete (.firstboot-done missing)"
fi
ok "firstboot completed (state=$(systemctl is-system-running 2>/dev/null || echo '?'))"

# First boot renders the firewall apply script as root with this code (step_firewall); it must be
# root's alone, or the operator account could change what root runs.
FWDIR=/usr/local/lib/lhpc-firstboot
[ -f "$FWDIR/lhpc_fw/firewall.py" ] || fail "first-boot firewall renderer: $FWDIR/lhpc_fw/firewall.py missing"
fwbad="$(find "$FWDIR" \( ! -user 0 -o ! -group 0 -o -perm /022 \) -printf '%p ')"
[ -z "$fwbad" ] || fail "first-boot firewall renderer not root-only: $fwbad"
ok "first-boot firewall renderer is root-owned, not group/other-writable"

# user manager + web units
for _ in $(seq 1 30); do [ -S "$XRD/bus" ] && break; sleep 1; done
[ -S "$XRD/bus" ] || fail "operator user bus absent"
systemctl is-active "user@$UID_OP.service" >/dev/null 2>&1 && ok "user manager active" || fail "user manager not active"
# wait for BOTH user units (nginx has ExecStartPre + Restart=on-failure, so it can lag lhpc-web,
# especially on the heavier Desktop cold boot)
for _ in $(seq 1 45); do as_op systemctl --user is-active lhpc-web.service   >/dev/null 2>&1 && break; sleep 2; done
for _ in $(seq 1 45); do as_op systemctl --user is-active lhpc-nginx.service >/dev/null 2>&1 && break; sleep 2; done
as_op systemctl --user is-active lhpc-web.service >/dev/null 2>&1 \
  || { as_op systemctl --user status lhpc-web.service --no-pager 2>&1 | tail -20; fail "lhpc-web user unit not active"; }
as_op systemctl --user is-active lhpc-nginx.service >/dev/null 2>&1 \
  || { as_op systemctl --user status lhpc-nginx.service --no-pager 2>&1 | tail -20; fail "lhpc-nginx user unit not active"; }
ok "web + nginx user units active"

# pc-headless: no Pi-variant state on a pc image. Runs before every variant branch below, so a wrong
# Pi branch cannot fail first; after the unit waits above, because P4/P5 read the live console.
# Every row is checked and the block fails once with the list of failed rows, so a kill on the
# Gate A2 copy shows exactly its own rows (PARTC plan K1-K8).
if [ "${PLATFORM:-pi}" = pc ]; then
  # path_state P: present | absent | unknown (an ancestor it cannot search, or an ancestor link it cannot
  # resolve: unread is not absent). The only file test of this block (tests/static.sh holds the rest to it).
  path_state(){ local p=$1
    if [ -e "$p" ] || [ -L "$p" ]; then echo present; return; fi
    while p=${p%/*}; [ -n "$p" ] && ! [ -e "$p" ] && ! [ -L "$p" ]; do :; done
    if [ -L "$p" ] && ! [ -e "$p" ]; then echo unknown; return; fi
    if [ ! -d "${p:-/}" ] || [ -x "${p:-/}" ]; then echo absent; else echo unknown; fi; }
  # need_absent ROW PATH WHAT: a row when WHAT is present or cannot be checked
  need_absent(){ case $(path_state "$2") in absent) ;; present) row_bad "$1" "$3 present" ;;
    *) row_bad "$1" "cannot check $3 ($2)" ;; esac; }
  # P1 no AP profile, no Wi-Fi panel polkit rule (LHPC bootstrap-deps writes it unless --no-network-controls)
  grep -qsx 'id=lhpc-ap' /etc/NetworkManager/system-connections/* && row_bad P1 "NM profile lhpc-ap present"
  need_absent P1 /etc/polkit-1/rules.d/49-lhpc-network.rules "Wi-Fi panel polkit rule"
  # P2 no desktop-only packages: rc 0 passes only dpkg state not-installed or config-files (removed, its
  # configuration left); dpkg-query rc 1 = no such package; any other rc = it cannot tell
  for p in python3-markdown libnss3-tools; do
    rc=0; st="$(dpkg-query -W -f='${db:Status-Status}' "$p" 2>/dev/null)" || rc=$?
    case $rc in
      0) case $st in
           not-installed|config-files) ;;
           *) row_bad P2 "$p dpkg state ${st:-<empty>}" ;;
         esac ;;
      1) ;;
      *) row_bad P2 "cannot query $p (dpkg-query rc $rc)" ;;
    esac
  done
  # P3 no desktop or slim files
  for f in /etc/xdg/labwc /usr/local/bin/mdview /usr/share/applications/mdview.desktop /usr/local/sbin/lhpc-slim; do
    need_absent P3 "$f" "$f"
  done
  # P4 the console certificate names no AP address
  san="$(openssl s_client -connect "127.0.0.1:$PORT" </dev/null 2>/dev/null \
    | openssl x509 -noout -ext subjectAltName 2>/dev/null || true)"
  [ -n "$san" ] || row_bad P4 "no console certificate read on 127.0.0.1:$PORT"
  printf '%s\n' "$san" | tr ',' '\n' | sed 's/^ *//' | grep -qxF "IP Address:${AP_ADDR:-10.42.0.1}" \
    && row_bad P4 "console certificate names the AP address ${AP_ADDR:-10.42.0.1}"
  # P5 the console listens on loopback only
  listen="$(ss -H -tln "sport = :$PORT" 2>/dev/null | awk '{print $4}')"
  [ -n "$listen" ] || row_bad P5 "nothing listens on :$PORT"
  printf '%s\n' "$listen" | grep -qv -E '^(127\.0\.0\.1|\[::1\]):' \
    && row_bad P5 "console listens beyond loopback: ${listen//$'\n'/ }"
  # P6 no NetworkManager profile of any kind: pc's network is networkd/netplan (and P7 fails on nmcli), so any
  # entry in the three keyfile directories of nm-settings-keyfile(5) is a row, and so is a directory it cannot
  # reach or list (unread is not "no profile"). `ls -b`: a name made of a newline still prints.
  for d in /etc/NetworkManager/system-connections /usr/lib/NetworkManager/system-connections \
      /run/NetworkManager/system-connections; do
    case $(path_state "$d") in
      absent) ;;
      unknown) row_bad P6 "cannot reach $d" ;;
      *) rc=0; names="$(ls -Ab -- "$d")" || rc=$?
        if [ "$rc" != 0 ]; then row_bad P6 "cannot list $d"
        elif [ -n "$names" ]; then row_bad P6 "NetworkManager profile dir entries in $d: ${names//$'\n'/ }"; fi ;;
    esac
  done
  # P7 no NetworkManager client: pc reaches a lost box over its wired LAN; with nmcli present the AP rows
  # and the B1 radio kills must be re-measured
  command -v nmcli >/dev/null 2>&1 && row_bad P7 "nmcli present: re-measure the AP rows and the B1 radio kills"
  [ -z "$ROWS" ] || fail "pc rows failed: $ROWS ($WHY)"
  ok "pc P1-P7: no AP profile or rule, no desktop packages or files, console loopback-only without an AP address, no nmcli"
fi

# healthz + web GUI reachable
if [ "${VARIANT:-lite}" = "lite" ]; then ADDR="10.42.0.1"; else ADDR="127.0.0.1"; fi
HZ="https://$ADDR:$PORT/healthz"
for _ in $(seq 1 30); do curl -fsSk --max-time 5 "$HZ" | grep -q '"status"' && break; sleep 2; done
curl -fsSk --max-time 5 "$HZ" | grep -q '"status"' || fail "/healthz did not answer at $HZ"
ok "/healthz answers ($ADDR)"
curl -fsSk --max-time 5 "https://$ADDR:$PORT/" | grep -qiE '<html|lhpc|console' || fail "web GUI did not load at $ADDR"
ok "web GUI loads"

# Stack web proxies: a fresh image proxies NO stack page (pages are per radio since LHPC 0.14.0
# and the image ships no radio list, asserted below). Probe the RENDERED nginx config, not
# `webserver status`, which never prints a proxy port: every `listen <bind>:<port>` line
# (lhpc/core/webserver.py) must be the console's own port. step_console's apply promotes the
# config, so the conf is the evidence of what is both configured AND applied.
[ -z "${PROXY_STACKS:-}" ] || fail "PROXY_STACKS='$PROXY_STACKS' but the image ships no radio list, so no page can be proxied"
nconf="$RUNTIME/config/nginx/lhpc.conf"
[ -f "$nconf" ] || fail "rendered nginx config missing: $nconf"
extra=$(grep -oE "listen +[^ ;]+:[0-9]+" "$nconf" | grep -vE ":$PORT\$" || true)
[ -z "$extra" ] || fail "stack page proxy rendered on a fresh image: ${extra//$'\n'/ }"
ok "no stack page proxied (console listener only)"

# SSH policy: driven by SSH_ENABLE, not by variant. Both images now ship recovery SSH on ALL
# interfaces — a wired/AP recovery path must survive a first-boot failure (an AP-only bind
# previously locked the operator out). Keep this following the knob so a policy change here
# cannot leave CI asserting the old posture.
listeners="$(ss -H -tlnp 'sport = :22' 2>/dev/null | awk '{print $4}')"
if [ "${SSH_ENABLE:-off}" = "on" ]; then
  echo "$listeners" | grep -qE '(^0\.0\.0\.0:22$|^\*:22$|^\[::\]:22$)' \
    || fail "SSH_ENABLE=on but sshd is not listening on all interfaces (got: ${listeners:-none})"
  ok "recovery sshd on all interfaces"
else
  [ -z "$listeners" ] || fail "SSH_ENABLE!=on, but port 22 listens: $listeners"
  ok "sshd off (SSH_ENABLE!=on)"
fi

# no hardware + no stack running + daemon start refused. LHPC 0.14 strings: status names the
# absent hardware list (lhpc/core/radio_start.py NO_LIST_TEXT); a bare `stack start daemon` with no
# radio is refused by lhpc/core/instances.py parse_instance; a stack line reads `[id] Name  (state)`
# (lhpc/core/services.py status, states from lhpc/core/model.py RunState).
as_op "$LHPC" status > /tmp/st.txt 2>&1 || true
grep -qF 'No hardware list' /tmp/st.txt || fail "status does not report the absent hardware list: $(head -3 /tmp/st.txt)"
ok "no hardware list"
out="$(as_op "$LHPC" stack start daemon --yes 2>&1 || true)"
echo "$out" | grep -qF 'can run on no enabled radio of the hardware list' \
  || fail "daemon start was NOT refused for want of hardware: $out"
ok "daemon start refused (no hardware)"
# make sure nothing actually started
grep -E '\[[a-z0-9_-]+\] .*\((running|degraded)\)' /tmp/st.txt && fail "a stack is running"
as_op "$LHPC" status 2>&1 | grep -E '\[[a-z0-9_-]+\] .*\((running|degraded)\)' && fail "a stack is running"
ok "no stack running"

# sole operator user — the base 'pi' placeholder must have been removed
others="$(getent passwd | awk -F: -v op="$OP" '$3>=1000 && $3<65534 && $1!=op {print $1"("$3")"}' | tr '\n' ' ')"
[ -z "$others" ] || fail "unexpected normal user(s) besides $OP: $others"
ok "sole operator user: $OP"

# callsign unset/default (empty or N0CALL) — read from the operator config. A missing local.toml
# means no operator callsign was ever set = default (pass); a missing RUNTIME dir is a real fault.
[ -d "$RUNTIME" ] || fail "runtime root $RUNTIME not found"
cs="$(grep -iE '^[[:space:]]*callsign[[:space:]]*=' "$RUNTIME/config/local.toml" 2>/dev/null | head -1 | sed -E 's/.*=[[:space:]]*//; s/["[:space:]]//g')"
if [ -z "$cs" ] || [ "$cs" = "N0CALL" ]; then ok "callsign unset/default (${cs:-empty})"; else fail "callsign is set to '$cs' (expected unset/N0CALL)"; fi

# fresh per-device PKI present
[ -s "$RUNTIME/config/tls/server/server.crt" ] && [ -s "$RUNTIME/config/tls/server/server.key" ] \
  || fail "device PKI (server cert/key) missing after firstboot"
ok "fresh device PKI present"

# fresh per-device web session key: the seal empties config/secrets/, so a key here was made by this
# boot's console (48 random bytes, 0600, owned by the operator), never one shared by every card
SESSION_KEY="$RUNTIME/config/secrets/web_session.key"
[ -s "$SESSION_KEY" ] && [ "$(stat -c %s "$SESSION_KEY")" -ge 48 ] \
  && [ "$(stat -c %a "$SESSION_KEY")" = 600 ] && [ "$(stat -c %U "$SESSION_KEY")" = "$OP" ] \
  || fail "web session key missing after first boot (or not 0600 / >= 48 bytes / owned by $OP): $SESSION_KEY"
ok "fresh web session key present"

# keyboard: the configured layout actually reached /etc/default/keyboard. The base ships 'gb'
# while the image's other defaults are German, so this catches both a step that silently did
# nothing and a step that wrote something other than what was configured.
KB_WANT="${KEYBOARD:-gb}"
grep -q "^XKBLAYOUT=\"$KB_WANT\"\$" /etc/default/keyboard \
  || fail "keyboard: /etc/default/keyboard does not carry XKBLAYOUT=\"$KB_WANT\" ($(grep -m1 '^XKBLAYOUT=' /etc/default/keyboard 2>/dev/null || echo 'file missing'))"
ok "keyboard layout applied ($KB_WANT)"
# Multi-layout configs need a way to reach the alternate; a single layout must NOT get a toggle.
case "$KB_WANT" in
  *,*) grep -q '^XKBOPTIONS="grp:alt_shift_toggle"$' /etc/default/keyboard \
         || fail "keyboard: multi-layout '$KB_WANT' has no group toggle" ;;
  *)   grep -q '^XKBOPTIONS=""$' /etc/default/keyboard \
         || fail "keyboard: single layout '$KB_WANT' should carry no XKBOPTIONS" ;;
esac
ok "keyboard toggle matches the layout count"
if [ "${VARIANT:-}" = desktop ]; then
  # This asserts the CONFIG only — that the three files carry the layout. The typing proof is a
  # hardware step (press `y`, get `z`), done separately and passed. If you repeat that proof, do it
  # at a keyboard physically attached to the Pi: over VNC, wayvnc injects through its own virtual
  # keyboard with its own layout, so a correct configuration looks broken.
  for _f in /etc/xdg/labwc/environment /etc/xdg/labwc-greeter/environment "/home/$OP/.config/labwc/environment"; do
    grep -q "^XKB_DEFAULT_LAYOUT=$KB_WANT\$" "$_f" 2>/dev/null \
      || fail "keyboard: $_f does not carry XKB_DEFAULT_LAYOUT=$KB_WANT (desktop session would stay on the base layout)"
  done
  ok "labwc session/greeter/user keymaps applied"
  # Browser CA trust is best-effort inside firstboot (it must never block a boot), so it needs an
  # assertion OUT HERE or a silent skip would ship with every gate green. Exact nickname lookup in
  # the exact database — not `certutil -L | grep`, which would pass on some other certificate.
  NSSDB="/home/$OP/.local/share/pki/nssdb"
  runuser -u "$OP" -- certutil -d "sql:$NSSDB" -L -n "LHPC Server TLS CA" >/dev/null 2>&1 \
    || fail "console CA not trusted in $NSSDB — Chromium would show a certificate interstitial"
  ok "console CA trusted in the operator's NSS store"
fi

if [ "$MODE" = firstboot ]; then
  [ -f /var/lib/lhpc/.firstboot-done ] || fail "firstboot did not complete (.firstboot-done missing)"
  ok "firstboot completed"
  # idempotent re-invoke
  LHPC_FIRSTBOOT_CI=1 /usr/local/sbin/lhpc-firstboot || fail "firstboot re-invoke failed (not idempotent)"
  [ -f /var/lib/lhpc/.firstboot-done ] || fail "firstboot-done vanished on re-invoke"
  ok "firstboot idempotent on re-invoke"
  # swap transaction fixture — prove the mechanics on a controlled path. swapon is a host
  # resource the kernel refuses inside nspawn even with caps; that half is Gate B.
  T=/var/swap.citest
  fallocate -l 8M "$T" 2>/dev/null || dd if=/dev/zero of="$T" bs=1M count=8 status=none
  chmod 0600 "$T"
  mkswap "$T" >/dev/null || fail "swap fixture: mkswap failed"
  [ "$(stat -c '%a' "$T")" = 600 ] || fail "swap fixture: wrong mode"
  if swapon "$T" 2>/dev/null; then
    grep -q "^$T " /proc/swaps && ok "swap fixture incl live swapon" || fail "swap fixture: not in /proc/swaps"
    swapoff "$T"
  else
    ok "swap fixture: allocate+mkswap+mode ok (live swapon host-restricted in nspawn -> Gate B)"
  fi
  rm -f "$T"
else
  # cold-reboot steady state
  [ -f /var/lib/lhpc/.firstboot-done ] || fail "firstboot-done missing on cold reboot"
  systemctl is-active lhpc-firstboot.service 2>/dev/null | grep -qx active && fail "firstboot re-ran on cold boot"
  ok "firstboot stays disabled"
  # The persistent journal (overlay 90-lhpc-persistent.conf): the first gate boot is still readable
  # after the cold reboot. -D reads every machine-id directory (nspawn may give each boot of the copy
  # another id; `--list-boots` does not take --merge) and skips a truncated file instead of failing.
  # Only boot rows count (index, then the 32-hex boot id): a warning naming a machine-id directory
  # must not. journalctl's own output is kept for the failure message.
  bl="$(journalctl -D /var/log/journal --list-boots --no-pager 2>&1 || true)"
  nb="$(printf '%s\n' "$bl" | grep -cE '^ *-?[0-9]+ [0-9a-f]{32} ' || true)"
  [ "${nb:-0}" -ge 2 ] || fail "the journal lists ${nb:-0} boot(s) after the cold reboot (persistent: want >= 2): $(printf '%s' "$bl" | tail -3 | tr '\n' ' ')"
  ok "journal persistent: $nb boots listed"
  if [ "${VARIANT:-lite}" = "lite" ]; then
    ac="$(nmcli -g connection.autoconnect connection show lhpc-ap 2>/dev/null || echo '')"
    [ "$ac" = "yes" ] || fail "AP profile autoconnect != yes (got '$ac')"
    ip -4 addr show | grep -q 'inet 10.42.0.1/' || fail "10.42.0.1 not owned on cold boot"
    ok "AP profile autoconnect + 10.42.0.1 owned"
  fi
fi

# ---- the Desktop slimming took nothing the desktop needs (builder/slim.sh) -----------------
# Slimming removes optional applications, message catalogues, Chromium UI translations and
# wallpapers. What it must never do is orphan a reference or take a desktop component with it.
# This is the non-graphical half of that proof, measured on the real sealed image; whether the
# session actually DRAWS is Gate B, on hardware.
# Every check here is written so that UPSTREAM moving something cannot fail the build — that is
# the fail-soft contract, and a gate that inverted it would be worse than no gate. A check fires
# only when the thing still exists and the piece we promised to keep is the piece that is gone.
if [ "${VARIANT:-lite}" = "desktop" ]; then
  # COMPOSITION requirement, not a slimming check: each of these is the reason a purge was safe.
  # chromium is why firefox goes, wayvnc is why realvnc-vnc-server goes, and lightdm and labwc are
  # the session that the wallpaper below is a background for. If a future base drops one of them,
  # the corresponding removal stops being safe and someone has to decide what the image is — so
  # failing here is the point, and it is a product decision rather than upstream drift costing a
  # saving.
  for p in chromium chromium-common lightdm labwc wayvnc; do
    [ "$(dpkg-query -W -f='${db:Status-Status}' "$p" 2>/dev/null)" = installed ] \
      || fail "Desktop composition: $p is not installed, so a slimming purge that relies on it is unsafe"
  done
  ok "desktop composition intact (chromium, lightdm, labwc, wayvnc)"
  # browser-choice registers x-www-browser too (priority 10 vs Chromium's 90): Chromium must stay the default
  [ "$(update-alternatives --query x-www-browser 2>/dev/null | sed -n 's/^Value: //p')" = /usr/bin/chromium ] \
    || fail "Desktop: the default browser (x-www-browser) is not Chromium"
  ok "default browser is Chromium (x-www-browser)"

  # Deliberately NOT asserted here: that the Chromium and message-catalogue keep sets still exist.
  # A base that renames or drops de.pak makes slim.sh mark that group STALE and prune nothing, and
  # the group then ships intact by design. A gate here cannot tell that apart from a prune that
  # ate its own keep set, and would turn "upstream drift costs savings" into "upstream drift kills
  # the build". slim.sh re-reads its anchors immediately after pruning instead, which is the only
  # place that knows whether pruning happened at all.

  # The assertion the wallpaper keep set exists for: every wallpaper /etc points at is still
  # there. Verified against the image, not against slim.sh's own reasoning about it.
  wp_missing=""
  while IFS= read -r w; do
    [ -n "$w" ] || continue
    [ -f "$w" ] || wp_missing="$wp_missing $w"
  done < <(grep -rhsoE '/usr/share/rpd-wallpaper/[A-Za-z0-9_.-]+\.(jpg|jpeg|png)' /etc 2>/dev/null | sort -u)
  [ -z "$wp_missing" ] || fail "slimming orphaned a wallpaper reference in /etc:$wp_missing"
  ok "every wallpaper referenced from /etc exists"

  # Evidence only, deliberately NOT a failure: a group that was SKIPPED on collateral or went
  # STALE is supposed to ship intact, so a still-present target is the contract working.
  for p in rpi-userguide rpi-imager firefox realvnc-vnc-server thonny python3-mypy mypy \
           pocketsphinx-en-us; do
    if [ "$(dpkg-query -W -f='${db:Status-Status}' "$p" 2>/dev/null)" = installed ]; then
      echo "  note: slim target still installed (group stale or skipped): $p"
    fi
  done
  ok "slimming purge targets recorded"
fi

# no failed units — beyond known hardware/host units that cannot run in nspawn (Gate B, not here)
raw_failed="$(systemctl --failed --no-legend --plain 2>/dev/null | awk '{print $1}')"
echo "  raw failed units: $(echo "$raw_failed" | tr '\n' ' ')"
real_failed=""
for u in $raw_failed; do
  case "$u" in
    apparmor.service|systemd-remount-fs.service|systemd-modules-load.service|\
    systemd-firstboot.service|fake-hwclock.service|e2scrub_reap.service|\
    rpi-eeprom-update.service|raspi-firmware.service|raspi-config.service|\
    rpi-resize*.service|rpi-set-swap*.service|rpi-setup-loop*.service|\
    systemd-zram-setup@*.service|dev-zram*.swap|*var-swap*.service|\
    *wait-online*|systemd-networkd*.service|ModemManager.service|userconfig.service)
      continue ;;
    *) real_failed="$real_failed $u" ;;
  esac
done
real_failed="$(echo "$real_failed" | xargs || true)"
[ -z "$real_failed" ] || fail "failed units (beyond container/hardware noise): $real_failed"
ok "no failed units beyond known container/hardware noise"

echo "PASS"; echo "PASS" > "$RESULT"
