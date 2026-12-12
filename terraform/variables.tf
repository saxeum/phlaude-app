variable "region" {
  description = "AWS region to deploy into."
  type        = string
  default     = "ap-southeast-2"
}

variable "project" {
  description = "Name prefix for all resources."
  type        = string
  default     = "phlaude-app"
}

variable "domain" {
  description = "Apex domain; the API is served from api.<domain>."
  type        = string
  default     = "phlaude.com"
}

variable "image_tag" {
  description = "Tag of the image to deploy: the git SHA CI built. Required, because the repository is immutable and there is no `latest` to fall back on."
  type        = string
}

variable "container_port" {
  description = "Port the container listens on."
  type        = number
  default     = 8080
}

variable "task_cpu" {
  description = "Fargate task CPU units (256 = 0.25 vCPU)."
  type        = number
  default     = 512
}

variable "task_memory" {
  description = "Fargate task memory in MiB. JVM heap is MaxRAMPercentage of this."
  type        = number
  default     = 1024
}

variable "desired_count" {
  description = "Number of running tasks."
  type        = number
  default     = 2
}

variable "log_retention_days" {
  description = "CloudWatch log retention."
  type        = number
  default     = 14
}

variable "db_instance_class" {
  description = "RDS instance class for MySQL."
  type        = string
  default     = "db.t4g.micro"
}

variable "db_backup_retention_days" {
  description = "Automated backup retention for the database, in days."
  type        = number
  default     = 1
}

variable "google_client_id" {
  description = <<-EOT
    Google OAuth client id for sign-in (BFF). Not secret, so it is plain task
    environment. Reused from the existing zuchat client by default.
  EOT
  type        = string
  default     = "437820789284-v5n17o720mm9tpggdd2cb2q7v4vvqa1o.apps.googleusercontent.com"
}

variable "allowed_emails" {
  description = <<-EOT
    Comma-separated addresses permitted to sign in (#51); "*" admits any
    verified Google account. Empty admits nobody. This is the coarse outer gate
    over who may hold a membership (#72): it no longer mints a tenant, so it
    should be narrowed to the people who actually have one. Defaults to the
    legacy owner, so a fresh apply is not left wide open while tenant 1 is
    claimed.
  EOT
  type        = string
  default     = "datafabricz@gmail.com"
}

variable "legacy_tenant_owner_email" {
  description = <<-EOT
    Verified Google address that takes ownership of the pre-existing data in the
    Legacy tenant (id=1) at first sign-in. This is the bootstrap path for a
    *fresh* environment: the V2 migration cannot invent an owner, so without this
    the old rows are orphaned and unreadable. Provisioning attaches this address
    to tenant 1 as 'owner' the first time it signs in and is on the allowlist.

    Set it only until tenant 1 has an owner, then clear it (the default). The
    deployed environment has claimed its Legacy tenant (#74), so it is empty here;
    a new environment sets it for its first sign-in and clears it after.
  EOT
  type        = string
  default     = ""
}

variable "alarm_subscriber_emails" {
  description = <<-EOT
    Email addresses to subscribe to the DORA incident topic: a breach and the
    recovery transition both publish there. Defaults to the project's own
    address (the same one the allowlist and zuchat use); override with a list,
    or [] to wire nobody. AWS sends each recipient a confirmation link and the
    subscription stays "pending confirmation" until they click it — the one step
    no tool can do on a human's behalf.
  EOT
  type        = list(string)
  default     = ["datafabricz@gmail.com"]
}
