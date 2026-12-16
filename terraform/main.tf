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
    bucket = "alqinsidev-terraform-state"
    prefix = "iac-gcp"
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
# GCR Repository for NPM Docker Image
# ============================================================

resource "google_artifact_registry_repository" "npm_image" {
  repository_id = "npm-proxy-manager"
  location      = var.region
  format        = "docker"

  description = "Docker images for Nginx Proxy Manager"

  lifecycle {
    prevent_destroy = true
  }
}

# ============================================================
# Compute Engine Network (default - already exists)
# ============================================================

data "google_compute_network" "default" {
  name = "default"
}

data "google_compute_subnetwork" "default" {
  name   = "default"
  region = var.region
}

# ============================================================
# Firewall Rules
# ============================================================

# Firewall: HTTP (80), HTTPS (443)
resource "google_compute_firewall" "allow_http_https_npm" {
  name    = "allow-http-https-npm"
  network = data.google_compute_network.default.name

  direction = "INGRESS"
  priority  = 1000

  allow {
    protocol = "tcp"
    ports    = ["80", "443"]
  }

  target_tags   = ["http-server", "https-server"]
  source_ranges = ["0.0.0.0/0"]
}

# Firewall: NPM admin UI (81) restricted to admin CIDR
resource "google_compute_firewall" "allow_npm_admin" {
  name    = "allow-npm-admin"
  network = data.google_compute_network.default.name

  direction = "INGRESS"
  priority  = 1000

  allow {
    protocol = "tcp"
    ports    = ["81"]
  }

  target_tags   = ["http-server", "https-server"]
  source_ranges = [var.admin_cidr]
}

# Firewall: 9router AI Router (port 20128)
# NOTE: allow-9router already exists manually on default network.
# Import it: terraform import google_compute_firewall.allow_9router allow-9router
resource "google_compute_firewall" "allow_9router" {
  name    = "allow-9router"
  network = data.google_compute_network.default.name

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
# Compute Engine VM Instance (NPM + 9router)
# ============================================================
# NOTE: npm-server already exists manually on default network.
# Import it: terraform import google_compute_instance.npm_server npm-server
# Then run: terraform plan (to review drift) and terraform apply (to fix)

resource "google_compute_instance" "npm_server" {
  name         = "npm-server"
  machine_type = "e2-micro"
  zone         = "${var.region}-a"

  network_interface {
    network = data.google_compute_network.default.name
    access_config {
      # Ephemeral external IP
    }

    subnetwork = data.google_compute_subnetwork.default.name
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

      # Create docker-compose.yml for NPM + PostgreSQL + 9router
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
          networks:
            - app-network

        postgres:
          image: postgres:16-alpine
          restart: unless-stopped
          environment:
            POSTGRES_DB: apps
            POSTGRES_USER: appuser
            POSTGRES_PASSWORD: changeme123
          volumes:
            - ./postgres-data:/var/lib/postgresql/data
            - ./postgres-init:/docker-entrypoint-initdb.d
          ports:
            - "5432:5432"
          networks:
            - app-network
          healthcheck:
            test: ["CMD-SHELL", "pg_isready -U appuser -d apps"]
            interval: 10s
            timeout: 5s
            retries: 5

        router:
          image: decolua/9router:latest
          restart: unless-stopped
          ports:
            - "20128:20128"
          volumes:
            - ~/.9router:/app/data
          environment:
            DATA_DIR: /app/data
            JWT_SECRET: supersecret123
            INITIAL_PASSWORD: admin123
          networks:
            - app-network

      networks:
        app-network:
          driver: bridge
      COMPOSE_EOF

      # Create PostgreSQL init script for extensions
      mkdir -p ~/npm/postgres-init
      cat > ~/npm/postgres-init/01-extensions.sql << 'SQL_EOF'
      -- Enable useful extensions
      CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
      CREATE EXTENSION IF NOT EXISTS "pgcrypto";
      CREATE EXTENSION IF NOT EXISTS "pg_trgm";
      SQL_EOF

      # Start all services
      docker-compose up -d

      # Wait for PostgreSQL to be ready
      echo "Waiting for PostgreSQL..."
      sleep 10
      until docker exec npm-postgres-1 pg_isready -U appuser -d apps 2>/dev/null; do
        sleep 2
      done
      echo "PostgreSQL ready"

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
      docker exec npm-npm-1 nginx -s reload 2>/dev/null || true

      echo "NPM + PostgreSQL + 9router setup complete"
    EOF
  }

  # Tags for firewall rules
  tags = ["http-server", "https-server"]

  # Labels
  labels = {
    environment = var.environment
    managed_by  = "terraform"
  }

  # Ignore service_account changes - VM uses default compute SA,
  # changing it requires VM recreation which we want to avoid
  lifecycle {
    ignore_changes = [service_account]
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

      # Verify PostgreSQL is accessible (internal check via SSH)
      echo "Checking PostgreSQL..."
      gcloud compute ssh npm-server --zone=us-central1-a --project=project-2d423ce0-407d-47bf-a7f --command="docker exec npm-postgres-1 pg_isready -U appuser -d apps" 2>/dev/null || echo "PostgreSQL not yet ready"
    EOT
  }
}

# ============================================================
# Cloudflare DNS Records
# ============================================================

# DNS: npm.alqinsidev.net -> GCP VM external IP
resource "cloudflare_record" "npm_domain" {
  zone_id = var.cloudflare_zone_id
  name    = "npm"
  value   = google_compute_instance.npm_server.network_interface[0].access_config[0].nat_ip
  type    = "A"
  ttl     = 1
  proxied = true

  depends_on = [google_compute_instance.npm_server]
}

# DNS: ai-router.alqinsidev.net -> GCP VM external IP
resource "cloudflare_record" "ai_router_domain" {
  zone_id = var.cloudflare_zone_id
  name    = "ai-router"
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
  value       = google_artifact_registry_repository.npm_image.name
}

output "npm_domain" {
  description = "NPM admin domain via Cloudflare (FQDN)"
  value       = "${cloudflare_record.npm_domain.name}.${var.cloudflare_zone_name}"
}

output "ai_router_domain" {
  description = "9router AI Router domain via Cloudflare (FQDN)"
  value       = "${cloudflare_record.ai_router_domain.name}.${var.cloudflare_zone_name}"
}

output "npm_ui_url" {
  description = "NPM UI URL"
  value       = "http://${google_compute_instance.npm_server.network_interface[0].access_config[0].nat_ip}:81"
}

output "ai_router_url" {
  description = "9router AI Router URL"
  value       = "http://${google_compute_instance.npm_server.network_interface[0].access_config[0].nat_ip}:20128"
}
