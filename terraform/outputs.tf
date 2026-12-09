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

output "api_cert_validation" {
  description = "Add these CNAME records at Cloudflare to validate the ACM cert (step 1)."
  value = local.create_cert ? [
    for dvo in aws_acm_certificate.app[0].domain_validation_options : {
      name  = dvo.resource_record_name
      type  = dvo.resource_record_type
      value = dvo.resource_record_value
    }
  ] : []
}

output "api_custom_domain_target" {
  description = "CNAME target for the custom domain (point Cloudflare here, DNS-only)."
  value       = local.create_domain ? aws_api_gateway_domain_name.app[0].regional_domain_name : ""
}
