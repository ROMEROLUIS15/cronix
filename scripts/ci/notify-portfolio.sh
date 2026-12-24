#!/usr/bin/env bash
# Usage: notify-portfolio.sh LOCAL_METRICS.json PRODUCTION_METRICS.json
# DRY_RUN=false sends; unset or true only prints. EVENT_NAME=workflow_run adds the commit fields.
set -euo pipefail

readonly portfolio='repos/ROMEROLUIS15/portafolio-luis-romero'

if [[ -z "${GH_TOKEN:-}" ]]; then
  echo "GH_TOKEN is required for the portfolio dispatch." >&2
  exit 1
fi

dry_run="${DRY_RUN:-true}"
if [[ "$dry_run" != true && "$dry_run" != false ]]; then
  echo "DRY_RUN must be true or false." >&2
  exit 1
fi

# Every total must be present and be a positive integer: a partial set is never sent.
if ! metrics="$(
  jq -ces '
    select(length == 2 and all(.[]; type == "object")) | add |
    select(
      keys == ["active_tenants", "appointments_total", "edge_functions",
               "pgtap_asserts", "rls_policies", "rls_tables"] and
      all(.[]; type == "number" and . > 0 and . == floor)
    )
  ' "$@" 2>/dev/null
)"; then
  echo "Metrics are missing or invalid; nothing was sent." >&2
  exit 1
fi

if ! version="$(
  {
    gh api --hostname github.com "$portfolio/contents/cronix-stats.json?ref=main" --jq .content |
      base64 --decode |
      jq -ers '
        select(length == 1) | .[0].version | strings |
        select(length <= 32 and test("\\A[0-9]+\\.[0-9]+\\.[0-9]+\\z"))
      '
  } 2>/dev/null
)"; then
  echo "Could not read a valid public Cronix version." >&2
  exit 1
fi

payload="$(
  jq -n --arg version "$version" --argjson metrics "$metrics" --arg event "${EVENT_NAME:-}" '{
    event_type: "cronix-stats-update",
    client_payload: ({version: $version} + $metrics +
      if $event == "workflow_run" then {last_commit_msg: "Cronix update", commit_type: "chore"} else {} end)
  }'
)"

printf '%s\n' "$payload"
if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
  printf '### Portfolio payload (dry run: %s)\n\n```json\n%s\n```\n' "$dry_run" "$payload" >> "$GITHUB_STEP_SUMMARY"
fi
[[ "$dry_run" == false ]] || exit 0

if ! printf '%s' "$payload" |
  gh api --hostname github.com --method POST "$portfolio/dispatches" --input - >/dev/null 2>&1; then
  echo "Portfolio dispatch failed; it was not retried." >&2
  exit 1
fi
