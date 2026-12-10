# Plan: the React front end, hosted on the edge that already exists

Status: plan only. Nothing here is built.

Reference: `../cfml/web` builds a Vite + React app and publishes it to a private
S3 bucket behind CloudFront, with `vite build` run by CI. This plan takes that
shape and fits it to this stack, which already has a CloudFront distribution, a
WAF, access logs and a deploy role that applies Terraform.

## Hosting choice: one distribution, two hostnames

The API is one behaviour on one distribution. A second distribution for the app
would mean a second WAF ACL ($5/mo), a second log stream, a second certificate
and CORS on the API. None of that buys anything for a single-page toy, and the
app belongs on the apex that has no other record today.

Instead the existing distribution grows two aliases and path behaviours:

| Hostnames | `phlaude.com` (app), `api.phlaude.com` (API) — same distribution |
| Order | Match | Origin | Cache | Notes |
| --- | --- | --- | --- | --- |
| 1 | `/customers`, `/customers/*` | ALB (VPC origin) | CachingDisabled, AllViewer | what exists today |
| 2 | `/assets/*` | S3 | CachingOptimized | Vite hashes these |
| 3 | default | S3 | CachingDisabled | function rewrites, then `/index.html` |

Consequences, all wanted:

- The app calls `fetch('/customers')` and gets the API: same origin, no CORS, no
  second hostname in the app's config. The apex has no A/AAAA record today, so
  the app is the first thing there rather than a cutover off another host.
- One WAF, one bucket of logs, one certificate with two names, one place where
  "what is served" is written down.
- A web deploy changes no Terraform: sync objects, invalidate `/index.html`.
  An API deploy changes no objects: it moves the image tag. The two do not
  queue behind each other.

Consequence to accept knowingly: behaviours are path-based, not host-based, so
`phlaude.com/customers` answers the API too. That is not a leak (the API is
public already), and refusing it would mean a host check in the router function
— a mechanism for a problem nobody has.

## Routing rule that must not be broken

**SPA routes must not shadow API paths.** `/customers` and `/customers/*`
belong to the ALB, so the app's own routes live under a prefix the API does not
use, or use the hash router:

- `/` - list, `/edit/<id>` - form (recommended), or
- `/#/edit/<id>` if that prefix ever collides.

A deep link to `/edit/3` must return `index.html` with 200, not the API's 404.
That is asserted below, because it is the failure that looks like "the app is
broken only after a refresh".

## Resources (Terraform)

New, in `terraform/` (file suggestion: `web.tf`):

- `aws_s3_bucket.web` = `${project}-web-${account}`: public access blocked,
  versioning on (a bad build is restored by copying the previous `index.html`),
  lifecycle expiry for noncurrent versions after 30 days.
- `aws_cloudfront_origin_access_control.web` and a bucket policy that allows
  `cloudfront.amazonaws.com` only for this distribution's ARN.
- A second origin on the existing `aws_cloudfront_distribution.main`, plus the
  ordered cache behaviours above and a cache policy for `assets` (managed
  `CachingOptimized` is enough).
- `aws_acm_certificate` (us-east-1) for `[${var.domain}, api.${var.domain}]`: the
  issued certificate covers `api` only and ACM cannot add a name to it, so this
  is a new certificate with both names. The distribution takes one certificate
  for all its aliases, so both names move to the new one; the old certificate is
  retired after. Sequence it as its own apply before the alias switches, or the
  distribution update references a certificate that is not yet issued.
- A `cloudflare_dns_record` for the apex, `phlaude.com` (CNAME, proxied false):
  Cloudflare flattens a CNAME at the zone apex, so this is the same record shape
  as `api`. No `www` — nothing asks for it.

Modified: the `hide_actuator` function is replaced by a `web_router` function on
`viewer-request` attached to the default behaviour:

1. `/actuator*` (after the existing normalisation) → 404, unchanged behaviour.
2. a path with no file extension, or `/` → rewrite to `/index.html`.
3. otherwise pass through, so a missing `/assets/...` is a real 404 and not an
   HTML page that the browser then parses as JavaScript.

Terraform owns the bucket, the behaviours and the certificate. It does not own
the objects: CI writes those, like the image tag.

## Publishing (CI)

In the `deploy` job, after the image push and before/after the apply as fits the
behaviour change:

```sh
(cd web && npm ci && npm run build)
aws s3 sync web/dist "s3://${WEB_BUCKET}" \
  --cache-control "public, max-age=31536000, immutable" \
  --exclude index.html --exclude '*' --include 'assets/*'
aws s3 cp web/dist/index.html "s3://${WEB_BUCKET}/index.html" \
  --cache-control "no-cache" --content-type text/html
aws cloudfront create-invalidation --paths /index.html
```

- `assets/*` is immutable because Vite puts a content hash in the name. Those
  files are never overwritten, so `--delete` is not used: deleting an old asset
  while an edge cache still holds the previous `index.html` serves a 404 for a
  file the page is asking for. The bucket's lifecycle expires them instead.
- `index.html` is the only mutable object, uploaded with `no-cache`, and one
  invalidation path is enough.
- The deploy role already has `s3:*` and `cloudfront:*` through
  `PowerUserAccess`; no new policy is needed for the upload. Narrow it later if
  the role ever stops being "apply the whole stack".
- A PR builds `web/` (and runs its tests) but publishes nothing, same as the
  Java side.

## Front-end shape

Deliberately smaller than `../cfml/web`: that project is a micro-frontend in a
larger shell and needs Redux. This is one list and one form.

- `web/`: Vite + React, `base: '/'` (cfml uses `'./'` because its bundles sit
  under a versioned CDN path; this app is served from the root of its hostname).
- No Redux, no router library until there is a second view; `useState` and
  `fetch`. If the router is needed, `react-router` with `createBrowserRouter`,
  not a hand-rolled history listener.
- One API module (`api.js`) with the four calls the API has: list, get, create,
  update, delete. Errors surface as text with the status, not a spinner forever.
- The form validates the same bounds the OpenAPI spec does (`name` <= 100,
  `email` <= 320) so the common mistake is a field message, not a 400 round trip.

## Tests that can fail

Java side stays as it is. New:

- **Vitest + React Testing Library**, in `web/`: the API module (5 verbs, error
  mapping), the form's two boundary cases (100/101 chars, malformed email), and
  the list's empty state. Run by the `test` job.
- **bats**, extending `test/`:
  - `GET /` is 200, `text/html`, `cache-control` contains `no-cache`.
  - A deep link (`/edit/3`) is 200 and returns the same `index.html`.
  - A hashed asset from the built `index.html` is 200 with
    `max-age=31536000` and `immutable`.
  - `GET /customers` still reaches the API (200 JSON, not HTML).
  - `GET /actuator/health` is still 404.
  - A missing `/assets/nope.js` is 404, not `index.html`.

These are the claims this design can get wrong, and each one is cheap to assert
from CI after the apply.

## Order of work

1. `web/` skeleton + API module + form + list, with Vitest. No infrastructure.
2. Certificate with both names, bucket, OAC, behaviours, function; the aliases
   switch after the certificate is issued.
3. Publish step in `deploy`; first real deployment of the app.
4. bats claims above; then the SPA route prefix decision is checked for real.

## Not doing

- A second CloudFront distribution, and therefore CORS on the API.
- A CDN path with a version directory (`ax-ui/<version>/...`). Vite's hashed
  filenames already give immutable assets; a directory per deploy would add a
  moving pointer to publish, which is the problem versioning was meant to solve.
- SSR, a design system, or client-side routing for one screen.
