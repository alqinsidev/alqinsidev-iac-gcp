terraform {
  required_version = ">= 1.5.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 5.0"
    }
  }

  backend "gcs" {
    bucket         = "alqinsidev-terraform-state"
    prefix         = "iac-gcp"
    project        = "project-2d423ce0-407d-47bf-a7f"
    authentication_flow = "externally_run"
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
}

# ============================================================
# GCP Project & Provider Configuration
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
# Compute Engine VM with NPM (Existing setup)
# ============================================================

# Network tier and firewall
resource "google_compute_network" "default" {
  name = "npm-network"
}

# Subnet
resource "google_compute_subnetwork" "npm_subnet" {
  name                  = "npm-subnet"
  ip_cidr_range         = "10.128.0.0/16"
  region                = var.region
  network               = google_compute_network.default.id
  secondary_ip_subnet_length = 0
}

# Firewall rules - allow HTTP, HTTPS, and NPM UI port 81
resource "google_compute_firewall" "allow_http" {
  name    = "allow-http-https-npm"
  network = google_compute_network.default.name

  direction = "INGRESS"
  priority  = 1000

  allow {
    protocol = "tcp"
    ports    = ["80", "443", "81"]
  }

  target_tags = ["http-server", "https-server"]
  source_ranges = ["0.0.0.0/0"]
}

# Service account for VM
resource "google_service_account" "npm_vm" {
  account_id   = "npm-vm-sa"
  display_name = "Service account for Nginx Proxy Manager VM"
}

# VM Instance
resource "google_compute_instance" "npm_server" {
  name         = "npm-server-${var.environment}"
  machine_type = "e2-micro"
  zone         = "${var.region}-a"

  # Service account with compute scope
  service_account {
    email  = google_service_account.npm_vm.email
    scopes = ["https://www.googleapis.com/auth/cloud-platform"]
  }

  # Tags for firewall
  network_interface {
    network = google_compute_network.default.name
    access_config {
      # Ephemeral IP
    }

    subnetwork = google_compute_subnetwork.npm_subnet.name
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

  # Metadata to install Docker and NPM on creation
  metadata = {
    start-script = <<-EOF
      #!/bin/bash
      set -e
      
      # Install Docker
      curl -fsSL https://get.docker.com -o get-docker.sh
      sudo sh get-docker.sh
      sudo usermod -aG docker "$USER"
      newgrp docker
      
      # Create NPM directory
      mkdir -p ~/npm
      cd ~/npm
      
      # Create docker-compose.yml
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
      
      # Create .env file
      cat > .env << 'ENV_EOF'
      # NPM Default Credentials (change after first login)
      DEFAULT_EMAIL=admin@example.com
      DEFAULT_PASSWORD=changeme
      ENV_EOF
      
      # Start NPM
      docker-compose up -d
      EOF
  }

  # Tags for firewall
  tags = ["http-server", "https-server"]

  # Labels
  labels = {
    environment = var.environment
    managed_by  = "terraform"
  }
}

# ============================================================
# Cloud Run Service (Alternative to VM)
# ============================================================

# Optional: Cloud Run service that NPM can proxy to
resource "google_run_service" "npm_proxy" {
  name     = "npm-proxy-manager-${var.environment}"
  location = var.region

  # Image from GCR
  template {
    spec {
      containers {
        image = "us-docker.pkg.dev/${var.project_id}/${var.repository}/nginx-proxy-manager:latest"
        
        # Expose NPM ports
        env {
          name  = "NPM_PORTS"
          value = "80,81,443"
        }
        
        # Auto-scale: 0 to 1 instance
        autoscaling {
          min_instance_count = 0
          max_instance_count = 1
        }
      }
      
      # Timeout
      timeout_seconds = 3600
      
      # Auto-delete when scaled to 0
      auto_delete_services = true
      
      # Enable unauthenticated invocations
      metadata {
        annotations = {
          "run.googleapis.com/ingress" = "internal-and-cloud-load-balancing"
        }
      }
    }
  }
  
  # IAM binding for unauthenticated invocations
  iam {
    bind = [
      {
        role   = "roles/run.invoker"
        members = ["allUsers"]
      }
    ]
  }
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

output "cloud_run_service_name" {
  description = "Cloud Run service name (if enabled)"
  value       = google_run_service.npm_proxy.name
}