# Input variables for Terraform
# These can be overridden via CLI, environment variables, or GitHub Secrets

variable "project_id" {
  description = "GCP Project ID"
  type        = string
}

variable "region" {
  description = "GCP Region"
  type        = string
  default     = "us-central1"
}

variable "environment" {
  description = "Environment name (dev/staging/prod)"
  type        = string
  default     = "prod"
}

variable "repository" {
  description = "GCR repository name (without project prefix)"
  type        = string
  default     = "npm-proxy-manager"
}