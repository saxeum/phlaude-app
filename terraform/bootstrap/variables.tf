variable "region" {
  description = "Region for the state bucket."
  type        = string
  default     = "ap-southeast-2"
}

variable "project" {
  description = "Name prefix for the state bucket."
  type        = string
  default     = "phlaude-app"
}
