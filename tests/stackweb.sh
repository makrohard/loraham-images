#!/usr/bin/env bash
# loraham-images — first boot proxies NO stack page by default. Since LHPC 0.14.0 a page is per
# radio (`<stack>@<rid>`) and the image ships no radio list, so a stack proxy at first boot is
# refused and firstboot never completes. Runs the real step_stackweb with the shipped defaults
# against an lhpc stub that records every call.
set -o errexit -o nounset -o pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
echo "== firstboot: no stack page proxied by default =="
FB=overlay/usr/local/sbin/lhpc-firstboot
calls=""
lhpc(){ calls+="lhpc $*"$'\n'; }
say(){ printf '%s\n' "$*"; }
fail(){ echo "  fail: $*"; exit 1; }
eval "$(sed -n '/^step_stackweb(){/,/^}/p' "$FB")"
declare -F step_stackweb >/dev/null || { echo "  step_stackweb not found in $FB"; exit 1; }
# shellcheck disable=SC1091
. config/onboarding-defaults.env
export AP_CIDR=10.42.0.0/24
for PROXY_MODE in ap local; do
  calls=""
  out="$(step_stackweb)"; step_stackweb >/dev/null
  [ -z "$calls" ] || { echo "  PROXY_MODE=$PROXY_MODE: default config proxies a page:"; printf '    %s\n' "$calls"; exit 1; }
  grep -q 'no stack page proxied by default' <<<"$out" || { echo "  PROXY_MODE=$PROXY_MODE: the note is missing"; exit 1; }
  echo "  ok: PROXY_MODE=$PROXY_MODE proxies nothing and says so"
done
echo "== firstboot: a configured stack page is proxied as each variant's PROXY_MODE says =="
# Lite (PROXY_MODE=ap) serves it on the AP without auth; Desktop and pc-headless (local) on loopback only. A pc image
# that took the ap branch would expose the stack UI no-auth on every LAN it joins.
for c in "lite|--mode lan --cidr 10.42.0.0/24 --access-mode no-auth" "desktop|--mode local" "pc-headless|--mode local"; do
  IFS='|' read -r v want <<<"$c"
  # shellcheck disable=SC2016  # the child shell expands its own variables
  PROXY_MODE="$(env -i PATH="$PATH" V="$v" bash --norc -c '. builder/lib.sh; load_env "config/$V.env"; printf "%s" "${PROXY_MODE:-}"')"
  calls=""; PROXY_STACKS=meshcom@r1 step_stackweb >/dev/null
  case "$calls" in
    "lhpc webserver proxy meshcom@r1 $want"*) : ;;
    *) echo "  $v (PROXY_MODE=$PROXY_MODE): want 'webserver proxy meshcom@r1 $want', got: ${calls:-no call}"; exit 1 ;;
  esac
  [ "$v" = lite ] || [[ "$calls" != *no-auth* ]] || { echo "  $v: a no-auth proxy off the AP image"; exit 1; }
  echo "  ok: $v proxies meshcom@r1 with $want"
done
echo "== firstboot: a refused stack proxy stops first boot =="
for PROXY_MODE in ap local; do
  # shellcheck disable=SC2317  # lhpc is called by step_stackweb
  out="$(lhpc(){ return 1; }; PROXY_STACKS=meshcom@r1 step_stackweb)" && rc=0 || rc=$?
  { [ "$rc" = 1 ] && grep -qxF '  fail: webserver proxy meshcom@r1 failed' <<<"$out"; } \
    || { echo "  PROXY_MODE=$PROXY_MODE: a refused proxy did not stop first boot (rc $rc): $out"; exit 1; }
  echo "  ok: PROXY_MODE=$PROXY_MODE: a refused proxy stops first boot"
done
echo "== docs: 0.14.0 commands name the instance (<stack>@<rid>) =="
# A bare stack in `lhpc stack start|stop`, `lhpc webserver proxy` is refused by LHPC 0.14.0.
bad="$(grep -nE 'lhpc (stack (start|stop)|webserver proxy) (meshcom|meshtastic|meshcore|graywolf|reticulum)( |$|`)' \
        README.md docs/*.md)" || [ $? = 1 ] || { echo "  grep could not read the docs (a missing or unreadable input)"; exit 1; }
[ -z "$bad" ] || { echo "  bare stack names:"; printf '%s\n' "$bad" | sed 's/^/    /'; exit 1; }
echo "  ok"
