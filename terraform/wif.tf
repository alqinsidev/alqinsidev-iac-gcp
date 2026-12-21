locals {
  ci_member = "principalSet://iam.googleapis.com/projects/${data.google_project.current.number}/locations/global/workloadIdentityPools/github/attribute.repository_id/${var.ci_repository_id}"
}

data "google_project" "current" {
  project_id = var.project_id
}

resource "google_project_service" "enabled" {
  for_each = toset([
    "iam.googleapis.com",
    "sts.googleapis.com",
    "iap.googleapis.com",
    "secretmanager.googleapis.com",
    "compute.googleapis.com",
    "storage.googleapis.com",
  ])
  service            = each.value
  disable_on_destroy = false
}

resource "google_service_account" "k3s_vm" {
  account_id   = "k3s-vm"
  display_name = "k3s VM"
  depends_on   = [google_project_service.enabled]
}

resource "google_service_account" "kuma_vm" {
  account_id   = "kuma-vm"
  display_name = "Uptime Kuma VM"
  depends_on   = [google_project_service.enabled]
}

resource "google_service_account" "hermes_vm" {
  account_id   = "hermes-vm"
  display_name = "Hermes VM"
  depends_on   = [google_project_service.enabled]
}

resource "google_storage_bucket" "hermes_transfer" {
  name                        = "alqinsidev-hermes-transfer"
  location                    = "ASIA"
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = false
}

resource "google_service_account" "github_infra" {
  account_id   = "github-infra"
  display_name = "GitHub Actions infra apply"
  depends_on   = [google_project_service.enabled]
}

resource "google_service_account" "github_deploy" {
  account_id   = "github-deploy"
  display_name = "GitHub Actions kubectl deploy"
  depends_on   = [google_project_service.enabled]
}

resource "google_iam_workload_identity_pool" "github" {
  workload_identity_pool_id = "github"
  display_name              = "GitHub Actions"
  depends_on                = [google_project_service.enabled]
}

resource "google_iam_workload_identity_pool_provider" "github" {
  workload_identity_pool_id          = google_iam_workload_identity_pool.github.workload_identity_pool_id
  workload_identity_pool_provider_id = "github"
  display_name                       = "GitHub OIDC"

  attribute_mapping = {
    "google.subject"          = "assertion.sub"
    "attribute.repository_id" = "assertion.repository_id"
    "attribute.ref"           = "assertion.ref"
  }
  attribute_condition = "assertion.repository_id=='${var.ci_repository_id}' && assertion.ref=='refs/heads/main'"

  oidc {
    issuer_uri = "https://token.actions.githubusercontent.com/"
  }
}

resource "google_service_account_iam_member" "github_infra_wif" {
  service_account_id = google_service_account.github_infra.name
  role               = "roles/iam.workloadIdentityUser"
  member             = local.ci_member
}

resource "google_service_account_iam_member" "github_deploy_wif" {
  service_account_id = google_service_account.github_deploy.name
  role               = "roles/iam.workloadIdentityUser"
  member             = local.ci_member
}

# CI can apply compute/firewall/DNS day-2 changes and refresh read-only IAM,
# WIF, secret and API metadata. IAM/WIF/secret changes are bootstrap-only and
# applied locally by operator credentials (no project IAM admin / secret read).
resource "google_project_iam_member" "github_infra_roles" {
  for_each = toset([
    "roles/compute.instanceAdmin.v1",
    "roles/compute.networkAdmin",
    "roles/iap.tunnelResourceAccessor",
    "roles/iam.securityReviewer",
    "roles/iam.serviceAccountViewer",
    "roles/iam.workloadIdentityPoolViewer",
    "roles/secretmanager.viewer",
    "roles/serviceusage.serviceUsageViewer",
  ])
  project = var.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.github_infra.email}"
}

resource "google_service_account_iam_member" "github_infra_acts_as_vm" {
  service_account_id = google_service_account.k3s_vm.name
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${google_service_account.github_infra.email}"
}

resource "google_service_account_iam_member" "github_infra_acts_as_vm_kuma" {
  service_account_id = google_service_account.kuma_vm.name
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${google_service_account.github_infra.email}"
}

resource "google_project_iam_member" "github_deploy_roles" {
  for_each = toset([
    "roles/iap.tunnelResourceAccessor",
    "roles/compute.viewer",
  ])
  project = var.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.github_deploy.email}"
}

resource "google_storage_bucket_iam_member" "github_infra_state" {
  bucket = "alqinsidev-terraform-state"
  role   = "roles/storage.objectAdmin"
  member = "serviceAccount:${google_service_account.github_infra.email}"
}

resource "google_secret_manager_secret_iam_member" "hermes_origin_vm" {
  for_each  = toset(["origin-ca-cert", "origin-ca-key"])
  secret_id = google_secret_manager_secret.secrets[each.value].id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.hermes_vm.email}"
}

resource "google_storage_bucket_iam_member" "hermes_transfer_vm" {
  bucket = google_storage_bucket.hermes_transfer.name
  role   = "roles/storage.objectAdmin"
  member = "serviceAccount:${google_service_account.hermes_vm.email}"
}

resource "google_storage_bucket_iam_member" "hermes_transfer_infra" {
  bucket = google_storage_bucket.hermes_transfer.name
  role   = "roles/storage.bucketViewer"
  member = "serviceAccount:${google_service_account.github_infra.email}"
}

resource "google_storage_bucket_iam_member" "hermes_transfer_deploy" {
  bucket = google_storage_bucket.hermes_transfer.name
  role   = "roles/storage.objectAdmin"
  member = "serviceAccount:${google_service_account.github_deploy.email}"
}
