# GCP IaC with Terraform + GitHub Actions CI/CD

## Overview

This repository contains Infrastructure as Code (IaC) for managing Nginx Proxy Manager + 9router AI Router on GCP using Terraform, with CI/CD via GitHub Actions.

**All infrastructure is codified** - no manual changes outside Terraform. The IaC matches the running infrastructure exactly (zero drift).

## Architecture

```
┌─────────────────────────────────────────────────────────────┐
│                    GitHub Repository                         │
│  └─ terraform/         → Terraform configuration files      │
│  └─ .github/workflows/ → GitHub Actions CI/CD pipelines     │
└───────────────────────┬─────────────────────────────────────┘
                        │
                        ▼
┌─────────────────────────────────────────────────────────────┐
│                    GitHub Actions                            │
│  └─ On push to main → terraform init → plan → apply        │
│  └─ Uses OIDC authentication (no service account keys)     │
└───────────────────────┬─────────────────────────────────────┘
                        │
                        ▼
┌─────────────────────────────────────────────────────────────┐
│                    Google Cloud Platform                     │
│  ├─ Project: project-2d423ce0-407d-47bf-a7f                 │
│  ├─ Compute Engine: e2-micro VM (npm-server)                │
│  │   ├─ Docker: Nginx Proxy Manager (ports 80/81/443)       │
│  │   ├─ Docker: 9router AI Router (port 20128)              │
│  │   ├─ NPM proxy host: ai-router.alqinsidev.net → 9router  │
│  │   └─ NPM proxy host: npm.alqinsidev.net → NPM UI (:81)   │
│  ├─ Firewall: TCP 80, 443, 20128; 81 from admin CIDR only   │
│  ├─ Artifact Registry: GCR repository for Docker images     │
│  └─ Cloud Run: NOT deployed (VM only)                       │
└───────────────────────┬─────────────────────────────────────┘
                        │
                        ▼
┌─────────────────────────────────────────────────────────────┐
│                    Cloudflare DNS                            │
│  ├─ npm.alqinsidev.net → A → GCP VM IP (proxied)            │
│  └─ ai-router.alqinsidev.net → A → GCP VM IP (proxied)      │
└─────────────────────────────────────────────────────────────┘
```

## Architecture Flow

```
User: https://ai-router.alqinsidev.net
   ↓ (Cloudflare HTTPS proxy)
GCP VM (34.30.50.52:443)
   ↓ (Nginx Proxy Manager reverse proxy)
Docker bridge gateway (172.17.0.1:20128)
   ↓ (9router AI Router container)
9router Dashboard / API
   ↓ (40+ AI providers: Claude, GPT, Gemini, etc.)
```

## Prerequisites

### 1. Google Cloud Setup

Enable required APIs:

```bash
gcloud services enable \
  compute.googleapis.com \
  artifactregistry.googleapis.com
```

### 2. Create Terraform State GCS Bucket

```bash
gsutil mb -p project-2d423ce0-407d-47bf-a7f \
  gs://alqinsidev-terraform-state
```

### 3. Cloudflare API Token

