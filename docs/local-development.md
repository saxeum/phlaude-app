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

## Without touching the shared Google client

If a Google round-trip is too much for occasional UI work, a `@Profile("local")`
stub — a second filter chain that authenticates a fixed test user, with a seeded
membership — avoids the console step and the secret. It does not exercise the
real OAuth or CSRF path, and must never be reachable outside local development.
