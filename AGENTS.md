# Agent notes for phlaude-app

See `docs/local-development.md` for how to run the stack, and `README.md` for the
project itself. This file is about *how an agent should work here*.

## Work in a Herdr worktree, never the shared checkout

Do implementation work in a Herdr worktree, not in a shared checkout. The shared
checkout stays on `master` and clean.

```sh
herdr worktree create --cwd <repo-root> --branch <type>/<slug> --base master \
  --label <slug> --no-focus
```

Read the checkout path from `.result.worktree.path` and work there. Branch names is
`<type>/<slug>` (feat/, fix/, chore/, docs/). One worktree per unit of work. Split
unrelated changes into separate commits, each with a real subject and body.

## Before push or PR: write `review.md`, then stop

When the work is done — code written, tests run **and passing in the worktree** —
do **not** push and do **not** open a PR. First produce a review for a human:

1. Copy `docs/review-template.md` to `review.md` in the **worktree root**. It is a
   gitignored temp file: working notes that reach the PR as text, never committed.
2. Fill in every section: what changed, a sensitivity rating, whether it needs
   careful human review and where, an acceptance test with copy-pasteable commands
   and their exact expected output, and the known limitations.
3. Render it to PDF with the local script, sha in the name, into `reviews/`, and
   **commit the PDF**:
   `~/.local/bin/md2pdf.sh review.md -o reviews/review-$(git rev-parse --short HEAD).pdf`.
   The PDF is the artifact the human reads; commit it (see the note below), unlike
   the `review.md` that produced it. All reviews live in `reviews/`, one file per
   change, named for the commit.
4. Run the acceptance test yourself and paste the real output — do not describe
   what should happen.
5. Report the rating, the PDF path, and the review path to the person, and **stop**.

Then **wait for the human to review and approve.** Only on their explicit go:
push the branch, open the PR, and add `review.md` as the PR description (or the
first comment). If they ask for changes, revise the branch and the review, and
wait again.

`review.md` is ignored and the PDF is committed, so `.gitignore` needs a negation
after any blanket `*.pdf` rule (`!reviews/review-*.pdf`); check the PDF is actually
tracked rather than `git add -f`-ing it.

Why the gate: the review is where a person decides whether the change is safe to
run, and the sensitivity rating is the main thing they read. An agent that pushes
first has decided that for them. Rate honestly — under-rating to look finished is
the failure mode this exists to prevent.

## Push and open PRs — but never merge

Pushing a branch and opening the PR are the agent's job, once the human has said
go (see the gate above). **Merging is not.** An agent **never merges a PR** and
never enables auto-merge, however green the checks are: merging is the human's
decision and theirs alone. A green CI is not permission to merge. Do not run
`gh pr merge`, `git merge` into `master`, or push directly to `master`. When the
work is ready and reviewed, push it, open the PR and stop there; if a merge is
wanted, say so and let the human do it.

## Terraform changes: the acceptance test runs *after* the merge

Apply happens only in CD: merging the PR **is** the push to master, and the
`deploy` job then runs `terraform apply`. There is no manual apply and no second
environment, so any check that reads the new state cannot pass before the merge —
the state does not exist yet. Do not pretend otherwise, and do not silently drop
the check.

**Rule:** if a change alters Terraform state, or anything relies on a Terraform
output/resource, the review **must** include an explicit **post-merge acceptance
test of the new state in production**. This is not optional and it is not a
"nice to have later" — it is the evidence that the change worked, and the review
is where it is defined and owned.

- **Split the acceptance test by when it can be proven.** A `## Acceptance test`
  section has two parts, labelled:
  - **Pre-merge (proven here):** `fmt`, `validate`, `terraform plan` diff, and any
    test that needs no new state. Run these and paste the real output, as always.
  - **Post-merge (verify against prod):** every check that reads the new state —
    a new output value, a resource that should now exist/reach, an env var on the
    task definition, an alarm or topic that should be wired, the object the state
    should now point at. Give the exact command and its expected result, to be run
    **after** the deploy job goes green.
- **Say which is which.** An unlabelled "acceptance test" that quietly covers only
  the pre-merge half is the failure this rule exists to prevent. If a check needs
  new state, it belongs under *Post-merge*, spelled out.
- **A change that relies on Terraform is included.** If the code depends on an
  output/resource (a hostname, an ARN, a bucket), the post-merge test covers that
  dependency too, not just the resource's own existence.
