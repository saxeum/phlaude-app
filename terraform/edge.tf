# Public edge: ACM certificates, CloudFront in front of the ALB, and the API's
# DNS record.
#
# Request path: client --TLS1.2+--> CloudFront --TLS1.2--> ALB (private) --HTTP--> task.
# The last hop is plaintext inside the VPC; the app terminates no TLS.
#
# The DNS zone lives at Cloudflare: Cloudflare Registrar does not allow
# nameserver changes, so Route 53 cannot host it. Terraform manages the two
# records this needs through the Cloudflare API instead.

locals {
  api_fqdn = "api.${var.domain}"

  # CloudFront sends these to the ALB; everything else is the SPA in S3.
  # /login (no slash) stays with the SPA: the OAuth callback lives under
  # /login/oauth2/, and an allowlist rejection redirects to /login?error.
  alb_paths = [
    "/customers",
    "/customers/*",
    # Team management (#78): members and invites, and the session tenant switch.
    "/tenants/*",
    "/session/*",
    "/oauth2/*",
    "/login/*",
    "/logout",
    "/me",
  ]
}

data "cloudflare_zone" "main" {
  filter = {
    name = var.domain
  }
}

# ---------------------------------------------------------------- Certificates
# ACM is regional and CloudFront only reads certificates from us-east-1, while
# the ALB needs one in var.region. Same name, two certificates.

resource "aws_acm_certificate" "origin" {
  domain_name       = local.api_fqdn
  validation_method = "DNS"

  lifecycle {
    create_before_destroy = true
  }
}

# CloudFront presents the viewer's host at the origin, so the ALB's certificate
# has to cover the apex as well: with only api in it, phlaude.com/customers
# fails the origin handshake and the edge answers 502. Same two-step as the
# viewer certificate — new resource, the listener moves, the api-only one is
# removed in a later apply, because ACM cannot extend an issued certificate.
resource "aws_acm_certificate" "origin_site" {
  domain_name               = var.domain
  subject_alternative_names = [local.api_fqdn]
  validation_method         = "DNS"

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_acm_certificate" "edge" {
  provider          = aws.us_east_1
  domain_name       = local.api_fqdn
  validation_method = "DNS"

  lifecycle {
    create_before_destroy = true
  }
}

# The app will live on the apex, and a distribution takes one certificate for
# all its aliases, so this one carries both names. It is a separate resource
# rather than an edit to `edge`: ACM cannot add a name to an issued certificate,
# and replacing a certificate the distribution points at is the in-use race this
# avoids. `edge` stops being referenced when the distribution moves below and is
# deleted in a later apply.
resource "aws_acm_certificate" "site" {
  provider                  = aws.us_east_1
  domain_name               = var.domain
  subject_alternative_names = [local.api_fqdn]
  validation_method         = "DNS"

  lifecycle {
    create_before_destroy = true
  }
}

locals {
  # ACM derives the validation CNAME from the domain, not from the request, so
  # both certificates for api.<domain> are validated by one record — a second
  # one with the same name is rejected by Cloudflare (81053).
  validation = tolist(aws_acm_certificate.origin.domain_validation_options)[0]

  # The same rule means the api name in `site` reuses that record; only the apex
  # needs a record of its own.
  site_validation = [
    for option in aws_acm_certificate.site.domain_validation_options :
    option if option.domain_name == var.domain
  ][0]
}

# ttl = 1 is Cloudflare's "automatic". proxied must be false: this is a DNS
# record, not traffic, and a proxied CNAME would break the ACM lookup.
resource "cloudflare_dns_record" "validation" {
  zone_id = data.cloudflare_zone.main.zone_id
  name    = trimsuffix(local.validation.resource_record_name, ".")
  type    = local.validation.resource_record_type
  content = trimsuffix(local.validation.resource_record_value, ".")
  proxied = false
  ttl     = 1
  comment = "ACM validation for ${local.api_fqdn} (both certificates)"
}

