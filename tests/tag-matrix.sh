#!/usr/bin/env bash
# builder/tag-matrix.sh: the variants a run builds, minus those a tag's `withhold:` line names,
# and the workflow wiring that hands it that line.
set -o errexit -o nounset -o pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

fails=0
L='{"variant":"lite","runner":"ubuntu-24.04-arm"}'
D='{"variant":"desktop","runner":"ubuntu-24.04-arm"}'
P='{"variant":"pc-headless","runner":"ubuntu-24.04"}'
# check NAME ROWS VARIANTS ARGS..: the two output lines, exactly.
check(){
  local name="$1" rows="$2" names="$3" got; shift 3
  got="$(bash builder/tag-matrix.sh "$@" 2>&1)" || got="exit $?: $got"
  [ "$got" = "matrix={\"include\":[$rows]}"$'\n'"variants=$names" ] \
    && echo "  ok: $name" || { echo "  FAIL: $name: got $got"; fails=1; }
}
# refuses NAME ARGS..: exit 2 and no matrix line.
refuses(){
  local name="$1" got rc=0; shift
  got="$("$@" 2>&1)" || rc=$?
  [ "$rc" = 2 ] && [[ "$got" != *matrix=* ]] && echo "  ok: $name" || { echo "  FAIL: $name: rc $rc, got $got"; fails=1; }
}

echo "== tag matrix: the run's variants minus the withheld ones =="
check "no withhold line builds both" "$L,$D" "lite desktop" both ""
check "a withheld variant is left out" "$L" "lite" both "desktop"
check "a name this repository does not build is ignored" "$L,$D" "lite desktop" both "pc-x"
check "several names, unknown ones among them" "$D" "desktop" both "pc-x lite"
check "a name containing a variant is not that variant" "$L,$D" "lite desktop" both "lite-x"
check "a single-variant dispatch keeps its variant" "$L" "lite" lite ""
check "a release tag builds all three, each on its platform's runner" "$L,$D,$P" "lite desktop pc-headless" all ""
check "withhold: pc-headless leaves the Pi pair" "$L,$D" "lite desktop" all "pc-headless"
check "a pc-headless dispatch builds it on the x86 runner" "$P" "pc-headless" pc-headless ""
check "everything withheld is an empty matrix" "" "" all "lite desktop pc-headless"
refuses "an unknown selection is refused, not built as both" bash builder/tag-matrix.sh bogus ""
refuses "no selection is refused" bash builder/tag-matrix.sh

echo "== tag matrix: the runner comes from the config's PLATFORM =="
# A copy of the script beside fake configs: the rule reads config/<variant>.env, nothing else.
t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT
mkdir -p "$t/builder" "$t/config"; cp builder/tag-matrix.sh "$t/builder/"
printf 'VARIANT=lite\n' > "$t/config/lite.env"
printf 'VARIANT=desktop\nPLATFORM=pc\n' > "$t/config/desktop.env"
printf 'VARIANT=pc-headless\nPLATFORM=riscv\n' > "$t/config/pc-headless.env"
got="$(bash "$t/builder/tag-matrix.sh" both "")"
[ "$got" = "matrix={\"include\":[$L,{\"variant\":\"desktop\",\"runner\":\"ubuntu-24.04\"}]}"$'\n'"variants=lite desktop" ] \
  && echo "  ok: no PLATFORM = pi, PLATFORM=pc = the x86 runner" || { echo "  FAIL: platform rule: got $got"; fails=1; }
refuses "a PLATFORM with no runner is refused" bash "$t/builder/tag-matrix.sh" pc-headless ""
rm "$t/config/lite.env"
got="$(bash "$t/builder/tag-matrix.sh" lite "" 2>&1)" && rc=0 || rc=$?
[ "$rc" != 0 ] && [[ "$got" != *matrix=* ]] && echo "  ok: a variant without its config is refused" \
  || { echo "  FAIL: missing config: rc $rc, got $got"; fails=1; }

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
