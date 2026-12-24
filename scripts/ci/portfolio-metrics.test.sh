#!/usr/bin/env bash
set -euo pipefail

collector="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/portfolio-metrics.sh"
repo="$(cd "$(dirname "$collector")/../.." && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "${scratch:?}"' EXIT
export PATH="$scratch/bin:$PATH" TRACE="$scratch/trace"
mkdir "$scratch/bin"

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

# Arrange: offline doubles for curl, supabase and docker.
cat > "$scratch/bin/curl" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
config="$(cat)"
[[ "$config" == *'apikey: test-service-key'* && "$config" == *'Bearer test-service-key'* ]] || exit 61
[[ "$*" != *test-service-key* ]] || exit 62
url="${!#}"
printf '%s\n' "$*" >> "$TRACE"
case "${MODE:-}" in
  network) echo "secret diagnostic" >&2; exit 7 ;;
  http-500) printf 'secret body\n500'; exit 0 ;;
  http-401) printf 'secret body\n401'; exit 0 ;;
  flaky) [[ -e "$TRACE.flaked" ]] || { : > "$TRACE.flaked"; exit 7; } ;;
esac
head_reply() {
  printf 'HTTP/2 206\r\ncontent-type: application/json\r\nContent-Range: %s\r\n\r\n\n206' "$1"
}
case "$url" in
  */rest/v1/businesses\?select=id\&slug=eq.e2e-test)
    if [[ "${MODE:-}" == no-fixture ]]; then printf '[]\n200'
    elif [[ "${MODE:-}" == bad-fixture ]]; then printf '[{"id":"x&or=1"}]\n200'
    else printf '[{"id":"11111111-2222-3333-4444-555555555555"}]\n200'; fi ;;
  */rest/v1/appointments\?*) head_reply "${TOTAL_RANGE:-0-999/2143}" ;;
  */rest/v1/businesses\?*) head_reply "${ACTIVE_RANGE:-0-6/7}" ;;
  *) exit 64 ;;
esac
MOCK
cat > "$scratch/bin/supabase" <<'MOCK'
#!/usr/bin/env bash
[[ "$*" == "test db" ]] || exit 64
printf 'Files=6, Tests=%s,  0 wallclock secs\nResult: %s\n' "${TESTS:-206}" "${RESULT:-PASS}"
exit "${TEST_EXIT:-0}"
MOCK
printf '#!/usr/bin/env bash\necho "sleep $*" >> "$TRACE.sleep"\n' > "$scratch/bin/sleep"
cat > "$scratch/bin/docker" <<'MOCK'
#!/usr/bin/env bash
[[ "$1 $2 $3" == "exec supabase_db_cronix psql" ]] || exit 64
case "$*" in
  *pg_policies*) echo "${POLICIES:-55}" ;;
  *relrowsecurity*) echo 37 ;;
  *) exit 64 ;;
esac
MOCK
chmod +x "$scratch/bin/"*

export SUPABASE_URL="https://example.invalid" SUPABASE_SERVICE_ROLE_KEY="test-service-key"
production() { : > "$TRACE"; rm -f "$TRACE.flaked"; bash "$collector" production; }

# Counts come from Content-Range and the fixture business is excluded.
output="$(production 2>&1)" || fail "production counts should succeed"
jq -e '. == {appointments_total: 2143, active_tenants: 7}' <<< "$output" >/dev/null || fail "unexpected counts: $output"
grep -q 'appointments?select=id&business_id=neq.11111111-2222-3333-4444-555555555555' "$TRACE" || fail "fixture appointments not excluded"
grep -q 'businesses?select=id,appointments!appointments_business_id_fkey!inner(id)&appointments.created_at=gte.....-..-..T..:..:..Z&id=neq.11111111-' "$TRACE" || fail "fixture tenant not excluded"
[[ "$(grep -c -- '--head' "$TRACE")" == 2 ]] || fail "counts must use HEAD"
[[ "$(grep -c 'Prefer: count=exact' "$TRACE")" == 2 ]] || fail "counts must be exact"
grep -rq test-service-key "$TRACE" && fail "key reached argv"
cutoff="$(grep -oE 'created_at=gte\.[0-9TZ:-]+' "$TRACE")"
age=$(($(date +%s) - $(date -d "${cutoff#*gte.}" +%s)))
((age >= 30 * 86400 - 5 && age <= 30 * 86400 + 60)) || fail "the active window should be 30 days: $age s"
echo "PASS: exact counts without the fixture or the key"

