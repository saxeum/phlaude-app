# CI apply identity.
#
# A push to master builds the image and applies this stack; this is the role
# GitHub Actions assumes to do it, via OIDC, so no access key has to live in the
# repository or on a laptop.

# The provider is account-wide and already exists in this account (another
# project created it), so it is referenced, never created: a second resource for
# the same URL is an IAM error.
data "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"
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

# The pipeline applies, so it needs every write the stack makes: VPC, ALB, ECS,
# RDS, CloudFront, ACM, the state object — and the Cloudflare DNS records, which
# go through the token the workflow passes, not through AWS.
#
# PowerUserAccess is all of that except `iam:*`. Editing the roles this stack
# owns therefore stays a human apply; a change that needs it fails the job
# rather than widening itself.
resource "aws_iam_role_policy_attachment" "deploy_apply" {
  role       = aws_iam_role.deploy.name
  policy_arn = "arn:aws:iam::aws:policy/PowerUserAccess"
}

# ...but PowerUserAccess also denies the `iam:Get*` reads a refresh makes on
# those roles and on the managed policies attached to them, so the read-only
# managed policy stays attached for the IAM corner PUA leaves out.
resource "aws_iam_role_policy_attachment" "deploy_iam_reads" {
  role       = aws_iam_role.deploy.name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

# Registering a task definition hands the execution role to ECS, which needs
# PassRole — the one write PUA denies and the apply cannot do without.
data "aws_iam_policy_document" "deploy" {
  statement {
    sid       = "PassTheExecutionRole"
    effect    = "Allow"
    actions   = ["iam:PassRole"]
    resources = [aws_iam_role.execution.arn]
  }
}

resource "aws_iam_role_policy" "deploy" {
  name   = "${var.project}-deploy"
  role   = aws_iam_role.deploy.id
  policy = data.aws_iam_policy_document.deploy.json
}
