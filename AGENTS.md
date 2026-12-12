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
