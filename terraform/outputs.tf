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

output "alb_dns_name" {
  description = "Public URL of the API."
  value       = aws_lb.main.dns_name
}

output "region" {
  value = var.region
}

output "api_invoke_url" {
  description = "Public API Gateway invoke URL (preferred entrypoint)."
  value       = aws_api_gateway_stage.app.invoke_url
}
