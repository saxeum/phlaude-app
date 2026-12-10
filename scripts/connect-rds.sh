#!/usr/bin/env bash
# connect-rds.sh -- fetch the RDS master credentials from Secrets Manager and
# open an interactive MySQL prompt.
#
# The database is private and its security group admits only the ECS service
# SG, so run this either from inside the VPC or with an SSM port-forward
# through an in-VPC host.
#
# Usage:
#   ./connect-rds.sh
#   BASTION_INSTANCE_ID=i-0abc... ./connect-rds.sh   # SSM port-forward
#
# Overrides: REGION, PROJECT, DB_IDENTIFIER, LOCAL_PORT, BASTION_INSTANCE_ID
set -euo pipefail

REGION="${REGION:-ap-southeast-2}"
PROJECT="${PROJECT:-phlaude-app}"
DB_IDENTIFIER="${DB_IDENTIFIER:-${PROJECT}-db}"
LOCAL_PORT="${LOCAL_PORT:-13306}"
BASTION_INSTANCE_ID="${BASTION_INSTANCE_ID:-}"

log() { printf '>> %s\n' "$*" >&2; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

command -v aws >/dev/null 2>&1 || die "aws CLI not found"

# --- 1. endpoint -------------------------------------------------------------
log "resolving ${DB_IDENTIFIER} in ${REGION}"
read -r ENDPOINT PORT SECRET_ARN DB_NAME < <(
  aws rds describe-db-instances \
    --db-instance-identifier "$DB_IDENTIFIER" \
    --region "$REGION" \
    --query 'DBInstances[0].[Endpoint.Address,Endpoint.Port,MasterUserSecret.SecretArn,DBName]' \
    --output text
)
[ -n "${ENDPOINT:-}" ] && [ "$ENDPOINT" != "None" ] || die "no endpoint - is the instance up and applied?"
[ "$SECRET_ARN" != "None" ] || die "no managed master secret (manage_master_user_password?)"
PORT="${PORT:-3306}"
DB_NAME="${DB_NAME:-None}"; [ "$DB_NAME" != "None" ] || DB_NAME="phlaude"

# --- 2. credentials ----------------------------------------------------------
log "reading master credentials from Secrets Manager"
SECRET_JSON="$(aws secretsmanager get-secret-value \
  --secret-id "$SECRET_ARN" --region "$REGION" \
  --query SecretString --output text)"
DB_USER="$(printf '%s' "$SECRET_JSON" | python3 -c 'import sys,json;print(json.load(sys.stdin)["username"])')"
DB_PASS="$(printf '%s' "$SECRET_JSON" | python3 -c 'import sys,json;print(json.load(sys.stdin)["password"])')"

# --- 3. client ---------------------------------------------------------------
if ! command -v mysql >/dev/null 2>&1; then
  log "installing a mysql client"
  if command -v dnf >/dev/null 2>&1; then sudo dnf install -y mariadb105
  elif command -v yum >/dev/null 2>&1; then sudo yum install -y mariadb105
  elif command -v apt-get >/dev/null 2>&1; then sudo apt-get update && sudo apt-get install -y default-mysql-client
  elif command -v pacman >/dev/null 2>&1; then sudo pacman -Sy --noconfirm mariadb-clients
  elif command -v brew >/dev/null 2>&1; then brew install mysql-client
  else die "no known package manager; install a mysql/mariadb client manually"
  fi
fi

# --- 4. reachability ---------------------------------------------------------
reachable() { (exec 3<>"/dev/tcp/$1/$2") 2>/dev/null; }

tunnel_pid=""
cleanup() { [ -n "$tunnel_pid" ] && kill "$tunnel_pid" 2>/dev/null || true; }
trap cleanup EXIT

# `mysql` is a deprecated alias for `mariadb` on Debian/Ubuntu; use the real name.
CLIENT="$(command -v mariadb || command -v mysql)" || die "no mysql/mariadb client"
mysql_cmd=("$CLIENT" -u "$DB_USER" -p"$DB_PASS" "$DB_NAME")

if reachable "$ENDPOINT" "$PORT"; then
  log "connecting directly to ${ENDPOINT}:${PORT}"
  "${mysql_cmd[@]}" -h "$ENDPOINT" -P "$PORT"
  exit $?
fi

if [ -n "$BASTION_INSTANCE_ID" ]; then
  command -v session-manager-plugin >/dev/null 2>&1 \
    || die "session-manager-plugin not installed (needed for SSM port-forward)"
  log "opening SSM tunnel ${LOCAL_PORT} -> ${ENDPOINT}:${PORT} via ${BASTION_INSTANCE_ID}"
  aws ssm start-session \
    --target "$BASTION_INSTANCE_ID" \
    --region "$REGION" \
    --document-name AWS-StartPortForwardingSessionToRemoteHost \
    --parameters "$(printf '{"host":["%s"],"portNumber":["%s"],"localPortNumber":["%s"]}' \
        "$ENDPOINT" "$PORT" "$LOCAL_PORT")" \
    >/dev/null 2>&1 &
  tunnel_pid=$!
  for _ in $(seq 1 40); do reachable 127.0.0.1 "$LOCAL_PORT" && break; sleep 0.5; done
  reachable 127.0.0.1 "$LOCAL_PORT" || die "tunnel did not come up (check the host's SG reaches the db SG)"
  log "connecting via tunnel"
  "${mysql_cmd[@]}" -h 127.0.0.1 -P "$LOCAL_PORT"
  exit $?
fi

cat >&2 <<EOF
error: ${ENDPOINT}:${PORT} is not reachable from here.

The instance is private (publicly_accessible = false) and its security group
admits only the ${PROJECT}-service SG on 3306. CloudShell sits outside the VPC,
so there is no direct route. Choose a path into the VPC, then re-run:

  1. SSM port-forward through an in-VPC host that the db SG admits:
       BASTION_INSTANCE_ID=i-... $0
     (the host must carry the ${PROJECT}-service SG, or you add its SG to the
      ${PROJECT}-db SG ingress)

  2. Run a throwaway mysql-client task in the VPC (mysql:8.4 image, same
     private subnets + service SG), then exec or stream from it.

Resolved: endpoint=${ENDPOINT} db=${DB_NAME} user=${DB_USER} secret set
EOF
exit 1
