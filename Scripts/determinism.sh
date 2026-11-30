#!/bin/bash
# Determinism gate (analyzerkit ADR-0034): same inputs must produce byte-identical
# output across repeated runs and across shuffled input file orders.
set -euo pipefail
cd "$(dirname "$0")/.."

BIN="${1:-$(swift build --show-bin-path)/deadwood}"
TARGET="${2:-Sources}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

run_cmd() {
  local out="$1"; shift
  local status=0
  "$BIN" analyze "$@" --format json --no-cache --relative-to . > "$out" 2> "$TMP/stderr" || status=$?
  if [ "$status" -ne 0 ] && [ "$status" -ne 1 ]; then
    echo "FAIL: deadwood exited $status:" >&2
    cat "$TMP/stderr" >&2
    exit "$status"
  fi
}

run_cmd "$TMP/run1.json" "$TARGET"
run_cmd "$TMP/run2.json" "$TARGET"
if ! cmp -s "$TMP/run1.json" "$TMP/run2.json"; then
  echo "FAIL: deadwood analyze output differs between two consecutive runs" >&2
  diff -u "$TMP/run1.json" "$TMP/run2.json" | head -40 >&2
  exit 1
fi

FILES=()
while IFS= read -r f; do
  FILES+=("$f")
done < <(find "$TARGET" -name '*.swift' -type f | python3 -c '
import random, sys
lines = [l.rstrip("\n") for l in sys.stdin if l.strip()]
random.Random(42).shuffle(lines)
print("\n".join(lines))
')

if [ "${#FILES[@]}" -gt 1 ]; then
  run_cmd "$TMP/run3.json" "${FILES[@]}"
  if ! cmp -s "$TMP/run1.json" "$TMP/run3.json"; then
    echo "FAIL: deadwood analyze output differs when input file order is shuffled" >&2
    diff -u "$TMP/run1.json" "$TMP/run3.json" | head -40 >&2
    exit 1
  fi
fi

echo "determinism: deadwood analyze is byte-identical across repeated and shuffled runs (${#FILES[@]} files)"
