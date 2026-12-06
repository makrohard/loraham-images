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

echo "== the workflow builds what the matrix says, where it says, and publishes that list =="
# shellcheck disable=SC2016  # the Python program holds literal ${{ }} and $VAR text
python3 - .github/workflows/build-images.yml builder/tag-matrix.sh <<'PY' || fails=1
import os, re, subprocess, sys, tempfile, yaml
wf_path, tm_path = sys.argv[1], sys.argv[2]
text = open(wf_path).read()
wf = yaml.safe_load(text)
on = wf.get(True) or wf.get("on")  # PyYAML reads the key `on` as True
jobs = wf["jobs"]
pre, build = jobs["precheck"], jobs["build"]
steps = {s.get("id") or s.get("name"): s for s in pre["steps"]}
m = steps.get("m", {}).get("run", "")
refresh = "\n".join(s.get("run", "") for s in jobs["publish-refresh"]["steps"])
tagpub = "\n".join(s.get("run", "") for s in jobs["publish-tag"]["steps"])
upload = next((s.get("with") or {}).get("path", "") for s in build["steps"] if s.get("name") == "Upload image (on success)")
ASSET_SKIP = '[ -f "dl/image-$v/$v.asset" ] || { echo "no image for $v'
ASSET_READ = 'name=$(cat "dl/image-$v/$v.asset")'
def asset_first(run):  # the skip of a variant without an image comes before its .asset is read (set -e)
    return ASSET_SKIP in run and ASSET_READ in run and run.index(ASSET_SKIP) < run.index('cat "dl/image-$v/$v.asset"')
def checkout_ref(job):
    for s in job["steps"]:
        if str(s.get("uses", "")).startswith("actions/checkout@"):
            return (s.get("with") or {}).get("ref")
tm = open(tm_path).read().split("\n")
marker = tm[1]
sel = set()
for line in tm:  # the selection arms of the first case: `a | b) ...` / `both)` / `all)`
    mm = re.match(r"\s*([a-z|\- ]+)\)\s*all=", line)
    if mm:
        sel |= {x.strip() for x in mm.group(1).split("|")}
# the older-builder branch of step m, run as the runner runs it (bash -e -o pipefail), for each withhold line
fb = re.search(r"builder/tag-matrix\.sh 2>/dev/null; then\n[^\n]*\n( *)else\n(.*?)\n\1fi(?:\n|$)", m, re.S)
def fallback(withhold):
    with tempfile.NamedTemporaryFile("r") as out:
        subprocess.run(["bash", "-e", "-o", "pipefail", "-c", fb.group(2)], check=True,
                       env={**os.environ, "WITHHOLD": withhold, "GITHUB_OUTPUT": out.name})
        return out.read().rstrip("\n")
def both(withhold):
    return subprocess.run(["bash", tm_path, "both", withhold], check=True, capture_output=True, text=True).stdout.rstrip("\n")
# every job that reads needs.<job>.outputs lists <job> in its needs
needs_ok = []
for name, job in jobs.items():
    need = job.get("needs", [])
    need = [need] if isinstance(need, str) else need
    used = set(re.findall(r"needs\.([a-z-]+)\.outputs", yaml.dump(job)))
    needs_ok.append((name, used <= set(need), sorted(used - set(need))))
checks = [
    ("build runs on the matrix row's runner", build.get("runs-on") == "${{ matrix.runner }}"),
    ("build reads precheck's matrix", (build.get("strategy") or {}).get("matrix") == "${{ fromJSON(needs.precheck.outputs.matrix) }}"),
    ("precheck outputs the variant list", pre.get("outputs", {}).get("variants") == "${{ steps.m.outputs.variants }}"),
    ("precheck checks out the builder the build runs", checkout_ref(pre) is not None and checkout_ref(pre) == checkout_ref(build)),
    ("a refresh builds the Pi pair", re.search(r'refresh \}\}" = true \]; then\s*\n(\s*#[^\n]*\n)*\s*v="both"', m) is not None),
    ("a tag or a repair builds every variant", re.search(r'else\s*\n(\s*#[^\n]*\n)*\s*v="all"\s*\n\s*fi', m) is not None),
    ("step m tests the builder's form marker", f"grep -qx '{marker}' builder/tag-matrix.sh" in m and marker.startswith("# lhpc-tag-matrix:")),
    *[(f"an older builder gets what `both` prints, withhold '{w}'", fb is not None and fallback(w) == both(w))
      for w in ("", "desktop", "lite desktop", "pc-headless")],
    ("the dispatch options are the script's selections", set(on["workflow_dispatch"]["inputs"]["variant"]["options"]) == sel and len(sel) == 5),
    ("no publish loop names the variants itself", "for v in lite desktop" not in text and text.count("for v in $VARIANTS; do") == 7),
    ("publish-tag reads the variant list", jobs["publish-tag"].get("env", {}).get("VARIANTS") == "${{ needs.precheck.outputs.variants }}"),
    ("publish-refresh reads the variant list", jobs["publish-refresh"].get("env", {}).get("VARIANTS") == "${{ needs.precheck.outputs.variants }}"),
    ("a refresh compares like with like: the newest release's value for its own variants",
     re.search(r'for v in \$VARIANTS; do\s*\n\s*gh release download "\$last" -p "provenance-\$v\.json" -D prev[^\n]*\n\s*: > "prev/\$\(cat "dl/image-\$v/\$v\.asset"\)"\s*\n\s*done\s*\n\s*OLD="\$\(python3 builder/signature\.py prev 2>/dev/null \|\| true\)"', refresh) is not None
     and "signature.txt -D prev" not in refresh),
    ("the build uploads its image by the name it wrote to <variant>.asset",
     all(f in upload.splitlines() for f in ("out/lhpc-*.img.xz", "out/lhpc-*.img.xz.sha256", "out/${{ matrix.variant }}.asset"))),
    ("publish-tag takes each image's name from <variant>.asset, skipping a variant without one first", asset_first(tagpub)),
    ("publish-refresh takes each image's name from <variant>.asset, skipping a variant without one first", asset_first(refresh)),
    ("publish-tag refuses an image that does not carry the tag's controller version",
     re.search(r'case "\$name" in\s*\n\s*\*"-\$\{TAG#v\}\.img\.xz"\) : ;;\s*\n\s*\*\) echo "::error::[^\n]*exit 1 ;;\s*\n\s*esac', tagpub) is not None),
]
checks += [(f"job {n} lists every job whose outputs it reads" + (f" (missing {miss})" if miss else ""), ok) for n, ok, miss in needs_ok]
for name, ok in checks:
    print(f"  {'ok' if ok else 'FAIL'}: {name}")
sys.exit(0 if all(ok for _, ok in checks) else 1)
PY

[ "$fails" = 0 ] && echo "tag-matrix tests passed" || { echo "tag-matrix tests FAILED"; exit 1; }
