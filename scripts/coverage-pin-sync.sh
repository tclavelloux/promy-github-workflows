#!/usr/bin/env bash
# Sync GoTestCoverageVersion in policy.go, and the go-test-coverage install line of each
# given Makefile, to the version pinned in go-coverage.yml (the `# vX.Y.Z` comment).
# Rewrites only those lines. A Makefile without the install line is skipped; one with
# more than one fails. No file is written unless every check passes.
# Usage: coverage-pin-sync.sh <go-coverage.yml> <policy.go> [Makefile...]
# Writes version=, changed= and files= (space-separated changed paths) to $GITHUB_OUTPUT.
set -euo pipefail

if [ "$#" -lt 2 ]; then
  echo "usage: $0 <go-coverage.yml> <policy.go> [Makefile...]" >&2
  exit 2
fi
workflow=$1
policy=$2
shift 2
makefiles=("$@")
: "${GITHUB_OUTPUT:?GITHUB_OUTPUT must be set}"

re='vladopajic/go-test-coverage@[0-9a-f]{40}[[:space:]]+#[[:space:]]*v([^[:space:]]+)'
matches=$(grep -Eo "$re" "$workflow" || true)
count=$(printf '%s' "$matches" | grep -c . || true)
if [ "$count" -ne 1 ]; then
  echo "::error::$workflow: expected exactly one 'vladopajic/go-test-coverage@<sha> # vX.Y.Z' line, found $count" >&2
  exit 1
fi
version=$(printf '%s' "$matches" | sed -E 's/.*#[[:space:]]*v//')
# The install path is the /v2 module: a new major needs a hand edit of this script,
# coverageInstallRe (makefile.go) and every Makefile, never a silent v2@v3.x pin.
case "$version" in
  2.*) ;;
  *)
    echo "::error::go-coverage.yml pins go-test-coverage v$version, but the install path is the /v2 module: update the module path by hand" >&2
    exit 1
    ;;
esac

const_re='^([[:space:]]*GoTestCoverageVersion[[:space:]]*=[[:space:]]*)"[^"]*"'
const_count=$(grep -Ec "$const_re" "$policy" || true)
if [ "$const_count" -ne 1 ]; then
  echo "::error::$policy: expected exactly one GoTestCoverageVersion line, found $const_count" >&2
  exit 1
fi

current=$(grep -E "$const_re" "$policy" | sed -E 's/^[^"]*"([^"]*)".*/\1/')

tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT
targets=()   # original paths to overwrite
staged=()    # matching rewritten copies

# stage <path> <sed-expr>: write the rewrite to a temp copy; keep it only when it
# differs, and fail unless exactly one line changed.
stage() {
  local path=$1 expr=$2 out changed_lines
  out="$tmpdir/$((${#targets[@]} + 1)).new"
  sed -E "$expr" "$path" > "$out"
  if cmp -s "$path" "$out"; then
    return 0
  fi
  changed_lines=$(diff "$path" "$out" | grep -c '^>' || true)
  if [ "$changed_lines" -ne 1 ]; then
    echo "::error::expected exactly one changed line in $path, got $changed_lines" >&2
    exit 1
  fi
  targets+=("$path")
  staged+=("$out")
}

if [ "$current" != "$version" ]; then
  stage "$policy" "s/$const_re/\\1\"$version\"/"
  if [ "${#targets[@]}" -eq 0 ]; then
    echo "::error::$policy: GoTestCoverageVersion is $current, want $version, but the rewrite changed nothing" >&2
    exit 1
  fi
fi

install_re='go install github\.com/vladopajic/go-test-coverage/v2@v[^[:space:]]+'
for mk in ${makefiles[@]+"${makefiles[@]}"}; do
  if [ ! -f "$mk" ]; then
    echo "::error::$mk: not a file (did the Makefile glob match nothing?)" >&2
    exit 1
  fi
  n=$(grep -Ec "$install_re" "$mk" || true)
  if [ "$n" -eq 0 ]; then
    if grep -Fq 'go-test-coverage/v2@' "$mk"; then
      echo "::error::$mk: mentions go-test-coverage/v2@ but has no recognised 'go install ...@v<x>' line" >&2
      exit 1
    fi
    continue
  fi
  if [ "$n" -ne 1 ]; then
    echo "::error::$mk: expected at most one go-test-coverage install line, found $n" >&2
    exit 1
  fi
  stage "$mk" "s#(go install github\.com/vladopajic/go-test-coverage/v2@v)[^[:space:]]+#\\1$version#"
done

for i in "${!targets[@]}"; do
  cat "${staged[$i]}" > "${targets[$i]}"
done
{
  echo "version=$version"
  if [ "${#targets[@]}" -gt 0 ]; then
    echo "changed=true"
    echo "files=${targets[*]}"
  else
    echo "changed=false"
    echo "files="
  fi
} >> "$GITHUB_OUTPUT"
