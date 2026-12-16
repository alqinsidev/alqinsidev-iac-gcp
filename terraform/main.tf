terraform {
  required_version = ">= 1.5.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 5.0"
    }
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 4.0"
    }
    null = {
      source  = "hashicorp/null"
      version = "~> 3.0"
    }
  }

  backend "gcs" {
    bucket              = "alqinsidev-terraform-state"
    prefix              = "iac-gcp"
    project             = "project-2d423ce0-407d-47bf-a7f"
    authentication_flow = "externally_run"
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
}

provider "cloudflare" {
  api_token = var.cloudflare_api_token
}

# ============================================================
# Input Variables
# ============================================================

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

# ============================================================
# GCR Repository for NPM Docker Image
# ============================================================

resource "google_artifacts_repository" "npm_image" {
  name     = "npm-proxy-manager"
  location = var.region
  format   = "docker"

  description = "Docker images for Nginx Proxy Manager"

  lifecycle {
    prevent_destroy = true
  }
}

# ============================================================
# Compute Engine Network
# ============================================================

resource "google_compute_network" "default" {
  name = "npm-network"
}

# ============================================================
# Compute Engine Subnetwork
# ============================================================

resource "google_compute_subnetwork" "npm_subnet" {
  name                       = "npm-subnet"
  ip_cidr_range              = "10.128.0.0/16"
  region                     = var.region
  network                    = google_compute_network.default.id
  secondary_ip_subnet_length = 0
}

# ============================================================
# Firewall Rules
# ============================================================

# Firewall: HTTP (80), HTTPS (443), NPM UI (81)
resource "google_compute_firewall" "allow_http_https_npm" {
  name    = "allow-http-https-npm"
  network = google_compute_network.default.name

  direction = "INGRESS"
  priority  = 1000

  allow {
    protocol = "tcp"
    ports    = ["80", "443", "81"]
  }

  target_tags   = ["http-server", "https-server"]
  source_ranges = ["0.0.0.0/0"]
}

# Firewall: 9router AI Router (port 20128)
resource "google_compute_firewall" "allow_9router" {
  name    = "allow-9router"
  network = google_compute_network.default.name

  direction = "INGRESS"
  priority  = 1000

  allow {
    protocol = "tcp"
    ports    = ["20128"]
  }

  target_tags   = ["http-server", "https-server"]
  source_ranges = ["0.0.0.0/0"]
}

# ============================================================
# Service Account for VM
# ============================================================

resource "google_service_account" "npm_vm" {
  account_id   = "npm-vm-sa"
  display_name = "Service account for Nginx Proxy Manager VM"
}

# ============================================================
# Compute Engine VM Instance (NPM + 9router)
# ============================================================

resource "google_compute_instance" "npm_server" {
  name         = "npm-server"
  machine_type = "e2-micro"
  zone         = "${var.region}-a"

  # Service account with compute scope
  service_account {
    email  = google_service_account.npm_vm.email
    scopes = ["https://www.googleapis.com/auth/cloud-platform"]
  }

  network_interface {
    network = google_compute_network.default.name
    access_config {
      # Ephemeral external IP
    }

    subnetwork         = google_compute_subnetwork.npm_subnet.name
    subnetwork_address = "10.128.0.2"
  }

  # Boot disk - free tier compatible
  boot_disk {
    initialize_params {
      image = "debian-cloud/debian-12"
      size  = 10
      type  = "pd-standard"
    }
  }

  # Metadata startup script: installs Docker, NPM, 9router, configures proxy host
  metadata = {
    start-script = <<-EOF
      #!/bin/bash
      set -e

      # Install Docker
      curl -fsSL https://get.docker.com -o get-docker.sh
      sudo sh get-docker.sh
      sudo usermod -aG docker "$USER"
      newgrp docker

      # Install docker-compose
      sudo apt-get update -qq
      sudo apt-get install -y -qq docker-compose

      # Create NPM directory
      mkdir -p ~/npm
      cd ~/npm

      # Create docker-compose.yml for NPM
      cat > docker-compose.yml << 'COMPOSE_EOF'
      version: "3"
      services:
        npm:
          image: us-docker.pkg.dev/${var.project_id}/${var.repository}/nginx-proxy-manager:latest
          restart: unless-stopped
          ports:
            - "80:80"
            - "81:81"
            - "443:443"
          volumes:
            - ./data:/data
            - ./letsencrypt:/etc/letsencrypt
      COMPOSE_EOF

      # Start NPM
      docker-compose up -d

      # Deploy 9router AI Router on port 20128
      docker run -d --name 9router \
        -p 20128:20128 \
        -v ~/.9router:/app/data \
        -e DATA_DIR=/app/data \
        -e JWT_SECRET=supersecret123 \
        -e INITIAL_PASSWORD=admin123 \
        decolua/9router:latest

      # Wait for NPM to be ready
      sleep 15

      # Create NPM proxy host config for ai-router.alqinsidev.net
      # Forward to 172.17.0.1 (Docker host gateway) since NPM runs in Docker network
      mkdir -p ~/npm/data/nginx/proxy_host

      cat > ~/npm/data/nginx/proxy_host/3.conf << 'NGINX_CONF'
      # ------------------------------------------------------------
      # ai-router.alqinsidev.net
      # ------------------------------------------------------------

      map $scheme $hsts_header_plain {
          https   "max-age=63072000; preload";
      }
      map $scheme $hsts_header_subdomains {
          https   "max-age=63072000;includeSubDomains; preload";
      }

      server {
        set $forward_scheme http;
        set $server         "172.17.0.1";
        set $port           20128;

        listen 80;
      listen [::]:80;

      listen 443 ssl;
      listen [::]:443 ssl;

        server_name ai-router.alqinsidev.net;

        http2 on;

        # Let's Encrypt SSL
        include conf.d/include/letsencrypt-acme-challenge.conf;
        include conf.d/include/ssl-cache.conf;
        include conf.d/include/ssl-ciphers.conf;
        ssl_certificate /etc/letsencrypt/live/npm-1/fullchain.pem;
        ssl_certificate_key /etc/letsencrypt/live/npm-1/privkey.pem;

        access_log /data/logs/proxy-host-3_access.log proxy;
        error_log /data/logs/proxy-host-3_error.log warn;

        location / {

          # Proxy!
          include conf.d/include/proxy.conf;
        }

        # Custom
        include /data/nginx/custom/server_proxy[.]conf;
      }
      NGINX_CONF

      # Reload NPM nginx to pick up new proxy host
      docker exec npm_npm_1 nginx -s reload 2>/dev/null || true

      echo "NPM + 9router setup complete"
    EOF
  }

  # Tags for firewall rules
  tags = ["http-server", "https-server"]

  # Labels
  labels = {
    environment = var.environment
    managed_by  = "terraform"
  }
}

