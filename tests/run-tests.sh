#!/usr/bin/env bash
# Run every purr test in its own `nix eval` and print a live PASS/FAIL line.
# Nix cannot stream results from one evaluation, hence one eval per test.
#
#   tests/run-tests.sh [pattern]    only tests whose "file :: group :: test" matches (grep -E)
#   nix flake check                 the CI gate
set -uo pipefail
cd "$(dirname "$0")"

RED=$'\033[31m'
GREEN=$'\033[32m'
YELLOW=$'\033[33m'
RESET=$'\033[0m'
pattern="${1:-}"

lib='(builtins.getFlake "github:nix-community/nixpkgs.lib").lib'

lines=$(nix eval --raw --impure --expr "
  builtins.concatStringsSep \"\n\" (
    map (t: \"\${t.file}\t\${t.group}\t\${t.test}\")
      (import ./list-tests.nix { lib = $lib; })
  )
") || {
  echo "failed to enumerate tests" >&2
  exit 1
}

total=0
passed=0
failed=0
failedNames=()

while IFS=$'\t' read -r file group test; do
  [ -n "${file:-}" ] || continue
  name="$file :: $group :: $test"
  if [ -n "$pattern" ] && ! grep -Eq -- "$pattern" <<<"$name"; then
    continue
  fi
  total=$((total + 1))
  # Names go through the environment, so quotes and `$` in them are harmless.
  out=$(PURR_FILE="$file" PURR_GROUP="$group" PURR_TEST="$test" nix eval --raw --impure \
    --expr "let env = builtins.getEnv; in import ./run-one.nix {
      lib = $lib;
      file = env \"PURR_FILE\";
      group = env \"PURR_GROUP\";
      test = env \"PURR_TEST\";
    }" 2>/dev/null)
  if [ "$out" = "[]" ]; then
    passed=$((passed + 1))
    printf '%s[PASS]%s %s\n' "$GREEN" "$RESET" "$name"
  else
    failed=$((failed + 1))
    failedNames+=("$name")
    printf '%s[FAIL]%s %s\n' "$RED" "$RESET" "$name"
    [ -z "$out" ] || printf '    %s\n' "$out"
  fi
done <<<"$lines"

printf '\n  %-9s %d\n  %-9s %d\n  %-9s %d\n' total: "$total" passed: "$passed" failed: "$failed"

if [ "$failed" -gt 0 ]; then
  printf '\n%sFailed tests:%s\n' "$YELLOW" "$RESET"
  printf '    %s\n' "${failedNames[@]}"
  exit 1
fi
