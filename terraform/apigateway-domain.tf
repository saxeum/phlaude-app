# ---------------------------------------------------------------- API GW custom domain
# OPTIONAL, brands the API Gateway edge behind a Cloudflare-managed domain, e.g.
# api.phlaude.com -> <id>.execute-api.ap-southeast-2.amazonaws.com
#
# Two-step, because DNS lives at Cloudflare (not Route 53) so ACM can't
# self-validate:
#
#   1) set api_custom_domain = "api.phlaude.com" and apply.
#      -> Terraform creates the ACM cert and prints the validation CNAME
#         (output: api_cert_validation). Add that CNAME at Cloudflare.
#   2) once the cert shows ISSUED, set api_certificate_arn = "<arn>" and apply.
#      -> Terraform creates the regional custom domain + base-path mapping and
#         prints the CNAME target (output: api_custom_domain_target). Point
#         api.phlaude.com at it, DNS-only (grey cloud) at Cloudflare.
#
# With api_custom_domain = "" (default) NOTHING here is created.

variable "api_custom_domain" {
  description = "Optional custom domain for the API Gateway edge (e.g. api.phlaude.com). Empty = disabled."
  type        = string
  default     = ""
}

variable "api_certificate_arn" {
  description = "Validated ACM cert ARN in the stack region for api_custom_domain. Empty during step 1."
  type        = string
  default     = ""
}

variable "api_base_path" {
  description = "Base path for the mapping. Empty = serve the stage at the domain root."
  type        = string
  default     = ""
}

locals {
  # step 1: we have a domain but no cert yet -> create the cert to validate
  create_cert = var.api_custom_domain != "" && var.api_certificate_arn == ""
  # step 2: we have both -> create the domain + mapping
  create_domain = var.api_custom_domain != "" && var.api_certificate_arn != ""
}

resource "aws_acm_certificate" "app" {
  count = local.create_cert ? 1 : 0

  domain_name       = var.api_custom_domain
  validation_method = "DNS"

  lifecycle { create_before_destroy = true }

  tags = { Name = var.api_custom_domain }
}

resource "aws_api_gateway_domain_name" "app" {
  count = local.create_domain ? 1 : 0

  domain_name              = var.api_custom_domain
  regional_certificate_arn = var.api_certificate_arn
  security_policy          = "TLS_1_2"

  endpoint_configuration {
    types = ["REGIONAL"]
  }
}

resource "aws_api_gateway_base_path_mapping" "app" {
  count = local.create_domain ? 1 : 0

  api_id      = aws_api_gateway_rest_api.app.id
  stage_name  = aws_api_gateway_stage.app.stage_name
  domain_name = aws_api_gateway_domain_name.app[0].domain_name
  base_path   = var.api_base_path
}
