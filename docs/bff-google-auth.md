# Google sign-in for the UI, as a BFF

> Status: **design**. Nothing here is wired yet. This is the "why" and the shape,
> so the implementation issues have a reference. The flow is drawn in
> `docs/bff-flow.svg`.

We want "sign in with Google" on the React UI. The decision is **not** to do it in
the browser. The UI gets no auth library, holds no token, and cannot reach Google
directly. The **backend** does the OAuth dance and the UI talks to it with a
session cookie. That pattern is a **Backend-for-Frontend (BFF)**.

---

## Why a BFF, not the obvious SPA flow

The obvious approach — Google Identity Services in the SPA, an ID token in
JavaScript, `Authorization: Bearer` on API calls — is common and it leaks a
bearer token into a place any script on the page can read. It is also more work
to keep right: refresh, silent renewal, and a token that has to be re-verified in
three places.

The BFF moves all of it server-side:

- **No token in the browser.** The browser gets one `HttpOnly` cookie, which
  JavaScript cannot read, sent automatically on every request.
- The **client secret never leaves the server**. The SPA only ever sees a redirect.
- The **API and the UI share one identity**, because they are one origin: the
  session cookie authenticates `/customers` exactly as it gates the page.
- **Logout is a server action** — delete the session — not "forget the token in JS".

The cost is a session store and CSRF protection. Both are small and both are the
standard price; the alternative is defending a bearer token in a browser.

### What this does and does not protect against

Be honest about it: a stateless protocol needs **some** credential in the browser
on every request, and that is still true here. The BFF changes *what* the
credential is and *what a leak costs*, it does not remove the credential.

| | Bearer token (SPA) | BFF session cookie |
| --- | --- | --- |
| What the browser holds | the access **token** | an opaque **session id** |
| Readable by JavaScript | **yes** | **no** (`HttpOnly`) |
| Usable by JavaScript | yes | **yes** — cookies attach automatically |
| Portable off the machine | **yes** — paste the string anywhere | no — bound to the browser |
| Revocable server-side | hard (stateless JWT) | **yes** — delete the session |
| Lifetime | until token/refresh expiry | until the server ends the session |

So the real wins are: **XSS cannot steal the credential** (a script cannot read an
`HttpOnly` cookie, so it cannot exfiltrate it to another machine), and **the server
can revoke it**. What it does *not* do: **XSS can still act through the session** —
a script on the page can call the API and the cookie rides along. XSS is still a
serious bug, and output-encoding still matters. That is also why CSRF protection is
part of the design rather than an afterthought.

## The flow

See `docs/bff-flow.svg` for the drawing. In words:

1. The browser asks for a page with no session. The app redirects (302) to
   Google's authorization endpoint, carrying `client_id`, `redirect_uri`, a random
   `state`, and the requested scopes.
2. The user signs in and consents at Google.
3. Google redirects back to the **callback** with `?code=...&state=...`. The app
   checks `state` (CSRF) and exchanges the `code` for tokens in a **server-to-server
   POST** that includes the `client_secret`. The browser is not part of this step
   and never sees the secret or the raw tokens.
4. The app verifies the returned `id_token` (signature against Google's JWKS,
   issuer, audience, expiry), applies its **allowlist**, and establishes a
   **session** — a server-side record keyed by an opaque `HttpOnly` cookie.
5. From then on the browser sends only the cookie. The app resolves it to a session
   and serves both the SPA and the API on that identity. Logout is the app deleting
   the session and clearing the cookie.

The shaded band in the diagram is the point of the whole design: **steps 6–9 run
entirely between the server and Google**, and nothing in them is exposable to the
page.

## How it maps onto this stack

The pieces already exist to hang this on:

- **One origin for SPA and API.** The UI (S3/CloudFront) and `api.<domain>` are one
  distribution, so a cookie set here is sent to `/customers` with no CORS or
  `SameSite=None` gymnastics. This is what makes the BFF clean rather than clever.
- **CloudFront Functions cannot make network calls**, so no JWT verification happens
  at the edge. The app layer is where the check lives — which the BFF wants anyway.
- **Spring does the protocol.** `spring-boot-starter-oauth2-client` implements the
  Google authorization-code flow and returns an authenticated principal; the app
  only decides the session and the allowlist.
- **The ALB is internal** (CloudFront VPC origin), so the ALB's own `authenticate-oidc`
  action is the wrong tool here — its redirects would target the ALB's DNS, not the
  public hostname.

## Reusing the existing Google client (zuchat)

There is already a working Google web client and a working set of secrets at
`~/.config/zuchat/`:

| File | What it is | Reuse |
| --- | --- | --- |
| `google-oauth.json` | the **web** OAuth client (client_id + secret), project `saxeum-b9b1f` | reuse the client; **add a redirect URI** |
| `allowed-emails` | a one-line allowlist (`datafabricz@gmail.com`) | same idea: who may sign in |
| `session-secret` | a 45-byte signing key | same role: key the session |
| `bootstrap-aws-secrets.sh` | pushes those files into Secrets Manager under `zuchat/*` | same pattern, new prefix |

**The redirect URI is the one thing we add by hand.** Google requires every callback
URL to be pre-registered. We will need, for production:

```
https://phlaude.com/login/oauth2/code/google
```

and for local development the Spring default landing (`http://localhost:8080/login/oauth2/code/google`).
You add these in the Google Cloud console under the client's *Authorised redirect
URIs* when we reach that step — the flow cannot complete until they exist. The
`zuchat` local URIs (`http://localhost:8000/auth`, `:8001/auth`) stay as they are.

## What we will need in this repo (not built yet)

- A Secret in Secrets Manager with the Google **client secret**, read by the task
  execution role the same way the DB password already is. The **client_id** is not
  secret and can be plain task environment.
- A **session** — signed cookie or a server-side store (the app already has MySQL;
  a `spring-session-jdbc` store would survive across the two ECS tasks, which an
  in-memory session would not, since the ALB spreads requests across them).
- An **allowlist** check after the id_token is verified, so only the intended
  addresses sign in.
- The sign-in and sign-out routes, and a UI affordance that reflects the session.
- CSRF protection for the state-changing API calls now that a cookie is the credential.

## Consequences worth stating plainly

- **Adding sign-in to the UI alone protects nothing.** `/customers` is public today;
  the cookie must gate the API too or the auth is decoration. This design does both
  because both are one origin.
- **Two tasks need a shared session store.** An in-memory Spring session would
  authenticate a user on one task and 401 them on the other. MySQL-backed session
  storage closes that; it is the same "shared state, not per-process" lesson the
  app's own history (`the-desired-count-problem`) already learned once.
- **`state` is not optional**, and the callback must reject a mismatched one.

## Open questions

- Session mechanism: `spring-session-jdbc` in the existing MySQL, or a signed
  stateless cookie with a short TTL. The DB store allows server-side logout; the
  cookie needs no schema. Decide when we build it.
- Domains: the client is registered to a Google project; confirm `phlaude.com` is
  acceptable as a redirect host for it, or whether a separate client is wanted.
