terraform {
  required_version = ">= 1.6"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 5.28"
    }
  }
}

provider "aws" {
  region = var.region
}

# CloudFront reads viewer certificates only from us-east-1, whatever region the
# rest of the stack lives in.
provider "aws" {
  alias  = "us_east_1"
  region = "us-east-1"
}

# The DNS zone stays at Cloudflare (Cloudflare Registrar does not permit
# nameserver changes). Credentials come from CLOUDFLARE_API_TOKEN; the token
# needs Zone:Read and DNS:Edit on this zone and nothing else.