resource "aws_acm_certificate_validation" "origin" {
  certificate_arn         = aws_acm_certificate.origin.arn
  validation_record_fqdns = [cloudflare_dns_record.validation.name]
}

resource "aws_acm_certificate_validation" "origin_site" {
  certificate_arn = aws_acm_certificate.origin_site.arn
  validation_record_fqdns = [
    cloudflare_dns_record.validation_apex.name,
    cloudflare_dns_record.validation.name,
  ]
}

resource "aws_acm_certificate_validation" "edge" {
  provider                = aws.us_east_1
  certificate_arn         = aws_acm_certificate.edge.arn
  validation_record_fqdns = [cloudflare_dns_record.validation.name]
}

resource "cloudflare_dns_record" "validation_apex" {
  zone_id = data.cloudflare_zone.main.zone_id
  name    = trimsuffix(local.site_validation.resource_record_name, ".")
  type    = local.site_validation.resource_record_type
  content = trimsuffix(local.site_validation.resource_record_value, ".")
  proxied = false
  ttl     = 1
  comment = "ACM validation for ${var.domain} (apex certificate)"
}

resource "aws_acm_certificate_validation" "site" {
  provider        = aws.us_east_1
  certificate_arn = aws_acm_certificate.site.arn
  # api is in the certificate's SANs; its record is the one above, shared with
  # the certificate this one replaces.
  validation_record_fqdns = [
    cloudflare_dns_record.validation_apex.name,
    cloudflare_dns_record.validation.name,
  ]
}

# ---------------------------------------------------------------- VPC origin
# The provider (6.x) exposes no security_group_ids on a VPC origin, so the ALB
# does not admit the endpoint's SG. It admits AWS's CloudFront origin-facing
# prefix list (main.tf); nothing else has a route to it, which is the control
# that matters. Tighten it to the endpoint's SG if the provider grows the
# argument.
resource "aws_cloudfront_vpc_origin" "alb" {
  vpc_origin_endpoint_config {
    name                   = "${var.project}-alb"
    arn                    = aws_lb.main.arn
    http_port              = 80
    https_port             = 443
    origin_protocol_policy = "https-only"

    origin_ssl_protocols {
      quantity = 1
      items    = ["TLSv1.2"]
    }
  }

  tags = { Name = "${var.project}-alb" }
}

# ---------------------------------------------------------------- Distribution
data "aws_cloudfront_cache_policy" "disabled" {
  name = "Managed-CachingDisabled"
}

# Vite hashes the names of everything under assets/, so those files never change
# under a given name and can be cached for as long as the edge allows.
data "aws_cloudfront_cache_policy" "optimized" {
  name = "Managed-CachingOptimized"
}

data "aws_cloudfront_origin_request_policy" "all_viewer" {
  name = "Managed-AllViewer"
}

resource "aws_cloudfront_response_headers_policy" "hsts" {
  # The name is from when this carried HSTS only. It stays: CloudFront refuses
  # to delete a policy a distribution still points at, so renaming this is a
  # replacement that cannot complete until the policy is disassociated by hand.
  # The object is updated in place instead, which is what the apply can do.
  name = "${var.project}-hsts"

  security_headers_config {
    strict_transport_security {
      access_control_max_age_sec = 31536000
      include_subdomains         = true
      preload                    = false
      override                   = true
    }

    # The API returns only JSON, so it never needs a MIME sniff or a frame.
    content_type_options {
      override = true
    }

    frame_options {
      frame_option = "DENY"
      override     = true
    }
  }
}

