output "ecr_repository_url" {
  description = "Push images here."
  value       = aws_ecr_repository.app.repository_url
}

output "ecs_cluster_name" {
  value = aws_ecs_cluster.main.name
}

output "ecs_service_name" {
  value = aws_ecs_service.app.name
}

output "api_url" {
  description = "Public API endpoint, TLS-terminated at CloudFront."
  value       = "https://${local.api_fqdn}"
}

output "cloudfront_domain_name" {
  description = "Distribution target; api_url is the alias for it."
  value       = aws_cloudfront_distribution.main.domain_name
}

output "alb_dns_name" {
  description = "Private DNS name of the ALB. Resolves inside the VPC only."
  value       = aws_lb.main.dns_name
}

output "region" {
  value = var.region
}

output "db_endpoint" {
  description = "RDS MySQL endpoint (resolves inside the VPC only)."
  value       = aws_db_instance.main.address
}

output "db_secret_arn" {
  description = "Secrets Manager secret holding the RDS master password."
  value       = aws_db_instance.main.master_user_secret[0].secret_arn
}

output "deploy_role_arn" {
  description = "Role GitHub Actions assumes to deploy; set as the workflow's role-to-assume."
  value       = aws_iam_role.deploy.arn
}

output "web_bucket" {
  description = "Bucket the publish step writes the built app to."
  value       = aws_s3_bucket.web.bucket
}

output "cloudfront_distribution_id" {
  description = "Distribution to invalidate after publishing the app."
  value       = aws_cloudfront_distribution.main.id
}

output "alarm_topic_arn" {
  description = "SNS topic a breach and its recovery publish to; add subscribers to it."
  value       = aws_sns_topic.alarms.arn
}

output "dora_dashboard_name" {
  description = "CloudWatch dashboard holding the four DORA metrics."
  value       = aws_cloudwatch_dashboard.dora.dashboard_name
}

output "deploy_events_log_group" {
  description = "Log group ECS deployment events are recorded to (DORA frequency/lead time)."
  value       = aws_cloudwatch_log_group.events.name
}

output "google_oauth_secret_arn" {
  description = "Secret holding the Google OAuth client secret. Put the value in with ./scripts/bootstrap-google-secret.sh."
  value       = aws_secretsmanager_secret.google_oauth.arn
}
