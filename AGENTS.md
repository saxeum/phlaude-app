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
3. Render it to PDF with the local script, sha in the name, and **commit the PDF**:
   `~/.local/bin/md2pdf.sh review.md -o review-$(git rev-parse --short HEAD).pdf`.
   The PDF is the artifact the human reads; commit it (see the note below), unlike
   the `review.md` that produced it.
4. Run the acceptance test yourself and paste the real output — do not describe
   what should happen.
5. Report the rating, the PDF path, and the review path to the person, and **stop**.

Then **wait for the human to review and approve.** Only on their explicit go:
push the branch, open the PR, and add `review.md` as the PR description (or the
first comment). If they ask for changes, revise the branch and the review, and
wait again.

`review.md` is ignored and the PDF is committed, so `.gitignore` needs a negation
after any blanket `*.pdf` rule (`!/review-*.pdf`); check the PDF is actually tracked
rather than `git add -f`-ing it.

Why the gate: the review is where a person decides whether the change is safe to
run, and the sensitivity rating is the main thing they read. An agent that pushes
first has decided that for them. Rate honestly — under-rating to look finished is
the failure mode this exists to prevent.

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

## Before committing here

- `make verify` runs the JVM tests, the web tests, the e2e (or a visible SKIP if
  the stack is down) and the freshness guard. Run it.
- A `pre-commit` hook (`check-fresh`) refuses a commit when a running app container
  is not built from HEAD. Read the hook before reaching for `--no-verify`; skip it
  only when you can say plainly why it does not apply (e.g. the change touches no
  code the app container serves) — and say so in the commit body.

## Local facts worth knowing

- Local db is `phlaude`/`phlaude` on docker; `make mysql` opens a prompt.
- A local login without Google: `make dev-session` (see `docs/local-development.md`).
