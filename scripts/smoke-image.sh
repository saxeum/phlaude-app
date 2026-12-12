#!/usr/bin/env bash
# Smoke test a built image: boot it against a throwaway MySQL and wait for the
# health probe to go live. Proves the image starts, the entrypoint works, Flyway
# applies against a fresh schema, and the app serves /actuator/health.
#
# The database is a private, disposable container on its own network: it is never
# the dev compose db and never RDS, and it is destroyed on exit. This is the only
# database the smoke test touches.
#
# Used by `make smoke-image` and by the PR/deploy jobs in ci.yml, so what is
# verified locally is what CI verifies.
#
# Usage: scripts/smoke-image.sh <image-ref>   (e.g. phlaude-app:smoke)
set -euo pipefail

IMAGE="${1:?usage: smoke-image.sh <image-ref>}"

NET="phlaude-smoke-net-$$"
DB="phlaude-smoke-db-$$"
APP="phlaude-smoke-app-$$"
TIMEOUT="${SMOKE_TIMEOUT:-120}"

cleanup() {
  docker rm -f "$APP" >/dev/null 2>&1 || true
  docker rm -f "$DB" >/dev/null 2>&1 || true
  docker network rm "$NET" >/dev/null 2>&1 || true
}
trap cleanup EXIT

echo ">> smoke: network $NET"
docker network create "$NET" >/dev/null

echo ">> smoke: throwaway MySQL"
docker run -d --name "$DB" --network "$NET" \
  -e MYSQL_DATABASE=phlaude -e MYSQL_USER=phlaude -e MYSQL_PASSWORD=phlaude \
  -e MYSQL_ROOT_PASSWORD=rootpw \
  mysql:8.4 >/dev/null

echo ">> smoke: waiting for MySQL"
for i in $(seq 1 60); do
  if docker exec "$DB" mysqladmin ping -h 127.0.0.1 -uroot -prootpw >/dev/null 2>&1; then
    echo ">> smoke: MySQL ready (${i}s)"
    break
  fi
  [ "$i" -eq 60 ] && { echo ">> smoke: MySQL never became ready"; docker logs "$DB" | tail -20; exit 1; }
  sleep 1
done

echo ">> smoke: booting $IMAGE"
# Publish :8080 on an ephemeral host port so a local app on 8080 does not clash.
docker run -d --name "$APP" --network "$NET" -p 127.0.0.1::8080 \
  -e DB_URL=jdbc:mysql://"$DB":3306/phlaude \
  -e DB_USERNAME=phlaude -e DB_PASSWORD=phlaude \
  "$IMAGE" >/dev/null

HOST_PORT="$(docker port "$APP" 8080/tcp | head -1 | sed 's/.*://')"
echo ">> smoke: app on 127.0.0.1:${HOST_PORT}/actuator/health/readiness"

echo ">> smoke: waiting for health (up to ${TIMEOUT}s)"
for i in $(seq 1 "$TIMEOUT"); do
  if ! docker ps --format '{{.Names}}' | grep -qx "$APP"; then
    echo ">> smoke: app container exited before it was healthy"
    docker logs "$APP" | tail -40
    exit 1
  fi
  code="$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:${HOST_PORT}/actuator/health/readiness" || true)"
  if [ "$code" = "200" ]; then
    echo ">> smoke: healthy after ${i}s — $(curl -s "http://127.0.0.1:${HOST_PORT}/actuator/health/readiness")"
    exit 0
  fi
  sleep 1
done

echo ">> smoke: not healthy after ${TIMEOUT}s (last status: ${code:-none})"
docker logs "$APP" | tail -40
exit 1
