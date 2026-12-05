#!/usr/bin/env bash
# builder/tag-matrix.sh: the variants a run builds, minus those a tag's `withhold:` line names,
# and the workflow wiring that hands it that line.
# shellcheck disable=SC2016  # the workflow's own text, matched literally
set -o errexit -o nounset -o pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

fails=0
check(){
  local name="$1" want="$2" got; shift 2
  got="$(bash builder/tag-matrix.sh "$@" 2>&1)" || got="exit $?: $got"
  [ "$got" = "matrix={\"variant\":[$want]}" ] && echo "  ok: $name" || { echo "  FAIL: $name: got $got"; fails=1; }
}

echo "== tag matrix: the run's variants minus the withheld ones =="
check "no withhold line builds both" '"lite","desktop"' both ""
check "a withheld variant is left out" '"lite"' both "desktop"
check "a name this repository does not build is ignored" '"lite","desktop"' both "pc-headless"
check "several names, unknown ones among them" '"desktop"' both "pc-headless lite"
check "a name containing a variant is not that variant" '"lite","desktop"' both "lite-x"
check "a single-variant dispatch keeps its variant" '"lite"' lite ""

echo "== tag matrix: the workflow reads withhold: from the tag and passes it on =="
wf=.github/workflows/build-images.yml
grep -qF "sed -n 's/^withhold: *//p'" "$wf" && echo "  ok: precheck reads withhold:" || { echo "  FAIL: precheck does not read withhold:"; fails=1; }
grep -qF 'bash builder/tag-matrix.sh "$v" "$WITHHOLD"' "$wf" && echo "  ok: step m passes it" || { echo "  FAIL: step m does not pass withhold"; fails=1; }

[ "$fails" = 0 ] || exit 1
