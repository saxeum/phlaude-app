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
  `phlaude-app-deploy` through OIDC, the job builds, smoke tests and pushes the
  commit's image (its docker/aws commands run in the open, not behind a script),
  and `terraform apply` applies the saved plan. The pipeline is the only
  writer, except IAM: `PowerUserAccess` (everything but `iam:*`) plus
  `iam:PassRole` on the execution role, so editing the two roles the stack owns
  is still a human apply. `terraform/ci.tf` trusts only this repository, only
  `refs/heads/master`. Its first version matched `repo:owner/name:ref:…`, which
  GitHub no longer issues for this repository, so every assume returned
  AccessDenied; PR #9 put the ID-qualified subject in the policy.
- **Immutable image tags.** `terraform/main.tf` sets
  `image_tag_mutability = "IMMUTABLE"`; `image_tag` is required and CI passes
  the git SHA, so a task definition revision always names the build it runs.
  the build/push path no longer touches ECS — its `us-east-1` fallback is gone
  with the rest of the old roll logic. (`scripts/deploy.sh`, reached via
  `make deploy`, is now an operator convenience only; CI runs the commands
  directly.)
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
- **The edge is filtered and logged.** `terraform/edge.tf` attaches a
  `CLOUDFRONT`-scope WAF ACL (in `us-east-1`): a rate rule of 100 requests per
  5 minutes per IP, plus `AWSManagedRulesCommonRuleSet`. CloudFront writes
  standard logs to `phlaude-app-logs-*` with a 30-day expiry.
  `bats test/edge.bats` asserts the ACL, the logging and the headers from the
  control plane, and the deploy job runs it after every apply. Not proven yet:
  a real burst returning 403 (`--burst`) and a log object appearing — both cost
  a 5-minute block or propagation time, so they stay manual.
- **Edge headers.** The response-headers policy keeps the name
  `phlaude-app-hsts` and gains `X-Content-Type-Options: nosniff` and
  `X-Frame-Options: DENY` beside HSTS. The name stays because renaming a policy
  in use is a replacement, and CloudFront refuses to delete the one the
  distribution points at.
- **Docs drift.** `edge.tf` said the ALB admits the whole VPC when it admits
  CloudFront's origin-facing prefix list, and `docs/runbook.md` still gave
  `$BASE/actuator/...` curls for probes the edge 404s. Both corrected.
- **Docs-only changes skip the pipeline.** A `changes` job in `ci.yml` reports
  whether anything but `docs/`, markdown or the ignore files moved. `web` and
  `deploy` skip outright; `test` and `terraform` stay present (they are the
  branch's required checks, and a skipped required check blocks a merge under
  `enforce_admins`) but run none of their steps. An ambiguous diff — a first or
  force push, no usable base — assumes code changed, which is the safe default.

## Done (continued)

- **Local sign-in against the docker backend.** `web/vite.config.js` proxied only
  `/customers`, so the roster, `/me` and the tenant switch got vite's HTML
  fallback instead of the API. The proxy now forwards every non-asset path and
  sends `X-Forwarded-Host: localhost:5173`, so Spring builds the OAuth
  `redirect_uri` for the vite origin. `scripts/bootstrap-local-env.sh` writes a
  gitignored `.env` (client id, secret, legacy owner) that compose passes in. The
  Google client needs one registered URI:
  `http://localhost:5173/login/oauth2/code/google`. See
  `docs/local-development.md`.

## P1 — infrastructure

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

## P1 — DORA (delivery metrics)

Model: `docs/DORA.md`. Epic #21.

