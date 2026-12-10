#!/usr/bin/env bats
#
# Edge integration checks: what the deployed edge says it does, asked of AWS
# and of CloudFront itself.
#
#   bats test/edge.bats                  control plane — deterministic after apply
#   ENABLE_LIVE=1 bats test/edge.bats    also what a viewer gets; needs
#                                        CloudFront propagation (minutes)
#   ENABLE_BURST=1 ...                   also trip the rate rule; your IP stays
#                                        blocked for the rest of the 5-minute
#                                        window
#
# Needs AWS credentials that can read CloudFront and WAF — the deploy role has
# exactly that, so the deploy job runs the control-plane tests after applying.

setup_file() {
  export BASE="${BASE:-https://api.phlaude.com}"
  export PROJECT="${PROJECT:-phlaude-app}"
  export WAF_REGION="${WAF_REGION:-us-east-1}"

  local host="${BASE#https://}"
  export HOST="${host%%/*}"

  export DIST
  DIST="$(aws cloudfront list-distributions \
    --query "DistributionList.Items[?contains(Aliases.Items, '${HOST}')].Id | [0]" \
    --output text)"
  if [ -z "$DIST" ] || [ "$DIST" = "None" ]; then
    echo "no CloudFront distribution aliased ${HOST}" >&2
    return 1
  fi

  export ATTACHED_ACL
  ATTACHED_ACL="$(aws cloudfront get-distribution-config --id "$DIST" \
    --query 'DistributionConfig.WebACLId' --output text)"

  export WAF_ID
  WAF_ID="$(aws wafv2 list-web-acls --scope CLOUDFRONT --region "$WAF_REGION" \
    --query "WebACLs[?Name=='${PROJECT}-edge'].Id | [0]" --output text)"

  export LOG_ENABLED LOG_BUCKET
  LOG_ENABLED="$(aws cloudfront get-distribution-config --id "$DIST" \
    --query 'DistributionConfig.Logging.Enabled' --output text)"
  LOG_BUCKET="$(aws cloudfront get-distribution-config --id "$DIST" \
    --query 'DistributionConfig.Logging.Bucket' --output text)"

  export HEADERS_ID
  HEADERS_ID="$(aws cloudfront list-response-headers-policies \
    --query "ResponseHeadersPolicyList.Items[?ResponseHeadersPolicy.ResponseHeadersPolicyConfig.Name=='${PROJECT}-hsts'].ResponseHeadersPolicy.Id | [0]" \
    --output text)"
}

waf_acl_arn() {
  aws wafv2 list-web-acls --scope CLOUDFRONT --region "$WAF_REGION" \
    --query "WebACLs[?Name=='${PROJECT}-edge'].ARN" --output text
}

waf_rule() { # waf_rule <rule> <query>
  aws wafv2 get-web-acl --id "$WAF_ID" --name "${PROJECT}-edge" \
    --scope CLOUDFRONT --region "$WAF_REGION" \
    --query "WebACL.Rules[?Name=='$1'].$2 | [0]" --output text
}

headers() { # headers <query>
  aws cloudfront get-response-headers-policy --id "$HEADERS_ID" \
    --query "ResponseHeadersPolicy.ResponseHeadersPolicyConfig.SecurityHeadersConfig.$1" \
    --output text
}

# ---------------------------------------------------------------- WAF

@test "the edge web ACL exists and the distribution is attached to it" {
  run waf_acl_arn
  [ "$status" -eq 0 ]
  [ -n "$output" ]
  [ "$output" != "None" ]
  [ "$ATTACHED_ACL" = "$output" ]
}

@test "the rate rule allows 100 requests per 5 minutes per IP" {
  run waf_rule rate-limit Statement.RateBasedStatement.Limit
  [ "$status" -eq 0 ]
  [ "$output" = "100" ]
}

@test "the rate rule blocks rather than counts" {
  run aws wafv2 get-web-acl --id "$WAF_ID" --name "${PROJECT}-edge" --scope CLOUDFRONT \
    --region "$WAF_REGION" \
    --query "length(WebACL.Rules[?Name=='rate-limit'].Action.Block)" --output text
  [ "$status" -eq 0 ]
  [ "$output" = "1" ]
}

@test "the managed baseline rule group is on and not in count mode" {
  run waf_rule aws-common Statement.ManagedRuleGroupStatement.Name
  [ "$status" -eq 0 ]
  [ "$output" = "AWSManagedRulesCommonRuleSet" ]

  run aws wafv2 get-web-acl --id "$WAF_ID" --name "${PROJECT}-edge" --scope CLOUDFRONT \
    --region "$WAF_REGION" \
    --query "length(WebACL.Rules[?Name=='aws-common'].OverrideAction.None)" --output text
  [ "$status" -eq 0 ]
  [ "$output" = "1" ]
}

# ---------------------------------------------------------------- Logging

@test "access logging is enabled" {
  [ "$LOG_ENABLED" = "True" ]
}

@test "access logs land in the project bucket" {
  [[ "$LOG_BUCKET" == *"${PROJECT}-logs-"* ]]
}

# ---------------------------------------------------------------- Headers

@test "the security headers policy exists" {
  [ -n "$HEADERS_ID" ]
  [ "$HEADERS_ID" != "None" ]
}

