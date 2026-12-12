# Review: <short title>

<!--
Copy this file to `review.md` in the worktree root when the work is ready for
review, fill every section, render it to `reviews/review-<shorthash>.pdf`, then
stop and wait. `review.md` stays a gitignored temp file; the sha-named PDF is
committed and is what the human reads. Do not push or open a PR until a human has said go; then
`review.md` is added to the PR as its description (or first comment).

Write it for a reviewer who has not been in your head: state what changed, rate
how sensitive it is, say whether it needs careful human eyes and where, and give
commands they can run that produce a pass/fail. Be honest about what you did NOT
test and what remains a known limitation. An inflated confidence rating is worse
than a low one.
-->

Branch `<branch>` (<n> commits, <shas>) on top of `<base>`. <f> files, +<add>/-<del>.

## What this changes

<!-- Numbered list. One line each. Separate runtime behaviour from tests, docs,
     tooling and config. Call out explicitly anything that touches production
     code, schema, security, secrets, config or dependencies — and say plainly
     when it touches none of them. -->

1. …

## Sensitivity rating

**<Low | Medium | High> (<x>/10>), <where the risk is concentrated>.** <One or two
sentences: what could go wrong, and why that is or is not acceptable here.>

<!-- A small table helps: element -> sensitivity -> why. Rate by blast radius if
     the change is wrong, not by how clever it is. -->

| element | sensitivity | why |
|---|---|---|
| … | … | … |

## Need for careful human review: **<yes/no, and how bounded>**

<!-- Say which files a human must actually read and which can be skimmed, and
     name the specific things to confirm — the assumptions, the boundaries, the
     "this is safe because…" claims that, if wrong, matter. If there is nothing to
     check, say that too. -->

Specifically confirm:

- …

## Acceptance test

<!-- Prerequisites, then numbered steps. Each step: the command, and the exact
     expected output (paste the real successful output once you have run it).
     Make it runnable by someone else, not a description of what you did.

     NAME THE ENVIRONMENT on every step: "local dev (docker)" or "deployed
     (AWS/RDS)", or say it is environment-neutral (fmt, git show). dev and prod
     do NOT hold the same data — assert a property or a delta ("present", "count
     before +1"), not an absolute count measured in one environment. Name the
     tool that reaches each: `make mysql` = dev, `make mysql-rds` = prod; curl
     localhost = dev, curl https://api.phlaude.com = prod. When a check is about
     which build runs, name the tag: local image GIT_COMMIT / `make check-fresh`
     / /actuator/info vs the ECR tag / task-definition GIT_COMMIT. See AGENTS.md
     ("Acceptance tests must name the environment").

     EVERY acceptance test has BOTH parts below. Part 1 is run here (against dev)
     and its real output pasted. Part 2 (post-merge) is verified against
     production (AWS/RDS), after the deploy job applies — because apply only
     happens in CD, on merge, so new state does not exist before then. If the
     change alters Terraform state or anything relies on a Terraform
     output/resource, Part 2 is mandatory and must check the new state in prod. -->

Prerequisites — and the environment(s) this test needs: …

### Part 1 — pre-merge (proven in this worktree; against **local dev / docker** unless a step says otherwise)

### 1. …

```sh
…
```

Expected: …

### 2. …

```sh
…
```

Expected: …

### Part 2 — post-merge (verify against **deployed AWS/RDS** once the deploy job is green)

<!-- Mandatory for any change that alters Terraform state or relies on it. These
     steps run against production, not your local stack: use `make mysql-rds`,
     curl https://api.phlaude.com, aws cli against the real region. Give the exact
     command and expected result. If nothing needs it, say so and why (e.g. "no
     Terraform state touched", "no deployed-state dependency"). -->

### 1. …

```sh
…
```

Expected: …

## Not covered / known limitations

<!-- The honest list. What did you not test? What is only verified indirectly?
     What assumption could break later? What would you tell a reviewer you are
     least sure about? Leaving this empty is a red flag. -->

- …
