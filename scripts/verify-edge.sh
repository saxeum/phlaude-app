#!/usr/bin/env bash
# Assert the edge is what the stack says it is.
#
#   ./scripts/verify-edge.sh           account-side facts (WAF, logging, headers)
#   ./scripts/verify-edge.sh --live    also what a viewer actually gets
#   ./scripts/verify-edge.sh --burst   also trip the rate rule (your IP stays
#                                      blocked for the rest of the 5-minute
#                                      window)
#
# Exit status is 0 when every check passes, 1 otherwise. HTTP checks need the
# stack to have propagated; control-plane facts are immediate.
set -uo pipefail

BASE="${BASE:-https://api.phlaude.com}"
PROJECT="${PROJECT:-phlaude-app}"
WAF_REGION="${WAF_REGION:-us-east-1}"

LIVE=0
BURST=0
for arg in "$@"; do
  case "$arg" in
    --live) LIVE=1 ;;
    --burst) LIVE=1; BURST=1 ;;
    -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done

fails=0
ok() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fails=$((fails + 1)); }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (got '$2', want '$3')"; fi; }

host="${BASE#http://}"; host="${host#https://}"; host="${host%%/*}"

dist=$(aws cloudfront list-distributions \
  --query "DistributionList.Items[?contains(Aliases.Items, '${host}')].Id | [0]" \
  --output text)
if [ -z "$dist" ] || [ "$dist" = "None" ]; then
  echo "no CloudFront distribution aliased ${host}" >&2
  exit 1
fi

# --- WAF: attached, rate rule at the expected limit, managed baseline on.
acl_arn=$(aws cloudfront get-distribution-config --id "$dist" \
  --query 'DistributionConfig.WebACLId' --output text)
acl=$(aws wafv2 list-web-acls --scope CLOUDFRONT --region "$WAF_REGION" \
  --query "WebACLs[?Name=='${PROJECT}-edge'].ARN" --output text)
eq "web ACL ${PROJECT}-edge exists" "$([ -n "$acl" ] && echo yes || echo no)" yes

if [ -n "$acl" ]; then
  eq "distribution is attached to it" "$acl_arn" "$acl"

  rate=$(aws wafv2 get-web-acl --name "${PROJECT}-edge" --scope CLOUDFRONT \
    --region "$WAF_REGION" \
    --query "WebACL.Rules[?Name=='rate-limit'].Statement.RateBasedStatement.Limit | [0]" \
    --output text)
  eq "rate rule limit (per 5 min per IP)" "$rate" 100

  group=$(aws wafv2 get-web-acl --name "${PROJECT}-edge" --scope CLOUDFRONT \
    --region "$WAF_REGION" \
    --query "WebACL.Rules[?Name=='aws-common'].Statement.ManagedRuleGroupStatement.Name | [0]" \
    --output text)
  eq "managed baseline rule group" "$group" AWSManagedRulesCommonRuleSet
else
  bad "distribution has no WAF ACL"
fi

# --- Access logging: on, into the project's bucket.
logging=$(aws cloudfront get-distribution-config --id "$dist" \
  --query 'DistributionConfig.Logging.Enabled' --output text)
eq "access logging enabled" "$logging" True

bucket=$(aws cloudfront get-distribution-config --id "$dist" \
  --query 'DistributionConfig.Logging.Bucket' --output text)
case "$bucket" in
  *"${PROJECT}-logs-"*) ok "logs land in ${bucket}" ;;
  *) bad "log bucket is '${bucket}'" ;;
esac

# --- Security headers policy.
policy=$(aws cloudfront list-response-headers-policies \
  --query "ResponseHeadersPolicyList.Items[?ResponseHeadersPolicy.ResponseHeadersPolicyConfig.Name=='${PROJECT}-security'].ResponseHeadersPolicy.Id | [0]" \
  --output text)
if [ -z "$policy" ] || [ "$policy" = "None" ]; then
  bad "response headers policy ${PROJECT}-security exists"
else
  cto=$(aws cloudfront get-response-headers-policy --id "$policy" \
    --query 'ResponseHeadersPolicy.ResponseHeadersPolicyConfig.SecurityHeadersConfig.ContentTypeOptions.Override' \
    --output text)
  eq "X-Content-Type-Options: nosniff" "$cto" True

  frame=$(aws cloudfront get-response-headers-policy --id "$policy" \
    --query 'ResponseHeadersPolicy.ResponseHeadersPolicyConfig.SecurityHeadersConfig.FrameOptions.FrameOption' \
    --output text)
  eq "X-Frame-Options" "$frame" DENY

  hsts=$(aws cloudfront get-response-headers-policy --id "$policy" \
    --query 'ResponseHeadersPolicy.ResponseHeadersPolicyConfig.SecurityHeadersConfig.StrictTransportSecurity.AccessControlMaxAgeSec' \
    --output text)
  eq "HSTS max-age" "$hsts" 31536000
fi

# --- What a viewer gets.
header_is() {
  curl -sSI "$BASE/customers" | tr -d '\r' | grep -qi "^$1: *$2$"
}

if [ "$LIVE" = 1 ]; then
  eq "GET /customers" "$(curl -sS -o /dev/null -w '%{http_code}' "$BASE/customers")" 200

  if header_is x-content-type-options nosniff; then
    ok "x-content-type-options: nosniff"
  else
    bad "x-content-type-options: nosniff"
  fi

  if header_is x-frame-options DENY; then
    ok "x-frame-options: DENY"
  else
    bad "x-frame-options: DENY"
  fi

  if header_is strict-transport-security 'max-age=31536000.*'; then
    ok "strict-transport-security"
  else
    bad "strict-transport-security"
  fi

  # The edge function, not the app, answers this: the probes must stay private.
  eq "GET /actuator/health is hidden" \
    "$(curl -sS -o /dev/null -w '%{http_code}' "$BASE/actuator/health")" 404
fi

if [ "$BURST" = 1 ]; then
  echo ">> 130 requests against rate-limit=100/5m; this IP is blocked for the rest of the window"
  blocked=0
  for _ in $(seq 1 130); do
    code=$(curl -sS -o /dev/null -w '%{http_code}' "$BASE/customers" || true)
    case "$code" in 403|429) blocked=$((blocked + 1)) ;; esac
  done
  if [ "$blocked" -gt 0 ]; then
    ok "rate rule blocked ${blocked} of 130"
  else
    bad "rate rule never blocked (no 403/429 in 130 requests)"
  fi
fi

if [ "$fails" -gt 0 ]; then
  echo "${fails} check(s) failed"
  exit 1
fi
echo "all checks passed"
