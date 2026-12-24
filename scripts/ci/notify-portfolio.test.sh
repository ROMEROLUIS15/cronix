#!/usr/bin/env bash
set -euo pipefail

sender="$(dirname "${BASH_SOURCE[0]}")/notify-portfolio.sh"
scratch="$(mktemp -d)"
export GH_TRACE="$scratch/trace" GH_BODY="$scratch/body"
export PATH="$scratch:$PATH"
export GH_TOKEN="mock-token"

export GITHUB_STEP_SUMMARY="$scratch/summary"
local_json="$scratch/local.json" production_json="$scratch/production.json"
good_local='{"edge_functions":12,"pgtap_asserts":206,"rls_policies":55,"rls_tables":37}'
good_production='{"appointments_total":2143,"active_tenants":7}'
printf '%s\n' "$good_local" > "$local_json"
printf '%s\n' "$good_production" > "$production_json"

cleanup() {
  rm -f "$scratch/gh" "$GH_TRACE" "$GH_BODY" "$GITHUB_STEP_SUMMARY" "$local_json" "$production_json"
  rmdir "$scratch"
}
trap cleanup EXIT

# Arrange: The only gh on the test path prefix is an offline double.
: > "$GH_TRACE"
: > "$GH_BODY"
cat > "$scratch/gh" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
[[ "${GH_TOKEN:-}" == "mock-token" ]] || exit 61
get_endpoint='repos/ROMEROLUIS15/portafolio-luis-romero/contents/cronix-stats.json?ref=main'
post_endpoint='repos/ROMEROLUIS15/portafolio-luis-romero/dispatches'
if [[ "$*" == "api --hostname github.com $get_endpoint --jq .content" ]]; then
  echo GET >> "$GH_TRACE"
  if [[ "${GH_MODE:-}" == get-failure ]]; then
    echo "mock remote read diagnostic" >&2
    exit 62
  fi
  if [[ "${GH_MODE:-}" == invalid-version ]]; then
    printf '%s' '{"version":"not a version"}' | base64
  else
    printf '%s' '{"version":"12.34.56","changelog":[{"msg":"not outbound"}]}' | base64
  fi
elif [[ "$*" == "api --hostname github.com --method POST $post_endpoint --input -" ]]; then
  echo POST >> "$GH_TRACE"
  cat > "$GH_BODY"
  [[ "${GH_MODE:-}" != post-failure ]] || exit 63
else
  echo UNEXPECTED >> "$GH_TRACE"
  exit 64
fi
MOCK
chmod +x "$scratch/gh"

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

run_sender() {
  bash "$sender" "$local_json" "$production_json"
}

base_payload='{
  event_type: "cronix-stats-update",
  client_payload: {
    version: "12.34.56",
    appointments_total: 2143, active_tenants: 7,
    rls_policies: 55, rls_tables: 37, pgtap_asserts: 206, edge_functions: 12
  }
}'

# Act/assert: A run after Tests sends the public totals plus the commit fields.
GH_MODE=success DRY_RUN=false EVENT_NAME=workflow_run run_sender >/dev/null || fail "valid input should dispatch"
[[ "$(cat "$GH_TRACE")" == $'GET\nPOST' ]] || fail "expected one GET followed by one POST"
jq -es ". == [$base_payload | .client_payload += {last_commit_msg: \"Cronix update\", commit_type: \"chore\"}]" \
  "$GH_BODY" >/dev/null || fail "unexpected outbound payload"
echo "PASS: totals with commit fields after Tests"

# Act/assert: Scheduled and manual runs omit the commit fields.
for event in schedule workflow_dispatch; do
  : > "$GH_TRACE"
  : > "$GITHUB_STEP_SUMMARY"
  output="$(DRY_RUN=false EVENT_NAME="$event" run_sender)" || fail "$event should dispatch"
  jq -es ". == [$base_payload]" "$GH_BODY" >/dev/null || fail "$event must omit commit fields"
  grep -q '"appointments_total": 2143' <<< "$output" || fail "$event should print the payload"
  grep -q '"appointments_total": 2143' "$GITHUB_STEP_SUMMARY" || fail "$event should summarize the payload"
  printf 'PASS: %s payload\n' "$event"
done

# Act/assert: A dry run, also the default, prints and never posts.
for dry_run in true ""; do
  : > "$GH_TRACE"
  : > "$GITHUB_STEP_SUMMARY"
  DRY_RUN="$dry_run" EVENT_NAME=workflow_dispatch run_sender >/dev/null || fail "dry run should succeed"
  [[ "$(cat "$GH_TRACE")" == GET ]] || fail "dry run must not POST"
  grep -q '"pgtap_asserts": 206' "$GITHUB_STEP_SUMMARY" || fail "dry run should summarize the payload"
done
echo "PASS: dry run does not POST"

# Act/assert: Fail closed before dispatch, or fail without retrying a POST.
assert_failure() {
  local mode="$1" token="$2" expected_trace="$3" expected_error="$4" output
  : > "$GH_TRACE"
  if output="$(DRY_RUN="${dry:-false}" GH_MODE="$mode" GH_TOKEN="$token" run_sender 2>&1 >/dev/null)"; then
    fail "$mode should fail"
  fi
  [[ "$(cat "$GH_TRACE")" == "$expected_trace" ]] || fail "$mode made unexpected API calls"
  [[ "$output" == "$expected_error" ]] || fail "$mode should report only a fixed error"
  printf 'PASS: %s\n' "$mode"
}

assert_failure missing-token "" "" "GH_TOKEN is required for the portfolio dispatch."
assert_failure get-failure "$GH_TOKEN" GET "Could not read a valid public Cronix version."
assert_failure invalid-version "$GH_TOKEN" GET "Could not read a valid public Cronix version."
assert_failure post-failure "$GH_TOKEN" $'GET\nPOST' "Portfolio dispatch failed; it was not retried."
dry=maybe assert_failure invalid-dry-run "$GH_TOKEN" "" "DRY_RUN must be true or false."

# Act/assert: A partial or malformed metric set is never sent.
for bad in \
  '{"active_tenants":7}' \
  '{"appointments_total":0,"active_tenants":7}' \
  '{"appointments_total":"2143","active_tenants":7}' \
  '{"appointments_total":21.5,"active_tenants":7}' \
  '{"appointments_total":-1,"active_tenants":7}' \
  '{"appointments_total":null,"active_tenants":7}' \
  '{"appointments_total":2143,"active_tenants":7,"client_name":1}' \
  'not json' \
  ''; do
  printf '%s' "$bad" > "$production_json"
  assert_failure "bad-metrics $bad" "$GH_TOKEN" "" "Metrics are missing or invalid; nothing was sent."
done
