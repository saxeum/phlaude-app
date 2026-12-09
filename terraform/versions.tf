terraform {
  required_version = ">= 1.10" # use_lockfile (S3 native locking)

  # Remote state, created by ../bootstrap (run that module once, by hand,
  # before the first `terraform init` here). `use_lockfile` is S3-native
  # locking (Terraform >= 1.10) so no DynamoDB table is needed.
  #
  #   terraform init -migrate-state   # one-off, from local state
  #
  # The bucket name embeds this account id; if the account changes, re-run
  # ../bootstrap and update this block.
  backend "s3" {
    bucket       = "phlaude-app-tfstate-619071335809"
    key          = "phlaude-app/terraform.tfstate"
    region       = "ap-southeast-2"
    encrypt      = true
    use_lockfile = true
  }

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
