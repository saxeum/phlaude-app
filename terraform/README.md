# Terraform — ECR + ECS (Fargate)

Provisions the AWS-side infrastructure for `phlaude-app`:

- **ECR** repository (with scan-on-push and a 10-image retention policy)
- **VPC** with 2 public subnets, IGW, routing
- **ALB** + target group, health-checked on `/actuator/health/readiness`
- **ECS cluster + Fargate service** (2 tasks), CloudWatch logs, IAM execution role

State is local by default. For a team, configure a **remote backend**
(S3 + DynamoDB lock) before real use.

## Usage

```sh
cd terraform

# 1. create the infra (ECR first, so you can push)
terraform init
terraform apply

# 2. build and push an image (uses the repo URL from the output)
REPO=$(terraform output -raw ecr_repository_url)
aws ecr get-login-password --region us-east-1 | \
  docker login --username AWS --password-stdin "${REPO%%/*}"
docker build -t "$REPO:latest" ..
docker push "$REPO:latest"

# 3. roll the service to pick up the new image
./deploy.sh latest
```

## Key variables

| Variable | Default | Notes |
| --- | --- | --- |
| `region` | `us-east-1` | |
| `project` | `phlaude-app` | name prefix |
| `image_tag` | `latest` | set by CI to the git SHA |
| `task_cpu` | `512` | 0.5 vCPU |
| `task_memory` | `1024` | JVM heap = `MaxRAMPercentage` (75%) of this |
| `desired_count` | `2` | >1 requires externalized state (see below) |

## Loading the app over HTTP

The ALB serves plain HTTP on port 80 — fine for a toy. For anything real, add an
ACM certificate and an HTTPS (443) listener.

## Important: this is not stateless yet

`desired_count = 2` runs two tasks behind the ALB with **no session affinity**.
The app's `CustomerService` keeps data in memory, so with two tasks a POST may
hit one task and a following GET another — data will look inconsistent.

This is fine for a deployment smoke test with `desired_count = 1`. Before using
more than one task, move state to **RDS** (or DynamoDB).

## Teardown

```sh
terraform destroy
```
