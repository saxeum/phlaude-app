#!/usr/bin/env bash
# Smoke test for the API Gateway edge in front of the ALB.
#
# Verifies gateway semantics (NOT the app's stateful behaviour, which is
# flaky with desired_count=2 + in-memory store):
#   * dual-token gate: missing apitoken/wstoken -> 4xx JSON envelope
#   * verb pass-through: GET stays GET (HTTP_PROXY must not rewrite the verb)
#   * happy paths: list + health return 200
#   * error envelope shape: {"message": ...}
#
# Usage: ./test-api-gateway.sh
#   API_URL   override the invoke URL (default: terraform output)
#   APITOKEN / WSTOKEN  override the header tokens (default: dummy values)
set -uo pipefail
cd "$(dirname "$(readlink -f "$0")")"

API_URL="${API_URL:-$(terraform output -raw api_invoke_url 2>/dev/null)}"
APITOKEN="${APITOKEN:-test-apitoken}"
WSTOKEN="${WSTOKEN:-test-wstoken}"
AUTH=(-H "apitoken: ${APITOKEN}" -H "wstoken: ${WSTOKEN}")

pass=0; fail=0
green() { printf '\033[32m%s\033[0m' "$1"; }
red()   { printf '\033[31m%s\033[0m' "$1"; }

# check <description> <expected-status> <curl args...>
check() {
  local desc="$1" want="$2"; shift 2
  local out code
  out=$(curl -sS -m 15 -o /tmp/agw_body.$$ -w '%{http_code}' "$@" 2>/tmp/agw_err.$$) || true
  code="$out"
  local body; body=$(cat /tmp/agw_body.$$ 2>/dev/null || true)
  rm -f /tmp/agw_body.$$ /tmp/agw_err.$$
  if [ "$code" = "$want" ]; then
    printf '  %s %s (HTTP %s)\n' "$(green PASS)" "$desc" "$code"; pass=$((pass+1))
  else
    printf '  %s %s (expected %s, got %s)\n      body: %s\n' "$(red FAIL)" "$desc" "$want" "$code" "$body" >&2
    fail=$((fail+1))
  fi
}

# check_contains <description> <substring> <curl args...>
check_contains() {
  local desc="$1" needle="$2"; shift 2
  local body
  body=$(curl -sS -m 15 "$@" 2>/dev/null || true)
  if printf '%s' "$body" | grep -qF "$needle"; then
    printf '  %s %s\n' "$(green PASS)" "$desc"; pass=$((pass+1))
  else
    printf '  %s %s (needle %q not in: %s)\n' "$(red FAIL)" "$desc" "$needle" "$body" >&2
    fail=$((fail+1))
  fi
}

echo "API Gateway smoke test"
echo "  url: ${API_URL}"
echo

echo "Edge gate (expect 4xx + JSON envelope):"
check "GET /customers with no tokens"      400 "${API_URL}/customers"
check "GET /customers with apitoken only"  400 -H "apitoken: ${APITOKEN}" "${API_URL}/customers"
check "GET /customers with wstoken only"   400 -H "wstoken: ${WSTOKEN}" "${API_URL}/customers"
check_contains "gate returns {\"message\":...}" '"message"' "${API_URL}/customers"

echo
echo "Verb pass-through + happy paths (expect 200):"
check "GET /customers (both tokens)"       200 "${AUTH[@]}" "${API_URL}/customers"
check "GET /actuator/health/readiness"     200 "${AUTH[@]}" "${API_URL}/actuator/health/readiness"
check_contains "health reports UP"         '"status":"UP"' "${AUTH[@]}" "${API_URL}/actuator/health/readiness"
check_contains "list returns a JSON array"  '[' "${AUTH[@]}" "${API_URL}/customers"

echo
echo "Write path (expect 201; not asserted across calls - see README):"
check "POST /customers" 201 "${AUTH[@]}" -H 'Content-Type: application/json' \
  -d '{"name":"Gateway Smoke","email":"smoke@example.com"}' "${API_URL}/customers"

echo
if [ "$fail" -eq 0 ]; then
  printf '%s  %d passed, 0 failed\n' "$(green '==>')" "$pass"
  exit 0
else
  printf '%s  %d passed, %d failed\n' "$(red '==>')" "$pass" "$fail"
  exit 1
fi
