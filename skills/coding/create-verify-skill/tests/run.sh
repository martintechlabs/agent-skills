#!/usr/bin/env bash
# Runs every tests/*.test.sh suite. No network. Exits non-zero if any suite fails.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
fail=0
for suite in "$here"/*.test.sh; do
  echo "# $(basename "$suite")"
  bash "$suite" || fail=1
done
exit $fail
