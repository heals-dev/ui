#!/usr/bin/env bash
# tools/ci.sh in the Elixir image heals-dev/app pins, as CI runs it. The
# agents checkout must be inside this repository for the container to see
# it: CI puts it at ./agents (AGENT_KIT_PATH=agents/agent_kit). An empty
# AGENT_KIT_PATH takes agent_kit from Hex (heals_agent_kit), as releases do.
#
# The Ecto store's tests need Postgres: CI shares the runner's network
# (Postgres on 5433); locally pass HEALS_CI_NETWORK=container:heals-dev-postgres-1
# and HEALS_UI_DB_URL=postgres://heals:heals-dev-only@localhost:5432/heals_ui_test.
set -euo pipefail
cd "$(dirname "$0")/.."
image="public.ecr.aws/docker/library/elixir@sha256:f24f6348953c1e7d2df22cf33c8290f1471c759fa081d2f8f7d21e7556d8e396"
# Pulled first, with retries: the mirror throttles anonymous pulls from
# shared runners ("toomanyrequests: Rate exceeded"), briefly.
for wait in 10 20 40 80 0; do
  docker image inspect "$image" >/dev/null 2>&1 && break
  docker pull -q "$image" && break
  [ "$wait" -gt 0 ] || { echo "could not pull $image" >&2; exit 1; }
  echo "pull failed; retrying in ${wait}s" >&2
  sleep "$wait"
done

exec docker run --rm \
  --network "${HEALS_CI_NETWORK:-host}" \
  -e MIX_ENV=test -e AGENT_KIT_PATH="${AGENT_KIT_PATH-agents/agent_kit}" \
  -e HEALS_UI_REQUIRE_DB=1 -e GITHUB_ACTIONS \
  -e HEALS_UI_DB_URL="${HEALS_UI_DB_URL:-postgres://heals:heals-dev-only@localhost:5433/heals_ui_test}" \
  -e MIX_HOME=/work/.ci/mix -e HEX_HOME=/work/.ci/hex \
  -v "$PWD:/work" -w /work \
  "$image" \
  bash -c 'apt-get update -qq >/dev/null && apt-get install -y -qq nodejs >/dev/null && mix local.hex --force --if-missing >/dev/null && mix local.rebar --force --if-missing >/dev/null && tools/ci.sh'
