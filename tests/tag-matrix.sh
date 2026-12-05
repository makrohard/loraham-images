#!/usr/bin/env bash
# builder/tag-matrix.sh: the variants a run builds, minus those a tag's `withhold:` line names,
# and the workflow wiring that hands it that line.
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
# Each link of the chain, in the step that must hold it: precheck step `tag` reads the line and
# writes it as its output; step `m` maps that output into its env and hands it to the script.
python3 - .github/workflows/build-images.yml <<'PY' || fails=1
import sys, yaml
steps = {s.get("id"): s for s in yaml.safe_load(open(sys.argv[1]))["jobs"]["precheck"]["steps"]}
tag, m = steps.get("tag", {}), steps.get("m", {})
links = [
    ("precheck reads withhold:", "sed -n 's/^withhold: *//p'" in tag.get("run", "")),
    ("precheck outputs it", 'echo "withhold=$WITHHOLD" >> "$GITHUB_OUTPUT"' in tag.get("run", "")),
    ("step m maps the output", (m.get("env") or {}).get("WITHHOLD") == "${{ steps.tag.outputs.withhold }}"),
    ("step m passes it", 'bash builder/tag-matrix.sh "$v" "$WITHHOLD"' in m.get("run", "")),
]
for name, ok in links:
    print(f"  {'ok' if ok else 'FAIL'}: {name}")
sys.exit(0 if all(ok for _, ok in links) else 1)
PY

[ "$fails" = 0 ] || exit 1
