#!/usr/bin/env bash
# Confirms that the model the edge functions call exists for this API key.
#
#   ANTHROPIC_API_KEY=sk-ant-... supabase/scripts/check-anthropic-model.sh [model-id]
#
# The id defaults to $ANTHROPIC_MODEL, then to the functions' built-in default.
# Exit 0: the id is available. Exit 1: it is not, and the ids that are get listed.
# Set the one you want with: supabase secrets set ANTHROPIC_MODEL=<id>
set -euo pipefail

default="$(sed -n 's/^export const DEFAULT_MODEL = "\(.*\)";$/\1/p' \
  "$(dirname "$0")/../functions/_shared/anthropic.ts")"
model="${1:-${ANTHROPIC_MODEL:-$default}}"
: "${ANTHROPIC_API_KEY:?set ANTHROPIC_API_KEY}"

api() {
  curl -sS -w '\n%{http_code}' "https://api.anthropic.com$1" \
    -H "x-api-key: $ANTHROPIC_API_KEY" -H "anthropic-version: 2023-06-01"
}

answer="$(api "/v1/models/$model")"
status="${answer##*$'\n'}"
if [ "$status" = 200 ]; then
  echo "ok: $model is available"
  exit 0
fi
echo "NOT AVAILABLE: $model (HTTP $status)" >&2
echo "${answer%$'\n'*}" >&2
echo "Models this key can use (GET /v1/models):" >&2
api "/v1/models?limit=1000" | sed '$d' | grep -o '"id": *"[^"]*"' | sed 's/"id": *"\(.*\)"/  \1/' >&2
exit 1
