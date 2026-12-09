#!/usr/bin/env bash
# Build, push, and roll the ECS service to a new image tag.
# Usage: ./deploy.sh [tag]   (default: latest)
set -euo pipefail

TAG="${1:-latest}"
cd "$(dirname "$(readlink -f "$0")")"

REGION="$(terraform output -raw region 2>/dev/null || true)"
REPO="$(terraform output -raw ecr_repository_url)"
CLUSTER="$(terraform output -raw ecs_cluster_name)"
SERVICE="$(terraform output -raw ecs_service_name)"
REGISTRY="${REPO%%/*}"
REGION="${REGION:-us-east-1}"

echo ">> logging in to ECR (${REGISTRY})"
aws ecr get-login-password --region "$REGION" \
  | docker login --username AWS --password-stdin "$REGISTRY"

echo ">> building image ${REPO}:${TAG}"
docker build -t "${REPO}:${TAG}" ..

echo ">> pushing"
docker push "${REPO}:${TAG}"

echo ">> forcing new deployment of ${SERVICE} in ${CLUSTER}"
aws ecs update-service \
  --cluster "$CLUSTER" \
  --service "$SERVICE" \
  --force-new-deployment \
  --region "$REGION" \
  >/dev/null

echo ">> done. tail logs with:"
echo "   aws logs tail /ecs/phlaude-app --follow --region $REGION"