@test "X-Content-Type-Options: nosniff is set" {
  run headers ContentTypeOptions.Override
  [ "$status" -eq 0 ]
  [ "$output" = "True" ]
}

@test "X-Frame-Options is DENY" {
  run headers FrameOptions.FrameOption
  [ "$status" -eq 0 ]
  [ "$output" = "DENY" ]
}

@test "HSTS max-age is one year" {
  run headers StrictTransportSecurity.AccessControlMaxAgeSec
  [ "$status" -eq 0 ]
  [ "$output" = "31536000" ]
}

# ---------------------------------------------------------------- Viewer side
# CloudFront takes minutes to propagate a distribution change, so these are off
# by default: a pipeline that asserts them flakes on its own deploy.

@test "a viewer is asked to sign in at the API" {
  [ "${ENABLE_LIVE:-0}" = 1 ] || skip "set ENABLE_LIVE=1 (needs propagation)"
  run curl -sS -o /dev/null -w '%{http_code}' "$BASE/customers"
  [ "$output" = "401" ]
}

@test "a viewer can start Google sign-in" {
  [ "${ENABLE_LIVE:-0}" = 1 ] || skip "set ENABLE_LIVE=1 (needs propagation)"
  run curl -sS -o /dev/null -w '%{http_code}' "$BASE/oauth2/authorization/google"
  # Spring answers 303 See Other; 302 is equally a redirect, so accept both.
  [ "$output" = "302" ] || [ "$output" = "303" ]
}

@test "a viewer is anonymous at /me" {
  [ "${ENABLE_LIVE:-0}" = 1 ] || skip "set ENABLE_LIVE=1 (needs propagation)"
  run curl -sS -o /dev/null -w '%{http_code}' "$BASE/me"
  [ "$output" = "401" ]
}

@test "a viewer gets x-content-type-options: nosniff" {
  [ "${ENABLE_LIVE:-0}" = 1 ] || skip "set ENABLE_LIVE=1 (needs propagation)"
  run bash -c 'curl -sSI "$BASE/customers" | tr -d "\r" | grep -qi "^x-content-type-options: nosniff$"'
  [ "$status" -eq 0 ]
}

@test "a viewer gets x-frame-options: DENY" {
  [ "${ENABLE_LIVE:-0}" = 1 ] || skip "set ENABLE_LIVE=1 (needs propagation)"
  run bash -c 'curl -sSI "$BASE/customers" | tr -d "\r" | grep -qi "^x-frame-options: DENY$"'
  [ "$status" -eq 0 ]
}

@test "a viewer gets strict-transport-security" {
  [ "${ENABLE_LIVE:-0}" = 1 ] || skip "set ENABLE_LIVE=1 (needs propagation)"
  run bash -c 'curl -sSI "$BASE/customers" | tr -d "\r" | grep -qi "^strict-transport-security: max-age=31536000"'
  [ "$status" -eq 0 ]
}

@test "the actuator probes are hidden from a viewer" {
  [ "${ENABLE_LIVE:-0}" = 1 ] || skip "set ENABLE_LIVE=1 (needs propagation)"
  run curl -sS -o /dev/null -w '%{http_code}' "$BASE/actuator/health"
  [ "$output" = "404" ]
}

# Configuration is not delivery: a bucket can accept the config and still
# receive nothing if its ACL or ownership changes. CloudFront batches logs, so
# this waits — opt-in, never in CI.
@test "a request reaches the project log bucket" {
  [ "${ENABLE_LOGS:-0}" = 1 ] || skip "set ENABLE_LOGS=1 (delivery is batched, can take an hour)"

  [ -n "$LOG_BUCKET" ]
  [ "$LOG_BUCKET" != "None" ]
  [[ "$LOG_BUCKET" == *"${PROJECT}-logs-"* ]]

  local bucket="${LOG_BUCKET%%.s3.amazonaws.com}"
  local marker="edge-log-probe-${RANDOM}-$(date +%s)"
  local deadline=$(( $(date +%s) + ${LOG_WAIT_SECONDS:-3600} ))
  local poll="${LOG_POLL_SECONDS:-60}"
  local found=0 key

  curl -sS -o /dev/null "${BASE}/customers?probe=${marker}" || true

  while [ "$(date +%s)" -lt "$deadline" ]; do
    key=$(aws s3api list-objects-v2 --bucket "$bucket" --prefix edge/ \
      --query "sort_by(Contents,&LastModified)[-1].Key" --output text 2>/dev/null || echo None)
    if [ -n "$key" ] && [ "$key" != "None" ]; then
      if aws s3 cp "s3://${bucket}/${key}" - 2>/dev/null | gunzip -c 2>/dev/null | grep -qF "$marker"; then
        found=1
        break
      fi
    fi
    sleep "$poll"
  done

  [ "$found" -eq 1 ]
}

# The rate rule is per IP: this blocks the caller for the rest of the window, so
# it is opt-in and must never run inside the deploy.

@test "a burst trips the rate rule" {
  [ "${ENABLE_BURST:-0}" = 1 ] || skip "set ENABLE_BURST=1 (blocks your IP for 5 minutes)"
  local blocked=0 code
  for _ in $(seq 1 130); do
    code="$(curl -sS -o /dev/null -w '%{http_code}' "$BASE/customers" || true)"
    case "$code" in 403|429) blocked=$((blocked + 1)) ;; esac
  done
  [ "$blocked" -gt 0 ]
}
