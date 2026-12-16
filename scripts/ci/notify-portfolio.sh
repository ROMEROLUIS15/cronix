#!/usr/bin/env bash
set -euo pipefail

readonly portfolio='repos/ROMEROLUIS15/portafolio-luis-romero'

if [[ -z "${GH_TOKEN:-}" ]]; then
  echo "GH_TOKEN is required for the portfolio dispatch." >&2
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

if ! {
  jq -n --arg version "$version" '{
    event_type: "cronix-stats-update",
    client_payload: {
      version: $version,
      last_commit_msg: "Cronix update",
      commit_type: "chore"
    }
  }' |
    gh api --hostname github.com --method POST "$portfolio/dispatches" --input -
} >/dev/null 2>&1; then
  echo "Portfolio dispatch failed; it was not retried." >&2
  exit 1
fi