# ---------------------------------------------------------------- WAF
# CloudFront reads WAF ACLs only from us-east-1, and scope CLOUDFRONT means this
# ACL cannot be attached to anything but a distribution.
resource "aws_wafv2_web_acl" "edge" {
  provider = aws.us_east_1
  name     = "${var.project}-edge"
  scope    = "CLOUDFRONT"

  default_action {
    allow {}
  }

  # 100 requests per 5 minutes per IP: enough for a page of API calls, small
  # enough that the load test trips it. The window is WAF's, not this stack's.
  rule {
    name     = "rate-limit"
    priority = 1

    action {
      block {}
    }

    statement {
      rate_based_statement {
        limit              = 100
        aggregate_key_type = "IP"
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "rate-limit"
      sampled_requests_enabled   = true
    }
  }

  # AWS's baseline. `none` respects the group's actions; `count` would attach
  # ~700 WCU of rules that then do nothing.
  rule {
    name     = "aws-common"
    priority = 2

    override_action {
      none {}
    }

    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesCommonRuleSet"
        vendor_name = "AWS"
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "aws-common"
      sampled_requests_enabled   = true
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "${var.project}-edge"
    sampled_requests_enabled   = true
  }

  tags = { Name = "${var.project}-edge" }
}

# ---------------------------------------------------------------- Access logs
# CloudFront's standard logs are objects delivered into this bucket by the
# log-delivery-write ACL, so the bucket keeps ACLs enabled; a bucket with
# BucketOwnerEnforced cannot accept them.
data "aws_caller_identity" "current" {}

resource "aws_s3_bucket" "logs" {
  bucket        = "${var.project}-logs-${data.aws_caller_identity.current.account_id}"
  force_destroy = true # `terraform destroy` would otherwise stall on 30 days of logs

  tags = { Name = "${var.project}-logs" }
}

resource "aws_s3_bucket_ownership_controls" "logs" {
  bucket = aws_s3_bucket.logs.id

  rule {
    object_ownership = "BucketOwnerPreferred"
  }
}

resource "aws_s3_bucket_acl" "logs" {
  bucket     = aws_s3_bucket.logs.id
  acl        = "log-delivery-write"
  depends_on = [aws_s3_bucket_ownership_controls.logs]
}

resource "aws_s3_bucket_public_access_block" "logs" {
  bucket                  = aws_s3_bucket.logs.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_lifecycle_configuration" "logs" {
  bucket = aws_s3_bucket.logs.id

  rule {
    id     = "expire"
    status = "Enabled"

    filter {}

    expiration {
      days = 30
    }
  }
}

# One function for the default behaviour: the probes stay private, and anything
# without a file extension is a page the app owns. /assets/* and /customers*
# have behaviours of their own, so a missing asset never reaches this and stays
# a 404 instead of becoming index.html that the browser then parses as script.
resource "aws_cloudfront_function" "hide_actuator" {
  # The name is historical: this started as the actuator block. It stays
  # because renaming replaces the function, and CloudFront will not delete a
  # function a distribution still points at — the same in-use failure as the
  # response-headers policy. The code is updated in place instead.
  name    = "${var.project}-hide-actuator"
  runtime = "cloudfront-js-2.0"
  comment = "404 /actuator*, rewrite pages to /index.html"
  publish = true

  code = <<-EOT
    function handler(event) {
      // collapse // and /./ so the prefix check cannot be stepped around
      var uri = event.request.uri.toLowerCase().replace(/\/{2,}/g, '/').replace(/\/+\.(?=\/|$)/g, '');

      if (uri === '/actuator' || uri.indexOf('/actuator/') === 0) {
        return {
          statusCode: 404,
          statusDescription: 'Not Found',
          headers: { 'content-type': { value: 'application/json' } },
          body: '{"status":404,"error":"Not Found"}'
        };
      }

      var last = uri.split('/').pop();
      if (uri === '/' || last.indexOf('.') === -1) {
        event.request.uri = '/index.html';
      }
      return event.request;
    }
  EOT
}

resource "aws_cloudfront_distribution" "main" {
  enabled         = true
  is_ipv6_enabled = true
  http_version    = "http2and3"
  aliases         = [var.domain, local.api_fqdn]
  comment         = "${var.domain}: the app (S3) and the API (VPC origin)"
  web_acl_id      = aws_wafv2_web_acl.edge.arn

  # One object per request, path and status; enough to answer "which request
  # was the 5xx" without cookies or query strings.
  logging_config {
    bucket          = aws_s3_bucket.logs.bucket_domain_name
    prefix          = "edge/"
    include_cookies = false
  }

  origin {
    # The VPC origin's own resource name (the ALB). The origin domain must have
    # a publicly resolvable DNS name and, for HTTPS, match the origin cert.
    domain_name = aws_lb.main.dns_name
    origin_id   = "alb"

    vpc_origin_config {
      vpc_origin_id = aws_cloudfront_vpc_origin.alb.id
    }
  }

  origin {
    domain_name              = aws_s3_bucket.web.bucket_regional_domain_name
    origin_id                = "web"
    origin_access_control_id = aws_cloudfront_origin_access_control.web.id
  }

  # The ALB owns the customer API and the sign-in/session endpoints.
  # Everything else is the app.
  dynamic "ordered_cache_behavior" {
    for_each = local.alb_paths

    content {
      path_pattern           = ordered_cache_behavior.value
      target_origin_id       = "alb"
      viewer_protocol_policy = "https-only"
      allowed_methods        = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"]
      cached_methods         = ["GET", "HEAD"]

      cache_policy_id            = data.aws_cloudfront_cache_policy.disabled.id
      origin_request_policy_id   = data.aws_cloudfront_origin_request_policy.all_viewer.id
      response_headers_policy_id = aws_cloudfront_response_headers_policy.hsts.id
    }
  }

  ordered_cache_behavior {
    path_pattern           = "/assets/*"
    target_origin_id       = "web"
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD"]
    cached_methods         = ["GET", "HEAD"]

    cache_policy_id            = data.aws_cloudfront_cache_policy.optimized.id
    response_headers_policy_id = aws_cloudfront_response_headers_policy.hsts.id
  }

  default_cache_behavior {
    target_origin_id       = "web"
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD"]
    cached_methods         = ["GET", "HEAD"]

    # Uncached: index.html is the one object whose name never changes, so the
    # publish step invalidates it instead of waiting for a TTL.
    cache_policy_id            = data.aws_cloudfront_cache_policy.disabled.id
    response_headers_policy_id = aws_cloudfront_response_headers_policy.hsts.id

    function_association {
      event_type   = "viewer-request"
      function_arn = aws_cloudfront_function.hide_actuator.arn
    }
  }

  restrictions {
    # No country rule: the API has no user model and no jurisdiction, so a geo
    # policy would be a decision nobody asked for, and it would not stop the
    # traffic the rate rule exists to stop.
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    acm_certificate_arn      = aws_acm_certificate_validation.site.certificate_arn
    ssl_support_method       = "sni-only"
    minimum_protocol_version = "TLSv1.2_2021"
  }
}

# ---------------------------------------------------------------- API record
# Grey cloud (proxied = false): Cloudflare would otherwise terminate TLS and
# forward its own addresses to CloudFront, hiding the client.
resource "cloudflare_dns_record" "api" {
  zone_id = data.cloudflare_zone.main.zone_id
  name    = local.api_fqdn
  type    = "CNAME"
  content = aws_cloudfront_distribution.main.domain_name
  proxied = false
  ttl     = 1
  comment = "CloudFront distribution for the API"
}

# The app, on the apex. Cloudflare flattens a CNAME at the zone apex, so this is
# the same record shape as api; proxied false for the same reason (Cloudflare
# would terminate TLS in front of CloudFront).
resource "cloudflare_dns_record" "apex" {
  zone_id = data.cloudflare_zone.main.zone_id
  name    = var.domain
  type    = "CNAME"
  content = aws_cloudfront_distribution.main.domain_name
  proxied = false
  ttl     = 1
  comment = "CloudFront distribution for the app"
}
