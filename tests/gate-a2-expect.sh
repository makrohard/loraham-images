#!/usr/bin/env bash
# Run the REAL expect_ok of builder/gate-a2.sh (cut out by sed, the tests/stackweb.sh way) against
# the real builder/gate-a2-expect.txt and assert logs made here. The logs come from the table
# below, never from the expect file, so a changed expect line turns this test red.
set -o errexit -o nounset -o pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
fails=0
ok(){ echo "  ok: $1"; }
bad(){ echo "  FAIL: $1"; fails=1; }

log(){ printf '%s\n' "$*"; }
die(){ printf 'FATAL: %s\n' "$*"; exit 1; }
_here=builder
eval "$(sed -n '/^expect_ok(){/,/^}/p' builder/gate-a2.sh)"
declare -F expect_ok >/dev/null || { echo "  expect_ok not found in builder/gate-a2.sh"; exit 1; }

# want <variant> <mode>: the ok lines Gate A2 must find, one per line.
want(){
  case "$1" in
    lite) printf '%s\n' "/healthz answers (10.42.0.1)" "console certificate names the LAN address"
          [ "$2" = cold ] && echo "AP profile autoconnect + 10.42.0.1 owned" ;;
    desktop) printf '%s\n' "/healthz answers (127.0.0.1)" "labwc session/greeter/user keymaps applied" \
          "console CA trusted in the operator's NSS store" \
          "desktop composition intact (chromium, lightdm, labwc, wayvnc)" \
          "default browser is Chromium (x-www-browser)" "every wallpaper referenced from /etc exists" \
          "slimming purge targets recorded" ;;
    pc-headless) printf '%s\n' "/healthz answers (127.0.0.1)" \
          "pc P1-P7: no AP profile or rule, no desktop packages or files, console loopback-only without an AP address, no nmcli" ;;
  esac
  return 0
}
# mklog <file> <variant> <mode> [line to leave out]: an assert log with an unrelated ok line first.
mklog(){
  { echo "=== ci-assert mode=$3 variant=$2 ==="; echo "  ok: web GUI loads"
    want "$2" "$3" | grep -vxF "${4:-}" | sed 's/^/  ok: /'; } > "$1" || [ $? = 1 ]
}
# check <variant> <mode> <log>: expect_ok's exit code and output.
# shellcheck disable=SC2034  # expect_ok reads VARIANT
check(){ (VARIANT="$1"; expect_ok "$2" "$3") > "$TMP/out" 2>&1; }

echo "== Gate A2: a full assert log passes, each expected ok line is required =="
for v in lite desktop pc-headless; do
  for m in firstboot cold; do
    mklog "$TMP/full.log" "$v" "$m"
    if check "$v" "$m" "$TMP/full.log"; then ok "$v $m: the full log passes"; else bad "$v $m: the full log fails: $(cat "$TMP/out")"; fi
    n=0
    while IFS= read -r line; do
      mklog "$TMP/less.log" "$v" "$m" "$line"
      if ! check "$v" "$m" "$TMP/less.log" && grep -qxF "Gate A2 ($m): missing ok line: $line" "$TMP/out"; then
        n=$((n + 1))
      else bad "$v $m: a log without '$line' is not refused by name"; fi
    done < <(want "$v" "$m")
    ok "$v $m: each of the $n expected lines left out is refused by name"
  done
done

echo "== Gate A2: a log of another variant or no log fails =="
mklog "$TMP/lite.log" lite firstboot
if check desktop firstboot "$TMP/lite.log"; then bad "a lite log passes as desktop"; else ok "a lite log fails as desktop"; fi
if check lite firstboot "$TMP/none.log"; then bad "a missing log passes"
elif grep -qF "no assert log at $TMP/none.log" "$TMP/out"; then ok "a missing log fails"
else bad "a missing log: $(cat "$TMP/out")"; fi

[ "$fails" -eq 0 ] || { echo "gate-a2 expect tests FAILED"; exit 1; }
echo "gate-a2 expect tests passed"
