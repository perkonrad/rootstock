#!/bin/bash
# Runs the Git layer tests in throwaway folders, three groups at a time.
cd "$(dirname "$0")/.." || exit 2
base="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/rootstock.XXXXXX")" && pwd -P)"
pids=()
# Stop at once if a script doesn't parse, rather than repeating one mistake in every test.
if "${GODOT:-godot}" --headless --path . --check-only -s tests/run_tests.gd 2>&1 | grep -A1 "SCRIPT ERROR"; then exit 1; fi
for part in 0 1 2; do
  mkdir "$base/$part"
  ROOTSTOCK_PART=$part ROOTSTOCK_TEST_DIR="$base/$part" "${GODOT:-godot}" --headless --path . -s tests/run_tests.gd > "$base/$part.log" 2>&1 &
  pids+=($!)
done
code=0
for pid in "${pids[@]}"; do wait "$pid" || code=1; done
cat "$base"/*.log
# A script error ends a test early, so it counts as a failure even if no check failed.
if grep -q "SCRIPT ERROR" "$base"/*.log; then echo "FAILED: a test stopped on a script error"; code=1; fi
rm -rf "$base"
exit $code
