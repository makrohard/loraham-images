#!/usr/bin/env bash
# The build matrix of one run: the variants it builds minus the ones a release tag's
# `withhold:` line names (the release bot's image gate withheld them). A name this repository
# does not build is ignored. Usage: tag-matrix.sh <lite|desktop|both> "<withheld names>"
set -o errexit -o nounset -o pipefail
case "${1:-both}" in
  lite | desktop) all=("$1") ;;
  *) all=(lite desktop) ;;
esac
out=()
for v in "${all[@]}"; do
  case " ${2:-} " in
    *" $v "*) ;;
    *) out+=("\"$v\"") ;;
  esac
done
(IFS=,; echo "matrix={\"variant\":[${out[*]}]}")