- [x] **A deploy is an event.** (#22) Two sources. CI's "Record deploy event"
      step writes a dated record — commit SHA, actor and a lead-time anchor
      (commit time → deploy) — to the `${project}-deploys` log group and a
      `Deployments` datapoint in the `phlaude-app/dora` namespace; the dashboard
      counts that. `terraform/observability.tf` also records ECS deployment state
      changes (`${project}-ecs-deploy`) as a server-side cross-check of the
      outcome. The EventBridge rule alone has no SHA, which is why CI owns the
      frequency count and the lead-time figure. `test/dora.bats` asserts both the
      metric and that a `ci/` log stream carries an event — the shorthand
      `put-log-events` silently writes nothing when the message is JSON, so a
      stream existing is not proof the record landed.

- [x] **A failure is an event.** (#23) An ALB target-5xx alarm (`${project}-alb-5xx`)
      notifies the `${project}-alarms` SNS topic. Change Failure Rate input.

- [x] **Recovery is an event.** (#24) The same alarm's `ok_actions` publishes the
      recovery transition to the same topic: the MTTR clock's end.

- [x] **One pane.** (#25) `aws_cloudwatch_dashboard.dora` shows deploys, 5xx,
      latency (p50/p99) and unhealthy hosts together.

- [x] **Attribution.** (#26) `RequestIdFilter` puts `X-Request-Id` on every request
      (honouring an inbound one) into the MDC and the response header; asserted in
      `CustomerApiTest`.

- [x] **Task metrics.** (#27) Container Insights was already `enabled` on
      `aws_ecs_cluster.main`, so per-task CPU/memory metrics are emitted.

- [x] **Subscribe a human to the alarm topic.** (#25/#23) Terraform now owns the
      subscription (`aws_sns_topic_subscription.alarms_email`, from
      `alarm_subscriber_emails`, default `datafabricz@gmail.com`), so a breach and
      its recovery page someone instead of publishing to an empty topic. AWS
      emails a confirmation link the recipient must click; the subscription reads
      `PendingConfirmation` until then, which is the one step no tool can take.

- [ ] **A metrics endpoint.** Optional: a `/metrics` or deploy-event API (as
      `../cfml`'s `java/Dora.java` has) if the CloudWatch view is not enough.

`test/dora.bats` asserts the alarm, its actions, the deploy-event rule and the
dashboard from the control plane; the deploy job runs it after every apply.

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

- [ ] **A 403 explains nothing.** CloudFront logs show a WAF block and the path,
      not which rule produced it, and the WAF itself has no logging
      configuration. Add WAF logging (or rely on sampled requests) before tuning
      `AWSManagedRulesCommonRuleSet`, which can false-positive on legitimate
      JSON.

- [ ] **Access logs are unproven in this environment.** `test/edge.bats`
      asserts that logging is enabled, and `ENABLE_LOGS=1` sends a marker and
      waits for it in an object. That test has not run yet; do it after the edge
      change lands. It stays out of CI: delivery is batched and can take an
      hour, which is a flake, not a signal.

## P2 — front end (planned)

Plan: `docs/web-frontend-plan.md`. One CloudFront distribution serves the app on
the apex `phlaude.com` and the API on `api.phlaude.com`, so the app calls `/customers`
same-origin and nothing needs CORS. Terraform owns the bucket and behaviours;
CI owns the objects.

- [x] **Build the app.** `web/` (Vite + React): list, form, delete; one `api.js`
      with the five calls; validation matching the spec's 100/320 bounds. No
      Redux, no router — the form is a panel, not a URL yet.
- [x] **Host it.** `terraform/web.tf`: private bucket + OAC bucket policy scoped
      to the distribution, `/assets/*` cached immutable, `index.html` uncached,
      `hide_actuator` doing the `/actuator*` 404 and the SPA rewrite, apex alias
      and Cloudflare CNAME. `phlaude.com` is served by CloudFront; `/customers*`
      still goes to the ALB.
- [x] **Publish it.** The `deploy` job builds `web/`, syncs `assets/*` immutable,
      copies `index.html` with `no-cache`, invalidates `/index.html`. No
      `--delete`: an edge still holding the old index would ask for an asset the
      sync removed.
- [x] **Test it.** Vitest + RTL for the API client and the form's boundaries;
      `test/web.bats` asserts the origin, the four behaviours, the function, the
      alias, the private bucket and the policy scope, and behind `ENABLE_LIVE`
      the viewer side: index `no-cache`, a deep link, an immutable asset,
      `/customers` still JSON, a missing asset 404, `/actuator` 404. The
      viewer checks have not run yet; do them after propagation.
- [ ] **Client-side routes must avoid API paths.** The app has no router today.
      When it gets one: `/customers*` belongs to the ALB, so pages are `/` and
      `/edit/<id>`, never `/customers/<id>`. The deep-link bats check is there
      for the day that changes.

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
- No geo restriction. `geo_restriction` stays `none`: the API has no user model
  and no jurisdiction, so a country policy would be a decision nobody asked for,
  and it would not stop the traffic the rate rule exists to stop.
