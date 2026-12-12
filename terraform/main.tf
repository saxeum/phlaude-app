data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  azs = slice(data.aws_availability_zones.available.names, 0, 2)

  # Shared by the RDS instance (rds.tf) and the task definition below.
  db_name     = "phlaude"
  db_username = "phlaude"
}

# ---------------------------------------------------------------- ECR
# Immutable, because the deploy is a git SHA: a tag means one image forever,
# so a task definition revision always says which build it ran. The lifecycle
# policy below keeps the ten most recent.
resource "aws_ecr_repository" "app" {
  name                 = var.project
  image_tag_mutability = "IMMUTABLE"

  image_scanning_configuration {
    scan_on_push = true
  }

  force_delete = true # so `terraform destroy` works even with images present
}

resource "aws_ecr_lifecycle_policy" "app" {
  repository = aws_ecr_repository.app.name

  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep last 10 images"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = 10
      }
      action = { type = "expire" }
    }]
  })
}

# ---------------------------------------------------------------- Networking
resource "aws_vpc" "main" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = { Name = var.project }
}

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = var.project }
}

resource "aws_subnet" "public" {
  count             = length(local.azs)
  vpc_id            = aws_vpc.main.id
  cidr_block        = cidrsubnet(aws_vpc.main.cidr_block, 8, count.index)
  availability_zone = local.azs[count.index]

  map_public_ip_on_launch = true

  tags = { Name = "${var.project}-public-${count.index}" }
}

# No route to the internet gateway and no route table association: these use the
# VPC's main route table, which only has the local route. The ALB is unreachable
# from outside the VPC, so CloudFront reaches it through a VPC origin.
resource "aws_subnet" "private" {
  count             = length(local.azs)
  vpc_id            = aws_vpc.main.id
  cidr_block        = cidrsubnet(aws_vpc.main.cidr_block, 8, count.index + 2)
  availability_zone = local.azs[count.index]

  tags = { Name = "${var.project}-private-${count.index}" }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }

  tags = { Name = var.project }
}

resource "aws_route_table_association" "public" {
  count          = length(aws_subnet.public)
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

# ---------------------------------------------------------------- Security groups
# CloudFront's VPC-origin traffic does not source from the VPC CIDR, so the ALB
# must admit AWS's origin-facing prefix list (the documented way to allow a VPC
# origin). Restricting to the VPC CIDR silently drops CloudFront: the connection
# never reaches the ALB and the viewer gets a 504.
data "aws_ec2_managed_prefix_list" "cloudfront_origin" {
  name = "com.amazonaws.global.cloudfront.origin-facing"
}

resource "aws_security_group" "alb" {
  name        = "${var.project}-alb"
  description = "ALB ingress"
  vpc_id      = aws_vpc.main.id

  ingress {
    description     = "HTTPS from CloudFront"
    from_port       = 443
    to_port         = 443
    protocol        = "tcp"
    prefix_list_ids = [data.aws_ec2_managed_prefix_list.cloudfront_origin.id]
  }

  egress {
    description = "Requests and health checks to the tasks"
    from_port   = var.container_port
    to_port     = var.container_port
    protocol    = "tcp"
    cidr_blocks = [aws_vpc.main.cidr_block]
  }
}

resource "aws_security_group" "service" {
  name        = "${var.project}-service"
  description = "Tasks accept traffic only from the ALB"
  vpc_id      = aws_vpc.main.id

  ingress {
    description     = "App port from ALB"
    from_port       = var.container_port
    to_port         = var.container_port
    protocol        = "tcp"
    security_groups = [aws_security_group.alb.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# ---------------------------------------------------------------- Load balancer
resource "aws_lb" "main" {
  name               = "${var.project}-alb"
  internal           = true
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb.id]
  subnets            = aws_subnet.private[*].id
}

resource "aws_lb_target_group" "app" {
  name        = "${var.project}-tg"
  port        = var.container_port
  protocol    = "HTTP"
  vpc_id      = aws_vpc.main.id
  target_type = "ip"

  health_check {
    path                = "/actuator/health/readiness"
    matcher             = "200"
    interval            = 30
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }

  # ECS needs a little grace period on first boot (cold JVM)
  deregistration_delay = 30
}

resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.main.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = aws_acm_certificate_validation.origin_site.certificate_arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app.arn
  }
}

# ---------------------------------------------------------------- ECS
resource "aws_ecs_cluster" "main" {
  name = var.project

  setting {
    name  = "containerInsights"
    value = "enabled"
  }
}

resource "aws_cloudwatch_log_group" "app" {
  name              = "/ecs/${var.project}"
  retention_in_days = var.log_retention_days
}

resource "aws_iam_role" "execution" {
  name = "${var.project}-execution"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ecs-tasks.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "execution" {
  role       = aws_iam_role.execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

# The Google OAuth client secret for sign-in (BFF). Mirrors the zuchat
# ~/.config/zuchat/bootstrap-aws-secrets.sh pattern: the value lives outside the
# repo, in Secrets Manager. Terraform creates the secret with a placeholder and
# ignores later value changes, so a `terraform apply` never clobbers the real
# secret put there out of band.
resource "aws_secretsmanager_secret" "google_oauth" {
  name        = "${var.project}/google-oauth-client-secret"
  description = "Google OAuth client secret for the BFF sign-in flow."
}

resource "aws_secretsmanager_secret_version" "google_oauth_placeholder" {
  secret_id     = aws_secretsmanager_secret.google_oauth.id
  secret_string = "REPLACE_VIA_BOOTSTRAP"

  lifecycle {
    ignore_changes = [secret_string]
  }
}

# The task definition pulls the DB password and the Google client secret from
# Secrets Manager at launch, so the execution role needs to read exactly those.
resource "aws_iam_role_policy" "execution_secrets" {
  name = "${var.project}-execution-secrets"
  role = aws_iam_role.execution.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = "secretsmanager:GetSecretValue"
      Resource = [
        aws_db_instance.main.master_user_secret[0].secret_arn,
        aws_secretsmanager_secret.google_oauth.arn,
      ]
    }]
  })
}

