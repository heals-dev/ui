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
mix test --warnings-as-errors --cover

(cd sdk/js && node --test test/*.test.js)