# ============================================================
# Post-Deploy: Ensure 9router is running and NPM proxy host is active
# ============================================================

resource "null_resource" "verify_9router" {
  depends_on = [google_compute_instance.npm_server, google_compute_firewall.allow_9router]

  provisioner "local-exec" {
    command = <<-EOT
      echo "Waiting for VM to be ready..."
      sleep 30

      # Verify 9router is accessible via external IP
      echo "Checking 9router health..."
      curl -s http://${google_compute_instance.npm_server.network_interface[0].access_config[0].nat_ip}:20128/api/health || echo "9router not yet ready"

      # Verify NPM is accessible
      echo "Checking NPM UI..."
      curl -s http://${google_compute_instance.npm_server.network_interface[0].access_config[0].nat_ip}:81/api/ || echo "NPM not yet ready"
    EOT
  }
}

# ============================================================
# Cloudflare DNS Records
# ============================================================

# DNS: npm.alqinsidev.net -> GCP VM external IP
resource "cloudflare_record" "npm_domain" {
  zone_id = var.cloudflare_zone_id
  name    = "npm.${var.cloudflare_zone_name}"
  value   = google_compute_instance.npm_server.network_interface[0].access_config[0].nat_ip
  type    = "A"
  ttl     = 1
  proxied = true

  depends_on = [google_compute_instance.npm_server]
}

# DNS: ai-router.alqinsidev.net -> GCP VM external IP
resource "cloudflare_record" "ai_router_domain" {
  zone_id = var.cloudflare_zone_id
  name    = "ai-router.${var.cloudflare_zone_name}"
  value   = google_compute_instance.npm_server.network_interface[0].access_config[0].nat_ip
  type    = "A"
  ttl     = 1
  proxied = true

  depends_on = [google_compute_instance.npm_server]
}

# ============================================================
# Outputs
# ============================================================

output "vm_external_ip" {
  description = "External IP of the NPM VM"
  value       = google_compute_instance.npm_server.network_interface[0].access_config[0].nat_ip
}

output "vm_name" {
  description = "Name of the NPM VM"
  value       = google_compute_instance.npm_server.name
}

output "gcr_repository" {
  description = "GCR repository name"
  value       = google_artifacts_repository.npm_image.name
}

output "npm_domain" {
  description = "NPM domain via Cloudflare"
  value       = cloudflare_record.npm_domain.name
}

output "ai_router_domain" {
  description = "9router AI Router domain via Cloudflare"
  value       = cloudflare_record.ai_router_domain.name
}

output "npm_ui_url" {
  description = "NPM UI URL"
  value       = "http://${google_compute_instance.npm_server.network_interface[0].access_config[0].nat_ip}:81"
}

output "ai_router_url" {
  description = "9router AI Router URL"
  value       = "http://${google_compute_instance.npm_server.network_interface[0].access_config[0].nat_ip}:20128"
}