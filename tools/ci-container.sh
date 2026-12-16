#!/usr/bin/env bash
# tools/ci.sh in the Elixir image heals-dev/app pins, as CI runs it. The
# agents checkout must be inside this repository for the container to see
# it: CI puts it at ./agents (AGENT_KIT_PATH=agents/agent_kit).
set -euo pipefail
cd "$(dirname "$0")/.."
image="elixir@sha256:f24f6348953c1e7d2df22cf33c8290f1471c759fa081d2f8f7d21e7556d8e396"
exec docker run --rm \
  -e MIX_ENV=test -e AGENT_KIT_PATH="${AGENT_KIT_PATH:-agents/agent_kit}" \
  -e MIX_HOME=/work/.ci/mix -e HEX_HOME=/work/.ci/hex \
  -v "$PWD:/work" -w /work \
  "$image" \
  bash -c 'apt-get update -qq >/dev/null && apt-get install -y -qq nodejs >/dev/null && mix local.hex --force --if-missing >/dev/null && mix local.rebar --force --if-missing >/dev/null && tools/ci.sh'
