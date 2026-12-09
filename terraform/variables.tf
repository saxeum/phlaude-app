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

variable "image_tag" {
  description = "Container image tag to deploy (set by CI to the git SHA)."
  type        = string
  default     = "latest"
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

variable "api_stage_name" {
  description = "API Gateway stage name (part of the invoke URL)."
  type        = string
  default     = "v1"
}

variable "require_api_tokens" {
  description = "Require apitoken + wstoken headers at the API Gateway edge."
  type        = bool
  default     = true
}

variable "api_methods" {
  description = "HTTP verbs exposed through the API Gateway edge."
  type        = list(string)
  default     = ["GET", "POST", "PUT", "DELETE"]
}
