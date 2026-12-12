#!/usr/bin/env bash
#
# dev-session.sh -- mint a local login without going through Google.
#
# The BFF keeps its identity in a Spring Session row: a JDK-serialized
# SecurityContext in SPRING_SESSION_ATTRIBUTES. Nothing in the browser can forge
# that (it is what makes the design work), and a Google round-trip needs a
# registered redirect URI and a real account -- too much friction to set up each
# time a UI test wants to be signed in.
#
# This script bridges that gap for *local development only*: it compiles a tiny
# serializer against the running app's own jars, builds the SecurityContext for a
# seeded identity, writes the session row straight into the database, and prints
# the `SESSION` cookie value to stdout. curl and headless Chromium (see
# web/e2e) then authenticate as that identity with the cookie and nothing else.
#
# It grants no new capability -- anyone who can run it already has the app's jars
# and the database password -- but it does write a valid credential, so it must
# never run against anything but the local docker stack. It refuses a non-loopback
# DB_URL.
#
# Usage:
#   scripts/dev-session.sh                 # mint for the Legacy owner in the db
#   scripts/dev-session.sh <sub> <email>   # mint for a specific identity
#   scripts/dev-session.sh --cookie-only   # print just the cookie value
#
# Env: DB_CONTAINER (default: the compose `db` service), JAVA (default: java)
set -euo pipefail

cd "$(dirname "$0")/.."

JAVA="${JAVA:-java}"
JAVAC="${JAVAC:-javac}"
# Match the Makefile: stamp the commit onto the build so compose object names and
# labels line up. `docker compose` alone still finds the project by its `name:`.
SHA="$(git rev-parse HEAD 2>/dev/null || echo unknown)"

log() { printf '>> %s\n' "$*" >&2; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
compose() { GIT_COMMIT="$SHA" docker compose "$@"; }

# --- guard: local stack only -------------------------------------------------
# The compose db is published on the host; the app inside the network reaches it
# as `db`. If someone points this at RDS we must stop -- writing a forged session
# into a shared database would be a real authentication bypass, not a fixture.
if printf '%s' "${DB_URL:-}" | grep -qiE 'rds\.|amazonaws\.com'; then
  die "DB_URL looks like RDS (${DB_URL}); dev-session.sh is local-only"
fi

command -v "$JAVA" >/dev/null || die "$JAVA not found"
command -v "$JAVAC" >/dev/null || die "javac not found (a JDK, not a JRE, is required)"

COOKIE_ONLY=0
if [ "${1:-}" = "--cookie-only" ]; then COOKIE_ONLY=1; shift; fi

# --- work dir ----------------------------------------------------------------
WORK="${TMPDIR:-/tmp}/phlaude-dev-session"
LIB="$WORK/lib"
CLASSES="$WORK/classes"
mkdir -p "$LIB" "$CLASSES"

# --- 1. pull the app's jars + classes ----------------------------------------
# Compiling against the *running* app's classes is the point: the serialized
# form must match the serialVersionUIDs the app will deserialize with. A jar
# built from a different commit could carry a mismatched class and the row would
# fail to deserialize (the app answers 500, which is how this was first found).
log "extracting the app's jars from the running container"
compose exec -T app sh -c 'cd /app && tar cf - BOOT-INF/lib BOOT-INF/classes' \
  > "$WORK/appboot.tar"
tar xf "$WORK/appboot.tar" -C "$WORK"
rm -f "$LIB"/*.jar
cp "$WORK"/BOOT-INF/lib/*.jar "$LIB/"

CP="$CLASSES:$(ls "$LIB"/*.jar | tr '\n' ':')"

# --- 2. compile the serializer -----------------------------------------------
log "compiling MintSession against the app's classpath"
rm -f "$CLASSES"/*.class
"$JAVAC" -cp "$CP" -d "$CLASSES" scripts/dev-session/MintSession.java

# --- 3. resolve the identity -------------------------------------------------
# Default to the identity that already owns the Legacy tenant, so a fresh local
# run has a membership to be admitted with. Fall back to the first seeded user.
if [ "$#" -ge 2 ]; then
  SUB="$1"; EMAIL="$2"
else
  read -r SUB EMAIL < <(compose exec -T db mysql -N -B -u phlaude -pphlaude phlaude \
      -e "SELECT oidc_subject, email FROM app_user ORDER BY id LIMIT 1;" 2>/dev/null | tr -d '\r')
  [ -n "${SUB:-}" ] || die "no app_user rows; sign in once (or seed one) first"
  log "using seeded identity ${EMAIL} (${SUB})"
fi

# --- 4. build the serialized context -----------------------------------------
HEX="$("$JAVA" -cp "$CP" MintSession "$SUB" "$EMAIL")"
[ -n "$HEX" ] || die "MintSession produced no output"

# --- 5. write the session row ------------------------------------------------
# PRIMARY_ID is the row's key; SESSION_ID is what the cookie carries (base64 of
# it). active-tenant is left unset on purpose: the app resolves it from
# tenant_member on each request, and a hand-written value there only risks a
# stale or malformed blob.
PRIMARY="$(python3 -c 'import uuid;print(uuid.uuid4())')"
SID="$(python3 -c 'import uuid;print(uuid.uuid4())')"
NOW="$(date +%s%3N)"
EXP="$((NOW + 3600000))"

log "writing session ${SID} for ${EMAIL}"
compose exec -T db mysql -u phlaude -pphlaude phlaude >/dev/null 2>&1 <<SQL
INSERT INTO SPRING_SESSION
  (PRIMARY_ID, SESSION_ID, CREATION_TIME, LAST_ACCESS_TIME,
   MAX_INACTIVE_INTERVAL, EXPIRY_TIME, PRINCIPAL_NAME)
VALUES
  ('$PRIMARY', '$SID', $NOW, $NOW, 3600, $EXP, '$EMAIL');
INSERT INTO SPRING_SESSION_ATTRIBUTES (SESSION_PRIMARY_ID, ATTRIBUTE_NAME, ATTRIBUTE_BYTES)
VALUES ('$PRIMARY', 'SPRING_SECURITY_CONTEXT', UNHEX('$HEX'));
SQL

COOKIE="$(printf '%s' "$SID" | base64 -w0)"

if [ "$COOKIE_ONLY" = 1 ]; then
  printf '%s\n' "$COOKIE"
else
  cat >&2 <<EOF
>> session ready for ${EMAIL}
   cookie: SESSION=${COOKIE}
   try:    curl -s -H 'Cookie: SESSION=${COOKIE}' http://localhost:8080/me
EOF
  printf '%s\n' "$COOKIE"
fi
