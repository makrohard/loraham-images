#!/usr/bin/env bash
# lhpc-tag-matrix: include+variants
# The build matrix of one run: the variants it builds minus the ones a release tag's `withhold:` line
# names (the release bot's image gate withheld them). A name this repository does not build is ignored.
# Each variant builds on the native runner of its config's PLATFORM (config/<variant>.env; absent = pi,
# the same rule as lib.sh platform_load). Two lines for $GITHUB_OUTPUT:
#   matrix={"include":[{"variant":"lite","runner":"ubuntu-24.04-arm"},...]}
#   variants=lite desktop            (the variants of this run, for the publish jobs)
# The first comment line is the form marker the workflow's precheck looks for: a builder without it
# (every tag cut before this form) builds the Pi pair.
# Usage: tag-matrix.sh <lite|desktop|pc-headless|both|all> "<withheld names>"
set -o errexit -o nounset -o pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
case "${1:-}" in
  lite | desktop | pc-headless) all=("$1") ;;
  both) all=(lite desktop) ;;
  all) all=(lite desktop pc-headless) ;;
  *) echo "tag-matrix.sh: unknown selection '${1:-}' (lite, desktop, pc-headless, both or all)" >&2; exit 2 ;;
esac
rows=()
names=()
for v in "${all[@]}"; do
  case " ${2:-} " in
    *" $v "*) continue ;;
  esac
  platform="$(sed -n 's/^PLATFORM=//p' "config/$v.env" | tail -1)"
  case "${platform:-pi}" in
    pi) runner=ubuntu-24.04-arm ;;
    pc) runner=ubuntu-24.04 ;;
    *) echo "tag-matrix.sh: config/$v.env sets PLATFORM='$platform', which has no runner" >&2; exit 2 ;;
  esac
  rows+=("{\"variant\":\"$v\",\"runner\":\"$runner\"}")
  names+=("$v")
done
(IFS=,; echo "matrix={\"include\":[${rows[*]}]}")
echo "variants=${names[*]}"