grep -q "TEST_SLUG *= *'e2e-test'" "$repo/scripts/setup-e2e-data.ts" || fail "fixture slug drifted"
echo "PASS: fixture slug matches setup-e2e-data.ts"

output="$(MODE=no-fixture production 2>&1)" || fail "no fixture should count everything"
grep -q 'neq' "$TRACE" && fail "no fixture means no exclusion"
echo "PASS: absent fixture"

MODE=flaky production >/dev/null 2>&1 || fail "one network error should be retried"
[[ "$(cat "$TRACE.sleep")" == "sleep 5" ]] || fail "the retry should wait"
echo "PASS: one retry"

assert_refused() {
  local name="$1" requests="$2" reason="${3:-}" output
  if output="$(production 2>&1)"; then fail "$name should fail"; fi
  [[ "$output" == "${reason:+Request to businesses failed: $reason.$'\n'}Could not read production totals." ]] || fail "$name should report only a fixed error: $output"
  [[ -z "$requests" || "$(wc -l < "$TRACE")" == "$requests" ]] || fail "$name made unexpected requests"
  printf 'PASS: %s refused\n' "$name"
}
MODE=network assert_refused network 2 'curl exit 7'
MODE=http-500 assert_refused http-500 2 'HTTP 500'
MODE=http-401 assert_refused http-401 1 'HTTP 401'
MODE=bad-fixture assert_refused bad-fixture 1
TOTAL_RANGE='*/0' assert_refused zero-total ""
ACTIVE_RANGE='*/0' assert_refused zero-active ""
TOTAL_RANGE='0-999/*' assert_refused unknown-total ""
ACTIVE_RANGE='garbage' assert_refused malformed-range ""
SUPABASE_SERVICE_ROLE_KEY='' assert_refused missing-key ""
SUPABASE_URL='http://example.invalid' assert_refused plain-http ""

# Local counts: repository functions, passed pgTAP assertions and RLS catalog.
root="$scratch/repo"
mkdir -p "$root/supabase/functions/one" "$root/supabase/functions/two" "$root/supabase/functions/_shared" \
  "$root/supabase/functions/empty" "$root/supabase/tests"
: > "$root/supabase/functions/one/index.ts"
: > "$root/supabase/functions/two/index.ts"
: > "$root/supabase/functions/_shared/index.ts"
printf 'SELECT plan(103);\n' > "$root/supabase/tests/a.sql"
printf 'SELECT plan(103);\n' > "$root/supabase/tests/b.sql"
local_metrics() { (cd "$root" && bash "$collector" local); }

output="$(local_metrics 2>/dev/null)" || fail "local counts should succeed"
jq -e '. == {edge_functions: 2, pgtap_asserts: 206, rls_policies: 55, rls_tables: 37}' <<< "$output" >/dev/null ||
  fail "unexpected local counts: $output"
echo "PASS: local counts"

assert_local_refused() {
  if local_metrics >"$scratch/out" 2>/dev/null; then fail "$1 should fail"; fi
  [[ ! -s "$scratch/out" ]] || fail "$1 printed a partial result"
  printf 'PASS: %s refused\n' "$1"
}
TEST_EXIT=1 assert_local_refused test-failure
RESULT=FAIL assert_local_refused result-fail
TESTS=205 assert_local_refused count-below-plan
POLICIES=0 assert_local_refused zero-policies
POLICIES=abc assert_local_refused malformed-policies
printf 'SELECT skip(1);\n' >> "$root/supabase/tests/b.sql"
assert_local_refused skipped-assertions
