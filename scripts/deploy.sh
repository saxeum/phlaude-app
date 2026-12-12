#!/usr/bin/env bash
# Build and push the image for one commit to ECR.
#
# Local/operator convenience only: it is reached through `make deploy`, not from
# CI. The pipeline runs its docker and aws commands directly (see
# .github/workflows/ci.yml) so the deploy is visible in the job log rather than
# hidden behind this script.
#
# Rolling the service is not this script's job: `terraform apply` registers a task
# definition revision naming this tag, and ECS deploys it. The repository is
# immutable, so the tag must be a git SHA. Passing the same tag twice is a no-op:
# the commit's image is already there.
#
# Usage: scripts/deploy.sh <tag>   (usually via: make deploy)
set -euo pipefail

TAG="${1:?usage: deploy.sh <tag>}"
ROOT="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"

REPO="$(terraform -chdir="${ROOT}/terraform" output -raw ecr_repository_url)"
REGION="$(terraform -chdir="${ROOT}/terraform" output -raw region)"
REGISTRY="${REPO%%/*}"

# The tag is a commit SHA and the repository is immutable. A retry after a
# partial apply finds the image already built; pushing it again is an error,
# so treat it as done.
if aws ecr describe-images --region "$REGION" --repository-name "${REPO##*/}" \
    --image-ids imageTag="$TAG" >/dev/null 2>&1; then
  echo ">> ${REPO}:${TAG} already exists; skipping build and push"
  exit 0
fi

echo ">> logging in to ECR (${REGISTRY})"
aws ecr get-login-password --region "$REGION" \
  | docker login --username AWS --password-stdin "$REGISTRY"

# The image extracts the layers of a jar and compiles nothing (see the
# Dockerfile), so build the jar first. In CI the `test` job builds it and passes
# it as an artifact; on a laptop this is that build.
echo ">> building the jar"
(cd "$ROOT" && ./mvnw -B -q -DskipTests package)

echo ">> building ${REPO}:${TAG}"
docker build --build-arg GIT_COMMIT="${TAG}" -t "${REPO}:${TAG}" "$ROOT"

echo ">> pushing"
docker push "${REPO}:${TAG}"
