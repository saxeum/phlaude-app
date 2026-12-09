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

## API Gateway edge

An API Gateway (REST, `HTTP_PROXY`) sits in front of the ALB, mirroring the
cfml/op-platform "connect" API:

- **Dual-token gate** — `apitoken` + `wstoken` request headers are required at the
  edge (toggle with `require_api_tokens`). Missing headers return a JSON envelope
  `{"message": "Missing required request parameters: [...]"}` (400).
- **One method per verb** (`api_methods`, default GET/POST/PUT/DELETE) — with
  `HTTP_PROXY` the integration verb is what is *sent upstream*, so an `ANY`
  method cannot preserve the client's verb.
- The greedy `{proxy+}` resource forwards every path to the ALB.

Query the invoke URL with:

```sh
URL=$(terraform output -raw api_invoke_url)
curl -H 'apitoken: T' -H 'wstoken: W' "$URL/customers"
```

Note: the ALB is still internet-facing, so the API Gateway guards only the *edge*
path — lock the ALB down (private subnets + VPC Link) if the edge must be the
only way in.

### Testing the edge

`./test-api-gateway.sh` smoke-tests the deployed edge (gate, verb pass-through,
envelope, health). It reads `terraform output -raw api_invoke_url` unless
`API_URL` is set; override the tokens with `APITOKEN`/`WSTOKEN`.

```sh
./test-api-gateway.sh
```

It asserts 4xx on missing tokens, 200 on authenticated GET/health, and 201 on
POST. It deliberately does **not** assert CRUD round-trips, which are flaky
while `desired_count = 2` and the store is in-memory.

After changing the API Gateway config, the stage must point at a fresh
deployment; the `triggers` on `aws_api_gateway_deployment.app` handle this. If a
change seems not to take effect on the live stage, re-run `terraform apply`.

## Teardown

```sh
terraform destroy
```