- **Irreversible changes are a different class.** Anything that `forces
  replacement` or destroys data (a certificate swap, a subnet move, a destructive
  migration) needs the post-merge check named up front **and** the rollback or
  maintenance-window step, the way #74 was handled. "Verify after apply" on an
  irreversible change is not the same risk as on an additive one — say so.
- **Report the post-merge result.** Once the deploy job has applied, run the
  post-merge checks and report the real output back on the PR (a comment is fine).
  The change is not verified until that is done.

Why: merging is the deploy, and the review is the last place a human decides. For
a Terraform change the honest artifact is "here is the plan I reviewed, and here is
the command that will prove the applied state is what I said" — a review that stops
at `validate` has verified the syntax of a change it never saw applied.

## Acceptance tests must name the environment, and cannot assume dev == prod

A check that does not say **where** it runs is not a check. The two environments
this repo has are **not** interchangeable, and the acceptance test must be explicit
about which one each step uses.

| | local dev (docker) | deployed (AWS + RDS) |
| --- | --- | --- |
| reach the app | `http://localhost:8080` (or the vite origin :5173) | `https://api.phlaude.com` via CloudFront |
| the database | `make mysql` — docker MySQL, `phlaude`/`phlaude` | `make mysql-rds` — the private RDS over an SSM bastion |
| database state | whatever you seeded; **keep in mind it differs from prod** | the live data; different rows, different users |
| image | a local docker image, `GIT_COMMIT` build arg = the git SHA | the ECR image, tag = the git SHA (immutable) |
| service | `docker compose` on this machine | ECS tasks behind the ALB |

Rules:

- **State the environment for every step.** Write "**local dev (docker)**" or
  "**deployed (AWS/RDS)**" on each part/step, or say the step is environment-neutral
  (e.g. `terraform fmt`, `git show`). A reviewer must never have to guess.
- **Never assume dev and prod hold the same data.** They differ: row counts, seeded
  identities, tenants and users are not the same. So:
  - assert a **property or a delta**, not an absolute count you saw in one
    environment ("the new row is present", "the count after is the count before + 1"),
    unless you `SELECT` the baseline first and say which environment it came from;
  - mind it both ways: a fact true in dev (a seeded row, a migration already applied)
    may be false in prod, and vice versa. A test that only passes in one is a bug in
    the test, not in the change.
  - the local DB is disposable (`make clean` destroys it) and may be behind (a
    migration not yet run, fewer rows); the deployed DB is authoritative and holds
    real users. Do not run destructive steps against prod to "make it match".
- **Be explicit about image tags and the running build.** The ECR repository is
  immutable and a tag is a git SHA; the local docker image carries the same SHA in
  its `GIT_COMMIT` build arg. So when a check is about *which build is running*,
  name the tag and say where it is read:
  - local: `make check-fresh` compares the running container's `GIT_COMMIT`/HEAD,
    and `/actuator/info` shows it;
  - deployed: the task definition's `GIT_COMMIT` env (and the image tag) name the
    SHA the service runs — check both agree with the commit you deployed.
  Do not compare a local image tag to an ECR tag as if they were the same registry;
  `deploy.sh` skips a build when the SHA already exists in ECR, which is correct and
  not a sign the wrong image shipped.
- **A pre-merge step runs in dev; anything about the deployed system is a post-merge
  step.** If a check must see prod (new state, live data, the running ECS revision),
  it belongs under **Part 2 — post-merge**, run after the deploy job, against AWS —
  not against your local stack. Conversely, do not "verify" a prod change by
  pointing the check at docker: that proves nothing about production.
- **Name the tool that reaches each environment.** `make mysql` is dev; `make
  mysql-rds` is prod. `curl localhost:8080` is dev; `curl https://api.phlaude.com`
  is prod. Using the wrong one has silently invalidated reviews before — pick the
  command whose name already says which environment it is.

## Before committing here

- `make verify` runs the JVM tests, the web tests, the e2e (or a visible SKIP if
  the stack is down) and the freshness guard. Run it.
- A `pre-commit` hook (`check-fresh`) refuses a commit when a running app container
  is not built from HEAD. Read the hook before reaching for `--no-verify`; skip it
  only when you can say plainly why it does not apply (e.g. the change touches no
  code the app container serves) — and say so in the commit body.

## Local facts worth knowing

- Local db is `phlaude`/`phlaude` on docker; `make mysql` opens a prompt.
- The **deployed** db is reached with `make mysql-rds` (private RDS over an SSM
  bastion, 3h self-terminating) — a different database, different data. Do not use
  one prompt while intending the other.
- A local login without Google: `make dev-session` (see `docs/local-development.md`).
