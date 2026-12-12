# Review: <short title>

<!--
Copy this file to `review.md` in the worktree root when the work is ready for
review, fill every section, render it to `review-<shorthash>.pdf`, then stop and
wait. `review.md` stays a gitignored temp file; the sha-named PDF is committed and
is what the human reads. Do not push or open a PR until a human has said go; then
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
     Make it runnable by someone else, not a description of what you did. -->

Prerequisites: …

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

## Not covered / known limitations

<!-- The honest list. What did you not test? What is only verified indirectly?
     What assumption could break later? What would you tell a reviewer you are
     least sure about? Leaving this empty is a red flag. -->

- …
