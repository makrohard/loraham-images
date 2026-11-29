#!/usr/bin/env bash
# The per-platform builder values (builder/lib.sh platform_load) and the hard size gate
# (size_gate). Every partition, arch and size user in the builder reads these values, so a
# wrong one builds a broken image or publishes an oversized one. The real functions are
# sourced from lib.sh and called in a child shell; nothing is mounted or built.
# shellcheck disable=SC2016  # the child shells expand their own variables
set -o errexit -o nounset -o pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

fails=0
ok(){ echo "  ok: $1"; }
bad(){ echo "  FAIL: $1"; fails=1; }

# $1 = PLATFORM env value ('-' = unset), $2 = argument to platform_load ('' = none).
# Prints the six values, or the die message with "DIED".
load(){
  env -i PATH="$PATH" P="$1" A="$2" bash -c '
    [ "$P" = - ] || export PLATFORM="$P"
    . builder/lib.sh
    platform_load ${A:+"$A"} 2>&1 || exit 9
    echo "$ARCH $UNAME_M $ROOT_PART $BOOT_PART $BOOT_DIR $CAP"' 2>&1 || echo "DIED"
}

echo "== platform_load: the values per platform =="
want_pi="arm64 aarch64 2 1 /boot/firmware 2147483648"
want_pc="amd64 x86_64 1 15 /boot/efi 1900000000"
for c in "pi||$want_pi" "pc||$want_pc" "-||$want_pi" "||$want_pi" "-|pc|$want_pc" "pc|pi|$want_pi"; do
  env_v="${c%%|*}"; rest="${c#*|}"; arg="${rest%%|*}"; want="${rest#*|}"
  got="$(load "$env_v" "$arg")"
  [ "$got" = "$want" ] && ok "PLATFORM='$env_v' arg='$arg' -> $got" || bad "PLATFORM='$env_v' arg='$arg': want '$want', got '$got'"
done

echo "== platform_load: an unknown platform dies =="
got="$(load x86 '')"
case "$got" in *"unknown PLATFORM 'x86'"*DIED) ok "PLATFORM=x86 dies with its name";; *) bad "PLATFORM=x86: want a die naming it, got '$got'";; esac

echo "== size_gate: the cap is inclusive, one byte over dies =="
# $1 platform, $2 bytes -> PASS | DIED
gate(){
  env -i PATH="$PATH" P="$1" S="$2" bash -c '. builder/lib.sh; platform_load "$P"; size_gate "$S" && echo PASS' 2>/dev/null || echo DIED
}
for c in "pc 1900000000 PASS" "pc 1900000001 DIED" "pi 2147483648 PASS" "pi 2147483649 DIED"; do
  read -r plat bytes want <<<"$c"
  got="$(gate "$plat" "$bytes")"
  [ "$got" = "$want" ] && ok "$plat $bytes bytes -> $got" || bad "$plat $bytes bytes: want $want, got $got"
done
msg="$(env -i PATH="$PATH" bash -c '. builder/lib.sh; VARIANT=pc-headless; platform_load pc; size_gate 1900000001' 2>&1 || true)"
case "$msg" in *"pc-headless asset 1900000001 bytes EXCEEDS the cap of 1900000000 bytes"*) ok "die text names the bytes and the cap";;
  *) bad "die text: got '$msg'";; esac

[ "$fails" -eq 0 ] || { echo "platform tests FAILED"; exit 1; }
echo "platform tests passed"
