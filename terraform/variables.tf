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
