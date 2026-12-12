# Local development: the front end against a local backend and a docker database

Two processes and a container:

```
docker compose db (mysql:8.4, :3306)   <- make db
the Spring app (:8080)                 <- make up, or ./mvnw spring-boot:run
vite dev server (:5173)                <- cd web && npm run dev
```

The app calls the API same-origin: in production CloudFront routes `/customers`,
`/tenants/*`, `/session/*`, `/me`, `/logout`, `/oauth2/*` to the ALB and serves
everything else from S3. In development **vite stands in for the edge** — its
dev-server proxy forwards those same paths to the backend on :8080.

## Run it

```sh
scripts/bootstrap-local-env.sh you@gmail.com   # writes .env from the zuchat client
make up                                         # db + app, both containers
cd web && npm run dev                           # the front end on :5173
```

Open `http://localhost:5173`. To run the app from source against the same
database instead of the container:

```sh
make db
set -a; . ./.env; set +a         # export the GOOGLE_* values
./mvnw spring-boot:run           # boots against jdbc:mysql://localhost:3306/phlaude
```

The database's default `DB_URL` already points at the compose db, so a source run
needs nothing else. Flyway applies the migrations at startup.

## What is required for sign-in

The app is a server-side Google OAuth (BFF) with **no dev bypass**: `/me` needs a
real session, so three things must hold or you land on `/?login_error`.

1. **A registered redirect URI.** Google rejects any callback that is not
   pre-registered on the client. This repository's client (project
   `saxeum-b9b1f`, reused from zuchat) currently lists only zuchat's own
   `http://localhost:8000/auth` and `:8001/auth`. Add, for local development:

   ```
   http://localhost:5173/login/oauth2/code/google
   ```

   (the `:5173` origin — the vite proxy sends `X-Forwarded-Host: localhost:5173`,
   so Spring builds the `redirect_uri` for the vite origin, not :8080). If you
   instead hit the backend directly with no proxy, register
   `http://localhost:8080/login/oauth2/code/google` too.

2. **Credentials in the environment.** `.env` (written by the script above) sets
   `GOOGLE_CLIENT_ID` and `GOOGLE_CLIENT_SECRET`; compose passes them into the
   container. Without them the client id is `not-configured` and the Google
   redirect is refused, as it should be.

3. **A membership for your identity.** `TenantProvisioning.onLogin` admits a
   verified login only if it has an invite, or is the configured legacy owner of
   tenant 1. A fresh local database is `tenant 1 = "Legacy"` with no members, so
   set `LEGACY_TENANT_OWNER_EMAIL` to your address (the bootstrap script does
   this) — that claims tenant 1 as owner on first sign-in. Otherwise seed a row in
   `tenant_member` by hand.

The redirect URI alone is necessary but not sufficient: without (2) the redirect
is refused at Google, and without (3) a *successful* login is bounced to
`/?login_error` because the identity has no tenant.

## The vite proxy

`web/vite.config.js` forwards every non-asset path the SPA calls, and sets
`X-Forwarded-Host`/`X-Forwarded-Proto` so Spring (which runs with
`forward-headers-strategy: framework`) builds OAuth redirects and cookie
attributes for `:5173`. Adding a new API path means adding it to the list in that
config, or vite will answer with its HTML fallback (a `200 text/html` that is not
the API) instead of reaching the backend.

## When you do not need vite

To exercise the API alone, `make up` puts the backend on :8080; `curl` it
directly. The front end is only needed for UI work.

## Signing in without Google: `make dev-session`

For scripted UI work — a headless browser test that needs to be signed in — the
Google round-trip is the wrong tool: it needs a registered redirect URI, a real
account and a human. Instead, `scripts/dev-session.sh` mints the session directly.

The BFF keeps its identity in a **Spring Session row**: a JDK-serialized
`SecurityContext` in `SPRING_SESSION_ATTRIBUTES` (the blob begins `0xACED0005`).
That is why a hand-written JSON or SQL row cannot stand in for one — the
serialized form must match the running app's classes exactly. The script bridges
that:

1. It pulls the app's jars and classes out of the running container (so the
   serialization matches the commit that is actually running — compiling against
   a different build gives a mismatched class and a 500 on first use).
2. Compiles `scripts/dev-session/MintSession.java` against that classpath and
   serializes a `SecurityContext` for a seeded `OidcUser`.
3. Writes the `SPRING_SESSION` / `SPRING_SESSION_ATTRIBUTES` rows, and prints the
   cookie value — the base64 of the session id.

```sh
make dev-session              # mint for the Legacy owner in the db
make dev-session              # ...or scripts/dev-session.sh <sub> <email>
COOKIE=$(scripts/dev-session.sh --cookie-only)   # just the value
curl -s -H "Cookie: SESSION=$COOKIE" http://localhost:8080/me
```

The resulting cookie authenticates curl, vite and a browser identically, because
it is the same row a real login would have created. `active-tenant` is
deliberately left unset: the app resolves it from `tenant_member` on every
request, so a hand-written value there only risks a stale or malformed blob.

**Local only.** The script refuses to run if `DB_URL` looks like RDS (writing a
forged session into a shared database is an authentication bypass, not a
fixture). Each invocation leaves one session row behind; they expire in an hour.

An alternative once floated was a `@Profile("local")` filter chain that
authenticates a fixed user. That would avoid the console step too, but it adds a
second authentication path to the running app — code that must never be reachable
outside local development. Minting a session instead keeps the app's only login
path the real one, and the extra machinery lives entirely in a script.

## UI end-to-end test: `make web-e2e`

`make web-test` runs vitest in jsdom, where `fetch` is stubbed: it proves the
request the app *builds*, not that vite proxies it, that the cookie authenticates
it, or that CSRF accepts it. `make web-e2e` closes that gap with a real headless
Chromium (from the Playwright cache on `CHROME`, or `/usr/bin/chromium`) driven
over the Chrome DevTools Protocol by `web/e2e/driver.mjs` — no Playwright test
dependency, just the four CDP calls it needs.

It assumes the stack is already up (`make up`, plus the vite dev server), mints a
session, then: loads the app, checks the shell authenticated, opens the form,
creates a customer, asserts the row appears in the refresh, and deletes it again
so repeated runs do not silt up the local table.

```sh
make up                       # db + app
cd web && npm run dev         # in another pane
make web-e2e                  # from the repo root
```

`make verify` runs it after `test` and `web-test`, before `check-fresh`. Because a
browser test needs a running stack that CI cannot provide, it is a **no-op that
says so** when the backend or vite is down (like `check-fresh`), not a failure —
the line printed makes the skip visible rather than silent.

The one trap worth knowing when writing more of these: a bare `<button>` is
`type=submit`, so clicking "the button after the form" can hit **Sign out** first.
The driver's `click(text, { form: true })` scopes the search to the form.
