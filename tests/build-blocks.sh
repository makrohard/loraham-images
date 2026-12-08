#!/usr/bin/env bash
# Run three REAL variant blocks of builder/build.sh against a scratch ROOT, once per config/<v>.env
# (loaded with lib.sh's load_env, as build.sh does): the Wi-Fi power-save drop-in, the desktop-only
# slim staging and the final-size line appended to the slim report. Each block is the column-0 `if`
# right before its anchor line, up to the next column-0 `fi`: picked by the anchor, not by the
# condition, so a changed condition is still run (and build.sh has two equal desktop `if` lines).
# The cut's line count is checked against the table first, so a cut that took a nested fi stops
# the test instead of testing half a block.
# Expected values come from the tables below, never from build.sh or the env files.
set -o errexit -o nounset -o pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
fails=0
ok(){ echo "  ok: $1"; }
bad(){ echo "  FAIL: $1"; fails=1; }
t(){ local what="$1"; shift; if "$@"; then ok "$what"; else bad "$what"; fi; }

# cut <name> <anchor text> <lines>: the column-0 `if` line right before the line holding the anchor
# (fixed string), up to the next column-0 `fi`, length checked.
cut_block(){
  local out="$TMP/$1.sh"
  awk -v b="$2" 'on { print; if ($0 == "fi") exit; next }
       prev ~ /^if / && index($0, b) { print prev; print; on = 1; next }
       { prev = $0 }' builder/build.sh > "$out"
  [ "$(wc -l < "$out")" = "$3" ] || { echo "  FAIL: block $1 is $(wc -l < "$out") lines, want $3 (moved or edited?)"; exit 1; }
}
# shellcheck disable=SC2016  # build.sh text, literally
cut_block powersave 'install -d -m0755 "$ROOT/etc/NetworkManager/conf.d"' 9
# shellcheck disable=SC2016
cut_block slimstage 'install -m0755 "$_here/slim.sh"' 4
# shellcheck disable=SC2016
cut_block report    'head_room=$(( CAP - sz ))' 22

# run <variant> <block>: a fresh scratch ROOT/OUT, the variant's env loaded the way build.sh loads it.
run(){
  rm -rf "$TMP/root" "$TMP/out"; mkdir -p "$TMP/root/usr/local/sbin" "$TMP/out"
  ( # shellcheck source=builder/lib.sh
    . builder/lib.sh
    load_env config/onboarding-defaults.env
    load_env "config/$1.env"
    # shellcheck disable=SC2034  # read by the cut blocks
    ROOT="$TMP/root" _here="$PWD/builder" sz=100 CAP=1000 FINAL="$TMP/out/x.img.xz" SLIM_REPORT="$TMP/report"
    # shellcheck disable=SC2317  # called by the report block
    warn(){ :; }
    # shellcheck disable=SC1090
    . "$TMP/$2.sh" ) > "$TMP/run.log" 2>&1 || { echo "  FAIL: block $2 on $1 exited non-zero:"; sed 's/^/    /' "$TMP/run.log"; exit 1; }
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

[ "$fails" -eq 0 ] || { echo "build-blocks tests FAILED"; exit 1; }
echo "build-blocks tests passed"
