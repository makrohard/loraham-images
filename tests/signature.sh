#!/usr/bin/env bash
# builder/signature.py: it signs every image of a release (any variant), refuses an image without its
# provenance, and gives the Pi pair the same signature as before the variant list grew (a refresh compares
# it with the previous release's signature.txt, so a changed value would read as "something changed").
set -o nounset -o pipefail
cd "$(dirname "$0")/.." || exit 1
T="$(mktemp -d "${TMPDIR:-/tmp}/signature.XXXXXX")"; trap 'rm -rf "$T"' EXIT
fails=0
ok()  { echo "  ok: $1"; }
bad() { echo "  FAIL: $1"; fails=1; }
# rel DIR VARIANT..: an image + its provenance per variant, fixed field values.
rel(){
  local d="$1" v; shift; mkdir -p "$d"
  for v in "$@"; do
    : > "$d/loraham-lhpc-$v.img.xz"
    printf '{"base_sha256": "b-%s", "lhpc_commit": "c0ffee", "package_manifest_sha256": "p-%s", "component_report_sha256": "r-%s", "image_build_commit": "1mage"}\n' \
      "$v" "$v" "$v" > "$d/provenance-$v.json"
  done
}

echo "== signature.py: every image, the same Pi-pair value =="
rel "$T/pi" lite desktop
# The value builder/signature.py gave this exact pair before it signed every variant (measured at 3232f59).
[ "$(python3 builder/signature.py "$T/pi")" = 4e46d4e181d04113 ] && ok "the Pi pair keeps its signature" \
  || bad "the Pi pair's signature changed: $(python3 builder/signature.py "$T/pi" 2>&1)"
rel "$T/all" lite desktop pc-headless
sig_all="$(python3 builder/signature.py "$T/all")"
[ -n "$sig_all" ] && [ "$sig_all" != "$(python3 builder/signature.py "$T/pi")" ] && ok "a pc-headless image changes the signature" \
  || bad "the pc-headless image is not signed: $sig_all"
# A refresh builds the Pi pair and compares it with the newest release, often a tag release that signed
# pc-headless too: the workflow recomputes that release's value for the Pi pair from its provenance files.
mkdir -p "$T/prev"
for v in lite desktop; do cp "$T/all/provenance-$v.json" "$T/prev/"; : > "$T/prev/loraham-lhpc-$v.img.xz"; done
[ "$(python3 builder/signature.py "$T/prev")" = "$(python3 builder/signature.py "$T/pi")" ] && [ "$sig_all" != "$(python3 builder/signature.py "$T/pi")" ] \
  && ok "a tag release recomputed for the Pi pair equals the Pi-pair build's signature (its own signature.txt does not)" \
  || bad "the recomputed Pi-pair value differs from the Pi-pair build's"
rel "$T/nopc" lite desktop; : > "$T/nopc/loraham-lhpc-pc-headless.img.xz"
out="$(python3 builder/signature.py "$T/nopc" 2>&1)" && rc=0 || rc=$?
[ "$rc" != 0 ] && [[ "$out" == *"provenance-pc-headless.json is missing"* ]] && ok "an image without its provenance is refused" \
  || bad "a pc-headless image without provenance passed: rc $rc, $out"

echo "== the refresh's compare, run: a release without the provenance files -> OLD empty, the step goes on =="
# The workflow's own lines (publish-refresh, from OLD="" to the echo after it) under bash -euo pipefail,
# with a gh that lists a release but fails every download.
mkdir -p "$T/run/bin"; ln -s "$PWD/builder" "$T/run/builder"
# shellcheck disable=SC2016  # the stub expands its own arguments
printf '#!/bin/sh\n[ "$1 $2" = "release list" ] && { echo v0.0.0; exit 0; }\nexit 1\n' > "$T/run/bin/gh"; chmod +x "$T/run/bin/gh"
python3 - .github/workflows/build-images.yml > "$T/run/compare.sh" <<'PY2'
import sys, yaml
run = "\n".join(s.get("run", "") for s in yaml.safe_load(open(sys.argv[1]))["jobs"]["publish-refresh"]["steps"])
print(run[run.index('OLD=""'):run.index('echo "newest existing release')] + 'echo "OLD=[$OLD]"')
PY2
got="$(cd "$T/run" && PATH="$T/run/bin:$PATH" VARIANTS="lite desktop" bash -euo pipefail compare.sh 2>&1)"
[ "$got" = "OLD=[]" ] && ok "no provenance in the newest release: OLD stays empty and the step goes on (publish)" \
  || bad "the refresh compare without provenance: got '$got', want 'OLD=[]'"

[ "$fails" = 0 ] && echo "signature tests passed" || { echo "signature tests FAILED"; exit 1; }