resource "aws_ecs_task_definition" "app" {
  family                   = var.project
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.task_cpu
  memory                   = var.task_memory
  execution_role_arn       = aws_iam_role.execution.arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "X86_64"
  }

  container_definitions = jsonencode([{
    name      = var.project
    image     = "${aws_ecr_repository.app.repository_url}:${var.image_tag}"
    essential = true

    portMappings = [{
      containerPort = var.container_port
      protocol      = "tcp"
    }]

    # heap is sized from the task memory limit, not the host
    environment = [
      { name = "SERVER_PORT", value = tostring(var.container_port) },
      { name = "JAVA_OPTS", value = "-XX:MaxRAMPercentage=75.0 -XX:+ExitOnOutOfMemoryError -XX:+UseContainerSupport" },
      # Non-secret connection details. The host is the RDS endpoint, reachable
      # over the VPC's local route from the tasks.
      { name = "DB_URL", value = "jdbc:mysql://${aws_db_instance.main.address}:3306/${local.db_name}" },
      { name = "DB_USERNAME", value = local.db_username },
      # Google sign-in (BFF): the client id is public, the secret is not.
      { name = "GOOGLE_CLIENT_ID", value = var.google_client_id },
      { name = "ALLOWED_EMAILS", value = var.allowed_emails },
      # Bootstrap path for a fresh environment: claims the pre-existing rows in
      # the Legacy tenant at first sign-in. Not secret; see
      # docs/multi-tenancy-plan.md. Empty in the deployed environment, whose
      # Legacy tenant already has an owner (#74).
      { name = "LEGACY_TENANT_OWNER_EMAIL", value = var.legacy_tenant_owner_email },
      # The commit this task runs, surfaced at /actuator/info. Matches the image
      # tag by construction (CI passes the git SHA to both), so a running task
      # can be told apart from a stale one.
      { name = "GIT_COMMIT", value = var.image_tag },
    ]

    # The password is injected from Secrets Manager (never in tfstate). The
    # managed secret is JSON; ":password::" selects its password field.
    secrets = [
      { name = "DB_PASSWORD", valueFrom = "${aws_db_instance.main.master_user_secret[0].secret_arn}:password::" },
      { name = "GOOGLE_CLIENT_SECRET", valueFrom = aws_secretsmanager_secret.google_oauth.arn },
    ]

    # ECS-level health check (in addition to the ALB check)
    healthCheck = {
      command     = ["CMD-SHELL", "curl -fsS http://localhost:${var.container_port}/actuator/health/liveness || exit 1"]
      interval    = 30
      timeout     = 5
      retries     = 3
      startPeriod = 60
    }

    logConfiguration = {
      logDriver = "awslogs"
      options = {
        "awslogs-group"         = aws_cloudwatch_log_group.app.name
        "awslogs-region"        = var.region
        "awslogs-stream-prefix" = "ecs"
      }
    }
  }])
}

resource "aws_ecs_service" "app" {
  name            = var.project
  cluster         = aws_ecs_cluster.main.id
  task_definition = aws_ecs_task_definition.app.arn
  desired_count   = var.desired_count
  launch_type     = "FARGATE"

  # roll out new tasks before killing old ones; no downtime
  deployment_minimum_healthy_percent = 100
  deployment_maximum_percent         = 200

  network_configuration {
    subnets          = aws_subnet.public[*].id
    security_groups  = [aws_security_group.service.id]
    assign_public_ip = true
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.app.arn
    container_name   = var.project
    container_port   = var.container_port
  }

  # let the ALB target group settle before waiting for stability
  depends_on = [aws_lb_listener.https]
}
