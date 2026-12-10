#!/usr/bin/env bash
# Build and push the image for one commit.
#
# Rolling the service is not this script's job: `terraform apply` in ci.yml
# registers a task definition revision naming this tag, and ECS deploys it. The
# repository is immutable, so the tag must be a git SHA — passing the same tag
# twice is an error, not an overwrite.
#
# Usage: ./deploy.sh <tag>   (CI passes the git SHA)
set -euo pipefail

TAG="${1:?usage: deploy.sh <tag>}"
cd "$(dirname "$(readlink -f "$0")")"

REPO="$(terraform output -raw ecr_repository_url)"
REGION="$(terraform output -raw region)"
REGISTRY="${REPO%%/*}"

echo ">> logging in to ECR (${REGISTRY})"
aws ecr get-login-password --region "$REGION" \
  | docker login --username AWS --password-stdin "$REGISTRY"

echo ">> building ${REPO}:${TAG}"
docker build -t "${REPO}:${TAG}" ..

echo ">> pushing"
docker push "${REPO}:${TAG}"
