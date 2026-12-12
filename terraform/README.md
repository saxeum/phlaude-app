# Terraform — ECR + ECS (Fargate) + CloudFront edge

Provisions the AWS-side infrastructure for `phlaude-app`:

- **ECR** repository (with scan-on-push and a 10-image retention policy)
- **VPC** with 2 public subnets (tasks, egress via the IGW), 2 private subnets
  (ALB only), IGW, routing
- **ALB**, internal, TLS on 443, reachable only from inside the VPC through a
  **CloudFront VPC origin**
- **ECS cluster + Fargate service** (2 tasks), CloudWatch logs, IAM execution role
- **RDS MySQL** (`db.t4g.micro`, single-AZ, private subnets) shared by the tasks,
  with the master password in **Secrets Manager**
- **ACM** certificates and a **CloudFront** distribution serving
  `https://api.<domain>`, with the API's DNS records managed in **Cloudflare**

State is **remote**: an S3 backend with native `use_lockfile` locking (no
DynamoDB table). The bucket is created once by the `terraform/bootstrap/` module
(versioned, encrypted, public access blocked); `terraform init -migrate-state`
pushed the live state into it.

## The TLS chain

```
client --TLS1.2+--> CloudFront --TLS1.2--> ALB (private) --HTTP--> task
```

The last hop is plaintext inside the VPC; the app terminates no TLS. CloudFront
refuses plain HTTP from viewers (`https-only`) and sends HSTS. It presents a
certificate from **us-east-1** (the only region CloudFront accepts them from),
while the ALB presents a second certificate for the same name from `var.region`
— hence two `aws_acm_certificate` resources, both DNS-validated with CNAMEs
Terraform writes into the Cloudflare zone.

The ALB has no public DNS name: it sits in private subnets, and CloudFront
reaches it through the VPC origin. Nothing on the internet can bypass
CloudFront, so there is no prefix list, no origin secret header, and no
`X-Origin-Verify` rule to maintain.

## DNS stays at Cloudflare

Cloudflare Registrar does not permit nameserver changes, so the zone cannot move
to Route 53 while the domain stays registered there. Terraform therefore owns two
records in the Cloudflare zone — the `api` CNAME to the distribution, and the
ACM validation CNAME that both certificates share (ACM derives it from the
domain, not from the request, so a second one is a duplicate name) — which is
why it needs a DNS token.

Create a scoped API token (My Profile → API Tokens → Create Token) with
**Zone → Zone → Read** and **Zone → DNS → Edit** on `phlaude.com`, nothing else,
then export it as `CLOUDFLARE_API_TOKEN`. Do not put it in a `.tf` file or in a
`-var`; the provider reads the environment.

Both records must stay **grey / DNS only**. Proxying the API record would make
Cloudflare terminate TLS and forward its own addresses to CloudFront, and a
proxied validation record stops ACM renewing the certificates.

## Usage

```sh
cd terraform
terraform init

export CLOUDFLARE_API_TOKEN=...   # Zone:Read + DNS:Edit on the zone
# Build and push this commit's image, then apply that exact tag. The tag is the
# commit, not `latest`: the repository is immutable, so a task definition
# revision always names the build it runs.
./deploy.sh "$(git rev-parse HEAD)"
terraform apply -var image_tag="$(git rev-parse HEAD)"

# After the first deploy, a merge to master does both: CI builds the SHA image
# and applies with that tag.
```

`terraform output -raw api_url` is the endpoint. The zone keeps answering with
whatever else Cloudflare holds — this stack adds only those two records.

## Key variables

| Variable | Default | Notes |
| --- | --- | --- |
| `region` | `ap-southeast-2` | everything except the viewer certificate |
| `domain` | `phlaude.com` | the API is served from `api.<domain>` |
| `project` | `phlaude-app` | name prefix |
| `image_tag` | — (required) | the git SHA to deploy; CI sets it per merge |
| `task_cpu` | `512` | 0.5 vCPU |
| `task_memory` | `1024` | JVM heap = `MaxRAMPercentage` (75%) of this |
| `desired_count` | `2` | >1 requires externalized state (see below) |
| `allowed_emails` | `datafabricz@gmail.com` | who may sign in (#51); `*` admits anyone, empty nobody |
| `legacy_tenant_owner_email` | `""` | verified address that claims the Legacy tenant (id=1) at first sign-in; set only for a fresh environment's first sign-in, then clear |

## Things that are deliberately not done

- **The tasks are still in the public subnets** with `assign_public_ip = true`,
  so they can pull images and ship logs without a NAT gateway. Their security
  group admits only the ALB's, so they are not reachable, but they hold public
  addresses. Closing that means moving them to the private subnets and paying
  for NAT (~$32/month) or ECR/S3/CloudWatch Logs endpoints.
- **No CloudFront-side WAF, rate limiting or bot rules.** The distribution is a
  TLS terminator, nothing more: caching is disabled (`Managed-CachingDisabled`)
  and the whole request goes to the origin (`Managed-AllViewer`), so the API
  behaves exactly as it does behind the ALB alone.
- **The VPC origin's security groups are not settable from Terraform** —
  provider 6.75 has no such argument. The ALB instead admits CloudFront's
  origin-facing managed prefix list on 443 (see `main.tf`).

## First apply: what to watch

CloudFront verifies the ALB's certificate against the origin's domain name,
which is set to `api.<domain>` so that it matches. If the distribution reports a
TLS handshake failure to the origin, that assumption is why: either add the ALB
name to the certificate or fall back to `origin_protocol_policy = "http-only"`
on the VPC origin (still private to the VPC, no public hop).

## State is shared

`desired_count = 2` runs two tasks behind the ALB with **no session affinity**.
The app's `CustomerService` is backed by **MySQL on RDS**, so every task reads
and writes the same rows — a POST that lands on one task is visible to a GET on
the other. The database lives in the private subnets and is reachable only from
the service security group; the master password is generated and rotated by
**Secrets Manager** and never written into tfstate or the task definition.

## Teardown

```sh
terraform destroy
```

The validation CNAME and the `api` record are deleted with everything else; the
Cloudflare zone itself is untouched.

