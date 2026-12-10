# Runbook: manually testing the API

The Customer CRUD API is served at `https://api.phlaude.com`, TLS-terminated at
CloudFront and reaching an internal ALB through a CloudFront VPC origin.

    client --TLS1.2+--> CloudFront --VPC origin, TLS1.2--> ALB (internal) --HTTP--> task

## Status

**Working.** `GET https://api.phlaude.com/customers` returns `200`. The edge,
the VPC origin, the ALB and the tasks are all in place; see *What was wrong* for
the fix that got it there.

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

Health probes are not public. A CloudFront function answers every
`/actuator*` path with 404 at the edge, so the ALB and ECS reach the task
inside the VPC while the internet cannot:

```sh
curl -s -o /dev/null -w '%{http_code}\n' "$BASE/actuator/health"   # 404
```

Section 3 has the probes themselves, and `bats test/edge.bats` runs the whole
check (with `ENABLE_LIVE=1` once CloudFront has propagated the last change).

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
| ALB SG | `describe-security-groups` for `phlaude-app-alb` | ingress 443 from CloudFront's origin-facing prefix list |

`RequestCount = 0` while the edge returns 504 pins the fault to the
CloudFront -> ALB hop, not the app and not the ALB's routing.

## What was wrong (fixed)

The edge deployed, but every viewer request returned `504` and the ALB recorded
no requests. Two things were wrong:

1. **ALB security group.** It admitted only the VPC CIDR (`10.0.0.0/16`). But
   CloudFront VPC-origin traffic does **not** source from the VPC CIDR, so the
   connection was silently dropped before the ALB ever saw it (connect, then no
   HTTP request — hence a 504 with `RequestCount = 0`). The ALB must admit
   AWS's origin-facing managed prefix list
   (`com.amazonaws.global.cloudfront.origin-facing`). This is the documented
   way to allow a VPC origin.

2. **Origin domain.** It was the public alias `api.phlaude.com`, which CNAMEs
   back to this same distribution and does not resolve to the ALB inside the
   VPC. Set the origin domain to the VPC origin resource's own DNS name — the
   ALB (`aws_lb.main.dns_name`). CloudFront over HTTPS then needs a certificate
   name that matches that domain.

Both are now in `terraform/main.tf` (the prefix-list data source + ALB SG) and
`terraform/edge.tf` (the origin domain).
