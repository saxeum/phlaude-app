#!/usr/bin/env bash
# mysql-prompt.sh -- drop into an interactive MySQL prompt on the private RDS.
#
# The DB lives in its own VPC and admits only the phlaude-app-service SG. This
# script stands up a throwaway EC2 jumphost in that VPC *carrying that SG*,
# port-forwards 3306 over SSM Session Manager, and cleans everything up on exit.
#
# Usage:  ./scripts/mysql-prompt.sh
# The jumphost carries an EC2 self-terminate after TTL_MINUTES (default 180), so
# an unclean exit cannot strand it.
#
# Env:    REGION, PROJECT, DB_IDENTIFIER, INSTANCE_TYPE, TTL_MINUTES, KEEP=1 (don't tear down)
set -euo pipefail

REGION="${REGION:-ap-southeast-2}"
PROJECT="${PROJECT:-phlaude-app}"
DB_IDENTIFIER="${DB_IDENTIFIER:-${PROJECT}-db}"
INSTANCE_TYPE="${INSTANCE_TYPE:-t4g.nano}"
PROFILE="phlaude-rds-shell"
ROLE="phlaude-rds-shell"
LOCAL_PORT="${LOCAL_PORT:-13306}"
# The jumphost terminates itself after this many minutes, whatever happens to the
# local script, so a crash or KEEP=1 cannot strand an instance.
TTL_MINUTES="${TTL_MINUTES:-180}"

log() { printf '>> %s\n' "$*" >&2; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
command -v aws >/dev/null || die "aws CLI not found"

# --- resolve db + creds ------------------------------------------------------
log "resolving ${DB_IDENTIFIER}"
read -r ENDPOINT PORT SECRET_ARN DB_NAME < <(
  aws rds describe-db-instances --db-instance-identifier "$DB_IDENTIFIER" --region "$REGION" \
    --query 'DBInstances[0].[Endpoint.Address,Endpoint.Port,MasterUserSecret.SecretArn,DBName]' --output text)
[ "${ENDPOINT:-None}" != "None" ] || die "no endpoint; is the instance applied?"
[ "$SECRET_ARN" != "None" ] || die "no managed master secret"
DB_NAME="${DB_NAME:-None}"; [ "$DB_NAME" != "None" ] || DB_NAME="phlaude"
log "reading credentials"
SECRET_JSON="$(aws secretsmanager get-secret-value --secret-id "$SECRET_ARN" --region "$REGION" --query SecretString --output text)"
DB_USER="$(printf '%s' "$SECRET_JSON" | python3 -c 'import sys,json;print(json.load(sys.stdin)["username"])')"
DB_PASS="$(printf '%s' "$SECRET_JSON" | python3 -c 'import sys,json;print(json.load(sys.stdin)["password"])')"

# --- VPC topology: the jumphost must sit in the db's VPC with a public subnet -
VPC="$(aws rds describe-db-instances --db-instance-identifier "$DB_IDENTIFIER" --region "$REGION" \
  --query 'DBInstances[0].DBSubnetGroup.VpcId' --output text)"
SERVICE_SG="$(aws ecs describe-services --cluster "$PROJECT" --services "$PROJECT" --region "$REGION" \
  --query 'services[0].networkConfiguration.awsvpcConfiguration.securityGroups[0]' --output text 2>/dev/null || true)"
[ "${SERVICE_SG:-None}" != "None" ] || die "could not find the ${PROJECT} service SG in ${REGION}"
SUBNET="$(aws ec2 describe-subnets --region "$REGION" \
  --filters "Name=vpc-id,Values=$VPC" "Name=map-public-ip-on-launch,Values=true" \
  --query 'Subnets[0].SubnetId' --output text)"
[ "${SUBNET:-None}" != "None" ] || die "no public subnet in $VPC"
log "vpc=$VPC subnet=$SUBNET sg=$SERVICE_SG"

# --- ensure IAM role + instance profile for SSM (idempotent) ------------------
if ! aws iam get-role --role-name "$ROLE" >/dev/null 2>&1; then
  log "creating IAM role $ROLE"
  aws iam create-role --role-name "$ROLE" \
    --assume-role-policy-document '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"ec2.amazonaws.com"},"Action":"sts:AssumeRole"}]}' >/dev/null
fi
aws iam attach-role-policy --role-name "$ROLE" \
  --policy-arn arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore >/dev/null 2>&1 || true
if ! aws iam get-instance-profile --instance-profile-name "$PROFILE" >/dev/null 2>&1; then
  log "creating instance profile $PROFILE"
  aws iam create-instance-profile --instance-profile-name "$PROFILE" >/dev/null
  aws iam add-role-to-instance-profile --instance-profile-name "$PROFILE" --role-name "$ROLE" >/dev/null
  sleep 5
fi

ARCH="$(aws ec2 describe-instance-types --region "$REGION" \
  --instance-types "$INSTANCE_TYPE" --query 'InstanceTypes[0].ProcessorInfo.SupportedArchitectures[0]' --output text)"
case "$ARCH" in
  arm64) AMI_NAME="al2023-ami-kernel-default-arm64" ;;
  *)     AMI_NAME="al2023-ami-kernel-default-x86_64" ;;
