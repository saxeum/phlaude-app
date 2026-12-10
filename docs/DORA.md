# DORA — the four delivery metrics, and how this stack would produce them

> Context: the objective ("own the squad's engineering-health metrics (DORA) and
> act on what they show") is a delivery-instrumentation goal, and this repo has
> none of it today. This doc is the model; epic **#21** and its children are the
> work. It is ported from `../cfml/docs/DORA.md`, which built the same idea
> against a reconstructed stack; here it is fitted to the stack that actually runs
> (Spring Boot on ECS Fargate, RDS MySQL, CloudFront in front).

---

## 0. Disambiguation (important)

"**DORA**" is ambiguous. In this engineering context it is **not** the EU *Digital
Operational Resilience Act*. It is **DevOps Research and Assessment** — the research
program (now under Google Cloud) behind the annual **State of DevOps** report, which
identified the metrics that predict software-delivery and organisational performance.

- **DORA** — DevOps Research and Assessment (the practices/metrics). ← *this doc*
- **DORA report** — the annual research publication.
- **The four keys / four metrics** — the measured outcomes below.

---

## 1. The metrics

### The original four ("four keys")
| # | Metric | Question it answers | Unit |
|---|--------|--------------------|------|
| 1 | **Deployment Frequency** | How often we ship to prod | deploys / day-week-month |
| 2 | **Lead Time for Changes** | Commit → running in prod | hours / days |
| 3 | **Change Failure Rate** (CFR) | % of deploys that cause a failure | % |
| 4 | **Time to Restore Service** (MTTR) | Detect → recover from a failure | hours / days |

### The 2024+ expansion (Google's updated model)
- **Reliability** added as a fifth outcome (availability/SLO conformance), and metric
  #4 became **Failed Deployment Recovery Time**. The newer report reframes the four
  around three *outcomes*: **speed**, **stability**, **throughput**.

### Performance bands (from the reports)
| Band | Deploy freq | Lead time | CFR | MTTR |
|---|---|---|---|---|
| **Elite** | on-demand (multiple/day) | < 1 hour | 0–5% | < 1 hour |
| **High** | daily–weekly | 1 day–1 week | 5–10% | < 1 day |
| **Medium** | weekly–monthly | 1 week–1 month | 10–15% | 1 day–1 week |
| **Low** | monthly–yearly | > 1 month | 15–30% | > 1 week |

Speed and stability are **not** a trade-off — elite performers get *both*
(trunk-based dev, small batches, automated testing, CI/CD, fast feedback).

---

## 2. What "being DORA tracked" means

It is not a compliance checkbox — it is **continuous measurement of the delivery
system**, owned by the team, acted on every iteration. Concretely:

1. **Every deploy is an event.** Production releases are recorded (service,
   version/commit, timestamp, initiator, environment).
2. **Every commit is linked.** A change is traced commit/PR → build → artefact →
   deploy, so lead time is computable end-to-end.
3. **Every incident is linked to a deploy.** Failures are attributed to a release
   (CFR), and time-to-restore is measured from the incident record.
4. **Metrics are per-service** and reviewed on a cadence (retro / monthly ops
   review), driving actions: smaller batches, more automation, a faster rollback.
5. **Guardrails:** measure trends, never rank individuals — it is a *system*
   diagnostic, and gaming it (tiny no-op deploys) is an explicitly called-out
   anti-pattern.

---

## 3. How the numbers are produced (instrumentation patterns)

| Metric | Typical sources |
|---|---|
| Deployment Frequency | CI/CD (GitHub Actions), ECS deployment events / `SERVICE_STEADY_STATE`, ArgoCD |
| Lead Time for Changes | VCS (PR open → merge) joined to the deploy event |
| Change Failure Rate | Deploy events ⨝ incidents and rollback events |
| Time to Restore | Incident open → resolved, or error-rate recovery in CloudWatch |
| Reliability (new) | SLO dashboards: ALB 5xx, latency, availability |

Off-the-shelf options: **DORA / Four Keys** (Google, open-source), Sleuth, LinearB,
Haystack, Faros — or a thin custom pipeline from CI + CloudWatch. The gold-standard
definition is **Google Cloud's "Four Keys" reference implementation**.

---

## 4. How it maps onto this stack

```
git push ──► CI (build/test) ──► image ──► ECS deploy ──► ALB ──► CloudFront ──► traffic
   │                │               │            │
   │ lead time ─────┘               │  deploy    │
   └──────────────────────────────► event ◄──────┘
                                     │
             CloudWatch ◄────────────┴──► incident (alarm → SNS)
                    (CFR, MTTR, Reliability)
```

The pieces this repo already runs and where each metric would attach:

- **Deploy** is `.github/workflows/ci.yml` `deploy` on master, gated on `test` and
  `terraform`. It applies a saved plan and rolls the service to the commit's
  immutable image tag — so the commit SHA is already the deploy identity.
- **CloudWatch Logs** (`aws_cloudwatch_log_group.app`) already collects request and
  error volume from the task.
- **ALB** (`aws_lb.main`) already exposes `HTTPCode_Target_5XX_Count` and
  `TargetResponseTime` — the failure and latency signals.
- **RDS MySQL** is shared state; there is no per-instance split to reconcile.
- **CloudFront** is the edge (WAF, access logs) in front of the ALB.

Mapping:

| Metric | Source in this stack | Issue |
|---|---|---|
| Deployment Frequency | CI deploy event (SHA, timestamp) | #22 |
| Lead Time for Changes | commit/PR timestamp ⨝ the deploy event | #22 |
| Change Failure Rate | ALB 5xx alarm → SNS | #23 |
| Time to Restore | alarm recovery (`ok_actions`) | #24 |
| Review pane | CloudWatch dashboard | #25 |
| Attribution | request-id header | #26 |
| Task reliability | ECS Container Insights | #27 |

---

## 5. Guardrails / caveats

- **Never** use DORA to rank people or squads punitively — it measures the *system*.
- **Gaming:** many trivial deploys inflate frequency without value; pair with CFR
  and reliability.
- **Attribution is hard:** a shared pipeline blurs per-service lead time.
- **Sampling ≠ truth:** incident tooling that under-captures failures makes CFR look
  too good.
- **Context matters:** bands are benchmarks, not targets; a toy may legitimately sit
  "high" on frequency and ignore the rest until it holds real data.

---

## 6. TL;DR for a conversation

> "Being DORA-tracked means we instrument the pipeline to continuously measure the
> four delivery metrics — deployment frequency, lead time, change failure rate, and
> time to restore — per service, and review them each iteration to drive
> improvement. Here that means CI emits a deploy event per master deploy, an ALB 5xx
> alarm to SNS is the change-failure signal, its recovery transition is the
> time-to-restore clock, and one CloudWatch dashboard shows all four. It is the
> instrumentation that makes delivery health *measurable* rather than anecdotal."

See `../cfml/docs/DORA.md` for the original, and epic #21 for the work.
