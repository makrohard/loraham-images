#!/usr/bin/env bash
# loraham-images — local static tests (no root, no build). Run before pushing.
set -o errexit -o nounset -o pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

# no_match GREP-ARGS...: true only when grep read every input and matched nothing. grep exits 1 for no match and
# 2 for a missing or unreadable input (also when it printed matches), so `if grep` would read 2 as "clean".
no_match(){ local rc=0; grep "$@" || rc=$?; [ "$rc" = 1 ] && return 0
            [ "$rc" = 0 ] || echo "  BAD: grep exit $rc (a missing or unreadable input): grep $*"; return 1; }

echo "== bash -n (syntax) =="
scripts=(builder/*.sh builder/pc/*.sh overlay/usr/local/sbin/lhpc-* tests/*.sh)
for f in "${scripts[@]}"; do bash -n "$f" && echo "  ok $f"; done

echo "== binary index check (offline fixtures) =="
python3 tests/binary-index.py

echo "== downloads: a broken-off one is tried again, a wrong asset refused at once (offline) =="
python3 tests/downloads.py

echo "== release retention: only complete bot-made releases, never a hand-made one =="
python3 tests/prune-releases.py

echo "== release image names: lhpc-<IMAGE_NAME>-<version>.img.xz (builder/image_names.py) =="
python3 tests/image-names.py

echo "== composition: Desktop never inherits Lite's GUI omissions =="
python3 tests/composition-policy.py

echo "== seal (j): key files must carry the bytes their package shipped =="
python3 tests/key-files.py

echo "== mdview: renders into a private per-user folder, never world-readable into /tmp =="
python3 tests/mdview.py

echo "== builder python parses (a syntax error here costs a whole image build) =="
_pyn=0
for f in builder/*.py; do
  python3 -c 'import ast,sys; ast.parse(open(sys.argv[1]).read())' "$f" || { echo "  BAD $f"; exit 1; }
  head -1 "$f" | grep -q '^#!/usr/bin/env python3$' || { echo "  $f missing python3 shebang"; exit 1; }
  _pyn=$((_pyn + 1))
done
echo "  ok: $_pyn builder scripts parse"

echo "== shellcheck =="
if command -v shellcheck >/dev/null 2>&1; then
  # SC1091: sourced files resolved at runtime; SC2154: vars from load_env/config;
  # SC2329 (shellcheck >=0.10): the test stubs ARE invoked indirectly — the extracted
  # parser is sourced and calls them — same reason SC2317 is already suppressed there;
  # SC2015: reviewed A&&B||C idioms (each C is the correct fallback in these spots).
  if shellcheck -x -e SC1091,SC2154,SC2015,SC2329 "${scripts[@]}"; then
    echo "  shellcheck clean"
  else
    echo "  shellcheck FAILED"; exit 1
  fi
else
  echo "  shellcheck not installed — skipped"
fi

echo "== assets: mdview parses as python3 =="
# Shipped verbatim to /usr/local/bin/mdview on Desktop. It is the one non-shell program in the
# repo, so bash -n above does not cover it; a syntax error would only surface when a user clicks
# the README icon on a finished image.
# Unconditional: build.sh installs this file on every Desktop build, so its absence is a defect,
# not a reason for the gate to pass quietly.
[ -f assets/desktop/mdview ] || { echo "  assets/desktop/mdview is MISSING (build.sh installs it)"; exit 1; }
python3 -c 'import ast,sys; ast.parse(open(sys.argv[1]).read())' assets/desktop/mdview \
  && echo "  ok assets/desktop/mdview" || { echo "  mdview FAILED to parse"; exit 1; }
head -1 assets/desktop/mdview | grep -q '^#!/usr/bin/env python3$' \
  || { echo "  mdview missing python3 shebang"; exit 1; }

echo "== config sanity =="
for f in config/onboarding-defaults.env config/lite.env config/desktop.env; do
  grep -qE '^[A-Z_]+=' "$f" || { echo "  BAD $f"; exit 1; }
  # reject accidental shell metachars in values
  # shellcheck disable=SC2016
  no_match -nE '^[A-Z_]+=.*[`$(){}]' "$f" || { echo "  suspicious value in $f"; exit 1; }
  # reject inline comments in a value (they silently become part of the value)
  no_match -nE '^[A-Z_]+=[^#]* #' "$f" || { echo "  inline comment in a value in $f (comments on their own line)"; exit 1; }
  echo "  ok $f"
done
# AP key >= 8 chars (WPA2)
psk="$(sed -n 's/^AP_PSK=//p' config/onboarding-defaults.env)"
[ "${#psk}" -ge 8 ] || { echo "  AP_PSK '$psk' < 8 chars"; exit 1; }
echo "  AP_PSK length ok (${#psk})"
# PLATFORM picks the builder's arch, partitions and size cap (lib.sh platform_load): every variant
# env says pi or pc, or nothing (= pi), and the Pi variants say pi.
for f in config/*.env; do
  case "$(sed -n 's/^PLATFORM=//p' "$f")" in pi|pc|'') : ;; *) echo "  $f: PLATFORM not pi or pc"; exit 1 ;; esac
done
for v in lite desktop; do
  [ "$(sed -n 's/^PLATFORM=//p' "config/$v.env")" = pi ] || { echo "  config/$v.env: PLATFORM is not pi"; exit 1; }
done
echo "  PLATFORM values ok"

echo "== workflow present + arm64 pinned =="
grep -q 'runs-on: ubuntu-24.04-arm' .github/workflows/build-images.yml || { echo "  runner not arm64"; exit 1; }
grep -qE 'uses: [a-z-]+/[a-z-]+@[0-9a-f]{40}' .github/workflows/build-images.yml || { echo "  actions not SHA-pinned"; exit 1; }
echo "  ok"

echo "== tests: every absence scan goes through no_match (exit 2 = a missing input fails) =="
no_match -nE '^[[:space:]]*if grep |\$\(grep .*\|\| true' tests/*.sh \
  || { echo "  an absence scan outside no_match: an if-grep, or a grep capture ending in || true, reads a grep error as clean"; exit 1; }
echo "  ok"

echo "== docs: the hand-kept pages the docs scans read are there =="
# A docs/*.md scan just skips a page that is gone; these three carry onboarding values (config/onboarding-defaults.env).
for f in README.md docs/install-pi-image.md docs/install-pc-image.md; do
  [ -f "$f" ] || { echo "  BAD $f is missing (a docs/*.md scan would just skip it)"; exit 1; }
done
echo "  ok"

echo "== docs: the lhpc-config example is clean (no inline comments users would copy) =="
# The boot-config parser strips ' #' comments, but the DOCUMENTED example must be copy-paste-safe.
no_match -nE '^[A-Z_]+=[^#]* #' README.md docs/*.md \
  || { echo "  a KEY=VALUE line in the docs has an inline comment — users copy it verbatim into lhpc-config.txt"; exit 1; }
echo "  ok"

echo "== docs: every variant has its own first-steps text (README.txt + MOTD) =="
# build.sh render_doc renders docs/first-steps.<variant>.src.md; a variant without one must fail here, not
# ship another variant's text.
for f in config/*.env; do
  _v="$(sed -n 's/^VARIANT=//p' "$f")"; [ -n "$_v" ] || continue
  [ -f "docs/first-steps.$_v.src.md" ] || { echo "  $f: no docs/first-steps.$_v.src.md"; exit 1; }
done
no_match -n 'first-steps\.lite\.src\.md' builder/build.sh || { echo "  build.sh falls back to the Lite first-steps text"; exit 1; }
echo "  ok"

bash tests/detach.sh || exit 1

bash tests/seal-asserts.sh || exit 1

bash tests/platform.sh || exit 1

echo "== tag matrix: an automated tag's withhold: line =="
bash tests/tag-matrix.sh || exit 1
echo "== signature.py signs every image of a release =="
bash tests/signature.sh || exit 1

echo "== build.sh names the image through image_names.py and verifies its own sidecar =="
# shellcheck disable=SC2016  # literal source lines
for l in 'name="$(python3 "$_here/image_names.py" "$VARIANT" "$ver")"' \
         '( cd "$OUT" && sha256sum -c "$name.sha256" )' 'echo "$name" > "$OUT/$VARIANT.asset"'; do
  grep -qF "$l" builder/build.sh || { echo "  BAD builder/build.sh lacks: $l"; exit 1; }
done
echo "  ok"
echo "== the old unversioned image name is gone (tests keep it as a refused case, CHANGELOG names what breaks) =="
no_match -rn 'loraham-lhpc-' builder config overlay .github docs README.md \
  || { echo "  BAD: an old image name above (the names come from builder/image_names.py)"; exit 1; }
echo "  ok"

bash tests/provision-gates.sh || exit 1

python3 tests/variant-gates.py || exit 1
python3 tests/variant-gates.py --self-test || exit 1

echo "== ci-assert pc block: every absence check goes through path_state =="
# A file test elsewhere in the block would read a path it cannot search as absent; path_state says unknown.
# shellcheck disable=SC2016  # a sed address: ${PLATFORM:-pi} is the literal text of ci-assert.sh's block opening
_pcb="$(sed -n '/^if \[ "${PLATFORM:-pi}" = pc \]; then$/,/^fi$/p' builder/ci-assert.sh)"
_pcft="$(printf '%s\n' "$_pcb" | sed '/^  path_state(){/,/; }$/d' \
  | grep -nE '(\[\[?|(^|[;&|({ ]|then |do )test) +(! +)?-([abcdefghkprsuwxGLNOS]) |-(nt|ot|ef) ' || true)"
[ -z "$_pcft" ] || { echo "  a file test outside path_state (block line: text):"; echo "$_pcft"; exit 1; }
printf '%s\n' "$_pcb" | grep -q '^  path_state(){' || { echo "  the pc block or its path_state() not found"; exit 1; }
echo "  ok"

echo "== ci-assert web GUI check: a long page passes, a failed or foreign page does not =="
# The check's own line under ci-assert's pipefail, with a stub curl. A `curl | grep -q` fails on a page longer than a pipe.
_gui="$(grep -F "grep -qiE '<html|lhpc|console'" builder/ci-assert.sh)" || { echo "  the web GUI check's line not found"; exit 1; }
gui(){ # $1 = the stub curl's body -> "loads" or the check's failure text
  bash -c 'set -o pipefail; ADDR=127.0.0.1; PORT=8443; fail(){ echo "$*"; exit 0; }
    curl(){ '"$1"'; }
    '"$_gui"'
    echo loads' 2>/dev/null
}
_no="web GUI did not load at 127.0.0.1"
[ "$(gui 'echo "<html>"; head -c 1000000 /dev/zero | tr "\0" x')" = loads ] || { echo "  a 1 MB page fails the check"; exit 1; }
[ "$(gui 'echo "<html>"; return 28')" = "$_no" ] || { echo "  a page curl did not finish passes the check"; exit 1; }
[ "$(gui 'echo "502 Bad Gateway"')" = "$_no" ] || { echo "  a foreign page passes the check"; exit 1; }
echo "  ok"

echo "== variant envs: the values the builder reads from config/<variant>.env =="
# $1 = variant, $2 = key -> the value load_env sets (empty when unset)
# shellcheck disable=SC2016  # the child shell expands its own variables
envv(){ env -i PATH="$PATH" V="$1" K="$2" bash -c '. builder/lib.sh; load_env "config/$V.env"; printf "%s" "${!K:-}"'; }
_envbad=0
for f in config/*.env; do
  v="$(basename "$f" .env)"; case "$v" in onboarding-defaults) continue ;; esac
  case "$(envv "$v" PLATFORM)" in ''|pi|pc) : ;; *) echo "  BAD $f: PLATFORM='$(envv "$v" PLATFORM)' (pi | pc | none)"; _envbad=1 ;; esac
done
# provision.sh's headless rules (strict dry-run gate, GUI leak check) read BOOTSTRAP_GUI, never the variant name.
for c in "lite|BOOTSTRAP_GUI|" "desktop|BOOTSTRAP_GUI|--with-gui" "pc-headless|BOOTSTRAP_GUI|" \
         "pc-headless|PLATFORM|pc" "pc-headless|WIFI_MODE|off" "pc-headless|EXPOSE_SCOPE|none" \
         "pc-headless|PROXY_MODE|local" "pc-headless|SSH_ENABLE|on" "pc-headless|WIFI_POWERSAVE_DISABLE|"; do
  IFS='|' read -r v k want <<<"$c"
  got="$(envv "$v" "$k")"
  [ "$got" = "$want" ] || { echo "  BAD config/$v.env: $k='$got', want '$want'"; _envbad=1; }
done
[[ "$(envv pc-headless BASE_URL)" == https://* ]] || { echo "  BAD config/pc-headless.env: BASE_URL not https"; _envbad=1; }
[[ "$(envv pc-headless BASE_SHA512)" =~ ^[0-9a-f]{128}$ ]] || { echo "  BAD config/pc-headless.env: BASE_SHA512 not 128 hex"; _envbad=1; }
[ "$_envbad" -eq 0 ] || exit 1
echo "  ok"

echo "== device-suffix derivation is identical in both files =="
# lhpc-<sfx> (firstboot) and lhpc-recovery-<sfx> must name the SAME device. These two SUFFIX=
# lines are duplicated verbatim on purpose (a shared library for one line is worse), and that is
# the string a user reads off a broken box. Compare them instead of trusting care.
a="$(grep -m1 '^SUFFIX=' overlay/usr/local/sbin/lhpc-firstboot)"
b="$(grep -m1 '^SUFFIX=' overlay/usr/local/sbin/lhpc-recovery-ap)"
[ -n "$a" ] && [ "$a" = "$b" ] || { echo "  SUFFIX= derivation differs between firstboot and recovery-ap:"; echo "    firstboot:   $a"; echo "    recovery-ap: $b"; exit 1; }
echo "  ok: both derive the suffix identically"

echo "== firstboot: hostname is set BEFORE the device PKI is generated =="
# LHPC bakes the hostname into its TLS SANs when it first generates its PKI, so a rename
# afterwards leaves the certificate permanently stale (repairing it needs a destructive CA
# re-init). This keeps the order: the two steps are ~15 lines apart in a 600-line file and
# nothing else expresses the dependency.
_h="$(grep -n '^run_step hostname'   overlay/usr/local/sbin/lhpc-firstboot | cut -d: -f1)"
_p="$(grep -n '^run_step device_pki' overlay/usr/local/sbin/lhpc-firstboot | cut -d: -f1)"
{ [ -n "$_h" ] && [ -n "$_p" ] && [ "$_h" -lt "$_p" ]; } \
  || { echo "  hostname step (line ${_h:-?}) must run BEFORE device_pki (line ${_p:-?})"; exit 1; }
echo "  ok: hostname ($_h) precedes device_pki ($_p)"

echo "== firstboot: 'staying armed' is said once, by fail() =="
# fail() appends "(staying armed)" to every message; a call site that says it too would print it twice.
grep -q "^fail(){.*(staying armed)" overlay/usr/local/sbin/lhpc-firstboot \
  || { echo "  fail() no longer appends '(staying armed)'"; exit 1; }
no_match -nE '(^|[^a-z_])fail "[^"]*staying armed' overlay/usr/local/sbin/lhpc-firstboot \
  || { echo "  a fail call site repeats 'staying armed' (fail() already appends it)"; exit 1; }
echo "  ok"

bash tests/resume.sh || exit 1

bash tests/recovery-ap.sh || exit 1
bash tests/recovery.sh || exit 1

bash tests/stackweb.sh || exit 1
bash tests/firstboot-settings.sh || exit 1
bash tests/gate-a2-expect.sh || exit 1

bash tests/slim.sh || exit 1

bash tests/build-blocks.sh || exit 1

echo "== journald: the persistent, capped journal drop-in =="
# The image keeps the system journal across reboots (Raspberry Pi OS's 40-rpi-volatile-storage.conf
# makes it volatile). The drop-in must sort after the vendor's 40- file to win, and its settings
# are the contract: persistent, 128M in all, 16M files.
_j=overlay/etc/systemd/journald.conf.d/90-lhpc-persistent.conf
[ -f "$_j" ] || { echo "  $_j is MISSING"; exit 1; }
[[ "$(basename "$_j")" > "40-rpi-volatile-storage.conf" ]] \
  || { echo "  $_j does not sort after the vendor's 40-rpi-volatile-storage.conf"; exit 1; }
_want=$'[Journal]\nStorage=persistent\nSystemMaxUse=128M\nSystemMaxFileSize=16M'
_got="$(grep -vE '^[[:space:]]*(#|$)' "$_j")"
[ "$_got" = "$_want" ] || { echo "  $_j differs from the contract (want, then got):"; printf '%s\n--\n%s\n' "$_want" "$_got" | sed 's/^/    /'; exit 1; }
echo "  ok: $_j"

echo "== real lhpc-config.txt parser test (valid / misspelled / invalid) =="
bash tests/parser.sh | sed 's/^/  /'

echo "ALL STATIC TESTS PASSED"