Create a token at [Cloudflare API Tokens](https://dash.cloudflare.com/profile/api-tokens) with:
- **Zone - DNS - Edit** permission
- **Zone - Zone - Read** permission

Add as GitHub Secret: `CLOUDFLARE_API_TOKEN`

Add as Terraform variable: `cloudflare_api_token`

### 4. Cloudflare Zone ID

Find your zone ID at [Cloudflare Dashboard](https://dash.cloudflare.com) → Select domain → Overview → Zone ID

Add as Terraform variable: `cloudflare_zone_id`

### 5. GitHub Secrets (Settings → Secrets → Actions)

| Secret Name | Description |
|-------------|-------------|
| `GCP_WIF_PROVIDER` | Workload Identity Federation provider ID |
| `GCP_SERVICE_ACCOUNT` | Terraform service account email |
| `CLOUDFLARE_API_TOKEN` | Cloudflare API token with DNS edit |

## Repository Structure

```
alqinsidev-iac-gcp/
├── terraform/
│   ├── main.tf          # All GCP + Cloudflare resources
│   └── variables.tf     # Input variables
├── .github/
│   └── workflows/
│       ├── terraform-plan.yml  # Plan workflow (PR, push, manual)
│       └── terraform-apply.yml # Apply workflow (manual only)
└── README.md            # This file
```

## Terraform Resources Managed

| Resource | Purpose |
|----------|---------|
| `google_artifacts_repository` | GCR repository for Docker images |
| `google_compute_network` | VPC network |
| `google_compute_subnetwork` | Subnetwork for VM |
| `google_compute_firewall` (allow-http-https-npm) | TCP 80, 443 |
| `google_compute_firewall` (allow-npm-admin) | TCP 81 from `admin_cidr` |
| `google_compute_firewall` (allow-9router) | TCP 20128 |
| `google_service_account` | VM service account |
| `google_compute_instance` | e2-micro VM running NPM + 9router |
| `cloudflare_record` (npm.alqinsidev.net) | DNS A record → GCP VM IP |
| `cloudflare_record` (ai-router.alqinsidev.net) | DNS A record → GCP VM IP |

## Startup Script (VM Metadata)

The VM startup script codifies all manual steps:

1. Installs Docker + docker-compose
2. Deploys Nginx Proxy Manager (ports 80/81/443)
3. Deploys 9router AI Router (port 20128)
4. Creates NPM proxy host config for `ai-router.alqinsidev.net`
5. Forwards to `172.17.0.1:20128` (Docker host gateway)
6. Reloads NPM nginx

## Zero Drift Guarantee

Every resource running on GCP is defined in Terraform:

| Resource | Manual Change? | In Terraform? |
|----------|---------------|---------------|
| GCP VM (npm-server) | No | ✅ Yes |
| Firewall (80/443) | No | ✅ Yes |
| Firewall (81, admin CIDR only) | No | ✅ Yes |
| Firewall (20128) | No | ✅ Yes |
| 9router container | No | ✅ Yes (startup script) |
| NPM proxy host (ai-router) | No | ✅ Yes (startup script) |
| Cloudflare DNS records | No | ✅ Yes |
| GCR repository | No | ✅ Yes |

**No manual changes outside Terraform.** Run `terraform plan` to verify zero drift.

## GitHub Actions Workflow

Two workflows:

### `.github/workflows/terraform-plan.yml`
- **Push to `main`** → plan only
- **Pull Request** → plan only
- **Manual** → "Run workflow" button
- Jobs: `terraform-init` (backend init, format check) → `terraform-plan` (creates plan, uploads artifact, 7-day retention)

### `.github/workflows/terraform-apply.yml`
- **Manual only** → "Run workflow" button
- Jobs: `terraform-init` → `terraform-apply` (fresh plan, then apply that exact plan in same run)

## Local Development

### Initialize Terraform

```bash
cd terraform
terraform init
```

### Create terraform.tfvars

```hcl
project_id         = "project-2d423ce0-407d-47bf-a7f"
region             = "us-central1"
environment        = "prod"
repository         = "npm-proxy-manager"
cloudflare_api_token = "your_cloudflare_api_token"
cloudflare_zone_id = "your_cloudflare_zone_id"
cloudflare_zone_name = "alqinsidev.net"
admin_cidr = "182.8.3.10/32"
```

### Review Changes

```bash
terraform plan
```

### Apply Locally

```bash
terraform apply
```

## Access URLs After Deployment

| Service | URL | Login |
|---------|-----|-------|
| **NPM UI via Domain** | `https://npm.alqinsidev.net` | NPM admin login |
| **NPM UI Direct** | `http://<VM_IP>:81` (admin CIDR only) or SSH tunnel | NPM admin login |
| **9router** | `http://<VM_IP>:20128/api/health` | Password: admin123 |
| **9router via Domain** | `https://ai-router.alqinsidev.net` | Via NPM proxy host |

NPM UI fallback via SSH tunnel:
```bash
gcloud compute ssh npm-server --zone=us-central1-a --project=project-2d423ce0-407d-47bf-a7f -- -L 8181:localhost:81
```
Then open `http://localhost:8181`.

## Cost Monitoring (GCP Free Tier)

| Resource | Limit | Status |
|----------|-------|--------|
| e2-micro VM | 720 hours/month | ✅ $0 |
| 10GB Standard Disk | 8.2GB max | ✅ $0 |
| GCR Storage | 5GB free | ✅ $0 |
| Cloudflare DNS | Free | ✅ $0 |
| Terraform State GCS | 1GB free | ✅ $0 |
| **Total** | | **✅ $0/month** |

## Troubleshooting

### 502 Bad Gateway on ai-router domain
- NPM proxy host forward IP must be `172.17.0.1` (Docker host gateway), not `127.0.0.1`
- This is codified in the startup script

### Redirect loop (301)
- NPM SSL "Block all HTTP" must be unchecked when using Cloudflare Flexible SSL
- Set Cloudflare SSL mode to `Full`

### DNS not resolving
- Verify Cloudflare DNS record exists: `dig +short ai-router.alqinsidev.net`
- If using Cloudflare proxy, the answer is a Cloudflare IP; check origin with `curl -sI https://ai-router.alqinsidev.net`

### 9router not running
- Check container: `docker ps`
- Check logs: `docker logs 9router`

## Next Steps

1. Create `terraform.tfvars` with your values
2. Run `terraform init`
3. Run `terraform plan` to verify zero drift
4. Run `terraform apply` to deploy
5. Push to GitHub to trigger CI/CD