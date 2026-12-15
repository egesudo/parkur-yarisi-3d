#!/usr/bin/env bash
# Headless tests for CI (Linux) - same set as run_tests.ps1.
# Usage: GODOT=/path/to/godot ./run_tests.sh [--race]
# Fails if any test exits non-zero or prints a script/parse error (a script that does not
# compile can otherwise end with exit code 0).
set -uo pipefail
GODOT="${GODOT:-godot}"
cd "$(dirname "$0")"
tests=(
  "--fixed-fps 120 -s res://tests/physics_tests.gd"
  "--fixed-fps 120 -s res://tests/lane_test.gd"
  "--fixed-fps 120 -s res://tests/audio_check.gd"
  "--fixed-fps 120 -s res://tests/obstacle_tests.gd"
  "-s res://tests/security_tests.gd"
  "--fixed-fps 120 -s res://tests/hurdle_assist_test.gd"
)
if [[ "${1:-}" == "--race" ]]; then
  tests+=("--fixed-fps 120 -s res://tests/race_test.gd"
          "--fixed-fps 120 -s res://tests/race_test.gd -- res://scenes/levels/stadium.tscn -1 400h"
          "--fixed-fps 120 -s res://tests/hurdle_lead_test.gd")
fi
code=0
for t in "${tests[@]}"; do
  echo "::group::$t"
  # shellcheck disable=SC2086
  out=$("$GODOT" --headless --path . $t 2>&1); rc=$?
  echo "$out"
  echo "::endgroup::"
  if [[ $rc -ne 0 ]] || grep -qE "SCRIPT ERROR|Parse Error|Failed to load script" <<<"$out"; then
    echo "::error::FAILED: $t (exit $rc)"
    code=1
  else
    grep -E "^=== " <<<"$out" | tail -2
  fi
done
exit $code
