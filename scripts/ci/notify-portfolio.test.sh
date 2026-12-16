#!/usr/bin/env bash
set -euo pipefail

sender="$(dirname "${BASH_SOURCE[0]}")/notify-portfolio.sh"
scratch="$(mktemp -d)"
export GH_TRACE="$scratch/trace" GH_BODY="$scratch/body"
export PATH="$scratch:$PATH"
export GH_TOKEN="mock-token"

cleanup() {
  unlink "$scratch/gh"
  unlink "$GH_TRACE"
  unlink "$GH_BODY"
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

# Act/assert: Send exactly the permitted fields to the fixed endpoint.
GH_MODE=success bash "$sender" || fail "valid public version should dispatch"
[[ "$(cat "$GH_TRACE")" == $'GET\nPOST' ]] || fail "expected one GET followed by one POST"
jq -es '. == [{
  event_type: "cronix-stats-update",
  client_payload: {
    version: "12.34.56",
    last_commit_msg: "Cronix update",
    commit_type: "chore"
  }
}]' "$GH_BODY" >/dev/null || fail "unexpected outbound payload"
echo "PASS: public version and generic metadata only"

# Act/assert: Fail closed before dispatch, or fail without retrying a POST.
assert_failure() {
  local mode="$1" token="$2" expected_trace="$3" expected_error="$4" output
  : > "$GH_TRACE"
  if output="$(GH_MODE="$mode" GH_TOKEN="$token" bash "$sender" 2>&1)"; then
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
