# ---------------------------------------------------------------- API Gateway
# Edge API in front of the ALB, mirroring cfml/op-platform's "connect" API:
#   * HTTP_PROXY integration to the (internet-facing) ALB -- no VPC Link needed
#   * dual-token edge guard: apitoken + wstoken request headers
#   * Forbidden-style JSON error envelope ({"message": ...})
#
# One method per HTTP verb: with HTTP_PROXY the integration_http_method is the
# verb sent upstream, so an "ANY" method cannot preserve the client's verb.
#
# Note: the ALB is still reachable directly, so this guards the *edge* path only.
# Set require_api_tokens = false to expose the API with no header checks.

resource "aws_api_gateway_rest_api" "app" {
  name        = var.project
  description = "Edge proxy in front of the ${var.project} ALB"
}

# Greedy proxy so every app path (/customers, /customers/{id}, /actuator/...) forwards.
resource "aws_api_gateway_resource" "proxy" {
  rest_api_id = aws_api_gateway_rest_api.app.id
  parent_id   = aws_api_gateway_rest_api.app.root_resource_id
  path_part   = "{proxy+}"
}

resource "aws_api_gateway_request_validator" "tokens" {
  count                       = var.require_api_tokens ? 1 : 0
  rest_api_id                 = aws_api_gateway_rest_api.app.id
  name                        = "require-tokens"
  validate_request_parameters = true
}

resource "aws_api_gateway_method" "proxy" {
  for_each = toset(var.api_methods)

  rest_api_id   = aws_api_gateway_rest_api.app.id
  resource_id   = aws_api_gateway_resource.proxy.id
  http_method   = each.value
  authorization = "NONE"

  request_validator_id = var.require_api_tokens ? aws_api_gateway_request_validator.tokens[0].id : null

  request_parameters = merge(
    { "method.request.path.proxy" = true },
    var.require_api_tokens ? {
      "method.request.header.apitoken" = true
      "method.request.header.wstoken"  = true
    } : {}
  )
}

resource "aws_api_gateway_integration" "proxy" {
  for_each = aws_api_gateway_method.proxy

  rest_api_id = aws_api_gateway_rest_api.app.id
  resource_id = aws_api_gateway_resource.proxy.id
  http_method = each.value.http_method

  type                    = "HTTP_PROXY"
  integration_http_method = each.value.http_method
  uri                     = "http://${aws_lb.main.dns_name}/{proxy}"

  # map the method's greedy path onto the integration URI's {proxy}
  request_parameters = {
    "integration.request.path.proxy" = "method.request.path.proxy"
  }
}

# When the upstream/edge denies, emit a JSON envelope like API Gateway's default.
resource "aws_api_gateway_gateway_response" "forbidden" {
  rest_api_id   = aws_api_gateway_rest_api.app.id
  response_type = "DEFAULT_4XX"
  response_templates = {
    "application/json" = "{\"message\": $context.error.messageString}"
  }
}

resource "aws_api_gateway_deployment" "app" {
  rest_api_id = aws_api_gateway_rest_api.app.id

  triggers = {
    redeploy = sha1(jsonencode([
      aws_api_gateway_resource.proxy.id,
      [for m in aws_api_gateway_method.proxy : m.id],
      [for i in aws_api_gateway_integration.proxy : i.id],
    ]))
  }

  lifecycle { create_before_destroy = true }
}

resource "aws_api_gateway_stage" "app" {
  deployment_id = aws_api_gateway_deployment.app.id
  rest_api_id   = aws_api_gateway_rest_api.app.id
  stage_name    = var.api_stage_name
}
