#!/usr/bin/env bash
# Measures the public totals sent to the portfolio. Run from the repository root.
#   local       edge functions, plus pgTAP and RLS counts from the running local database
#   production  appointment and tenant counts; only counts leave the database
# Prints one JSON object, or nothing and a non-zero status.
set -euo pipefail

readonly fixture_slug='e2e-test' # TEST_SLUG in scripts/setup-e2e-data.ts

die() {
  echo "$1" >&2
  exit 1
}

positive() {
  [[ "$1" =~ ^[1-9][0-9]*$ ]]
}

local_metrics() {
  local fail='Could not measure the local totals.'
  local functions=0 index name planned output passed policies tables

  for index in supabase/functions/*/index.ts; do
    [[ -f "$index" ]] || continue
    name="${index%/index.ts}"
    [[ "${name##*/}" == _* ]] || functions=$((functions + 1))
  done

  # A skipped or TODO assertion would be counted as run without having passed.
  if grep -qiE '\b(skip|todo|todo_start)[[:space:]]*\(' supabase/tests/*.sql; then
    die "pgTAP skip/todo assertions cannot be counted as passed."
  fi
  planned="$(sed -nE 's/^[[:space:]]*SELECT[[:space:]]+(\*[[:space:]]+FROM[[:space:]]+)?plan\([[:space:]]*([0-9]+)[[:space:]]*\).*/\2/Ip' \
    supabase/tests/*.sql | awk '{ sum += $1 } END { print sum + 0 }')"

  if ! output="$(supabase test db 2>&1)"; then
    printf '%s\n' "$output" >&2
    die "pgTAP tests failed."
  fi
  printf '%s\n' "$output" >&2
  grep -qE '^Result: PASS' <<< "$output" || die "pgTAP did not report a passing result."
  passed="$(sed -nE 's/^Files=[0-9]+, Tests=([0-9]+),.*/\1/p' <<< "$output")"
  positive "$passed" && [[ "$passed" == "$planned" ]] ||
    die "pgTAP passed count does not match the planned assertions ($planned)."

  query() {
    docker exec supabase_db_cronix psql -U postgres -d postgres -v ON_ERROR_STOP=1 -Atc "$1"
  }
  policies="$(query "select count(*) from pg_policies where schemaname = 'public'")" || die "$fail"
  tables="$(query "select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind in ('r', 'p') and c.relrowsecurity")" || die "$fail"
  positive "$functions" && positive "$policies" && positive "$tables" || die "$fail"

  jq -n --argjson functions "$functions" --argjson asserts "$passed" \
    --argjson policies "$policies" --argjson tables "$tables" \
    '{edge_functions: $functions, pgtap_asserts: $asserts, rls_policies: $policies, rls_tables: $tables}'
}

# GET or HEAD against PostgREST. The key travels through stdin, never through argv.
# Retries once, after a pause, on a network error or a 5xx. A failure reports only the
# table and the HTTP status (or curl exit code), never a response body.
request() {
  local path="$1" attempt output status reason=''
  shift
  for attempt in 1 2; do
    [[ "$attempt" == 1 ]] || sleep 5
    if output="$(
      printf 'header = "apikey: %s"\nheader = "Authorization: Bearer %s"\n' \
        "$SUPABASE_SERVICE_ROLE_KEY" "$SUPABASE_SERVICE_ROLE_KEY" |
        curl -q --silent --globoff --config - --connect-timeout 10 --max-time 30 \
          --write-out '\n%{http_code}' "$@" "${SUPABASE_URL%/}/rest/v1/$path" 2>/dev/null
    )"; then
      status="${output##*$'\n'}"
      case "$status" in
        200 | 206)
          printf '%s' "${output%$'\n'*}"
          return 0
          ;;
        5??) reason="HTTP $status" ;;
        *)
          reason="HTTP $status"
          break
          ;;
      esac
    else
      reason="curl exit $?"
    fi
  done
  echo "Request to ${path%%\?*} failed: $reason." >&2
  return 1
}

# Prints the total from the Content-Range header of an exact-count HEAD request.
count() {
  local headers total
  headers="$(request "$1" --head --header 'Prefer: count=exact')" || return 1
  total="$(tr -d '\r' <<< "$headers" |
    sed -nE 's#^content-range:[[:space:]]*([0-9]+-[0-9]+|\*)/([0-9]+)$#\2#Ip')"
  positive "$total" || return 1
  printf '%s' "$total"
}

production_metrics() {
  local fail='Could not read production totals.'
  local body fixture since total active without_business='' without_id=''

  [[ "${SUPABASE_URL:-}" == https://* && "${SUPABASE_SERVICE_ROLE_KEY:-}" =~ ^[A-Za-z0-9._-]+$ ]] || die "$fail"

  body="$(request "businesses?select=id&slug=eq.$fixture_slug")" || die "$fail"
  fixture="$(jq -er 'if type == "array" and length == 0 then ""
    elif type == "array" and length == 1 then .[0].id | strings
    else error("unexpected") end' <<< "$body" 2>/dev/null)" || die "$fail"
  if [[ -n "$fixture" ]]; then
    [[ "$fixture" =~ ^[0-9a-fA-F-]{36}$ ]] || die "$fail"
    # Excluded by id: filtering with neq on slug would also drop businesses without one.
    without_business="&business_id=neq.$fixture"
    without_id="&id=neq.$fixture"
  fi

  since="$(date -u -d '30 days ago' +%Y-%m-%dT%H:%M:%SZ)"
  total="$(count "appointments?select=id$without_business")" || die "$fail"
  # The foreign key is named so the embed stays unambiguous; !inner counts each business once.
  active="$(count "businesses?select=id,appointments!appointments_business_id_fkey!inner(id)&appointments.created_at=gte.$since$without_id")" || die "$fail"

  jq -n --argjson total "$total" --argjson active "$active" \
    '{appointments_total: $total, active_tenants: $active}'
}

case "${1:-}" in
  local) local_metrics ;;
  production) production_metrics ;;
  *) die "Usage: portfolio-metrics.sh local|production" ;;
esac
