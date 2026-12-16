#!/usr/bin/env bash
# The checks CI runs: the Elixir library, then the browser SDK.
# agent_kit comes from a heals-dev/agents checkout: ../agents by default,
# AGENT_KIT_PATH (relative to this repository's root, or absolute) otherwise.
set -euo pipefail
cd "$(dirname "$0")/.."

mix deps.get --check-locked
mix hex.audit
mix deps.audit
mix format --check-formatted
mix compile --warnings-as-errors --force
mix credo --strict
# On GitHub, failing tests also go out as annotations: the run's log needs a
# signed-in reader, annotations don't (they are public).
log="$(mktemp)"
set +e
mix test --warnings-as-errors --cover 2>&1 | tee "$log"
status=${PIPESTATUS[0]}
set -e
if [ "$status" -ne 0 ]; then
  if [ "${GITHUB_ACTIONS:-}" = true ]; then
    grep -E -A20 '^ +[0-9]+\) test' "$log" | head -c 30000 \
      | awk 'BEGIN { ORS = "%0A" } { gsub(/%/, "%25"); gsub(/\r/, "%0D"); print }' \
      | sed 's/^/::error title=mix test failures::/'
    echo
  fi
  rm -f "$log"; exit "$status"
fi
rm -f "$log"

(cd sdk/js && node --test test/*.test.js)
