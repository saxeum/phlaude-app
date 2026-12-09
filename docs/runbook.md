# Runbook: manually testing the API

The Customer CRUD API is served at `https://api.phlaude.com`, TLS-terminated at
CloudFront and reaching an internal ALB through a CloudFront VPC origin.

    client --TLS1.2+--> CloudFront --VPC origin, TLS1.2--> ALB (internal) --HTTP--> task

## Status

**The public endpoint is not serving.** As of the last apply it returns `504`
(CloudFront could not get a response from the origin); the ALB records no
requests. See *Known issue* at the end. Everything below describes the intended
test flow and how to confirm where it breaks.

## 1. Confirm the edge is up

```sh
dig +short api.phlaude.com CNAME          # -> *.cloudfront.net
aws cloudfront list-distributions \
  --query 'DistributionList.Items[0].{Status:Status,Aliases:Aliases.Items}'
# Status: Deployed

curl -sv --max-time 15 https://api.phlaude.com/customers 2>&1 | tail -30
```

A working edge shows a TLS handshake against `CN=api.phlaude.com` and then an
HTTP response. **504 means the edge is fine but the origin hop is not** — go to
step 4.

## 2. Exercise the API

```sh
BASE=https://api.phlaude.com

# list (empty array on a fresh deploy)
curl -sS "$BASE/customers"

# create
curl -sS -X POST "$BASE/customers" \
  -H 'Content-Type: application/json' \
  -d '{"name":"Ada","email":"ada@example.com"}'

# read back
curl -sS "$BASE/customers/1"

# update
curl -sS -X PUT "$BASE/customers/1" \
  -H 'Content-Type: application/json' \
  -d '{"name":"Ada L.","email":"ada@example.com"}'

# delete
curl -sS -X DELETE "$BASE/customers/1"
```

Expected: `GET /customers` -> `[]` then a list; `POST` -> `201` with the created
record; `GET`/`PUT` -> `200`; `DELETE` -> `204`; unknown id -> `404`.

Health probes (not exposed publicly through CloudFront's default behavior, but
present on the task):

```sh
curl "$BASE/actuator/health/liveness"
curl "$BASE/actuator/health/readiness"
```

## 3. Check the running service (AWS-side, no public path needed)

```sh
aws ecs describe-services --cluster phlaude-app --services phlaude-app \
  --region ap-southeast-2 \
  --query 'services[0].{Desired:desiredCount,Running:runningCount,Status:status}'

aws elbv2 describe-target-health \
  --target-group-arn "$(aws elbv2 describe-target-groups --names phlaude-app-tg \
    --region ap-southeast-2 --query 'TargetGroups[0].TargetGroupArn' --output text)" \
  --region ap-southeast-2 \
  --query 'TargetHealthDescriptions[].TargetHealth.State'   # healthy
```

Logs:

```sh
aws logs tail /ecs/phlaude-app --follow --region ap-southeast-2
```

## 4. Where to look when the public call fails

Work down the path:

| Layer | Command | Expect |
|---|---|---|
| DNS | `dig +short api.phlaude.com CNAME` | `*.cloudfront.net` |
| Edge TLS | `curl -sv https://api.phlaude.com/customers` | cert `CN=api.phlaude.com`, then a response |
| VPC origin | `aws cloudfront get-vpc-origin --id <vo_id> --region us-east-1 --query VpcOrigin.Status` | `Deployed` |
| ALB | `aws elbv2 describe-load-balancers --names phlaude-app-alb` | `active`, `internal` |
| Targets | `describe-target-health` (step 3) | `healthy` |
| ALB traffic | CloudWatch `AWS/ApplicationELB` `RequestCount` on `app/phlaude-app-alb/*` | non-zero when you call |
| ALB SG | `describe-security-groups` for `phlaude-app-alb` | ingress 443 from the VPC CIDR |

`RequestCount = 0` while the edge returns 504 pins the fault to the
CloudFront -> ALB hop, not the app and not the ALB's routing.

## Known issue: origin hop returns 504

- VPC origin `Deployed`; ALB `active`, internal; 2/2 targets healthy.
- ALB SG admits 443 from `10.0.0.0/16`; the CloudFront origin ENIs are in that
  range and in the same private subnets. NACLs are the default (allow all).
- EC2 Reachability Analyzer (CloudFront ENI -> ALB ENI, TCP 443) reports
  **reachable**.
- Yet CloudFront returns 504 and the ALB registers `RequestCount = 0`.

Candidate causes to check, in order:

1. **Origin domain is the distribution's own alias.** The origin `domain_name`
   is `api.phlaude.com`, which CNAMEs to this same distribution. Even with a VPC
   origin, that self-reference is worth removing: set the origin domain to the
   ALB's DNS name (`<alb>.ap-southeast-2.elb.amazonaws.com`) and put the SNI
   name the ALB expects in a custom header / host if needed.
2. **Propagation.** VPC-origin data-plane changes can lag the control-plane
   `Deployed` status; retry after ~15 minutes.
3. **TLS policy.** ALB requires TLS1.2+; the VPC origin is set to `TLSv1.2`.
   Confirm the ALB listener's `ELBSecurityPolicy` and the origin's
   `origin_ssl_protocols` agree (they do in the current config).
