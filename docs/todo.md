# TODO

Findings from the regression test + security review (2026-12-10), ordered by
priority. Each item names the file it touches.

## P0 — remote Terraform state (in progress)

Local, unlocked state is the biggest operational risk: no locking, no versioning,
one bad `terraform apply` corrupts the only copy.

- [x] Add `terraform/bootstrap/` — an S3 bucket for state (versioned, encrypted,
      public access blocked) plus `use_lockfile` native locking (Terraform >=1.10,
      no DynamoDB table needed).
- [x] Add a `backend "s3"` block to `terraform/versions.tf`.
- [x] `terraform apply` the bootstrap module to create the bucket (`phlaude-app-tfstate-619071335809`).
- [x] `terraform init -migrate-state` in `terraform/`. The on-disk state was
      pre-edge and stale (the post-edge state lived in a deleted worktree), so
      the stack was torn down and re-applied from scratch; state now lives in S3
      (36 entries) and the local `terraform.tfstate` is no longer read.
- [x] Fresh `terraform apply` re-created the whole stack (31 resources); edge
      smoke test passes (`POST /customers` -> 201 through CloudFront).
- [ ] Add `terraform/bootstrap/terraform.tfstate` handling — the bootstrap module
      keeps its own small local state in the repo working tree (gitignored).

## P1 — infrastructure hardening

- [ ] **Tasks in public subnets.** `terraform/main.tf` runs the ECS service in
      the public subnets with `assign_public_ip = true`. Move to the private
      subnets and pay for NAT (~$32/mo) or add ECR/S3/CloudWatch Logs VPC
      endpoints. Closes the egress-pivot / future-SG-slip exposure.
- [ ] **Mutable image tags.** `terraform/main.tf` sets
      `image_tag_mutability = "MUTABLE"` with a default `latest`. Set
      `IMMUTABLE` and deploy by git SHA so tags cannot be silently overwritten.
      (`force_delete = true` also lets `destroy` delete the repo with images —
      revisit before this is anything but a scratch environment.)
- [ ] **Edge protection.** `terraform/edge.tf` has no WAF, no access logging and
      an unrestricted geo policy. Add AWS WAF (rate limit + managed rules) and
      CloudFront access logging.
- [ ] **Origin validation.** Add an origin secret header (`X-Origin-Verify`) as a
      second line of defense behind the private-ALB assumption.
- [ ] **ECR token left on disk.** `/tmp/ecr-docker/config.json` holds a base64
      ECR auth token written by the docker login step (dir mode 700; **the file
      is actually mode 644, not 600** — fix the writer or chmod 600). Token is
      valid ~12 h. Clean up with `rm -rf /tmp/ecr-docker` after deploys; verify
      `deploy.sh` does this (or move the docker config to a per-run `TMPDIR`).

## P2 — correctness & docs

- [ ] **`deploy.sh` region fallback.** `terraform/deploy.sh` falls back to
      `us-east-1` when `terraform output -raw region` fails, silently logging in
      to the wrong ECR. Fail loudly instead.
- [ ] **Comment contradiction.** `terraform/edge.tf` says the ALB admits the
      whole VPC; `terraform/main.tf` actually admits the CloudFront origin-facing
      prefix list. Reconcile.
- [ ] **Security headers.** `terraform/edge.tf` HSTS policy is the only header;
      add `X-Content-Type-Options: nosniff` and a frame policy.

## P3 — test coverage

- [ ] `src/test/java/com/phlaude/CustomerApiTest.java` only covers list-after-
      create, invalid POST, and one 404. Add PUT, DELETE, 404-on-update/delete,
      blank name, invalid email on PUT, empty list.
- [ ] Reset the in-memory store between tests so ordering is not load-bearing
      (`createThenFetchCustomer` asserts `$[0]`, which only holds with one writer).
- [ ] Smoke-test the actuator liveness/readiness probes the ALB and ECS depend on.

## Won't do (documented, deliberate)

- No authentication on the API — deliberate; there is no user model yet.
