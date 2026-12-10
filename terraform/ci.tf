# CI deploy identity.
#
# A push to master rolls the service; this is the role GitHub Actions assumes to
# do it, via OIDC, so no access key has to live in the repository or on a
# laptop. deploy.sh is the same script a human runs — it just gets its
# credentials from the workflow instead of ~/.aws.

data "aws_caller_identity" "current" {}

# The provider is account-wide and already exists in this account (another
# project created it), so it is referenced, never created: a second resource for
# the same URL is an IAM error.
data "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"
}

locals {
  state_bucket = "${var.project}-tfstate-${data.aws_caller_identity.current.account_id}"
}

resource "aws_iam_role" "deploy" {
  name = "${var.project}-deploy"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Federated = data.aws_iam_openid_connect_provider.github.arn }
      Action    = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
          # Only this repository, only master. Note there is no pull_request
          # subject here: a PR gets the test job and nothing else.
          #
          # The owner and repository IDs are part of the subject GitHub issues
          # for this repository (created 2026-12-09): the old
          # "repo:owner/name:ref:..." form never matches such a token, and
          # sts:AssumeRoleWithWebIdentity fails with AccessDenied. The IDs are
          # in the token, so quoting them here means a rename cannot widen the
          # trust; a transfer would, and needs this value updated.
          "token.actions.githubusercontent.com:sub" = "repo:saxeum@343752441/phlaude-app@1490492271:ref:refs/heads/master"
        }
      }
    }]
  })

  tags = { Name = "${var.project}-deploy" }
}

# Push access to the app's repository and pull from it. The managed policy
# carries no delete or repository-administration permissions.
resource "aws_iam_role_policy_attachment" "deploy_ecr" {
  role       = aws_iam_role.deploy.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryPowerUser"
}

# `terraform plan` refreshes every resource the state holds, which means reading
# VPC, ALB, ECS, RDS, ACM, CloudFront, Secrets Manager, IAM and the prefix-list
# data source. The read-only managed policy covers all of that and grants no
# writes, so the role can still only change one thing: the service's revision.
resource "aws_iam_role_policy_attachment" "deploy_plan_readonly" {
  role       = aws_iam_role.deploy.name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

data "aws_iam_policy_document" "deploy" {
  # deploy.sh reads the repo, cluster, service and region names from the stack
  # outputs, so the workflow init-reads state instead of duplicating them in
  # ci.yml. Read only: the deploy plans but never applies.
  statement {
    sid       = "ReadState"
    effect    = "Allow"
    actions   = ["s3:GetObject", "s3:ListBucket", "s3:GetBucketLocation"]
    resources = ["arn:aws:s3:::${local.state_bucket}", "arn:aws:s3:::${local.state_bucket}/phlaude-app/*"]
  }

  # `terraform output` still takes the state lock, and S3 native locking is a
  # lock object on the same key. Write access to that one object only.
  statement {
    sid       = "LockState"
    effect    = "Allow"
    actions   = ["s3:PutObject", "s3:DeleteObject"]
    resources = ["arn:aws:s3:::${local.state_bucket}/phlaude-app/terraform.tfstate.tflock"]
  }

  statement {
    sid       = "RollTheService"
    effect    = "Allow"
    actions   = ["ecs:UpdateService", "ecs:DescribeServices"]
    resources = [aws_ecs_service.app.id]
  }
}

resource "aws_iam_role_policy" "deploy" {
  name   = "${var.project}-deploy"
  role   = aws_iam_role.deploy.id
  policy = data.aws_iam_policy_document.deploy.json
}
