# DORA instrumentation (epic #21).
#
# The four delivery metrics, made observable from resources that already run:
#
#   Deployment Frequency  <- CI deploy events (phlaude-app/dora "Deployments" metric)
#   Lead Time for Changes <- deploy event's lead_time_seconds (commit time -> deploy)
#   Change Failure Rate   <- ALB target 5xx -> SNS (aws_cloudwatch_metric_alarm.alb_5xx)
#   Time to Restore       <- the OK transition of that same alarm (ok_actions)
#
# Deployment Frequency and Lead Time come from what CI emits, not from here: the
# deploy job writes a dated event (SHA, actor, lead-time anchor) to
# aws_cloudwatch_log_group.events and a Deployments datapoint to the
# phlaude-app/dora namespace — the ECS EventBridge rule knows the deployment id,
# not the commit or the actor (#22). The numbers are reviewed from
# aws_cloudwatch_dashboard.dora.

# ---------------------------------------------------------------- Incidents
# One topic is the incident channel: a breach pages here, and the recovery
# transition of the same alarm publishes here too, which is what dates the
# restore. Addresses are supplied via alarm_subscriber_emails; the confirmation
# click stays a human step (see the subscription below).
resource "aws_sns_topic" "alarms" {
  name = "${var.project}-alarms"
}

# A breach (and its recovery) only pages someone if a subscriber exists. Terraform
# owns the subscription; the human owns the click. AWS sends a confirmation link
# and the subscription sits "pending confirmation" until it is followed, which no
# tool can do on someone's behalf — so this wires the channel, and the listener is
# still a person. The list defaults to the project's own address; the same
# endpoint is set for every address given.
resource "aws_sns_topic_subscription" "alarms_email" {
  for_each = toset(var.alarm_subscriber_emails)

  topic_arn = aws_sns_topic.alarms.arn
  protocol  = "email"
  endpoint  = each.value
}

# Change Failure Rate input, and (via ok_actions) the Time to Restore marker.
#
# A bad deploy shows up as 5xx at the ALB. One 5xx datapoint in a 5-minute window
# is far too twitchy for a toy that serves real traffic from two tasks, so the
# alarm trips on a small but non-trivial count over two periods: a single
# flapping task does not page, a genuinely broken rollout does.
resource "aws_cloudwatch_metric_alarm" "alb_5xx" {
  alarm_name          = "${var.project}-alb-5xx"
  alarm_description   = "Target 5xx at the ALB: the Change Failure Rate signal (epic #21)."
  namespace           = "AWS/ApplicationELB"
  metric_name         = "HTTPCode_Target_5XX_Count"
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 2
  threshold           = 5
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"

  dimensions = {
    LoadBalancer = aws_lb.main.arn_suffix
    TargetGroup  = aws_lb_target_group.app.arn_suffix
  }

  alarm_actions = [aws_sns_topic.alarms.arn]
  # The transition back to OK is the end of the MTTR clock: it is a dated,
  # observable "service restored" event on the same channel as the breach.
  ok_actions = [aws_sns_topic.alarms.arn]
}

# ---------------------------------------------------------------- Deploy events
# Two sources, on purpose. ECS deployment state changes are recorded here by
# EventBridge: they date the rollout outcome (completed/failed) and are a
# server-side cross-check that a deploy actually happened. The CI-emitted event
# (see the workflow's "Record deploy event") is the richer one — commit SHA,
# actor, lead-time anchor — and it lands in this same log group plus the
# phlaude-app/dora "Deployments" metric. The EventBridge rule alone cannot supply
# the SHA, so it is not the frequency count.
resource "aws_cloudwatch_log_group" "events" {
  name              = "/aws/events/${var.project}-deploys"
  retention_in_days = var.log_retention_days
}

resource "aws_cloudwatch_event_rule" "ecs_deploy" {
  name        = "${var.project}-ecs-deploy"
  description = "ECS deployment state changes: the deploy event for DORA frequency/lead time."

  event_pattern = jsonencode({
    source      = ["aws.ecs"]
    detail-type = ["ECS Deployment State Change"]
    detail = {
      clusterArn = [aws_ecs_cluster.main.arn]
      # The completion (or failure) of a rollout is the deploy outcome.
      eventName = ["SERVICE_DEPLOYMENT_COMPLETED", "SERVICE_DEPLOYMENT_FAILED"]
    }
  })
}

