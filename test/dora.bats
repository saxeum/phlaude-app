#!/usr/bin/env bats
#
# DORA instrumentation checks: the resources that produce the four delivery
# metrics exist and are wired the way the doc says (epic #21).
#
#   bats test/dora.bats                  control plane — deterministic after apply
#
# Needs AWS credentials that can read CloudWatch, SNS, ECS and Logs — the deploy
# role has that, so the deploy job runs these after applying.

setup_file() {
  export PROJECT="${PROJECT:-phlaude-app}"
  export REGION="${REGION:-ap-southeast-2}"
}

alarm() { # alarm <query>
  aws cloudwatch describe-alarms --alarm-names "${PROJECT}-alb-5xx" \
    --region "$REGION" \
    --query "MetricAlarms[0].$1" --output text
}

# ---------------------------------------------------------------- CFR + MTTR

@test "the 5xx alarm exists and watches the ALB target group" {
  run alarm Namespace
  [ "$status" -eq 0 ]
  [ "$output" = "AWS/ApplicationELB" ]

  run alarm MetricName
  [ "$output" = "HTTPCode_Target_5XX_Count" ]

  # Dimensioned to the load balancer *and* the target group: a bad task, not the
  # edge. CloudWatch does not promise an order for the dimensions, so assert the
  # set, not Dimensions[0] vs [1].
  run alarm Dimensions[*].Name
  [ "$status" -eq 0 ]
  [[ "$output" == *"LoadBalancer"* ]]
  [[ "$output" == *"TargetGroup"* ]]
}

@test "a breach notifies the incident topic" {
  run alarm AlarmActions[0]
  [ "$status" -eq 0 ]
  [ -n "$output" ]
  [ "$output" != "None" ]
}

@test "the recovery transition is marked, so MTTR has an end" {
  run alarm OKActions[0]
  [ "$status" -eq 0 ]
  [ -n "$output" ]
  [ "$output" != "None" ]
  # Same channel as the breach: the doc says this is one incident stream.
  [ "$output" = "$(alarm AlarmActions[0])" ]
}

# ---------------------------------------------------------------- The page

@test "the incident topic has a subscriber, so a breach pages someone" {
  run aws sns list-subscriptions-by-topic --topic-arn "$(alarm AlarmActions[0])" \
    --region "$REGION" --query 'Subscriptions[*].Protocol' --output text
  [ "$status" -eq 0 ]
  # Empty means the alarm fires into a topic nobody hears. A confirmation may
  # still be pending, but the subscription must exist.
  [ -n "$output" ]
  [ "$output" != "None" ]
}

# ---------------------------------------------------------------- Deploy events

@test "ECS deployment state changes are recorded" {
  run aws events describe-rule --name "${PROJECT}-ecs-deploy" --region "$REGION" \
    --query 'Name' --output text
  [ "$status" -eq 0 ]
  [ "$output" = "${PROJECT}-ecs-deploy" ]

  # The event pattern matches this cluster's deployments, not every deployment.
  run aws events describe-rule --name "${PROJECT}-ecs-deploy" --region "$REGION" \
    --query 'EventPattern' --output text
  [[ "$output" == *"aws.ecs"* ]]
  [[ "$output" == *"ECS Deployment State Change"* ]]
}

@test "the deploy-event rule has the log group as a target" {
  run aws events list-targets-by-rule --rule "${PROJECT}-ecs-deploy" --region "$REGION" \
    --query 'Targets[0].Arn' --output text
  [ "$status" -eq 0 ]
  [[ "$output" == *"/aws/events/${PROJECT}-deploys"* ]]
}

@test "the deploy job's Deployments metric is published" {
  # The workflow's "Record deploy event" step writes this datapoint; its absence
  # means the step never reached CloudWatch (or was dropped). It is the
  # Deployment Frequency source the dashboard reads.
  run aws cloudwatch list-metrics --namespace "phlaude-app/dora" \
    --metric-name "Deployments" --region "$REGION" \
    --query 'Metrics[0].MetricName' --output text
  [ "$status" -eq 0 ]
  [ "$output" = "Deployments" ]
}

@test "at least one CI deploy event is recorded in the log group" {
  # The stream existing is not enough: put-log-events with the "timestamp=…,
  # message=…" shorthand silently writes nothing when the message is JSON, which
  # is exactly the bug that shipped (a stream with zero events). Assert a ci/
  # stream has an event. Streams list in creation order, and --limit is the max
  # page, so the first ci/ stream created is within the page.
  run aws logs describe-log-streams \
    --log-group-name "/aws/events/${PROJECT}-deploys" --region "$REGION" \
    --limit 50 \
    --query 'logStreams[?starts_with(logStreamName, `ci/`) && lastEventTimestamp].logStreamName' \
    --output text
  [ "$status" -eq 0 ]
  [ -n "$output" ]
  [ "$output" != "None" ]
}

# ---------------------------------------------------------------- The pane

@test "the DORA dashboard exists" {
  run aws cloudwatch get-dashboard --dashboard-name "${PROJECT}-dora" \
    --region "$REGION" --query 'DashboardName' --output text
  [ "$status" -eq 0 ]
  [ "$output" = "${PROJECT}-dora" ]
}
