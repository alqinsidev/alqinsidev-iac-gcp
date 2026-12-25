locals {
  secret_names = [
    "cloudflare-api-token",
    "origin-ca-cert",
    "origin-ca-key",
    "kubeconfig",
    "9router-initial-password",
    "9router-jwt-secret",
    "n8n-encryption-key",
    "kuma-admin-password",
  ]
}

resource "google_secret_manager_secret" "secrets" {
  for_each  = toset(local.secret_names)
  secret_id = each.value

  replication {
    auto {}
  }

  depends_on = [google_project_service.enabled]
}

resource "google_secret_manager_secret_iam_member" "cloudflare_token_infra" {
  secret_id = google_secret_manager_secret.secrets["cloudflare-api-token"].id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.github_infra.email}"
}

resource "google_secret_manager_secret_iam_member" "origin_vm" {
  for_each  = toset(["origin-ca-cert", "origin-ca-key"])
  secret_id = google_secret_manager_secret.secrets[each.value].id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.k3s_vm.email}"
}

resource "google_secret_manager_secret_iam_member" "kuma_origin_vm" {
  for_each  = toset(["origin-ca-cert", "origin-ca-key"])
  secret_id = google_secret_manager_secret.secrets[each.value].id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.kuma_vm.email}"
}

resource "google_secret_manager_secret_iam_member" "kubeconfig_deploy" {
  secret_id = google_secret_manager_secret.secrets["kubeconfig"].id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.github_deploy.email}"
}

resource "google_secret_manager_secret_iam_member" "origin_cert_infra" {
  secret_id = google_secret_manager_secret.secrets["origin-ca-cert"].id
  role      = "roles/secretmanager.secretVersionAdder"
  member    = "serviceAccount:${google_service_account.github_infra.email}"
}

# Keep the origin cert consumers read in sync with Terraform-managed cert.
resource "google_secret_manager_secret_version" "origin_cert" {
  secret      = google_secret_manager_secret.secrets["origin-ca-cert"].id
  secret_data = cloudflare_origin_ca_certificate.origin.certificate

  lifecycle {
    create_before_destroy = true
  }
}