resource "aws_cloudwatch_event_target" "ecs_deploy_log" {
  rule = aws_cloudwatch_event_rule.ecs_deploy.name
  arn  = aws_cloudwatch_log_group.events.arn
}

# EventBridge writes to the log group through this policy, not the deploy role.
resource "aws_cloudwatch_log_resource_policy" "events" {
  policy_name = "${var.project}-events-to-logs"

  policy_document = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "events.amazonaws.com" }
      Action    = ["logs:CreateLogStream", "logs:PutLogEvents"]
      Resource  = "${aws_cloudwatch_log_group.events.arn}:*"
    }]
  })
}

# ---------------------------------------------------------------- The pane
# One dashboard so the four metrics are reviewed together, not read from four
# consoles. Deploys, 5xx (CFR), latency and the recovery/reliability timeline.
resource "aws_cloudwatch_dashboard" "dora" {
  dashboard_name = "${var.project}-dora"

  dashboard_body = jsonencode({
    widgets = [
      {
        type   = "text"
        x      = 0
        y      = 0
        width  = 24
        height = 2
        properties = {
          markdown = "# DORA — ${var.project}\nDeployment frequency (ECS deploys), latency, Change Failure Rate (ALB 5xx) and Time to Restore (alarm state). See `docs/DORA.md` and epic #21."
        }
      },
      {
        # Deployment Frequency: the count of deploy events CI emits (#22) into our
        # own namespace — a real "how often did we ship", not a task-churn proxy.
        # Task count sits beside it because a roll shows up as churn there.
        type   = "metric"
        x      = 0
        y      = 2
        width  = 12
        height = 6
        properties = {
          title  = "Deployment Frequency (deploys, and running tasks)"
          region = var.region
          view   = "timeSeries"
          metrics = [
            ["phlaude-app/dora", "Deployments", "Service", var.project, "Environment", "production", { stat = "Sum", label = "deploys" }],
            ["AWS/ECS", "RunningTaskCount", "ClusterName", aws_ecs_cluster.main.name, "ServiceName", aws_ecs_service.app.name, { stat = "Maximum", label = "running tasks" }],
          ]
        }
      },
      {
        # Change Failure Rate: target 5xx, the same metric the alarm watches.
        type   = "metric"
        x      = 12
        y      = 2
        width  = 12
        height = 6
        properties = {
          title  = "Change Failure Rate (target 5xx)"
          region = var.region
          view   = "timeSeries"
          metrics = [
            ["AWS/ApplicationELB", "HTTPCode_Target_5XX_Count", "LoadBalancer", aws_lb.main.arn_suffix, "TargetGroup", aws_lb_target_group.app.arn_suffix, { stat = "Sum" }],
          ]
        }
      },
      {
        type   = "metric"
        x      = 0
        y      = 8
        width  = 12
        height = 6
        properties = {
          title  = "Latency (p50 / p99, ms)"
          region = var.region
          view   = "timeSeries"
          metrics = [
            ["AWS/ApplicationELB", "TargetResponseTime", "LoadBalancer", aws_lb.main.arn_suffix, "TargetGroup", aws_lb_target_group.app.arn_suffix, { stat = "p50" }],
            ["...", { stat = "p99" }],
          ]
        }
      },
      {
        # Time to Restore / reliability: unhealthy hosts is the recovery timeline.
        type   = "metric"
        x      = 12
        y      = 8
        width  = 12
        height = 6
        properties = {
          title  = "Time to Restore (unhealthy hosts)"
          region = var.region
          view   = "timeSeries"
          metrics = [
            ["AWS/ApplicationELB", "UnHealthyHostCount", "LoadBalancer", aws_lb.main.arn_suffix, "TargetGroup", aws_lb_target_group.app.arn_suffix, { stat = "Maximum" }],
          ]
        }
      },
    ]
  })
}
