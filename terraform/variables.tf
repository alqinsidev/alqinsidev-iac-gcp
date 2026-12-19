variable "project_id" {
  type    = string
  default = "project-2d423ce0-407d-47bf-a7f"
}

variable "region" {
  type    = string
  default = "asia-southeast2"
}

variable "zone" {
  type    = string
  default = "asia-southeast2-a"
}

variable "cluster_host" {
  type        = string
  description = "DNS name for the k3s API/Traefik host"
}

variable "cloudflare_zone_id" {
  type = string
}

variable "cloudflare_zone_name" {
  type    = string
  default = "alqinsidev.net"
}

variable "k3s_version" {
  type    = string
  default = "v1.37.3+k3s1"
}

variable "ci_repository_id" {
  type    = string
  default = "1499184639"
}
