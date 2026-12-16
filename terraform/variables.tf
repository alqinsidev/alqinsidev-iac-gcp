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

variable "cloudflare_api_token" {
  description = "Cloudflare API Token with DNS edit permissions"
  type        = string
  sensitive   = true
}

variable "cloudflare_zone_id" {
  description = "Cloudflare Zone ID for alqinsidev.net"
  type        = string
}

variable "cloudflare_zone_name" {
  description = "Cloudflare zone name (e.g., alqinsidev.net)"
  type        = string
  default     = "alqinsidev.net"
}

variable "admin_cidr" {
  description = "CIDR allowed to reach NPM admin UI on port 81"
  type        = string
  default     = "182.8.3.10/32"
}