esac
AMI="$(aws ssm get-parameter --name "/aws/service/ami-amazon-linux-latest/$AMI_NAME" \
  --region "$REGION" --query 'Parameter.Value' --output text)"
log "instance type $INSTANCE_TYPE is $ARCH; using $AMI_NAME"

# --- launch jumphost ---------------------------------------------------------
# The instance shuts itself down after TTL_MINUTES, and shutdown means terminate,
# so the TTL is enforced by EC2 even if this script never runs its trap again.
USER_DATA="#!/bin/bash
shutdown -h +${TTL_MINUTES}"
log "launching $INSTANCE_TYPE jumphost (self-terminates after ${TTL_MINUTES}m)"
INSTANCE_ID=""
for attempt in $(seq 1 12); do
  INSTANCE_ID="$(aws ec2 run-instances --region "$REGION" \
    --image-id "$AMI" --instance-type "$INSTANCE_TYPE" \
    --iam-instance-profile "Name=$PROFILE" \
    --network-interfaces "AssociatePublicIpAddress=true,DeviceIndex=0,SubnetId=$SUBNET,Groups=$SERVICE_SG" \
    --instance-initiated-shutdown-behavior terminate \
    --user-data "$USER_DATA" \
    --metadata-options "HttpTokens=required" \
    --tag-specifications "ResourceType=instance,Tags=[{Key=Name,Value=phlaude-rds-shell},{Key=temporary,Value=true}]" \
    --query 'Instances[0].InstanceId' --output text 2>&1 || true)"
  [ -n "$INSTANCE_ID" ] && [ "$INSTANCE_ID" != "None" ] && break
  case "$INSTANCE_ID" in
    *"iamInstanceProfile"*|*"not authorized"*|*"must be assumed"*|*"propagat"*)
      log "IAM profile still propagating, retry $attempt"
      INSTANCE_ID="" ;;
    *)
      die "run-instances failed: $INSTANCE_ID" ;;
  esac
  sleep 10
done
[ -n "$INSTANCE_ID" ] && [ "$INSTANCE_ID" != "None" ] || die "could not launch jumphost"
log "instance=$INSTANCE_ID"

cleanup() {
  if [ "${KEEP:-0}" = "1" ]; then log "KEEP=1, leaving $INSTANCE_ID running"; return; fi
  log "terminating $INSTANCE_ID"
  aws ec2 terminate-instances --region "$REGION" --instance-ids "$INSTANCE_ID" >/dev/null 2>&1 || true
}
trap cleanup EXIT

log "waiting for instance"
aws ec2 wait instance-running --region "$REGION" --instance-ids "$INSTANCE_ID"
log "waiting for SSM registration (can take ~1-2 min)"
for _ in $(seq 1 60); do
  PING="$(aws ssm describe-instance-information --region "$REGION" \
    --filters "Key=InstanceIds,Values=$INSTANCE_ID" \
    --query 'InstanceInformationList[0].PingStatus' --output text 2>/dev/null || true)"
  [ "$PING" = "Online" ] && break
  sleep 5
done
[ "$PING" = "Online" ] || die "instance never registered with SSM"

command -v session-manager-plugin >/dev/null || die "session-manager-plugin missing (install aws-session-manager-plugin)"

# --- port forward + prompt ---------------------------------------------------
log "opening tunnel 127.0.0.1:$LOCAL_PORT -> $ENDPOINT:$PORT"
aws ssm start-session --region "$REGION" --target "$INSTANCE_ID" \
  --document-name AWS-StartPortForwardingSessionToRemoteHost \
  --parameters "{\"host\":[\"$ENDPOINT\"],\"portNumber\":[\"$PORT\"],\"localPortNumber\":[\"$LOCAL_PORT\"]}" \
  >/dev/null 2>&1 &
TUNNEL_PID=$!
for _ in $(seq 1 40); do (exec 3<>"/dev/tcp/127.0.0.1/$LOCAL_PORT") 2>/dev/null && break; sleep 0.5; done
(exec 3<>"/dev/tcp/127.0.0.1/$LOCAL_PORT") 2>/dev/null || die "tunnel failed to open"
# `mysql` is a deprecated alias for `mariadb` on Debian/Ubuntu; use the real name.
CLIENT="$(command -v mariadb || command -v mysql)" || die "no mysql/mariadb client"
log "connected - dropping into mysql"
"$CLIENT" -h 127.0.0.1 -P "$LOCAL_PORT" -u "$DB_USER" -p"$DB_PASS" "$DB_NAME"
kill "$TUNNEL_PID" 2>/dev/null || true
