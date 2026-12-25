# alqinsidev-iac-gcp

Infrastructure as code for alqinsidev.net on GCP. OpenTofu for the cloud resources, kustomize on k3s for the apps.

## Layout

| Path | What |
|---|---|
| `terraform/` | GCP resources (VMs, disks, IPs, firewall, IAM, WIF, Secret Manager, API enable) and Cloudflare DNS + zone settings |
| `terraform/startup-*.sh` | VM boot scripts for k3s, hermes and kuma |
| `k8s/cluster/` | cluster-level kustomize (Traefik TLS store) |
| `k8s/projects/<app>/` | one directory per app: namespace, quota, deployment, pvc, service, ingressroute, vault-static-secret |
| `.github/workflows/` | `infra.yml` (tofu validate, plan, apply), `deploy.yml` (kubectl apply), `image-bump.yml` (app image bumps) |

## How a change deploys

1. Open a PR. CI validates only: `tofu fmt` + `tofu validate` for `terraform/`, `kustomize build` for `k8s/`.
2. Merge to `main`. The matching workflow applies the change.
3. The apply job sits behind the `production` environment, so it waits for the repo owner's approval.

Auth is keyless: GitHub OIDC to GCP Workload Identity Federation. No cloud keys in the repo.

## Secrets

Vault at `vault.alqinsidev.net` is the source of truth, under `kv/<app>`. Vault Secrets Operator syncs those values into Kubernetes Secrets. The hermes VM renders `kv/hermes` into its own env file. Edit secrets in the Vault UI, not in Kubernetes.

## Bootstrap-only resources

IAM, WIF, Secret Manager and `google_project_service` resources cannot be applied by CI. Apply those locally first, then merge the PR.
