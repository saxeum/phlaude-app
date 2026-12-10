# TODO

State as of 2026-12-10, after deploys moved into CI. Each item names the file it
touches and how to tell it is done.

## Done

- **Remote Terraform state.** `terraform/bootstrap/` created the versioned,
  encrypted S3 bucket, `terraform/versions.tf` points its backend at it, and
  native `use_lockfile` locking needs no DynamoDB table. The stack was applied
  from that state; the working tree no longer holds a live `terraform.tfstate`.
- **Deploy through CI, not a laptop.** A push to `master` runs the `deploy` job
  in `.github/workflows/ci.yml`: `configure-aws-credentials` assumes
  `phlaude-app-deploy` through OIDC, then `deploy.sh` builds, pushes and rolls.
  `terraform/ci.tf` trusts only this repository, only `refs/heads/master`. Its
  first version matched `repo:owner/name:ref:…`, which GitHub no longer issues
  for this repository, so every assume returned AccessDenied; PR #9 put the
  ID-qualified subject in the policy.
- **Actuator was reachable from the internet.** `GET /actuator/health` answered
  200 publicly. Closed at the edge (PR #5) by a CloudFront function on
  `viewer-request`: every `/actuator*` path returns 404. The probes still serve
  ECS and the ALB from inside the VPC.
- **`name` over the column width was a 500.** The spec now bounds `name` at 100
  and `email` at 320 (`customers.yaml`), so validation answers 400 before MySQL
  sees the row. Live: 100 chars → 201, 101 → 400, 64 KB → 400.
- **Regression suite.** 8 tests, including the 100/101 boundary.
- **Load + vulnerability test.** `docs/load-and-vuln-test-on-the-public-api.pdf`.
- **CI actions on Node 24** (PR #8); the old pins targeted Node 20, which GitHub
  now force-migrates.

## P1 — infrastructure

- [ ] **Mutable `latest` is the deploy path now.** `terraform/main.tf:16` keeps
      `image_tag_mutability = "MUTABLE"`, the task definition pins
      `${var.image_tag}` (default `latest`), and `ci.yml` runs `deploy.sh` with
      no argument. So every merge overwrites `:latest` and no task definition
      revision records which image it runs. Set `IMMUTABLE`, pass
      `${{ github.sha }}` to `deploy.sh`, and revisit `force_delete = true`.
      Done when two merges leave two tags and the task definition names one.

- [ ] **Edge protection.** `terraform/edge.tf` has no WAF, no access logging,
      and `geo_restriction { restriction_type = "none" }`. A load test of
      820 rps drew not one 429. Add a rate-based WAF rule plus managed rule
      groups and CloudFront access logging — without the logs, "3 requests
      returned 5xx during the deploy" is unanswerable. Done when a burst trips a
      429 and the log records it.

- [ ] **Origin validation.** Add an origin secret header (`X-Origin-Verify`) as a
      second line of defence behind the private-ALB assumption.

- [ ] **Tasks in public subnets.** `terraform/main.tf` runs the ECS service in
      the public subnets with `assign_public_ip = true`. Move to the private
      subnets and pay for NAT (~$32/mo) or add ECR/S3/CloudWatch Logs VPC
      endpoints. Closes the egress-pivot and future-SG-slip exposure.

- [ ] **Bootstrap state is gone.** `terraform/bootstrap/` holds only
      `.terraform.lock.hcl`: the bucket exists but nothing manages it. The next
      `apply` there proposes creating a bucket that already holds live state.
      Re-import it before changing anything, or the item becomes an outage.

## P2 — correctness, load and docs

- [ ] **No pagination.** `GET /customers` returns every row: 66 KB at 1 105
      rows, 53 ms. Fine for a toy, but the response grows without bound. Add
      `limit` and an after-id cursor to `customers.yaml` before this holds real
      data.

- [ ] **Connection pool is the load knee.** HikariCP's default 10 per task puts
      RDS `DatabaseConnections` at 21/21 from 50 concurrent readers up; latency
      then grows ~linearly (p99 217 ms at c=50, 693 ms at c=200) while
      throughput plateaus near 820 rps on ~5% CPU. Not a bug — a documented
      ceiling. Raise `maximumPoolSize` (`application.yaml`) or scale tasks
      before load matters.

- [ ] **`deploy.sh` region fallback.** `terraform/deploy.sh` falls back to
      `us-east-1` when `terraform output -raw region` fails, silently logging in
      to the wrong ECR. It runs in CI now, where the failure is a red job — fail
      loudly instead of guessing.

- [ ] **Comment contradiction.** `terraform/edge.tf` says the ALB admits the
      whole VPC on 443; `terraform/main.tf` admits the CloudFront origin-facing
      prefix list. Reconcile.

- [ ] **Runbook still says the probes are public.** `docs/runbook.md` §2 says
      the probes are not exposed publicly "through CloudFront's default
      behavior" and gives `$BASE/actuator/...` curls. The edge function now
      404s every `/actuator*` path, so those commands cannot work. Say the
      probes answer only inside the VPC (ALB and ECS) and drop or relocate the
      curls.

- [ ] **Security headers.** `terraform/edge.tf`'s HSTS policy is still the only
      header; add `X-Content-Type-Options: nosniff` and a frame policy.

## P3 — test coverage

- [ ] **PUT is unvalidated in tests.** `rejectsInvalidInput` posts only. A blank
      name or a malformed email on `PUT /customers/{id}` is not exercised.
      Done when both answer 400.

- [ ] **Probe smoke test.** The ALB and ECS depend on
      `/actuator/health/{liveness,readiness}` returning 200, and the edge hides
      them, so nothing end-to-end covers the path they use. Exercise them
      against a running task.

The regression suite lives in `src/test/java/com/phlaude/CustomerApiTest.java`
and covers GET, list, PUT, DELETE, 404-on-update, and the 100/101 boundary.

## Won't do (documented, deliberate)

- No authentication on the API — it is a toy. It is also, after the actuator
  block, the only thing between the internet and the RDS.
