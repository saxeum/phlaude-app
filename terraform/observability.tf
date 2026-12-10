# DORA instrumentation (epic #21).
#
# The four delivery metrics, made observable from resources that already run:
#
#   Deployment Frequency  <- DIFF: ECS deployment events (aws_cloudwatch_event_rule.ecs_deploy)
#   Lead Time for Changes <- commit/PR timestamp joined to the deploy event
#   Change Failure Rate   <- ALB target 5xx -> SNS (aws_cloudwatch_metric_alarm.alb_5xx)
#   Time to Restore       <- the OK transition of that same alarm (ok_actions)
#
# The numbers are reviewed from aws_cloudwatch_dashboard.dora. The CI side (emitting
# a dated deploy event carrying the SHA) is issue #22 and lives in the workflow.

# ---------------------------------------------------------------- Incidents
# One topic is the incident channel: a breach pages here, and the recovery
# transition of the same alarm publishes here too, which is what dates the
# restore. Subscribers are added out of band (email/Slack), not by Terraform.
resource "aws_sns_topic" "alarms" {
  name = "${var.project}-alarms"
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
# An ECS deployment state change is the deploy outcome: it fires when a rollout
# starts and when the service reaches STEADY_STATE. Recording it is the
# Deployment Frequency count and the anchor CI's lead-time figure is measured
# against, without a second source of truth.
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
        # Deployment Frequency: task churn is the cheap proxy for "did we ship".
        type   = "metric"
        x      = 0
        y      = 2
        width  = 12
        height = 6
        properties = {
          title  = "Deployment Frequency (running tasks)"
          region = var.region
          view   = "timeSeries"
          metrics = [
            ["AWS/ECS", "RunningTaskCount", "ClusterName", aws_ecs_cluster.main.name, "ServiceName", aws_ecs_service.app.name, { stat = "Maximum" }],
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
