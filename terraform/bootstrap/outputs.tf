output "bucket" {
  description = "State bucket name (use in the backend block)."
  value       = aws_s3_bucket.state.id
}

output "region" {
  value = var.region
}

output "backend_config" {
  description = "Paste this into terraform/versions.tf's backend block."
  value       = <<-EOT
    backend "s3" {
      bucket       = "${aws_s3_bucket.state.id}"
      key          = "phlaude-app/terraform.tfstate"
      region       = "${var.region}"
      encrypt      = true
      use_lockfile = true
    }
  EOT
}
