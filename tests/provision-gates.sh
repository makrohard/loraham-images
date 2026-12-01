#!/usr/bin/env bash
# provision.sh's headless gates (is_headless, dryrun_gate, gui_leak_gate), per variant env. The REAL block is
# extracted from builder/provision.sh and sourced with stub say/die; dpkg is a stub first on PATH. A headless
# variant (BOOTSTRAP_GUI empty: lite, pc-headless) fails on any dry-run error and on an installed GUI package; a
# GUI variant (desktop) may meet exit 6 and is not leak-checked. Nothing is installed; no root.
# EXIT: 0 = all cases passed, 1 = a failure.
# shellcheck disable=SC2016  # the child shells expand their own variables
set -o nounset -o pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1
fails=0
ok(){ echo "  ok: $1"; }
bad(){ echo "  FAIL: $1"; fails=1; }

T="$(mktemp -d "${TMPDIR:-/tmp}/provision-gates.XXXXXX")"
trap 'rm -rf "$T"' EXIT
awk '/^# ---- headless gates/{p=1} /^# ---- end headless gates/{exit} p{print}' builder/provision.sh > "$T/gates.sh"
grep -q '^gui_leak_gate()' "$T/gates.sh" && grep -q '^dryrun_gate()' "$T/gates.sh" \
  || { echo "could not extract the headless gates from builder/provision.sh"; exit 1; }
mkdir -p "$T/bin"
printf '#!/bin/sh\ncat "$DPKG_LIST"\n' > "$T/bin/dpkg"; chmod +x "$T/bin/dpkg"
printf 'ii  bash 5.2 amd64 GNU Bourne Again SHell\nii  openssh-server 1:10 amd64 ssh server\n' > "$T/clean.list"
printf 'ii  bash 5.2 amd64 GNU Bourne Again SHell\nii  xserver-xorg-core:amd64 2:21 amd64 Xorg X server\n' > "$T/gui.list"

# --norc: no ~/.bashrc (bash reads it when stdin is a socket) can put a PATH entry before the dpkg stub.
# $1 = variant (its config/<variant>.env gives BOOTSTRAP_GUI), $2 = shell code -> "PASS" or "DIED"
gate(){
  env -i PATH="$T/bin:$PATH" V="$1" G="$T/gates.sh" CODE="$2" DPKG_LIST="${3:-$T/clean.list}" bash --norc -c '
    . builder/lib.sh; load_env "config/$V.env"; VARIANT="$V"
    say(){ :; }; die(){ exit 3; }
    . "$G"
    eval "$CODE" && echo PASS' 2>/dev/null || echo DIED
}

echo "== is_headless: BOOTSTRAP_GUI empty = headless =="
for c in "lite PASS" "desktop DIED" "pc-headless PASS"; do
  read -r v want <<<"$c"; got="$(gate "$v" is_headless)"
  [ "$got" = "$want" ] && ok "$v -> $got" || bad "$v is_headless: want $want, got $got"
done

echo "== dryrun_gate: a headless variant dies on any nonzero, a GUI variant tolerates only exit 6 =="
for c in "lite 0 PASS" "lite 5 DIED" "lite 6 DIED" "desktop 0 PASS" "desktop 6 PASS" "desktop 5 DIED" \
         "pc-headless 0 PASS" "pc-headless 5 DIED" "pc-headless 6 DIED"; do
  read -r v rc want <<<"$c"; got="$(gate "$v" "dryrun_gate $rc")"
  [ "$got" = "$want" ] && ok "$v rc=$rc -> $got" || bad "$v dryrun_gate $rc: want $want, got $got"
done

echo "== gui_leak_gate: an installed GUI package dies on a headless variant only =="
for c in "lite clean PASS" "lite gui DIED" "desktop gui PASS" "pc-headless clean PASS" "pc-headless gui DIED"; do
  read -r v list want <<<"$c"; got="$(gate "$v" gui_leak_gate "$T/$list.list")"
  [ "$got" = "$want" ] && ok "$v $list list -> $got" || bad "$v gui_leak_gate ($list list): want $want, got $got"
done

echo "== call sites: provision.sh calls both gates once, unconditionally, at column 0, in their place =="
# A guard (an if-wrap or `[ ... ] &&`) changes or indents the line, so it no longer matches.
line_of(){ grep -n -x -- "$1" builder/provision.sh | cut -d: -f1; }
dr="$(line_of 'bash "$BOOT" --dry-run $NETFLAG > /var/log/bootstrap-dryrun.log 2>&1 || dry_rc=$?')"
dg="$(line_of 'dryrun_gate "$dry_rc"')"; real="$(line_of 'bash "$BOOT" --spi-mode soft-cs --operator-user "$OPERATOR_USER" --no-swapfile $BOOTSTRAP_GUI $NETFLAG')"
inst="$(line_of 'say "install.sh (documented path) as $OPERATOR_USER"')"; lg="$(line_of 'gui_leak_gate')"
[ "$(wc -w <<<"$dg")" = 1 ] && [ "$(wc -w <<<"$dr")" = 1 ] && [ "$(wc -w <<<"$real")" = 1 ] \
  && [ "$dg" -gt "$dr" ] && [ "$dg" -lt "$real" ] \
  && ok "dryrun_gate \"\$dry_rc\" once, after the dry-run and before the real bootstrap (lines $dr -> $dg -> $real)" \
  || bad "dryrun_gate call site: dry-run at '$dr', gate at '$dg', real bootstrap at '$real'"
[ "$(wc -w <<<"$lg")" = 1 ] && [ "$(wc -w <<<"$inst")" = 1 ] && [ "$lg" -gt "$inst" ] \
  && ok "gui_leak_gate once, after install.sh (lines $inst -> $lg)" || bad "gui_leak_gate call site: install.sh at '$inst', gate at '$lg'"

echo "== desktop browser: the desktop block installs Chromium itself, fatal on failure, before slimming =="
# The Raspberry Pi OS desktop base no longer ships a browser; the image's own install line is what keeps Chromium.
# fixed-string match: these lines hold a trailing backslash and brackets
line_fixed(){ grep -n -x -F -- "$1" builder/provision.sh | cut -d: -f1; }
ap="$(line_fixed "  apt-get install -y --no-install-recommends chromium chromium-l10n rpi-chromium-mods upower notification-daemon \\")"
desk="$(line_fixed 'if [ "$VARIANT" = "desktop" ]; then')"
end="$(awk -v s="$desk" 'NR>s && /^fi$/{print NR; exit}' builder/provision.sh)"
slim="$(grep -nF '/usr/local/sbin/lhpc-slim "$VARIANT" || die' builder/provision.sh | cut -d: -f1)"
[ "$(wc -w <<<"$ap")" = 1 ] && [ "$(wc -w <<<"$desk")" = 1 ] && [ "$(wc -w <<<"$slim")" = 1 ] \
  && [ "$ap" -gt "$desk" ] && [ "$ap" -lt "$end" ] && [ "$ap" -lt "$slim" ] \
  && sed -n "$((ap + 1))p" builder/provision.sh | grep -q '^    || die "desktop browser' \
  && ok "chromium chromium-l10n rpi-chromium-mods upower notification-daemon installed once in the desktop block, || die, before slimming (lines $desk < $ap < $end, slim $slim)" \
  || bad "desktop browser install: line '$ap' (desktop block $desk-$end, slim at '$slim') or its || die is missing"

[ "$fails" -eq 0 ] || { echo "provision-gates tests FAILED"; exit 1; }
echo "provision-gates tests passed"
