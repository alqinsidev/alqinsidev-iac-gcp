# GCP IaC with Terraform + GitHub Actions CI/CD

## Overview

This repository contains Infrastructure as Code (IaC) for managing Nginx Proxy Manager on GCP using Terraform, with CI/CD via GitHub Actions.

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
│  ├─ Compute Engine: e2-micro VM with NPM Docker             │
│  ├─ Artifact Registry: GCR repository for Docker images     │
│  ├─ Firewall: Allow TCP 80, 443, 81                       │
│  └─ Cloud Run: Optional proxy target service                │
└─────────────────────────────────────────────────────────────┘
```

## Prerequisites

### 1. Google Cloud Setup

Enable required APIs:

```bash
gcloud services enable \
  compute.googleapis.com \
  artifactregistry.googleapis.com \
  run.googleapis.com
```

### 2. Create Terraform State GCS Bucket

```bash
gsutil mb -p project-2d423ce0-407d-47bf-a7f \
  gs://alqinsidev-terraform-state
```

### 3. Create Workload Identity Federation Pool

Create a GitHub OIDC provider for workload identity federation:

```bash
# Create workload identity pool
gcloud identity workforce identity pools create gcp-pool \
  --location=global \
  --description="GitHub Actions OIDC pool"

# Create provider
gcloud identity workforce identity pools providers create github-provider \
  --location=global \
  --pool=gcp-pool \
  --display-name="github-provider" \
  --attribute-condition="attribute.repository == 'sangkuriang004/alqinsidev/alqinsidev-iac-gcp'"
```

### 4. Create Terraform Service Account

```bash
gcloud iam serviceAccounts create terraform-admin \
  --display-name="Terraform Admin SA" \
  --project=project-2d423ce0-407d-47bf-a7f

# Grant necessary roles
gcloud projects add-iam-policy-binding project-2d423ce0-407d-47bf-a7f \
  --member="serviceAccount:terraform-admin@project-2d423ce0-407d-47bf-a7f.iam.gserviceaccount.com" \
  --role="roles/owner"  # Adjust for production use
```

### 5. Add GitHub Secrets

Add these secrets to your GitHub repository (Settings → Secrets → Actions):

| Secret Name | Description |
|-------------|-------------|
| `GCP_WIF_PROVIDER` | Workload Identity Federation provider ID (e.g., `projects/1042386333602/locations/global/workloadIdentityPools/gcp-pool/providers/github-provider`) |
| `GCP_SERVICE_ACCOUNT` | Service account email (`terraform-admin@project-2d423ce0-407d-47bf-a7f.iam.gserviceaccount.com`) |

The workflow uses OIDC authentication - **no service account keys needed!**

## Repository Structure

```
alqinsidev-iac-gcp/
├── terraform/
│   ├── main.tf          # Main Terraform configuration
│   ├── variables.tf     # Input variables
│   └── versions.tf      # Provider versions
├── .github/
│   └── workflows/
│       └── terraform-plan-and-apply.yml  # CI/CD workflow
└── README.md            # This file
```

## GitHub Actions Workflow

The workflow `.github/workflows/terraform-plan-and-apply.yml`:

### Triggers
- **Push to `main`** branch → Runs `plan` + `apply`
- **Pull Request** → Runs `plan` only (no `apply`)
- **Manual** → Via "Run workflow" button

### Workflow Jobs

1. **`terraform-init`** → Initializes backend, checks formatting
2. **`terraform-plan`** → Creates execution plan, uploads as artifact
3. **`terraform-apply`** → Applies plan (only on push to main)

### Authentication

Uses **Workload Identity Federation (WIF)** - GitHub Actions directly authenticates with GCP using OIDC. No service account JSON keys needed in the repo.

```yaml
# Example OIDC config in workflow
uses: google-github-actions/auth@v2
with:
  workload_identity_provider: "projects/1042386333602/locations/global/workloadIdentityPools/gcp-pool/providers/github-provider"
  service_account: "terraform-admin@project-2d423ce0-407d-47bf-a7f.iam.gserviceaccount.com"
```

## Terraform Resources Managed

| Resource | Purpose |
|----------|---------|
| `google_artifacts_repository` | GCR repository for NPM Docker images |
| `google_compute_network` | VPC network |
| `google_compute_subnetwork` | Subnetwork for VM |
| `google_compute_firewall` | Firewall rules (TCP 80, 443, 81) |
| `google_compute_instance` | e2-micro VM running NPM |
| `google_run_service` | Optional Cloud Run service |
| `google_service_account` | VM service account |

## Local Development

### Initialize Terraform

```bash
cd terraform
terraform init
```

### Review Changes

```bash
terraform plan -var="project_id=project-2d423ce0-407d-47bf-a7f" -var="environment=prod"
```

### Apply Locally

```bash
terraform apply -var="project_id=project-2d423ce0-407d-47bf-a7f" -var="environment=prod"
```

## Cost Monitoring

| Resource | Free Tier Status |
|----------|------------------|
| e2-micro VM | 720 hours/month ✅ |
| 10GB Standard Disk | Within limits ✅ |
| GCR Storage | First 5GB free ✅ |
| Cloud Run | 2 vCPU + 2GB 24h/mo ✅ |
| Terraform State GCS | First 1GB free ✅ |

## 🔧 Customization

### Change Machine Type
Edit `terraform/main.tf`:
```hcl
machine_type = "e2-small"  # More power, still low cost
```

### Add More Firewall Rules
Add to `google_compute_firewall` resource:
```hcl
allow {
  protocol = "tcp"
  ports    = ["22"]  # SSH
}
```

### Switch to Cloud Run
Uncomment `google_run_service` resource and comment out `google_compute_instance` in the workflow.

## 📝 Notes

- **OIDC Authentication**: No secrets.json files in the repo - GitHub natively authenticates with GCP
- **State Backend**: Uses GCS bucket for Terraform state - enables team collaboration
- **Plan-only on PR**: Pull requests only show what would change, actual apply requires merge to main
- **Environment Isolation**: Use `environment` variable (dev/staging/prod) to manage different environments