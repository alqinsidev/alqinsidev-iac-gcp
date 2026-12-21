output "cluster_ip" {
  value = google_compute_address.k3s.address
}

output "cluster_ssh" {
  value = "gcloud compute ssh k3s --tunnel-through-iap --zone ${var.zone} --project ${var.project_id}"
}

output "github_infra_sa" {
  value = google_service_account.github_infra.email
}

output "github_deploy_sa" {
  value = google_service_account.github_deploy.email
}

output "wif_provider" {
  value = google_iam_workload_identity_pool_provider.github.name
}

output "origin_certificate" {
  value = cloudflare_origin_ca_certificate.origin.certificate
}

output "hermes_ip" {
  value = google_compute_address.hermes.address
}

output "hermes_ssh" {
  value = "gcloud compute ssh hermes --tunnel-through-iap --zone ${var.zone} --project ${var.project_id}"
}

output "kuma_ip" {
  value = google_compute_address.kuma.address
}

output "kuma_ssh" {
  value = "gcloud compute ssh kuma --tunnel-through-iap --zone ${var.kuma_zone} --project ${var.project_id}"
}
