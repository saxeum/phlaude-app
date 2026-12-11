#!/usr/bin/env bats
#
# The app on the apex: what CloudFront is configured to do, and (behind
# ENABLE_LIVE) what a browser actually gets.
#
#   bats test/web.bats                  control plane — deterministic after apply
#   ENABLE_LIVE=1 bats test/web.bats    also the viewer side; needs propagation

setup_file() {
  export BASE="${BASE:-https://phlaude.com}"
  export PROJECT="${PROJECT:-phlaude-app}"
  export DOMAIN="${DOMAIN:-phlaude.com}"

  export ACCOUNT
  ACCOUNT="$(aws sts get-caller-identity --query Account --output text)"

  local host="${BASE#https://}"
  host="${host%%/*}"

  export DIST
  DIST="$(aws cloudfront list-distributions \
    --query "DistributionList.Items[?contains(Aliases.Items, '${host}')].Id | [0]" \
    --output text)"
  if [ -z "$DIST" ] || [ "$DIST" = "None" ]; then
    echo "no CloudFront distribution aliased ${host}" >&2
    return 1
  fi
}

config() { # config <query>
  aws cloudfront get-distribution-config --id "$DIST" \
    --query "DistributionConfig.$1" --output text
}

behavior() { # behavior <path pattern> <query>
  aws cloudfront get-distribution-config --id "$DIST" \
    --query "DistributionConfig.CacheBehaviors.Items[?PathPattern=='$1'].$2" --output text
}

# ---------------------------------------------------------------- Origins

@test "the web origin is the private bucket" {
  run config "Origins.Items[?Id=='web'].DomainName"
  [ "$status" -eq 0 ]
  [[ "$output" == "${PROJECT}-web-${ACCOUNT}.s3."* ]]

  run config "Origins.Items[?Id=='web'].OriginAccessControlId"
  [ "$status" -eq 0 ]
  [ -n "$output" ]
  [ "$output" != "None" ]
}

@test "the default behaviour serves the app" {
  run config DefaultCacheBehavior.TargetOriginId
  [ "$status" -eq 0 ]
  [ "$output" = "web" ]
}

# ---------------------------------------------------------------- Behaviours

@test "/assets/* comes from the bucket, cached" {
  run behavior '/assets/*' TargetOriginId
  [ "$status" -eq 0 ]
  [ "$output" = "web" ]

  run behavior '/assets/*' CachePolicyId
  [ "$status" -eq 0 ]

  local optimized
  optimized="$(aws cloudfront list-cache-policies --type managed \
    --query "CachePolicyList.Items[?CachePolicy.CachePolicyConfig.Name=='Managed-CachingOptimized'].CachePolicy.Id | [0]" \
    --output text)"
  [ "$output" = "$optimized" ]
}

@test "/customers and /customers/* still go to the API" {
  run behavior '/customers' TargetOriginId
  [ "$status" -eq 0 ]
  [ "$output" = "alb" ]

  run behavior '/customers/*' TargetOriginId
  [ "$status" -eq 0 ]
  [ "$output" = "alb" ]
}

@test "the team-management paths go to the API" {
  for path in '/tenants/*' '/session/*'; do
    run behavior "$path" TargetOriginId
    [ "$status" -eq 0 ]
    [ "$output" = "alb" ]
  done
}

@test "the sign-in and session endpoints go to the API" {
  for path in '/oauth2/*' '/login/*' '/logout' '/me'; do
    run behavior "$path" TargetOriginId
    [ "$status" -eq 0 ]
    [ "$output" = "alb" ]
  done
}

@test "the edge function runs on the default behaviour" {
  run config "DefaultCacheBehavior.FunctionAssociations.Items[].FunctionARN"
  [ "$status" -eq 0 ]
  [[ "$output" == *"${PROJECT}-hide-actuator"* ]]
}

# ---------------------------------------------------------------- Hostname

@test "the apex is an alias of the distribution" {
  run config Aliases.Items
  [ "$status" -eq 0 ]
  [[ "$output" == *"$DOMAIN"* ]]
}

# ---------------------------------------------------------------- Bucket

@test "the web bucket is private" {
  run aws s3api get-public-access-block --bucket "${PROJECT}-web-${ACCOUNT}" \
    --query 'PublicAccessBlockConfiguration.[BlockPublicAcls,BlockPublicPolicy,IgnorePublicAcls,RestrictPublicBuckets]' \
    --output text
  [ "$status" -eq 0 ]
  [ "$output" = "True	True	True	True" ]
}

@test "only this distribution can read the bucket" {
  local arn
  arn="$(aws cloudfront get-distribution --id "$DIST" --query 'Distribution.ARN' --output text)"

  run aws s3api get-bucket-policy --bucket "${PROJECT}-web-${ACCOUNT}" --query Policy --output text
  [ "$status" -eq 0 ]
  [[ "$output" == *"$arn"* ]]
}

# ---------------------------------------------------------------- Viewer side
# CloudFront takes minutes to propagate, so these are off by default.

@test "the app is served at / with no-cache index" {
  [ "${ENABLE_LIVE:-0}" = 1 ] || skip "set ENABLE_LIVE=1 (needs propagation)"

  run curl -sS -o /dev/null -D - "$BASE/"
  [ "$status" -eq 0 ]
  [[ "$output" == *" 200 "* ]]
  [[ "$output" == *"text/html"* ]]
  [[ "$output" == *"no-cache"* ]]
}

@test "a deep link is the same page, not a 404" {
  [ "${ENABLE_LIVE:-0}" = 1 ] || skip "set ENABLE_LIVE=1 (needs propagation)"

  run curl -sS "$BASE/edit/3"
  [ "$status" -eq 0 ]
  [[ "$output" == *'id="root"'* ]]
}

@test "a hashed asset is immutable" {
  [ "${ENABLE_LIVE:-0}" = 1 ] || skip "set ENABLE_LIVE=1 (needs propagation)"

  local asset
  asset="$(curl -sS "$BASE/" | grep -o '/assets/[^\"]*\.js' | head -1)"
  [ -n "$asset" ]

  run curl -sS -o /dev/null -D - "$BASE$asset"
  [ "$status" -eq 0 ]
  [[ "$output" == *" 200 "* ]]
  [[ "$output" == *"immutable"* ]]
}

@test "the API asks an anonymous viewer to sign in on the app host" {
  [ "${ENABLE_LIVE:-0}" = 1 ] || skip "set ENABLE_LIVE=1 (needs propagation)"

  run curl -sS -o /dev/null -w '%{http_code}' "$BASE/customers"
  [ "$output" = "401" ]
}

@test "a missing asset is 404, not the app" {
  [ "${ENABLE_LIVE:-0}" = 1 ] || skip "set ENABLE_LIVE=1 (needs propagation)"

  run curl -sS -o /dev/null -w '%{http_code}' "$BASE/assets/nope.js"
  # S3 with OAC answers AccessDenied (403) for an object it does not have; what
  # matters is that it is not 200 and not the app's index.
  [ "$output" = "404" ] || [ "$output" = "403" ]
}

@test "the actuator probes are still hidden" {
  [ "${ENABLE_LIVE:-0}" = 1 ] || skip "set ENABLE_LIVE=1 (needs propagation)"

  run curl -sS -o /dev/null -w '%{http_code}' "$BASE/actuator/health"
  [ "$output" = "404" ]
}
